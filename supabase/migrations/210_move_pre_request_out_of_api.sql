-- ============================================================
-- 210 · El pre-request del rate limit fuera del esquema expuesto
--
-- PostgREST necesita que anon/authenticated puedan EJECUTAR la función
-- de db_pre_request, pero no hace falta que sea invocable como RPC.
-- Se mueve a un esquema no expuesto por la Data API (advisor 0028).
-- ============================================================
BEGIN;

CREATE SCHEMA IF NOT EXISTS api_guard;
REVOKE ALL ON SCHEMA api_guard FROM PUBLIC;
GRANT USAGE ON SCHEMA api_guard TO anon, authenticated, service_role, authenticator;

ALTER FUNCTION public.check_api_request() SET SCHEMA api_guard;
REVOKE ALL ON FUNCTION api_guard.check_api_request() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_guard.check_api_request() TO anon, authenticated, service_role, authenticator;

ALTER ROLE authenticator SET pgrst.db_pre_request = 'api_guard.check_api_request';
NOTIFY pgrst, 'reload config';

COMMIT;
