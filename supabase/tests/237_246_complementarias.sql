-- Pruebas complementarias de las migraciones sin archivo propio: 237/238 (garantía de
-- activación solo con automatizaciones confirmadas), 239 (columnas del ciclo de vida en
-- get_worker_projects), 244 (importes con coma decimal), 245 (series H/HR) y 246 (aviso
-- de impago con el nombre de la empresa). 236_project_lifecycle.sql ya prueba la
-- activación con garantía de 90 días (237).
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
        ('direction', '24624624-aaaa-4aaa-8aaa-000000000001'::uuid, true,  NULL::uuid),
        ('support',   '24624624-aaaa-4aaa-8aaa-000000000002'::uuid, true,  NULL),
        ('client_a',  '24624624-aaaa-4aaa-8aaa-000000000003'::uuid, false, pg_temp.id('c1'))
    ) t(role_code, uid, is_worker, company) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't246-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status, company_id)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't246-' || u.role_code || '@example.invalid', 'user', 'active', u.company)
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
-- 237/238. Cobertura del proyecto: solo automatizaciones de cliente confirmadas.
-- -----------------------------------------------------------------------------
DO $$
DECLARE v_cov uuid; v_conf uuid; v_prop uuid;
BEGIN
    INSERT INTO service_coverages (coverage_type, origin, company_id, project_id, title, starts_on, ends_on, status)
    VALUES ('warranty', 'manual', pg_temp.id('c1'), pg_temp.id('p1'), 'Garantía t238', CURRENT_DATE, CURRENT_DATE + 89, 'active')
    RETURNING id INTO v_cov;
    INSERT INTO service_coverage_items (coverage_id, item_type, project_id, origin) VALUES (v_cov, 'project', pg_temp.id('p1'), 'manual');

    INSERT INTO automations (nombre, estado, scope, company_id, project_id, provider_code, client_visible, client_assignment_confirmed_at)
    VALUES ('t238 Confirmada', 'activo', 'client', pg_temp.id('c1'), pg_temp.id('p1'), 'custom', true, now()) RETURNING id INTO v_conf;
    INSERT INTO automations (nombre, estado, scope, company_id, project_id, provider_code, client_visible)
    VALUES ('t238 Propuesta', 'activo', 'client', pg_temp.id('c1'), pg_temp.id('p1'), 'custom', true) RETURNING id INTO v_prop;

    PERFORM pg_temp.t('238: la automatización confirmada del proyecto queda cubierta',
        EXISTS (SELECT 1 FROM service_coverage_items WHERE coverage_id = v_cov AND automation_id = v_conf));
    PERFORM pg_temp.t('238: una propuesta sin confirmar no queda cubierta',
        NOT EXISTS (SELECT 1 FROM service_coverage_items WHERE coverage_id = v_cov AND automation_id = v_prop));
    UPDATE automations SET client_assignment_confirmed_at = now() WHERE id = v_prop;
    PERFORM pg_temp.t('238: al confirmarla se recalcula la cobertura y entra',
        EXISTS (SELECT 1 FROM service_coverage_items WHERE coverage_id = v_cov AND automation_id = v_prop));
    PERFORM pg_temp.t('238: la garantía de activación lleva status_reason «Activación del servicio del proyecto»',
        (SELECT prosrc FROM pg_proc WHERE oid = 'public.activate_project_service(uuid,text,text)'::regprocedure) LIKE '%Activación del servicio del proyecto%');
END $$;

-- -----------------------------------------------------------------------------
-- 239. get_worker_projects devuelve tipo de cierre, modalidad y forma de aprobación.
-- -----------------------------------------------------------------------------
DO $$ DECLARE v text; BEGIN
    v := pg_temp.as_user('u_direction', format(
        'SELECT estado || ''|'' || COALESCE(closure_type, ''-'') || ''|'' || COALESCE(hosting_tier, ''-'') || ''|'' || COALESCE(approval_method, ''-'') FROM get_worker_projects() WHERE id = %L',
        'c0354e58-991a-4aa8-b1cc-cee404c36060'));
    PERFORM pg_temp.t('239: el CRM recibe closure_type, hosting_tier y approval_method', v = 'ok:Completado|-|-|-', v);
    v := pg_temp.as_user('u_client_a', 'SELECT count(*)::text FROM get_worker_projects()');
    PERFORM pg_temp.t('239: un cliente no usa get_worker_projects', v LIKE 'err:%Acceso denegado%', v);
END $$;

