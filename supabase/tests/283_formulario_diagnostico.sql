-- Pruebas de las migraciones 283a y 283b: herramientas en el formulario del diagnóstico,
-- «Marcar como respondida» y cumplimiento del plazo de 24 h.
-- 1. Compatibilidad: submit_audit_request con los 7 parámetros de siempre (web anterior) y con
--    las herramientas; normalización y rechazo de valores no válidos.
-- 2. Permisos: sesiones simuladas de Dirección, Comercial, Contabilidad, Desarrollo, Soporte, RRHH,
--    un cliente y anon contra set_audit_request_responded y get_audit_response_compliance.
-- 3. Marcar, deshacer, registro en activity_log y plazo dentro / fuera.
-- 4. Textos legales vigentes (283b): audit_terms 3.3 y privacy_information 3.4 con su huella.
-- Siempre dentro de una transacción con ROLLBACK (scripts/sql-tests.mjs de modira-e2e).
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
GRANT ALL ON ids TO authenticated, anon;
ALTER TABLE public.profiles DISABLE TRIGGER profiles_guard_activation_terms;

CREATE FUNCTION pg_temp.claims(p_key text) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims',
        json_build_object('sub', (SELECT v FROM ids WHERE k = p_key), 'role', 'authenticated', 'aal', 'aal2',
                          'session_id', 's283')::text, true);
