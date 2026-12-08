-- =============================================================================
-- 235 · Asignación de automatizaciones: visibilidad, confirmación, bloqueo,
--       solicitudes de cambio y complejidad interna.
-- PROMPT_automatizaciones_cliente.md, Fase 1, puntos 1.1 a 1.5.
--
-- Qué hace (todo aditivo; no borra ni renombra nada):
--   * automations: client_visible, client_assignment_confirmed_at/_by,
--     installed_on y complexity (dato interno; no factura nada).
--   * La etiqueta "cliente-<prefijo>" de n8n solo PROPONE el cliente; hasta que un
--     trabajador la confirma, el cliente no la ve. "modira-auxiliar" la oculta.
--   * Bloqueo: una asignación confirmada (de cliente o interna) solo la cambia
--     Dirección. El resto de trabajadores pide el cambio con una solicitud.
--     Mover la automatización a otro proyecto del MISMO cliente sigue permitido.
--   * Trigger de guarda: las columnas de asignación, visibilidad y complejidad no
--     se pueden escribir con un UPDATE/INSERT directo desde la API (la política
--     automations_rbac_update lo permitía); solo mediante las RPC.
--   * get_client_service_overview(): solo automatizaciones visibles y confirmadas.
--   * get_automations_registry(): devuelve los campos nuevos al CRM.
-- Reversión: docs/propuestas/reversion-235.md
-- =============================================================================
BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Columnas nuevas
-- -----------------------------------------------------------------------------
ALTER TABLE public.automations
    ADD COLUMN IF NOT EXISTS client_visible boolean NOT NULL DEFAULT true,
    ADD COLUMN IF NOT EXISTS client_assignment_confirmed_at timestamptz,
    ADD COLUMN IF NOT EXISTS client_assignment_confirmed_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS installed_on date,
    ADD COLUMN IF NOT EXISTS complexity text;

