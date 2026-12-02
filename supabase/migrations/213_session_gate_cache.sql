-- ============================================================
-- 213 · Rendimiento de la puerta de sesión (revisión M7)
--
-- current_session_security_block() se evalúa dentro de
-- current_user_is_worker() y current_user_is_active(), que las policies
-- llaman fila a fila: medido, multiplicaba por 3-6 el coste de RLS
-- (storage.objects 384 → 1.627 ms con 143 filas). Se cachea el resultado
-- en variables de configuración locales a la transacción (una petición de
-- PostgREST = una transacción), con clave usuario + aal para que nunca se
-- reutilice entre identidades. Solo funciones SECURITY DEFINER de la BD
-- pueden escribir estas variables: la Data API no permite SET.
-- ============================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.current_session_security_block()
RETURNS TEXT
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_uid   UUID := auth.uid();
    v_aal   TEXT;
    v_key   TEXT;
    v_res   TEXT;
BEGIN
    IF v_uid IS NULL THEN
        RETURN NULL;
    END IF;
    v_aal := coalesce(auth.jwt() ->> 'aal', 'aal1');
    v_key := v_uid::text || '|' || v_aal;

    IF current_setting('modira.ssb_key', true) = v_key THEN
        RETURN nullif(current_setting('modira.ssb_val', true), '-');
    END IF;

    v_res := CASE
        WHEN EXISTS (SELECT 1 FROM public.account_password_change_required r WHERE r.user_id = v_uid)
            THEN 'password_change_required'
        WHEN v_aal <> 'aal2'
             AND EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id = v_uid AND f.status = 'verified')
            THEN 'mfa_challenge_required'
        WHEN v_aal <> 'aal2'
             AND (SELECT s.require_mfa_for_workers FROM public.security_settings s WHERE s.id)
             AND EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = v_uid AND w.is_active)
            THEN 'mfa_enrollment_required'
        ELSE NULL
    END;

    PERFORM set_config('modira.ssb_key', v_key, true);
    PERFORM set_config('modira.ssb_val', coalesce(v_res, '-'), true);
    RETURN v_res;
END;
$$;
REVOKE ALL ON FUNCTION public.current_session_security_block() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_session_security_block() TO authenticated, service_role;

-- Los cambios que afectan a la puerta invalidan la caché de la transacción.
CREATE OR REPLACE FUNCTION public.invalidate_session_gate_cache()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    PERFORM set_config('modira.ssb_key', '', true);
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS account_password_change_required_invalidate ON public.account_password_change_required;
CREATE TRIGGER account_password_change_required_invalidate
    AFTER INSERT OR UPDATE OR DELETE ON public.account_password_change_required
    FOR EACH STATEMENT EXECUTE FUNCTION public.invalidate_session_gate_cache();

DROP TRIGGER IF EXISTS security_settings_invalidate ON public.security_settings;
CREATE TRIGGER security_settings_invalidate
    AFTER INSERT OR UPDATE OR DELETE ON public.security_settings
    FOR EACH STATEMENT EXECUTE FUNCTION public.invalidate_session_gate_cache();

DROP TRIGGER IF EXISTS modira_mfa_factors_invalidate ON auth.mfa_factors;
CREATE TRIGGER modira_mfa_factors_invalidate
    AFTER INSERT OR UPDATE OR DELETE ON auth.mfa_factors
    FOR EACH STATEMENT EXECUTE FUNCTION public.invalidate_session_gate_cache();

COMMIT;