-- -----------------------------------------------------------------------------
-- 244. Importes con coma decimal, sin depender de lc_numeric.
-- -----------------------------------------------------------------------------
DO $$ BEGIN
    PERFORM pg_temp.t('244: es_money(24.9) = 24,90', public.es_money(24.9) = '24,90', public.es_money(24.9));
    PERFORM pg_temp.t('244: es_money(1234.5) = 1234,50', public.es_money(1234.5) = '1234,50', public.es_money(1234.5));
    PERFORM pg_temp.t('244: es_money(NULL) = 0,00', public.es_money(NULL) = '0,00', public.es_money(NULL));
    PERFORM pg_temp.t('244: redondeo a 2 decimales', public.es_money(34.899) = '34,90', public.es_money(34.899));
    PERFORM pg_temp.t('244: el aviso de cambio de modalidad ya no usa to_char con D',
        (SELECT prosrc FROM pg_proc WHERE oid = 'public.notify_hosting_tier_change'::regproc) NOT LIKE '%D00%'
        AND (SELECT prosrc FROM pg_proc WHERE oid = 'public.notify_hosting_tier_change'::regproc) LIKE '%es_money%');
    PERFORM pg_temp.t('244: anon no ejecuta es_money', NOT has_function_privilege('anon', 'public.es_money(numeric)', 'EXECUTE'));
END $$;

-- -----------------------------------------------------------------------------
-- 245. Series de hosting en el contador de numeración.
-- -----------------------------------------------------------------------------
DO $$ DECLARE v text; BEGIN
    PERFORM pg_temp.t('245: invoice_series_for(hosting) = H / HR',
        public.invoice_series_for('hosting', false) = 'H' AND public.invoice_series_for('hosting', true) = 'HR');
    BEGIN
        INSERT INTO invoice_number_series (series, fiscal_year, last_number) VALUES ('H', 2099, 0), ('HR', 2099, 0);
        v := 'ok';
    EXCEPTION WHEN OTHERS THEN v := SQLERRM; END;
    PERFORM pg_temp.t('245: el contador admite H y HR', v = 'ok', v);
    BEGIN
        INSERT INTO invoice_number_series (series, fiscal_year, last_number) VALUES ('X', 2099, 0);
        v := 'permitido';
    EXCEPTION WHEN check_violation THEN v := 'ok'; END;
    PERFORM pg_temp.t('245: una serie desconocida sigue rechazada', v = 'ok', v);
    PERFORM pg_temp.t('245: las series anteriores siguen admitidas',
        (SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname = 'invoice_number_series_series_check') ~ '''F''.*''FR''.*''M''.*''MR''');
END $$;

-- -----------------------------------------------------------------------------
-- 246. Aviso de impago de hosting a Dirección con el nombre de la empresa.
-- -----------------------------------------------------------------------------
DO $$
DECLARE v_mc uuid := gen_random_uuid(); v_n int; v_name text;
BEGIN
    SELECT company_name INTO v_name FROM companies WHERE id = pg_temp.id('c1');
    SET LOCAL session_replication_role = replica;
    INSERT INTO maintenance_contracts (id, user_id, company_id, plan_id, nombre_plan, precio, periodicidad, estado, fecha_inicio,
                                       current_period_start, current_period_end, contract_kind, stripe_subscription_id)
    SELECT v_mc, pg_temp.id('u_client_a'), pg_temp.id('c1'), id, 'Hosting Básico', 24.90, 'mensual', 'activo', CURRENT_DATE - 5,
           CURRENT_DATE - 5, CURRENT_DATE + 25, 'hosting', 'sub_t246'
    FROM maintenance_plans WHERE code = 'hosting_basic';
    SET LOCAL session_replication_role = origin;

    v_n := public.hosting_register_payment_failure('sub_t246', 'in_t246_1', 'card_declined');
    PERFORM pg_temp.t('246: primer impago cuenta 1', v_n = 1, v_n::text);
    PERFORM pg_temp.t('246: Dirección recibe el aviso con el nombre de la empresa',
        EXISTS (SELECT 1 FROM notifications n WHERE n.user_id = pg_temp.id('u_direction')
                AND n.metadata ->> 'kind' = 'hosting_payment_failed' AND n.mensaje LIKE '%«' || v_name || '»%'),
        (SELECT string_agg(mensaje, ' / ') FROM notifications WHERE user_id = pg_temp.id('u_direction')));
    PERFORM pg_temp.t('246: el aviso ya no dice «Una empresa tiene»',
        NOT EXISTS (SELECT 1 FROM notifications WHERE metadata ->> 'kind' = 'hosting_payment_failed' AND mensaje LIKE 'Una empresa tiene%'));
    PERFORM pg_temp.t('246: soporte no recibe el aviso de Dirección',
        NOT EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.id('u_support') AND metadata ->> 'kind' = 'hosting_payment_failed'));
    PERFORM pg_temp.t('246: el cliente recibe su aviso, sin datos de otra empresa',
        EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.id('u_client_a') AND metadata ->> 'kind' = 'hosting_payment_failed'
                AND mensaje NOT LIKE '%«%'));
    v_n := public.hosting_register_payment_failure('sub_t246', 'in_t246_1', 'card_declined');
    PERFORM pg_temp.t('246: el mismo evento repetido no cuenta dos veces', v_n = 1, v_n::text);
    PERFORM pg_temp.t('246: nada se pausa', (SELECT estado = 'activo' FROM maintenance_contracts WHERE id = v_mc));
END $$;

SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
