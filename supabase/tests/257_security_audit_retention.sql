-- 257: conservación del registro de auditoría de seguridad.
-- Se ejecuta dentro de BEGIN…ROLLBACK (scripts/sql-tests.mjs).
CREATE TEMP TABLE r(name text, ok boolean, detail text);

DO $t$
DECLARE
    u uuid;
    n integer;
    v_old uuid;
BEGIN
    SELECT id INTO u FROM public.profiles WHERE erased_at IS NULL AND rol = 'user' AND status <> 'blocked' LIMIT 1;
    IF u IS NULL THEN
        INSERT INTO r VALUES ('257: hay un perfil de cliente para probar', false, 'sin perfiles');
        RETURN;
    END IF;

    UPDATE public.profiles SET telefono = '600257257' WHERE id = u;
    UPDATE public.profiles SET status = 'blocked' WHERE id = u;
    SELECT count(*) INTO n FROM public.security_audit_log
     WHERE target_id = u::text AND (old_data::text LIKE '%600257257%' OR new_data::text LIKE '%600257257%');
    INSERT INTO r VALUES ('257: el cambio de estado queda registrado con la fila completa', n >= 1, n::text);

    UPDATE public.profiles SET erased_at = now(), nombre = 'Anónimo', telefono = NULL WHERE id = u;
    SELECT count(*) INTO n FROM public.security_audit_log
     WHERE target_id = u::text AND (old_data::text LIKE '%600257257%' OR new_data::text LIKE '%600257257%');
    INSERT INTO r VALUES ('257: al suprimir la cuenta no quedan sus datos en el registro', n = 0, n::text);
    SELECT count(*) INTO n FROM public.security_audit_log WHERE target_id = u::text;
    INSERT INTO r VALUES ('257: queda constancia de los cambios (filas redactadas)', n >= 2, n::text);

    BEGIN
        DELETE FROM public.security_audit_log WHERE target_id = u::text;
        INSERT INTO r VALUES ('257: el borrado directo sigue bloqueado', false, 'se borró');
    EXCEPTION WHEN others THEN
        INSERT INTO r VALUES ('257: el borrado directo sigue bloqueado', SQLERRM LIKE '%no puede modificarse%', SQLERRM);
    END;

    -- Una fila de hace 13 meses se purga; una reciente no.
    PERFORM set_config('modira.audit_retention', 'on', true);
    INSERT INTO public.security_audit_log (occurred_at, action, target_table, target_id)
    VALUES (now() - interval '13 months', 'UPDATE', 'profiles', 'viejo-257') RETURNING id INTO v_old;
    INSERT INTO public.security_audit_log (occurred_at, action, target_table, target_id)
    VALUES (now() - interval '11 months', 'UPDATE', 'profiles', 'reciente-257');
    PERFORM set_config('modira.audit_retention', 'off', true);
    PERFORM public.purge_expired_security_audit_log();
    INSERT INTO r VALUES ('257: la purga borra lo de más de 12 meses',
        NOT EXISTS (SELECT 1 FROM public.security_audit_log WHERE id = v_old), null);
    INSERT INTO r VALUES ('257: la purga conserva lo de menos de 12 meses',
        EXISTS (SELECT 1 FROM public.security_audit_log WHERE target_id = 'reciente-257'), null);
    INSERT INTO r VALUES ('257: tras la purga la marca queda desactivada',
        coalesce(current_setting('modira.audit_retention', true), '') <> 'on', null);
END
$t$;

INSERT INTO r
SELECT '257: authenticated no ejecuta la purga ni la redacción',
       NOT has_function_privilege('authenticated', 'public.purge_expired_security_audit_log()', 'EXECUTE')
       AND NOT has_function_privilege('authenticated', 'public.redact_security_audit_for_profile(uuid)', 'EXECUTE')
       AND NOT has_function_privilege('anon', 'public.purge_expired_security_audit_log()', 'EXECUTE'),
       null;

SELECT * FROM r;
