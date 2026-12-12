-- =============================================================================
-- 279 · Tickets: asignación, primera respuesta, alta por el personal y tiempo
--       por ticket (funciones por rol, 11).
--
-- 1. Asignación: support_tickets.assigned_worker_id / assigned_at (nulas).
--    assign_support_ticket(p_ticket_id, p_worker_id):
--      · «Asignarme» (o quitármelo) con support.update;
--      · asignar a otra persona o quitar la asignación ajena, con el permiso
--        nuevo support.assign (Dirección y Soporte);
--      · el asignado debe ser un trabajador activo con support.read.
--    Aviso al asignado y evento interno (no visible para el cliente).
-- 2. Primera respuesta: support_tickets.first_response_at, rellenada por un
--    trigger en support_ticket_events con el primer evento del PERSONAL visible
--    para el cliente (comentario o resolución). No cuentan los del cliente, las
--    notas internas ni los cambios de estado. Backfill con el mismo criterio.
-- 3. Las tres columnas solo las cambian estas funciones: un UPDATE directo por la
--    API (RLS support.update) que las toque se rechaza.
-- 4. Alta por el personal: create_support_ticket_for_company (support.create).
--    Mismo INSERT que el portal: numeración de 248, mismos triggers y flujo.
--    El ticket pertenece a un usuario activo de la empresa (lo ve en el portal).
-- 5. Tiempo por ticket: work_time_entries.support_ticket_id (nulo) y
--    log_ticket_work_time, que registra con log_work_time (mismas validaciones y
--    la misma forma de contar para Care o garantía) y enlaza el ticket.
--    log_work_time no cambia.
-- 6. Lecturas: list_support_assignees, list_support_companies, list_company_ticket_owners,
--    get_ticket_work_time y get_support_kpis
--    (indicadores del inicio de Soporte).
-- Reversión: docs/qa/funciones-por-rol/reversion-279.sql (fuera del repo).
-- =============================================================================
BEGIN;

INSERT INTO public.worker_permissions (code, resource, action, description) VALUES
    ('support.assign', 'support', 'assign', 'Asignar tickets de soporte a otra persona o quitar la asignación.')
ON CONFLICT (code) DO NOTHING;
INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM public.worker_roles r JOIN public.worker_permissions p ON p.code = 'support.assign'
WHERE r.code IN ('direction', 'support')
ON CONFLICT DO NOTHING;

ALTER TABLE public.support_tickets
    ADD COLUMN IF NOT EXISTS assigned_worker_id uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS assigned_at timestamptz,
    ADD COLUMN IF NOT EXISTS first_response_at timestamptz;
CREATE INDEX IF NOT EXISTS support_tickets_assigned_idx ON public.support_tickets (assigned_worker_id) WHERE assigned_worker_id IS NOT NULL;
COMMENT ON COLUMN public.support_tickets.assigned_worker_id IS '279: persona del personal asignada. Solo por assign_support_ticket.';
COMMENT ON COLUMN public.support_tickets.first_response_at IS '279: primera respuesta del personal visible para el cliente (trigger en support_ticket_events).';

