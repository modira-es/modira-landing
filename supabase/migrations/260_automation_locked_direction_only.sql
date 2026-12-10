-- 260: Decisión D1 (2026-12-10). En una automatización con la asignación
-- confirmada (bloqueada), solo Dirección cambia cualquier cosa: cliente,
-- proyecto, visibilidad para el cliente, fecha de instalación, complejidad y
-- la ficha (nombre, descripción, para qué sirve, tecnología, responsable,
-- criticidad, estado y frecuencia).
--
-- Hasta ahora (235), sin ser Dirección y con automations.update se podía
-- cambiar la complejidad, la visibilidad, la fecha de instalación, la ficha y
-- el proyecto dentro del mismo cliente. Ver docs/qa/verificacion-funcional
-- (matriz-crm.md, D1).
--
-- Cómo:
--   1. Trigger BEFORE UPDATE automations_guard_locked_direction_only. Mira quién
--      actúa (el trabajador de la sesión, auth.uid()), no el rol de la base de
--      datos, así que vale también dentro de las RPC SECURITY DEFINER
--      (set_automation_complexity, set_automation_client_settings,
--      update_automation_profile y automation_apply_assignment). No afecta a la
--      sincronización (service_role, sin trabajador), al cron ni a la salud
--      (health_*, last_*), que no son columnas protegidas.
--   2. classify_automation: sin la excepción «mismo cliente, otro proyecto».
--      Un trabajador que no es Dirección recibe el mensaje claro antes de llegar
--      al trigger.
--   3. request_automation_assignment_change: ya se puede pedir a Dirección un
--      cambio de proyecto dentro del mismo cliente (antes se rechazaba porque
--      se hacía directo). Solo se rechaza si el destino es idéntico.
--
-- Reversión: DROP TRIGGER automations_guard_locked_direction_only ON public.automations;
--   DROP FUNCTION public.automations_guard_locked_direction_only();
--   y volver a crear classify_automation y request_automation_assignment_change
--   desde la 235.
--
-- Los precios live de Stripe pasan a la migración 261.

-- ---------------------------------------------------------------------------
-- 1. Guarda
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.automations_guard_locked_direction_only()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NOT public.automation_assignment_is_locked(OLD) THEN
        RETURN NEW;
    END IF;
    IF (NEW.scope, NEW.company_id, NEW.project_id, NEW.client_visible, NEW.installed_on, NEW.complexity,
        NEW.nombre, NEW.descripcion, NEW.purpose, NEW.technology, NEW.owner_worker_id, NEW.criticality,
        NEW.estado, NEW.frecuencia, NEW.client_assignment_confirmed_at, NEW.client_assignment_confirmed_by)
       IS NOT DISTINCT FROM
       (OLD.scope, OLD.company_id, OLD.project_id, OLD.client_visible, OLD.installed_on, OLD.complexity,
        OLD.nombre, OLD.descripcion, OLD.purpose, OLD.technology, OLD.owner_worker_id, OLD.criticality,
        OLD.estado, OLD.frecuencia, OLD.client_assignment_confirmed_at, OLD.client_assignment_confirmed_by) THEN
        RETURN NEW;
    END IF;
    -- Sin trabajador en la sesión (sincronización, cron, service_role) no se aplica.
    IF public.current_worker_id() IS NULL OR public.current_worker_is_direction() THEN
        RETURN NEW;
    END IF;
    RAISE EXCEPTION 'La asignación de esta automatización está confirmada: solo Dirección puede cambiar sus datos (cliente, proyecto, visibilidad, complejidad y ficha). Pídeselo a Dirección.'
        USING ERRCODE = '42501';
END;
$$;
REVOKE ALL ON FUNCTION public.automations_guard_locked_direction_only() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS automations_guard_locked_direction_only ON public.automations;
CREATE TRIGGER automations_guard_locked_direction_only
    BEFORE UPDATE ON public.automations
    FOR EACH ROW EXECUTE FUNCTION public.automations_guard_locked_direction_only();

