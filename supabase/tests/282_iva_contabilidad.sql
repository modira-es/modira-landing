-- Pruebas de la migración 282: los cambios de IVA los aprueban solo Contabilidad y Dirección.
-- Sesiones simuladas de Dirección, Comercial, Contabilidad, Desarrollo, Soporte, RRHH y un cliente.
-- Cada rol intenta las tres vías: set_company_iva_recommendation, resolve_company_iva_change_request
-- y resolve_maintenance_iva_change_request, cada una sobre una solicitud propia y pendiente.
-- Siempre dentro de una transacción con ROLLBACK (scripts/sql-tests.mjs de modira-e2e), con el
-- fixture _fixture_base_limpia.sql (empresas FX-A y FX-D).
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
GRANT ALL ON ids TO authenticated, anon;
ALTER TABLE public.profiles DISABLE TRIGGER profiles_guard_activation_terms;

CREATE FUNCTION pg_temp.claims(p_key text) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims',
        json_build_object('sub', (SELECT v FROM ids WHERE k = p_key), 'role', 'authenticated', 'aal', 'aal2',
                          'session_id', 's282')::text, true);
$$;
CREATE FUNCTION pg_temp.k(p_key text) RETURNS uuid LANGUAGE sql AS $$ SELECT v FROM ids WHERE k = p_key $$;
CREATE FUNCTION pg_temp.ok(p_name text, p_ok boolean, p_detail text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
    INSERT INTO r(name, ok, detail) VALUES (p_name, COALESCE(p_ok, false), p_detail);
$$;

-- Preparación: un trabajador por rol y un cliente de FX-A.
DO $$
DECLARE u record; v_id uuid;
BEGIN
    INSERT INTO ids VALUES ('company_a', 'f1f1f1f1-0000-4000-8000-00000000000a');
    FOR u IN SELECT * FROM (VALUES
        ('direction', '28228228-aaaa-4aaa-8aaa-000000000001'::uuid),
        ('commercial', '28228228-aaaa-4aaa-8aaa-000000000002'::uuid),
        ('accounting', '28228228-aaaa-4aaa-8aaa-000000000003'::uuid),
        ('developer', '28228228-aaaa-4aaa-8aaa-000000000004'::uuid),
        ('support', '28228228-aaaa-4aaa-8aaa-000000000005'::uuid),
        ('human_resources', '28228228-aaaa-4aaa-8aaa-000000000006'::uuid)
    ) t(role_code, uid) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't282-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't282-' || u.role_code || '@example.invalid', 'user', 'active')
        ON CONFLICT (id) DO UPDATE SET status = 'active';
        INSERT INTO workers (auth_user_id, display_name, is_active) VALUES (u.uid, 'P282 ' || u.role_code, true) RETURNING id INTO v_id;
        INSERT INTO worker_role_assignments (worker_auth_user_id, role_id) SELECT u.uid, id FROM worker_roles WHERE code = u.role_code;
        INSERT INTO ids VALUES ('u_' || u.role_code, u.uid);
    END LOOP;
    INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
    VALUES ('28228228-cccc-4ccc-8ccc-00000000000a', 't282-client@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
    INSERT INTO profiles (id, nombre, email, rol, status, company_id)
    VALUES ('28228228-cccc-4ccc-8ccc-00000000000a', 'Cliente 282', 't282-client@example.invalid', 'user', 'active', pg_temp.k('company_a'))
    ON CONFLICT (id) DO UPDATE SET status = 'active', company_id = pg_temp.k('company_a');
    INSERT INTO ids VALUES ('u_client', '28228228-cccc-4ccc-8ccc-00000000000a');

    EXECUTE 'ALTER TABLE public.profiles ENABLE TRIGGER profiles_guard_activation_terms';
END $$;

-- Solicitudes nuevas de empresa y de Care para un rol (solo puede haber una activa por empresa).
CREATE FUNCTION pg_temp.fresh(p_rk text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_id uuid;
BEGIN
    SET LOCAL session_replication_role = replica;
    DELETE FROM company_iva_change_requests WHERE company_id = pg_temp.k('company_a') AND status IN ('pending', 'in_review');
    DELETE FROM maintenance_iva_change_requests WHERE company_id = pg_temp.k('company_a') AND status IN ('pending', 'in_review');
    INSERT INTO company_iva_change_requests (company_id, user_id, requested_iva_aplicado, requested_iva_porcentaje, reason)
    VALUES (pg_temp.k('company_a'), pg_temp.k('u_client'), true, 10, 'Prueba 282 ' || p_rk)
    RETURNING id INTO v_id;
    INSERT INTO ids VALUES ('creq_' || p_rk, v_id) ON CONFLICT (k) DO UPDATE SET v = EXCLUDED.v;
    INSERT INTO maintenance_iva_change_requests (company_id, user_id, requested_iva_aplicado, requested_iva_porcentaje, message, status)
    VALUES (pg_temp.k('company_a'), pg_temp.k('u_client'), true, 10, 'Prueba 282 ' || p_rk, 'pending')
    RETURNING id INTO v_id;
    INSERT INTO ids VALUES ('mreq_' || p_rk, v_id) ON CONFLICT (k) DO UPDATE SET v = EXCLUDED.v;
    SET LOCAL session_replication_role = origin;
END $$;

-- Catálogo: el permiso nuevo es de Dirección y Contabilidad, y de nadie más.
DO $$
DECLARE v_roles text;
BEGIN
    SELECT string_agg(r.code, ',' ORDER BY r.code) INTO v_roles
    FROM worker_role_permissions rp JOIN worker_roles r ON r.id = rp.role_id
    JOIN worker_permissions p ON p.id = rp.permission_id AND p.code = 'companies.iva.manage';
    PERFORM pg_temp.ok('282 companies.iva.manage solo en accounting y direction', v_roles = 'accounting,direction', v_roles);
    -- Comercial conserva sus permisos generales (solo pierde el IVA).
    PERFORM pg_temp.ok('282 Comercial conserva companies.update y maintenance.update',
        (SELECT count(*) FROM worker_role_permissions rp JOIN worker_roles r ON r.id = rp.role_id AND r.code = 'commercial'
           JOIN worker_permissions p ON p.id = rp.permission_id AND p.code IN ('companies.update', 'maintenance.update')) = 2);
END $$;

-- Las tres funciones: sin anon, SECURITY DEFINER, search_path fijo.
DO $$
DECLARE v_bad text;
BEGIN
    SELECT string_agg(p.proname, ', ') INTO v_bad FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND p.proname IN ('resolve_company_iva_change_request', 'resolve_maintenance_iva_change_request', 'set_company_iva_recommendation')
      AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
           OR NOT p.prosecdef OR NOT EXISTS (SELECT 1 FROM unnest(p.proconfig) c WHERE c LIKE 'search_path=%'));
    PERFORM pg_temp.ok('282 funciones de IVA: sin anon, con authenticated, SECURITY DEFINER y search_path', v_bad IS NULL, v_bad);
    PERFORM pg_temp.ok('282 __legacy_113 sigue sin EXECUTE para authenticated',
        NOT has_function_privilege('authenticated', 'public.set_company_iva_recommendation__legacy_113(uuid,boolean,numeric)'::regprocedure, 'EXECUTE'));
END $$;

-- Cada rol intenta las tres vías.
DO $$
DECLARE
    v_rk text;
    v_allowed boolean;
    v_ok boolean;
    v_err text;
BEGIN
    FOREACH v_rk IN ARRAY ARRAY['direction','accounting','commercial','developer','support','human_resources','client'] LOOP
        v_allowed := v_rk IN ('direction', 'accounting');
        PERFORM pg_temp.fresh(v_rk);

        -- IVA recomendado.
        PERFORM pg_temp.claims('u_' || v_rk);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM set_company_iva_recommendation(pg_temp.k('company_a'), true, 21);
            v_ok := true; v_err := NULL;
        EXCEPTION WHEN OTHERS THEN v_ok := false; v_err := SQLSTATE || ' ' || SQLERRM;
        END;
        RESET ROLE;
        PERFORM pg_temp.ok('282 ' || v_rk || CASE WHEN v_allowed THEN ' fija' ELSE ' no fija' END || ' el IVA recomendado',
            v_ok = v_allowed AND (v_allowed OR v_err LIKE '42501%' OR v_err LIKE '%Acceso denegado%'), v_err);

        -- Solicitud de la empresa (rechazo, para no tocar el IVA aprobado aquí).
        PERFORM pg_temp.claims('u_' || v_rk);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM resolve_company_iva_change_request(pg_temp.k('creq_' || v_rk), 'rejected', 'Prueba 282');
            v_ok := true; v_err := NULL;
        EXCEPTION WHEN OTHERS THEN v_ok := false; v_err := SQLSTATE || ' ' || SQLERRM;
        END;
        RESET ROLE;
        PERFORM pg_temp.ok('282 ' || v_rk || CASE WHEN v_allowed THEN ' resuelve' ELSE ' no resuelve' END || ' la solicitud de IVA de empresa',
            v_ok = v_allowed AND (v_allowed OR v_err LIKE '42501%' OR v_err LIKE '%Acceso denegado%')
            AND (SELECT status FROM company_iva_change_requests WHERE id = pg_temp.k('creq_' || v_rk)) = CASE WHEN v_allowed THEN 'rejected' ELSE 'pending' END,
            v_err);

        -- Solicitud de Care (en revisión).
        PERFORM pg_temp.claims('u_' || v_rk);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM resolve_maintenance_iva_change_request(pg_temp.k('mreq_' || v_rk), 'in_review', NULL);
            v_ok := true; v_err := NULL;
        EXCEPTION WHEN OTHERS THEN v_ok := false; v_err := SQLSTATE || ' ' || SQLERRM;
        END;
        RESET ROLE;
        PERFORM pg_temp.ok('282 ' || v_rk || CASE WHEN v_allowed THEN ' resuelve' ELSE ' no resuelve' END || ' la solicitud de IVA de Care',
            v_ok = v_allowed AND (v_allowed OR v_err LIKE '42501%' OR v_err LIKE '%Acceso denegado%')
            AND (SELECT status FROM maintenance_iva_change_requests WHERE id = pg_temp.k('mreq_' || v_rk)) = CASE WHEN v_allowed THEN 'in_review' ELSE 'pending' END,
            v_err);
    END LOOP;
END $$;

-- Contabilidad aprueba de verdad: cambia el IVA aprobado de la empresa y el recomendado por Care.
DO $$
DECLARE v_c record;
BEGIN
    PERFORM pg_temp.fresh('approve');
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    PERFORM resolve_company_iva_change_request(pg_temp.k('creq_approve'), 'approved', NULL);
    PERFORM resolve_maintenance_iva_change_request(pg_temp.k('mreq_approve'), 'approved', NULL);
    RESET ROLE;
    SELECT iva_aprobado_aplicado, iva_aprobado_porcentaje, iva_aprobado_por, iva_recomendado_porcentaje, iva_recomendado_updated_by
    INTO v_c FROM companies WHERE id = pg_temp.k('company_a');
    PERFORM pg_temp.ok('282 Contabilidad aprueba: IVA aprobado 10 % firmado por ella',
        v_c.iva_aprobado_aplicado AND v_c.iva_aprobado_porcentaje = 10 AND v_c.iva_aprobado_por = pg_temp.k('u_accounting'),
        v_c::text);
    PERFORM pg_temp.ok('282 Contabilidad aprueba Care: IVA recomendado 10 %',
        v_c.iva_recomendado_porcentaje = 10 AND v_c.iva_recomendado_updated_by = pg_temp.k('u_accounting'), v_c::text);
END $$;

-- Lectura de las solicitudes de empresa por RLS: Contabilidad ahora sí; Comercial sigue; Soporte no.
DO $$
DECLARE v_rk text; v_n integer;
BEGIN
    FOREACH v_rk IN ARRAY ARRAY['accounting', 'commercial', 'direction', 'support', 'developer'] LOOP
        PERFORM pg_temp.claims('u_' || v_rk);
        SET LOCAL ROLE authenticated;
        SELECT count(*) INTO v_n FROM company_iva_change_requests WHERE reason LIKE 'Prueba 282 %';
        RESET ROLE;
        PERFORM pg_temp.ok('282 ' || v_rk || CASE WHEN v_rk IN ('accounting','commercial','direction') THEN ' lee' ELSE ' no lee' END
            || ' las solicitudes de IVA de empresa', v_n = CASE WHEN v_rk IN ('accounting','commercial','direction') THEN 3 ELSE 0 END, v_n::text);
    END LOOP;
END $$;

SELECT n, CASE WHEN ok THEN 'OK' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
