-- =============================================================================
-- 237 · Activación del servicio y garantía automática de 90 días.
-- PROMPT_automatizaciones_cliente.md, Fase 1, puntos 1.11 y 1.12, con las decisiones
-- 2 (activar con facturas pendientes, con motivo) y 4 (proyectos anteriores) de 1.6.
--
-- Aprobado → En servicio solo por Dirección con activate_project_service. Crea (o
-- vincula, si ya existe una garantía manual vigente) la garantía de 90 días naturales
-- desde la fecha de activación. Nada se aplica a proyectos existentes.
-- Reversión: docs/propuestas/reversion-236-237.md
-- =============================================================================
BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Nuevo origen de cobertura y unicidad de la garantía de activación
-- -----------------------------------------------------------------------------
ALTER TABLE public.service_coverages DROP CONSTRAINT IF EXISTS service_coverages_origin_check;
ALTER TABLE public.service_coverages ADD CONSTRAINT service_coverages_origin_check
    CHECK (origin IN ('maintenance_contract', 'manual', 'project_activation'));
DO $$ BEGIN
    ALTER TABLE public.service_coverages ADD CONSTRAINT service_coverages_activation_is_warranty
        CHECK (origin <> 'project_activation' OR (coverage_type = 'warranty' AND project_id IS NOT NULL));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE UNIQUE INDEX IF NOT EXISTS service_coverages_activation_warranty_uidx
    ON public.service_coverages (project_id)
    WHERE coverage_type = 'warranty' AND origin = 'project_activation';

-- -----------------------------------------------------------------------------
-- 2. Registro de activaciones
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.project_service_activations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id uuid NOT NULL UNIQUE REFERENCES public.projects(id) ON DELETE CASCADE,
    company_id uuid REFERENCES public.companies(id) ON DELETE SET NULL,
    activated_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    activated_at timestamptz NOT NULL DEFAULT now(),
    activation_date date NOT NULL,
    hosting_tier_snapshot text NOT NULL CHECK (hosting_tier_snapshot IN ('none', 'basic', 'professional', 'advanced')),
    warranty_coverage_id uuid REFERENCES public.service_coverages(id) ON DELETE SET NULL,
    warranty_linked_existing boolean NOT NULL DEFAULT false,
    hosting_billing_status text NOT NULL CHECK (hosting_billing_status IN ('not_applicable', 'included_in_maintenance', 'pending_setup', 'active')),
    unpaid_invoices jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(unpaid_invoices) = 'array'),
    unpaid_invoices_reason text CHECK (unpaid_invoices_reason IS NULL OR char_length(unpaid_invoices_reason) <= 2000),
    note text CHECK (note IS NULL OR char_length(note) <= 2000),
    approval_method_snapshot text,
    CONSTRAINT project_service_activations_unpaid_reason CHECK (jsonb_array_length(unpaid_invoices) = 0 OR unpaid_invoices_reason IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS project_service_activations_company_idx ON public.project_service_activations (company_id);
CREATE INDEX IF NOT EXISTS project_service_activations_activated_by_idx ON public.project_service_activations (activated_by);
CREATE INDEX IF NOT EXISTS project_service_activations_warranty_idx ON public.project_service_activations (warranty_coverage_id);
ALTER TABLE public.project_service_activations ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS project_service_activations_worker_select ON public.project_service_activations;
CREATE POLICY project_service_activations_worker_select ON public.project_service_activations
    FOR SELECT TO authenticated
    USING (public.current_user_is_worker() AND public.current_worker_has_permission('projects.read'));
REVOKE ALL ON public.project_service_activations FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.project_service_activations TO authenticated;
GRANT ALL ON public.project_service_activations TO service_role;
COMMENT ON TABLE public.project_service_activations IS 'Una fila por proyecto activado (Aprobado → En servicio). Guarda la modalidad de hosting, la garantía creada o vinculada y, si había facturas del proyecto sin pagar, cuáles eran y el motivo de Dirección para activar igualmente. hosting_billing_status pending_setup = la Fase 4 debe crear la facturación del hosting.';

-- -----------------------------------------------------------------------------
-- 3. Vista previa para Dirección
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.project_unpaid_invoices(p_project_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', i.id, 'numero_factura', i.numero_factura, 'estado', i.estado,
                                                 'fecha_vencimiento', i.fecha_vencimiento) ORDER BY i.fecha_vencimiento NULLS LAST), '[]'::jsonb)
    FROM public.invoices i
    WHERE i.project_id = p_project_id AND i.estado IN ('pendiente', 'vencida');
