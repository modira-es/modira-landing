-- =============================================================================
-- 250 · Pausas del plazo de aceptación de una entrega: retirada sin mínimo y límite
-- =============================================================================
-- Hasta ahora (236), cada vez que se cerraba la última incidencia de una entrega, el
-- plazo se reanudaba con máx(días hábiles que quedaban, 5). Eso también valía cuando
-- era el propio cliente quien retiraba su incidencia, así que abrir y retirar
-- incidencias alargaba el plazo sin límite y la aceptación tácita no llegaba nunca.
--
-- Desde esta migración:
--   1. Si en el periodo en pausa ninguna incidencia la resolvió Modira (todas las
--      retiró el cliente), el plazo continúa con los días hábiles que quedaban, sin el
--      mínimo de 5 (con un mínimo técnico de 1). El mínimo de 5 se mantiene cuando
--      Modira ha corregido algo, porque entonces hay correcciones que revisar.
--   2. Cada entrega (delivery_number) admite como mucho delivery_max_pauses() = 3
--      pausas del plazo. A partir de la cuarta incidencia, la incidencia se registra y
--      se atiende igual, pero el plazo no se pausa: se avisa a Dirección y el cliente
--      ve en el seguimiento hasta cuándo sigue corriendo el plazo. Como antes, la
--      entrega no se acepta sola mientras haya una incidencia abierta
--      (process_expired_delivery_acceptances no cambia).
--   3. get_client_pending_deliveries devuelve pause_count y pause_limit, para que el
--      portal no muestre «Plazo en pausa» cuando el plazo está corriendo.
--
-- Reversión: docs/qa/backup-bd-prod-<fecha>/antes-de-250.sql (definiciones previas de
-- delivery_try_resume, open_delivery_incident y get_client_pending_deliveries) y
-- DROP FUNCTION de delivery_max_pauses() y delivery_pause_count(uuid, integer).
-- =============================================================================

-- Número máximo de pausas del plazo por entrega.
CREATE OR REPLACE FUNCTION public.delivery_max_pauses()
RETURNS integer
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public', 'pg_temp'
AS $$ SELECT 3 $$;
REVOKE ALL ON FUNCTION public.delivery_max_pauses() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.delivery_max_pauses() IS
    'Pausas del plazo de aceptación que admite cada entrega (250). Superadas, las incidencias siguen su curso pero el plazo no se pausa.';

-- Pausas ya usadas por una entrega: periodos de revisión de esa entrega que llegaron a pausarse.
CREATE OR REPLACE FUNCTION public.delivery_pause_count(p_project_id uuid, p_delivery_number integer)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT count(*)::int FROM public.project_delivery_acceptances a
    WHERE a.project_id = p_project_id AND a.delivery_number = p_delivery_number AND a.paused_at IS NOT NULL;
$$;
REVOKE ALL ON FUNCTION public.delivery_pause_count(uuid, integer) FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 1. Reanudación: mínimo de 5 días solo si Modira resolvió alguna incidencia
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.delivery_try_resume(p_project_id uuid)
RETURNS public.project_delivery_acceptances
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_cycle public.project_delivery_acceptances;
    v_new public.project_delivery_acceptances;
    v_subject text;
    v_days integer;
BEGIN
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    SELECT * INTO v_cycle FROM public.project_delivery_acceptances
    WHERE project_id = p_project_id AND status = 'paused' FOR UPDATE;
    IF NOT FOUND OR public.project_open_delivery_incidents(p_project_id) > 0 OR v_project.estado <> 'Aprobación pendiente' THEN
        RETURN NULL;
    END IF;

    -- Lo que Modira corrigió en este periodo (las incidencias retiradas no cuentan).
    SELECT string_agg('· ' || t.titulo || ': ' || t.resolution, E'\n' ORDER BY t.resolved_at)
    INTO v_subject
    FROM public.support_tickets t
    WHERE t.delivery_acceptance_id = v_cycle.id AND t.category = 'delivery_incident' AND t.resolution_type = 'resolved';

    IF v_subject IS NULL THEN
        -- Todas las incidencias las retiró el cliente: el plazo sigue donde estaba.
        v_days := GREATEST(COALESCE(v_cycle.remaining_business_days_at_pause, 0), 1);
    ELSE
        v_days := GREATEST(COALESCE(v_cycle.remaining_business_days_at_pause, 0), 5);
    END IF;

    UPDATE public.project_delivery_acceptances SET status = 'superseded', resumed_at = now(), decided_at = now()
    WHERE id = v_cycle.id;

    v_new := public.delivery_open_review_cycle(v_project, v_cycle.delivery_number,
        CASE WHEN v_subject IS NULL THEN v_cycle.review_scope ELSE 'correction' END,
        COALESCE(v_subject, v_cycle.review_subject), v_cycle.id, v_days, v_cycle.delivery_note,
        v_cycle.delivered_at, v_cycle.delivered_by);
    RETURN v_new;
