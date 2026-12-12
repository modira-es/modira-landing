-- Pruebas de las migraciones 268-280 (funciones por rol).
-- Sesiones simuladas de Dirección, Comercial, Contabilidad, Desarrollo, Soporte, RRHH y dos
-- clientes (empresa A y empresa D). Cada bloque comprueba lo que el rol puede hacer y lo que no.
-- Siempre dentro de una transacción con ROLLBACK (scripts/sql-tests.mjs de modira-e2e), con el
-- fixture _fixture_base_limpia.sql (empresas FX-A y FX-D, proyectos P1…L3, contrato Essential).
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
GRANT ALL ON ids TO authenticated, anon;
ALTER TABLE public.profiles DISABLE TRIGGER profiles_guard_activation_terms;

CREATE FUNCTION pg_temp.claims(p_key text, p_session text DEFAULT 's1') RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims',
        json_build_object('sub', (SELECT v FROM ids WHERE k = p_key), 'role', 'authenticated', 'aal', 'aal2',
                          'session_id', p_session)::text, true);
$$;
CREATE FUNCTION pg_temp.k(p_key text) RETURNS uuid LANGUAGE sql AS $$ SELECT v FROM ids WHERE k = p_key $$;
CREATE FUNCTION pg_temp.ok(p_name text, p_ok boolean, p_detail text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
    INSERT INTO r(name, ok, detail) VALUES (p_name, COALESCE(p_ok, false), p_detail);
$$;

-- ---------------------------------------------------------------------------
-- Preparación: trabajadores de cada rol y clientes de FX-A y FX-D.
-- ---------------------------------------------------------------------------
DO $$
DECLARE u record; v_id uuid;
BEGIN
    INSERT INTO ids VALUES ('company_a', 'f1f1f1f1-0000-4000-8000-00000000000a'), ('company_d', 'f1f1f1f1-0000-4000-8000-00000000000d'),
        ('p1', '787f3836-0e40-451b-a950-f63f479bde33'), ('p2', 'dc44c776-85c2-47a9-a083-8dfc09929752'),
        ('p4', 'dbb62e67-8aba-4bb6-b8b7-03860282106b');
    FOR u IN SELECT * FROM (VALUES
        ('direction', '28028028-aaaa-4aaa-8aaa-000000000001'::uuid),
        ('commercial', '28028028-aaaa-4aaa-8aaa-000000000002'::uuid),
        ('accounting', '28028028-aaaa-4aaa-8aaa-000000000003'::uuid),
        ('developer', '28028028-aaaa-4aaa-8aaa-000000000004'::uuid),
        ('support', '28028028-aaaa-4aaa-8aaa-000000000005'::uuid),
        ('human_resources', '28028028-aaaa-4aaa-8aaa-000000000006'::uuid)
    ) t(role_code, uid) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't280-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't280-' || u.role_code || '@example.invalid', 'user', 'active')
        ON CONFLICT (id) DO UPDATE SET status = 'active';
        INSERT INTO workers (auth_user_id, display_name, is_active) VALUES (u.uid, 'P280 ' || u.role_code, true) RETURNING id INTO v_id;
        INSERT INTO worker_role_assignments (worker_auth_user_id, role_id) SELECT u.uid, id FROM worker_roles WHERE code = u.role_code;
        INSERT INTO ids VALUES ('w_' || u.role_code, v_id), ('u_' || u.role_code, u.uid);
    END LOOP;
    FOR u IN SELECT * FROM (VALUES
        ('client_a', '28028028-cccc-4ccc-8ccc-00000000000a'::uuid, 'f1f1f1f1-0000-4000-8000-00000000000a'::uuid),
        ('client_d', '28028028-cccc-4ccc-8ccc-00000000000d'::uuid, 'f1f1f1f1-0000-4000-8000-00000000000d'::uuid)
    ) t(k, uid, company) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't280-' || u.k || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status, company_id)
        VALUES (u.uid, 'Cliente ' || u.k, 't280-' || u.k || '@example.invalid', 'user', 'active', u.company)
        ON CONFLICT (id) DO UPDATE SET status = 'active', company_id = u.company;
        INSERT INTO ids VALUES ('u_' || u.k, u.uid);
    END LOOP;
    EXECUTE 'ALTER TABLE public.profiles ENABLE TRIGGER profiles_guard_activation_terms';
END $$;

-- Ninguna función nueva es ejecutable por anon y todas fijan search_path.
DO $$
DECLARE v_bad text;
BEGIN
    SELECT string_agg(p.proname, ', ') INTO v_bad FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND p.proname IN ('get_activity_log_alerts','touch_worker_session','get_my_last_connection','get_project_milestone_billing',
          'set_milestone_billing_amount','list_billable_milestones','link_milestone_invoice','get_unbilled_milestones','get_sales_cycle',
          'set_monthly_target','list_monthly_targets','get_monthly_target_progress','get_cash_forecast','get_ai_monthly_cost',
          'set_ai_monthly_budget','list_company_iva_change_requests','get_hosting_sales_alerts','record_quotation_view',
          'get_quotation_views','get_quotation_view_status','marketing_get_lead_stages','get_lead_pipeline','assign_support_ticket',
          'list_support_assignees','list_support_companies','register_data_subject_request_by_worker','create_support_ticket_for_company','list_company_ticket_owners','log_ticket_work_time',
          'get_ticket_work_time','get_support_kpis','submit_support_ticket_feedback','get_support_satisfaction')
      AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR NOT p.prosecdef
           OR NOT EXISTS (SELECT 1 FROM unnest(p.proconfig) c WHERE c LIKE 'search_path=%'));
    PERFORM pg_temp.ok('RPC nuevas: sin anon, SECURITY DEFINER y search_path fijo', v_bad IS NULL, v_bad);
    SELECT string_agg(p.proname, ', ') INTO v_bad FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND p.proname IN ('quotation_first_accepted_at','monthly_target_actual','recurring_expense_occurrences','ai_month_cost_cents',
          'check_ai_monthly_budget','purge_expired_quotation_views','worker_can_handle_support','marketing_lead_has_sent_quotation')
      AND has_function_privilege('authenticated', p.oid, 'EXECUTE');
    PERFORM pg_temp.ok('funciones internas no ejecutables por authenticated', v_bad IS NULL, v_bad);
END $$;