$$;
REVOKE ALL ON FUNCTION public.project_unpaid_invoices(uuid) FROM PUBLIC, anon, authenticated;

-- Garantía manual vigente del proyecto (para vincularla en lugar de duplicarla).
CREATE OR REPLACE FUNCTION public.project_existing_warranty(p_project_id uuid)
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT c.id FROM public.service_coverages c
    WHERE c.coverage_type = 'warranty' AND c.status IN ('scheduled', 'active')
      AND (c.project_id = p_project_id
           OR EXISTS (SELECT 1 FROM public.service_coverage_items i
                      WHERE i.coverage_id = c.id AND i.item_type = 'project' AND i.project_id = p_project_id))
    ORDER BY (c.origin = 'project_activation') DESC, c.starts_on DESC
    LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.project_existing_warranty(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.company_has_active_maintenance(p_company_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT p_company_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.maintenance_contracts mc WHERE mc.company_id = p_company_id AND mc.estado = 'activo');
$$;
REVOKE ALL ON FUNCTION public.company_has_active_maintenance(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_project_activation_preview(p_project_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_today date := public.madrid_today();
    v_unpaid jsonb;
    v_existing uuid;
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección activa el servicio' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;
    v_unpaid := public.project_unpaid_invoices(p_project_id);
    v_existing := public.project_existing_warranty(p_project_id);
    RETURN jsonb_build_object(
        'project_id', p_project_id,
        'estado', v_project.estado,
        'can_activate', v_project.estado = 'Aprobado' AND v_project.hosting_tier IS NOT NULL,
        'blocking_reason', CASE
            WHEN v_project.estado <> 'Aprobado' THEN 'El proyecto debe estar Aprobado'
            WHEN v_project.hosting_tier IS NULL THEN 'Fija antes la modalidad de hosting' END,
        'hosting_tier', v_project.hosting_tier,
        'approval_method', v_project.approval_method,
        'activation_date', v_today,
        'warranty_ends_on', v_today + 89,
        'existing_warranty_id', v_existing,
        'has_active_maintenance', public.company_has_active_maintenance(v_project.company_id),
        'unpaid_invoices', v_unpaid,
        'reason_required', jsonb_array_length(v_unpaid) > 0);
END;
$$;
REVOKE ALL ON FUNCTION public.get_project_activation_preview(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_project_activation_preview(uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. Activación
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.activate_project_service(
    p_project_id uuid, p_unpaid_reason text DEFAULT NULL, p_note text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_existing public.project_service_activations;
    v_me uuid := public.current_worker_id();
    v_today date := public.madrid_today();
    v_unpaid jsonb;
    v_reason text := NULLIF(btrim(COALESCE(p_unpaid_reason, '')), '');
    v_note text := NULLIF(btrim(COALESCE(p_note, '')), '');
    v_warranty uuid;
    v_linked boolean := false;
    v_billing text;
    v_activation public.project_service_activations;
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección activa el servicio' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('projects:direction_transition:' || auth.uid()::text, 60, 3600);
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;

    -- Idempotente: una segunda llamada devuelve la activación existente.
    SELECT * INTO v_existing FROM public.project_service_activations WHERE project_id = p_project_id;
    IF FOUND THEN
        RETURN jsonb_build_object('project_id', p_project_id, 'already_active', true, 'activation_id', v_existing.id,
            'warranty_coverage_id', v_existing.warranty_coverage_id, 'activation_date', v_existing.activation_date,
            'hosting_billing_status', v_existing.hosting_billing_status);
    END IF;

    IF v_project.estado <> 'Aprobado' THEN
        RAISE EXCEPTION 'Solo se activa el servicio de un proyecto Aprobado (estado actual: %)', v_project.estado;
    END IF;
    IF v_project.company_id IS NULL THEN RAISE EXCEPTION 'El proyecto no tiene empresa cliente'; END IF;
    IF v_project.hosting_tier IS NULL THEN RAISE EXCEPTION 'Fija la modalidad de hosting antes de activar el servicio'; END IF;
    IF v_note IS NOT NULL AND char_length(v_note) > 2000 THEN RAISE EXCEPTION 'La nota no puede superar 2000 caracteres'; END IF;

    -- Decisión 2: con facturas del proyecto sin pagar, motivo obligatorio.
    v_unpaid := public.project_unpaid_invoices(p_project_id);
    IF jsonb_array_length(v_unpaid) > 0 AND (v_reason IS NULL OR char_length(v_reason) < 10) THEN
        RAISE EXCEPTION 'El proyecto tiene % factura(s) sin pagar. Explica por qué activas el servicio igualmente (mínimo 10 caracteres).',
            jsonb_array_length(v_unpaid);
    END IF;
    IF v_reason IS NOT NULL AND char_length(v_reason) > 2000 THEN RAISE EXCEPTION 'El motivo no puede superar 2000 caracteres'; END IF;

    -- Garantía: vincular la manual vigente o crear la de 90 días naturales.
    v_warranty := public.project_existing_warranty(p_project_id);
    IF v_warranty IS NOT NULL THEN
        v_linked := true;
        PERFORM public.service_coverage_log_event(v_warranty, 'linked_to_activation',
            'Garantía vinculada a la activación del servicio', NULL,
            jsonb_build_object('project_id', p_project_id, 'activation_date', v_today), v_me);
    ELSE
        INSERT INTO public.service_coverages (
            coverage_type, origin, company_id, project_id, title, conditions, starts_on, ends_on, status,
            allowance_model, allowance_period, terms_snapshot, created_by, updated_by)
        VALUES (
            'warranty', 'project_activation', v_project.company_id, p_project_id,
            left('Garantía · ' || v_project.nombre, 200),
            'Garantía de 90 días naturales desde la activación del servicio. Cubre la corrección de defectos de lo entregado; no incluye cambios ni ampliaciones.',
            v_today, v_today + 89,
            'active', 'none', 'coverage_term',
            jsonb_build_object('source', 'project_activation', 'days', 90, 'activation_date', v_today,
                               'hosting_tier', v_project.hosting_tier, 'approval_method', v_project.approval_method),
            v_me, v_me)
        RETURNING id INTO v_warranty;
        INSERT INTO public.service_coverage_items (coverage_id, item_type, project_id, created_by)
        VALUES (v_warranty, 'project', p_project_id, v_me);
        PERFORM public.ensure_service_coverage_periods(v_warranty);
        PERFORM public.service_coverage_log_event(v_warranty, 'created', 'Garantía creada al activar el servicio', NULL,
            jsonb_build_object('starts_on', v_today, 'ends_on', v_today + 89, 'project_id', p_project_id), v_me);
    END IF;

    v_billing := CASE
        WHEN v_project.hosting_tier = 'none' THEN 'not_applicable'
        WHEN public.company_has_active_maintenance(v_project.company_id) THEN 'included_in_maintenance'
        ELSE 'pending_setup' END;

    INSERT INTO public.project_service_activations (
        project_id, company_id, activated_by, activation_date, hosting_tier_snapshot, warranty_coverage_id,
        warranty_linked_existing, hosting_billing_status, unpaid_invoices, unpaid_invoices_reason, note, approval_method_snapshot)
    VALUES (
        p_project_id, v_project.company_id, v_me, v_today, v_project.hosting_tier, v_warranty,
        v_linked, v_billing, v_unpaid, CASE WHEN jsonb_array_length(v_unpaid) > 0 THEN v_reason END, v_note, v_project.approval_method)
    RETURNING * INTO v_activation;

    PERFORM public.project_set_transition('activate', COALESCE(v_reason, v_note));
    UPDATE public.projects SET estado = 'En servicio', in_service_at = now(), in_service_by = v_me
    WHERE id = p_project_id RETURNING * INTO v_project;
    PERFORM public.project_set_transition(NULL);

    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
    VALUES (auth.uid(), v_project.company_id, 'project.service_activated', 'project', p_project_id,
            'Servicio activado',
            jsonb_build_object('activation_id', v_activation.id, 'warranty_coverage_id', v_warranty,
                               'warranty_linked_existing', v_linked, 'hosting_tier', v_project.hosting_tier,
                               'hosting_billing_status', v_billing, 'unpaid_invoices', v_unpaid,
                               'unpaid_invoices_reason', v_activation.unpaid_invoices_reason));

    PERFORM public.notify_project_client_users(p_project_id,
        'Tu servicio está activo: «' || v_project.nombre || '»',
        'Desde hoy el proyecto está en servicio. Tienes garantía hasta el '
            || to_char((SELECT ends_on FROM public.service_coverages WHERE id = v_warranty), 'DD/MM/YYYY')
            || '. Si algo falla, escríbenos desde Soporte.',
        jsonb_build_object('event', 'project_service_activated', 'coverage_id', v_warranty),
        'service_activated:' || p_project_id);

    RETURN jsonb_build_object('project_id', p_project_id, 'already_active', false, 'activation_id', v_activation.id,
        'warranty_coverage_id', v_warranty, 'warranty_linked_existing', v_linked, 'activation_date', v_today,
        'hosting_billing_status', v_billing, 'unpaid_invoices', v_unpaid);
END;
$$;
REVOKE ALL ON FUNCTION public.activate_project_service(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.activate_project_service(uuid, text, text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 5. Lista de proyectos anteriores al ciclo (decisión 4)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.list_legacy_projects()
RETURNS TABLE (project_id uuid, nombre text, estado text, company_id uuid, company_name text,
               fecha_fin timestamptz, updated_at timestamptz, unpaid_invoices jsonb)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT p.id, p.nombre, p.estado, p.company_id, c.company_name, p.fecha_fin, p.updated_at,
           public.project_unpaid_invoices(p.id)
    FROM public.projects p
    LEFT JOIN public.companies c ON c.id = p.company_id
    WHERE (p.estado = 'Entregado' OR (p.estado = 'Completado' AND p.closure_type IS NULL))
      AND NOT EXISTS (SELECT 1 FROM public.project_delivery_acceptances a WHERE a.project_id = p.id)
    ORDER BY p.updated_at DESC;
END;
$$;
REVOKE ALL ON FUNCTION public.list_legacy_projects() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_legacy_projects() TO authenticated;

-- -----------------------------------------------------------------------------
-- 6. Funciones existentes que listan estados
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_project_scope_draft(p_project_id uuid, p_content_snapshot jsonb)
 RETURNS project_scope_versions
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_project public.projects%ROWTYPE;
    v_current_status text;
    v_next_version integer;
    v_result public.project_scope_versions%ROWTYPE;
BEGIN
    IF auth.uid() IS NULL OR NOT public.current_user_is_worker() THEN
        RAISE EXCEPTION 'Se requiere un trabajador autenticado.'
            USING ERRCODE = '42501';
    END IF;

    PERFORM public.require_current_worker_permission('projects.update');

    IF p_project_id IS NULL
       OR p_content_snapshot IS NULL
       OR jsonb_typeof(p_content_snapshot) <> 'object'
       OR pg_column_size(p_content_snapshot) > 262144 THEN
        RAISE EXCEPTION 'El proyecto y un alcance JSON válido de hasta 256 KiB son obligatorios.';
    END IF;

    SELECT * INTO v_project
    FROM public.projects
    WHERE id = p_project_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe el proyecto indicado.';
    END IF;

    IF v_project.estado IN ('Entregado', 'Aprobación pendiente', 'Aprobado', 'En servicio', 'Completado') THEN
        RAISE EXCEPTION 'No se puede crear o modificar el alcance de un proyecto finalizado.';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.project_scope_versions
        WHERE project_id = p_project_id AND status = 'draft'
    ) THEN
        RAISE EXCEPTION 'Ya existe un borrador del alcance para este proyecto.';
    END IF;

    SELECT status INTO v_current_status
    FROM public.project_scope_versions
    WHERE project_id = p_project_id AND is_current = true
    FOR UPDATE;

    IF v_current_status IS NOT NULL
       AND v_current_status NOT IN ('changes_requested', 'accepted') THEN
        RAISE EXCEPTION 'No se puede crear una versión nueva mientras la versión vigente espera respuesta del cliente.';
    END IF;

    SELECT COALESCE(MAX(version_number), 0) + 1
    INTO v_next_version
    FROM public.project_scope_versions
    WHERE project_id = p_project_id;

    INSERT INTO public.project_scope_versions (
        project_id, version_number, status, content_snapshot, created_by
    )
    VALUES (
        p_project_id, v_next_version, 'draft', p_content_snapshot, auth.uid()
    )
    RETURNING * INTO v_result;

    RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_worker_calendar(p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_me UUID;
    v_is_direction BOOLEAN;
    v_tz CONSTANT TEXT := 'Europe/Madrid';
    v_clients BOOLEAN;
    v_companies BOOLEAN;
    v_internal BOOLEAN;
    v_ptasks BOOLEAN;
    v_milestones BOOLEAN;
    v_projects BOOLEAN;
    v_quotations BOOLEAN;
    v_invoices BOOLEAN;
    v_maintenance BOOLEAN;
    v_proposals BOOLEAN;
    v_hr BOOLEAN;
    v_result JSONB;
BEGIN
    IF auth.uid() IS NULL OR NOT public.current_user_is_worker() THEN
        RAISE EXCEPTION 'Acceso denegado: se requiere un trabajador activo' USING ERRCODE = '42501';
    END IF;
    v_me := public.internal_task_current_worker_id();
    IF v_me IS NULL THEN
        RAISE EXCEPTION 'Acceso denegado: se requiere un trabajador activo' USING ERRCODE = '42501';
    END IF;
    IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN
        RAISE EXCEPTION 'Rango de fechas no válido' USING ERRCODE = '22023';
    END IF;
    IF p_to - p_from > 186 THEN
        RAISE EXCEPTION 'El rango no puede superar 186 días' USING ERRCODE = '22023';
    END IF;

    PERFORM public.enforce_security_rate_limit('calendar:read:' || auth.uid()::TEXT, 300, 600);

    v_is_direction := public.internal_task_current_worker_is_direction();
    v_clients      := public.current_worker_has_permission('clients.read');
    v_companies    := public.current_worker_has_permission('companies.read');
    v_internal     := public.current_worker_has_permission('internal_tasks.read');
    v_ptasks       := public.current_worker_has_permission('project_tasks.read');
    v_milestones   := public.current_worker_has_permission('project_milestones.read');
    v_projects     := public.current_worker_has_permission('projects.read');
    v_quotations   := public.current_worker_has_permission('quotations.read');
    v_invoices     := public.current_worker_has_permission('invoices.read');
    v_maintenance  := public.current_worker_has_permission('maintenance.read');
    v_proposals    := public.current_worker_has_permission('maintenance_proposals.read');
    v_hr           := public.current_worker_has_permission('hr.read');

    WITH events AS (
        SELECT
            'internal_task:' || t.id AS id, 'internal_task' AS type, t.title AS title, NULL::TEXT AS subtitle,
            (t.due_at AT TIME ZONE v_tz)::DATE AS start_date, NULL::DATE AS end_date, t.due_at AS at,
            t.status AS status, (t.status IN ('completed', 'cancelled')) AS is_done, t.priority AS priority,
            t.assigned_to_worker_id AS worker_id, NULL::UUID AS company_id, '/employee/tasks/' || t.id AS href
        FROM public.internal_tasks t
        WHERE v_internal
          AND t.due_at IS NOT NULL
          AND (t.due_at AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to
          AND (
              v_is_direction
              OR t.assigned_to_worker_id = v_me
              OR EXISTS (SELECT 1 FROM public.internal_task_user_access a WHERE a.task_id = t.id AND a.worker_id = v_me)
              OR EXISTS (
                  SELECT 1
                  FROM public.internal_task_role_access tra
                  JOIN public.worker_role_assignments wra ON wra.role_id = tra.role_id
                  JOIN public.worker_roles wr ON wr.id = tra.role_id
                  WHERE tra.task_id = t.id AND wra.worker_auth_user_id = auth.uid() AND wr.is_active = TRUE
              )
          )
        UNION ALL
        SELECT 'project_task:' || t.id, 'project_task', t.title, pr.nombre,
            (t.due_at AT TIME ZONE v_tz)::DATE, NULL::DATE, t.due_at, t.status,
            (t.status IN ('completed', 'cancelled')), t.priority, t.assigned_to_worker_id, pr.company_id,
            '/employee/project-tasks/' || t.id
        FROM public.project_tasks t
        JOIN public.projects pr ON pr.id = t.project_id
        WHERE v_ptasks
          AND t.due_at IS NOT NULL
          AND (t.due_at AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to
          AND public.current_worker_can_view_project_task(t.id)
        UNION ALL
        SELECT 'milestone:' || m.id, 'milestone', m.nombre, pr.nombre,
            (m.fecha_prevista AT TIME ZONE v_tz)::DATE, NULL::DATE, NULL::TIMESTAMPTZ, m.estado,
            (m.estado = 'completado' OR m.completed_at IS NOT NULL), NULL::TEXT, NULL::UUID, pr.company_id,
            '/employee/projects/' || pr.id
        FROM public.project_milestones m
        JOIN public.projects pr ON pr.id = m.project_id
        WHERE v_milestones
          AND m.fecha_prevista IS NOT NULL
          AND (m.fecha_prevista AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'project_end:' || pr.id, 'project_end', pr.nombre, NULL::TEXT,
            (pr.fecha_fin AT TIME ZONE v_tz)::DATE, NULL::DATE, NULL::TIMESTAMPTZ, pr.estado,
            (pr.estado IN ('Entregado', 'Aprobación pendiente', 'Aprobado', 'En servicio', 'Completado')), NULL::TEXT, NULL::UUID, pr.company_id,
            '/employee/projects/' || pr.id
        FROM public.projects pr
        WHERE v_projects
          AND pr.fecha_fin IS NOT NULL
          AND (pr.fecha_fin AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'project_changes:' || pr.id, 'project_changes_deadline', pr.nombre, NULL::TEXT,
            (pr.change_requests_deadline AT TIME ZONE v_tz)::DATE, NULL::DATE, pr.change_requests_deadline, pr.estado,
            (pr.estado IN ('Entregado', 'Aprobación pendiente', 'Aprobado', 'En servicio', 'Completado')), NULL::TEXT, NULL::UUID, pr.company_id,
            '/employee/projects/' || pr.id
        FROM public.projects pr
        WHERE v_projects
          AND pr.change_requests_enabled = TRUE
          AND pr.change_requests_deadline IS NOT NULL
          AND (pr.change_requests_deadline AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'quotation:' || q.id, 'quotation_expiry',
            COALESCE(NULLIF(BTRIM(q.titulo), ''), q.numero_presupuesto, 'Presupuesto'), q.numero_presupuesto,
            (q.fecha_validez AT TIME ZONE v_tz)::DATE, NULL::DATE, NULL::TIMESTAMPTZ, q.estado::TEXT,
            FALSE, NULL::TEXT, NULL::UUID, q.company_id, '/employee/quotations/' || q.id
        FROM public.quotations q
        WHERE v_quotations
          AND q.estado = 'Pendiente'
          AND q.fecha_validez IS NOT NULL
          AND (q.fecha_validez AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'invoice:' || i.id, 'invoice_due', COALESCE(NULLIF(BTRIM(i.numero_factura), ''), 'Factura'), NULL::TEXT,
            (i.fecha_vencimiento AT TIME ZONE v_tz)::DATE, NULL::DATE, NULL::TIMESTAMPTZ, i.estado,
            FALSE, NULL::TEXT, NULL::UUID, i.company_id, '/employee/billing/' || i.id
        FROM public.invoices i
        WHERE v_invoices
          AND i.estado IN ('pendiente', 'vencida')
          AND i.fecha_vencimiento IS NOT NULL
          AND (i.fecha_vencimiento AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'maintenance_invoice:' || mi.id, 'maintenance_invoice_due',
            COALESCE(mi.serie || '-' || mi.numero::TEXT, 'Factura de mantenimiento'), NULL::TEXT,
            mi.fecha_vencimiento, NULL::DATE, NULL::TIMESTAMPTZ, mi.estado,
            FALSE, NULL::TEXT, NULL::UUID, mi.company_id, '/employee/maintenance/contract/' || mi.maintenance_contract_id
        FROM public.maintenance_invoices mi
        WHERE v_maintenance
          AND mi.estado IN ('pendiente', 'vencida')
          AND mi.fecha_vencimiento BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'maintenance_renewal:' || mc.id,
            CASE WHEN mc.cancel_at_period_end THEN 'maintenance_end' ELSE 'maintenance_renewal' END,
            mc.nombre_plan, NULL::TEXT, mc.current_period_end, NULL::DATE, NULL::TIMESTAMPTZ, mc.estado,
            FALSE, NULL::TEXT, NULL::UUID, mc.company_id, '/employee/maintenance/contract/' || mc.id
        FROM public.maintenance_contracts mc
        WHERE v_maintenance
          AND mc.estado = 'activo'
          AND mc.current_period_end BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'maintenance_proposal:' || mp.id, 'maintenance_proposal_expiry',
            COALESCE(NULLIF(BTRIM(mp.titulo), ''), 'Propuesta de mantenimiento'), NULL::TEXT,
            mp.quoted_valid_until, NULL::DATE, NULL::TIMESTAMPTZ, mp.status,
            FALSE, NULL::TEXT, NULL::UUID, mp.company_id, '/employee/maintenance/proposal/' || mp.id
        FROM public.maintenance_custom_proposals mp
        WHERE v_proposals
          AND mp.quoted_valid_until IS NOT NULL
          AND mp.status NOT IN ('accepted', 'rejected', 'cancelled', 'expired', 'draft')
          AND mp.quoted_valid_until BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'holiday:' || h.holiday_date, 'holiday', h.name, NULL::TEXT, h.holiday_date, NULL::DATE,
            NULL::TIMESTAMPTZ, NULL::TEXT, FALSE, NULL::TEXT, NULL::UUID, NULL::UUID, NULL::TEXT
        FROM public.hr_holidays h
        WHERE h.holiday_date BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'leave:' || l.id,
            CASE WHEN l.worker_id = v_me THEN 'my_leave' ELSE 'team_leave' END,
            CASE
                WHEN l.worker_id = v_me OR v_hr THEN l.leave_type
                WHEN l.leave_type = 'vacation' THEN 'vacation'
                ELSE 'absence'
            END,
            NULL::TEXT, l.start_date, l.end_date, NULL::TIMESTAMPTZ,
            CASE WHEN l.half_day THEN 'half_day' ELSE 'full_day' END,
            FALSE, NULL::TEXT, l.worker_id, NULL::UUID,
            CASE
                WHEN l.worker_id = v_me THEN '/employee/me'
                WHEN v_hr THEN '/employee/hr/' || l.worker_id
                ELSE '/employee/me'
            END
        FROM public.hr_leave_requests l
        WHERE l.status = 'approved'
          AND l.start_date <= p_to
          AND l.end_date >= p_from
          AND (l.worker_id = v_me OR v_hr OR public.hr_is_manager_of(l.worker_id))
        UNION ALL
        SELECT 'contract_end:' || c.id, 'contract_end', 'Fin de contrato', NULL::TEXT, c.end_date, NULL::DATE,
            NULL::TIMESTAMPTZ, c.status, FALSE, NULL::TEXT, c.worker_id, NULL::UUID, '/employee/hr/' || c.worker_id
        FROM public.hr_contracts c
        WHERE v_hr AND c.status = 'active' AND c.end_date BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'trial_end:' || c.id, 'trial_end', 'Fin del periodo de prueba', NULL::TEXT, c.trial_period_end, NULL::DATE,
            NULL::TIMESTAMPTZ, c.status, FALSE, NULL::TEXT, c.worker_id, NULL::UUID, '/employee/hr/' || c.worker_id
        FROM public.hr_contracts c
        WHERE v_hr AND c.status = 'active' AND c.trial_period_end BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'certification:' || tr.id, 'certification_expiry', tr.title, NULL::TEXT, tr.expires_on, NULL::DATE,
            NULL::TIMESTAMPTZ, tr.status, FALSE, NULL::TEXT, tr.worker_id, NULL::UUID,
            CASE WHEN tr.worker_id = v_me THEN '/employee/me' ELSE '/employee/hr/' || tr.worker_id END
        FROM public.hr_trainings tr
        WHERE (v_hr OR tr.worker_id = v_me)
          AND tr.status <> 'cancelled'
          AND tr.expires_on BETWEEN p_from AND p_to
        UNION ALL
        SELECT 'lifecycle:' || lt.id, 'lifecycle_task', lt.title, lt.process, lt.due_date, NULL::DATE,
            NULL::TIMESTAMPTZ, CASE WHEN lt.is_done THEN 'done' ELSE 'pending' END, lt.is_done, NULL::TEXT,
            lt.worker_id, NULL::UUID, '/employee/hr/' || lt.worker_id
        FROM public.hr_lifecycle_tasks lt
        WHERE v_hr AND lt.due_date BETWEEN p_from AND p_to
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', e.id,
            'type', e.type,
            'title', e.title,
            'subtitle', e.subtitle,
            'start_date', e.start_date,
            'end_date', e.end_date,
            'at', e.at,
            'status', e.status,
            'is_done', e.is_done,
            'priority', e.priority,
            'worker_id', e.worker_id,
            'worker_name', CASE WHEN e.worker_id IS NULL THEN NULL ELSE public.hr_worker_name(e.worker_id) END,
            'is_mine', (e.worker_id = v_me),
            'company_name', CASE WHEN v_companies OR v_clients THEN co.company_name END,
            'href', e.href
        )
        ORDER BY e.start_date, e.at NULLS LAST, e.title
    ), '[]'::JSONB)
    INTO v_result
    FROM events e
    LEFT JOIN public.companies co ON co.id = e.company_id;

    RETURN jsonb_build_object('from', p_from, 'to', p_to, 'worker_id', v_me, 'events', v_result);
END;
$function$;

NOTIFY pgrst, 'reload schema';

COMMIT;
