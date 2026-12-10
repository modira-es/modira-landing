-- 261 · Bolsa de horas de Modira Care (F1 + D1, 2026-12-10)
--
-- Hasta ahora las coberturas de un contrato Care se creaban con allowance_model = 'none':
-- los planes no guardaban horas y solo una propuesta Custom las traía (scope_snapshot ->
-- hours_monthly). Resultado: el CRM decía «Sin bolsa de horas registrada» y el aviso del
-- 80 % (service_coverage_daily_tick) nunca saltaba.
--
-- Condiciones específicas de Care 3.2 (apartados 2 y 7) y condiciones generales 3.3 (6 y 13):
--   Essential hasta 3 h, Growth hasta 6 h, Business hasta 12 h al mes; Custom, según propuesta.
--   Las horas no usadas no se acumulan. El periodo de horas coincide con el de facturación.
--   El cambio de plan se aplica al inicio del siguiente periodo: hasta entonces siguen las horas
--   actuales.
--
-- Qué hace:
--   1. maintenance_plans.included_hours con las horas de cada plan estándar.
--   2. sync_service_coverage_from_contract: bolsa por periodo (hours_per_period, mensual,
--      sin arrastre) con las horas de la propuesta Custom o, si no hay, las del plan. Si las
--      horas cambian (cambio de plan), la cobertura las toma para los periodos que empiezan
--      en el periodo de facturación actual o después; los periodos anteriores no se tocan.
--   3. El trigger de sincronización también salta con plan_id.
--   4. Rellena las coberturas de los contratos existentes.
-- Reversión: docs/qa/arreglos-funcionales/reversion-261.sql

BEGIN;

ALTER TABLE public.maintenance_plans
    ADD COLUMN IF NOT EXISTS included_hours numeric(6,2);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'maintenance_plans_included_hours_check') THEN
        ALTER TABLE public.maintenance_plans
            ADD CONSTRAINT maintenance_plans_included_hours_check CHECK (included_hours IS NULL OR included_hours > 0);
    END IF;
END $$;

COMMENT ON COLUMN public.maintenance_plans.included_hours IS
    'Horas de trabajo incluidas al mes (Care). NULL: sin bolsa (hosting) o según propuesta (Custom).';

UPDATE public.maintenance_plans SET included_hours = 3  WHERE code = 'essential' AND plan_kind = 'maintenance';
UPDATE public.maintenance_plans SET included_hours = 6  WHERE code = 'growth'    AND plan_kind = 'maintenance';
UPDATE public.maintenance_plans SET included_hours = 12 WHERE code = 'business'  AND plan_kind = 'maintenance';

