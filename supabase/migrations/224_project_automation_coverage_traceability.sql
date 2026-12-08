-- =====================================================================
-- 224 · Trazabilidad cliente → proyecto → automatizaciones → coberturas
--
-- Objetivo: lo que un trabajador vincula hoy (automatización ↔ proyecto
-- del cliente, con classify_automation) queda cubierto mañana sin pasos
-- extra cuando ese proyecto tenga una garantía o un mantenimiento.
--
-- 1. Elementos derivados (origin = 'project'): una cobertura que incluye
--    un PROYECTO cubre automáticamente las automatizaciones del cliente
--    vinculadas a ese proyecto. Se mantienen solos:
--      * al añadir/quitar el proyecto de la cobertura,
--      * al vincular/desvincular la automatización del proyecto,
--      * al sincronizar el contrato de mantenimiento.
--    Las coberturas canceladas o finalizadas no cambian (historial fijo).
--    Garantía y mantenimiento son compatibles: la misma automatización
--    puede estar cubierta por ambos a la vez.
-- 2. El contrato aporta TODOS sus proyectos (215/216 solo tomaba el último).
-- 3. Notas de trabajadores en la cobertura (add_service_coverage_note).
-- 4. Vistas de trazabilidad: get_project_service_trace(proyecto) y
--    get_company_service_trace(empresa). Cada sección según su permiso
--    (automations.read / service_coverage.read); sin ninguno, se exige
--    projects.read / companies.read y solo se devuelve la cabecera.
-- 5. classify_automation: los elementos derivados no bloquean reasignar
--    (se recalculan solos); los manuales y de contrato sí, como antes.
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- 1. Origen 'project' para elementos derivados
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_name text;
BEGIN
    SELECT conname INTO v_name FROM pg_constraint
    WHERE conrelid = 'public.service_coverage_items'::regclass AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%origin%maintenance_contract%';
    IF v_name IS NOT NULL THEN
        EXECUTE format('ALTER TABLE public.service_coverage_items DROP CONSTRAINT %I', v_name);
    END IF;
END;
$$;
ALTER TABLE public.service_coverage_items ADD CONSTRAINT service_coverage_items_origin_check
    CHECK (origin IN ('manual', 'maintenance_contract', 'project'));
ALTER TABLE public.service_coverage_items ADD CONSTRAINT service_coverage_items_project_origin_scope
    CHECK (origin <> 'project' OR item_type = 'automation');
COMMENT ON COLUMN public.service_coverage_items.origin IS
  'manual: añadido por un trabajador · maintenance_contract: viene del contrato · project: automatización cubierta por estar vinculada a un proyecto cubierto (derivado, se recalcula solo)';

CREATE INDEX IF NOT EXISTS automations_project_idx ON public.automations (project_id) WHERE project_id IS NOT NULL;