-- ---------------------------------------------------------------------------
-- 2. classify_automation: bloqueada = solo Dirección, también el proyecto
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.classify_automation(
    p_automation_id uuid,
    p_scope text,
    p_company_id uuid DEFAULT NULL,
    p_project_id uuid DEFAULT NULL
)
RETURNS public.automations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old public.automations;
    v_same_client boolean;
    v_event text := 'classified';
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:classify:' || auth.uid()::text, 120, 3600);
    PERFORM public.automation_validate_assignment_target(p_scope, p_company_id, p_project_id);

    SELECT * INTO v_old FROM public.automations WHERE id = p_automation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;

    IF public.automation_assignment_is_locked(v_old) THEN
        IF NOT public.current_worker_is_direction() THEN
            RAISE EXCEPTION 'La asignación de esta automatización está confirmada: solo Dirección puede cambiar el cliente o el proyecto. Pídeselo a Dirección.'
                USING ERRCODE = '42501';
        END IF;
        -- Mismo cliente (solo cambia el proyecto): se conserva el evento normal.
        v_same_client := v_old.scope = p_scope
                         AND v_old.company_id IS NOT DISTINCT FROM (CASE WHEN p_scope = 'client' THEN p_company_id END);
        IF NOT v_same_client THEN
            v_event := 'reassigned_by_direction';
        END IF;
    END IF;

    RETURN public.automation_apply_assignment(v_old, p_scope, p_company_id, p_project_id, v_event,
        CASE WHEN v_event = 'reassigned_by_direction' THEN 'Cambio directo de una asignación confirmada, hecho por Dirección.' END,
        '{}'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION public.classify_automation(uuid, text, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.classify_automation(uuid, text, uuid, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. request_automation_assignment_change: también para cambiar de proyecto
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.request_automation_assignment_change(
    p_automation_id uuid,
    p_to_scope text,
    p_to_company_id uuid,
    p_to_project_id uuid,
    p_reason text
)
RETURNS public.automation_assignment_change_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_auto public.automations;
    v_req public.automation_assignment_change_requests;
    v_to_company uuid := CASE WHEN p_to_scope = 'client' THEN p_to_company_id END;
    v_to_project uuid := CASE WHEN p_to_scope = 'client' THEN p_to_project_id END;
    v_reason text := btrim(COALESCE(p_reason, ''));
    v_requester text;
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:assignment_request:' || auth.uid()::text, 20, 3600);
    IF char_length(v_reason) < 10 OR char_length(v_reason) > 2000 THEN
        RAISE EXCEPTION 'Explica el motivo del cambio (entre 10 y 2000 caracteres)';
    END IF;
    PERFORM public.automation_validate_assignment_target(p_to_scope, v_to_company, v_to_project);

    SELECT * INTO v_auto FROM public.automations WHERE id = p_automation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;
    IF NOT public.automation_assignment_is_locked(v_auto) THEN
        RAISE EXCEPTION 'La asignación no está confirmada: puedes cambiarla directamente sin solicitud';
    END IF;
    IF v_auto.scope = p_to_scope AND v_auto.company_id IS NOT DISTINCT FROM v_to_company
       AND v_auto.project_id IS NOT DISTINCT FROM v_to_project THEN
        RAISE EXCEPTION 'El destino coincide con la asignación actual';
    END IF;
    IF EXISTS (SELECT 1 FROM public.automation_assignment_change_requests
               WHERE automation_id = p_automation_id AND status = 'pending') THEN
        RAISE EXCEPTION 'Ya hay una solicitud pendiente para esta automatización';
    END IF;

    INSERT INTO public.automation_assignment_change_requests (
        automation_id, requested_by, from_scope, from_company_id, from_project_id,
        to_scope, to_company_id, to_project_id, reason)
    VALUES (p_automation_id, public.current_worker_id(), v_auto.scope, v_auto.company_id, v_auto.project_id,
            p_to_scope, v_to_company, v_to_project, v_reason)
    RETURNING * INTO v_req;

    PERFORM public.automation_log_event(p_automation_id, v_auto.connection_id, 'assignment_change_requested',
        'Solicitado cambio de asignación', v_reason,
        jsonb_build_object('request_id', v_req.id, 'to_scope', p_to_scope, 'to_company', v_to_company, 'to_project', v_to_project),
        'info', 'worker', public.current_worker_id());

    SELECT display_name INTO v_requester FROM public.workers WHERE id = v_req.requested_by;
    PERFORM public.notify_direction_workers('automation',
        'Solicitud de cambio de asignación de una automatización',
        COALESCE(v_requester, 'Un trabajador') || ' pide cambiar la asignación de «' || v_auto.nombre || '». Motivo: ' || v_reason,
        jsonb_build_object('automation_id', p_automation_id, 'request_id', v_req.id, 'event', 'automation_assignment_change_requested'));
    RETURN v_req;
END;
$$;
REVOKE ALL ON FUNCTION public.request_automation_assignment_change(uuid, text, uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_automation_assignment_change(uuid, text, uuid, uuid, text) TO authenticated;