END;
$$;
REVOKE ALL ON FUNCTION public.delivery_try_resume(uuid) FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. Abrir una incidencia: pausa el plazo solo si quedan pausas
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.open_delivery_incident(p_project_id uuid, p_title text, p_description text)
RETURNS public.support_tickets
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_cycle public.project_delivery_acceptances;
    v_ticket public.support_tickets;
    v_title text := btrim(COALESCE(p_title, ''));
    v_desc text := btrim(COALESCE(p_description, ''));
    v_today date := public.madrid_today();
    v_limit integer := public.delivery_max_pauses();
    v_pauses integer;
    v_pauses_now boolean := false;
BEGIN
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND OR NOT public.current_client_owns_project(v_project) THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('delivery:incident:' || auth.uid()::text, 20, 3600);
    IF v_project.estado <> 'Aprobación pendiente' THEN
        RAISE EXCEPTION 'Este proyecto no tiene una entrega pendiente de revisar';
    END IF;
    IF char_length(v_title) < 3 OR char_length(v_title) > 200 THEN
        RAISE EXCEPTION 'El título debe tener entre 3 y 200 caracteres';
    END IF;
    IF char_length(v_desc) < 10 OR char_length(v_desc) > 5000 THEN
        RAISE EXCEPTION 'Describe el problema (entre 10 y 5.000 caracteres)';
    END IF;
    SELECT * INTO v_cycle FROM public.project_delivery_acceptances
    WHERE project_id = p_project_id AND status IN ('pending', 'paused') FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'No hay un periodo de revisión abierto'; END IF;
    IF v_cycle.status = 'pending' AND now() > v_cycle.deadline_at THEN
        RAISE EXCEPTION 'El plazo de revisión de esta entrega ya ha terminado';
    END IF;

    INSERT INTO public.support_tickets (user_id, company_id, titulo, descripcion, prioridad, estado, category, project_id, delivery_acceptance_id)
    VALUES (auth.uid(), v_project.company_id, v_title, v_desc, 'alta', 'abierto', 'delivery_incident', p_project_id, v_cycle.id)
    RETURNING * INTO v_ticket;
    INSERT INTO public.support_ticket_events (ticket_id, author_type, author_user_id, event_type, body, visible_to_client)
    VALUES (v_ticket.id, 'client', auth.uid(), 'comment', v_desc, true);

    IF v_cycle.status = 'pending' THEN
        v_pauses := public.delivery_pause_count(p_project_id, v_cycle.delivery_number);
        IF v_pauses < v_limit THEN
            UPDATE public.project_delivery_acceptances SET
                status = 'paused', paused_at = now(),
                remaining_business_days_at_pause = public.business_days_between(v_today, v_cycle.deadline_on)
            WHERE id = v_cycle.id;
            v_pauses_now := true;
        ELSE
            -- Límite alcanzado: la incidencia se atiende, pero el plazo sigue corriendo.
            INSERT INTO public.support_ticket_events (ticket_id, author_type, author_user_id, event_type, body, visible_to_client)
            VALUES (v_ticket.id, 'system', NULL, 'status_change',
                'Esta entrega ya ha pausado ' || v_limit || ' veces el plazo de revisión, que es el máximo. '
                || 'Revisaremos esta incidencia igual, pero el plazo sigue corriendo hasta el '
                || to_char(v_cycle.deadline_on, 'DD/MM/YYYY') || ' a las 23:59. '
                || 'No daremos la entrega por aceptada mientras esta incidencia siga abierta.', true);
            PERFORM public.notify_direction_workers('project_update',
                'Incidencia sin pausa del plazo: «' || v_project.nombre || '»',
                'El cliente ha abierto otra incidencia en la entrega de «' || v_project.nombre || '» («' || v_title
                    || '»). La entrega ya ha usado sus ' || v_limit || ' pausas, así que el plazo de aceptación no se pausa: vence el '
                    || to_char(v_cycle.deadline_on, 'DD/MM/YYYY') || '. Mientras la incidencia esté abierta no se acepta sola.',
                jsonb_build_object('event', 'delivery_pause_limit_reached', 'project_id', p_project_id,
                                   'ticket_id', v_ticket.id, 'acceptance_id', v_cycle.id, 'pause_count', v_pauses));
        END IF;
    END IF;

    PERFORM public.notify_workers(v_cycle.delivered_by, 'support.update', 'project_update',
        'Incidencia en una entrega',
        'El cliente ha abierto una incidencia en la entrega de «' || v_project.nombre || '»: ' || v_title
            || CASE WHEN v_pauses_now THEN '. El plazo de aceptación queda en pausa.'
                    WHEN v_cycle.status = 'paused' THEN '. El plazo de aceptación ya estaba en pausa.'
                    ELSE '. La entrega ya ha usado sus ' || v_limit || ' pausas: el plazo de aceptación sigue corriendo.' END,
        jsonb_build_object('project_id', p_project_id, 'ticket_id', v_ticket.id, 'event', 'delivery_incident_opened',
                           'deadline_paused', v_pauses_now OR v_cycle.status = 'paused'));
    RETURN v_ticket;