-- ---------------------------------------------------------------------
-- 2. Recalcular los elementos derivados de una cobertura
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.service_coverage_refresh_project_automations(p_coverage_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cov public.service_coverages;
    v_changes integer := 0;
    r record;
BEGIN
    SELECT * INTO v_cov FROM public.service_coverages WHERE id = p_coverage_id;
    IF NOT FOUND OR v_cov.status IN ('cancelled', 'completed') THEN
        RETURN 0;
    END IF;

    FOR r IN
        SELECT a.id, a.nombre, p.nombre AS project_name
        FROM public.service_coverage_items pi
        JOIN public.automations a ON a.project_id = pi.project_id AND a.scope = 'client' AND a.company_id = v_cov.company_id
        JOIN public.projects p ON p.id = pi.project_id
        WHERE pi.coverage_id = v_cov.id AND pi.item_type = 'project'
          AND NOT EXISTS (SELECT 1 FROM public.service_coverage_items x WHERE x.coverage_id = v_cov.id AND x.automation_id = a.id)
    LOOP
        INSERT INTO public.service_coverage_items (coverage_id, item_type, automation_id, origin, notes)
        VALUES (v_cov.id, 'automation', r.id, 'project', left('Incluida por estar vinculada al proyecto «' || r.project_name || '»', 2000))
        ON CONFLICT DO NOTHING;
        IF FOUND THEN
            v_changes := v_changes + 1;
            PERFORM public.service_coverage_log_event(v_cov.id, 'item_added',
                'Cubierta por su proyecto: ' || COALESCE(r.nombre, 'automatización'), NULL,
                jsonb_build_object('item_type', 'automation', 'automation_id', r.id, 'origin', 'project'));
        END IF;
    END LOOP;

    FOR r IN
        SELECT i.id, i.automation_id, a.nombre
        FROM public.service_coverage_items i
        LEFT JOIN public.automations a ON a.id = i.automation_id
        WHERE i.coverage_id = v_cov.id AND i.origin = 'project'
          AND NOT EXISTS (
              SELECT 1 FROM public.service_coverage_items pi
              WHERE pi.coverage_id = v_cov.id AND pi.item_type = 'project'
                AND a.project_id = pi.project_id AND a.scope = 'client' AND a.company_id = v_cov.company_id)
    LOOP
        DELETE FROM public.service_coverage_items WHERE id = r.id;
        v_changes := v_changes + 1;
        PERFORM public.service_coverage_log_event(v_cov.id, 'item_removed',
            'Deja de estar cubierta (ya no está vinculada a un proyecto cubierto): ' || COALESCE(r.nombre, 'automatización'), NULL,
            jsonb_build_object('item_type', 'automation', 'automation_id', r.automation_id, 'origin', 'project'));
    END LOOP;
    RETURN v_changes;
END;
$$;

-- Al añadir o quitar un PROYECTO de una cobertura.
CREATE OR REPLACE FUNCTION public.trg_service_coverage_project_item_changed()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.item_type = 'project' THEN
            PERFORM public.service_coverage_refresh_project_automations(OLD.coverage_id);
        END IF;
        RETURN OLD;
    END IF;
    IF NEW.item_type = 'project' THEN
        PERFORM public.service_coverage_refresh_project_automations(NEW.coverage_id);
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS service_coverage_items_project_refresh ON public.service_coverage_items;
CREATE TRIGGER service_coverage_items_project_refresh
    AFTER INSERT OR DELETE ON public.service_coverage_items
    FOR EACH ROW EXECUTE FUNCTION public.trg_service_coverage_project_item_changed();

-- Al vincular/desvincular una automatización de un proyecto (o cambiarla de cliente).
CREATE OR REPLACE FUNCTION public.trg_automation_project_link_changed()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cov uuid;
BEGIN
    FOR v_cov IN
        SELECT DISTINCT i.coverage_id FROM public.service_coverage_items i
        WHERE (i.item_type = 'project' AND i.project_id IN (NEW.project_id, CASE WHEN TG_OP = 'UPDATE' THEN OLD.project_id END))
           OR (i.origin = 'project' AND i.automation_id = NEW.id)
    LOOP
        PERFORM public.service_coverage_refresh_project_automations(v_cov);
    END LOOP;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS automations_project_coverage_refresh ON public.automations;
CREATE TRIGGER automations_project_coverage_refresh
    AFTER INSERT OR UPDATE OF project_id, company_id, scope ON public.automations
    FOR EACH ROW EXECUTE FUNCTION public.trg_automation_project_link_changed();

-- Al reactivar una cobertura (p. ej. contrato pausado → activo) se recalcula.
CREATE OR REPLACE FUNCTION public.trg_service_coverage_status_refresh()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.service_coverage_refresh_project_automations(NEW.id);
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS service_coverages_status_refresh ON public.service_coverages;
CREATE TRIGGER service_coverages_status_refresh
    AFTER UPDATE OF status ON public.service_coverages
    FOR EACH ROW WHEN (OLD.status IN ('cancelled', 'completed') AND NEW.status NOT IN ('cancelled', 'completed'))
    EXECUTE FUNCTION public.trg_service_coverage_status_refresh();

-- ---------------------------------------------------------------------
-- 3. Contrato → cobertura: todos los proyectos del contrato
-- ---------------------------------------------------------------------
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
    v_ends := COALESCE(v_mc.fecha_fin, CASE WHEN v_mc.cancel_at_period_end THEN v_mc.cancel_effective_at END);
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

-- ---------------------------------------------------------------------
-- 4. Quitar elementos: los derivados se gestionan desde el proyecto
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.remove_service_coverage_item(p_item_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_item public.service_coverage_items;
    v_name text;
BEGIN
    PERFORM public.require_current_worker_permission('service_coverage.manage');
    SELECT * INTO v_item FROM public.service_coverage_items WHERE id = p_item_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Elemento no encontrado'; END IF;
    IF v_item.origin = 'maintenance_contract' THEN
        RAISE EXCEPTION 'Este elemento viene del contrato de mantenimiento: cámbialo desde el contrato';
    END IF;
    IF v_item.origin = 'project' THEN
        RAISE EXCEPTION 'Esta automatización está cubierta porque está vinculada a un proyecto cubierto. Desvincúlala del proyecto (Automatizaciones → Clasificación) o quita el proyecto de la cobertura.';
    END IF;
    SELECT COALESCE(a.nombre, p.nombre, v_item.label) INTO v_name
    FROM (SELECT 1) d LEFT JOIN public.automations a ON a.id = v_item.automation_id LEFT JOIN public.projects p ON p.id = v_item.project_id;
    DELETE FROM public.service_coverage_items WHERE id = p_item_id;
    PERFORM public.service_coverage_log_event(v_item.coverage_id, 'item_removed', 'Excluido: ' || COALESCE(v_name, v_item.item_type), NULL,
        jsonb_build_object('item_type', v_item.item_type), public.current_worker_id());
END;
$$;

-- ---------------------------------------------------------------------
-- 5. classify_automation: los elementos derivados no bloquean
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.classify_automation(
    p_automation_id uuid, p_scope text, p_company_id uuid DEFAULT NULL, p_project_id uuid DEFAULT NULL
) RETURNS public.automations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old public.automations;
    v_new public.automations;
    v_company_name text;
    v_project_name text;
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:classify:' || auth.uid()::text, 120, 3600);
    IF p_scope NOT IN ('internal', 'client', 'unclassified') THEN
        RAISE EXCEPTION 'Ámbito no válido';
    END IF;
    IF p_scope = 'client' AND p_company_id IS NULL THEN
        RAISE EXCEPTION 'Selecciona el cliente de la automatización';
    END IF;
    IF p_scope = 'client' AND NOT EXISTS (SELECT 1 FROM public.companies WHERE id = p_company_id) THEN
        RAISE EXCEPTION 'La empresa no existe';
    END IF;
    IF p_scope <> 'client' AND p_project_id IS NOT NULL THEN
        RAISE EXCEPTION 'Solo las automatizaciones de cliente se vinculan a un proyecto';
    END IF;
    IF p_project_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.projects WHERE id = p_project_id AND company_id = p_company_id) THEN
        RAISE EXCEPTION 'El proyecto no pertenece a ese cliente';
    END IF;
    SELECT * INTO v_old FROM public.automations WHERE id = p_automation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;
    -- Al sacarla de un cliente no puede seguir en coberturas añadidas a mano o por
    -- contrato de ese cliente. Las derivadas de un proyecto se recalculan solas.
    IF v_old.company_id IS NOT NULL AND v_old.company_id IS DISTINCT FROM (CASE WHEN p_scope = 'client' THEN p_company_id END)
       AND EXISTS (SELECT 1 FROM public.service_coverage_items i WHERE i.automation_id = p_automation_id AND i.origin <> 'project') THEN
        RAISE EXCEPTION 'La automatización está incluida en una cobertura de mantenimiento o garantía del cliente actual. Quítala de la cobertura antes de reasignarla.';
    END IF;

    UPDATE public.automations SET
        scope = p_scope,
        company_id = CASE WHEN p_scope = 'client' THEN p_company_id END,
        project_id = CASE WHEN p_scope = 'client' THEN p_project_id END,
        classification_source = 'manual', classified_at = now(), classified_by = public.current_worker_id()
    WHERE id = p_automation_id
    RETURNING * INTO v_new;

    SELECT company_name INTO v_company_name FROM public.companies WHERE id = v_new.company_id;
    SELECT nombre INTO v_project_name FROM public.projects WHERE id = v_new.project_id;
    PERFORM public.automation_log_event(p_automation_id, v_new.connection_id, 'classified',
        CASE p_scope WHEN 'internal' THEN 'Clasificada como interna de Modira'
                     WHEN 'client' THEN 'Asignada a ' || COALESCE(v_company_name, 'cliente')
                                        || COALESCE(' · proyecto «' || v_project_name || '»', '')
                     ELSE 'Marcada como pendiente de clasificar' END,
        NULL,
        jsonb_build_object('from_scope', v_old.scope, 'to_scope', p_scope, 'from_company', v_old.company_id,
                           'to_company', v_new.company_id, 'from_project', v_old.project_id, 'project_id', v_new.project_id),
        'info', 'worker', public.current_worker_id());
    RETURN v_new;
END;
$$;

-- ---------------------------------------------------------------------
-- 6. Notas de los trabajadores en una cobertura
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.add_service_coverage_note(p_coverage_id uuid, p_note text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NOT (public.current_worker_has_permission('service_coverage.manage')
            OR public.current_worker_has_permission('service_coverage.time.log')) THEN
        PERFORM public.require_current_worker_permission('service_coverage.manage');
    END IF;
    PERFORM public.require_current_worker_permission('service_coverage.read');
    PERFORM public.enforce_security_rate_limit('coverage:note:' || auth.uid()::text, 120, 3600);
    IF p_note IS NULL OR char_length(btrim(p_note)) < 3 THEN
        RAISE EXCEPTION 'La nota debe tener al menos 3 caracteres';
    END IF;
    IF char_length(p_note) > 4000 THEN
        RAISE EXCEPTION 'La nota no puede superar los 4.000 caracteres';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.service_coverages WHERE id = p_coverage_id) THEN
        RAISE EXCEPTION 'Cobertura no encontrada';
    END IF;
    PERFORM public.service_coverage_log_event(p_coverage_id, 'note', 'Nota', btrim(p_note), '{}'::jsonb, public.current_worker_id());
END;
$$;

-- ---------------------------------------------------------------------
-- 7. Vistas de trazabilidad por proyecto y por empresa
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.service_trace_automation_json(p_automation_id uuid, p_with_coverages boolean)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT jsonb_build_object(
        'id', a.id, 'nombre', a.nombre, 'provider_code', a.provider_code, 'estado', a.estado,
        'health_status', a.health_status, 'external_active', a.external_active,
        'missing', a.external_missing_since IS NOT NULL, 'project_id', a.project_id, 'project_name', p.nombre,
        'last_execution_at', a.last_execution_at, 'last_execution_status', a.last_execution_status,
        'last_synced_at', a.last_synced_at, 'owner_name', w.display_name,
        'open_incidents', (SELECT count(*) FROM public.automation_incidents i WHERE i.automation_id = a.id AND i.status IN ('open', 'investigating')),
        'runs_7d', (SELECT count(*) FROM public.automation_runs r WHERE r.automation_id = a.id AND r.inicio > now() - interval '7 days'),
        'failures_7d', (SELECT count(*) FROM public.automation_runs r WHERE r.automation_id = a.id AND r.inicio > now() - interval '7 days' AND r.estado = 'error'),
        'covered_by', CASE WHEN p_with_coverages THEN COALESCE((
            SELECT jsonb_agg(jsonb_build_object('id', c.id, 'coverage_type', c.coverage_type, 'title', c.title, 'origin', i.origin,
                                                'lifecycle', public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on))
                             ORDER BY c.coverage_type, c.ends_on NULLS LAST)
            FROM public.service_coverage_items i JOIN public.service_coverages c ON c.id = i.coverage_id
            WHERE i.automation_id = a.id), '[]'::jsonb) END
    )
    FROM public.automations a
    LEFT JOIN public.projects p ON p.id = a.project_id
    LEFT JOIN public.workers w ON w.id = a.owner_worker_id
    WHERE a.id = p_automation_id;
