-- Pruebas de 247 (nombres de empresa y proyecto para roles sin acceso a sus fichas),
-- 248 (número de ticket) y 249 (fecha de instalación al activar el servicio).
-- Se ejecutan SIEMPRE dentro de una transacción con ROLLBACK, sobre los datos de
-- _fixture_base_limpia.sql (e2e/scripts/sql-tests.mjs). Usuarios @example.invalid.
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
GRANT ALL ON ids TO authenticated, anon;
ALTER TABLE public.profiles DISABLE TRIGGER profiles_guard_activation_terms;

CREATE FUNCTION pg_temp.id(p_key text) RETURNS uuid LANGUAGE sql AS $$ SELECT v FROM ids WHERE k = p_key; $$;
CREATE FUNCTION pg_temp.t(p_name text, p_ok boolean, p_detail text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
    INSERT INTO r(name, ok, detail) VALUES (p_name, COALESCE(p_ok, false), left(p_detail, 160));
$$;
CREATE FUNCTION pg_temp.as_user(p_key text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
    PERFORM set_config('request.jwt.claims',
        json_build_object('sub', pg_temp.id(p_key), 'role', 'authenticated', 'aal', 'aal2')::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    EXECUTE p_sql INTO v;
    EXECUTE 'RESET ROLE';
    RETURN 'ok:' || COALESCE(v, '');
EXCEPTION WHEN OTHERS THEN
    RETURN 'err:' || SQLERRM;
END;
$$;

DO $$
DECLARE u record; v_id uuid;
BEGIN
    INSERT INTO ids VALUES ('p1', '787f3836-0e40-451b-a950-f63f479bde33'),
        ('c1', (SELECT company_id FROM projects WHERE id = '787f3836-0e40-451b-a950-f63f479bde33'));
    FOR u IN SELECT * FROM (VALUES
        ('accounting', '24724724-aaaa-4aaa-8aaa-000000000001'::uuid, true,  NULL::uuid),
        ('support',    '24724724-aaaa-4aaa-8aaa-000000000002'::uuid, true,  NULL),
        ('norole',     '24724724-aaaa-4aaa-8aaa-000000000003'::uuid, true,  NULL),
        ('client_a',   '24724724-aaaa-4aaa-8aaa-000000000004'::uuid, false, pg_temp.id('c1'))
    ) t(role_code, uid, is_worker, company) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't247-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status, company_id)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't247-' || u.role_code || '@example.invalid', 'user', 'active', u.company)
        ON CONFLICT (id) DO UPDATE SET status = 'active', company_id = EXCLUDED.company_id;
        IF u.is_worker THEN
            INSERT INTO workers (auth_user_id, display_name, is_active) VALUES (u.uid, 'Prueba ' || u.role_code, true) RETURNING id INTO v_id;
            INSERT INTO worker_role_assignments (worker_auth_user_id, role_id) SELECT u.uid, id FROM worker_roles WHERE code = u.role_code;
            INSERT INTO ids VALUES ('w_' || u.role_code, v_id);
        END IF;
        INSERT INTO ids VALUES ('u_' || u.role_code, u.uid);
    END LOOP;
    EXECUTE 'ALTER TABLE public.profiles ENABLE TRIGGER profiles_guard_activation_terms';
END $$;

-- -----------------------------------------------------------------------------
-- 247. Nombres de empresa y proyecto.
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text; v_company text; v_project text; v_many uuid[];
BEGIN
    SELECT company_name INTO v_company FROM companies WHERE id = pg_temp.id('c1');
    SELECT nombre INTO v_project FROM projects WHERE id = pg_temp.id('p1');

    v := pg_temp.as_user('u_accounting', format(
        'SELECT string_agg(kind || ''='' || name, '','' ORDER BY kind) FROM public.get_worker_entity_names(ARRAY[%L]::uuid[], ARRAY[%L]::uuid[])',
        pg_temp.id('c1'), pg_temp.id('p1')));
    PERFORM pg_temp.t('247: Contabilidad recibe el nombre de la empresa y del proyecto',
        v = 'ok:company=' || coalesce(nullif(btrim(v_company), ''), '?') || ',project=' || v_project, v);

    v := pg_temp.as_user('u_accounting', format('SELECT count(*) FROM public.companies WHERE id = %L', pg_temp.id('c1')));
    PERFORM pg_temp.t('247: Contabilidad sigue sin poder leer la ficha de la empresa', v = 'ok:0', v);

    v := pg_temp.as_user('u_support', format(
        'SELECT string_agg(name, '','') FROM public.get_worker_entity_names(ARRAY[%L]::uuid[], NULL)', pg_temp.id('c1')));
    PERFORM pg_temp.t('247: Soporte recibe el nombre de la empresa', v LIKE 'ok:_%', v);

    v := pg_temp.as_user('u_support',
        'SELECT string_agg(name, '','') FROM public.get_worker_entity_names(NULL, NULL)');
    PERFORM pg_temp.t('247: sin identificadores no devuelve nada', v = 'ok:', v);

    v := pg_temp.as_user('u_norole', format(
        'SELECT count(*) FROM public.get_worker_entity_names(ARRAY[%L]::uuid[], NULL)', pg_temp.id('c1')));
    PERFORM pg_temp.t('247: un trabajador sin permisos de lectura es rechazado', v LIKE 'err:%permiso%', v);

    v := pg_temp.as_user('u_client_a', format(
        'SELECT count(*) FROM public.get_worker_entity_names(ARRAY[%L]::uuid[], NULL)', pg_temp.id('c1')));
    PERFORM pg_temp.t('247: un cliente es rechazado', v LIKE 'err:%permiso%', v);

    SELECT array_agg(gen_random_uuid()) INTO v_many FROM generate_series(1, 1001);
    v := pg_temp.as_user('u_accounting', format(
        'SELECT count(*) FROM public.get_worker_entity_names(%L::uuid[], NULL)', v_many));
    PERFORM pg_temp.t('247: más de 1000 identificadores se rechazan', v LIKE 'err:%1000%', v);

    PERFORM pg_temp.t('247: anon no puede ejecutarla',
        NOT has_function_privilege('anon', 'public.get_worker_entity_names(uuid[], uuid[])', 'EXECUTE'));
END $$;

-- -----------------------------------------------------------------------------
-- 248. Número de ticket.
-- -----------------------------------------------------------------------------
DO $$
DECLARE v_max bigint; v_new bigint; v_forced bigint; v_id uuid; v_err text;
BEGIN
    PERFORM pg_temp.t('248: ningún ticket sin número',
        NOT EXISTS (SELECT 1 FROM support_tickets WHERE ticket_number IS NULL));
    PERFORM pg_temp.t('248: los números no se repiten',
        (SELECT count(*) = count(DISTINCT ticket_number) FROM support_tickets));
    SELECT coalesce(max(ticket_number), 0) INTO v_max FROM support_tickets;

    INSERT INTO support_tickets (user_id, company_id, titulo, descripcion)
    VALUES (pg_temp.id('u_client_a'), pg_temp.id('c1'), 't248 primero', 'Prueba 248') RETURNING ticket_number, id INTO v_new, v_id;
    -- Las secuencias no se deshacen con ROLLBACK: otras pruebas dejan huecos, así que se
    -- comprueba que el número sea mayor que todos los existentes y correlativo después.
    PERFORM pg_temp.t('248: un ticket nuevo toma un número posterior a todos', v_new > v_max, v_new::text || ' tras ' || v_max);

    INSERT INTO support_tickets (user_id, company_id, titulo, descripcion, ticket_number)
    VALUES (pg_temp.id('u_client_a'), pg_temp.id('c1'), 't248 forzado', 'Prueba 248', 999999) RETURNING ticket_number INTO v_forced;
    PERFORM pg_temp.t('248: no se puede elegir el número al crear', v_forced = v_new + 1, v_forced::text);

    BEGIN
        UPDATE support_tickets SET ticket_number = 424242 WHERE id = v_id;
        v_err := 'sin error';
    EXCEPTION WHEN OTHERS THEN v_err := SQLERRM;
    END;
    PERFORM pg_temp.t('248: el número no se puede cambiar', v_err LIKE '%no se puede cambiar%', v_err);

    v_err := pg_temp.as_user('u_client_a', format('SELECT ticket_number::text FROM public.support_tickets WHERE id = %L', v_id));
    PERFORM pg_temp.t('248: el cliente ve el número de su ticket', v_err = 'ok:' || v_new, v_err);
END $$;

-- -----------------------------------------------------------------------------
-- 249. Fecha de instalación al activar el servicio.
-- -----------------------------------------------------------------------------
DO $$
DECLARE v_conf uuid; v_prop uuid; v_manual uuid; v_late uuid; v_date date := CURRENT_DATE - 3;
BEGIN
    INSERT INTO automations (nombre, estado, scope, company_id, project_id, provider_code, client_visible, client_assignment_confirmed_at)
    VALUES ('t249 Confirmada', 'activo', 'client', pg_temp.id('c1'), pg_temp.id('p1'), 'custom', true, now()) RETURNING id INTO v_conf;
    INSERT INTO automations (nombre, estado, scope, company_id, project_id, provider_code, client_visible)
    VALUES ('t249 Propuesta', 'activo', 'client', pg_temp.id('c1'), pg_temp.id('p1'), 'custom', true) RETURNING id INTO v_prop;
    INSERT INTO automations (nombre, estado, scope, company_id, project_id, provider_code, client_visible, client_assignment_confirmed_at, installed_on)
    VALUES ('t249 Con fecha', 'activo', 'client', pg_temp.id('c1'), pg_temp.id('p1'), 'custom', true, now(), DATE '2026-01-15') RETURNING id INTO v_manual;

    DELETE FROM project_service_activations WHERE project_id = pg_temp.id('p1');
    INSERT INTO project_service_activations (project_id, company_id, activation_date, hosting_tier_snapshot, hosting_billing_status)
    VALUES (pg_temp.id('p1'), pg_temp.id('c1'), v_date, 'basic', 'pending_setup');

    PERFORM pg_temp.t('249: la automatización confirmada toma la fecha de activación',
        (SELECT installed_on = v_date FROM automations WHERE id = v_conf));
    PERFORM pg_temp.t('249: una propuesta sin confirmar sigue sin fecha',
        (SELECT installed_on IS NULL FROM automations WHERE id = v_prop));
    PERFORM pg_temp.t('249: no se pisa una fecha ya puesta',
        (SELECT installed_on = DATE '2026-01-15' FROM automations WHERE id = v_manual));

    UPDATE automations SET client_assignment_confirmed_at = now() WHERE id = v_prop;
    PERFORM pg_temp.t('249: al confirmarla después de la activación toma esa fecha',
        (SELECT installed_on = v_date FROM automations WHERE id = v_prop));

    INSERT INTO automations (nombre, estado, scope, company_id, project_id, provider_code, client_visible, client_assignment_confirmed_at)
    VALUES ('t249 Alta tardía', 'activo', 'client', pg_temp.id('c1'), pg_temp.id('p1'), 'custom', true, now()) RETURNING id INTO v_late;
    PERFORM pg_temp.t('249: una automatización confirmada que llega después también la toma',
        (SELECT installed_on = v_date FROM automations WHERE id = v_late));

    PERFORM pg_temp.t('249: el cliente sigue sin poder escribir installed_on',
        pg_temp.as_user('u_client_a', format('UPDATE public.automations SET installed_on = CURRENT_DATE WHERE id = %L RETURNING 1', v_conf))
            NOT LIKE 'ok:1');
END $$;

SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
