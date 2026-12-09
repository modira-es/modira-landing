-- Pruebas de la migración 255 (verificación funcional final). SIEMPRE dentro de una
-- transacción con ROLLBACK (e2e/scripts/sql-tests.mjs). Crea sus propios usuarios
-- (@example.invalid), empresa, proyecto y automatización.
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
GRANT ALL ON ids TO authenticated, anon;
ALTER TABLE public.profiles DISABLE TRIGGER profiles_guard_activation_terms;

CREATE FUNCTION pg_temp.id(p_key text) RETURNS uuid LANGUAGE sql AS $$ SELECT v FROM ids WHERE k = p_key; $$;
CREATE FUNCTION pg_temp.t(p_name text, p_ok boolean, p_detail text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
    INSERT INTO r(name, ok, detail) VALUES (p_name, COALESCE(p_ok, false), left(p_detail, 180));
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
CREATE FUNCTION pg_temp.as_service(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
    PERFORM set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
    EXECUTE 'SET LOCAL ROLE service_role';
    EXECUTE p_sql INTO v;
    EXECUTE 'RESET ROLE';
    RETURN 'ok:' || COALESCE(v, '');
EXCEPTION WHEN OTHERS THEN
    RETURN 'err:' || SQLERRM;
END;
$$;

DO $$
DECLARE u record; v_id uuid; v_c uuid; v_p uuid; v_a uuid; v_a2 uuid;
BEGIN
    INSERT INTO public.companies (company_code, company_name, legal_name, cif_vat, address, postal_code, city, country)
    VALUES ('T255', 't255 Empresa', 't255 Empresa SL', 'B00000255', 'Calle Prueba 1', '28001', 'Madrid', 'ES')
    RETURNING id INTO v_c;
    INSERT INTO ids VALUES ('c', v_c);
    FOR u IN SELECT * FROM (VALUES
        ('direction',  '25525525-aaaa-4aaa-8aaa-000000000001'::uuid, true,  NULL::uuid),
        ('developer',  '25525525-aaaa-4aaa-8aaa-000000000002'::uuid, true,  NULL::uuid),
        ('accounting', '25525525-aaaa-4aaa-8aaa-000000000003'::uuid, true,  NULL::uuid),
        ('support',    '25525525-aaaa-4aaa-8aaa-000000000004'::uuid, true,  NULL::uuid),
        ('commercial', '25525525-aaaa-4aaa-8aaa-000000000005'::uuid, true,  NULL::uuid),
        ('client',     '25525525-aaaa-4aaa-8aaa-000000000006'::uuid, false, v_c)
    ) t(role_code, uid, is_worker, company) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't255-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status, company_id)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't255-' || u.role_code || '@example.invalid', 'user', 'active', u.company)
        ON CONFLICT (id) DO UPDATE SET status = 'active', company_id = EXCLUDED.company_id;
        IF u.is_worker THEN
            INSERT INTO workers (auth_user_id, display_name, is_active) VALUES (u.uid, 'Prueba ' || u.role_code, true);
            INSERT INTO worker_role_assignments (worker_auth_user_id, role_id) SELECT u.uid, id FROM worker_roles WHERE code = u.role_code;
        END IF;
        INSERT INTO ids VALUES ('u_' || u.role_code, u.uid);
    END LOOP;
    EXECUTE 'ALTER TABLE public.profiles ENABLE TRIGGER profiles_guard_activation_terms';
    INSERT INTO public.projects (user_id, company_id, nombre, estado)
    VALUES (pg_temp.id('u_client'), v_c, 't255 proyecto', 'Pendiente') RETURNING id INTO v_p;
    INSERT INTO ids VALUES ('p', v_p);
    -- Dos automatizaciones del cliente con la asignación confirmada (como tras classify + confirm).
    INSERT INTO public.automations (nombre, scope, company_id, project_id, classification_source, client_assignment_confirmed_at)
    VALUES ('t255 confirmada A', 'client', v_c, v_p, 'manual', now()) RETURNING id INTO v_a;
    INSERT INTO public.automations (nombre, scope, company_id, project_id, classification_source, client_assignment_confirmed_at)
    VALUES ('t255 confirmada B', 'client', v_c, v_p, 'manual', now()) RETURNING id INTO v_a2;
    INSERT INTO ids VALUES ('a', v_a), ('a2', v_a2);
END $$;

-- 1. Borrado de automatizaciones confirmadas
DO $$ DECLARE v text; BEGIN
    v := pg_temp.as_user('u_developer', format('DELETE FROM public.automations WHERE id = %L RETURNING id::text', pg_temp.id('a')));
    PERFORM pg_temp.t('por la API nadie borra automatizaciones (sin privilegio DELETE)', v LIKE 'err:%', v);
    PERFORM pg_temp.t('la automatización sigue', EXISTS (SELECT 1 FROM public.automations WHERE id = pg_temp.id('a')));
    -- La guarda de la 255 actúa aunque se concediera DELETE (se prueba con el privilegio dado en esta transacción).
    GRANT DELETE ON public.automations TO authenticated;
    v := pg_temp.as_user('u_developer', format('DELETE FROM public.automations WHERE id = %L RETURNING id::text', pg_temp.id('a')));
    PERFORM pg_temp.t('con DELETE concedido, Desarrollo no borra una automatización confirmada', v LIKE 'err:%solo Dirección puede borrarla%', v);
    v := pg_temp.as_user('u_direction', format('DELETE FROM public.automations WHERE id = %L RETURNING id::text', pg_temp.id('a2')));
    PERFORM pg_temp.t('con DELETE concedido, Dirección sí puede borrarla', v = 'ok:' || pg_temp.id('a2')::text, v);
    REVOKE DELETE ON public.automations FROM authenticated;
END $$;

-- 2. PDF de propuestas de mantenimiento
DO $$ DECLARE v text; v_path text := gen_random_uuid()::text || '/propuesta.pdf'; BEGIN
    v := pg_temp.as_user('u_support', format('SELECT public.worker_can_read_maintenance_proposal_storage_path(%L)::text', v_path));
    PERFORM pg_temp.t('Soporte (sin maintenance_proposals.read) no lee PDF de propuestas', v = 'ok:false', v);
    v := pg_temp.as_user('u_developer', format('SELECT public.worker_can_write_maintenance_proposal_storage_path(%L)::text', v_path));
    PERFORM pg_temp.t('Desarrollo no sube PDF de propuestas', v = 'ok:false', v);
    PERFORM pg_temp.t('Comercial tiene el permiso de lectura del módulo',
        (SELECT substr(pg_temp.as_user('u_commercial', 'SELECT public.current_worker_has_permission(''maintenance_proposals.read'')::text'), 4) = 'true'));
END $$;

-- 3. Horas de Care sin acumular
DO $$ BEGIN
    PERFORM pg_temp.t('existe la restricción service_coverages_care_no_rollover',
        EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'service_coverages_care_no_rollover'));
    PERFORM pg_temp.t('ninguna cobertura de mantenimiento acumula horas',
        NOT EXISTS (SELECT 1 FROM public.service_coverages WHERE coverage_type = 'maintenance' AND rollover_unused));
END $$;

-- 4. get_company_profile_names
DO $$ DECLARE v text; BEGIN
    v := pg_temp.as_user('u_client', format('SELECT (SELECT nombre FROM public.get_company_profile_names(ARRAY[%L]::uuid[]))', pg_temp.id('u_client')));
    PERFORM pg_temp.t('get_company_profile_names devuelve los nombres de la propia empresa',
        v = 'ok:' || (SELECT nombre FROM public.profiles WHERE id = pg_temp.id('u_client')), v);
    v := pg_temp.as_user('u_developer', format('SELECT count(*)::text FROM public.get_company_profile_names(ARRAY[%L]::uuid[])', pg_temp.id('u_client')));
    PERFORM pg_temp.t('un trabajador no obtiene nombres por esta RPC', v = 'ok:0', v);
END $$;

-- 5. Devolución del cupo semanal de cambio de plan
DO $$ DECLARE v text; v_key text := 'maintenance-change:maintenance_plan_change:company:' || pg_temp.id('c')::text; BEGIN
    PERFORM public.consume_maintenance_change_rate_limit(pg_temp.id('c'), 'maintenance_plan_change', 1, 604800);
    PERFORM pg_temp.t('segundo cambio en la semana rechazado',
        (public.consume_maintenance_change_rate_limit(pg_temp.id('c'), 'maintenance_plan_change', 1, 604800) ->> 'allowed')::boolean = false);
    v := pg_temp.as_service(format('SELECT public.release_maintenance_change_rate_limit(%L, %L)::text', pg_temp.id('c'), 'maintenance_plan_change'));
    PERFORM pg_temp.t('service_role devuelve el cupo', v LIKE 'ok:%', v);
    PERFORM pg_temp.t('tras devolverlo se admite otra vez',
        (public.consume_maintenance_change_rate_limit(pg_temp.id('c'), 'maintenance_plan_change', 1, 604800) ->> 'allowed')::boolean = true);
    v := pg_temp.as_user('u_client', format('SELECT public.release_maintenance_change_rate_limit(%L, %L)::text', pg_temp.id('c'), 'maintenance_plan_change'));
    PERFORM pg_temp.t('un usuario no puede devolver el cupo', v LIKE 'err:%', v);
END $$;

-- 6. Contabilidad: empresas y proyectos para facturar, sin la ficha completa
DO $$ DECLARE v text; BEGIN
    v := pg_temp.as_user('u_accounting', format('SELECT count(*)::text FROM public.list_invoicing_companies() WHERE id = %L', pg_temp.id('c')));
    PERFORM pg_temp.t('Contabilidad ve la empresa al facturar', v = 'ok:1', v);
    v := pg_temp.as_user('u_accounting', format('SELECT count(*)::text FROM public.list_invoicing_projects() WHERE id = %L', pg_temp.id('p')));
    PERFORM pg_temp.t('Contabilidad ve el proyecto al facturar', v = 'ok:1', v);
    v := pg_temp.as_user('u_accounting', format('SELECT count(*)::text FROM public.companies WHERE id = %L', pg_temp.id('c')));
    PERFORM pg_temp.t('Contabilidad sigue sin leer la ficha de la empresa (247)', v = 'ok:0', v);
    v := pg_temp.as_user('u_support', 'SELECT count(*)::text FROM public.list_invoicing_companies()');
    PERFORM pg_temp.t('Soporte no lista empresas para facturar', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_client', 'SELECT count(*)::text FROM public.list_invoicing_projects()');
    PERFORM pg_temp.t('un cliente no lista proyectos para facturar', v LIKE 'err:%', v);
END $$;

SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
