-- ============================================================================
-- 257 · Conservación del registro de auditoría de seguridad
-- ============================================================================
-- security_audit_log (185) copia la fila completa de profiles, workers,
-- worker_* y payroll_* en old_data/new_data, es inmutable y ningún proceso
-- la purgaba: los datos de una cuenta suprimida (231) seguían ahí y los
-- registros no se borraban a los 12 meses que dicen los textos de
-- privacidad. hr_audit_log (solo nombres de campos) tampoco se purgaba.
--
-- 1. El trigger de inmutabilidad sigue bloqueando cualquier cambio, salvo
--    dentro de las dos funciones de conservación de esta migración, que
--    activan una marca local de la transacción (modira.audit_retention).
--    Las funciones son SECURITY DEFINER y solo las ejecuta service_role o
--    el cron; anon y authenticated no pueden activar la marca porque no
--    tienen permisos de UPDATE/DELETE sobre la tabla ni acceso a set_config
--    por la API.
-- 2. purge_expired_security_audit_log(): borra las filas de más de 12 meses
--    de security_audit_log y hr_audit_log.
-- 3. Al suprimir una cuenta (profiles.erased_at pasa a tener valor) o al
--    borrar el perfil, se redactan old_data/new_data de sus filas de
--    profiles en security_audit_log: queda constancia del cambio (acción,
--    fecha, columnas) sin nombre, correo ni teléfono.
-- 4. Cron diario modira-purge-security-audit-log (04:05), solo si existe
--    el esquema cron (en el stack local de E2E no existe).
-- Reversión: guion en la documentación interna (restaura la guarda de la 185,
-- borra las funciones y los triggers nuevos y desprograma el cron).
-- ============================================================================

CREATE OR REPLACE FUNCTION public.prevent_security_audit_log_mutation()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
    IF coalesce(current_setting('modira.audit_retention', true), '') = 'on' THEN
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;
    RAISE EXCEPTION 'El registro de auditoría de seguridad no puede modificarse ni eliminarse';
END;
$$;

CREATE OR REPLACE FUNCTION public.purge_expired_security_audit_log()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_security integer;
    v_hr integer;
BEGIN
    PERFORM set_config('modira.audit_retention', 'on', true);
    DELETE FROM public.security_audit_log WHERE occurred_at < now() - interval '12 months';
    GET DIAGNOSTICS v_security = ROW_COUNT;
    DELETE FROM public.hr_audit_log WHERE created_at < now() - interval '12 months';
    GET DIAGNOSTICS v_hr = ROW_COUNT;
    PERFORM set_config('modira.audit_retention', 'off', true);
    RETURN jsonb_build_object('security_audit_log', v_security, 'hr_audit_log', v_hr);
END;
$$;

REVOKE ALL ON FUNCTION public.purge_expired_security_audit_log() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.purge_expired_security_audit_log() TO service_role;

CREATE OR REPLACE FUNCTION public.redact_security_audit_for_profile(p_user_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_count integer;
BEGIN
    PERFORM set_config('modira.audit_retention', 'on', true);
    UPDATE public.security_audit_log
       SET old_data = CASE WHEN old_data IS NULL THEN NULL ELSE jsonb_build_object('redacted', true) END,
           new_data = CASE WHEN new_data IS NULL THEN NULL ELSE jsonb_build_object('redacted', true) END
     WHERE target_table = 'profiles'
       AND target_id = p_user_id::text
       AND (old_data IS DISTINCT FROM jsonb_build_object('redacted', true)
            OR new_data IS DISTINCT FROM jsonb_build_object('redacted', true));
    GET DIAGNOSTICS v_count = ROW_COUNT;
    PERFORM set_config('modira.audit_retention', 'off', true);
    RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.redact_security_audit_for_profile(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.redact_security_audit_for_profile(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.redact_security_audit_on_profile_erasure()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.redact_security_audit_for_profile(OLD.id);
    RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.redact_security_audit_on_profile_erasure() FROM PUBLIC, anon, authenticated;

-- «zz_» para que se ejecuten después de profiles_security_audit (los AFTER
-- triggers van por orden alfabético) y redacten también la fila que esa
-- misma operación acaba de registrar.
DROP TRIGGER IF EXISTS zz_profiles_redact_security_audit_on_erasure ON public.profiles;
CREATE TRIGGER zz_profiles_redact_security_audit_on_erasure
    AFTER UPDATE OF erased_at ON public.profiles
    FOR EACH ROW
    WHEN (OLD.erased_at IS NULL AND NEW.erased_at IS NOT NULL)
    EXECUTE FUNCTION public.redact_security_audit_on_profile_erasure();

DROP TRIGGER IF EXISTS zz_profiles_redact_security_audit_on_delete ON public.profiles;
CREATE TRIGGER zz_profiles_redact_security_audit_on_delete
    AFTER DELETE ON public.profiles
    FOR EACH ROW
    EXECUTE FUNCTION public.redact_security_audit_on_profile_erasure();

-- Cuentas ya suprimidas o borradas antes de esta migración.
DO $redactar$
DECLARE
    v_id uuid;
BEGIN
    FOR v_id IN
        SELECT id FROM public.profiles WHERE erased_at IS NOT NULL
        UNION
        SELECT DISTINCT l.target_id::uuid FROM public.security_audit_log l
         WHERE l.target_table = 'profiles'
           AND l.target_id ~ '^[0-9a-f-]{36}$'
           AND NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id::text = l.target_id)
    LOOP
        PERFORM public.redact_security_audit_for_profile(v_id);
    END LOOP;
END
$redactar$;

DO $cron$
BEGIN
    IF to_regnamespace('cron') IS NULL THEN
        RAISE NOTICE '257: sin esquema cron (entorno local); no se programa la purga';
        RETURN;
    END IF;
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'modira-purge-security-audit-log') THEN
        PERFORM cron.unschedule('modira-purge-security-audit-log');
    END IF;
    PERFORM cron.schedule('modira-purge-security-audit-log', '5 4 * * *', 'SELECT public.purge_expired_security_audit_log();');
END
$cron$;
