-- =============================================================================
-- 280 · Satisfacción del cliente con el soporte (funciones por rol, 12).
--
-- - support_ticket_feedback: una valoración (1-5) y un comentario opcional por
--   ticket, que deja el cliente en el portal cuando el ticket está cerrado.
--   Opcional y una sola vez (clave primaria = ticket).
-- - RLS: el cliente lee las de su empresa; el personal, con el permiso nuevo
--   support.feedback.read (Dirección y Soporte). Escritura solo por RPC.
-- - submit_support_ticket_feedback: cliente activo de la empresa del ticket,
--   ticket cerrado, una vez. Si la nota es 1 o 2, aviso a Soporte.
-- - get_support_satisfaction(p_from, p_to): media, número, reparto y últimos
--   comentarios del periodo.
-- - Supresión de la cuenta: se borra el comentario y la valoración queda sin
--   usuario (trigger sobre profiles.erased_at).
-- Privacidad: información de privacidad 3.3 (migración 281). Hasta que esté en
-- vigor, submit_support_ticket_feedback no admite valoraciones.
-- Reversión: docs/qa/funciones-por-rol/reversion-280.sql (fuera del repo).
-- =============================================================================
BEGIN;

INSERT INTO public.worker_permissions (code, resource, action, description) VALUES
    ('support.feedback.read', 'support.feedback', 'read', 'Ver las valoraciones de los clientes sobre el soporte.')