ALTER TABLE public.work_time_entries
    ADD COLUMN IF NOT EXISTS support_ticket_id uuid REFERENCES public.support_tickets(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS work_time_entries_ticket_idx ON public.work_time_entries (support_ticket_id) WHERE support_ticket_id IS NOT NULL;
COMMENT ON COLUMN public.work_time_entries.support_ticket_id IS '279: ticket al que se imputa el tiempo. No cambia cómo cuenta para Care o garantía.';

-- 3. Columnas protegidas frente a la API (las funciones SECURITY DEFINER no pasan por aquí).
CREATE OR REPLACE FUNCTION public.support_tickets_guard_operations()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
    IF current_user NOT IN ('authenticated', 'anon') THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'INSERT' THEN
        NEW.assigned_worker_id := NULL;
        NEW.assigned_at := NULL;
        NEW.first_response_at := NULL;
        RETURN NEW;
    END IF;
    IF NEW.assigned_worker_id IS DISTINCT FROM OLD.assigned_worker_id
       OR NEW.assigned_at IS DISTINCT FROM OLD.assigned_at
       OR NEW.first_response_at IS DISTINCT FROM OLD.first_response_at THEN
        RAISE EXCEPTION 'La asignación y la primera respuesta solo se cambian con sus acciones' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.support_tickets_guard_operations() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS support_tickets_guard_operations ON public.support_tickets;
CREATE TRIGGER support_tickets_guard_operations
    BEFORE INSERT OR UPDATE ON public.support_tickets
    FOR EACH ROW EXECUTE FUNCTION public.support_tickets_guard_operations();

-- Un evento cuenta como respuesta del personal.
CREATE OR REPLACE FUNCTION public.support_event_is_staff_response(p_author_type text, p_event_type text, p_visible boolean)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$ SELECT p_author_type = 'worker' AND COALESCE(p_visible, false) AND p_event_type IN ('comment', 'resolution'); $$;
REVOKE ALL ON FUNCTION public.support_event_is_staff_response(text, text, boolean) FROM PUBLIC, anon;

-- 2. Primera respuesta.
CREATE OR REPLACE FUNCTION public.support_ticket_events_first_response()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF public.support_event_is_staff_response(NEW.author_type, NEW.event_type, NEW.visible_to_client) THEN
        UPDATE public.support_tickets SET first_response_at = NEW.created_at
        WHERE id = NEW.ticket_id AND first_response_at IS NULL;
    END IF;
    RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.support_ticket_events_first_response() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS support_ticket_events_first_response ON public.support_ticket_events;
CREATE TRIGGER support_ticket_events_first_response
    AFTER INSERT ON public.support_ticket_events
    FOR EACH ROW EXECUTE FUNCTION public.support_ticket_events_first_response();

-- Backfill (sin tocar updated_at: es un dato derivado del historial).
ALTER TABLE public.support_tickets DISABLE TRIGGER support_tickets_updated_at;
UPDATE public.support_tickets t
SET first_response_at = fr.first_at
FROM (SELECT e.ticket_id, min(e.created_at) AS first_at
      FROM public.support_ticket_events e
      WHERE public.support_event_is_staff_response(e.author_type, e.event_type, e.visible_to_client)
      GROUP BY e.ticket_id) fr
WHERE fr.ticket_id = t.id AND t.first_response_at IS NULL;
ALTER TABLE public.support_tickets ENABLE TRIGGER support_tickets_updated_at;

-- ¿Puede este trabajador atender tickets? (activo y con support.read por alguno de sus roles)
CREATE OR REPLACE FUNCTION public.worker_can_handle_support(p_worker_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.workers w
        JOIN public.profiles pr ON pr.id = w.auth_user_id AND pr.status = 'active'
        JOIN public.worker_role_assignments wra ON wra.worker_auth_user_id = w.auth_user_id
        JOIN public.worker_roles wr ON wr.id = wra.role_id AND wr.is_active
        JOIN public.worker_role_permissions wrp ON wrp.role_id = wr.id
        JOIN public.worker_permissions wp ON wp.id = wrp.permission_id AND wp.code = 'support.read'
        WHERE w.id = p_worker_id AND w.is_active);
$$;
REVOKE ALL ON FUNCTION public.worker_can_handle_support(uuid) FROM PUBLIC, anon, authenticated;

-- 1. Asignación.
CREATE OR REPLACE FUNCTION public.assign_support_ticket(p_ticket_id uuid, p_worker_id uuid)
RETURNS public.support_tickets
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_me uuid := public.current_worker_id();
    v_ticket public.support_tickets;
    v_name text;
BEGIN
    PERFORM public.require_current_worker_permission('support.update');
    IF v_me IS NULL THEN RAISE EXCEPTION 'Se requiere un trabajador activo' USING ERRCODE = '42501'; END IF;
    PERFORM public.enforce_security_rate_limit('support:assign:' || auth.uid()::text, 120, 3600);
    SELECT * INTO v_ticket FROM public.support_tickets WHERE id = p_ticket_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud no encontrada'; END IF;
    IF v_ticket.estado = 'cerrado' THEN RAISE EXCEPTION 'El ticket está cerrado'; END IF;
    IF v_ticket.assigned_worker_id IS NOT DISTINCT FROM p_worker_id THEN RETURN v_ticket; END IF;

    -- Asignarse a uno mismo o quitarse: support.update. Todo lo demás: support.assign.
    IF NOT (p_worker_id = v_me OR (p_worker_id IS NULL AND v_ticket.assigned_worker_id = v_me)) THEN
        PERFORM public.require_current_worker_permission('support.assign');
    END IF;
    IF p_worker_id IS NOT NULL AND NOT public.worker_can_handle_support(p_worker_id) THEN
        RAISE EXCEPTION 'Esa persona no puede atender tickets';
    END IF;

    UPDATE public.support_tickets
    SET assigned_worker_id = p_worker_id, assigned_at = CASE WHEN p_worker_id IS NULL THEN NULL ELSE now() END
    WHERE id = p_ticket_id
    RETURNING * INTO v_ticket;

    SELECT COALESCE(NULLIF(w.display_name, ''), 'otra persona') INTO v_name FROM public.workers w WHERE w.id = p_worker_id;
    INSERT INTO public.support_ticket_events (ticket_id, author_type, author_user_id, event_type, body, visible_to_client)
    VALUES (p_ticket_id, 'worker', auth.uid(), 'status_change',
            CASE WHEN p_worker_id IS NULL THEN 'Ticket sin asignar.' ELSE 'Ticket asignado a ' || v_name || '.' END, false);
    IF p_worker_id IS NOT NULL AND p_worker_id <> v_me THEN
        PERFORM public.notify_workers(p_worker_id, NULL, 'system', 'Te han asignado un ticket',
            'T-' || lpad(v_ticket.ticket_number::text, 5, '0') || ' · ' || left(v_ticket.titulo, 150),
            jsonb_build_object('event', 'support_ticket_assigned', 'ticket_id', p_ticket_id));
    END IF;
    RETURN v_ticket;
END;
$$;
REVOKE ALL ON FUNCTION public.assign_support_ticket(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assign_support_ticket(uuid, uuid) TO authenticated;

-- Personas a las que se puede asignar (para el selector), con su carga de tickets abiertos.
CREATE OR REPLACE FUNCTION public.list_support_assignees()
RETURNS TABLE (worker_id uuid, display_name text, open_assigned bigint)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('support.read');
    RETURN QUERY
    SELECT w.id, COALESCE(NULLIF(w.display_name, ''), 'Sin nombre')::text,
           (SELECT count(*) FROM public.support_tickets t WHERE t.assigned_worker_id = w.id AND t.estado <> 'cerrado')
    FROM public.workers w
    WHERE w.is_active AND public.worker_can_handle_support(w.id)
    ORDER BY 2;
END;
$$;
REVOKE ALL ON FUNCTION public.list_support_assignees() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_support_assignees() TO authenticated;

-- 4. Alta por el personal en nombre de una empresa.
CREATE OR REPLACE FUNCTION public.create_support_ticket_for_company(
    p_company_id uuid, p_titulo text, p_descripcion text, p_prioridad text DEFAULT 'normal',
    p_project_id uuid DEFAULT NULL, p_user_id uuid DEFAULT NULL)
RETURNS public.support_tickets
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_ticket public.support_tickets;
    v_title text := btrim(COALESCE(p_titulo, ''));
    v_desc text := btrim(COALESCE(p_descripcion, ''));
    v_user uuid;
BEGIN
    PERFORM public.require_current_worker_permission('support.create');
    PERFORM public.enforce_security_rate_limit('support:staff_create:' || auth.uid()::text, 60, 3600);
    IF char_length(v_title) < 3 OR char_length(v_title) > 200 THEN
        RAISE EXCEPTION 'El asunto debe tener entre 3 y 200 caracteres';
    END IF;
    IF char_length(v_desc) < 10 OR char_length(v_desc) > 5000 THEN
        RAISE EXCEPTION 'Describe la solicitud (entre 10 y 5.000 caracteres)';
    END IF;
    IF COALESCE(p_prioridad, 'normal') NOT IN ('baja', 'normal', 'alta', 'urgente') THEN
        RAISE EXCEPTION 'La prioridad no es válida';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.companies c WHERE c.id = p_company_id AND c.is_active AND c.superseded_at IS NULL) THEN
        RAISE EXCEPTION 'La empresa no existe o ya no está vigente';
    END IF;
    IF p_project_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.projects p WHERE p.id = p_project_id AND p.company_id = p_company_id) THEN
        RAISE EXCEPTION 'El proyecto no es de esa empresa';
    END IF;
    -- Dueño: el usuario indicado o el usuario activo más antiguo de la empresa (no del personal).
    SELECT pr.id INTO v_user FROM public.profiles pr
    WHERE pr.company_id = p_company_id AND pr.status = 'active' AND pr.erased_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = pr.id)
      AND (p_user_id IS NULL OR pr.id = p_user_id)
    ORDER BY pr.created_at LIMIT 1;
    IF v_user IS NULL THEN
        RAISE EXCEPTION 'La empresa no tiene ningún usuario activo en el Área de Cliente: no se puede abrir el ticket a su nombre';
    END IF;

    INSERT INTO public.support_tickets (user_id, company_id, titulo, descripcion, prioridad, estado, category, project_id)
    VALUES (v_user, p_company_id, v_title, v_desc, COALESCE(p_prioridad, 'normal'), 'abierto', 'general', p_project_id)
    RETURNING * INTO v_ticket;

    INSERT INTO public.support_ticket_events (ticket_id, author_type, author_user_id, event_type, body, visible_to_client)
    VALUES (v_ticket.id, 'system', auth.uid(), 'comment', 'Solicitud abierta por el equipo de MODIRA en nombre de tu empresa.', true);
    INSERT INTO public.notifications (user_id, tipo, titulo, mensaje, metadata)
    VALUES (v_user, 'system', 'Hemos abierto una solicitud de soporte',
            'T-' || lpad(v_ticket.ticket_number::text, 5, '0') || ' · ' || left(v_title, 150) || '. Puedes seguirla en Soporte.',
            jsonb_build_object('event', 'support_ticket_opened_by_staff', 'ticket_id', v_ticket.id));
    PERFORM public.log_activity('support.ticket_created_by_staff', 'support_ticket', v_ticket.id,
        'Ticket abierto por el personal en nombre de la empresa', jsonb_build_object('company_id', p_company_id));
    RETURN v_ticket;
