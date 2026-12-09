-- =============================================================================
-- 238 · Ajustes de la garantía de activación (PROMPT, punto 1.12).
--   - La garantía (y cualquier cobertura con el proyecto como elemento) incluye solo las
--     automatizaciones de cliente CONFIRMADAS del proyecto (235): una propuesta por
--     etiqueta no queda cubierta hasta que alguien la confirma.
--   - Al confirmar una asignación se recalculan las coberturas del proyecto.
--   - La garantía creada al activar el servicio lleva status_reason
--     «Activación del servicio del proyecto».
-- Sin cambios de datos: hoy no hay automatizaciones (tabla vacía) ni activaciones.
-- Reversión: docs/propuestas/reversion-236-237.md (sección 238)
-- =============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.service_coverage_refresh_project_automations(p_coverage_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
            AND a.client_assignment_confirmed_at IS NOT NULL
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
                AND a.project_id = pi.project_id AND a.scope = 'client' AND a.company_id = v_cov.company_id
                AND a.client_assignment_confirmed_at IS NOT NULL)
    LOOP
        DELETE FROM public.service_coverage_items WHERE id = r.id;
        v_changes := v_changes + 1;
        PERFORM public.service_coverage_log_event(v_cov.id, 'item_removed',
            'Deja de estar cubierta (ya no está vinculada a un proyecto cubierto): ' || COALESCE(r.nombre, 'automatización'), NULL,
            jsonb_build_object('item_type', 'automation', 'automation_id', r.automation_id, 'origin', 'project'));
    END LOOP;
    RETURN v_changes;
END;
$function$;

DROP TRIGGER IF EXISTS automations_project_coverage_refresh ON public.automations;
CREATE TRIGGER automations_project_coverage_refresh
    AFTER INSERT OR UPDATE OF project_id, company_id, scope, client_assignment_confirmed_at ON public.automations
    FOR EACH ROW EXECUTE FUNCTION public.trg_automation_project_link_changed();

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
            coverage_type, origin, company_id, project_id, title, conditions, starts_on, ends_on, status, status_reason,
            allowance_model, allowance_period, terms_snapshot, created_by, updated_by)
        VALUES (
            'warranty', 'project_activation', v_project.company_id, p_project_id,
            left('Garantía · ' || v_project.nombre, 200),
            'Garantía de 90 días naturales desde la activación del servicio. Cubre la corrección de defectos de lo entregado; no incluye cambios ni ampliaciones.',
            v_today, v_today + 89,
            'active', 'Activación del servicio del proyecto', 'none', 'coverage_term',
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

NOTIFY pgrst, 'reload schema';

COMMIT;
