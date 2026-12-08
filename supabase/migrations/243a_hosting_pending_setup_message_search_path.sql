-- ============================================================
-- 243a_hosting_pending_setup_message_search_path.sql
-- Aviso del linter (function_search_path_mutable) tras aplicar 242:
-- hosting_pending_setup_message() no fijaba search_path. Devuelve un texto
-- constante, así que el riesgo era nulo, pero el protocolo exige fijarlo.
-- Reversión: ALTER FUNCTION public.hosting_pending_setup_message() RESET search_path;
-- ============================================================

BEGIN;

ALTER FUNCTION public.hosting_pending_setup_message() SET search_path TO 'public', 'pg_temp';

COMMIT;