DO $$ BEGIN
    ALTER TABLE public.automations ADD CONSTRAINT automations_complexity_check
        CHECK (complexity IS NULL OR complexity IN ('basic', 'professional', 'advanced'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
    ALTER TABLE public.automations ADD CONSTRAINT automations_confirmation_requires_scope
        CHECK (client_assignment_confirmed_at IS NULL OR scope IN ('client', 'internal'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE INDEX IF NOT EXISTS automations_confirmed_by_idx ON public.automations (client_assignment_confirmed_by)
    WHERE client_assignment_confirmed_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS automations_pending_assignment_idx ON public.automations (scope)
    WHERE client_assignment_confirmed_at IS NULL;

COMMENT ON COLUMN public.automations.client_visible IS
    'false oculta al cliente workflows auxiliares (subworkflows, gestores de errores). La ingesta lo pone a false solo al crear, con la etiqueta modira-auxiliar; después lo decide el CRM.';
COMMENT ON COLUMN public.automations.client_assignment_confirmed_at IS
    'Momento en que un trabajador confirmó la clasificación (cliente o interna). NULL = propuesta (etiqueta o carpeta) o sin clasificar. Una automatización de cliente sin confirmar no se muestra al cliente. Confirmada = bloqueada: solo Dirección la cambia.';
COMMENT ON COLUMN public.automations.installed_on IS
    'Fecha de puesta en producción. Si es NULL se muestra external_created_at::date.';
COMMENT ON COLUMN public.automations.complexity IS
    'Complejidad interna (basic, professional, advanced). No factura: la factura sale de la modalidad de hosting del proyecto. La sincronización nunca la escribe. Cambios solo con set_automation_complexity (historial en automation_complexity_changes).';

-- Relleno: las clasificadas a mano hoy ya son visibles para el cliente; se dan
-- por confirmadas para no ocultar nada. Las propuestas por etiqueta o carpeta
-- quedan pendientes de confirmar.
UPDATE public.automations
SET client_assignment_confirmed_at = COALESCE(classified_at, created_at),
    client_assignment_confirmed_by = classified_by
WHERE classification_source = 'manual'
  AND scope IN ('client', 'internal')
  AND client_assignment_confirmed_at IS NULL;

-- -----------------------------------------------------------------------------
-- 2. Guarda de columnas gobernadas frente a escrituras directas desde la API
-- -----------------------------------------------------------------------------
-- Las RPC son SECURITY DEFINER (current_user = propietario), así que esta guarda
-- solo actúa sobre INSERT/UPDATE hechos directamente con el rol de la API.
CREATE OR REPLACE FUNCTION public.automations_guard_governed_columns()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF current_user NOT IN ('authenticated', 'anon') THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.complexity IS NOT NULL THEN
            RAISE EXCEPTION 'La complejidad se fija con set_automation_complexity' USING ERRCODE = '42501';
        END IF;
        -- Un alta manual en el CRM es una asignación explícita: queda confirmada.
        IF NEW.scope IN ('client', 'internal') THEN
            NEW.classification_source := 'manual';
            NEW.classified_at := now();
            NEW.classified_by := public.current_worker_id();
            NEW.client_assignment_confirmed_at := now();
            NEW.client_assignment_confirmed_by := public.current_worker_id();
        ELSE
            NEW.client_assignment_confirmed_at := NULL;
            NEW.client_assignment_confirmed_by := NULL;
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.scope IS DISTINCT FROM OLD.scope
       OR NEW.company_id IS DISTINCT FROM OLD.company_id
       OR NEW.project_id IS DISTINCT FROM OLD.project_id
       OR NEW.classification_source IS DISTINCT FROM OLD.classification_source
       OR NEW.classified_at IS DISTINCT FROM OLD.classified_at
       OR NEW.classified_by IS DISTINCT FROM OLD.classified_by
       OR NEW.client_assignment_confirmed_at IS DISTINCT FROM OLD.client_assignment_confirmed_at
       OR NEW.client_assignment_confirmed_by IS DISTINCT FROM OLD.client_assignment_confirmed_by
       OR NEW.client_visible IS DISTINCT FROM OLD.client_visible
       OR NEW.installed_on IS DISTINCT FROM OLD.installed_on
       OR NEW.complexity IS DISTINCT FROM OLD.complexity THEN
        RAISE EXCEPTION 'La asignación, la visibilidad y la complejidad de una automatización solo se cambian con sus RPC'
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.automations_guard_governed_columns() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS automations_guard_governed_columns ON public.automations;
CREATE TRIGGER automations_guard_governed_columns
    BEFORE INSERT OR UPDATE ON public.automations
    FOR EACH ROW EXECUTE FUNCTION public.automations_guard_governed_columns();

-- -----------------------------------------------------------------------------
-- 3. Utilidades internas (sin EXECUTE para la API)
-- -----------------------------------------------------------------------------
-- Avisa a todos los trabajadores activos con el rol de Dirección activo.
CREATE OR REPLACE FUNCTION public.notify_direction_workers(p_tipo text, p_title text, p_message text, p_metadata jsonb)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_count integer;
BEGIN
    INSERT INTO public.notifications (user_id, tipo, titulo, mensaje, metadata)
    SELECT DISTINCT w.auth_user_id, p_tipo, left(p_title, 200), left(p_message, 2000), p_metadata
    FROM public.workers w
    JOIN public.worker_role_assignments wra ON wra.worker_auth_user_id = w.auth_user_id
    JOIN public.worker_roles wr ON wr.id = wra.role_id AND wr.is_active AND wr.code = 'direction'
    WHERE w.is_active;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;
REVOKE ALL ON FUNCTION public.notify_direction_workers(text, text, text, jsonb) FROM PUBLIC, anon, authenticated;

-- Valida un destino de asignación (mismas reglas que classify_automation en la 224).
CREATE OR REPLACE FUNCTION public.automation_validate_assignment_target(p_scope text, p_company_id uuid, p_project_id uuid)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF p_scope IS NULL OR p_scope NOT IN ('internal', 'client', 'unclassified') THEN
        RAISE EXCEPTION 'Ámbito no válido';
    END IF;
    IF p_scope = 'client' AND p_company_id IS NULL THEN
        RAISE EXCEPTION 'Selecciona el cliente de la automatización';
    END IF;
    IF p_scope = 'client' AND NOT EXISTS (SELECT 1 FROM public.companies WHERE id = p_company_id) THEN
        RAISE EXCEPTION 'La empresa no existe';
    END IF;
    IF p_scope <> 'client' AND p_company_id IS NOT NULL THEN
        RAISE EXCEPTION 'Solo las automatizaciones de cliente tienen empresa';
    END IF;
    IF p_scope <> 'client' AND p_project_id IS NOT NULL THEN
        RAISE EXCEPTION 'Solo las automatizaciones de cliente se vinculan a un proyecto';
    END IF;
    IF p_project_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.projects WHERE id = p_project_id AND company_id = p_company_id) THEN
        RAISE EXCEPTION 'El proyecto no pertenece a ese cliente';
    END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.automation_validate_assignment_target(text, uuid, uuid) FROM PUBLIC, anon, authenticated;

-- ¿Está bloqueada la asignación? (confirmada como cliente o interna)
CREATE OR REPLACE FUNCTION public.automation_assignment_is_locked(p_automation public.automations)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT p_automation.scope IN ('client', 'internal') AND p_automation.client_assignment_confirmed_at IS NOT NULL;
$$;
REVOKE ALL ON FUNCTION public.automation_assignment_is_locked(public.automations) FROM PUBLIC, anon, authenticated;

-- Aplica una asignación ya validada y autorizada. El llamador tiene la fila
-- bloqueada con FOR UPDATE y pasa la versión anterior.
CREATE OR REPLACE FUNCTION public.automation_apply_assignment(
    p_old public.automations,
    p_scope text,
    p_company_id uuid,
    p_project_id uuid,
    p_event_type text,
    p_event_detail text,
    p_event_data jsonb
)
RETURNS public.automations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_new public.automations;
    v_company uuid := CASE WHEN p_scope = 'client' THEN p_company_id END;
    v_project uuid := CASE WHEN p_scope = 'client' THEN p_project_id END;
    v_same_assignment boolean;
    v_company_name text;
    v_project_name text;
    v_worker uuid := public.current_worker_id();
BEGIN
    -- 224: al sacarla de un cliente no puede seguir en coberturas añadidas a mano
    -- o por contrato de ese cliente. Las derivadas de un proyecto se recalculan.
    IF p_old.company_id IS NOT NULL AND p_old.company_id IS DISTINCT FROM v_company
       AND EXISTS (SELECT 1 FROM public.service_coverage_items i WHERE i.automation_id = p_old.id AND i.origin <> 'project') THEN
        RAISE EXCEPTION 'La automatización está incluida en una cobertura de mantenimiento o garantía del cliente actual. Quítala de la cobertura antes de reasignarla.';
    END IF;

    -- Misma asignación (mismo ámbito y cliente) ya confirmada: se conserva la
    -- confirmación original; solo cambia el proyecto si procede.
    v_same_assignment := p_old.scope = p_scope AND p_old.company_id IS NOT DISTINCT FROM v_company
                         AND p_old.client_assignment_confirmed_at IS NOT NULL;

    UPDATE public.automations SET
        scope = p_scope,
        company_id = v_company,
        project_id = v_project,
        classification_source = CASE WHEN v_same_assignment THEN classification_source ELSE 'manual' END,
        classified_at = CASE WHEN v_same_assignment THEN classified_at ELSE now() END,
        classified_by = CASE WHEN v_same_assignment THEN classified_by ELSE v_worker END,
        client_assignment_confirmed_at = CASE WHEN p_scope = 'unclassified' THEN NULL
                                              WHEN v_same_assignment THEN client_assignment_confirmed_at
                                              ELSE now() END,
        client_assignment_confirmed_by = CASE WHEN p_scope = 'unclassified' THEN NULL
                                              WHEN v_same_assignment THEN client_assignment_confirmed_by
                                              ELSE v_worker END
    WHERE id = p_old.id
    RETURNING * INTO v_new;

    SELECT company_name INTO v_company_name FROM public.companies WHERE id = v_new.company_id;
    SELECT nombre INTO v_project_name FROM public.projects WHERE id = v_new.project_id;
    PERFORM public.automation_log_event(p_old.id, v_new.connection_id, p_event_type,
        CASE p_scope WHEN 'internal' THEN 'Clasificada como interna de Modira'
                     WHEN 'client' THEN 'Asignada a ' || COALESCE(v_company_name, 'cliente')
                                        || COALESCE(' · proyecto «' || v_project_name || '»', '')
                     ELSE 'Marcada como pendiente de clasificar' END,
        p_event_detail,
        jsonb_build_object('from_scope', p_old.scope, 'to_scope', p_scope, 'from_company', p_old.company_id,
                           'to_company', v_new.company_id, 'from_project', p_old.project_id, 'project_id', v_new.project_id,
                           'was_confirmed', p_old.client_assignment_confirmed_at IS NOT NULL,
                           'confirmed', v_new.client_assignment_confirmed_at IS NOT NULL)
            || COALESCE(p_event_data, '{}'::jsonb),
        CASE WHEN p_event_type = 'classified' THEN 'info' ELSE 'warning' END,
        'worker', v_worker);
    RETURN v_new;
END;
$$;
REVOKE ALL ON FUNCTION public.automation_apply_assignment(public.automations, text, uuid, uuid, text, text, jsonb) FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 4. classify_automation con regla de bloqueo (misma firma que la 224)
-- -----------------------------------------------------------------------------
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
    v_is_direction boolean;
    v_same_client boolean;
    v_event text := 'classified';
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:classify:' || auth.uid()::text, 120, 3600);
    PERFORM public.automation_validate_assignment_target(p_scope, p_company_id, p_project_id);

    SELECT * INTO v_old FROM public.automations WHERE id = p_automation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;

    -- Mismo ámbito y mismo cliente (solo cambia el proyecto, o nada): no cambia
    -- quién ve la automatización, así que no está bloqueado.
    v_same_client := v_old.scope = p_scope
                     AND v_old.company_id IS NOT DISTINCT FROM (CASE WHEN p_scope = 'client' THEN p_company_id END);

    IF public.automation_assignment_is_locked(v_old) AND NOT v_same_client THEN
        v_is_direction := public.current_worker_is_direction();
        IF NOT v_is_direction THEN
            RAISE EXCEPTION 'La asignación de esta automatización está confirmada. Solicita el cambio a Dirección.'
                USING ERRCODE = '42501';
        END IF;
        v_event := 'reassigned_by_direction';
    END IF;

    RETURN public.automation_apply_assignment(v_old, p_scope, p_company_id, p_project_id, v_event,
        CASE WHEN v_event = 'reassigned_by_direction' THEN 'Cambio directo de una asignación confirmada, hecho por Dirección.' END,
        '{}'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION public.classify_automation(uuid, text, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.classify_automation(uuid, text, uuid, uuid) TO authenticated;

-- Confirma una propuesta (etiqueta o carpeta) sin cambiarla.
CREATE OR REPLACE FUNCTION public.confirm_automation_assignment(p_automation_id uuid)
RETURNS public.automations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old public.automations;
    v_new public.automations;
    v_company_name text;
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:classify:' || auth.uid()::text, 120, 3600);
    SELECT * INTO v_old FROM public.automations WHERE id = p_automation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;
    IF v_old.scope = 'unclassified' THEN
        RAISE EXCEPTION 'La automatización está sin clasificar: asígnala a un cliente o como interna';
    END IF;
    IF v_old.client_assignment_confirmed_at IS NOT NULL THEN
        RETURN v_old;  -- ya confirmada: idempotente
    END IF;
    IF v_old.scope = 'client' AND v_old.project_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.projects WHERE id = v_old.project_id AND company_id = v_old.company_id) THEN
        RAISE EXCEPTION 'El proyecto no pertenece a ese cliente';
    END IF;

    UPDATE public.automations SET
        client_assignment_confirmed_at = now(),
        client_assignment_confirmed_by = public.current_worker_id()
    WHERE id = p_automation_id
    RETURNING * INTO v_new;

    SELECT company_name INTO v_company_name FROM public.companies WHERE id = v_new.company_id;
    PERFORM public.automation_log_event(p_automation_id, v_new.connection_id, 'assignment_confirmed',
        CASE v_new.scope WHEN 'client' THEN 'Asignación a ' || COALESCE(v_company_name, 'cliente') || ' confirmada'
                         ELSE 'Clasificación interna confirmada' END,
        'Propuesta por ' || CASE v_old.classification_source WHEN 'tag' THEN 'etiqueta' WHEN 'folder' THEN 'carpeta' ELSE v_old.classification_source END || '.',
        jsonb_build_object('scope', v_new.scope, 'company_id', v_new.company_id, 'source', v_old.classification_source),
        'info', 'worker', public.current_worker_id());
    RETURN v_new;
END;
$$;
REVOKE ALL ON FUNCTION public.confirm_automation_assignment(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.confirm_automation_assignment(uuid) TO authenticated;

-- Visibilidad para el cliente y fecha de instalación (el nombre viene de n8n).
CREATE OR REPLACE FUNCTION public.set_automation_client_settings(
    p_automation_id uuid,
    p_client_visible boolean DEFAULT NULL,
    p_installed_on date DEFAULT NULL,
    p_clear_installed_on boolean DEFAULT false
)
RETURNS public.automations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old public.automations;
    v_new public.automations;
    v_changes jsonb := '{}'::jsonb;
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:profile:' || auth.uid()::text, 120, 3600);
    IF p_installed_on IS NOT NULL AND (p_installed_on < DATE '2000-01-01'
         OR p_installed_on > (now() AT TIME ZONE 'Europe/Madrid')::date + 366) THEN
        RAISE EXCEPTION 'Fecha de instalación no válida';
    END IF;
    SELECT * INTO v_old FROM public.automations WHERE id = p_automation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;

    UPDATE public.automations SET
        client_visible = COALESCE(p_client_visible, client_visible),
        installed_on = CASE WHEN p_clear_installed_on THEN NULL ELSE COALESCE(p_installed_on, installed_on) END
    WHERE id = p_automation_id
    RETURNING * INTO v_new;

    IF v_new.client_visible IS DISTINCT FROM v_old.client_visible THEN
        v_changes := v_changes || jsonb_build_object('client_visible', jsonb_build_array(v_old.client_visible, v_new.client_visible));
    END IF;
    IF v_new.installed_on IS DISTINCT FROM v_old.installed_on THEN
        v_changes := v_changes || jsonb_build_object('installed_on', jsonb_build_array(v_old.installed_on, v_new.installed_on));
    END IF;
    IF v_changes <> '{}'::jsonb THEN
        PERFORM public.automation_log_event(p_automation_id, v_new.connection_id, 'client_settings_updated',
            CASE WHEN v_new.client_visible IS DISTINCT FROM v_old.client_visible
                 THEN CASE WHEN v_new.client_visible THEN 'Visible para el cliente' ELSE 'Oculta al cliente' END
                 ELSE 'Fecha de instalación actualizada' END,
            NULL, v_changes, 'info', 'worker', public.current_worker_id());
    END IF;
    RETURN v_new;
END;
$$;
REVOKE ALL ON FUNCTION public.set_automation_client_settings(uuid, boolean, date, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_automation_client_settings(uuid, boolean, date, boolean) TO authenticated;

-- -----------------------------------------------------------------------------
-- 5. Solicitudes de cambio de asignación (patrón de la 091)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.automation_assignment_change_requests (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    automation_id uuid NOT NULL REFERENCES public.automations(id) ON DELETE CASCADE,
    requested_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    from_scope text NOT NULL CHECK (from_scope IN ('internal', 'client', 'unclassified')),
    from_company_id uuid REFERENCES public.companies(id) ON DELETE SET NULL,
    from_project_id uuid REFERENCES public.projects(id) ON DELETE SET NULL,
    to_scope text NOT NULL CHECK (to_scope IN ('internal', 'client', 'unclassified')),
    to_company_id uuid REFERENCES public.companies(id) ON DELETE SET NULL,
    to_project_id uuid REFERENCES public.projects(id) ON DELETE SET NULL,
    reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 10 AND 2000),
    status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'cancelled')),
    decided_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    decided_at timestamptz,
    decision_note text CHECK (decision_note IS NULL OR char_length(decision_note) <= 2000),
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT automation_assignment_cr_decided CHECK ((status = 'pending') = (decided_at IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS automation_assignment_cr_one_pending
    ON public.automation_assignment_change_requests (automation_id) WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS automation_assignment_cr_status_idx ON public.automation_assignment_change_requests (status, created_at DESC);
CREATE INDEX IF NOT EXISTS automation_assignment_cr_requested_by_idx ON public.automation_assignment_change_requests (requested_by);
CREATE INDEX IF NOT EXISTS automation_assignment_cr_decided_by_idx ON public.automation_assignment_change_requests (decided_by);
CREATE INDEX IF NOT EXISTS automation_assignment_cr_from_company_idx ON public.automation_assignment_change_requests (from_company_id);
CREATE INDEX IF NOT EXISTS automation_assignment_cr_to_company_idx ON public.automation_assignment_change_requests (to_company_id);
CREATE INDEX IF NOT EXISTS automation_assignment_cr_from_project_idx ON public.automation_assignment_change_requests (from_project_id);
CREATE INDEX IF NOT EXISTS automation_assignment_cr_to_project_idx ON public.automation_assignment_change_requests (to_project_id);

ALTER TABLE public.automation_assignment_change_requests ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS automation_assignment_cr_worker_select ON public.automation_assignment_change_requests;
CREATE POLICY automation_assignment_cr_worker_select ON public.automation_assignment_change_requests
    FOR SELECT TO authenticated
    USING (public.current_user_is_worker() AND public.current_worker_has_permission('automations.read'));
REVOKE ALL ON public.automation_assignment_change_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.automation_assignment_change_requests TO authenticated;
GRANT ALL ON public.automation_assignment_change_requests TO service_role;
COMMENT ON TABLE public.automation_assignment_change_requests IS
    'Solicitudes para cambiar el cliente o la clasificación de una automatización confirmada. Las decide Dirección. Escritura solo por RPC.';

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
    IF v_auto.scope = p_to_scope AND v_auto.company_id IS NOT DISTINCT FROM v_to_company THEN
        RAISE EXCEPTION 'El destino coincide con la asignación actual. Para cambiar de proyecto dentro del mismo cliente no hace falta solicitud.';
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
        'Solicitud de cambio de cliente de una automatización',
        COALESCE(v_requester, 'Un trabajador') || ' pide cambiar la asignación de «' || v_auto.nombre || '». Motivo: ' || v_reason,
        jsonb_build_object('automation_id', p_automation_id, 'request_id', v_req.id, 'event', 'automation_assignment_change_requested'));
    RETURN v_req;
END;
$$;
REVOKE ALL ON FUNCTION public.request_automation_assignment_change(uuid, text, uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_automation_assignment_change(uuid, text, uuid, uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.approve_automation_assignment_change(p_request_id uuid, p_note text DEFAULT NULL)
RETURNS public.automation_assignment_change_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_req public.automation_assignment_change_requests;
    v_auto public.automations;
    v_note text := NULLIF(btrim(COALESCE(p_note, '')), '');
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección decide las solicitudes de cambio de asignación' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('automations:assignment_decide:' || auth.uid()::text, 60, 3600);
    IF v_note IS NOT NULL AND char_length(v_note) > 2000 THEN RAISE EXCEPTION 'La nota no puede superar 2000 caracteres'; END IF;

    SELECT * INTO v_req FROM public.automation_assignment_change_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud no encontrada'; END IF;
    IF v_req.status <> 'pending' THEN RAISE EXCEPTION 'La solicitud ya está decidida'; END IF;

    SELECT * INTO v_auto FROM public.automations WHERE id = v_req.automation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;
    IF v_auto.scope IS DISTINCT FROM v_req.from_scope
       OR v_auto.company_id IS DISTINCT FROM v_req.from_company_id
       OR v_auto.project_id IS DISTINCT FROM v_req.from_project_id THEN
        RAISE EXCEPTION 'La asignación de la automatización ha cambiado desde que se pidió. Revísala y recházala o pide una nueva solicitud.';
    END IF;
    PERFORM public.automation_validate_assignment_target(v_req.to_scope, v_req.to_company_id, v_req.to_project_id);

    PERFORM public.automation_apply_assignment(v_auto, v_req.to_scope, v_req.to_company_id, v_req.to_project_id,
        'assignment_change_approved', COALESCE('Nota de Dirección: ' || v_note, 'Solicitud aprobada por Dirección.'),
        jsonb_build_object('request_id', v_req.id));

    UPDATE public.automation_assignment_change_requests SET
        status = 'approved', decided_by = public.current_worker_id(), decided_at = now(), decision_note = v_note
    WHERE id = p_request_id
    RETURNING * INTO v_req;

    IF v_req.requested_by IS NOT NULL AND v_req.requested_by IS DISTINCT FROM public.current_worker_id() THEN
        PERFORM public.notify_workers(v_req.requested_by, NULL, 'automation',
            'Cambio de asignación aprobado',
            'Dirección ha aprobado tu solicitud sobre «' || v_auto.nombre || '».' || COALESCE(' Nota: ' || v_note, ''),
            jsonb_build_object('automation_id', v_auto.id, 'request_id', v_req.id, 'event', 'automation_assignment_change_approved'));
    END IF;
    RETURN v_req;
END;
$$;
REVOKE ALL ON FUNCTION public.approve_automation_assignment_change(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_automation_assignment_change(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.reject_automation_assignment_change(p_request_id uuid, p_note text)
RETURNS public.automation_assignment_change_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_req public.automation_assignment_change_requests;
    v_auto public.automations;
    v_note text := btrim(COALESCE(p_note, ''));
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección decide las solicitudes de cambio de asignación' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('automations:assignment_decide:' || auth.uid()::text, 60, 3600);
    IF char_length(v_note) < 3 OR char_length(v_note) > 2000 THEN
        RAISE EXCEPTION 'Indica el motivo del rechazo (entre 3 y 2000 caracteres)';
    END IF;
    SELECT * INTO v_req FROM public.automation_assignment_change_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud no encontrada'; END IF;
    IF v_req.status <> 'pending' THEN RAISE EXCEPTION 'La solicitud ya está decidida'; END IF;

    UPDATE public.automation_assignment_change_requests SET
        status = 'rejected', decided_by = public.current_worker_id(), decided_at = now(), decision_note = v_note
    WHERE id = p_request_id
    RETURNING * INTO v_req;

    SELECT * INTO v_auto FROM public.automations WHERE id = v_req.automation_id;
    PERFORM public.automation_log_event(v_req.automation_id, v_auto.connection_id, 'assignment_change_rejected',
        'Solicitud de cambio de asignación rechazada', v_note,
        jsonb_build_object('request_id', v_req.id), 'info', 'worker', public.current_worker_id());
    IF v_req.requested_by IS NOT NULL AND v_req.requested_by IS DISTINCT FROM public.current_worker_id() THEN
        PERFORM public.notify_workers(v_req.requested_by, NULL, 'automation',
            'Cambio de asignación rechazado',
            'Dirección ha rechazado tu solicitud sobre «' || COALESCE(v_auto.nombre, 'la automatización') || '». Motivo: ' || v_note,
            jsonb_build_object('automation_id', v_req.automation_id, 'request_id', v_req.id, 'event', 'automation_assignment_change_rejected'));
    END IF;
    RETURN v_req;
END;
$$;
REVOKE ALL ON FUNCTION public.reject_automation_assignment_change(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reject_automation_assignment_change(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.cancel_automation_assignment_change(p_request_id uuid)
RETURNS public.automation_assignment_change_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_req public.automation_assignment_change_requests;
    v_conn uuid;
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:assignment_request:' || auth.uid()::text, 20, 3600);
    SELECT * INTO v_req FROM public.automation_assignment_change_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud no encontrada'; END IF;
    IF v_req.requested_by IS DISTINCT FROM public.current_worker_id() THEN
        RAISE EXCEPTION 'Solo quien creó la solicitud puede cancelarla' USING ERRCODE = '42501';
    END IF;
    IF v_req.status <> 'pending' THEN RAISE EXCEPTION 'La solicitud ya está decidida'; END IF;
    UPDATE public.automation_assignment_change_requests SET status = 'cancelled', decided_by = public.current_worker_id(), decided_at = now()
    WHERE id = p_request_id RETURNING * INTO v_req;
    SELECT connection_id INTO v_conn FROM public.automations WHERE id = v_req.automation_id;
    PERFORM public.automation_log_event(v_req.automation_id, v_conn, 'assignment_change_cancelled',
        'Solicitud de cambio de asignación cancelada', NULL,
        jsonb_build_object('request_id', v_req.id), 'info', 'worker', public.current_worker_id());
    RETURN v_req;
END;
$$;
REVOKE ALL ON FUNCTION public.cancel_automation_assignment_change(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_automation_assignment_change(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.list_automation_assignment_change_requests(p_status text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('automations.read');
    IF p_status IS NOT NULL AND p_status NOT IN ('pending', 'approved', 'rejected', 'cancelled') THEN
        RAISE EXCEPTION 'Estado no válido';
    END IF;
    RETURN COALESCE((
        SELECT jsonb_agg(row_to_json(x) ORDER BY x.status <> 'pending', x.created_at DESC)
        FROM (
            SELECT q.id, q.automation_id, a.nombre AS automation_name, q.status, q.reason, q.created_at,
                   q.requested_by, rw.display_name AS requested_by_name,
                   q.from_scope, q.from_company_id, fc.company_name AS from_company_name,
                   q.from_project_id, fp.nombre AS from_project_name,
                   q.to_scope, q.to_company_id, tc.company_name AS to_company_name,
                   q.to_project_id, tp.nombre AS to_project_name,
                   q.decided_by, dw.display_name AS decided_by_name, q.decided_at, q.decision_note,
                   (q.status = 'pending' AND (a.scope IS DISTINCT FROM q.from_scope
                                              OR a.company_id IS DISTINCT FROM q.from_company_id
                                              OR a.project_id IS DISTINCT FROM q.from_project_id)) AS is_stale
            FROM public.automation_assignment_change_requests q
            JOIN public.automations a ON a.id = q.automation_id
            LEFT JOIN public.workers rw ON rw.id = q.requested_by
            LEFT JOIN public.workers dw ON dw.id = q.decided_by
            LEFT JOIN public.companies fc ON fc.id = q.from_company_id
            LEFT JOIN public.companies tc ON tc.id = q.to_company_id
            LEFT JOIN public.projects fp ON fp.id = q.from_project_id
            LEFT JOIN public.projects tp ON tp.id = q.to_project_id
            WHERE p_status IS NULL OR q.status = p_status
            ORDER BY q.created_at DESC
            LIMIT 500
        ) x
    ), '[]'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION public.list_automation_assignment_change_requests(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_automation_assignment_change_requests(text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 6. Complejidad (dato interno; no factura)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.automation_complexity_changes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    automation_id uuid NOT NULL REFERENCES public.automations(id) ON DELETE CASCADE,
    from_complexity text CHECK (from_complexity IS NULL OR from_complexity IN ('basic', 'professional', 'advanced')),
    to_complexity text NOT NULL CHECK (to_complexity IN ('basic', 'professional', 'advanced')),
    reason text CHECK (reason IS NULL OR char_length(reason) <= 2000),
    changed_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    changed_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS automation_complexity_changes_automation_idx ON public.automation_complexity_changes (automation_id, changed_at DESC);
CREATE INDEX IF NOT EXISTS automation_complexity_changes_changed_by_idx ON public.automation_complexity_changes (changed_by);
ALTER TABLE public.automation_complexity_changes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS automation_complexity_changes_worker_select ON public.automation_complexity_changes;
CREATE POLICY automation_complexity_changes_worker_select ON public.automation_complexity_changes
    FOR SELECT TO authenticated
    USING (public.current_user_is_worker() AND public.current_worker_has_permission('automations.read'));
REVOKE ALL ON public.automation_complexity_changes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.automation_complexity_changes TO authenticated;
GRANT ALL ON public.automation_complexity_changes TO service_role;
COMMENT ON TABLE public.automation_complexity_changes IS 'Historial de la complejidad interna de cada automatización. Escritura solo por set_automation_complexity.';

-- Vista previa: ¿la complejidad supera la modalidad de hosting del proyecto?
-- La modalidad de hosting (projects.hosting_tier) llega con la Fase 1.10, tras el
-- punto de aprobación 1.6. Hasta entonces la comparación no está disponible y la
-- función lo dice; la migración de 1.10 la reemplaza.
CREATE OR REPLACE FUNCTION public.preview_automation_complexity_change(p_automation_id uuid, p_complexity text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_auto public.automations;
BEGIN
    PERFORM public.require_current_worker_permission('automations.read');
    IF p_complexity IS NULL OR p_complexity NOT IN ('basic', 'professional', 'advanced') THEN
        RAISE EXCEPTION 'Complejidad no válida';
    END IF;
    SELECT * INTO v_auto FROM public.automations WHERE id = p_automation_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;
    RETURN jsonb_build_object(
        'automation_id', v_auto.id,
        'current_complexity', v_auto.complexity,
        'proposed_complexity', p_complexity,
        'project_id', v_auto.project_id,
        'project_hosting_tier', NULL,
        'comparison_available', false,
        'exceeds_project_tier', NULL,
        'message', NULL
    );
END;
$$;
REVOKE ALL ON FUNCTION public.preview_automation_complexity_change(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.preview_automation_complexity_change(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.set_automation_complexity(p_automation_id uuid, p_complexity text, p_reason text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old public.automations;
    v_new public.automations;
    v_reason text := NULLIF(btrim(COALESCE(p_reason, '')), '');
    v_project_estado text;
    v_label text;
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:complexity:' || auth.uid()::text, 120, 3600);
    IF p_complexity IS NULL OR p_complexity NOT IN ('basic', 'professional', 'advanced') THEN
        RAISE EXCEPTION 'Complejidad no válida';
    END IF;
    IF v_reason IS NOT NULL AND char_length(v_reason) > 2000 THEN
        RAISE EXCEPTION 'El motivo no puede superar 2000 caracteres';
    END IF;
    SELECT * INTO v_old FROM public.automations WHERE id = p_automation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;
    IF v_old.complexity IS NOT DISTINCT FROM p_complexity THEN
        RETURN jsonb_build_object('automation', row_to_json(v_old), 'changed', false,
                                  'preview', public.preview_automation_complexity_change(p_automation_id, p_complexity));
    END IF;

    -- Motivo obligatorio si el proyecto ya se entregó (cualquier estado que no sea
    -- de desarrollo, incluidos los que añada el nuevo ciclo de vida).
    SELECT estado INTO v_project_estado FROM public.projects WHERE id = v_old.project_id;
    IF v_project_estado IS NOT NULL AND v_project_estado NOT IN ('Pendiente', 'Activo', 'Pausado')
       AND (v_reason IS NULL OR char_length(v_reason) < 10) THEN
        RAISE EXCEPTION 'El proyecto ya está entregado: explica el motivo del cambio de complejidad (mínimo 10 caracteres)';
    END IF;

    UPDATE public.automations SET complexity = p_complexity WHERE id = p_automation_id RETURNING * INTO v_new;
    INSERT INTO public.automation_complexity_changes (automation_id, from_complexity, to_complexity, reason, changed_by)
    VALUES (p_automation_id, v_old.complexity, p_complexity, v_reason, public.current_worker_id());

    v_label := CASE p_complexity WHEN 'basic' THEN 'Básica' WHEN 'professional' THEN 'Profesional' ELSE 'Avanzada' END;
    PERFORM public.automation_log_event(p_automation_id, v_new.connection_id, 'complexity_changed',
        'Complejidad: ' || v_label, v_reason,
        jsonb_build_object('from', v_old.complexity, 'to', p_complexity), 'info', 'worker', public.current_worker_id());

    RETURN jsonb_build_object('automation', row_to_json(v_new), 'changed', true,
                              'preview', public.preview_automation_complexity_change(p_automation_id, p_complexity));
END;
$$;
REVOKE ALL ON FUNCTION public.set_automation_complexity(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_automation_complexity(uuid, text, text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 7. Ingesta: "modira-auxiliar" oculta al crear; la etiqueta de cliente solo propone
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.automation_ingest(p_connection_id uuid, p_batch jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_conn       public.automation_connections;
    v_batch_id   uuid;
    v_kind       text;
    v_sync       public.automation_sync_runs;
    v_existing   public.automation_sync_runs;
    v_wf         jsonb;
    v_ex         jsonb;
    v_auto       public.automations;
    v_old        public.automations;
    v_run        public.automation_runs;
    v_old_run    public.automation_runs;
    v_new_auto   boolean;
    v_new_run    boolean;
    v_scope      text;
    v_company    uuid;
    v_class_src  text;
    v_tags       text[];
    v_estado     text;
    v_started    timestamptz;
    v_stopped    timestamptz;
    v_errmsg     text;
    v_incident   public.automation_incidents;
    v_touched    uuid[] := '{}';
    v_errors     jsonb := '[]'::jsonb;
    v_wf_created int := 0; v_wf_updated int := 0; v_wf_missing int := 0;
    v_ex_created int := 0; v_ex_updated int := 0; v_inc_opened int := 0;
    v_present    text[];
    v_aid        uuid;
    v_status     text;
    v_match_count int;
BEGIN
    SELECT * INTO v_conn FROM public.automation_connections WHERE id = p_connection_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Conexión desconocida'; END IF;
    IF v_conn.status = 'disabled' THEN RAISE EXCEPTION 'La conexión está desactivada'; END IF;

    v_batch_id := (p_batch ->> 'batch_id')::uuid;
    v_kind := COALESCE(p_batch ->> 'kind', 'incremental');
    IF v_batch_id IS NULL OR v_kind NOT IN ('incremental', 'full') THEN
        RAISE EXCEPTION 'Lote no válido';
    END IF;

    -- Idempotencia: un lote ya aplicado no se vuelve a aplicar.
    SELECT * INTO v_existing FROM public.automation_sync_runs
    WHERE connection_id = p_connection_id AND batch_id = v_batch_id;
    IF FOUND AND v_existing.status IN ('success', 'partial') THEN
        RETURN jsonb_build_object('status', 'duplicate', 'sync_run_id', v_existing.id,
            'sync_cursor', v_conn.sync_cursor);
    END IF;
    IF FOUND THEN
        UPDATE public.automation_sync_runs SET status = 'running', attempt = attempt + 1, started_at = now(),
            finished_at = NULL, error_message = NULL
        WHERE id = v_existing.id RETURNING * INTO v_sync;
    ELSE
        INSERT INTO public.automation_sync_runs (connection_id, batch_id, kind, trigger, attempt, agent_version)
        VALUES (p_connection_id, v_batch_id, v_kind,
                CASE WHEN p_batch ->> 'trigger' IN ('agent', 'manual_resync', 'retry', 'initial') THEN p_batch ->> 'trigger' ELSE 'agent' END,
                GREATEST(1, LEAST(1000, COALESCE((p_batch ->> 'attempt')::int, 1))),
                left(p_batch ->> 'agent_version', 40))
        RETURNING * INTO v_sync;
    END IF;

    -- ---------------- Workflows ----------------
    FOR v_wf IN SELECT * FROM jsonb_array_elements(COALESCE(p_batch -> 'workflows', '[]'::jsonb)) LOOP
        BEGIN
            IF COALESCE(v_wf ->> 'external_id', '') = '' OR COALESCE(btrim(v_wf ->> 'name'), '') = '' THEN
                RAISE EXCEPTION 'workflow sin id o nombre';
            END IF;
            SELECT ARRAY(SELECT left(x, 60) FROM jsonb_array_elements_text(COALESCE(v_wf -> 'tags', '[]'::jsonb)) x LIMIT 50) INTO v_tags;

            SELECT * INTO v_old FROM public.automations
            WHERE connection_id = p_connection_id AND external_id = v_wf ->> 'external_id' FOR UPDATE;
            v_new_auto := NOT FOUND;

            -- Clasificación automática solo si nunca se clasificó a mano:
            -- etiqueta "modira-interna" → interna; "cliente-<8 primeros
            -- caracteres del código de empresa>" → ese cliente (si es único);
            -- carpeta raíz "Modira · Internas" → interna.
            v_scope := 'unclassified'; v_company := NULL; v_class_src := 'none';
            IF EXISTS (SELECT 1 FROM unnest(v_tags) t WHERE lower(t) IN ('modira-interna', 'modira:interna', 'interna')) THEN
                v_scope := 'internal'; v_class_src := 'tag';
            ELSE
                SELECT count(*), min(c.id::text)::uuid INTO v_match_count, v_company
                FROM public.companies c, unnest(v_tags) t
                WHERE lower(t) ~ '^cliente[-:]' AND length(t) >= 12
                  AND lower(c.company_code) LIKE lower(regexp_replace(t, '^cliente[-:]', '', 'i')) || '%';
                IF v_match_count = 1 THEN
                    v_scope := 'client'; v_class_src := 'tag';
                ELSE
                    v_company := NULL;
                    IF lower(COALESCE(v_wf ->> 'folder_path', '')) LIKE 'modira%internas%' THEN
                        v_scope := 'internal'; v_class_src := 'folder';
                    END IF;
                END IF;
            END IF;

            IF v_new_auto THEN
                INSERT INTO public.automations (
                    nombre, descripcion, estado, scope, company_id, provider_code, connection_id, external_id,
                    external_url, external_project_id, external_project_name, external_folder_id, external_folder_path,
                    external_tags, external_active, external_archived, external_created_at, external_updated_at,
                    trigger_types, integrations, node_count, error_workflow_configured, frecuencia,
                    classification_source, classified_at, last_synced_at, health_status, client_visible
                ) VALUES (
                    left(btrim(v_wf ->> 'name'), 200), NULL,
                    CASE WHEN COALESCE((v_wf ->> 'archived')::boolean, false) THEN 'finalizado' ELSE 'activo' END,
                    v_scope, v_company, v_conn.provider_code, p_connection_id, left(v_wf ->> 'external_id', 200),
                    left(v_wf ->> 'url', 1000), left(v_wf ->> 'project_id', 200), left(v_wf ->> 'project_name', 200),
                    left(v_wf ->> 'folder_id', 200), left(v_wf ->> 'folder_path', 500),
                    v_tags, (v_wf ->> 'active')::boolean, COALESCE((v_wf ->> 'archived')::boolean, false),
                    (v_wf ->> 'created_at')::timestamptz, (v_wf ->> 'updated_at')::timestamptz,
                    ARRAY(SELECT left(x, 80) FROM jsonb_array_elements_text(COALESCE(v_wf -> 'trigger_types', '[]'::jsonb)) x LIMIT 20),
                    ARRAY(SELECT left(x, 80) FROM jsonb_array_elements_text(COALESCE(v_wf -> 'integrations', '[]'::jsonb)) x LIMIT 100),
                    (v_wf ->> 'node_count')::int, (v_wf ->> 'error_workflow_configured')::boolean,
                    left(v_wf ->> 'frequency', 50),
                    v_class_src, CASE WHEN v_class_src <> 'none' THEN now() END, now(), 'unknown',
                    -- 235: los workflows auxiliares (subworkflows, gestores de errores) no se muestran al cliente.
                    NOT EXISTS (SELECT 1 FROM unnest(v_tags) t WHERE lower(t) IN ('modira-auxiliar', 'modira:auxiliar'))
                ) RETURNING * INTO v_auto;
                v_wf_created := v_wf_created + 1;
                PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'detected',
                    'Detectada en ' || v_conn.name,
                    CASE v_scope WHEN 'internal' THEN 'Clasificada como interna por ' || CASE v_class_src WHEN 'tag' THEN 'etiqueta' ELSE 'carpeta' END || '.'
                                 WHEN 'client' THEN 'Cliente propuesto por etiqueta; pendiente de que un trabajador lo confirme.'
                                 ELSE 'Pendiente de clasificar como interna o de cliente.' END,
                    jsonb_build_object('external_id', v_auto.external_id, 'scope', v_scope), 'info', 'sync');
            ELSE
                UPDATE public.automations SET
                    nombre = left(btrim(v_wf ->> 'name'), 200),
                    external_url = COALESCE(left(v_wf ->> 'url', 1000), external_url),
                    external_project_id = left(v_wf ->> 'project_id', 200),
                    external_project_name = left(v_wf ->> 'project_name', 200),
                    external_folder_id = left(v_wf ->> 'folder_id', 200),
                    external_folder_path = left(v_wf ->> 'folder_path', 500),
                    external_tags = v_tags,
                    external_active = (v_wf ->> 'active')::boolean,
                    external_archived = COALESCE((v_wf ->> 'archived')::boolean, false),
                    external_created_at = COALESCE((v_wf ->> 'created_at')::timestamptz, external_created_at),
                    external_updated_at = (v_wf ->> 'updated_at')::timestamptz,
                    external_missing_since = NULL,
                    trigger_types = ARRAY(SELECT left(x, 80) FROM jsonb_array_elements_text(COALESCE(v_wf -> 'trigger_types', '[]'::jsonb)) x LIMIT 20),
                    integrations = ARRAY(SELECT left(x, 80) FROM jsonb_array_elements_text(COALESCE(v_wf -> 'integrations', '[]'::jsonb)) x LIMIT 100),
                    node_count = (v_wf ->> 'node_count')::int,
                    error_workflow_configured = (v_wf ->> 'error_workflow_configured')::boolean,
                    frecuencia = COALESCE(left(v_wf ->> 'frequency', 50), frecuencia),
                    -- Auto-clasificación solo mientras siga sin clasificar.
                    scope = CASE WHEN v_old.scope = 'unclassified' AND v_scope <> 'unclassified' THEN v_scope ELSE scope END,
                    company_id = CASE WHEN v_old.scope = 'unclassified' AND v_scope <> 'unclassified' THEN v_company ELSE company_id END,
                    classification_source = CASE WHEN v_old.scope = 'unclassified' AND v_scope <> 'unclassified' THEN v_class_src ELSE classification_source END,
                    classified_at = CASE WHEN v_old.scope = 'unclassified' AND v_scope <> 'unclassified' THEN now() ELSE classified_at END,
                    last_synced_at = now()
                WHERE id = v_old.id
                RETURNING * INTO v_auto;
                IF v_auto.external_updated_at IS DISTINCT FROM v_old.external_updated_at
                   OR v_auto.nombre IS DISTINCT FROM v_old.nombre
                   OR v_auto.external_active IS DISTINCT FROM v_old.external_active
                   OR v_auto.external_archived IS DISTINCT FROM v_old.external_archived
                   OR v_old.external_missing_since IS NOT NULL THEN
                    v_wf_updated := v_wf_updated + 1;
                END IF;
                IF v_auto.nombre IS DISTINCT FROM v_old.nombre THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'renamed',
                        'Renombrada en el proveedor', NULL,
                        jsonb_build_object('from', v_old.nombre, 'to', v_auto.nombre), 'info', 'sync');
                END IF;
                IF v_auto.external_active IS DISTINCT FROM v_old.external_active THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id,
                        CASE WHEN v_auto.external_active THEN 'activated' ELSE 'deactivated' END,
                        CASE WHEN v_auto.external_active THEN 'Activada en el proveedor' ELSE 'Desactivada en el proveedor' END,
                        NULL, '{}'::jsonb, CASE WHEN v_auto.external_active THEN 'info' ELSE 'warning' END, 'sync');
                END IF;
                IF v_auto.external_archived AND NOT v_old.external_archived THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'archived',
                        'Archivada en el proveedor', NULL, '{}'::jsonb, 'warning', 'sync');
                END IF;
                IF v_old.external_missing_since IS NOT NULL THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'reappeared',
                        'Vuelve a estar disponible en el proveedor', NULL, '{}'::jsonb, 'info', 'sync');
                END IF;
                IF v_auto.external_folder_path IS DISTINCT FROM v_old.external_folder_path
                   OR v_auto.external_project_id IS DISTINCT FROM v_old.external_project_id THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'moved',
                        'Movida de carpeta o proyecto en el proveedor', NULL,
                        jsonb_build_object('from', COALESCE(v_old.external_folder_path, v_old.external_project_name),
                                           'to', COALESCE(v_auto.external_folder_path, v_auto.external_project_name)), 'info', 'sync');
                END IF;
                IF v_old.external_updated_at IS NOT NULL AND v_auto.external_updated_at IS DISTINCT FROM v_old.external_updated_at
                   AND v_auto.nombre IS NOT DISTINCT FROM v_old.nombre THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'modified',
                        'Workflow modificado en el proveedor', NULL,
                        jsonb_build_object('updated_at', v_auto.external_updated_at), 'info', 'sync');
                END IF;
                IF v_old.scope = 'unclassified' AND v_auto.scope <> 'unclassified' THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'classified',
                        CASE v_auto.scope WHEN 'internal' THEN 'Clasificada como interna (propuesta)' ELSE 'Cliente propuesto (pendiente de confirmar)' END,
                        'Clasificación automática por ' || CASE v_class_src WHEN 'tag' THEN 'etiqueta' ELSE 'carpeta' END || '.',
                        jsonb_build_object('scope', v_auto.scope, 'company_id', v_auto.company_id), 'info', 'sync');
                END IF;
            END IF;
            v_touched := array_append(v_touched, v_auto.id);
        EXCEPTION WHEN OTHERS THEN
            v_errors := v_errors || jsonb_build_array(jsonb_build_object(
                'type', 'workflow', 'external_id', left(v_wf ->> 'external_id', 200), 'error', left(SQLERRM, 300)));
        END;
    END LOOP;

    -- ---------------- Ausentes (solo en sincronización completa) ----------------
    IF v_kind = 'full' AND jsonb_typeof(p_batch -> 'present_workflow_ids') = 'array' THEN
        SELECT ARRAY(SELECT jsonb_array_elements_text(p_batch -> 'present_workflow_ids')) INTO v_present;
        FOR v_aid IN
            SELECT a.id FROM public.automations a
            WHERE a.connection_id = p_connection_id AND a.external_id IS NOT NULL
              AND a.external_missing_since IS NULL AND NOT (a.external_id = ANY (v_present))
        LOOP
            UPDATE public.automations SET external_missing_since = now(), last_synced_at = now() WHERE id = v_aid;
            PERFORM public.automation_log_event(v_aid, p_connection_id, 'missing',
                'Ya no existe en el proveedor',
                'El workflow no aparece en la última sincronización completa (eliminado o sin acceso para la API key).',
                '{}'::jsonb, 'warning', 'sync');
            v_wf_missing := v_wf_missing + 1;
            v_touched := array_append(v_touched, v_aid);
        END LOOP;
    END IF;

    -- ---------------- Ejecuciones ----------------
    FOR v_ex IN SELECT * FROM jsonb_array_elements(COALESCE(p_batch -> 'executions', '[]'::jsonb)) LOOP
        BEGIN
            IF COALESCE(v_ex ->> 'external_id', '') = '' OR COALESCE(v_ex ->> 'workflow_external_id', '') = '' THEN
                RAISE EXCEPTION 'ejecución sin id o sin workflow';
            END IF;
            SELECT * INTO v_auto FROM public.automations
            WHERE connection_id = p_connection_id AND external_id = v_ex ->> 'workflow_external_id';
            IF NOT FOUND THEN
                RAISE EXCEPTION 'workflow % desconocido', left(v_ex ->> 'workflow_external_id', 60);
            END IF;

            v_status := lower(COALESCE(v_ex ->> 'status', 'unknown'));
            v_estado := CASE v_status
                WHEN 'success' THEN 'exito'
                WHEN 'error' THEN 'error'
                WHEN 'crashed' THEN 'error'
                WHEN 'failed' THEN 'error'
                WHEN 'canceled' THEN 'cancelado'
                WHEN 'cancelled' THEN 'cancelado'
                WHEN 'running' THEN 'ejecutando'
                WHEN 'new' THEN 'pendiente'
                WHEN 'waiting' THEN 'en_espera'
                ELSE 'desconocido' END;
            v_started := (v_ex ->> 'started_at')::timestamptz;
            v_stopped := (v_ex ->> 'stopped_at')::timestamptz;
            IF v_stopped IS NOT NULL AND v_started IS NOT NULL AND v_stopped < v_started THEN v_stopped := v_started; END IF;
            v_errmsg := NULLIF(left(btrim(v_ex -> 'error' ->> 'message'), 4000), '');
            IF v_estado = 'error' AND v_errmsg IS NULL THEN
                v_errmsg := CASE WHEN v_status = 'crashed' THEN 'La ejecución terminó de forma inesperada (crashed).' ELSE 'La ejecución terminó con error.' END;
            END IF;

            SELECT * INTO v_old_run FROM public.automation_runs
            WHERE connection_id = p_connection_id AND external_id = v_ex ->> 'external_id' FOR UPDATE;
            v_new_run := NOT FOUND;

            IF v_new_run THEN
                INSERT INTO public.automation_runs (
                    automation_id, company_id, estado, inicio, finalizacion, duracion_ms, error, resultado,
                    connection_id, external_id, external_status, trigger_mode, finished,
                    retry_of_external_id, retry_success_external_id, wait_until, error_node, error_type, synced_at
                ) VALUES (
                    v_auto.id, v_auto.company_id, v_estado, v_started, v_stopped,
                    CASE WHEN v_started IS NOT NULL AND v_stopped IS NOT NULL
                         THEN LEAST(2147483647, (extract(epoch FROM (v_stopped - v_started)) * 1000)::bigint)::int END,
                    v_errmsg, NULL,
                    p_connection_id, left(v_ex ->> 'external_id', 200), left(v_status, 40), left(v_ex ->> 'mode', 40),
                    (v_ex ->> 'finished')::boolean, left(v_ex ->> 'retry_of', 200), left(v_ex ->> 'retry_success_id', 200),
                    (v_ex ->> 'wait_till')::timestamptz, left(v_ex -> 'error' ->> 'node', 300), left(v_ex -> 'error' ->> 'type', 200), now()
                ) RETURNING * INTO v_run;
                v_ex_created := v_ex_created + 1;
            ELSE
                UPDATE public.automation_runs SET
                    estado = v_estado, inicio = COALESCE(v_started, inicio), finalizacion = COALESCE(v_stopped, finalizacion),
                    duracion_ms = CASE WHEN COALESCE(v_started, inicio) IS NOT NULL AND COALESCE(v_stopped, finalizacion) IS NOT NULL
                         THEN LEAST(2147483647, (extract(epoch FROM (COALESCE(v_stopped, finalizacion) - COALESCE(v_started, inicio))) * 1000)::bigint)::int
                         ELSE duracion_ms END,
                    error = v_errmsg, external_status = left(v_status, 40), finished = (v_ex ->> 'finished')::boolean,
                    retry_success_external_id = COALESCE(left(v_ex ->> 'retry_success_id', 200), retry_success_external_id),
                    wait_until = (v_ex ->> 'wait_till')::timestamptz,
                    error_node = left(v_ex -> 'error' ->> 'node', 300), error_type = left(v_ex -> 'error' ->> 'type', 200),
                    synced_at = now()
                WHERE id = v_old_run.id
                RETURNING * INTO v_run;
                IF v_old_run.estado IS DISTINCT FROM v_run.estado THEN
                    v_ex_updated := v_ex_updated + 1;
                END IF;
            END IF;

            -- Última ejecución conocida de la automatización.
            IF v_auto.last_execution_at IS NULL OR COALESCE(v_run.inicio, v_run.created_at) >= v_auto.last_execution_at THEN
                UPDATE public.automations SET
                    last_execution_at = COALESCE(v_run.inicio, v_run.created_at),
                    last_execution_status = v_run.estado
                WHERE id = v_auto.id;
            END IF;
            IF v_run.estado = 'exito' THEN
                UPDATE public.automations SET ultima_ejecucion_exitosa = GREATEST(COALESCE(ultima_ejecucion_exitosa, '-infinity'), COALESCE(v_run.finalizacion, v_run.inicio, v_run.created_at))
                WHERE id = v_auto.id;
            END IF;

            -- Fallo nuevo (o transición a fallo): incidencia sin duplicados.
            IF v_run.estado = 'error' AND (v_new_run OR v_old_run.estado IS DISTINCT FROM 'error') THEN
                UPDATE public.automations SET
                    last_error_at = GREATEST(COALESCE(last_error_at, '-infinity'), COALESCE(v_run.inicio, v_run.created_at)),
                    last_error_message = left(v_errmsg, 2000)
                WHERE id = v_auto.id;

                SELECT * INTO v_incident FROM public.automation_incidents
                WHERE automation_id = v_auto.id AND source = 'execution_failure' AND status IN ('open', 'investigating')
                FOR UPDATE;
                IF FOUND THEN
                    UPDATE public.automation_incidents SET
                        failure_count = failure_count + 1,
                        last_failure_at = GREATEST(COALESCE(last_failure_at, '-infinity'), COALESCE(v_run.inicio, v_run.created_at)),
                        last_run_id = v_run.id, last_error_message = left(v_errmsg, 2000), recovered_at = NULL
                    WHERE id = v_incident.id;
                ELSE
                    INSERT INTO public.automation_incidents (
                        automation_id, company_id, scope, title, description, severity, status, source,
                        first_failure_at, last_failure_at, failure_count, first_run_id, last_run_id,
                        last_error_message, assigned_worker_id
                    ) VALUES (
                        v_auto.id, v_auto.company_id, v_auto.scope,
                        left('Fallo en «' || v_auto.nombre || '»', 200),
                        'Incidencia abierta automáticamente por una ejecución fallida sincronizada desde ' || v_conn.name || '.',
                        CASE v_auto.criticality WHEN 'critical' THEN 'critical' WHEN 'high' THEN 'high' WHEN 'low' THEN 'low' ELSE 'medium' END,
                        'open', 'execution_failure',
                        COALESCE(v_run.inicio, v_run.created_at), COALESCE(v_run.inicio, v_run.created_at), 1, v_run.id, v_run.id,
                        left(v_errmsg, 2000), v_auto.owner_worker_id
                    ) RETURNING * INTO v_incident;
                    v_inc_opened := v_inc_opened + 1;
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'incident_opened',
                        'Incidencia abierta por ejecución fallida', left(v_errmsg, 4000),
                        jsonb_build_object('incident_id', v_incident.id, 'run_external_id', v_run.external_id, 'node', v_run.error_node),
                        'error', 'sync', NULL, COALESCE(v_run.inicio, now()));
                    PERFORM public.notify_workers(v_auto.owner_worker_id, 'automations.update', 'automation',
                        'Fallo en una automatización',
                        left('«' || v_auto.nombre || '» ha fallado' || COALESCE(' en el nodo «' || v_run.error_node || '»', '') || ': ' || v_errmsg, 2000),
                        jsonb_build_object('automation_id', v_auto.id, 'incident_id', v_incident.id, 'event', 'automation_failed'));
                END IF;
            ELSIF v_run.estado = 'exito' AND v_new_run THEN
                -- Recuperación: se anota en la incidencia abierta; la cierra una persona.
                UPDATE public.automation_incidents SET recovered_at = COALESCE(v_run.finalizacion, v_run.inicio, now())
                WHERE automation_id = v_auto.id AND source = 'execution_failure' AND status IN ('open', 'investigating')
                  AND recovered_at IS NULL AND last_failure_at <= COALESCE(v_run.inicio, now());
                IF FOUND THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'recovered',
                        'Vuelve a ejecutarse correctamente', 'La incidencia sigue abierta hasta que alguien la revise y la cierre.',
                        jsonb_build_object('run_external_id', v_run.external_id), 'info', 'sync', NULL, COALESCE(v_run.inicio, now()));
                END IF;
            END IF;
            v_touched := array_append(v_touched, v_auto.id);
        EXCEPTION WHEN OTHERS THEN
            v_errors := v_errors || jsonb_build_array(jsonb_build_object(
                'type', 'execution', 'external_id', left(v_ex ->> 'external_id', 200), 'error', left(SQLERRM, 300)));
        END;
    END LOOP;

    -- Salud de todo lo tocado.
    FOR v_aid IN SELECT DISTINCT unnest(v_touched) LOOP
        PERFORM public.automation_refresh_health(v_aid, 'sync');
    END LOOP;

    UPDATE public.automation_sync_runs SET
        status = CASE WHEN jsonb_array_length(v_errors) = 0 THEN 'success' ELSE 'partial' END,
        finished_at = now(),
        workflows_received = jsonb_array_length(COALESCE(p_batch -> 'workflows', '[]'::jsonb)),
        workflows_created = v_wf_created, workflows_updated = v_wf_updated, workflows_missing = v_wf_missing,
        executions_received = jsonb_array_length(COALESCE(p_batch -> 'executions', '[]'::jsonb)),
        executions_created = v_ex_created, executions_updated = v_ex_updated, incidents_opened = v_inc_opened,
        item_errors = (SELECT COALESCE(jsonb_agg(e), '[]'::jsonb) FROM (SELECT e FROM jsonb_array_elements(v_errors) e LIMIT 100) s)
    WHERE id = v_sync.id
    RETURNING * INTO v_sync;

    UPDATE public.automation_connections SET
        last_seen_at = now(), last_sync_at = now(),
        last_sync_status = v_sync.status, last_sync_error = CASE WHEN v_sync.status = 'success' THEN NULL ELSE left(v_errors::text, 2000) END,
        last_full_sync_at = CASE WHEN v_kind = 'full' THEN now() ELSE last_full_sync_at END,
        sync_cursor = CASE WHEN jsonb_typeof(p_batch -> 'cursor') = 'object' AND pg_column_size(p_batch -> 'cursor') <= 4096
                           THEN p_batch -> 'cursor' ELSE sync_cursor END,
        resync_requested_at = CASE WHEN v_kind = 'full' AND resync_requested_at IS NOT NULL
                                        AND resync_requested_at <= COALESCE((p_batch ->> 'resync_ack')::timestamptz, '-infinity')
                                   THEN NULL ELSE resync_requested_at END,
        status = CASE WHEN status IN ('pending', 'degraded', 'error') THEN 'active' ELSE status END,
        stale_notified_at = NULL
    WHERE id = p_connection_id;

    RETURN jsonb_build_object(
        'status', v_sync.status, 'sync_run_id', v_sync.id,
        'workflows', jsonb_build_object('created', v_wf_created, 'updated', v_wf_updated, 'missing', v_wf_missing),
        'executions', jsonb_build_object('created', v_ex_created, 'updated', v_ex_updated),
        'incidents_opened', v_inc_opened, 'errors', v_sync.item_errors
    );
END;
$function$;


-- -----------------------------------------------------------------------------
-- 8. Vista del cliente: solo automatizaciones visibles y confirmadas
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_client_service_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_company uuid;
    v_today date := (now() AT TIME ZONE 'Europe/Madrid')::date;
BEGIN
    IF auth.uid() IS NULL OR NOT public.current_user_is_active() OR public.current_user_is_worker_account() THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    v_company := public.current_user_company_id();
    IF v_company IS NULL THEN
        RETURN jsonb_build_object('coverages', '[]'::jsonb, 'automations', '[]'::jsonb, 'generated_at', now());
    END IF;

    RETURN jsonb_build_object(
        'generated_at', now(),
        'coverages', COALESCE((
            SELECT jsonb_agg(cov ORDER BY (cov ->> 'sort_key'))
            FROM (
                SELECT jsonb_build_object(
                    'sort_key', CASE WHEN public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on, v_today) IN ('active','expiring','paused','upcoming') THEN '0' ELSE '1' END
                                || c.coverage_type || to_char(c.starts_on, 'YYYYMMDD'),
                    'id', c.id,
                    'coverage_type', c.coverage_type,
                    'title', c.title,
                    'starts_on', c.starts_on,
                    'ends_on', c.ends_on,
                    'status', c.status,
                    'lifecycle', public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on, v_today),
                    'days_to_end', CASE WHEN c.ends_on IS NULL THEN NULL ELSE c.ends_on - v_today END,
                    'response_time', c.response_time,
                    'support_hours', c.support_hours,
                    'sla', c.sla,
                    'conditions', c.conditions,
                    'exclusions', c.exclusions,
                    'allowance', jsonb_build_object('model', c.allowance_model, 'period', c.allowance_period,
                        'hours', c.allowance_hours, 'interventions', c.allowance_interventions, 'rollover', c.rollover_unused),
                    'projects', COALESCE((
                        SELECT jsonb_agg(DISTINCT jsonb_build_object('id', p.id, 'nombre', p.nombre))
                        FROM public.projects p
                        WHERE p.company_id = v_company
                          AND (p.id = c.project_id OR EXISTS (SELECT 1 FROM public.service_coverage_items i
                                                              WHERE i.coverage_id = c.id AND i.item_type = 'project' AND i.project_id = p.id))
                    ), '[]'::jsonb),
                    'contract', (
                        SELECT jsonb_build_object('id', mc.id, 'estado', mc.estado, 'plan_name', mc.nombre_plan,
                            'periodicidad', mc.periodicidad, 'current_period_start', mc.current_period_start,
                            'current_period_end', mc.current_period_end, 'renewal_day', mc.renewal_day,
                            'cancel_at_period_end', mc.cancel_at_period_end, 'cancel_effective_at', mc.cancel_effective_at,
                            'fecha_fin', mc.fecha_fin)
                        FROM public.maintenance_contracts mc
                        WHERE mc.id = c.maintenance_contract_id AND mc.company_id = v_company
                    ),
                    'current_period', (
                        SELECT jsonb_build_object(
                            'period_start', sp.period_start, 'period_end', sp.period_end,
                            'allowance_model', sp.allowance_model, 'allowance_hours', sp.allowance_hours,
                            'carried_over_hours', sp.carried_over_hours, 'allowance_interventions', sp.allowance_interventions,
                            'minutes_counted', u.minutes_counted, 'minutes_total', u.minutes_total,
                            'interventions_done', u.interventions_done,
                            'remaining_minutes', CASE WHEN sp.allowance_hours IS NULL THEN NULL
                                ELSE round((sp.allowance_hours + COALESCE(sp.carried_over_hours, 0)) * 60) - u.minutes_counted END,
                            'remaining_interventions', CASE WHEN sp.allowance_interventions IS NULL THEN NULL
                                ELSE sp.allowance_interventions - u.interventions_done END)
                        FROM public.service_coverage_periods sp
                        CROSS JOIN LATERAL (
                            SELECT (x ->> 'minutes_counted')::bigint AS minutes_counted, (x ->> 'minutes_total')::bigint AS minutes_total,
                                   (x ->> 'interventions_done')::int AS interventions_done
                            FROM public.service_coverage_period_usage(sp.id) x) u
                        WHERE sp.coverage_id = c.id AND v_today BETWEEN sp.period_start AND sp.period_end
                        ORDER BY sp.period_start DESC LIMIT 1
                    ),
                    'periods', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                                   'period_start', sp.period_start, 'period_end', sp.period_end,
                                   'allowance_hours', sp.allowance_hours, 'carried_over_hours', sp.carried_over_hours,
                                   'allowance_interventions', sp.allowance_interventions,
                                   'minutes_counted', (u ->> 'minutes_counted')::bigint, 'minutes_total', (u ->> 'minutes_total')::bigint,
                                   'interventions_done', (u ->> 'interventions_done')::int) ORDER BY sp.period_start DESC)
                        FROM (SELECT * FROM public.service_coverage_periods WHERE coverage_id = c.id AND period_start <= v_today
                              ORDER BY period_start DESC LIMIT 12) sp
                        CROSS JOIN LATERAL public.service_coverage_period_usage(sp.id) u
                    ), '[]'::jsonb),
                    'tasks', COALESCE((
                        SELECT jsonb_agg(t ORDER BY (t ->> 'done_on') DESC NULLS LAST)
                        FROM (
                            SELECT jsonb_build_object(
                                'id', pt.id, 'title', pt.title, 'intervention_type', pt.intervention_type,
                                'result', pt.intervention_result,
                                'done_on', COALESCE(pt.performed_on, (pt.completed_at AT TIME ZONE 'Europe/Madrid')::date),
                                'automation_name', CASE WHEN a.scope = 'client' AND a.company_id = v_company AND a.client_visible
                                                          AND a.client_assignment_confirmed_at IS NOT NULL THEN a.nombre END,
                                'minutes', COALESCE((SELECT sum(w.minutes) FROM public.work_time_entries w
                                                     WHERE w.project_task_id = pt.id AND w.voided_at IS NULL), 0)) AS t
                            FROM public.project_tasks pt
                            LEFT JOIN public.automations a ON a.id = pt.automation_id
                            WHERE pt.service_coverage_id = c.id AND pt.client_visible AND pt.status = 'completed'
                            ORDER BY COALESCE(pt.performed_on, (pt.completed_at AT TIME ZONE 'Europe/Madrid')::date) DESC NULLS LAST
                            LIMIT 60
                        ) s
                    ), '[]'::jsonb),
                    'tasks_in_progress', (SELECT count(*) FROM public.project_tasks pt
                                          WHERE pt.service_coverage_id = c.id AND pt.client_visible
                                            AND pt.status IN ('to_do', 'in_progress', 'pending_review')),
                    'time_log', COALESCE((
                        SELECT jsonb_agg(e ORDER BY (e ->> 'work_date') DESC)
                        FROM (
                            SELECT jsonb_build_object(
                                'id', w.id, 'work_date', w.work_date, 'minutes', w.minutes,
                                'activity_type', w.activity_type, 'counts_toward_allowance', w.counts_toward_allowance,
                                'task_title', CASE WHEN pt.client_visible THEN pt.title END) AS e
                            FROM public.work_time_entries w
                            LEFT JOIN public.project_tasks pt ON pt.id = w.project_task_id
                            WHERE w.coverage_id = c.id AND w.voided_at IS NULL
                            ORDER BY w.work_date DESC, w.created_at DESC
                            LIMIT 100
                        ) s
                    ), '[]'::jsonb)
                ) AS cov
                FROM public.service_coverages c
                WHERE c.company_id = v_company
                  AND c.status <> 'scheduled'
                  AND (c.status NOT IN ('cancelled', 'completed', 'expired')
                       OR COALESCE(c.ends_on, (c.updated_at AT TIME ZONE 'Europe/Madrid')::date) >= v_today - 180)
            ) q
        ), '[]'::jsonb),
        'automations', COALESCE((
            SELECT jsonb_agg(x ORDER BY (x ->> 'sort_key'), (x ->> 'name'))
            FROM (
                SELECT jsonb_build_object(
                    'sort_key', CASE a.health_status WHEN 'failing' THEN '0' WHEN 'warning' THEN '1' ELSE '2' END,
                    'id', a.id,
                    'name', a.nombre,
                    'purpose', a.purpose,
                    'project_name', p.nombre,
                    'health', CASE WHEN a.external_missing_since IS NOT NULL THEN 'review' ELSE a.health_status END,
                    'active', COALESCE(a.external_active, a.estado = 'activo'),
                    'last_execution_at', a.last_execution_at,
                    'last_execution_ok', CASE WHEN a.last_execution_status IS NULL THEN NULL ELSE a.last_execution_status = 'exito' END,
                    'last_success_at', (SELECT max(r.finalizacion) FROM public.automation_runs r
                                        WHERE r.automation_id = a.id AND r.estado = 'exito'),
                    'runs_7d', (SELECT count(*) FROM public.automation_runs r
                                WHERE r.automation_id = a.id AND r.inicio >= now() - interval '7 days'),
                    'failures_7d', (SELECT count(*) FROM public.automation_runs r
                                    WHERE r.automation_id = a.id AND r.estado = 'error' AND r.inicio >= now() - interval '7 days'),
                    'open_incident', EXISTS (SELECT 1 FROM public.automation_incidents i
                                             WHERE i.automation_id = a.id AND i.status IN ('open', 'investigating')),
                    'incident_since', (SELECT min(i.opened_at) FROM public.automation_incidents i
                                       WHERE i.automation_id = a.id AND i.status IN ('open', 'investigating')),
                    'covered_by', COALESCE((
                        SELECT jsonb_agg(DISTINCT jsonb_build_object('coverage_type', c.coverage_type, 'title', c.title))
                        FROM public.service_coverage_items it
                        JOIN public.service_coverages c ON c.id = it.coverage_id
                        WHERE it.automation_id = a.id AND c.company_id = v_company
                          AND public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on, v_today) IN ('active', 'expiring', 'paused')
                    ), '[]'::jsonb)
                ) AS x
                FROM public.automations a
                LEFT JOIN public.projects p ON p.id = a.project_id AND p.company_id = v_company
                WHERE a.company_id = v_company AND a.scope = 'client' AND NOT COALESCE(a.external_archived, false)
                  -- 235: solo las visibles y con la asignación confirmada por un trabajador.
                  AND a.client_visible AND a.client_assignment_confirmed_at IS NOT NULL
            ) s
        ), '[]'::jsonb)
    );
END;
$function$;


-- -----------------------------------------------------------------------------
-- 9. Registro del CRM: campos nuevos
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_automations_registry()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    PERFORM public.require_current_worker_permission('automations.read');
    RETURN jsonb_build_object(
        'generated_at', now(),
        'automations', COALESCE((
            SELECT jsonb_agg(row_to_json(x) ORDER BY x.nombre)
            FROM (
                SELECT a.id, a.nombre, a.descripcion, a.estado, a.scope, a.company_id, c.company_name,
                       a.project_id, p.nombre AS project_name, a.provider_code, pr.name AS provider_name,
                       a.connection_id, cn.name AS connection_name,
                       a.external_id, a.external_url, a.external_project_name, a.external_folder_path, a.external_tags,
                       a.external_active, a.external_archived, a.external_missing_since, a.trigger_types, a.integrations,
                       a.frecuencia, a.owner_worker_id, w.display_name AS owner_name, a.purpose, a.technology,
                       a.criticality, a.health_status, a.health_changed_at, a.last_execution_at, a.last_execution_status,
                       a.ultima_ejecucion_exitosa AS last_success_at, a.last_error_at, a.last_error_message, a.last_synced_at,
                       a.classification_source, a.error_workflow_configured, a.created_at,
                       -- 235
                       a.classified_at, a.client_visible, a.client_assignment_confirmed_at, a.client_assignment_confirmed_by,
                       a.installed_on, a.complexity,
                       public.automation_assignment_is_locked(a) AS assignment_locked,
                       (SELECT q.id FROM public.automation_assignment_change_requests q
                        WHERE q.automation_id = a.id AND q.status = 'pending') AS pending_assignment_request_id,
                       (SELECT count(*) FROM public.automation_runs r WHERE r.automation_id = a.id AND COALESCE(r.inicio, r.created_at) > now() - interval '24 hours') AS runs_24h,
                       (SELECT count(*) FROM public.automation_runs r WHERE r.automation_id = a.id AND r.estado = 'error' AND COALESCE(r.inicio, r.created_at) > now() - interval '24 hours') AS errors_24h,
                       (SELECT count(*) FROM public.automation_runs r WHERE r.automation_id = a.id AND COALESCE(r.inicio, r.created_at) > now() - interval '7 days') AS runs_7d,
                       (SELECT count(*) FROM public.automation_runs r WHERE r.automation_id = a.id AND r.estado = 'error' AND COALESCE(r.inicio, r.created_at) > now() - interval '7 days') AS errors_7d,
                       (SELECT count(*) FROM public.automation_incidents i WHERE i.automation_id = a.id AND i.status IN ('open', 'investigating')) AS open_incidents
                FROM public.automations a
                LEFT JOIN public.companies c ON c.id = a.company_id
                LEFT JOIN public.projects p ON p.id = a.project_id
                LEFT JOIN public.automation_providers pr ON pr.code = a.provider_code
                LEFT JOIN public.automation_connections cn ON cn.id = a.connection_id
                LEFT JOIN public.workers w ON w.id = a.owner_worker_id
            ) x
        ), '[]'::jsonb),
        'connections', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', cn.id, 'name', cn.name, 'provider_code', cn.provider_code, 'status', cn.status,
                'last_sync_at', cn.last_sync_at, 'last_sync_status', cn.last_sync_status,
                'expected_sync_interval_seconds', cn.expected_sync_interval_seconds) ORDER BY cn.name)
            FROM public.automation_connections cn
        ), '[]'::jsonb),
        'incidents', COALESCE((
            SELECT jsonb_agg(row_to_json(x) ORDER BY x.opened_at DESC)
            FROM (
                SELECT i.id, i.automation_id, a.nombre AS automation_name, i.scope, i.company_id, c.company_name,
                       i.title, i.severity, i.status, i.source, i.opened_at, i.last_failure_at, i.failure_count,
                       i.last_error_message, i.recovered_at, i.assigned_worker_id, w.display_name AS assigned_name,
                       i.resolved_at, i.resolution
                FROM public.automation_incidents i
                JOIN public.automations a ON a.id = i.automation_id
                LEFT JOIN public.companies c ON c.id = i.company_id
                LEFT JOIN public.workers w ON w.id = i.assigned_worker_id
                WHERE i.status IN ('open', 'investigating') OR i.resolved_at > now() - interval '30 days'
                ORDER BY i.opened_at DESC
                LIMIT 300
            ) x
        ), '[]'::jsonb),
        'recent_failures', COALESCE((
            SELECT jsonb_agg(row_to_json(x))
            FROM (
                SELECT r.id, r.automation_id, a.nombre AS automation_name, a.scope, c.company_name,
                       COALESCE(r.inicio, r.created_at) AS started_at, r.error, r.error_node, r.trigger_mode
                FROM public.automation_runs r
                JOIN public.automations a ON a.id = r.automation_id
                LEFT JOIN public.companies c ON c.id = a.company_id
                WHERE r.estado = 'error'
                ORDER BY COALESCE(r.inicio, r.created_at) DESC
                LIMIT 20
            ) x
        ), '[]'::jsonb)
    );
END;
$function$;


NOTIFY pgrst, 'reload schema';

COMMIT;
