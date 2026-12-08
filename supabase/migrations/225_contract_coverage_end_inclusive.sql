-- 225 · Fin de cobertura de contratos: Stripe da un límite exclusivo.
--
-- maintenance_contracts.fecha_fin / cancel_effective_at vienen de Stripe como el
-- día en que termina el servicio, que es a la vez el inicio del periodo
-- siguiente. service_coverages.ends_on es inclusivo. Copiarlo tal cual creaba
-- un periodo de un día al final (p. ej. 25/10 → 25/10) en contratos cancelados.
--
-- 1. sync_service_coverage_from_contract usa fin − 1 día.
-- 2. Se resincronizan las coberturas de contrato con fin.
-- 3. Los periodos que quedan fuera de la nueva vigencia se recortan o se
--    borran, solo si no tienen tiempo registrado en los días que sobran.
BEGIN;

CREATE OR REPLACE FUNCTION public.sync_service_coverage_from_contract(p_contract_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_mc public.maintenance_contracts;
    v_project uuid;
    v_cov public.service_coverages;
    v_status text;
    v_ends date;
    v_hours numeric;
    v_period text;
    v_new boolean;
BEGIN
    SELECT * INTO v_mc FROM public.maintenance_contracts WHERE id = p_contract_id;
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
    BEGIN
        v_hours := NULLIF((v_mc.scope_snapshot ->> 'hours_monthly')::numeric, 0);
    EXCEPTION WHEN OTHERS THEN v_hours := NULL;
    END;

    SELECT * INTO v_cov FROM public.service_coverages WHERE maintenance_contract_id = v_mc.id FOR UPDATE;
    v_new := NOT FOUND;
    IF v_new THEN
        INSERT INTO public.service_coverages (
            coverage_type, origin, company_id, project_id, maintenance_contract_id, title, conditions,
            starts_on, ends_on, status, allowance_model, allowance_period, allowance_hours,
            response_time, support_hours, sla, terms_snapshot
        ) VALUES (
            'maintenance', 'maintenance_contract', v_mc.company_id, v_project, v_mc.id,
            left('Mantenimiento ' || COALESCE(v_mc.nombre_plan, 'contratado'), 200),
            NULLIF(left(COALESCE(v_mc.scope_snapshot ->> 'description', v_mc.descripcion, v_mc.plan_snapshot ->> 'descripcion'), 10000), ''),
            v_mc.fecha_inicio, v_ends, v_status,
            CASE WHEN v_hours IS NOT NULL THEN 'hours_per_period' ELSE 'none' END,
            CASE WHEN v_hours IS NOT NULL THEN 'monthly' ELSE v_period END,
            v_hours,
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
            WHERE id = v_cov.id;
            PERFORM public.service_coverage_log_event(v_cov.id, 'contract_synced',
                'Actualizada desde el contrato', NULL,
                jsonb_build_object('status', jsonb_build_array(v_cov.status, v_status),
                                   'ends_on', jsonb_build_array(v_cov.ends_on, v_ends),
                                   'project_id', jsonb_build_array(v_cov.project_id, v_project)));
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
$$;

DO $$
DECLARE
    r record;
BEGIN
    FOR r IN SELECT DISTINCT c.maintenance_contract_id AS id
             FROM public.service_coverages c
             JOIN public.maintenance_contracts mc ON mc.id = c.maintenance_contract_id
             WHERE mc.fecha_fin IS NOT NULL OR (mc.cancel_at_period_end AND mc.cancel_effective_at IS NOT NULL)
    LOOP
        PERFORM public.sync_service_coverage_from_contract(r.id);
    END LOOP;

    DELETE FROM public.service_coverage_periods p
    USING public.service_coverages c
    WHERE c.id = p.coverage_id AND c.maintenance_contract_id IS NOT NULL AND c.ends_on IS NOT NULL
      AND p.period_start > c.ends_on
      AND NOT EXISTS (SELECT 1 FROM public.work_time_entries w
                      WHERE w.coverage_id = c.id AND w.work_date BETWEEN p.period_start AND p.period_end);

    UPDATE public.service_coverage_periods p SET period_end = c.ends_on
    FROM public.service_coverages c
    WHERE c.id = p.coverage_id AND c.maintenance_contract_id IS NOT NULL AND c.ends_on IS NOT NULL
      AND p.period_start <= c.ends_on AND p.period_end > c.ends_on
      AND NOT EXISTS (SELECT 1 FROM public.work_time_entries w
                      WHERE w.coverage_id = c.id AND w.work_date > c.ends_on AND w.work_date <= p.period_end);
END;
$$;

COMMIT;
