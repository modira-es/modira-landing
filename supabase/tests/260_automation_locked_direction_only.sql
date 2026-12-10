-- Pruebas de la migración 260 (decisión D1): en una automatización con la
-- asignación confirmada solo Dirección cambia algo (cliente, proyecto,
-- visibilidad, fecha de instalación, complejidad y ficha). Sin confirmar, el
-- trabajador con automations.update sigue pudiendo. La sincronización y la
-- salud no se ven afectadas.
-- Siempre dentro de una transacción con ROLLBACK (scripts/sql-tests.mjs de modira-e2e).
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
GRANT ALL ON ids TO authenticated;
ALTER TABLE public.profiles DISABLE TRIGGER profiles_guard_activation_terms;

CREATE FUNCTION pg_temp.claims(p_key text) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims',
        json_build_object('sub', (SELECT v FROM ids WHERE k = p_key), 'role', 'authenticated', 'aal', 'aal2')::text, true);
$$;
CREATE FUNCTION pg_temp.k(p_key text) RETURNS uuid LANGUAGE sql AS $$ SELECT v FROM ids WHERE k = p_key $$;

DO $$
DECLARE
    v_company uuid; v_p1 uuid; v_p2 uuid; v_code text; u record; v_id uuid; v_tok jsonb; v_conn uuid;
BEGIN
    -- Una empresa con dos proyectos (los de la base de prueba).
    SELECT company_id INTO v_company FROM projects WHERE company_id IS NOT NULL
    GROUP BY company_id HAVING count(*) >= 2 ORDER BY min(created_at) LIMIT 1;
    SELECT id INTO v_p1 FROM projects WHERE company_id = v_company ORDER BY created_at LIMIT 1;
    SELECT id INTO v_p2 FROM projects WHERE company_id = v_company AND id <> v_p1 ORDER BY created_at LIMIT 1;
    SELECT company_code INTO v_code FROM companies WHERE id = v_company;
    INSERT INTO ids VALUES ('company', v_company), ('p1', v_p1), ('p2', v_p2);

    FOR u IN SELECT * FROM (VALUES
        ('direction', '36036036-aaaa-4aaa-8aaa-000000000001'::uuid),
        ('developer', '36036036-aaaa-4aaa-8aaa-000000000002'::uuid)
    ) t(role_code, uid) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't260-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't260-' || u.role_code || '@example.invalid', 'user', 'active')
        ON CONFLICT (id) DO UPDATE SET status = 'active';
        INSERT INTO workers (auth_user_id, display_name, is_active) VALUES (u.uid, 'Prueba 260 ' || u.role_code, true) RETURNING id INTO v_id;
        INSERT INTO worker_role_assignments (worker_auth_user_id, role_id) SELECT u.uid, id FROM worker_roles WHERE code = u.role_code;
        INSERT INTO ids VALUES ('w_' || u.role_code, v_id), ('u_' || u.role_code, u.uid);
    END LOOP;
    EXECUTE 'ALTER TABLE public.profiles ENABLE TRIGGER profiles_guard_activation_terms';

    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    v_tok := create_automation_connection('n8n', 'n8n prueba 260', 'local', 'http://localhost:5678', 300);
    RESET ROLE;
    v_conn := (v_tok ->> 'connection_id')::uuid;
    INSERT INTO ids VALUES ('conn', v_conn);
    PERFORM set_config('request.jwt.claims', '', true);
    PERFORM automation_ingest(v_conn, jsonb_build_object('batch_id', '36036036-bbbb-4bbb-8bbb-000000000001', 'kind', 'full', 'trigger', 'initial',
        'workflows', jsonb_build_array(
            jsonb_build_object('external_id', 't260-locked', 'name', 'Altas de clientes', 'active', true),
            jsonb_build_object('external_id', 't260-open', 'name', 'Recordatorios', 'active', true)),
        'present_workflow_ids', jsonb_build_array('t260-locked', 't260-open')));
    INSERT INTO ids SELECT 'a_' || replace(external_id, 't260-', ''), id FROM automations WHERE connection_id = v_conn;

    -- El desarrollador asigna las dos al cliente; solo confirma una.
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    PERFORM classify_automation(pg_temp.k('a_locked'), 'client', v_company, v_p1);
    PERFORM classify_automation(pg_temp.k('a_open'), 'client', v_company, v_p1);
    RESET ROLE;
    -- classify deja confirmada una asignación manual: se desconfirma la segunda para la prueba
    -- (como mantenimiento, sin trabajador en la sesión).
    PERFORM set_config('request.jwt.claims', '', true);
    UPDATE automations SET client_assignment_confirmed_at = NULL, client_assignment_confirmed_by = NULL WHERE id = pg_temp.k('a_open');
    INSERT INTO r(name, ok, detail) SELECT 'preparación: una confirmada y otra sin confirmar',
        bool_and((id = pg_temp.k('a_locked')) = (client_assignment_confirmed_at IS NOT NULL)), count(*)::text
        FROM automations WHERE id IN (pg_temp.k('a_locked'), pg_temp.k('a_open'));
