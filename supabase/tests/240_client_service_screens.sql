-- Pruebas de la migración 240: resumen para el cliente de las incidencias, ficha de
-- servicio de cada automatización en el CRM, solicitudes de ayuda según lo contratado,
-- comentarios de soporte y RPC del área de cliente (detalle de automatización, entregas
-- pendientes, servicio de cada proyecto). Nunca se devuelven errores en bruto al cliente.
-- Se ejecutan SIEMPRE dentro de una transacción con ROLLBACK:
--   node security-audit/tests/dryrun.mjs modira-client <migración o empty.sql> <este archivo>
-- Usuarios ficticios creados en la propia transacción (@example.invalid).
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
CREATE TEMP TABLE mc_before ON COMMIT DROP AS SELECT md5(string_agg(row_to_json(mc)::text, '' ORDER BY mc.id)) h FROM public.maintenance_contracts mc;
GRANT ALL ON ids TO authenticated, anon;
ALTER TABLE public.profiles DISABLE TRIGGER profiles_guard_activation_terms;

CREATE FUNCTION pg_temp.id(p_key text) RETURNS uuid LANGUAGE sql AS $$ SELECT v FROM ids WHERE k = p_key; $$;
CREATE FUNCTION pg_temp.t(p_name text, p_ok boolean, p_detail text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
    INSERT INTO r(name, ok, detail) VALUES (p_name, COALESCE(p_ok, false), left(p_detail, 160));
$$;
-- Ejecuta p_sql como el usuario p_key (rol authenticated, aal2). Devuelve 'ok:<resultado>' o 'err:<mensaje>'.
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
-- Escritura directa en la tabla con la sesión de un trabajador, sin pasar por RPC
-- (como haría un cliente con permisos de tabla o un servicio con service_role).
CREATE FUNCTION pg_temp.as_claims(p_key text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
    PERFORM set_config('request.jwt.claims',
        json_build_object('sub', pg_temp.id(p_key), 'role', 'authenticated', 'aal', 'aal2')::text, true);
    EXECUTE p_sql INTO v;
    RETURN 'ok:' || COALESCE(v, '');
EXCEPTION WHEN OTHERS THEN
    RETURN 'err:' || SQLERRM;
END;
$$;
-- Igual, como postgres sin usuario (escritura directa / pg_cron).
CREATE FUNCTION pg_temp.as_system(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
    PERFORM set_config('request.jwt.claims', '', true);
    EXECUTE p_sql INTO v;
    RETURN 'ok:' || COALESCE(v, '');
EXCEPTION WHEN OTHERS THEN
    RETURN 'err:' || SQLERRM;
END;
$$;

-- -----------------------------------------------------------------------------
-- Datos: P1 = proyecto Activo con alcance aceptado (permite reabrir); P2 = Pendiente;
-- P4 = Activo sin alcance aceptado (aceptación automática); L1/L2 = Entregado antiguos;
-- L3 = Completado antiguo sin tipo de cierre.
-- -----------------------------------------------------------------------------
DO $$
DECLARE u record; v_id uuid; v_c1 uuid; v_c2 uuid; v_c4 uuid;
BEGIN
    INSERT INTO ids VALUES
        ('p1', '787f3836-0e40-451b-a950-f63f479bde33'), ('p2', 'dc44c776-85c2-47a9-a083-8dfc09929752'),
        ('p4', 'dbb62e67-8aba-4bb6-b8b7-03860282106b'), ('l1', 'c03f2d92-fc1d-4abd-9c8d-f1fa78c40b78'),
        ('l2', '7be695c9-d2d3-418d-836e-db9bfd2a3fe6'), ('l3', 'c0354e58-991a-4aa8-b1cc-cee404c36060');
    SELECT company_id INTO v_c1 FROM projects WHERE id = pg_temp.id('p1');
    SELECT company_id INTO v_c4 FROM projects WHERE id = pg_temp.id('p4');
    SELECT id INTO v_c2 FROM companies WHERE id NOT IN (v_c1, v_c4) ORDER BY created_at LIMIT 1;
    INSERT INTO ids VALUES ('c1', v_c1), ('c2', v_c2), ('c4', v_c4);

    FOR u IN SELECT * FROM (VALUES
        ('direction', '40404040-aaaa-4aaa-8aaa-000000000001'::uuid, true, NULL::uuid),
        ('developer', '40404040-aaaa-4aaa-8aaa-000000000002'::uuid, true, NULL),
        ('support',   '40404040-aaaa-4aaa-8aaa-000000000003'::uuid, true, NULL),
        ('client_a',  '40404040-aaaa-4aaa-8aaa-000000000004'::uuid, false, v_c1),
        ('client_b',  '40404040-aaaa-4aaa-8aaa-000000000005'::uuid, false, v_c2),
        ('client_d',  '40404040-aaaa-4aaa-8aaa-000000000006'::uuid, false, v_c4)
    ) t(role_code, uid, is_worker, company) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't240-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status, company_id)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't240-' || u.role_code || '@example.invalid', 'user', 'active', u.company)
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
-- Automatizaciones de prueba: A1 (c1, P1, confirmada y visible, con ejecuciones,
-- una incidencia con error en bruto y garantía), A2 (c1 sin confirmar), A3 (c2).
-- -----------------------------------------------------------------------------
DO $$
DECLARE v uuid; v_cov uuid;
BEGIN
    INSERT INTO automations (nombre, estado, scope, company_id, project_id, provider_code, client_visible,
                             client_assignment_confirmed_at, installed_on, purpose, health_status, external_url)
    VALUES ('t240 Facturas', 'activo', 'client', pg_temp.id('c1'), pg_temp.id('p1'), 'custom', true, now(),
            '2026-11-02', 'Emite facturas', 'failing', 'https://editor.invalid/wf/secreto')
    RETURNING id INTO v; INSERT INTO ids VALUES ('a1', v);
    INSERT INTO automations (nombre, estado, scope, company_id, project_id, provider_code, client_visible)
    VALUES ('t240 Sin confirmar', 'activo', 'client', pg_temp.id('c1'), pg_temp.id('p1'), 'custom', true)
    RETURNING id INTO v; INSERT INTO ids VALUES ('a2', v);
    INSERT INTO automations (nombre, estado, scope, company_id, provider_code, client_visible, client_assignment_confirmed_at)
    VALUES ('t240 Otra empresa', 'activo', 'client', pg_temp.id('c2'), 'custom', true, now())
    RETURNING id INTO v; INSERT INTO ids VALUES ('a3', v);

    INSERT INTO automation_runs (automation_id, company_id, estado, inicio, finalizacion, duracion_ms, error, error_node) VALUES
        (pg_temp.id('a1'), pg_temp.id('c1'), 'exito', now() - interval '2 days', now() - interval '2 days' + interval '2 seconds', 2000, NULL, NULL),
        (pg_temp.id('a1'), pg_temp.id('c1'), 'exito', now() - interval '1 day', now() - interval '1 day' + interval '4 seconds', 4000, NULL, NULL),
        (pg_temp.id('a1'), pg_temp.id('c1'), 'error', now() - interval '1 hour', now() - interval '1 hour' + interval '1 second', 1000,
         'RAW-ERROR token=abc', 'NODO-SECRETO');
    INSERT INTO automation_incidents (automation_id, company_id, scope, title, severity, status, source, last_error_message)
    VALUES (pg_temp.id('a1'), pg_temp.id('c1'), 'client', 'Fallo t240', 'high', 'open', 'execution_failure', 'RAW-ERROR token=abc')
    RETURNING id INTO v; INSERT INTO ids VALUES ('i1', v);

    INSERT INTO service_coverages (coverage_type, origin, company_id, title, starts_on, ends_on, status)
    VALUES ('warranty', 'manual', pg_temp.id('c1'), 'Garantía t240', CURRENT_DATE - 1, CURRENT_DATE + 60, 'active')
    RETURNING id INTO v_cov; INSERT INTO ids VALUES ('cov_w', v_cov);
    INSERT INTO service_coverage_items (coverage_id, item_type, automation_id, origin)
    VALUES (v_cov, 'automation', pg_temp.id('a1'), 'manual');
END $$;

-- -----------------------------------------------------------------------------
-- 1. Resumen para el cliente de una incidencia (2.7)
-- -----------------------------------------------------------------------------
DO $$ DECLARE v text; BEGIN
    v := pg_temp.as_user('u_client_a', format('SELECT (set_automation_incident_client_summary(%L, %L)).id', pg_temp.id('i1'), 'x'));
    PERFORM pg_temp.t('el cliente no escribe el resumen', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_direction', format('SELECT (set_automation_incident_client_summary(%L, %L)).id', pg_temp.id('i1'), repeat('x', 501)));
    PERFORM pg_temp.t('resumen de más de 500 caracteres rechazado', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_client_a', format('SELECT get_client_automation_detail(%L)::text', pg_temp.id('a1')));
    PERFORM pg_temp.t('sin resumen, el cliente ve el texto neutro', v LIKE '%Detectamos un fallo y lo estamos revisando%', left(v, 120));
    PERFORM pg_temp.t('el cliente no ve el error en bruto, el nodo ni la URL del editor',
        v LIKE 'ok:%' AND v NOT LIKE '%RAW-ERROR%' AND v NOT LIKE '%NODO-SECRETO%' AND v NOT LIKE '%editor.invalid%'
        AND v NOT LIKE '%token=abc%', left(v, 120));
    v := pg_temp.as_user('u_direction', format('SELECT (set_automation_incident_client_summary(%L, %L)).client_summary', pg_temp.id('i1'),
        '  Un proveedor cambió su formato; ya está corregido.  '));
    PERFORM pg_temp.t('dirección guarda el resumen (recortado)', v = 'ok:Un proveedor cambió su formato; ya está corregido.', v);
    PERFORM pg_temp.t('el cambio de resumen queda en activity_log',
        EXISTS (SELECT 1 FROM activity_log WHERE action = 'automation_incident.client_summary_set' AND resource_id = pg_temp.id('i1')));
    v := pg_temp.as_user('u_client_a', format('SELECT get_client_automation_detail(%L)->%L->0->>%L', pg_temp.id('a1'), 'incidents', 'summary'));
    PERFORM pg_temp.t('el cliente ve el resumen escrito', v = 'ok:Un proveedor cambió su formato; ya está corregido.', v);
    v := pg_temp.as_claims('u_direction', format('UPDATE automation_incidents SET client_summary = %L WHERE id = %L RETURNING id', 'x', pg_temp.id('i1')));
    PERFORM pg_temp.t('sin escritura directa en automation_incidents',
        pg_temp.as_user('u_direction', format('UPDATE automation_incidents SET client_summary = %L WHERE id = %L RETURNING id::text', 'x', pg_temp.id('i1'))) LIKE 'err:%');
END $$;

-- -----------------------------------------------------------------------------
-- 2. Área de cliente: acceso, detalle, resumen y modo de ayuda (3.1, 3.3)
-- -----------------------------------------------------------------------------
DO $$ DECLARE v text; j jsonb; BEGIN
    PERFORM pg_temp.t('el cliente no ve una automatización sin confirmar',
        pg_temp.as_user('u_client_a', format('SELECT get_client_automation_detail(%L)::text', pg_temp.id('a2'))) LIKE 'err:%');
    PERFORM pg_temp.t('el cliente no ve automatizaciones de otra empresa',
        pg_temp.as_user('u_client_b', format('SELECT get_client_automation_detail(%L)::text', pg_temp.id('a1'))) LIKE 'err:%');
    PERFORM pg_temp.t('un trabajador no usa la RPC del cliente',
        pg_temp.as_user('u_direction', format('SELECT get_client_automation_detail(%L)::text', pg_temp.id('a1'))) LIKE 'err:%');

    v := pg_temp.as_user('u_client_a', format('SELECT get_client_automation_detail(%L)::text', pg_temp.id('a1')));
    j := substr(v, 4)::jsonb;
    PERFORM pg_temp.t('detalle: 3 ejecuciones con resultado y duración',
        jsonb_array_length(j -> 'runs') = 3 AND j -> 'runs' -> 0 ->> 'result' = 'error' AND (j -> 'runs' -> 1 ->> 'duration_seconds')::numeric = 4,
        j ->> 'runs');
    PERFORM pg_temp.t('detalle: éxito 66,7 % y duración media 3 s en 30 días',
        (j -> 'stats_30d' ->> 'success_rate')::numeric = 66.7 AND (j -> 'stats_30d' ->> 'avg_duration_seconds')::numeric = 3,
        j ->> 'stats_30d');
    PERFORM pg_temp.t('detalle: consumo de 6 meses', jsonb_array_length(j -> 'usage_monthly') = 6, j ->> 'usage_monthly');
    PERFORM pg_temp.t('detalle: instalación, garantía y modo warranty',
        j -> 'automation' ->> 'installed_on' = '2026-11-02' AND (j ->> 'warranty_until')::date = CURRENT_DATE + 60
        AND j ->> 'support_mode' = 'warranty', j ->> 'support_mode');

    v := pg_temp.as_user('u_client_a', 'SELECT get_client_service_overview()::text');
    j := substr(v, 4)::jsonb;
    PERFORM pg_temp.t('resumen: solo las confirmadas y visibles',
        EXISTS (SELECT 1 FROM jsonb_array_elements(j -> 'automations') x WHERE x ->> 'id' = pg_temp.id('a1')::text)
        AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(j -> 'automations') x WHERE x ->> 'id' IN (pg_temp.id('a2')::text, pg_temp.id('a3')::text)),
        left(v, 100));
    SELECT x INTO j FROM jsonb_array_elements(j -> 'automations') x WHERE x ->> 'id' = pg_temp.id('a1')::text;
    PERFORM pg_temp.t('resumen: campos nuevos de 3.1',
        (j ->> 'runs_30d')::int = 3 AND (j ->> 'success_rate_30d')::numeric = 66.7 AND (j ->> 'avg_duration_seconds_30d')::numeric = 3
        AND (j ->> 'warranty_until')::date = CURRENT_DATE + 60 AND j ->> 'installed_on' = '2026-11-02'
        AND j ->> 'maintenance' IN ('active', 'none') AND j ->> 'support_mode' = 'warranty', j::text);
    PERFORM pg_temp.t('resumen: sin errores en bruto ni URL', j::text NOT LIKE '%RAW-ERROR%' AND j::text NOT LIKE '%editor.invalid%');

    -- Sin garantía: el modo pasa a mantenimiento si lo hay, o a presupuesto.
    UPDATE service_coverages SET status = 'completed', ends_on = CURRENT_DATE - 1 WHERE id = pg_temp.id('cov_w');
    PERFORM pg_temp.t('tras la garantía, el modo es maintenance o quote (nunca warranty)',
        client_automation_support_mode(pg_temp.id('a1')) IN ('maintenance', 'quote'), client_automation_support_mode(pg_temp.id('a1')));
    PERFORM pg_temp.t('sin coberturas, el modo es quote', client_automation_support_mode(pg_temp.id('a3')) = 'quote');
    UPDATE service_coverages SET status = 'active', ends_on = CURRENT_DATE + 60 WHERE id = pg_temp.id('cov_w');
END $$;

-- -----------------------------------------------------------------------------
-- 3. Solicitudes de ayuda y seguimiento (3.3, 2.11)
-- -----------------------------------------------------------------------------
DO $$ DECLARE v text; v_t uuid; BEGIN
    v := pg_temp.as_user('u_client_b', format('SELECT (create_automation_support_request(%L, %L, %L)).id', pg_temp.id('a1'), 'No va', 'No funciona desde ayer'));
    PERFORM pg_temp.t('otra empresa no abre solicitudes sobre A1', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_client_a', format('SELECT (create_automation_support_request(%L, %L, %L)).id', pg_temp.id('a2'), 'No va', 'No funciona desde ayer'));
    PERFORM pg_temp.t('no se abren solicitudes sobre una automatización sin confirmar', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_client_a', format('SELECT (create_automation_support_request(%L, %L, %L)).id', pg_temp.id('a1'), 'No va', 'No funciona desde ayer'));
    PERFORM pg_temp.t('el cliente abre una solicitud sobre A1', v LIKE 'ok:%', v);
    v_t := substr(v, 4)::uuid; INSERT INTO ids VALUES ('t1', v_t);
    PERFORM pg_temp.t('la solicitud es de categoría automation, en garantía y prioridad normal',
        EXISTS (SELECT 1 FROM support_tickets WHERE id = v_t AND category = 'automation' AND request_kind = 'warranty'
                AND automation_id = pg_temp.id('a1') AND project_id = pg_temp.id('p1') AND prioridad = 'normal'));
    PERFORM pg_temp.t('la incidencia abierta queda vinculada a la solicitud',
        (SELECT support_ticket_id FROM automation_incidents WHERE id = pg_temp.id('i1')) = v_t);
    PERFORM pg_temp.t('el detalle del cliente muestra la solicitud abierta',
        pg_temp.as_user('u_client_a', format('SELECT jsonb_array_length(get_client_automation_detail(%L)->%L)', pg_temp.id('a1'), 'open_requests')) = 'ok:1');

    v := pg_temp.as_user('u_support', format('SELECT (add_support_ticket_comment(%L, %L, false)).id', v_t, 'Nota interna t240'));
    PERFORM pg_temp.t('soporte añade una nota interna', v LIKE 'ok:%', v);
    v := pg_temp.as_user('u_support', format('SELECT (add_support_ticket_comment(%L, %L, true)).id', v_t, 'Lo estamos mirando'));
    PERFORM pg_temp.t('soporte añade un comentario visible', v LIKE 'ok:%', v);
    PERFORM pg_temp.t('el cliente no ve la nota interna',
        pg_temp.as_user('u_client_a', format('SELECT count(*) FROM support_ticket_events WHERE ticket_id = %L AND body = %L', v_t, 'Nota interna t240')) = 'ok:0'
        AND pg_temp.as_user('u_client_a', format('SELECT count(*) FROM support_ticket_events WHERE ticket_id = %L', v_t)) = 'ok:2');
    PERFORM pg_temp.t('el cliente no comenta como trabajador',
        pg_temp.as_user('u_client_a', format('SELECT (add_support_ticket_comment(%L, %L, true)).id', v_t, 'hola')) LIKE 'err:%');
    PERFORM pg_temp.t('el cliente añade información a su solicitud',
        pg_temp.as_user('u_client_a', format('SELECT (add_client_support_ticket_comment(%L, %L)).id', v_t, 'Adjunto más datos')) LIKE 'ok:%');
    PERFORM pg_temp.t('otra empresa no comenta en la solicitud',
        pg_temp.as_user('u_client_b', format('SELECT (add_client_support_ticket_comment(%L, %L)).id', v_t, 'hola')) LIKE 'err:%');
END $$;

-- -----------------------------------------------------------------------------
-- 4. Entregas pendientes y servicio de cada proyecto (3.1)
-- -----------------------------------------------------------------------------
DO $$ DECLARE v text; j jsonb; p uuid := pg_temp.id('p4'); BEGIN
    PERFORM pg_temp.t('sin entregas pendientes, lista vacía',
        pg_temp.as_user('u_client_d', 'SELECT get_client_pending_deliveries()::text') = 'ok:[]');
    v := pg_temp.as_user('u_developer', format('SELECT set_project_hosting_tier(%L, %L, NULL)::text', p, 'basic'));
    v := pg_temp.as_user('u_developer', format('SELECT deliver_project(%L, %L)->>%L', p, 'Entrega t240', 'estado'));
    PERFORM pg_temp.t('P4 entregado', v = 'ok:Aprobación pendiente', v);
    v := pg_temp.as_user('u_client_d', 'SELECT get_client_pending_deliveries()::text');
    j := substr(v, 4)::jsonb;
    -- Días restantes con la misma cuenta que la pausa de la 236 (incluye hoy si es hábil).
    PERFORM pg_temp.t('el cliente ve su entrega pendiente con plazo de 10 días hábiles y días restantes',
        jsonb_array_length(j) = 1 AND j -> 0 ->> 'project_id' = p::text
        AND (j -> 0 ->> 'deadline_on')::date = add_business_days(madrid_today(), 10)
        AND (j -> 0 ->> 'remaining_business_days')::int = business_days_between(madrid_today(), add_business_days(madrid_today(), 10))
        AND NOT (j -> 0 ->> 'paused')::boolean AND j -> 0 ->> 'review_scope' = 'full', left(v, 200));
    PERFORM pg_temp.t('otra empresa no ve esa entrega',
        pg_temp.as_user('u_client_a', 'SELECT get_client_pending_deliveries()::text') NOT LIKE '%' || p::text || '%');
    v := pg_temp.as_user('u_client_d', format('SELECT (open_delivery_incident(%L, %L, %L)).id', p, 'Falla el informe', 'El informe semanal sale vacío'));
    v := pg_temp.as_user('u_client_d', 'SELECT get_client_pending_deliveries()::text');
    j := substr(v, 4)::jsonb;
    PERFORM pg_temp.t('con incidencia: en pausa, incidencia y su seguimiento',
        (j -> 0 ->> 'paused')::boolean AND jsonb_array_length(j -> 0 -> 'incidents') = 1
        AND jsonb_array_length(j -> 0 -> 'incidents' -> 0 -> 'events') = 1, left(v, 200));

    v := pg_temp.as_user('u_client_d', 'SELECT get_client_projects_service()::text');
    j := substr(v, 4)::jsonb;
    PERFORM pg_temp.t('servicio del proyecto: nombre comercial de la modalidad, nunca el código',
        EXISTS (SELECT 1 FROM jsonb_array_elements(j) x WHERE x ->> 'project_id' = p::text AND x ->> 'hosting_label' = 'Hosting Básico')
        AND v NOT LIKE '%"basic"%', left(v, 200));
    PERFORM pg_temp.t('servicio de proyectos: solo los de la empresa',
        NOT EXISTS (SELECT 1 FROM jsonb_array_elements(j) x WHERE (x ->> 'project_id')::uuid NOT IN (SELECT id FROM projects WHERE company_id = pg_temp.id('c4'))));
END $$;

-- -----------------------------------------------------------------------------
-- 5. CRM: ficha de servicio en el registro y el detalle (2.5)
-- -----------------------------------------------------------------------------
DO $$ DECLARE v text; j jsonb; BEGIN
    v := pg_temp.as_user('u_direction', 'SELECT get_automations_registry()::text');
    SELECT x INTO j FROM jsonb_array_elements(substr(v, 4)::jsonb -> 'automations') x WHERE x ->> 'id' = pg_temp.id('a1')::text;
    PERFORM pg_temp.t('registro: ficha con garantía vigente y proyecto',
        j -> 'service' -> 'warranty' ->> 'state' = 'active' AND j -> 'service' ->> 'project_estado' IS NOT NULL, left(j ->> 'service', 200));
    v := pg_temp.as_user('u_direction', format('SELECT get_automation_detail(%L)->%L->>%L', pg_temp.id('a2'), 'service', 'hosting_status'));
    PERFORM pg_temp.t('detalle: estado del hosting sin inventar valores',
        v IN ('ok:not_set', 'ok:not_started', 'ok:not_applicable', 'ok:pending_setup', 'ok:included_in_maintenance'), v);
    PERFORM pg_temp.t('la garantía de A1 no alcanza a A2 sin confirmar',
        pg_temp.as_user('u_direction', format('SELECT get_automation_detail(%L)->%L->%L->>%L', pg_temp.id('a2'), 'service', 'warranty', 'state')) <> 'ok:active');
    PERFORM pg_temp.t('un cliente no usa el registro del CRM',
        pg_temp.as_user('u_client_a', 'SELECT get_automations_registry()::text') LIKE 'err:%');

    PERFORM pg_temp.t('los ayudantes internos no se exponen',
        NOT has_function_privilege('authenticated', 'public.automation_coverages(uuid)', 'execute')
        AND NOT has_function_privilege('authenticated', 'public.automation_service_sheet(uuid)', 'execute')
        AND NOT has_function_privilege('authenticated', 'public.client_automation_support_mode(uuid)', 'execute')
        AND NOT has_function_privilege('authenticated', 'public.current_client_can_see_automation(uuid)', 'execute')
        AND NOT has_function_privilege('authenticated', 'public.project_maintenance_contract(uuid)', 'execute')
        AND NOT has_function_privilege('authenticated', 'public.hosting_tier_label(text)', 'execute'));
    PERFORM pg_temp.t('anon no ejecuta ninguna RPC nueva',
        NOT has_function_privilege('anon', 'public.get_client_automation_detail(uuid)', 'execute')
        AND NOT has_function_privilege('anon', 'public.get_client_pending_deliveries()', 'execute')
        AND NOT has_function_privilege('anon', 'public.create_automation_support_request(uuid,text,text)', 'execute')
        AND NOT has_function_privilege('anon', 'public.set_automation_incident_client_summary(uuid,text)', 'execute'));
    PERFORM pg_temp.t('ningún contrato de mantenimiento ha cambiado',
        (SELECT h FROM mc_before) IS NOT DISTINCT FROM
        (SELECT md5(string_agg(row_to_json(mc)::text, '' ORDER BY mc.id)) FROM public.maintenance_contracts mc));
END $$;

SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