ON CONFLICT (code) DO NOTHING;
INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM public.worker_roles r JOIN public.worker_permissions p ON p.code = 'support.feedback.read'
WHERE r.code IN ('direction', 'support')
ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS public.support_ticket_feedback (
    ticket_id uuid PRIMARY KEY REFERENCES public.support_tickets(id) ON DELETE CASCADE,
    user_id uuid,
    company_id uuid REFERENCES public.companies(id) ON DELETE SET NULL,
    rating smallint NOT NULL CHECK (rating BETWEEN 1 AND 5),
    comment text CHECK (comment IS NULL OR char_length(comment) <= 1000),
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS support_ticket_feedback_created_idx ON public.support_ticket_feedback (created_at DESC);
ALTER TABLE public.support_ticket_feedback ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.support_ticket_feedback FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.support_ticket_feedback TO authenticated;
COMMENT ON TABLE public.support_ticket_feedback IS
    '280: valoración opcional (1-5) y comentario del cliente al cerrar un ticket. Una por ticket.';

DROP POLICY IF EXISTS support_ticket_feedback_client_select ON public.support_ticket_feedback;
CREATE POLICY support_ticket_feedback_client_select ON public.support_ticket_feedback
    FOR SELECT TO authenticated
    USING (public.current_user_is_active() AND NOT public.current_user_is_worker_account()
           AND company_id = ANY (public.current_user_company_lineage()));
DROP POLICY IF EXISTS support_ticket_feedback_worker_select ON public.support_ticket_feedback;
CREATE POLICY support_ticket_feedback_worker_select ON public.support_ticket_feedback
    FOR SELECT TO authenticated
    USING (public.current_user_is_worker() AND public.current_worker_has_permission('support.feedback.read'));

CREATE OR REPLACE FUNCTION public.submit_support_ticket_feedback(p_ticket_id uuid, p_rating integer, p_comment text DEFAULT NULL)
RETURNS public.support_ticket_feedback
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_ticket public.support_tickets;
    v_row public.support_ticket_feedback;
    v_comment text := NULLIF(btrim(COALESCE(p_comment, '')), '');
BEGIN
    IF auth.uid() IS NULL OR NOT public.current_user_is_active() OR public.current_user_is_worker_account() THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('support:feedback:' || auth.uid()::text, 20, 3600);
    IF NOT public.privacy_information_at_least('3.3') THEN
        RAISE EXCEPTION 'La valoración todavía no está disponible';
    END IF;
    IF p_rating IS NULL OR p_rating NOT BETWEEN 1 AND 5 THEN RAISE EXCEPTION 'La valoración debe ser de 1 a 5'; END IF;
    IF v_comment IS NOT NULL AND char_length(v_comment) > 1000 THEN
        RAISE EXCEPTION 'El comentario no puede superar los 1.000 caracteres';
    END IF;
    SELECT * INTO v_ticket FROM public.support_tickets WHERE id = p_ticket_id;
    IF NOT FOUND OR NOT ((v_ticket.company_id IS NOT NULL AND v_ticket.company_id = ANY (public.current_user_company_lineage()))
                         OR (v_ticket.company_id IS NULL AND v_ticket.user_id = auth.uid())) THEN
        RAISE EXCEPTION 'Solicitud no encontrada';
    END IF;
    IF v_ticket.estado <> 'cerrado' THEN RAISE EXCEPTION 'Podrás valorar la atención cuando la solicitud esté cerrada'; END IF;
    IF EXISTS (SELECT 1 FROM public.support_ticket_feedback f WHERE f.ticket_id = p_ticket_id) THEN
        RAISE EXCEPTION 'Esta solicitud ya tiene una valoración';
    END IF;
    INSERT INTO public.support_ticket_feedback (ticket_id, user_id, company_id, rating, comment)
    VALUES (p_ticket_id, auth.uid(), v_ticket.company_id, p_rating, v_comment)
    RETURNING * INTO v_row;
    IF p_rating <= 2 THEN
        PERFORM public.notify_workers(v_ticket.assigned_worker_id, 'support.feedback.read', 'system',
            'Valoración baja de un cliente',
            'T-' || lpad(v_ticket.ticket_number::text, 5, '0') || ' ha recibido ' || p_rating || ' de 5.',
            jsonb_build_object('event', 'support_feedback_low', 'ticket_id', p_ticket_id, 'rating', p_rating));
    END IF;
    RETURN v_row;
END;
$$;
REVOKE ALL ON FUNCTION public.submit_support_ticket_feedback(uuid, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_support_ticket_feedback(uuid, integer, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_support_satisfaction(p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_to date := COALESCE(p_to, public.madrid_today());
    v_from date := COALESCE(p_from, COALESCE(p_to, public.madrid_today()) - 89);
    v_result jsonb;
BEGIN
    PERFORM public.require_current_worker_permission('support.feedback.read');
    IF v_from > v_to THEN RAISE EXCEPTION 'El inicio del periodo no puede ser posterior al final.'; END IF;
    WITH f AS (
        SELECT fb.*, t.ticket_number, t.titulo FROM public.support_ticket_feedback fb
        JOIN public.support_tickets t ON t.id = fb.ticket_id
        WHERE (fb.created_at AT TIME ZONE 'Europe/Madrid')::date BETWEEN v_from AND v_to
    )
    SELECT jsonb_build_object(
        'from', v_from, 'to', v_to,
        'count', (SELECT count(*) FROM f),
        'average', (SELECT round(avg(rating)::numeric, 2) FROM f),
        'distribution', (SELECT jsonb_object_agg(s::text, (SELECT count(*) FROM f WHERE f.rating = s)) FROM generate_series(1, 5) s),
        'closed_in_period', (SELECT count(*) FROM public.support_tickets t WHERE t.estado = 'cerrado'
                               AND (t.fecha_cierre AT TIME ZONE 'Europe/Madrid')::date BETWEEN v_from AND v_to),
        'latest', COALESCE((SELECT jsonb_agg(jsonb_build_object('ticket_id', x.ticket_id, 'ticket_number', x.ticket_number,
                       'titulo', x.titulo, 'rating', x.rating, 'comment', x.comment, 'created_at', x.created_at) ORDER BY x.created_at DESC)
                    FROM (SELECT * FROM f ORDER BY created_at DESC LIMIT 20) x), '[]'::jsonb)
    ) INTO v_result;
    RETURN v_result;
END;
$$;
REVOKE ALL ON FUNCTION public.get_support_satisfaction(date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_support_satisfaction(date, date) TO authenticated;

-- Supresión de la cuenta: comentario borrado, valoración sin usuario.
CREATE OR REPLACE FUNCTION public.support_feedback_on_profile_erased()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    UPDATE public.support_ticket_feedback SET comment = NULL, user_id = NULL WHERE user_id = NEW.id;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.support_feedback_on_profile_erased() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS profiles_erased_support_feedback ON public.profiles;
CREATE TRIGGER profiles_erased_support_feedback
    AFTER UPDATE OF erased_at ON public.profiles
    FOR EACH ROW WHEN (OLD.erased_at IS NULL AND NEW.erased_at IS NOT NULL)
    EXECUTE FUNCTION public.support_feedback_on_profile_erased();

COMMIT;
