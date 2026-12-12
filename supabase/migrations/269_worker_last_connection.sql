-- =============================================================================
-- 269 · Última conexión real del trabajador (funciones por rol, 14).
--
-- auth.users.last_sign_in_at se sobrescribe en cada acceso y profiles.
-- fecha_ultimo_login no la actualiza nada, así que «desde tu última conexión»
-- no tenía con qué compararse.
-- - Tabla worker_connections (una fila por trabajador). No se usan columnas de
--   workers porque su trigger workers_security_audit registraría cada acceso
--   como un cambio de seguridad.
-- - touch_worker_session(): el CRM la llama una vez cuando la sesión ya está
--   completa (MFA). Si la sesión del JWT (session_id) es nueva, la conexión
--   actual pasa a ser la anterior; si es la misma sesión (recargas, renovación
--   del token), no cambia nada. El CRM no espera su respuesta para entrar.
-- - get_my_last_connection(): la conexión anterior del trabajador.
-- Sin acceso directo a la tabla: solo por estas RPC.
-- Reversión: docs/qa/funciones-por-rol/reversion-269.sql (fuera del repo).
-- =============================================================================
BEGIN;

CREATE TABLE IF NOT EXISTS public.worker_connections (
    worker_id uuid PRIMARY KEY REFERENCES public.workers(id) ON DELETE CASCADE,
    last_seen_at timestamptz NOT NULL,
    previous_seen_at timestamptz,
    last_session_id text,
    updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.worker_connections ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.worker_connections FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.worker_connections IS
    '269: conexión actual y anterior de cada trabajador, para «desde tu última conexión». Solo por touch_worker_session / get_my_last_connection.';

CREATE OR REPLACE FUNCTION public.touch_worker_session()
RETURNS timestamptz
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_worker uuid := public.current_worker_id();
    v_session text := nullif(auth.jwt() ->> 'session_id', '');
    v_row public.worker_connections;
BEGIN
    IF v_worker IS NULL THEN
        RAISE EXCEPTION 'Se requiere un trabajador activo' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_row FROM public.worker_connections WHERE worker_id = v_worker FOR UPDATE;
    IF NOT FOUND THEN
        INSERT INTO public.worker_connections (worker_id, last_seen_at, previous_seen_at, last_session_id)
        VALUES (v_worker, now(), NULL, v_session);
        RETURN NULL;
    END IF;
    -- Misma sesión (o sin identificador de sesión y visto hace menos de 30 min): sin cambios.
    IF (v_session IS NOT NULL AND v_session = v_row.last_session_id)
       OR (v_session IS NULL AND v_row.last_seen_at > now() - interval '30 minutes') THEN
        RETURN v_row.previous_seen_at;
    END IF;
    UPDATE public.worker_connections
    SET previous_seen_at = v_row.last_seen_at, last_seen_at = now(), last_session_id = v_session, updated_at = now()
    WHERE worker_id = v_worker;
    RETURN v_row.last_seen_at;
END;
$$;
REVOKE ALL ON FUNCTION public.touch_worker_session() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.touch_worker_session() TO authenticated;

CREATE OR REPLACE FUNCTION public.get_my_last_connection()
RETURNS TABLE (previous_seen_at timestamptz, last_seen_at timestamptz)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_worker uuid := public.current_worker_id();
BEGIN
    IF v_worker IS NULL THEN
        RAISE EXCEPTION 'Se requiere un trabajador activo' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY SELECT c.previous_seen_at, c.last_seen_at FROM public.worker_connections c WHERE c.worker_id = v_worker;
END;
$$;
REVOKE ALL ON FUNCTION public.get_my_last_connection() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_last_connection() TO authenticated;

COMMIT;