CREATE OR REPLACE FUNCTION public.sync_service_coverage_from_contract(p_contract_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_mc public.maintenance_contracts;
    v_project uuid;
    v_cov public.service_coverages;
    v_status text;
    v_ends date;
    v_hours numeric;
    v_from date;
    v_period text;
    v_new boolean;
BEGIN
    SELECT * INTO v_mc FROM public.maintenance_contracts WHERE id = p_contract_id; IF FOUND AND v_mc.contract_kind = 'hosting' THEN RETURN NULL; END IF;  -- 242: el hosting no genera coberturas
    IF NOT FOUND THEN RETURN NULL; END IF;

    -- Proyecto principal (el más reciente); todos los del contrato se cubren abajo.
    SELECT mcp.project_id INTO v_project FROM public.maintenance_contract_projects mcp
    JOIN public.projects p ON p.id = mcp.project_id AND p.company_id = v_mc.company_id
    WHERE mcp.maintenance_contract_id = v_mc.id ORDER BY mcp.created_at DESC LIMIT 1;

    v_status := CASE v_mc.estado WHEN 'activo' THEN 'active' WHEN 'pausado' THEN 'paused'
                                 WHEN 'cancelado' THEN 'cancelled' WHEN 'finalizado' THEN 'completed' ELSE 'active' END;
    -- Stripe guarda el fin como el instante en que acaba el servicio (límite
    -- exclusivo, el mismo día en que empezaría el periodo siguiente). La
    -- vigencia de la cobertura es inclusiva: su último día es el anterior.
    v_ends := COALESCE(v_mc.fecha_fin, CASE WHEN v_mc.cancel_at_period_end THEN v_mc.cancel_effective_at END);
    IF v_ends IS NOT NULL THEN v_ends := v_ends - 1; END IF;
    IF v_ends IS NOT NULL AND v_ends < v_mc.fecha_inicio THEN v_ends := v_mc.fecha_inicio; END IF;
    v_period := CASE v_mc.periodicidad WHEN 'trimestral' THEN 'quarterly' WHEN 'semestral' THEN 'semiannual'
                                       WHEN 'anual' THEN 'yearly' ELSE 'monthly' END;
    -- 261: horas de la propuesta Custom o, si no hay, las del plan.
    BEGIN
        v_hours := NULLIF((v_mc.scope_snapshot ->> 'hours_monthly')::numeric, 0);
    EXCEPTION WHEN OTHERS THEN v_hours := NULL;
    END;
    IF v_hours IS NULL THEN
        SELECT mp.included_hours INTO v_hours FROM public.maintenance_plans mp WHERE mp.id = v_mc.plan_id;
    END IF;

    SELECT * INTO v_cov FROM public.service_coverages WHERE maintenance_contract_id = v_mc.id FOR UPDATE;
    v_new := NOT FOUND;
    IF v_new THEN
        INSERT INTO public.service_coverages (
            coverage_type, origin, company_id, project_id, maintenance_contract_id, title, conditions,
            starts_on, ends_on, status, allowance_model, allowance_period, allowance_hours, rollover_unused,
            response_time, support_hours, sla, terms_snapshot
        ) VALUES (
            'maintenance', 'maintenance_contract', v_mc.company_id, v_project, v_mc.id,
            left('Mantenimiento ' || COALESCE(v_mc.nombre_plan, 'contratado'), 200),
            NULLIF(left(COALESCE(v_mc.scope_snapshot ->> 'description', v_mc.descripcion, v_mc.plan_snapshot ->> 'descripcion'), 10000), ''),
            v_mc.fecha_inicio, v_ends, v_status,
            CASE WHEN v_hours IS NOT NULL THEN 'hours_per_period' ELSE 'none' END,
            CASE WHEN v_hours IS NOT NULL THEN 'monthly' ELSE v_period END,
            v_hours,
            false,  -- las horas no se acumulan, en ningún plan
            left(v_mc.scope_snapshot ->> 'response_time', 200), left(v_mc.scope_snapshot ->> 'support_hours', 200),
            left(v_mc.scope_snapshot ->> 'sla', 500),
            jsonb_build_object('plan', v_mc.plan_snapshot, 'scope', v_mc.scope_snapshot, 'periodicidad', v_mc.periodicidad)
        ) RETURNING * INTO v_cov;
        PERFORM public.service_coverage_log_event(v_cov.id, 'created_from_contract',
            'Cobertura creada desde el contrato de mantenimiento', NULL,
            jsonb_build_object('maintenance_contract_id', v_mc.id, 'plan', v_mc.nombre_plan, 'hours_monthly', v_hours));
    ELSE
        IF v_cov.status IS DISTINCT FROM v_status OR v_cov.starts_on IS DISTINCT FROM v_mc.fecha_inicio
           OR v_cov.ends_on IS DISTINCT FROM v_ends OR v_cov.project_id IS DISTINCT FROM v_project THEN
            UPDATE public.service_coverages SET
                status = v_status, starts_on = v_mc.fecha_inicio, ends_on = v_ends, project_id = v_project,
                title = left('Mantenimiento ' || COALESCE(v_mc.nombre_plan, 'contratado'), 200),
                terms_snapshot = jsonb_build_object('plan', v_mc.plan_snapshot, 'scope', v_mc.scope_snapshot, 'periodicidad', v_mc.periodicidad)
            WHERE id = v_cov.id
            RETURNING * INTO v_cov;
            PERFORM public.service_coverage_log_event(v_cov.id, 'contract_synced',
                'Actualizada desde el contrato', NULL,
                jsonb_build_object('status', jsonb_build_array(v_cov.status, v_status),
                                   'ends_on', jsonb_build_array(v_cov.ends_on, v_ends),
                                   'project_id', jsonb_build_array(v_cov.project_id, v_project)));
        END IF;

        -- 261: bolsa de horas. Cambia con el plan al inicio del periodo de facturación en que
        -- ya se cobra el plan nuevo; los periodos anteriores conservan sus horas. La frontera es el
        -- inicio del periodo de facturación actual o, si hay un cambio programado, su fecha de
        -- efecto: al renovar, Stripe puede mostrar un instante el precio nuevo con el periodo
        -- anterior, y ese periodo se pagó con el plan antiguo.
        v_from := GREATEST(COALESCE(v_mc.current_period_start, CURRENT_DATE),
                           COALESCE(v_mc.pending_change_effective_at, v_mc.current_period_start, CURRENT_DATE));
        IF v_hours IS NOT NULL AND (v_cov.allowance_model IS DISTINCT FROM 'hours_per_period'
                                    OR v_cov.allowance_hours IS DISTINCT FROM v_hours
                                    OR v_cov.rollover_unused IS DISTINCT FROM false) THEN
            UPDATE public.service_coverages SET
                allowance_model = 'hours_per_period', allowance_period = 'monthly',
                allowance_hours = v_hours, rollover_unused = false
            WHERE id = v_cov.id;
            -- Periodos sin bolsa (coberturas anteriores a la 261): toman la del plan actual.
            UPDATE public.service_coverage_periods SET allowance_model = 'hours_per_period', allowance_hours = v_hours,
                   carried_over_hours = 0
            WHERE coverage_id = v_cov.id AND allowance_model IS DISTINCT FROM 'hours_per_period';
            PERFORM public.service_coverage_log_event(v_cov.id, 'allowance_synced',
                'Bolsa de horas del plan: ' || trim(to_char(v_hours, 'FM999990.##')) || ' h al mes', NULL,
                jsonb_build_object('hours_monthly', jsonb_build_array(v_cov.allowance_hours, v_hours),
                                   'from_period', v_from));
        END IF;
        -- Periodos desde la frontera: horas del plan que se cobra en ellos. También al renovar
        -- (cambia current_period_start), por si el periodo nuevo ya existía con las horas de antes.
        IF v_hours IS NOT NULL THEN
            UPDATE public.service_coverage_periods SET allowance_hours = v_hours
            WHERE coverage_id = v_cov.id AND allowance_model = 'hours_per_period'
              AND allowance_hours IS DISTINCT FROM v_hours
              AND period_start >= v_from;
        END IF;
    END IF;

    -- Proyectos del contrato (todos, mismo cliente). Los triggers de elementos
    -- recalculan las automatizaciones vinculadas a cada proyecto.
    DELETE FROM public.service_coverage_items i
    WHERE i.coverage_id = v_cov.id AND i.origin = 'maintenance_contract' AND i.item_type = 'project'
      AND NOT EXISTS (SELECT 1 FROM public.maintenance_contract_projects mcp
                      WHERE mcp.maintenance_contract_id = v_mc.id AND mcp.project_id = i.project_id);
    INSERT INTO public.service_coverage_items (coverage_id, item_type, project_id, origin)
    SELECT v_cov.id, 'project', mcp.project_id, 'maintenance_contract'
    FROM public.maintenance_contract_projects mcp
    JOIN public.projects p ON p.id = mcp.project_id AND p.company_id = v_mc.company_id
    WHERE mcp.maintenance_contract_id = v_mc.id
    ON CONFLICT DO NOTHING;

    -- Automatizaciones incluidas expresamente en el contrato.
    INSERT INTO public.service_coverage_items (coverage_id, item_type, automation_id, origin)
    SELECT v_cov.id, 'automation', mca.automation_id, 'maintenance_contract'
    FROM public.maintenance_contract_automations mca
    JOIN public.automations a ON a.id = mca.automation_id AND a.scope = 'client' AND a.company_id = v_mc.company_id
    WHERE mca.maintenance_contract_id = v_mc.id
    ON CONFLICT DO NOTHING;
    -- Si ya estaba como derivada del proyecto, pasa a ser del contrato (más fuerte).
    UPDATE public.service_coverage_items i SET origin = 'maintenance_contract'
    FROM public.maintenance_contract_automations mca
    WHERE i.coverage_id = v_cov.id AND i.origin = 'project' AND i.item_type = 'automation'
      AND mca.maintenance_contract_id = v_mc.id AND mca.automation_id = i.automation_id;
    DELETE FROM public.service_coverage_items i
    WHERE i.coverage_id = v_cov.id AND i.origin = 'maintenance_contract' AND i.item_type = 'automation'
      AND NOT EXISTS (SELECT 1 FROM public.maintenance_contract_automations mca
                      WHERE mca.maintenance_contract_id = v_mc.id AND mca.automation_id = i.automation_id);

    PERFORM public.service_coverage_refresh_project_automations(v_cov.id);
    PERFORM public.ensure_service_coverage_periods(v_cov.id);
    RETURN v_cov.id;
END;
$function$;

REVOKE ALL ON FUNCTION public.sync_service_coverage_from_contract(uuid) FROM PUBLIC, anon, authenticated;

-- 2b. Generar periodos es seguro con llamadas simultáneas (cron diario, webhooks, sincronización).
CREATE OR REPLACE FUNCTION public.ensure_service_coverage_periods(p_coverage_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_cov public.service_coverages;
    v_step interval;
    v_start date;
    v_end date;
    v_limit date;
    v_count integer := 0;
    v_prev public.service_coverage_periods;
    v_carry numeric(8,2);
    v_used_minutes bigint;
BEGIN
    SELECT * INTO v_cov FROM public.service_coverages WHERE id = p_coverage_id;
    IF NOT FOUND THEN RETURN 0; END IF;

    IF v_cov.allowance_period = 'coverage_term' THEN
        IF v_cov.ends_on IS NULL THEN RETURN 0; END IF;
        INSERT INTO public.service_coverage_periods (coverage_id, period_start, period_end, allowance_model, allowance_hours, allowance_interventions)
        VALUES (v_cov.id, v_cov.starts_on, v_cov.ends_on, v_cov.allowance_model, v_cov.allowance_hours, v_cov.allowance_interventions)
        ON CONFLICT (coverage_id, period_start) DO NOTHING;
        GET DIAGNOSTICS v_count = ROW_COUNT;
        -- Si cambiaron las fechas de la vigencia, el periodo único las sigue.
        UPDATE public.service_coverage_periods SET period_end = v_cov.ends_on
        WHERE coverage_id = v_cov.id AND period_start = v_cov.starts_on AND period_end <> v_cov.ends_on;
        RETURN v_count;
    END IF;

    v_step := public.service_coverage_period_step(v_cov.allowance_period);
    v_limit := LEAST(CURRENT_DATE, COALESCE(v_cov.ends_on, CURRENT_DATE));
    v_start := v_cov.starts_on;
    FOR i IN 1..240 LOOP
        EXIT WHEN v_start > v_limit;
        v_end := LEAST((v_start + v_step)::date - 1, COALESCE(v_cov.ends_on, (v_start + v_step)::date - 1));
        IF NOT EXISTS (SELECT 1 FROM public.service_coverage_periods WHERE coverage_id = v_cov.id AND period_start = v_start) THEN
            v_carry := 0;
            IF v_cov.rollover_unused AND v_cov.allowance_model = 'hours_per_period' THEN
                SELECT * INTO v_prev FROM public.service_coverage_periods
                WHERE coverage_id = v_cov.id AND period_start < v_start ORDER BY period_start DESC LIMIT 1;
                IF FOUND AND v_prev.allowance_hours IS NOT NULL THEN
                    SELECT COALESCE(sum(minutes), 0) INTO v_used_minutes FROM public.work_time_entries
                    WHERE coverage_id = v_cov.id AND voided_at IS NULL AND counts_toward_allowance
                      AND work_date BETWEEN v_prev.period_start AND v_prev.period_end;
                    v_carry := GREATEST(0, v_prev.allowance_hours + v_prev.carried_over_hours - v_used_minutes / 60.0);
                END IF;
            END IF;
            INSERT INTO public.service_coverage_periods (coverage_id, period_start, period_end, allowance_model,
                allowance_hours, allowance_interventions, carried_over_hours)
            VALUES (v_cov.id, v_start, v_end, v_cov.allowance_model, v_cov.allowance_hours, v_cov.allowance_interventions, v_carry)
            ON CONFLICT (coverage_id, period_start) DO NOTHING;  -- 261: el cron y un webhook pueden generarlo a la vez
            IF FOUND THEN v_count := v_count + 1; END IF;
        END IF;
        v_start := (v_start + v_step)::date;
    END LOOP;
    RETURN v_count;
END;
$function$;
REVOKE ALL ON FUNCTION public.ensure_service_coverage_periods(uuid) FROM PUBLIC, anon, authenticated;

-- 3. El cambio de plan (plan_id) también sincroniza la cobertura.
DROP TRIGGER IF EXISTS maintenance_contracts_sync_coverage ON public.maintenance_contracts;
CREATE TRIGGER maintenance_contracts_sync_coverage
    AFTER INSERT OR UPDATE OF estado, fecha_inicio, fecha_fin, cancel_at_period_end, cancel_effective_at, current_period_start,
                              company_id, nombre_plan, scope_snapshot, plan_id
    ON public.maintenance_contracts
    FOR EACH ROW EXECUTE FUNCTION public.trg_sync_service_coverage_from_contract();

-- 4. Contratos Care existentes (en producción no hay ninguno a 2026-12-10).
DO $$
DECLARE
    v_id uuid;
BEGIN
    FOR v_id IN SELECT id FROM public.maintenance_contracts WHERE contract_kind = 'maintenance' ORDER BY created_at LOOP
        PERFORM public.sync_service_coverage_from_contract(v_id);
    END LOOP;
END $$;

COMMIT;