$$;

CREATE OR REPLACE FUNCTION public.service_trace_coverage_json(p_coverage_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT jsonb_build_object(
        'id', s ->> 'id', 'coverage_type', s ->> 'coverage_type', 'origin', s ->> 'origin', 'title', s ->> 'title',
        'project_id', s -> 'project_id', 'project_name', s -> 'project_name',
        'maintenance_contract_id', s -> 'maintenance_contract_id', 'contract', s -> 'contract',
        'starts_on', s -> 'starts_on', 'ends_on', s -> 'ends_on', 'status', s -> 'status', 'lifecycle', s -> 'lifecycle',
        'days_to_end', s -> 'days_to_end', 'responsible_name', s -> 'responsible_name',
        'allowance_model', s -> 'allowance_model', 'allowance_period', s -> 'allowance_period',
        'automations_count', s -> 'automations_count', 'automations_failing', s -> 'automations_failing',
        'open_incidents', s -> 'open_incidents', 'tasks', s -> 'tasks', 'minutes_total', s -> 'minutes_total',
        'current_period', s -> 'current_period', 'last_activity_at', s -> 'last_activity_at',
        'projects', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) ORDER BY p.nombre)
                              FROM public.service_coverage_items i JOIN public.projects p ON p.id = i.project_id
                              WHERE i.coverage_id = (s ->> 'id')::uuid AND i.item_type = 'project'), '[]'::jsonb)
    )
    FROM (SELECT public.service_coverage_summary(p_coverage_id) AS s) x;