END;
$$;
REVOKE ALL ON FUNCTION public.create_support_ticket_for_company(uuid, text, text, text, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_support_ticket_for_company(uuid, text, text, text, uuid, uuid) TO authenticated;

-- Empresas vigentes en las que se puede abrir un ticket (Soporte no lee la tabla companies).
CREATE OR REPLACE FUNCTION public.list_support_companies()
RETURNS TABLE (company_id uuid, company_name text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('support.create');
    RETURN QUERY
    SELECT c.id, COALESCE(NULLIF(c.company_name, ''), c.legal_name, 'Empresa')::text
    FROM public.companies c
    WHERE c.is_active AND c.superseded_at IS NULL
      AND EXISTS (SELECT 1 FROM public.profiles pr
                  WHERE pr.company_id = c.id AND pr.status = 'active' AND pr.erased_at IS NULL
                    AND NOT EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = pr.id))
    ORDER BY 2;
END;
$$;
REVOKE ALL ON FUNCTION public.list_support_companies() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_support_companies() TO authenticated;

-- Usuarios de una empresa a cuyo nombre se puede abrir un ticket (para el alta del personal).
CREATE OR REPLACE FUNCTION public.list_company_ticket_owners(p_company_id uuid)
RETURNS TABLE (user_id uuid, nombre text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('support.create');
    RETURN QUERY
    SELECT pr.id, COALESCE(NULLIF(pr.nombre, ''), 'Usuario sin nombre')::text
    FROM public.profiles pr
    WHERE pr.company_id = p_company_id AND pr.status = 'active' AND pr.erased_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = pr.id)
    ORDER BY pr.created_at;
END;
$$;
REVOKE ALL ON FUNCTION public.list_company_ticket_owners(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_company_ticket_owners(uuid) TO authenticated;

-- 5. Tiempo por ticket.
CREATE OR REPLACE FUNCTION public.log_ticket_work_time(
    p_ticket_id uuid, p_coverage_id uuid, p_work_date date, p_minutes integer, p_description text,
    p_activity_type text DEFAULT 'support', p_counts_toward_allowance boolean DEFAULT true)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_ticket public.support_tickets;
    v_id uuid;
BEGIN
    PERFORM public.require_current_worker_permission('support.read');
    SELECT * INTO v_ticket FROM public.support_tickets WHERE id = p_ticket_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud no encontrada'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.service_coverages sc WHERE sc.id = p_coverage_id AND sc.company_id = v_ticket.company_id) THEN
        RAISE EXCEPTION 'La cobertura no es de la empresa del ticket';
    END IF;
    v_id := public.log_work_time(p_coverage_id, p_work_date, p_minutes, p_description,
                                 COALESCE(p_activity_type, 'support'), NULL, NULL, NULL, COALESCE(p_counts_toward_allowance, true));
    UPDATE public.work_time_entries SET support_ticket_id = p_ticket_id WHERE id = v_id;
    RETURN v_id;
END;
$$;
REVOKE ALL ON FUNCTION public.log_ticket_work_time(uuid, uuid, date, integer, text, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.log_ticket_work_time(uuid, uuid, date, integer, text, text, boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_ticket_work_time(p_ticket_id uuid)
RETURNS TABLE (entry_id uuid, work_date date, minutes integer, description text, activity_type text,
               counts_toward_allowance boolean, coverage_id uuid, worker_name text, created_at timestamptz)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('support.read');
    RETURN QUERY
    SELECT e.id, e.work_date, e.minutes, e.description, e.activity_type, e.counts_toward_allowance, e.coverage_id,
           COALESCE(NULLIF(w.display_name, ''), 'Personal')::text, e.created_at
    FROM public.work_time_entries e
    LEFT JOIN public.workers w ON w.id = e.worker_id
    WHERE e.support_ticket_id = p_ticket_id AND e.voided_at IS NULL
    ORDER BY e.work_date DESC, e.created_at DESC;
END;
$$;
REVOKE ALL ON FUNCTION public.get_ticket_work_time(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_ticket_work_time(uuid) TO authenticated;

-- 6. Indicadores del inicio de Soporte (periodo y periodo anterior de la misma duración).
CREATE OR REPLACE FUNCTION public.get_support_kpis(p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_to date := COALESCE(p_to, public.madrid_today());
    v_from date := COALESCE(p_from, COALESCE(p_to, public.madrid_today()) - 29);
    v_len integer;
    v_me uuid := public.current_worker_id();
    v_now jsonb;
    v_period jsonb;
    v_prev jsonb;
BEGIN
    PERFORM public.require_current_worker_permission('support.read');
    IF v_from > v_to THEN RAISE EXCEPTION 'El inicio del periodo no puede ser posterior al final.'; END IF;
    IF v_to - v_from > 1095 THEN RAISE EXCEPTION 'El periodo máximo es de 3 años.'; END IF;
    v_len := v_to - v_from + 1;

    SELECT jsonb_build_object(
        'open', count(*) FILTER (WHERE estado <> 'cerrado'),
        'in_progress', count(*) FILTER (WHERE estado = 'en_progreso'),
        'unassigned', count(*) FILTER (WHERE estado <> 'cerrado' AND assigned_worker_id IS NULL),
        'oldest_unassigned_at', min(created_at) FILTER (WHERE estado <> 'cerrado' AND assigned_worker_id IS NULL),
        'urgent', count(*) FILTER (WHERE estado <> 'cerrado' AND prioridad = 'urgente'),
        'mine', count(*) FILTER (WHERE estado <> 'cerrado' AND assigned_worker_id = v_me),
        'awaiting_first_response', count(*) FILTER (WHERE estado <> 'cerrado' AND first_response_at IS NULL))
    INTO v_now FROM public.support_tickets;

    WITH bounds AS (
        SELECT 'period' AS k, v_from AS f, v_to AS t
        UNION ALL SELECT 'previous', v_from - v_len, v_from - 1
    ),
    agg AS (
        SELECT b.k,
               (SELECT count(*) FROM public.support_tickets s
                 WHERE (s.created_at AT TIME ZONE 'Europe/Madrid')::date BETWEEN b.f AND b.t) AS created,
               (SELECT round(avg(extract(epoch FROM (s.first_response_at - s.created_at)) / 3600.0)::numeric, 1)
                  FROM public.support_tickets s
                 WHERE s.first_response_at IS NOT NULL
                   AND (s.created_at AT TIME ZONE 'Europe/Madrid')::date BETWEEN b.f AND b.t) AS first_response_hours,
               (SELECT count(*) FROM public.support_tickets s
                 WHERE s.estado = 'cerrado' AND s.fecha_cierre IS NOT NULL
                   AND (s.fecha_cierre AT TIME ZONE 'Europe/Madrid')::date BETWEEN b.f AND b.t) AS closed,
               (SELECT round(avg(extract(epoch FROM (s.fecha_cierre - s.created_at)) / 3600.0)::numeric, 1)
                  FROM public.support_tickets s
                 WHERE s.estado = 'cerrado' AND s.fecha_cierre IS NOT NULL
                   AND (s.fecha_cierre AT TIME ZONE 'Europe/Madrid')::date BETWEEN b.f AND b.t) AS resolution_hours
        FROM bounds b
    )
    SELECT jsonb_object_agg(k, jsonb_build_object('created', created, 'closed', closed,
               'first_response_avg_hours', first_response_hours, 'resolution_avg_hours', resolution_hours))
    INTO v_period FROM agg;

    RETURN jsonb_build_object('from', v_from, 'to', v_to, 'now', v_now,
                              'period', v_period -> 'period', 'previous', v_period -> 'previous');
END;
$$;
REVOKE ALL ON FUNCTION public.get_support_kpis(date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_support_kpis(date, date) TO authenticated;

COMMIT;