END;
$$;
REVOKE ALL ON FUNCTION public.open_delivery_incident(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.open_delivery_incident(uuid, text, text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 3. Entregas pendientes del cliente: pausas usadas y límite
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_client_pending_deliveries()
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_company uuid;
    v_today date := public.madrid_today();
BEGIN
    IF auth.uid() IS NULL OR NOT public.current_user_is_active() OR public.current_user_is_worker_account() THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    v_company := public.current_user_company_id();
    IF v_company IS NULL THEN RETURN '[]'::jsonb; END IF;

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'project_id', p.id,
            'project_name', p.nombre,
            'acceptance_id', a.id,
            'delivery_number', a.delivery_number,
            'delivered_at', a.delivered_at,
            'delivery_note', a.delivery_note,
            'review_scope', a.review_scope,
            'review_subject', a.review_subject,
            'status', a.status,
            'paused', a.status = 'paused',
            'pause_count', public.delivery_pause_count(p.id, a.delivery_number),
            'pause_limit', public.delivery_max_pauses(),
            'deadline_on', a.deadline_on,
            'deadline_at', a.deadline_at,
            'remaining_business_days', CASE WHEN a.status = 'paused' THEN a.remaining_business_days_at_pause
                                            ELSE GREATEST(public.business_days_between(v_today, a.deadline_on), 0) END,
            'incidents', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', t.id, 'titulo', t.titulo, 'descripcion', t.descripcion, 'estado', t.estado,
                    'created_at', t.created_at, 'resolution', t.resolution, 'resolution_type', t.resolution_type,
                    'resolved_at', t.resolved_at,
                    'events', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object('id', e.id, 'author_type', e.author_type, 'event_type', e.event_type,
                                                            'body', e.body, 'created_at', e.created_at) ORDER BY e.created_at)
                        FROM public.support_ticket_events e WHERE e.ticket_id = t.id AND e.visible_to_client
                    ), '[]'::jsonb)) ORDER BY t.created_at)
                FROM public.support_tickets t
                WHERE t.category = 'delivery_incident' AND t.delivery_acceptance_id IN (
                    SELECT x.id FROM public.project_delivery_acceptances x
                    WHERE x.project_id = p.id AND x.delivery_number = a.delivery_number)
            ), '[]'::jsonb)) ORDER BY a.deadline_on NULLS LAST)
        FROM public.projects p
        JOIN public.project_delivery_acceptances a ON a.project_id = p.id AND a.status IN ('pending', 'paused')
        WHERE p.company_id = v_company AND p.estado = 'Aprobación pendiente'
    ), '[]'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION public.get_client_pending_deliveries() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_client_pending_deliveries() TO authenticated;