$$;

CREATE OR REPLACE FUNCTION public.get_project_service_trace(p_project_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_p public.projects;
    v_can_auto boolean;
    v_can_cov boolean;
BEGIN
    -- Cada sección se filtra por su permiso; basta con tener alguno de los tres
    -- (Comercial gestiona coberturas sin projects.read; Desarrollo, al revés).
    v_can_auto := public.current_worker_has_permission('automations.read');
    v_can_cov := public.current_worker_has_permission('service_coverage.read');
    IF NOT (v_can_auto OR v_can_cov) THEN
        PERFORM public.require_current_worker_permission('projects.read');
    END IF;
    SELECT * INTO v_p FROM public.projects WHERE id = p_project_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;

    RETURN jsonb_build_object(
        'project', jsonb_build_object('id', v_p.id, 'nombre', v_p.nombre, 'estado', v_p.estado, 'company_id', v_p.company_id,
                                      'company_name', (SELECT company_name FROM public.companies WHERE id = v_p.company_id)),
        'permissions', jsonb_build_object('automations', v_can_auto, 'coverages', v_can_cov,
                                          'classify', public.current_worker_has_permission('automations.update'),
                                          'manage_coverages', public.current_worker_has_permission('service_coverage.manage')),
        'automations', CASE WHEN v_can_auto THEN COALESCE((
            SELECT jsonb_agg(public.service_trace_automation_json(a.id, v_can_cov) ORDER BY a.nombre)
            FROM public.automations a WHERE a.project_id = v_p.id AND a.scope = 'client'), '[]'::jsonb) END,
        'unlinked_company_automations', CASE WHEN v_can_auto THEN (
            SELECT count(*) FROM public.automations a
            WHERE a.company_id = v_p.company_id AND a.scope = 'client' AND a.project_id IS NULL) END,
        'coverages', CASE WHEN v_can_cov THEN COALESCE((
            SELECT jsonb_agg(public.service_trace_coverage_json(c.id) ORDER BY c.coverage_type, c.starts_on DESC)
            FROM public.service_coverages c
            WHERE c.project_id = v_p.id
               OR EXISTS (SELECT 1 FROM public.service_coverage_items i WHERE i.coverage_id = c.id AND i.item_type = 'project' AND i.project_id = v_p.id)
        ), '[]'::jsonb) END
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.get_company_service_trace(p_company_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_c public.companies;
    v_can_auto boolean;
    v_can_cov boolean;
BEGIN
    v_can_auto := public.current_worker_has_permission('automations.read');
    v_can_cov := public.current_worker_has_permission('service_coverage.read');
    IF NOT (v_can_auto OR v_can_cov) THEN
        PERFORM public.require_current_worker_permission('companies.read');
    END IF;
    SELECT * INTO v_c FROM public.companies WHERE id = p_company_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Empresa no encontrada'; END IF;

    RETURN jsonb_build_object(
        'company', jsonb_build_object('id', v_c.id, 'company_name', v_c.company_name, 'company_code', v_c.company_code),
        'permissions', jsonb_build_object('automations', v_can_auto, 'coverages', v_can_cov,
                                          'classify', public.current_worker_has_permission('automations.update'),
                                          'manage_coverages', public.current_worker_has_permission('service_coverage.manage')),
        'projects', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', p.id, 'nombre', p.nombre, 'estado', p.estado,
                'automations', CASE WHEN v_can_auto THEN (SELECT count(*) FROM public.automations a WHERE a.project_id = p.id AND a.scope = 'client') END,
                'automations_failing', CASE WHEN v_can_auto THEN (SELECT count(*) FROM public.automations a WHERE a.project_id = p.id AND a.scope = 'client' AND a.health_status = 'failing') END,
                'coverages', CASE WHEN v_can_cov THEN COALESCE((
                    SELECT jsonb_agg(jsonb_build_object('id', c.id, 'coverage_type', c.coverage_type, 'title', c.title,
                                                        'lifecycle', public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on))
                                     ORDER BY c.coverage_type)
                    FROM public.service_coverages c
                    WHERE c.project_id = p.id
                       OR EXISTS (SELECT 1 FROM public.service_coverage_items i WHERE i.coverage_id = c.id AND i.item_type = 'project' AND i.project_id = p.id)
                ), '[]'::jsonb) END
            ) ORDER BY p.created_at DESC)
            FROM public.projects p WHERE p.company_id = v_c.id), '[]'::jsonb),
        'automations', CASE WHEN v_can_auto THEN COALESCE((
            SELECT jsonb_agg(public.service_trace_automation_json(a.id, v_can_cov) ORDER BY a.project_id NULLS FIRST, a.nombre)
            FROM public.automations a WHERE a.company_id = v_c.id AND a.scope = 'client'), '[]'::jsonb) END,
        'coverages', CASE WHEN v_can_cov THEN COALESCE((
            SELECT jsonb_agg(public.service_trace_coverage_json(c.id) ORDER BY c.coverage_type, c.starts_on DESC)
            FROM public.service_coverages c WHERE c.company_id = v_c.id), '[]'::jsonb) END
    );
END;
$$;

-- ---------------------------------------------------------------------
-- 8. Permisos de ejecución
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.service_coverage_refresh_project_automations(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_service_coverage_project_item_changed() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_automation_project_link_changed() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_service_coverage_status_refresh() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.sync_service_coverage_from_contract(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.service_trace_automation_json(uuid, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.service_trace_coverage_json(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.remove_service_coverage_item(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.classify_automation(uuid, text, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.add_service_coverage_note(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_project_service_trace(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_company_service_trace(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.remove_service_coverage_item(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.classify_automation(uuid, text, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.add_service_coverage_note(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_project_service_trace(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_company_service_trace(uuid) TO authenticated;

-- ---------------------------------------------------------------------
-- 9. Puesta al día: proyectos de todos los contratos y derivadas
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_id uuid;
BEGIN
    FOR v_id IN SELECT id FROM public.maintenance_contracts LOOP
        PERFORM public.sync_service_coverage_from_contract(v_id);
    END LOOP;
    FOR v_id IN SELECT id FROM public.service_coverages LOOP
        PERFORM public.service_coverage_refresh_project_automations(v_id);
    END LOOP;
END;
$$;

COMMIT;