-- ---------------------------------------------------------------------------
-- 268 · Gravedad en el registro de actividad
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_s text; v_n integer;
BEGIN
    INSERT INTO activity_log (action, resource_type, description) VALUES ('hosting.payment_failed', 'test', 'p268') RETURNING severity INTO v_s;
    PERFORM pg_temp.ok('268 un fallo se clasifica como error', v_s = 'error', v_s);
    INSERT INTO activity_log (action, resource_type, description) VALUES ('service.cancellation_requested', 'test', 'p268') RETURNING severity INTO v_s;
    PERFORM pg_temp.ok('268 una baja se clasifica como aviso', v_s = 'warning', v_s);
    INSERT INTO activity_log (action, resource_type, description) VALUES ('quotation.version_published', 'test', 'p268') RETURNING severity INTO v_s;
    PERFORM pg_temp.ok('268 lo demás queda como info', v_s = 'info', v_s);
    INSERT INTO activity_log (action, resource_type, description, severity) VALUES ('x.y', 'test', 'p268', 'warning') RETURNING severity INTO v_s;
    PERFORM pg_temp.ok('268 una gravedad explícita se respeta', v_s = 'warning', v_s);
    BEGIN
        INSERT INTO activity_log (action, resource_type, severity) VALUES ('x.y', 'test', 'critical');
        PERFORM pg_temp.ok('268 gravedad desconocida rechazada', false, 'aceptada');
    EXCEPTION WHEN check_violation THEN PERFORM pg_temp.ok('268 gravedad desconocida rechazada', true);
    END;

    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM get_activity_log_alerts(NULL, 50) WHERE description = 'p268';
    RESET ROLE;
    PERFORM pg_temp.ok('268 Desarrollo lee avisos y errores (sin los info)', v_n = 3, v_n::text);
    FOREACH v_s IN ARRAY ARRAY['u_commercial', 'u_client_a'] LOOP
        PERFORM pg_temp.claims(v_s);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM get_activity_log_alerts(NULL, 10);
            RESET ROLE; PERFORM pg_temp.ok('268 ' || v_s || ' no lee el registro', false, 'permitido');
        EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('268 ' || v_s || ' no lee el registro', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
        END;
    END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 269 · Última conexión
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_prev timestamptz; v_first timestamptz; v_row record;
BEGIN
    PERFORM pg_temp.claims('u_support', 'sesion-1');
    SET LOCAL ROLE authenticated;
    v_prev := touch_worker_session();
    RESET ROLE;
    PERFORM pg_temp.ok('269 primera conexión: sin anterior', v_prev IS NULL);
    UPDATE worker_connections SET last_seen_at = now() - interval '2 days' WHERE worker_id = pg_temp.k('w_support');
    SELECT last_seen_at INTO v_first FROM worker_connections WHERE worker_id = pg_temp.k('w_support');
    PERFORM pg_temp.claims('u_support', 'sesion-1');
    SET LOCAL ROLE authenticated;
    v_prev := touch_worker_session();
    RESET ROLE;
    PERFORM pg_temp.ok('269 misma sesión: no cambia', v_prev IS NULL AND (SELECT last_seen_at FROM worker_connections WHERE worker_id = pg_temp.k('w_support')) = v_first);
    PERFORM pg_temp.claims('u_support', 'sesion-2');
    SET LOCAL ROLE authenticated;
    v_prev := touch_worker_session();
    SELECT * INTO v_row FROM get_my_last_connection();
    RESET ROLE;
    PERFORM pg_temp.ok('269 sesión nueva: la anterior es la conexión previa', v_prev = v_first AND v_row.previous_seen_at = v_first, v_prev::text);
    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM touch_worker_session();
        RESET ROLE; PERFORM pg_temp.ok('269 un cliente no registra conexión de trabajador', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('269 un cliente no registra conexión de trabajador', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM 1 FROM worker_connections;
        RESET ROLE; PERFORM pg_temp.ok('269 la tabla no se lee directamente', false, 'permitido');
    EXCEPTION WHEN insufficient_privilege THEN RESET ROLE; PERFORM pg_temp.ok('269 la tabla no se lee directamente', true);
    END;
END $$;

-- ---------------------------------------------------------------------------
-- 270 · Hitos facturables
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_m uuid; v_m2 uuid; v_inv invoices; v_inv2 invoices; v_inv_p2 invoices; v_before invoices; v_after invoices; v_n integer; v_state text;
BEGIN
    INSERT INTO project_milestones (project_id, nombre, fecha_prevista, orden, estado, completed_at)
    VALUES (pg_temp.k('p1'), 'Hito facturable 280', now() + interval '10 days', 1, 'completado', now()) RETURNING id INTO v_m;
    INSERT INTO project_milestones (project_id, nombre, fecha_prevista, orden, estado)
    VALUES (pg_temp.k('p1'), 'Hito futuro 280', now() + interval '15 days', 2, 'pendiente') RETURNING id INTO v_m2;
    INSERT INTO ids VALUES ('m1', v_m), ('m2', v_m2);

    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    PERFORM set_milestone_billing_amount(v_m, 1210);
    PERFORM set_milestone_billing_amount(v_m2, 605);
    RESET ROLE;
    PERFORM pg_temp.ok('270 Desarrollo fija el importe del hito', (SELECT amount FROM project_milestone_billing WHERE milestone_id = v_m) = 1210);

    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM set_milestone_billing_amount(v_m, 1);
        RESET ROLE; PERFORM pg_temp.ok('270 Contabilidad no cambia importes de hitos', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('270 Contabilidad no cambia importes de hitos', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;

    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM 1 FROM project_milestone_billing;
        RESET ROLE; PERFORM pg_temp.ok('270 el cliente no ve importes de hitos', false, 'permitido');
    EXCEPTION WHEN insufficient_privilege THEN RESET ROLE; PERFORM pg_temp.ok('270 el cliente no ve importes de hitos', true);
    END;
    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM get_project_milestone_billing(pg_temp.k('p1'));
        RESET ROLE; PERFORM pg_temp.ok('270 el cliente no lee la facturación de hitos por RPC', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('270 el cliente no lee la facturación de hitos por RPC', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM get_project_milestone_billing(pg_temp.k('p1'));
        RESET ROLE; PERFORM pg_temp.ok('270 Soporte (solo lectura de hitos) no ve importes', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('270 Soporte (solo lectura de hitos) no ve importes', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;

    -- Borradores de factura (insertados directamente: el alta del CRM exige un presupuesto aceptado).
    SET LOCAL session_replication_role = replica;
    INSERT INTO invoices (user_id, company_id, project_id, numero_factura, monto, importe_a_pagar, estado, fecha_emision, fecha_vencimiento, descripcion)
    VALUES (pg_temp.k('u_client_a'), pg_temp.k('company_a'), pg_temp.k('p1'), 'BORR-280-1', 1210, 1210, 'borrador', now(), now() + interval '30 days', 'Hito 280')
    RETURNING * INTO v_inv;
    INSERT INTO invoices (user_id, company_id, project_id, numero_factura, monto, importe_a_pagar, estado, fecha_emision, fecha_vencimiento, descripcion)
    VALUES (pg_temp.k('u_client_a'), pg_temp.k('company_a'), pg_temp.k('p1'), 'BORR-280-2', 121, 121, 'borrador', now(), now() + interval '30 days', 'Otro borrador 280')
    RETURNING * INTO v_inv2;
    INSERT INTO invoices (user_id, company_id, project_id, numero_factura, monto, importe_a_pagar, estado, fecha_emision, fecha_vencimiento, descripcion)
    VALUES (pg_temp.k('u_client_a'), pg_temp.k('company_a'), pg_temp.k('p2'), 'BORR-280-3', 121, 121, 'borrador', now(), now() + interval '30 days', 'Borrador de P2')
    RETURNING * INTO v_inv_p2;
    SET LOCAL session_replication_role = origin;
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM list_billable_milestones(pg_temp.k('p1'));
    RESET ROLE;
    PERFORM pg_temp.ok('270 hitos facturables del proyecto', v_n = 2, v_n::text);
    SELECT * INTO v_before FROM invoices WHERE id = v_inv.id;

    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM link_milestone_invoice(v_m, v_inv_p2.id);
        RESET ROLE; PERFORM pg_temp.ok('270 no se enlaza con una factura de otro proyecto', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('270 no se enlaza con una factura de otro proyecto', SQLERRM LIKE '%mismo proyecto%', SQLERRM);
    END;
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    PERFORM link_milestone_invoice(v_m, v_inv.id);
    SELECT billing_state INTO v_state FROM list_billable_milestones(pg_temp.k('p1')) WHERE milestone_id = v_m;
    SELECT count(*) INTO v_n FROM get_unbilled_milestones() WHERE milestone_id = v_m AND draft_invoice_id = v_inv.id;
    RESET ROLE;
    PERFORM pg_temp.ok('270 enlace con un borrador', v_state = 'borrador', v_state);
    PERFORM pg_temp.ok('270 Contabilidad ve el hito completado con su borrador', v_n = 1, v_n::text);
    SELECT * INTO v_after FROM invoices WHERE id = v_inv.id;
    PERFORM pg_temp.ok('270 enlazar no modifica la factura', row(v_before.*)::text = row(v_after.*)::text);

    -- Se emite (simulado sin el flujo de emisión): el enlace queda congelado.
    SET LOCAL session_replication_role = replica;
    UPDATE invoices SET estado = 'pendiente' WHERE id = v_inv.id;
    SET LOCAL session_replication_role = origin;
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM link_milestone_invoice(v_m, v_inv2.id);
        RESET ROLE; PERFORM pg_temp.ok('270 emitida: el enlace no cambia', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('270 emitida: el enlace no cambia', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM link_milestone_invoice(v_m, NULL);
        RESET ROLE; PERFORM pg_temp.ok('270 emitida: el enlace no se quita', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('270 emitida: el enlace no se quita', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM set_milestone_billing_amount(v_m, 99);
        RESET ROLE; PERFORM pg_temp.ok('270 emitida: el importe no cambia', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('270 emitida: el importe no cambia', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM link_milestone_invoice(v_m2, v_inv.id);
        RESET ROLE; PERFORM pg_temp.ok('270 una factura emitida no se enlaza con otro hito', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('270 una factura emitida no se enlaza con otro hito', true, SQLERRM);
    END;
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM get_unbilled_milestones() WHERE milestone_id = v_m;
    RESET ROLE;
    PERFORM pg_temp.ok('270 facturado: sale de «sin facturar»', v_n = 0, v_n::text);

    -- Borrar un borrador enlazado libera el hito.
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    PERFORM link_milestone_invoice(v_m2, v_inv2.id);
    RESET ROLE;
    DELETE FROM invoices WHERE id = v_inv2.id;
    PERFORM pg_temp.ok('270 borrar el borrador libera el hito',
        (SELECT invoice_id IS NULL AND linked_at IS NULL FROM project_milestone_billing WHERE milestone_id = v_m2));
END $$;

-- ---------------------------------------------------------------------------
-- 271 · Ciclo de venta y 272 · Objetivos mensuales
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_q uuid; v_lead uuid; v_j jsonb; v_n integer; v_row record; v_metrics text;
BEGIN
    SET LOCAL session_replication_role = replica;
    INSERT INTO quotations (company_id, user_id, project_id, titulo, precio_base, iva_porcentaje, precio_total, estado, created_at)
    VALUES (pg_temp.k('company_a'), pg_temp.k('u_client_a'), pg_temp.k('p1'), 'Presupuesto aceptado 280', 2000, 21, 2420, 'Aceptado', now() - interval '20 days')
    RETURNING id INTO v_q;
    INSERT INTO quotation_acceptances (quotation_id, user_id, company_id, accepted_at, previous_state, quotation_version, quotation_snapshot,
        quotation_snapshot_hash, contract_terms_version, contract_terms_snapshot, contract_terms_hash)
    VALUES (v_q, pg_temp.k('u_client_a'), pg_temp.k('company_a'), now() - interval '1 hour', 'Pendiente', 1, '{}'::jsonb,
            repeat('a', 64), '3.3', 'x', repeat('b', 64));
    INSERT INTO marketing_leads (name, email, status, first_seen_at, last_seen_at, created_at)
    VALUES ('Lead 280', 'lead280@example.invalid', 'qualified', now() - interval '30 days', now(), now() - interval '30 days')
    RETURNING id INTO v_lead;
    INSERT INTO marketing_lead_quotations (lead_id, quotation_id) VALUES (v_lead, v_q);
    INSERT INTO payments (company_id, user_id, amount, currency, status, paid_at)
    VALUES (pg_temp.k('company_a'), pg_temp.k('u_client_a'), 50000, 'eur', 'succeeded', now());
    SET LOCAL session_replication_role = origin;
    INSERT INTO ids VALUES ('q_accepted', v_q), ('lead', v_lead);

    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    v_j := get_sales_cycle(NULL, NULL);
    SELECT count(*) INTO v_n FROM quotation_acceptance_dates WHERE quotation_id = v_q;
    RESET ROLE;
    PERFORM pg_temp.ok('271 ciclo de venta: aceptado con lead y días', (v_j ->> 'with_lead')::int >= 1
        AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_j -> 'items') i WHERE (i ->> 'quotation_id')::uuid = v_q AND (i ->> 'days')::numeric BETWEEN 29 AND 30.1),
        v_j ->> 'avg_days');
    PERFORM pg_temp.ok('271 la vista de fechas de aceptación respeta las RLS (Comercial la lee)', v_n = 1);
    PERFORM pg_temp.claims('u_client_d');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM quotation_acceptance_dates WHERE quotation_id = v_q;
    RESET ROLE;
    PERFORM pg_temp.ok('271 otro cliente no ve la fecha de aceptación', v_n = 0);
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM get_sales_cycle(NULL, NULL);
        RESET ROLE; PERFORM pg_temp.ok('271 Contabilidad (sin leads) no lee el ciclo', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('271 Contabilidad (sin leads) no lee el ciclo', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;

    -- 272
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM set_monthly_target(madrid_today(), 'collected', 1000, 'Prueba');
    PERFORM set_monthly_target(madrid_today(), 'accepted', 5000, NULL);
    SELECT string_agg(metric || '=' || actual || '/' || target, ' ' ORDER BY metric) INTO v_metrics FROM get_monthly_target_progress(NULL);
    RESET ROLE;
    PERFORM pg_temp.ok('272 Dirección fija y ve las dos métricas con el valor real',
        v_metrics LIKE '%accepted=%' AND v_metrics LIKE '%collected=%', v_metrics);
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    SELECT * INTO v_row FROM get_monthly_target_progress(NULL) WHERE metric = 'collected';
    RESET ROLE;
    PERFORM pg_temp.ok('272 cobrado real del mes incluye el pago de 500 €', v_row.actual >= 500 AND v_row.remaining = greatest(1000 - v_row.actual, 0), v_row.actual::text);
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    SELECT * INTO v_row FROM get_monthly_target_progress(NULL) WHERE metric = 'accepted';
    RESET ROLE;
    PERFORM pg_temp.ok('272 aceptado real del mes incluye el presupuesto de 2.420 €', v_row.actual >= 2420, v_row.actual::text);
    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    SELECT string_agg(metric, ',') INTO v_metrics FROM get_monthly_target_progress(NULL);
    RESET ROLE;
    PERFORM pg_temp.ok('272 Comercial solo ve el aceptado', v_metrics = 'accepted', v_metrics);
    FOREACH v_metrics IN ARRAY ARRAY['u_commercial', 'u_accounting'] LOOP
        PERFORM pg_temp.claims(v_metrics);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM set_monthly_target(madrid_today(), 'accepted', 1, NULL);
            RESET ROLE; PERFORM pg_temp.ok('272 ' || v_metrics || ' no fija objetivos', false, 'permitido');
        EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('272 ' || v_metrics || ' no fija objetivos', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
        END;
    END LOOP;
    FOREACH v_metrics IN ARRAY ARRAY['u_accounting', 'u_support', 'u_client_a'] LOOP
        PERFORM pg_temp.claims(v_metrics);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM get_monthly_target_progress(NULL);
            RESET ROLE; PERFORM pg_temp.ok('272 ' || v_metrics || ' no ve objetivos', false, 'permitido');
        EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('272 ' || v_metrics || ' no ve objetivos', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
        END;
    END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 273 · Caja prevista
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_j jsonb; v_t uuid; v_k text;
BEGIN
    SET LOCAL session_replication_role = replica;
    INSERT INTO recurring_expense_templates (description, expense_type, currency, frequency, start_date, day_of_month, subtotal, total_tax,
        total_withholding, total_amount, approval_status, lifecycle_status, created_by, updated_by)
    VALUES ('Alquiler 280', 'subscription', 'EUR', 'monthly', date_trunc('month', madrid_today())::date, 5, 100, 21, 0, 121, 'approved', 'active',
            pg_temp.k('u_accounting'), pg_temp.k('u_accounting'))
    RETURNING id INTO v_t;
    SET LOCAL session_replication_role = origin;

    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    v_j := get_cash_forecast(30);
    RESET ROLE;
    PERFORM pg_temp.ok('273 cobro: cuota de Care del contrato activo (149 €)',
        EXISTS (SELECT 1 FROM jsonb_array_elements(v_j -> 'inflows' -> 'items') i WHERE i ->> 'kind' = 'subscription_fee' AND (i ->> 'amount')::numeric = 149),
        v_j -> 'inflows' ->> 'total');
    PERFORM pg_temp.ok('273 cobro: hito futuro con importe sin facturar (605 €)',
        EXISTS (SELECT 1 FROM jsonb_array_elements(v_j -> 'inflows' -> 'items') i WHERE i ->> 'kind' = 'milestone' AND (i ->> 'amount')::numeric = 605));
    PERFORM pg_temp.ok('273 pago: gasto recurrente mensual (121 €)',
        EXISTS (SELECT 1 FROM jsonb_array_elements(v_j -> 'outflows' -> 'items') i WHERE i ->> 'kind' = 'recurring_expense' AND (i ->> 'amount')::numeric = 121));
    PERFORM pg_temp.ok('273 lo vencido va aparte (factura L1 de 2025)', (v_j -> 'overdue_receivables' ->> 'count')::int >= 1);
    PERFORM pg_temp.ok('273 dice lo que no incluye', jsonb_array_length(v_j -> 'excluded') >= 5);
    PERFORM pg_temp.ok('273 neto = cobros - pagos',
        (v_j ->> 'net')::numeric = (v_j -> 'inflows' ->> 'total')::numeric - (v_j -> 'outflows' ->> 'total')::numeric);
    FOREACH v_k IN ARRAY ARRAY['u_commercial', 'u_developer', 'u_client_a'] LOOP
        PERFORM pg_temp.claims(v_k);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM get_cash_forecast(30);
            RESET ROLE; PERFORM pg_temp.ok('273 ' || v_k || ' no ve la caja prevista', false, 'permitido');
        EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('273 ' || v_k || ' no ve la caja prevista', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
        END;
    END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 274 · Cuota mensual de Modira AI
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_j jsonb; v_n integer; v_before ai_quota_config; v_after ai_quota_config;
BEGIN
    SELECT * INTO v_before FROM ai_quota_config WHERE config_key = 'modira-ai';
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM set_ai_monthly_budget(1000);
        RESET ROLE; PERFORM pg_temp.ok('274 Desarrollo no fija el presupuesto mensual', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('274 Desarrollo no fija el presupuesto mensual', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM set_ai_monthly_budget(1000);
    RESET ROLE;
    SELECT * INTO v_after FROM ai_quota_config WHERE config_key = 'modira-ai';
    PERFORM pg_temp.ok('274 las cuotas actuales no cambian',
        v_after.budget_cents IS NOT DISTINCT FROM v_before.budget_cents AND v_after.user_request_limit = v_before.user_request_limit
        AND v_after.period_seconds = v_before.period_seconds AND v_after.monthly_budget_cents = 1000);
    INSERT INTO ai_usage_reservations (user_id, scope_key, estimated_input_tokens, estimated_output_tokens, estimated_cost_cents,
        actual_input_tokens, actual_output_tokens, actual_cost_cents, status, expires_at, finalized_at)
    VALUES (pg_temp.k('u_developer'), 'user:p280', 1, 1, 1, 1, 1, 850, 'consumed', now() + interval '1 hour', now());
    v_n := check_ai_monthly_budget();
    PERFORM pg_temp.ok('274 aviso al 80 %', v_n = 1 AND EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.k('u_direction') AND metadata ->> 'event' = 'ai_monthly_budget'), v_n::text);
    v_n := check_ai_monthly_budget();
    PERFORM pg_temp.ok('274 el aviso no se repite en el mes', v_n = 0, v_n::text);
    PERFORM pg_temp.ok('274 Desarrollo no recibe el aviso',
        NOT EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.k('u_developer') AND metadata ->> 'event' = 'ai_monthly_budget'));
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    v_j := get_ai_monthly_cost(NULL);
    RESET ROLE;
    PERFORM pg_temp.ok('274 Desarrollo ve el coste del mes frente a la cuota', (v_j ->> 'cost_cents')::numeric >= 850 AND (v_j ->> 'limits_service')::boolean = false, v_j::text);
    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM get_ai_monthly_cost(NULL);
        RESET ROLE; PERFORM pg_temp.ok('274 Comercial no ve el coste de IA', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('274 Comercial no ve el coste de IA', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
END $$;

-- ---------------------------------------------------------------------------
-- 275 · IVA para Contabilidad y 276 · Alertas de hosting para Comercial
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_n integer; v_k text; v_j jsonb;
BEGIN
    SET LOCAL session_replication_role = replica;
    INSERT INTO company_iva_change_requests (company_id, user_id, requested_iva_aplicado, requested_iva_porcentaje, reason)
    VALUES (pg_temp.k('company_a'), pg_temp.k('u_client_a'), false, 0, 'Exento (prueba 280)');
    SET LOCAL session_replication_role = origin;
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM list_company_iva_change_requests('pending', 100) WHERE reason = 'Exento (prueba 280)';
    RESET ROLE;
    PERFORM pg_temp.ok('275 Contabilidad lee las solicitudes de IVA de empresa', v_n = 1);
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM resolve_company_iva_change_request((SELECT id FROM company_iva_change_requests WHERE reason = 'Exento (prueba 280)'), 'approve', NULL);
        RESET ROLE; PERFORM pg_temp.ok('275 Contabilidad sigue sin aprobar (no cambia quién aprueba)', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('275 Contabilidad sigue sin aprobar (no cambia quién aprueba)', true, SQLERRM);
    END;
    FOREACH v_k IN ARRAY ARRAY['u_support', 'u_developer', 'u_client_a'] LOOP
        PERFORM pg_temp.claims(v_k);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM list_company_iva_change_requests(NULL, 10);
            RESET ROLE; PERFORM pg_temp.ok('275 ' || v_k || ' no lee solicitudes de IVA', false, 'permitido');
        EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('275 ' || v_k || ' no lee solicitudes de IVA', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
        END;
    END LOOP;

    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    v_j := get_hosting_sales_alerts();
    RESET ROLE;
    PERFORM pg_temp.ok('276 Comercial lee las alertas de hosting (sin datos de cobro)',
        jsonb_typeof(v_j -> 'alerts') = 'array' AND NOT (v_j ? 'queue') AND NOT (v_j ? 'plans') AND NOT (v_j ? 'capacities')
        AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_j -> 'alerts') a WHERE a ->> 'code' NOT IN ('above_plan', 'capacity')));
    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM get_hosting_overview();
        RESET ROLE; PERFORM pg_temp.ok('276 Comercial sigue sin el panel completo de hosting', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('276 Comercial sigue sin el panel completo de hosting', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
    FOREACH v_k IN ARRAY ARRAY['u_accounting', 'u_support', 'u_client_a'] LOOP
        PERFORM pg_temp.claims(v_k);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM get_hosting_sales_alerts();
            RESET ROLE; PERFORM pg_temp.ok('276 ' || v_k || ' no lee alertas de hosting', false, 'permitido');
        EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('276 ' || v_k || ' no lee alertas de hosting', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
        END;
    END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 277 · Apertura de presupuestos
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_q uuid; v_v uuid; v_first boolean; v_second boolean; v_n integer; v_row record; v_k text;
BEGIN
    SELECT id INTO v_q FROM quotations WHERE project_id = pg_temp.k('p2') AND titulo = 'FX Presupuesto P2';
    SET LOCAL session_replication_role = replica;
    INSERT INTO quotation_official_versions (quotation_id, version_major, version_minor, version_label, content_snapshot, document_path,
        document_sha256, is_current, published_at, client_notified_at, published_by)
    VALUES (v_q, 1, 1, 'V1.1', '{}'::jsonb, 'fx/q/v11.pdf', repeat('c', 64), true, now(), now(), pg_temp.k('u_commercial')) RETURNING id INTO v_v;
    SET LOCAL session_replication_role = origin;
    INSERT INTO ids VALUES ('q_p2', v_q), ('v_p2', v_v);

    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    v_first := record_quotation_view(v_q, v_v, 'detail');
    v_second := record_quotation_view(v_q, v_v, 'pdf');
    RESET ROLE;
    SELECT * INTO v_row FROM quotation_views WHERE quotation_id = v_q;
    PERFORM pg_temp.ok('277 primera apertura del cliente: fila nueva; la segunda suma', v_first AND NOT v_second AND v_row.view_count = 2 AND v_row.pdf_opened);
    SELECT count(*) INTO v_n FROM notifications WHERE metadata ->> 'event' = 'quotation_opened' AND metadata ->> 'quotation_id' = v_q::text;
    PERFORM pg_temp.ok('277 solo la primera apertura avisa (a quien edita presupuestos)', v_n >= 1
        AND v_n = (SELECT count(DISTINCT user_id) FROM notifications WHERE metadata ->> 'event' = 'quotation_opened' AND metadata ->> 'quotation_id' = v_q::text)
        AND EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.k('u_commercial') AND metadata ->> 'quotation_id' = v_q::text)
        AND NOT EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.k('u_support') AND metadata ->> 'quotation_id' = v_q::text), v_n::text);
    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    v_first := record_quotation_view(v_q, v_v, 'detail');
    SELECT * INTO v_row FROM get_quotation_views(ARRAY[v_q]);
    RESET ROLE;
    PERFORM pg_temp.ok('277 el personal no se registra', v_first = false AND (SELECT view_count FROM quotation_views WHERE quotation_id = v_q) = 2);
    PERFORM pg_temp.ok('277 la ficha del CRM ve «abierto» y la última apertura', v_row.opened AND v_row.current_version_opened AND v_row.last_viewed_at IS NOT NULL);
    PERFORM pg_temp.claims('u_client_d');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM record_quotation_view(v_q, v_v, 'detail');
        RESET ROLE; PERFORM pg_temp.ok('277 otro cliente no registra aperturas de un presupuesto ajeno', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('277 otro cliente no registra aperturas de un presupuesto ajeno', SQLERRM LIKE '%no encontrado%', SQLERRM);
    END;
    FOREACH v_k IN ARRAY ARRAY['u_support', 'u_developer', 'u_client_a'] LOOP
        PERFORM pg_temp.claims(v_k);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM get_quotation_views(ARRAY[v_q]);
            RESET ROLE; PERFORM pg_temp.ok('277 ' || v_k || ' no lee aperturas', false, 'permitido');
        EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('277 ' || v_k || ' no lee aperturas', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
        END;
    END LOOP;
    PERFORM pg_temp.ok('277 la información de privacidad 3.3 está en vigor', privacy_information_at_least('3.3') AND NOT privacy_information_at_least('9.0'));
    -- Oposición: una solicitud de oposición borra sus aperturas y no se vuelven a registrar.
    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    PERFORM submit_data_subject_request('objection', 'Me opongo al seguimiento de presupuestos (prueba 280)');
    v_first := record_quotation_view(v_q, v_v, 'detail');
    RESET ROLE;
    PERFORM pg_temp.ok('277 oposición: aperturas borradas y sin registrar más',
        v_first = false AND NOT EXISTS (SELECT 1 FROM quotation_views WHERE user_id = pg_temp.k('u_client_a')));
    DELETE FROM data_subject_requests WHERE user_id = pg_temp.k('u_client_a');
    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    PERFORM record_quotation_view(v_q, v_v, 'detail');
    RESET ROLE;
    -- Oposición recibida por correo: Dirección la registra; Comercial y el cliente no pueden.
    FOREACH v_k IN ARRAY ARRAY['u_commercial', 'u_support', 'u_client_a'] LOOP
        PERFORM pg_temp.claims(v_k);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM register_data_subject_request_by_worker('t280-client_a@example.invalid', 'objection', 'Por correo');
            RESET ROLE; PERFORM pg_temp.ok('277 ' || v_k || ' no registra solicitudes de derechos', false, 'permitido');
        EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('277 ' || v_k || ' no registra solicitudes de derechos', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
        END;
    END LOOP;
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM register_data_subject_request_by_worker('t280-commercial@example.invalid', 'objection', 'x');
        RESET ROLE; PERFORM pg_temp.ok('277 no se registra a nombre del personal', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('277 no se registra a nombre del personal', SQLERRM LIKE 'No hay ningún cliente%', SQLERRM);
    END;
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM register_data_subject_request_by_worker('T280-Client_A@example.invalid', 'objection', 'Oposición recibida por correo');
    RESET ROLE;
    PERFORM pg_temp.ok('277 oposición registrada por Dirección: aperturas borradas, a nombre del cliente y con quién la registró',
        NOT EXISTS (SELECT 1 FROM quotation_views WHERE user_id = pg_temp.k('u_client_a'))
        AND EXISTS (SELECT 1 FROM data_subject_requests WHERE user_id = pg_temp.k('u_client_a') AND request_type = 'objection'
                    AND handled_by = pg_temp.k('u_direction') AND status = 'received'));
    DELETE FROM data_subject_requests WHERE user_id = pg_temp.k('u_client_a');
    -- Supresión de la cuenta: se borran sus aperturas.
    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    PERFORM record_quotation_view(v_q, v_v, 'detail');
    RESET ROLE;
    UPDATE profiles SET erased_at = now() WHERE id = pg_temp.k('u_client_a');
    PERFORM pg_temp.ok('277 supresión de la cuenta: aperturas borradas', NOT EXISTS (SELECT 1 FROM quotation_views WHERE user_id = pg_temp.k('u_client_a')));
    UPDATE profiles SET erased_at = NULL WHERE id = pg_temp.k('u_client_a');
END $$;

-- ---------------------------------------------------------------------------
-- 278 · Embudo y canal
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_lead uuid; v_j jsonb; v_stage text; v_n integer;
BEGIN
    INSERT INTO marketing_leads (name, email, status) VALUES ('Lead embudo', 'emb280@example.invalid', 'contacted')
    RETURNING id INTO v_lead;
    INSERT INTO ids VALUES ('lead2', v_lead);
    INSERT INTO marketing_attribution_events (lead_id, event_name, event_at, source, medium) VALUES (v_lead, 'generate_lead', now() - interval '2 days', 'Google', 'CPC');
    INSERT INTO marketing_attribution_events (lead_id, event_name, event_at, source, medium) VALUES (v_lead, 'page_view', now() - interval '1 day', 'newsletter', 'email');
    PERFORM pg_temp.ok('278 canal del lead copiado del primer evento', (SELECT first_channel FROM marketing_leads WHERE id = v_lead) = 'google / cpc',
        (SELECT first_channel FROM marketing_leads WHERE id = v_lead));
    INSERT INTO marketing_attribution_events (lead_id, event_name, event_at, source, medium) VALUES (v_lead, 'page_view', now() - interval '5 days', 'linkedin', 'social');
    PERFORM pg_temp.ok('278 un evento anterior corrige el canal', (SELECT first_channel FROM marketing_leads WHERE id = v_lead) = 'linkedin / social');

    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    SELECT stage INTO v_stage FROM marketing_get_lead_stages(ARRAY[v_lead]);
    RESET ROLE;
    PERFORM pg_temp.ok('278 sin presupuesto enviado sigue en su estado', v_stage = 'contacted', v_stage);
    INSERT INTO marketing_lead_quotations (lead_id, quotation_id) VALUES (v_lead, pg_temp.k('q_p2'));
    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    SELECT stage INTO v_stage FROM marketing_get_lead_stages(ARRAY[v_lead]);
    PERFORM marketing_update_lead_status(v_lead, 'negotiation', NULL);
    RESET ROLE;
    PERFORM pg_temp.ok('278 con presupuesto enviado: «Propuesta» calculada', v_stage = 'proposal', v_stage);
    PERFORM pg_temp.ok('278 «Negociación» manual', (SELECT status FROM marketing_leads WHERE id = v_lead) = 'negotiation');
    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM marketing_update_lead_status(v_lead, 'lost', NULL);
        RESET ROLE; PERFORM pg_temp.ok('278 «Perdido» exige motivo', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('278 «Perdido» exige motivo', SQLERRM LIKE '%motivo%', SQLERRM);
    END;
    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    PERFORM marketing_update_lead_status(v_lead, 'lost', NULL, 'Precio');
    v_j := get_lead_pipeline(NULL, NULL);
    RESET ROLE;
    PERFORM pg_temp.ok('278 «Perdido» con motivo', (SELECT status = 'lost' AND lost_reason = 'Precio' AND lost_at IS NOT NULL FROM marketing_leads WHERE id = v_lead));
    PERFORM pg_temp.ok('278 el embudo tiene las 8 etapas y cuenta el perdido',
        jsonb_array_length(v_j -> 'stages') = 8
        AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_j -> 'stages') s WHERE s ->> 'stage' = 'lost' AND (s ->> 'count')::int >= 1));
    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    PERFORM marketing_update_lead_status(v_lead, 'contacted', NULL);
    RESET ROLE;
    PERFORM pg_temp.ok('278 salir de «Perdido» limpia el motivo', (SELECT lost_reason IS NULL AND lost_at IS NULL FROM marketing_leads WHERE id = v_lead));
    PERFORM pg_temp.claims('u_commercial');
    SET LOCAL ROLE authenticated;
    PERFORM marketing_update_lead_status(v_lead, 'qualified', 'notas');
    RESET ROLE;
    PERFORM pg_temp.ok('278 la firma de 3 parámetros sigue funcionando', (SELECT status = 'qualified' AND qualified_at IS NOT NULL FROM marketing_leads WHERE id = v_lead));
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    v_j := marketing_get_acquisition_funnel(NULL, NULL);
    RESET ROLE;
    PERFORM pg_temp.ok('278 el embudo de adquisición existente sigue funcionando (con «lost»)', (v_j -> 'totals') ? 'lost');
    BEGIN
        UPDATE marketing_leads SET status = 'won' WHERE id = v_lead;
        PERFORM pg_temp.ok('278 estados desconocidos siguen rechazados', false, 'aceptado');
    EXCEPTION WHEN check_violation THEN PERFORM pg_temp.ok('278 estados desconocidos siguen rechazados', true);
    END;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM get_lead_pipeline(NULL, NULL);
        RESET ROLE; PERFORM pg_temp.ok('278 Soporte no lee el embudo', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('278 Soporte no lee el embudo', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
END $$;

-- ---------------------------------------------------------------------------
-- 279 · Tickets
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_t support_tickets; v_t2 support_tickets; v_num bigint; v_n integer; v_j jsonb; v_cov uuid; v_cov_d uuid; v_e uuid; v_k text;
BEGIN
    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    v_t := create_support_ticket('Ticket 280', 'Descripción del ticket de prueba 280');
    RESET ROLE;
    INSERT INTO ids VALUES ('t1', v_t.id);
    PERFORM pg_temp.ok('279 un ticket del portal nace sin asignar ni respuesta', v_t.assigned_worker_id IS NULL AND v_t.first_response_at IS NULL);

    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    v_t := assign_support_ticket(v_t.id, pg_temp.k('w_support'));
    RESET ROLE;
    PERFORM pg_temp.ok('279 «Asignarme»', v_t.assigned_worker_id = pg_temp.k('w_support') AND v_t.assigned_at IS NOT NULL);
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    v_t := assign_support_ticket(v_t.id, pg_temp.k('w_direction'));
    RESET ROLE;
    PERFORM pg_temp.ok('279 Soporte asigna a otra persona (support.assign) y se le avisa', v_t.assigned_worker_id = pg_temp.k('w_direction')
        AND EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.k('u_direction') AND metadata ->> 'event' = 'support_ticket_assigned'));
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM assign_support_ticket(v_t.id, pg_temp.k('w_developer'));
        RESET ROLE; PERFORM pg_temp.ok('279 Desarrollo (solo lectura de soporte) no se asigna tickets', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('279 Desarrollo (solo lectura de soporte) no se asigna tickets', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM assign_support_ticket(v_t.id, pg_temp.k('w_commercial'));
        RESET ROLE; PERFORM pg_temp.ok('279 no se asigna a quien no atiende soporte', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('279 no se asigna a quien no atiende soporte', SQLERRM LIKE '%no puede atender%', SQLERRM);
    END;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    BEGIN
        UPDATE support_tickets SET assigned_worker_id = pg_temp.k('w_support') WHERE id = v_t.id;
        RESET ROLE; PERFORM pg_temp.ok('279 la asignación no se cambia por UPDATE directo', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('279 la asignación no se cambia por UPDATE directo', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    UPDATE support_tickets SET prioridad = 'alta' WHERE id = v_t.id;
    RESET ROLE;
    PERFORM pg_temp.ok('279 el UPDATE directo de siempre (prioridad) sigue funcionando', (SELECT prioridad FROM support_tickets WHERE id = v_t.id) = 'alta');

    -- Primera respuesta: no cuentan el cliente ni las notas internas.
    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    PERFORM add_client_support_ticket_comment(v_t.id, 'Más información del cliente');
    RESET ROLE;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    PERFORM add_support_ticket_comment(v_t.id, 'Nota interna', false);
    RESET ROLE;
    PERFORM pg_temp.ok('279 cliente y nota interna no son primera respuesta', (SELECT first_response_at IS NULL FROM support_tickets WHERE id = v_t.id));
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    PERFORM add_support_ticket_comment(v_t.id, 'Respuesta al cliente', true);
    RESET ROLE;
    PERFORM pg_temp.ok('279 la primera respuesta visible se registra', (SELECT first_response_at IS NOT NULL FROM support_tickets WHERE id = v_t.id));

    -- Alta por el personal.
    SELECT max(ticket_number) INTO v_num FROM support_tickets;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    v_t2 := create_support_ticket_for_company(pg_temp.k('company_a'), 'Abierto por soporte', 'El cliente llamó por teléfono por una incidencia', 'urgente', pg_temp.k('p1'), NULL);
    RESET ROLE;
    PERFORM pg_temp.ok('279 alta por el personal: misma numeración y dueño de la empresa',
        v_t2.ticket_number = v_num + 1 AND v_t2.user_id = pg_temp.k('u_client_a') AND v_t2.company_id = pg_temp.k('company_a') AND v_t2.prioridad = 'urgente');
    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM support_tickets WHERE id = v_t2.id;
    RESET ROLE;
    PERFORM pg_temp.ok('279 el cliente ve el ticket abierto por el personal y su aviso', v_n = 1
        AND EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.k('u_client_a') AND metadata ->> 'ticket_id' = v_t2.id::text));
    PERFORM pg_temp.claims('u_client_d');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM support_tickets WHERE id = v_t2.id;
    RESET ROLE;
    PERFORM pg_temp.ok('279 otro cliente no lo ve', v_n = 0);
    FOREACH v_k IN ARRAY ARRAY['u_developer', 'u_commercial', 'u_client_a'] LOOP
        PERFORM pg_temp.claims(v_k);
        SET LOCAL ROLE authenticated;
        BEGIN
            PERFORM create_support_ticket_for_company(pg_temp.k('company_a'), 'No', 'No debería poder abrirlo', 'normal', NULL, NULL);
            RESET ROLE; PERFORM pg_temp.ok('279 ' || v_k || ' no abre tickets en nombre de una empresa', false, 'permitido');
        EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('279 ' || v_k || ' no abre tickets en nombre de una empresa', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
        END;
    END LOOP;

    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM list_support_companies() WHERE company_id = pg_temp.k('company_a');
    RESET ROLE;
    PERFORM pg_temp.ok('279 Soporte lista las empresas donde abrir un ticket', v_n = 1);
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM list_support_companies();
        RESET ROLE; PERFORM pg_temp.ok('279 Desarrollo no lista empresas para abrir tickets', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('279 Desarrollo no lista empresas para abrir tickets', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
    -- Tiempo por ticket (cobertura de la empresa del ticket).
    SELECT id INTO v_cov FROM service_coverages WHERE company_id = pg_temp.k('company_a') LIMIT 1;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    v_e := log_ticket_work_time(v_t.id, v_cov, madrid_today(), 30, 'Atención del ticket 280', 'support', true);
    SELECT count(*) INTO v_n FROM get_ticket_work_time(v_t.id);
    RESET ROLE;
    PERFORM pg_temp.ok('279 tiempo imputado al ticket con las reglas de la cobertura',
        v_n = 1 AND (SELECT support_ticket_id = v_t.id AND coverage_id = v_cov AND counts_toward_allowance FROM work_time_entries WHERE id = v_e));
    INSERT INTO service_coverages (company_id, project_id, coverage_type, status, starts_on, ends_on, allowance_model, allowance_hours,
                                   allowance_interventions, allowance_period, title)
    SELECT pg_temp.k('company_d'), pg_temp.k('p4'), coverage_type, status, starts_on, ends_on, allowance_model, allowance_hours,
           allowance_interventions, allowance_period, 'Cobertura D 280'
    FROM service_coverages WHERE id = v_cov RETURNING id INTO v_cov_d;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM log_ticket_work_time(v_t.id, v_cov_d, madrid_today(), 10, 'No es de esta empresa', 'support', true);
        RESET ROLE; PERFORM pg_temp.ok('279 la cobertura debe ser de la empresa del ticket', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('279 la cobertura debe ser de la empresa del ticket', SQLERRM LIKE '%empresa del ticket%', SQLERRM);
    END;

    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    v_j := get_support_kpis(NULL, NULL);
    RESET ROLE;
    PERFORM pg_temp.ok('279 indicadores de Soporte', (v_j -> 'now' ->> 'urgent')::int >= 1 AND (v_j -> 'now' ->> 'unassigned')::int >= 1
        AND (v_j -> 'period' ->> 'first_response_avg_hours') IS NOT NULL, v_j::text);
    PERFORM pg_temp.claims('u_accounting');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM get_support_kpis(NULL, NULL);
        RESET ROLE; PERFORM pg_temp.ok('279 Contabilidad no lee indicadores de soporte', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('279 Contabilidad no lee indicadores de soporte', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
END $$;

-- ---------------------------------------------------------------------------
-- 280 · Satisfacción
-- ---------------------------------------------------------------------------
DO $$
DECLARE v_t uuid := pg_temp.k('t1'); v_n integer; v_j jsonb;
BEGIN
    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM submit_support_ticket_feedback(v_t, 5, 'Muy bien');
        RESET ROLE; PERFORM pg_temp.ok('280 no se valora un ticket abierto', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('280 no se valora un ticket abierto', SQLERRM LIKE '%cerrada%', SQLERRM);
    END;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    PERFORM close_support_ticket(v_t);
    RESET ROLE;
    PERFORM pg_temp.claims('u_client_d');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM submit_support_ticket_feedback(v_t, 1, 'Ajeno');
        RESET ROLE; PERFORM pg_temp.ok('280 otro cliente no valora un ticket ajeno', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('280 otro cliente no valora un ticket ajeno', SQLERRM LIKE '%no encontrada%', SQLERRM);
    END;
    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    PERFORM submit_support_ticket_feedback(v_t, 2, 'Tardó en responder');
    SELECT count(*) INTO v_n FROM support_ticket_feedback WHERE ticket_id = v_t;
    RESET ROLE;
    PERFORM pg_temp.ok('280 el cliente valora una vez y ve su valoración', v_n = 1);
    PERFORM pg_temp.ok('280 nota baja: aviso a quien atiende (asignado)',
        EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.k('u_direction') AND metadata ->> 'event' = 'support_feedback_low'));
    PERFORM pg_temp.claims('u_client_a');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM submit_support_ticket_feedback(v_t, 5, NULL);
        RESET ROLE; PERFORM pg_temp.ok('280 una sola valoración por ticket', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('280 una sola valoración por ticket', SQLERRM LIKE '%ya tiene%', SQLERRM);
    END;
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    v_j := get_support_satisfaction(NULL, NULL);
    RESET ROLE;
    PERFORM pg_temp.ok('280 Soporte ve la media del periodo', (v_j ->> 'count')::int >= 1 AND (v_j ->> 'average') IS NOT NULL);
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM support_ticket_feedback;
    RESET ROLE;
    PERFORM pg_temp.ok('280 Desarrollo (support.read) no ve valoraciones', v_n = 0);
    PERFORM pg_temp.claims('u_client_d');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM support_ticket_feedback;
    RESET ROLE;
    PERFORM pg_temp.ok('280 otro cliente no ve valoraciones ajenas', v_n = 0);
    PERFORM pg_temp.claims('u_human_resources');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM get_support_satisfaction(NULL, NULL);
        RESET ROLE; PERFORM pg_temp.ok('280 RRHH no lee la satisfacción', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('280 RRHH no lee la satisfacción', (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
    END;
    UPDATE profiles SET erased_at = now() WHERE id = pg_temp.k('u_client_a');
    PERFORM pg_temp.ok('280 supresión: comentario borrado, nota sin usuario',
        (SELECT comment IS NULL AND user_id IS NULL AND rating = 2 FROM support_ticket_feedback WHERE ticket_id = v_t));
END $$;

-- RRHH: ninguna de las lecturas nuevas de otros roles.
DO $$
DECLARE v_fn text;
BEGIN
    PERFORM pg_temp.claims('u_human_resources');
    FOREACH v_fn IN ARRAY ARRAY['get_cash_forecast(30)', 'get_monthly_target_progress(NULL)', 'get_hosting_sales_alerts()',
        'get_lead_pipeline(NULL, NULL)', 'get_support_kpis(NULL, NULL)', 'get_unbilled_milestones()', 'get_ai_monthly_cost(NULL)'] LOOP
        SET LOCAL ROLE authenticated;
        BEGIN
            EXECUTE 'SELECT ' || v_fn;
            RESET ROLE; PERFORM pg_temp.ok('RRHH no lee ' || v_fn, false, 'permitido');
        EXCEPTION WHEN OTHERS THEN RESET ROLE; PERFORM pg_temp.ok('RRHH no lee ' || v_fn, (SQLSTATE = '42501' OR SQLERRM LIKE 'Acceso denegado%'), SQLERRM);
        END;
    END LOOP;
END $$;

SELECT n, CASE WHEN ok THEN 'OK' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