$$;
CREATE FUNCTION pg_temp.k(p_key text) RETURNS uuid LANGUAGE sql AS $$ SELECT v FROM ids WHERE k = p_key $$;
CREATE FUNCTION pg_temp.ok(p_name text, p_ok boolean, p_detail text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
    INSERT INTO r(name, ok, detail) VALUES (p_name, COALESCE(p_ok, false), p_detail);
$$;

-- Preparación: un trabajador por rol y un cliente.
DO $$
DECLARE u record;
BEGIN
    FOR u IN SELECT * FROM (VALUES
        ('direction', '28328328-aaaa-4aaa-8aaa-000000000001'::uuid),
        ('commercial', '28328328-aaaa-4aaa-8aaa-000000000002'::uuid),
        ('accounting', '28328328-aaaa-4aaa-8aaa-000000000003'::uuid),
        ('developer', '28328328-aaaa-4aaa-8aaa-000000000004'::uuid),
        ('support', '28328328-aaaa-4aaa-8aaa-000000000005'::uuid),
        ('human_resources', '28328328-aaaa-4aaa-8aaa-000000000006'::uuid)
    ) t(role_code, uid) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't283-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't283-' || u.role_code || '@example.invalid', 'user', 'active')
        ON CONFLICT (id) DO UPDATE SET status = 'active';
        INSERT INTO workers (auth_user_id, display_name, is_active) VALUES (u.uid, 'P283 ' || u.role_code, true);
        INSERT INTO worker_role_assignments (worker_auth_user_id, role_id) SELECT u.uid, id FROM worker_roles WHERE code = u.role_code;
        INSERT INTO ids VALUES ('u_' || u.role_code, u.uid);
    END LOOP;
    INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
    VALUES ('28328328-cccc-4ccc-8ccc-00000000000a', 't283-client@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
    INSERT INTO profiles (id, nombre, email, rol, status)
    VALUES ('28328328-cccc-4ccc-8ccc-00000000000a', 'Cliente 283', 't283-client@example.invalid', 'user', 'active')
    ON CONFLICT (id) DO UPDATE SET status = 'active';
    INSERT INTO ids VALUES ('u_client', '28328328-cccc-4ccc-8ccc-00000000000a');
    EXECUTE 'ALTER TABLE public.profiles ENABLE TRIGGER profiles_guard_activation_terms';
    DELETE FROM public.audit_requests;
END $$;

-- Envío como anon (la web). Limpia el límite por IP antes de cada envío.
CREATE FUNCTION pg_temp.submit(p_email text, p_tools text[] DEFAULT NULL, p_otras text DEFAULT NULL, p_legacy boolean DEFAULT false)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid;
BEGIN
    DELETE FROM public.public_form_rate_limits WHERE form_key = 'audit_request';
    PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
    SET LOCAL ROLE anon;
    IF p_legacy THEN
        v := public.submit_audit_request(p_nombre => 'Prueba 283', p_email => p_email, p_empresa => 'Empresa 283',
            p_empleados => '2 a 10', p_proceso => 'Pasamos a mano las facturas de proveedores cada semana',
            p_privacy_acknowledged => true, p_audit_terms_accepted => true);
    ELSE
        v := public.submit_audit_request(p_nombre => 'Prueba 283', p_email => p_email, p_empresa => 'Empresa 283',
            p_empleados => '2 a 10', p_proceso => 'Pasamos a mano las facturas de proveedores cada semana',
            p_privacy_acknowledged => true, p_audit_terms_accepted => true,
            p_herramientas => p_tools, p_herramientas_otras => p_otras);
    END IF;
    RESET ROLE;
    RETURN v;
EXCEPTION WHEN OTHERS THEN
    RESET ROLE;
    RAISE;
END $$;

-- 1. Compatibilidad y validación -------------------------------------------------------
DO $$
DECLARE v_id uuid; a public.audit_requests%ROWTYPE; v_err text;
BEGIN
    v_id := pg_temp.submit('t283-legacy@example.invalid', p_legacy => true);
    SELECT * INTO a FROM audit_requests WHERE id = v_id;
    PERFORM pg_temp.ok('7 parámetros (web anterior): se guarda sin herramientas',
        a.herramientas = '{}' AND a.herramientas_otras IS NULL AND a.responded_at IS NULL AND a.estado = 'nuevo');
    PERFORM pg_temp.ok('7 parámetros: dos evidencias de aceptación',
        (SELECT count(*) FROM legal_acceptances WHERE metadata->>'audit_request_id' = v_id::text) = 2);
    PERFORM pg_temp.ok('7 parámetros: el lead se crea igual',
        EXISTS (SELECT 1 FROM marketing_lead_sources WHERE source_type = 'audit_request' AND source_record_id = v_id));
    INSERT INTO ids VALUES ('req_legacy', v_id);

    v_id := pg_temp.submit('t283-tools@example.invalid', ARRAY['WhatsApp', ' holded ', 'whatsapp', 'otras'], '  Factorial   y Notion ');
    SELECT * INTO a FROM audit_requests WHERE id = v_id;
    PERFORM pg_temp.ok('herramientas normalizadas, sin repetir y con «otras» por el texto',
        a.herramientas = ARRAY['holded', 'whatsapp', 'otras'] AND a.herramientas_otras = 'Factorial y Notion',
        a.herramientas::text || ' / ' || coalesce(a.herramientas_otras, '∅'));
    INSERT INTO ids VALUES ('req_tools', v_id);

    v_id := pg_temp.submit('t283-otras-vacia@example.invalid', ARRAY['otras', 'odoo'], '   ');
    SELECT * INTO a FROM audit_requests WHERE id = v_id;
    PERFORM pg_temp.ok('«otras» sin texto se ignora', a.herramientas = ARRAY['odoo'] AND a.herramientas_otras IS NULL,
        a.herramientas::text);

    v_id := pg_temp.submit('t283-vacia@example.invalid', ARRAY[]::text[], NULL);
    PERFORM pg_temp.ok('lista vacía = sin herramientas', (SELECT herramientas = '{}' FROM audit_requests WHERE id = v_id));

    BEGIN
        PERFORM pg_temp.submit('t283-mal@example.invalid', ARRAY['excel', '<script>']);
        PERFORM pg_temp.ok('herramienta desconocida rechazada', false, 'se aceptó');
    EXCEPTION WHEN OTHERS THEN
        PERFORM pg_temp.ok('herramienta desconocida rechazada', SQLERRM = 'Datos de la solicitud no válidos.', SQLERRM);
    END;
    BEGIN
        PERFORM pg_temp.submit('t283-larga@example.invalid', NULL, repeat('x', 201));
        PERFORM pg_temp.ok('«Otras» de más de 200 caracteres rechazada', false, 'se aceptó');
    EXCEPTION WHEN OTHERS THEN
        PERFORM pg_temp.ok('«Otras» de más de 200 caracteres rechazada', SQLERRM = 'Datos de la solicitud no válidos.', SQLERRM);
    END;
    BEGIN
        PERFORM pg_temp.submit('t283-muchas@example.invalid', array_fill('odoo'::text, ARRAY[21]));
        PERFORM pg_temp.ok('más de 20 elementos rechazados', false, 'se aceptó');
    EXCEPTION WHEN OTHERS THEN
        PERFORM pg_temp.ok('más de 20 elementos rechazados', SQLERRM = 'Datos de la solicitud no válidos.', SQLERRM);
    END;
    BEGIN
        INSERT INTO audit_requests (nombre, email, empresa, empleados, proceso, herramientas)
        VALUES ('x', 'x@example.invalid', 'x', 'x', 'x', ARRAY['inventada']);
        PERFORM pg_temp.ok('la tabla también rechaza claves desconocidas', false, 'se aceptó');
    EXCEPTION WHEN check_violation THEN
        PERFORM pg_temp.ok('la tabla también rechaza claves desconocidas', true);
    END;
END $$;

-- El límite de 3 envíos por hora y conexión sigue igual.
DO $$
DECLARE i int; v_err text;
BEGIN
    DELETE FROM public.public_form_rate_limits WHERE form_key = 'audit_request';
    SET LOCAL ROLE anon;
    FOR i IN 1..4 LOOP
        BEGIN
            PERFORM public.submit_audit_request('Límite', 't283-limite' || i || '@example.invalid', 'E', '2 a 10',
                'Proceso de prueba del límite de envíos', true, true, ARRAY['odoo']);
        EXCEPTION WHEN OTHERS THEN v_err := SQLERRM;
        END;
    END LOOP;
    RESET ROLE;
    PERFORM pg_temp.ok('el 4.º envío en una hora se rechaza', v_err LIKE 'Demasiadas solicitudes%', v_err);
END $$;

-- Las casillas legales siguen siendo obligatorias.
DO $$
BEGIN
    SET LOCAL ROLE anon;
    BEGIN
        PERFORM public.submit_audit_request('Sin casilla', 't283-sin@example.invalid', 'E', '2 a 10',
            'Proceso de prueba sin casillas marcadas', true, false, ARRAY['odoo']);
        RESET ROLE;
        PERFORM pg_temp.ok('sin aceptar las condiciones se rechaza', false, 'se aceptó');
    EXCEPTION WHEN OTHERS THEN
        RESET ROLE;
        PERFORM pg_temp.ok('sin aceptar las condiciones se rechaza', SQLERRM LIKE 'Debes aceptar%', SQLERRM);
    END;
END $$;

-- 2. Catálogo y permisos -------------------------------------------------------------------
DO $$
BEGIN
    PERFORM pg_temp.ok('solo hay una submit_audit_request ejecutable por anon',
        (SELECT count(*) FROM pg_proc WHERE proname = 'submit_audit_request' AND has_function_privilege('anon', oid, 'EXECUTE')) = 1);
    PERFORM pg_temp.ok('anon no ejecuta set_audit_request_responded',
        NOT has_function_privilege('anon', 'public.set_audit_request_responded(uuid, boolean)', 'EXECUTE'));
    PERFORM pg_temp.ok('anon no ejecuta get_audit_response_compliance',
        NOT has_function_privilege('anon', 'public.get_audit_response_compliance(timestamptz, timestamptz)', 'EXECUTE'));
    PERFORM pg_temp.ok('las tres funciones tienen search_path fijo y SECURITY DEFINER',
        (SELECT count(*) FROM pg_proc WHERE proname IN ('submit_audit_request', 'set_audit_request_responded', 'get_audit_response_compliance')
            AND pronargs IN (9, 2) AND prosecdef AND proconfig::text LIKE '%search_path=public, pg_temp%') = 3);
    PERFORM pg_temp.ok('authenticated sigue sin UPDATE directo en audit_requests',
        NOT has_table_privilege('authenticated', 'public.audit_requests', 'UPDATE'));
END $$;

-- Cada rol intenta marcar la solicitud con herramientas y después deshacer.
DO $$
DECLARE rk text; v_ok boolean; v_err text;
BEGIN
    FOR rk IN SELECT unnest(ARRAY['direction', 'commercial', 'accounting', 'developer', 'support', 'human_resources', 'client']) LOOP
        PERFORM pg_temp.claims('u_' || rk);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM public.set_audit_request_responded(pg_temp.k('req_tools'), true);
            PERFORM public.set_audit_request_responded(pg_temp.k('req_tools'), false);
            v_ok := true; v_err := NULL;
        EXCEPTION WHEN OTHERS THEN v_ok := false; v_err := SQLERRM;
        END;
        BEGIN
            PERFORM public.get_audit_response_compliance();
            v_err := coalesce(v_err, '') || ' | lectura OK';
        EXCEPTION WHEN OTHERS THEN v_err := coalesce(v_err, '') || ' | lectura: ' || SQLERRM;
        END;
        RESET ROLE;
        PERFORM pg_temp.ok('marcar y deshacer: ' || rk || CASE WHEN rk IN ('direction', 'commercial') THEN ' puede' ELSE ' no puede' END,
            v_ok = (rk IN ('direction', 'commercial')), v_err);
        PERFORM pg_temp.ok('cumplimiento: ' || rk || CASE WHEN rk IN ('direction', 'commercial') THEN ' lo lee' ELSE ' no lo lee' END,
            (v_err LIKE '%lectura OK') = (rk IN ('direction', 'commercial')), v_err);
    END LOOP;
END $$;

-- 3. Marcar, deshacer y registro --------------------------------------------------------
DO $$
DECLARE j jsonb; a public.audit_requests%ROWTYPE; v_err text; v_log int;
BEGIN
    SELECT count(*) INTO v_log FROM activity_log WHERE resource_id = pg_temp.k('req_legacy');
    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    j := public.set_audit_request_responded(pg_temp.k('req_legacy'), true);
    BEGIN
        PERFORM public.set_audit_request_responded(pg_temp.k('req_legacy'), true);
    EXCEPTION WHEN OTHERS THEN v_err := SQLERRM;
    END;
    RESET ROLE;
    SELECT * INTO a FROM audit_requests WHERE id = pg_temp.k('req_legacy');
    PERFORM pg_temp.ok('marcar guarda fecha, autor y dentro de plazo',
        a.responded_at IS NOT NULL AND a.responded_by = pg_temp.k('u_commercial')
        AND a.responded_by_name = 'P283 commercial' AND a.responded_on_time, to_jsonb(a)::text);
    PERFORM pg_temp.ok('la RPC devuelve la fila', (j->>'responded_at') IS NOT NULL AND (j->>'id')::uuid = a.id);
    PERFORM pg_temp.ok('no cambia el estado comercial', a.estado = 'nuevo');
    PERFORM pg_temp.ok('marcar dos veces se rechaza sin cambiar la fecha', v_err LIKE '%ya está marcada%', v_err);

    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM public.set_audit_request_responded(pg_temp.k('req_legacy'), false);
    v_err := NULL;
    BEGIN
        PERFORM public.set_audit_request_responded(pg_temp.k('req_legacy'), false);
    EXCEPTION WHEN OTHERS THEN v_err := SQLERRM;
    END;
    RESET ROLE;
    SELECT * INTO a FROM audit_requests WHERE id = pg_temp.k('req_legacy');
    PERFORM pg_temp.ok('deshacer limpia la marca',
        a.responded_at IS NULL AND a.responded_by IS NULL AND a.responded_by_name IS NULL AND a.responded_on_time IS NULL);
    PERFORM pg_temp.ok('deshacer sin marca se rechaza', v_err LIKE '%no está marcada%', v_err);
    PERFORM pg_temp.ok('activity_log: una entrada al marcar y otra al deshacer',
        (SELECT count(*) FROM activity_log WHERE resource_id = pg_temp.k('req_legacy') AND resource_type = 'audit_request'
            AND action IN ('audit_request.responded', 'audit_request.response_unmarked')) = v_log + 2);
    PERFORM pg_temp.ok('activity_log: autor y plazo en la entrada de marcar',
        EXISTS (SELECT 1 FROM activity_log WHERE resource_id = pg_temp.k('req_legacy') AND action = 'audit_request.responded'
            AND user_id = pg_temp.k('u_commercial') AND (metadata->>'on_time')::boolean AND description LIKE '%dentro de plazo'));
    PERFORM pg_temp.ok('activity_log: la de deshacer guarda la marca anterior',
        EXISTS (SELECT 1 FROM activity_log WHERE resource_id = pg_temp.k('req_legacy') AND action = 'audit_request.response_unmarked'
            AND user_id = pg_temp.k('u_direction') AND metadata ? 'previous_responded_at' AND severity = 'info'));
    PERFORM pg_temp.ok('activity_log: sin correo ni nombre del cliente',
        NOT EXISTS (SELECT 1 FROM activity_log WHERE resource_id = pg_temp.k('req_legacy')
            AND (metadata::text LIKE '%t283-legacy%' OR coalesce(description, '') LIKE '%Prueba 283%')));
END $$;

-- update_audit_request sigue igual y no toca la marca.
DO $$
DECLARE a public.audit_requests%ROWTYPE;
BEGIN
    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    PERFORM public.set_audit_request_responded(pg_temp.k('req_tools'), true);
    PERFORM public.update_audit_request(pg_temp.k('req_tools'), 'en_seguimiento', 'Nota 283');
    RESET ROLE;
    SELECT * INTO a FROM audit_requests WHERE id = pg_temp.k('req_tools');
    PERFORM pg_temp.ok('cambiar el estado no borra la marca de respondida',
        a.estado = 'en_seguimiento' AND a.notas_internas = 'Nota 283' AND a.responded_at IS NOT NULL);
END $$;

-- Fuera de plazo y cumplimiento con datos controlados.
DO $$
DECLARE j jsonb; v_late uuid; v_over uuid; v_disc uuid; v_new uuid; a public.audit_requests%ROWTYPE;
BEGIN
    DELETE FROM audit_requests WHERE id NOT IN (pg_temp.k('req_tools'));
    -- req_tools: respondida en plazo (recién creada).
    INSERT INTO audit_requests (nombre, email, empresa, empleados, proceso, created_at)
    VALUES ('Tarde', 't283-tarde@example.invalid', 'E', '2 a 10', 'Proceso respondido tarde', now() - interval '30 hours')
    RETURNING id INTO v_late;
    INSERT INTO audit_requests (nombre, email, empresa, empleados, proceso, created_at)
    VALUES ('Vencida', 't283-vencida@example.invalid', 'E', '2 a 10', 'Proceso sin respuesta', now() - interval '26 hours')
    RETURNING id INTO v_over;
    INSERT INTO audit_requests (nombre, email, empresa, empleados, proceso, estado, created_at)
    VALUES ('Spam', 't283-spam@example.invalid', 'E', '2 a 10', 'Descartada sin respuesta', 'descartado', now() - interval '40 hours')
    RETURNING id INTO v_disc;
    INSERT INTO audit_requests (nombre, email, empresa, empleados, proceso, created_at)
    VALUES ('Nueva', 't283-nueva@example.invalid', 'E', '2 a 10', 'Recién llegada', now() - interval '1 hour')
    RETURNING id INTO v_new;

    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM public.set_audit_request_responded(v_late, true);
    j := public.get_audit_response_compliance();
    RESET ROLE;
    SELECT * INTO a FROM audit_requests WHERE id = v_late;
    PERFORM pg_temp.ok('respondida a las 30 h: fuera de plazo', a.responded_on_time = false);
    PERFORM pg_temp.ok('activity_log anota «fuera de plazo»',
        EXISTS (SELECT 1 FROM activity_log WHERE resource_id = v_late AND description LIKE '%fuera de plazo' AND NOT (metadata->>'on_time')::boolean));
    PERFORM pg_temp.ok('cumplimiento: recuentos',
        (j->>'total')::int = 5 AND (j->>'responded')::int = 2 AND (j->>'responded_on_time')::int = 1
        AND (j->>'responded_late')::int = 1 AND (j->>'pending_overdue')::int = 1 AND (j->>'pending_in_time')::int = 1
        AND (j->>'discarded_without_response')::int = 1 AND (j->>'due')::int = 3, j::text);
    PERFORM pg_temp.ok('cumplimiento: tasa 1 de 3 y media de horas',
        (j->>'on_time_rate')::numeric = 0.3333 AND (j->>'avg_response_hours')::numeric BETWEEN 14.9 AND 15.1, j::text);

    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM public.get_audit_response_compliance(now(), now() - interval '1 day');
        RESET ROLE;
        PERFORM pg_temp.ok('cumplimiento: periodo al revés se rechaza', false);
    EXCEPTION WHEN OTHERS THEN
        RESET ROLE;
        PERFORM pg_temp.ok('cumplimiento: periodo al revés se rechaza', SQLERRM LIKE 'Periodo no válido%', SQLERRM);
    END;
    SET LOCAL ROLE authenticated;
    j := public.get_audit_response_compliance(now() - interval '400 days', now() - interval '370 days');
    RESET ROLE;
    PERFORM pg_temp.ok('cumplimiento: periodo vacío sin tasa', (j->>'total')::int = 0 AND j->'on_time_rate' = 'null'::jsonb, j::text);
END $$;

-- 4. Textos legales de la 283b ----------------------------------------------------------
DO $$
BEGIN
    PERFORM pg_temp.ok('audit_terms 3.3 vigente y menciona las herramientas',
        EXISTS (SELECT 1 FROM legal_documents WHERE document_type = 'audit_terms' AND is_current AND version = '3.3'
            AND content LIKE '%herramientas que usáis%' AND content NOT LIKE '%no se guarda con la solicitud%'
            AND content_hash = encode(extensions.digest(convert_to(content, 'UTF8'), 'sha256'), 'hex')));
    PERFORM pg_temp.ok('privacy_information 3.4 vigente y menciona las herramientas',
        EXISTS (SELECT 1 FROM legal_documents WHERE document_type = 'privacy_information' AND is_current AND version = '3.4'
            AND content LIKE '%herramientas que usáis%' AND content NOT LIKE '%no se guarda con la solicitud%'
            AND content_hash = encode(extensions.digest(convert_to(content, 'UTF8'), 'sha256'), 'hex')));
    PERFORM pg_temp.ok('un solo documento vigente por tipo',
        (SELECT count(*) = count(DISTINCT document_type) FROM legal_documents WHERE is_current));
    PERFORM pg_temp.ok('la solicitud nueva registra las versiones nuevas',
        EXISTS (SELECT 1 FROM legal_acceptances la JOIN legal_documents d ON d.id = la.document_id
                 WHERE la.metadata->>'audit_request_id' = pg_temp.k('req_tools')::text AND d.version = '3.3'
                   AND la.document_hash = d.content_hash));
END $$;