END $$;

-- ---------------------------------------------------------------------------
-- Confirmada: el desarrollador no cambia nada
-- ---------------------------------------------------------------------------
DO $$ DECLARE v_before automations; v_req automation_assignment_change_requests; BEGIN
    SELECT * INTO v_before FROM automations WHERE id = pg_temp.k('a_locked');
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM classify_automation(pg_temp.k('a_locked'), 'client', pg_temp.k('company'), pg_temp.k('p2'));
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia el proyecto (mismo cliente)', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia el proyecto (mismo cliente)',
            SQLSTATE = '42501' AND SQLERRM LIKE '%solo Dirección%', left(SQLERRM, 90));
    END;
    BEGIN
        PERFORM set_automation_complexity(pg_temp.k('a_locked'), 'advanced', 'Intento de prueba 260');
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia la complejidad', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia la complejidad', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    BEGIN
        PERFORM set_automation_client_settings(pg_temp.k('a_locked'), false, NULL, false);
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia la visibilidad', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia la visibilidad', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    BEGIN
        PERFORM set_automation_client_settings(pg_temp.k('a_locked'), NULL, DATE '2026-12-01', false);
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia la fecha de instalación', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia la fecha de instalación', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    BEGIN
        PERFORM update_automation_profile(pg_temp.k('a_locked'), p_criticality => 'critical');
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia la ficha (criticidad)', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia la ficha (criticidad)', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    BEGIN
        PERFORM update_automation_profile(pg_temp.k('a_locked'), p_estado => 'pausado');
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia el estado', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo no cambia el estado', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    -- Pedirlo a Dirección sí puede, también para cambiar de proyecto.
    v_req := request_automation_assignment_change(pg_temp.k('a_locked'), 'client', pg_temp.k('company'), pg_temp.k('p2'),
                                                  'El workflow pertenece al segundo proyecto');
    INSERT INTO ids VALUES ('req', v_req.id);
    INSERT INTO r(name, ok, detail) VALUES ('desarrollo pide a Dirección el cambio de proyecto', v_req.status = 'pending', NULL);
    BEGIN
        PERFORM request_automation_assignment_change(pg_temp.k('a_open'), 'client', pg_temp.k('company'), pg_temp.k('p2'), 'Sin confirmar no hace falta');
        INSERT INTO r(name, ok, detail) VALUES ('sin confirmar no se pide (se cambia directo)', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('sin confirmar no se pide (se cambia directo)', true, left(SQLERRM, 90));
    END;
    RESET ROLE;
    INSERT INTO r(name, ok, detail) SELECT 'la confirmada no ha cambiado',
        a.project_id = v_before.project_id AND a.complexity IS NOT DISTINCT FROM v_before.complexity
        AND a.client_visible = v_before.client_visible AND a.installed_on IS NOT DISTINCT FROM v_before.installed_on
        AND a.criticality = v_before.criticality AND a.estado = v_before.estado, NULL
        FROM automations a WHERE a.id = v_before.id;

    -- La salud la recalcula el sistema aunque la acción la inicie un trabajador.
    PERFORM pg_temp.claims('u_developer');
    PERFORM automation_refresh_health(pg_temp.k('a_locked'), 'worker');
    INSERT INTO r(name, ok, detail) VALUES ('la salud se recalcula en una confirmada aunque actúe desarrollo', true, NULL);
    PERFORM set_config('request.jwt.claims', '', true);
END $$;

-- ---------------------------------------------------------------------------
-- Sin confirmar: el desarrollador sigue pudiendo
-- ---------------------------------------------------------------------------
DO $$ BEGIN
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    PERFORM set_automation_complexity(pg_temp.k('a_open'), 'professional', 'Complejidad revisada en la prueba 260');
    PERFORM set_automation_client_settings(pg_temp.k('a_open'), false, DATE '2026-12-01', false);
    PERFORM update_automation_profile(pg_temp.k('a_open'), p_criticality => 'high');
    PERFORM classify_automation(pg_temp.k('a_open'), 'client', pg_temp.k('company'), pg_temp.k('p2'));
    RESET ROLE;
    INSERT INTO r(name, ok, detail) SELECT 'sin confirmar: desarrollo cambia complejidad, visibilidad, ficha y proyecto',
        complexity = 'professional' AND NOT client_visible AND installed_on = DATE '2026-12-01'
        AND criticality = 'high' AND project_id = pg_temp.k('p2'), NULL
        FROM automations WHERE id = pg_temp.k('a_open');
END $$;

-- ---------------------------------------------------------------------------
-- Dirección: cambia todo en la confirmada y decide la solicitud
-- ---------------------------------------------------------------------------
DO $$ DECLARE v_req automation_assignment_change_requests; BEGIN
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM set_automation_complexity(pg_temp.k('a_locked'), 'advanced', 'Decisión de Dirección (prueba 260)');
    PERFORM set_automation_client_settings(pg_temp.k('a_locked'), false, DATE '2026-12-02', false);
    PERFORM update_automation_profile(pg_temp.k('a_locked'), p_criticality => 'critical', p_estado => 'pausado');
    v_req := approve_automation_assignment_change(pg_temp.k('req'), 'Comprobado (prueba 260)');
    RESET ROLE;
    INSERT INTO r(name, ok, detail) SELECT 'Dirección cambia complejidad, visibilidad, fecha, ficha y proyecto de una confirmada',
        complexity = 'advanced' AND NOT client_visible AND installed_on = DATE '2026-12-02' AND criticality = 'critical'
        AND estado = 'pausado' AND project_id = pg_temp.k('p2') AND client_assignment_confirmed_at IS NOT NULL
        AND v_req.status = 'approved', NULL
        FROM automations WHERE id = pg_temp.k('a_locked');
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM classify_automation(pg_temp.k('a_locked'), 'client', pg_temp.k('company'), pg_temp.k('p1'));
    RESET ROLE;
    INSERT INTO r(name, ok, detail) SELECT 'Dirección cambia el proyecto directamente', project_id = pg_temp.k('p1'), NULL
        FROM automations WHERE id = pg_temp.k('a_locked');
    PERFORM set_config('request.jwt.claims', '', true);
END $$;

-- ---------------------------------------------------------------------------
-- Sincronización: sin trabajador en la sesión, la guarda no se aplica
-- ---------------------------------------------------------------------------
DO $$ BEGIN
    PERFORM set_config('request.jwt.claims', '', true);
    PERFORM automation_ingest(pg_temp.k('conn'), jsonb_build_object('batch_id', '36036036-bbbb-4bbb-8bbb-000000000002', 'kind', 'incremental',
        'workflows', jsonb_build_array(jsonb_build_object('external_id', 't260-locked', 'name', 'Altas de clientes v2', 'active', true))));
    INSERT INTO r(name, ok, detail) SELECT 'la sincronización renombra una confirmada', nombre = 'Altas de clientes v2', nombre
        FROM automations WHERE id = pg_temp.k('a_locked');
END $$;

INSERT INTO r(name, ok, detail)
SELECT 'la guarda existe, está activa y no la ejecuta authenticated',
       EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'automations_guard_locked_direction_only' AND tgenabled = 'O')
       AND NOT has_function_privilege('authenticated', 'public.automations_guard_locked_direction_only()', 'execute')
       AND NOT has_function_privilege('anon', 'public.automations_guard_locked_direction_only()', 'execute'), NULL;

SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
