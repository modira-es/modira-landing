-- Pruebas de integración de las migraciones 215 y 216.
-- Se ejecutan SIEMPRE dentro de una transacción con ROLLBACK
-- (security-audit/tests/dryrun.mjs o el runner equivalente).
-- Usuarios ficticios creados en la propia transacción (@example.invalid):
-- no se suplanta a ningún usuario real ni queda ningún cambio.
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
GRANT ALL ON ids TO authenticated;
-- Solo para crear los perfiles ficticios ya activos (se revierte con la transacción).
ALTER TABLE public.profiles DISABLE TRIGGER profiles_guard_activation_terms;

DO $$
DECLARE
    v_company_a uuid; v_company_b uuid; v_project_a uuid; v_code_a text;
    u record;
    v_conn uuid; v_tok jsonb; v_res jsonb; v_cnt int; v_txt text; v_id uuid; v_id2 uuid;
    v_wf_int uuid; v_wf_cli uuid; v_wf_unc uuid; v_inc uuid; v_cov uuid; v_task uuid;
    v_batch jsonb;
BEGIN
    -- ---------- datos base reales (solo lectura) ----------
    SELECT p.company_id, p.id INTO v_company_a, v_project_a FROM projects p WHERE p.company_id IS NOT NULL ORDER BY p.created_at LIMIT 1;
    SELECT company_code INTO v_code_a FROM companies WHERE id = v_company_a;
    SELECT id INTO v_company_b FROM companies WHERE id <> v_company_a AND is_active ORDER BY created_at LIMIT 1;
    INSERT INTO ids VALUES ('company_a', v_company_a), ('company_b', v_company_b), ('project_a', v_project_a);

    -- ---------- usuarios ficticios ----------
    FOR u IN SELECT * FROM (VALUES
        ('direction', '11111111-aaaa-4aaa-8aaa-000000000001'::uuid, true),
        ('developer', '11111111-aaaa-4aaa-8aaa-000000000002'::uuid, true),
        ('commercial', '11111111-aaaa-4aaa-8aaa-000000000003'::uuid, true),
        ('support', '11111111-aaaa-4aaa-8aaa-000000000004'::uuid, true),
        ('accounting', '11111111-aaaa-4aaa-8aaa-000000000005'::uuid, true),
        ('client_a', '11111111-aaaa-4aaa-8aaa-000000000006'::uuid, false),
        ('client_b', '11111111-aaaa-4aaa-8aaa-000000000007'::uuid, false)
    ) t(role_code, uid, is_worker) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data) VALUES (u.uid, u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status, company_id)
        VALUES (u.uid, 'Prueba ' || u.role_code, u.role_code || '@example.invalid', 'user', 'active',
                CASE u.role_code WHEN 'client_a' THEN v_company_a WHEN 'client_b' THEN v_company_b END)
        ON CONFLICT (id) DO UPDATE SET status = 'active', company_id = EXCLUDED.company_id;
        IF u.is_worker THEN
            INSERT INTO workers (auth_user_id, display_name, is_active) VALUES (u.uid, 'Prueba ' || u.role_code, true) RETURNING id INTO v_id;
            INSERT INTO worker_role_assignments (worker_auth_user_id, role_id) SELECT u.uid, id FROM worker_roles WHERE code = u.role_code;
            INSERT INTO ids VALUES ('w_' || u.role_code, v_id);
        END IF;
        INSERT INTO ids VALUES ('u_' || u.role_code, u.uid);
    END LOOP;

    EXECUTE 'ALTER TABLE public.profiles ENABLE TRIGGER profiles_guard_activation_terms';

    -- ---------- conexión (como Dirección) ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT v FROM ids WHERE k='u_direction'), 'role', 'authenticated', 'aal', 'aal2')::text, true);
    SET LOCAL ROLE authenticated;
    v_tok := create_automation_connection('n8n', 'n8n de prueba', 'local', 'http://localhost:5678', 300);
    RESET ROLE;
    v_conn := (v_tok ->> 'connection_id')::uuid;
    INSERT INTO ids VALUES ('conn', v_conn);
    INSERT INTO r(name, ok, detail) VALUES ('conexión creada y token devuelto una vez', v_tok ->> 'token' LIKE v_conn::text || '.%', NULL);
    INSERT INTO r(name, ok, detail) VALUES ('el token en claro no se guarda',
        NOT EXISTS (SELECT 1 FROM automation_connection_secrets WHERE token_hash = split_part(v_tok ->> 'token', '.', 2)), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('autenticación del agente con token correcto',
        automation_agent_authenticate(v_conn, encode(extensions.digest(split_part(v_tok ->> 'token', '.', 2), 'sha256'), 'hex')) IS NOT NULL, NULL);
    INSERT INTO r(name, ok, detail) VALUES ('autenticación del agente con token incorrecto',
        automation_agent_authenticate(v_conn, encode(extensions.digest('otro', 'sha256'), 'hex')) IS NULL, NULL);

    -- ---------- ingesta (service_role) ----------
    v_batch := jsonb_build_object(
        'batch_id', '22222222-bbbb-4bbb-8bbb-000000000001', 'kind', 'full', 'trigger', 'initial', 'agent_version', 'test',
        'cursor', jsonb_build_object('last_execution_id', '103'),
        'workflows', jsonb_build_array(
            jsonb_build_object('external_id', 'wf-int', 'name', 'Interna: informe semanal', 'active', true, 'tags', jsonb_build_array('modira-interna'),
                               'updated_at', '2026-12-01T10:00:00Z', 'trigger_types', jsonb_build_array('schedule'), 'node_count', 4),
            jsonb_build_object('external_id', 'wf-cli', 'name', 'Cliente: sincronizar pedidos', 'active', true,
                               'tags', jsonb_build_array('cliente-' || lower(substr(v_code_a, 1, 12))), 'updated_at', '2026-12-01T10:00:00Z'),
            jsonb_build_object('external_id', 'wf-unc', 'name', 'Sin clasificar', 'active', false, 'updated_at', '2026-12-01T10:00:00Z')
        ),
        'present_workflow_ids', jsonb_build_array('wf-int', 'wf-cli', 'wf-unc'),
        'executions', jsonb_build_array(
            jsonb_build_object('external_id', '101', 'workflow_external_id', 'wf-int', 'status', 'success', 'mode', 'trigger',
                               'started_at', now() - interval '3 hours', 'stopped_at', now() - interval '3 hours' + interval '2 seconds', 'finished', true),
            jsonb_build_object('external_id', '102', 'workflow_external_id', 'wf-cli', 'status', 'error', 'mode', 'trigger',
                               'started_at', now() - interval '2 hours', 'stopped_at', now() - interval '2 hours' + interval '1 second', 'finished', false,
                               'error', jsonb_build_object('message', 'HTTP 500 en la API del cliente', 'node', 'HTTP Request')),
            jsonb_build_object('external_id', '103', 'workflow_external_id', 'wf-desconocido', 'status', 'success')
        ));
    v_res := automation_ingest(v_conn, v_batch);
    INSERT INTO r(name, ok, detail) VALUES ('ingesta inicial', v_res ->> 'status' = 'partial', v_res::text);
    SELECT id INTO v_wf_int FROM automations WHERE connection_id = v_conn AND external_id = 'wf-int';
    SELECT id INTO v_wf_cli FROM automations WHERE connection_id = v_conn AND external_id = 'wf-cli';
    SELECT id INTO v_wf_unc FROM automations WHERE connection_id = v_conn AND external_id = 'wf-unc';
    INSERT INTO ids VALUES ('wf_int', v_wf_int), ('wf_cli', v_wf_cli), ('wf_unc', v_wf_unc);
    INSERT INTO r(name, ok, detail) VALUES ('etiqueta modira-interna → interna sin empresa',
        (SELECT scope = 'internal' AND company_id IS NULL FROM automations WHERE id = v_wf_int), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('etiqueta cliente-<código> → cliente correcto',
        (SELECT scope = 'client' AND company_id = v_company_a FROM automations WHERE id = v_wf_cli), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('sin etiqueta → pendiente de clasificar',
        (SELECT scope = 'unclassified' FROM automations WHERE id = v_wf_unc), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('ejecución de workflow desconocido se registra como error del lote, no rompe el lote',
        (SELECT jsonb_array_length(item_errors) = 1 FROM automation_sync_runs WHERE connection_id = v_conn AND batch_id = '22222222-bbbb-4bbb-8bbb-000000000001'), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('fallo abre incidencia y salud failing',
        (SELECT count(*) = 1 FROM automation_incidents WHERE automation_id = v_wf_cli AND status = 'open')
        AND (SELECT health_status = 'failing' FROM automations WHERE id = v_wf_cli), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('ejecución heredó la empresa del cliente',
        (SELECT company_id = v_company_a FROM automation_runs WHERE connection_id = v_conn AND external_id = '102'), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('notificación a trabajadores con automations.update',
        EXISTS (SELECT 1 FROM notifications WHERE tipo = 'automation' AND metadata ->> 'automation_id' = v_wf_cli::text), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('cursor del agente guardado',
        (SELECT sync_cursor ->> 'last_execution_id' = '103' FROM automation_connections WHERE id = v_conn), NULL);

    -- Reintento del mismo lote: no duplica.
    v_res := automation_ingest(v_conn, v_batch);
    INSERT INTO r(name, ok, detail) VALUES ('reintento del mismo lote → duplicate sin efectos', v_res ->> 'status' = 'duplicate', v_res::text);
    INSERT INTO r(name, ok, detail) VALUES ('sin duplicados de automatizaciones ni ejecuciones',
        (SELECT count(*) = 3 FROM automations WHERE connection_id = v_conn) AND (SELECT count(*) = 2 FROM automation_runs WHERE connection_id = v_conn), NULL);

    -- Nuevo lote incremental: la misma ejecución reenviada + otro fallo + recuperación.
    v_res := automation_ingest(v_conn, jsonb_build_object('batch_id', '22222222-bbbb-4bbb-8bbb-000000000002', 'kind', 'incremental',
        'workflows', '[]'::jsonb,
        'executions', jsonb_build_array(
            jsonb_build_object('external_id', '102', 'workflow_external_id', 'wf-cli', 'status', 'error', 'started_at', now() - interval '2 hours',
                               'error', jsonb_build_object('message', 'HTTP 500 en la API del cliente')),
            jsonb_build_object('external_id', '104', 'workflow_external_id', 'wf-cli', 'status', 'crashed', 'started_at', now() - interval '1 hour'),
            jsonb_build_object('external_id', '105', 'workflow_external_id', 'wf-cli', 'status', 'success', 'started_at', now() - interval '10 minutes',
                               'stopped_at', now() - interval '9 minutes'))));
    INSERT INTO r(name, ok, detail) VALUES ('fallos posteriores se acumulan en la misma incidencia (sin duplicar)',
        (SELECT count(*) = 1 AND max(failure_count) = 2 FROM automation_incidents WHERE automation_id = v_wf_cli), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('recuperación anotada, incidencia sigue abierta, salud warning',
        (SELECT recovered_at IS NOT NULL AND status = 'open' FROM automation_incidents WHERE automation_id = v_wf_cli)
        AND (SELECT health_status = 'warning' FROM automations WHERE id = v_wf_cli), NULL);
    SELECT id INTO v_inc FROM automation_incidents WHERE automation_id = v_wf_cli;
    INSERT INTO ids VALUES ('inc', v_inc);

    -- Sincronización completa sin wf-unc → ausente.
    PERFORM automation_ingest(v_conn, jsonb_build_object('batch_id', '22222222-bbbb-4bbb-8bbb-000000000003', 'kind', 'full',
        'workflows', jsonb_build_array(jsonb_build_object('external_id', 'wf-int', 'name', 'Interna: informe semanal (v2)', 'active', true,
                                                          'tags', jsonb_build_array('modira-interna'), 'updated_at', '2026-12-02T10:00:00Z')),
        'present_workflow_ids', jsonb_build_array('wf-int', 'wf-cli')));
    INSERT INTO r(name, ok, detail) VALUES ('workflow ausente en sincronización completa → missing + inactive',
        (SELECT external_missing_since IS NOT NULL AND health_status = 'inactive' FROM automations WHERE id = v_wf_unc), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('renombrado detectado en el historial',
        EXISTS (SELECT 1 FROM automation_events WHERE automation_id = v_wf_int AND event_type = 'renamed'), NULL);

    -- Conexión desactivada → el agente queda bloqueado.
    UPDATE automation_connections SET status = 'disabled' WHERE id = v_conn;
    INSERT INTO r(name, ok, detail) VALUES ('conexión desactivada rechaza al agente',
        automation_agent_authenticate(v_conn, encode(extensions.digest(split_part(v_tok ->> 'token', '.', 2), 'sha256'), 'hex')) IS NULL, NULL);
    UPDATE automation_connections SET status = 'active' WHERE id = v_conn;
END $$;

-- ===================== Permisos y aislamiento =====================
DO $$
DECLARE
    v_cnt int; v_res jsonb; v_id uuid; v_txt text;
    v_company_a uuid := (SELECT v FROM ids WHERE k = 'company_a');
    v_company_b uuid := (SELECT v FROM ids WHERE k = 'company_b');
    v_project_a uuid := (SELECT v FROM ids WHERE k = 'project_a');
    v_wf_cli uuid := (SELECT v FROM ids WHERE k = 'wf_cli');
    v_wf_unc uuid := (SELECT v FROM ids WHERE k = 'wf_unc');
    v_wf_int uuid := (SELECT v FROM ids WHERE k = 'wf_int');
    v_inc uuid := (SELECT v FROM ids WHERE k = 'inc');
    v_conn uuid := (SELECT v FROM ids WHERE k = 'conn');
    v_cov uuid; v_task uuid; v_entry uuid;
BEGIN
    -- ---- Comercial: sin automations.read ----
    PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT v FROM ids WHERE k='u_commercial'), 'role', 'authenticated', 'aal', 'aal2')::text, true);
    SET LOCAL ROLE authenticated;
    BEGIN PERFORM get_automations_registry(); INSERT INTO r(name, ok, detail) VALUES ('comercial NO lee el registro de automatizaciones', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('comercial NO lee el registro de automatizaciones', true, left(SQLERRM, 80)); END;
    SELECT count(*) INTO v_cnt FROM automations;
    INSERT INTO r(name, ok, detail) VALUES ('comercial: 0 filas de automations por RLS', v_cnt = 0, v_cnt::text);
    -- Comercial gestiona coberturas: crea una garantía real del cliente A.
    v_cov := create_service_coverage('warranty', v_company_a, 'Garantía de prueba', CURRENT_DATE - 10, CURRENT_DATE + 20, v_project_a,
        NULL, 'Corrección de defectos de la entrega', NULL, (SELECT v FROM ids WHERE k='w_developer'), 'hours_pool', NULL, 10, NULL, NULL, false,
        NULL, NULL, NULL, ARRAY[v_wf_cli]);
    INSERT INTO ids VALUES ('cov', v_cov);
    INSERT INTO r(name, ok, detail) VALUES ('comercial crea garantía con bolsa de 10 h', v_cov IS NOT NULL, NULL);
    BEGIN PERFORM add_service_coverage_item(v_cov, 'automation', v_wf_unc);
        INSERT INTO r(name, ok, detail) VALUES ('no se puede cubrir una automatización sin clasificar / de otro cliente', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('no se puede cubrir una automatización sin clasificar / de otro cliente', true, left(SQLERRM, 80)); END;
    BEGIN INSERT INTO service_coverages (coverage_type, company_id, title, starts_on, ends_on) VALUES ('warranty', v_company_a, 'x', CURRENT_DATE, CURRENT_DATE);
        INSERT INTO r(name, ok, detail) VALUES ('escritura directa en service_coverages bloqueada', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('escritura directa en service_coverages bloqueada', true, left(SQLERRM, 80)); END;
    BEGIN PERFORM log_work_time(v_cov, CURRENT_DATE, 30, 'Revisión');
        INSERT INTO r(name, ok, detail) VALUES ('comercial NO registra tiempo (sin time.log)', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('comercial NO registra tiempo (sin time.log)', true, left(SQLERRM, 80)); END;
    RESET ROLE;

    -- ---- Desarrollo: lee, clasifica, registra tiempo; no gestiona coberturas ----
    PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT v FROM ids WHERE k='u_developer'), 'role', 'authenticated', 'aal', 'aal2')::text, true);
    SET LOCAL ROLE authenticated;
    v_res := get_automations_registry();
    INSERT INTO r(name, ok, detail) VALUES ('desarrollo lee el registro con nombres de cliente',
        jsonb_array_length(v_res -> 'automations') >= 3 AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'automations') a WHERE a ->> 'company_name' IS NOT NULL), NULL);
    PERFORM classify_automation(v_wf_unc, 'client', v_company_b, NULL);
    INSERT INTO r(name, ok, detail) VALUES ('desarrollo clasifica una automatización como de cliente B',
        (SELECT scope = 'client' AND company_id = v_company_b AND classification_source = 'manual' FROM automations WHERE id = v_wf_unc), NULL);
    BEGIN PERFORM classify_automation(v_wf_cli, 'internal');
        INSERT INTO r(name, ok, detail) VALUES ('no se reasigna una automatización cubierta por una garantía del cliente', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('no se reasigna una automatización cubierta por una garantía del cliente', true, left(SQLERRM, 80)); END;
    BEGIN PERFORM classify_automation(v_wf_int, 'internal', NULL, v_project_a);
        INSERT INTO r(name, ok, detail) VALUES ('una interna no se vincula a proyecto de cliente', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('una interna no se vincula a proyecto de cliente', true, left(SQLERRM, 80)); END;
    BEGIN PERFORM create_service_coverage('warranty', v_company_a, 'x', CURRENT_DATE, CURRENT_DATE + 1);
        INSERT INTO r(name, ok, detail) VALUES ('desarrollo NO crea coberturas', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('desarrollo NO crea coberturas', true, left(SQLERRM, 80)); END;
    -- Tarea de garantía (project_tasks.create) y tiempo.
    v_task := (create_coverage_task(v_cov, 'Revisar fallo HTTP 500', 'Analizar el nodo HTTP Request', 'corrective', v_wf_cli, v_inc)).id;
    INSERT INTO ids VALUES ('task', v_task);
    RESET ROLE;
    INSERT INTO r(name, ok, detail) VALUES ('desarrollo crea tarea de garantía (es una tarea del proyecto)',
        (SELECT service_coverage_id = v_cov AND project_id = v_project_a AND automation_incident_id = v_inc FROM project_tasks WHERE id = v_task), NULL);
    SET LOCAL ROLE authenticated;
    INSERT INTO r(name, ok, detail) VALUES ('la tarea aparece en get_project_tasks del módulo existente',
        EXISTS (SELECT 1 FROM get_project_tasks() t WHERE t.id = v_task), NULL);
    v_entry := log_work_time(v_cov, CURRENT_DATE, 90, 'Diagnóstico del nodo HTTP', 'corrective', v_task, v_wf_cli, v_inc);
    PERFORM log_work_time(v_cov, CURRENT_DATE - 1, 45, 'Revisión de logs', 'monitoring');
    INSERT INTO ids VALUES ('entry', v_entry);
    BEGIN PERFORM log_work_time(v_cov, CURRENT_DATE, 1400, 'Demasiado');
        INSERT INTO r(name, ok, detail) VALUES ('límite de 24 h por día', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('límite de 24 h por día', true, left(SQLERRM, 80)); END;
    BEGIN PERFORM log_work_time(v_cov, CURRENT_DATE + 5, 10, 'Futuro');
        INSERT INTO r(name, ok, detail) VALUES ('no se registra tiempo futuro', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('no se registra tiempo futuro', true, left(SQLERRM, 80)); END;
    PERFORM update_automation_incident(v_inc, 'resolved', NULL, NULL, 'Credencial del cliente renovada');
    INSERT INTO r(name, ok, detail) VALUES ('incidencia resuelta con resolución obligatoria',
        (SELECT status = 'resolved' AND resolved_by = (SELECT v FROM ids WHERE k='w_developer') FROM automation_incidents WHERE id = v_inc), NULL);
    RESET ROLE;

    -- ---- Soporte: lee coberturas y registra tiempo, no ve automatizaciones (sin automations.read) ----
    PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT v FROM ids WHERE k='u_support'), 'role', 'authenticated', 'aal', 'aal2')::text, true);
    SET LOCAL ROLE authenticated;
    v_res := get_service_coverage_detail(v_cov);
    INSERT INTO r(name, ok, detail) VALUES ('soporte ve la ficha de la garantía',
        (v_res -> 'coverage' ->> 'id')::uuid = v_cov, NULL);
    INSERT INTO r(name, ok, detail) VALUES ('consumo: 135 min de 10 h en el periodo único',
        (v_res -> 'coverage' -> 'current_period' ->> 'minutes_counted')::int = 135
        AND (v_res -> 'coverage' -> 'current_period' ->> 'allowance_hours')::numeric = 10, (v_res -> 'coverage' -> 'current_period')::text);
    INSERT INTO r(name, ok, detail) VALUES ('tiempo por trabajador',
        (v_res -> 'time_by_worker' -> 0 ->> 'minutes')::int = 135, NULL);
    INSERT INTO r(name, ok, detail) VALUES ('incidencias de automatizaciones cubiertas visibles en la cobertura',
        jsonb_array_length(v_res -> 'incidents') = 1, NULL);
    BEGIN PERFORM void_work_time((SELECT v FROM ids WHERE k='entry'), 'error');
        INSERT INTO r(name, ok, detail) VALUES ('soporte NO anula tiempo de otro', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('soporte NO anula tiempo de otro', true, left(SQLERRM, 80)); END;
    RESET ROLE;

    -- ---- Contabilidad: solo lectura de coberturas ----
    PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT v FROM ids WHERE k='u_accounting'), 'role', 'authenticated', 'aal', 'aal2')::text, true);
    SET LOCAL ROLE authenticated;
    v_res := get_service_coverage_overview();
    INSERT INTO r(name, ok, detail) VALUES ('contabilidad ve el panel (17 coberturas = 16 contratos + 1 garantía)',
        jsonb_array_length(v_res -> 'coverages') = (SELECT count(*) FROM maintenance_contracts) + 1, jsonb_array_length(v_res -> 'coverages')::text);
    BEGIN PERFORM log_work_time(v_cov, CURRENT_DATE, 10, 'Prueba');
        INSERT INTO r(name, ok, detail) VALUES ('contabilidad NO registra tiempo', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('contabilidad NO registra tiempo', true, left(SQLERRM, 80)); END;
    RESET ROLE;

    -- ---- Dirección: anula tiempo de otro ----
    PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT v FROM ids WHERE k='u_direction'), 'role', 'authenticated', 'aal', 'aal2')::text, true);
    SET LOCAL ROLE authenticated;
    PERFORM void_work_time((SELECT v FROM ids WHERE k='entry'), 'Duplicado');
    INSERT INTO r(name, ok, detail) VALUES ('dirección anula tiempo ajeno y deja rastro',
        (SELECT voided_at IS NOT NULL FROM work_time_entries WHERE id = (SELECT v FROM ids WHERE k='entry'))
        AND EXISTS (SELECT 1 FROM service_coverage_events WHERE coverage_id = v_cov AND event_type = 'time_voided'), NULL);
    BEGIN PERFORM update_service_coverage((SELECT id FROM service_coverages WHERE origin = 'maintenance_contract' LIMIT 1), p_ends_on => CURRENT_DATE);
        INSERT INTO r(name, ok, detail) VALUES ('fechas de un mantenimiento de contrato no editables en la cobertura', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('fechas de un mantenimiento de contrato no editables en la cobertura', true, left(SQLERRM, 80)); END;
    RESET ROLE;

    -- ---- Clientes: aislamiento ----
    PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT v FROM ids WHERE k='u_client_a'), 'role', 'authenticated', 'aal', 'aal1')::text, true);
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_cnt FROM automations;
    INSERT INTO r(name, ok, detail) VALUES ('cliente A ve solo su automatización (no internas ni de B)',
        v_cnt = (SELECT count(*) FROM automations a WHERE a.company_id = v_company_a), v_cnt::text);
    SELECT count(*) INTO v_cnt FROM automations WHERE scope <> 'client' OR company_id <> v_company_a;
    INSERT INTO r(name, ok, detail) VALUES ('cliente A no ve automatizaciones internas ni ajenas', v_cnt = 0, v_cnt::text);
    SELECT (SELECT count(*) FROM service_coverages) + (SELECT count(*) FROM work_time_entries) + (SELECT count(*) FROM automation_incidents)
         + (SELECT count(*) FROM automation_events) + (SELECT count(*) FROM automation_connections) + (SELECT count(*) FROM automation_sync_runs) INTO v_cnt;
    INSERT INTO r(name, ok, detail) VALUES ('cliente A: 0 filas en tablas internas nuevas', v_cnt = 0, v_cnt::text);
    BEGIN PERFORM get_service_coverage_overview();
        INSERT INTO r(name, ok, detail) VALUES ('cliente NO ejecuta RPC de coberturas', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('cliente NO ejecuta RPC de coberturas', true, left(SQLERRM, 80)); END;
    BEGIN PERFORM automation_ingest((SELECT v FROM ids WHERE k='conn'), '{}'::jsonb);
        INSERT INTO r(name, ok, detail) VALUES ('authenticated NO puede llamar a automation_ingest', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('authenticated NO puede llamar a automation_ingest', true, left(SQLERRM, 80)); END;
    BEGIN SELECT count(*) INTO v_cnt FROM automation_connection_secrets;
        INSERT INTO r(name, ok, detail) VALUES ('authenticated NO lee los hashes de token', false, v_cnt::text);
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('authenticated NO lee los hashes de token', true, left(SQLERRM, 80)); END;
    RESET ROLE;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT v FROM ids WHERE k='u_client_b'), 'role', 'authenticated', 'aal', 'aal1')::text, true);
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_cnt FROM automation_runs WHERE company_id = v_company_a;
    INSERT INTO r(name, ok, detail) VALUES ('cliente B no ve ejecuciones del cliente A', v_cnt = 0, v_cnt::text);
    RESET ROLE;

    SET LOCAL ROLE anon;
    BEGIN SELECT count(*) INTO v_cnt FROM automation_incidents;
        INSERT INTO r(name, ok, detail) VALUES ('anon sin acceso a incidencias', v_cnt = 0, v_cnt::text);
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('anon sin acceso a incidencias', true, left(SQLERRM, 80)); END;
    RESET ROLE;

    -- ---- Contrato → cobertura ----
    SELECT id INTO v_id FROM maintenance_contracts WHERE estado = 'activo' ORDER BY created_at LIMIT 1;
    UPDATE maintenance_contracts SET estado = 'pausado' WHERE id = v_id;
    INSERT INTO r(name, ok, detail) VALUES ('pausar el contrato pausa su cobertura',
        (SELECT status = 'paused' FROM service_coverages WHERE maintenance_contract_id = v_id), NULL);

    -- ---- Tarea diaria y avisos ----
    v_res := service_coverage_daily_tick();
    INSERT INTO r(name, ok, detail) VALUES ('tarea diaria: aviso de fin de garantía (<=30 días) una sola vez',
        (SELECT count(*) = 1 FROM service_coverage_events WHERE coverage_id = v_cov AND event_type = 'expiry_notice_30'), v_res::text);
    PERFORM service_coverage_daily_tick();
    INSERT INTO r(name, ok, detail) VALUES ('tarea diaria idempotente',
        (SELECT count(*) = 1 FROM service_coverage_events WHERE coverage_id = v_cov AND event_type = 'expiry_notice_30'), NULL);
    PERFORM automation_monitor_tick();
    INSERT INTO r(name, ok, detail) VALUES ('monitor ejecuta sin error', true, NULL);
END $$;

-- ===================== Migración 222: vínculos del registro de tiempo =====================
DO $$
DECLARE v_cov uuid := (SELECT v FROM ids WHERE k='cov'); v_other uuid;
BEGIN
  -- (migración 222) incidencia de una automatización no cubierta (cliente B)
  INSERT INTO automation_incidents (automation_id, company_id, scope, title, severity, status, source)
  SELECT id, company_id, scope, 'otra', 'low', 'open', 'manual' FROM automations WHERE id=(SELECT v FROM ids WHERE k='wf_unc') RETURNING id INTO v_other;
  PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_developer'),'role','authenticated','aal','aal2')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM log_work_time(v_cov, CURRENT_DATE, 15, 'Prueba ajena', 'incident', NULL, NULL, v_other);
    INSERT INTO r(name,ok,detail) VALUES ('222: tiempo con incidencia de otro cliente bloqueado', false, 'permitido');
  EXCEPTION WHEN OTHERS THEN INSERT INTO r(name,ok,detail) VALUES ('222: tiempo con incidencia de otro cliente bloqueado', true, left(SQLERRM,80)); END;
  PERFORM log_work_time(v_cov, CURRENT_DATE, 15, 'Prueba propia', 'incident', NULL, (SELECT v FROM ids WHERE k='wf_cli'), (SELECT v FROM ids WHERE k='inc'));
  INSERT INTO r(name,ok,detail) VALUES ('222: tiempo con incidencia cubierta permitido', true, NULL);
  RESET ROLE;
END $$;

-- ===================== Migración 224: trazabilidad proyecto ↔ automatizaciones ↔ coberturas =====================
DO $$
DECLARE
    v_company_a uuid := (SELECT v FROM ids WHERE k = 'company_a');
    v_project_a uuid := (SELECT v FROM ids WHERE k = 'project_a');
    v_cov uuid := (SELECT v FROM ids WHERE k = 'cov');
    v_wf2 uuid; v_maint uuid; v_res jsonb; v_cnt int; v_item uuid;
    v_mc_project uuid; v_wf3 uuid; v_mc_cov uuid;
BEGIN
    INSERT INTO automations (nombre, estado, scope, company_id, provider_code) VALUES ('Trazabilidad: integración ERP', 'activo', 'client', v_company_a, 'custom')
    RETURNING id INTO v_wf2;
    INSERT INTO ids VALUES ('wf2', v_wf2);

    -- Desarrollo vincula la automatización al proyecto (antes de que haya mantenimiento).
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_developer'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    PERFORM classify_automation(v_wf2, 'client', v_company_a, v_project_a);
    RESET ROLE;
    INSERT INTO r(name,ok,detail) VALUES ('224: vincular al proyecto la cubre en la garantía del proyecto (origen project)',
        EXISTS (SELECT 1 FROM service_coverage_items WHERE coverage_id = v_cov AND automation_id = v_wf2 AND origin = 'project'), NULL);
    INSERT INTO r(name,ok,detail) VALUES ('224: queda rastro en el historial de la cobertura',
        EXISTS (SELECT 1 FROM service_coverage_events WHERE coverage_id = v_cov AND event_type = 'item_added' AND data ->> 'automation_id' = v_wf2::text), NULL);

    -- Más tarde se contrata un mantenimiento del mismo proyecto: garantía + mantenimiento a la vez.
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_commercial'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    v_maint := create_service_coverage('maintenance', v_company_a, 'Mantenimiento de prueba', CURRENT_DATE, NULL, v_project_a,
        NULL, NULL, NULL, NULL, 'hours_per_period', 'monthly', 5, NULL, NULL, false, NULL, NULL, NULL, '{}'::uuid[]);
    RESET ROLE;
    INSERT INTO ids VALUES ('maint', v_maint);
    INSERT INTO r(name,ok,detail) VALUES ('224: el mantenimiento nuevo hereda las automatizaciones ya vinculadas al proyecto',
        (SELECT count(*) FROM service_coverage_items WHERE coverage_id = v_maint AND origin = 'project' AND automation_id = v_wf2) = 1, NULL);
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_developer'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    v_res := get_automation_coverages(v_wf2);
    INSERT INTO r(name,ok,detail) VALUES ('224: garantía y mantenimiento compatibles sobre la misma automatización',
        jsonb_array_length(v_res) = 2 AND (SELECT count(DISTINCT x ->> 'coverage_type') FROM jsonb_array_elements(v_res) x) = 2, v_res::text);
    v_res := get_project_service_trace(v_project_a);
    INSERT INTO r(name,ok,detail) VALUES ('224: ficha del proyecto: automatización con estado y sus dos coberturas',
        EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'automations') a WHERE (a ->> 'id')::uuid = v_wf2 AND jsonb_array_length(a -> 'covered_by') = 2)
        AND jsonb_array_length(v_res -> 'coverages') >= 2, left((v_res -> 'permissions')::text, 120));
    PERFORM log_work_time(v_maint, CURRENT_DATE, 30, 'Corrección en la integración ERP', 'corrective', NULL, v_wf2, NULL);
    INSERT INTO r(name,ok,detail) VALUES ('224: se registra tiempo del mantenimiento sobre la automatización derivada', true, NULL);
    RESET ROLE;

    -- Un derivado no se quita a mano: se gestiona desde el proyecto.
    SELECT id INTO v_item FROM service_coverage_items WHERE coverage_id = v_maint AND automation_id = v_wf2;
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_commercial'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    BEGIN PERFORM remove_service_coverage_item(v_item);
        INSERT INTO r(name,ok,detail) VALUES ('224: un elemento derivado no se quita a mano', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name,ok,detail) VALUES ('224: un elemento derivado no se quita a mano', true, left(SQLERRM, 80)); END;
    v_res := get_project_service_trace(v_project_a);
    INSERT INTO r(name,ok,detail) VALUES ('224: comercial (sin automations.read) ve coberturas pero no automatizaciones',
        v_res -> 'automations' = 'null'::jsonb AND jsonb_array_length(v_res -> 'coverages') >= 2, NULL);
    RESET ROLE;

    -- Cancelar el mantenimiento congela su historial; desvincular quita la automatización de la garantía activa.
    UPDATE service_coverages SET status = 'cancelled' WHERE id = v_maint;
    -- 260 (D1): confirmada, solo Dirección cambia el proyecto.
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_direction'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    PERFORM classify_automation(v_wf2, 'client', v_company_a, NULL);
    RESET ROLE;
    INSERT INTO r(name,ok,detail) VALUES ('224: desvincular del proyecto la saca de la garantía activa',
        NOT EXISTS (SELECT 1 FROM service_coverage_items WHERE coverage_id = v_cov AND automation_id = v_wf2), NULL);
    INSERT INTO r(name,ok,detail) VALUES ('224: la cobertura cancelada conserva su elemento (historial fijo)',
        EXISTS (SELECT 1 FROM service_coverage_items WHERE coverage_id = v_maint AND automation_id = v_wf2), NULL);
    INSERT INTO r(name,ok,detail) VALUES ('224: el tiempo registrado se conserva',
        EXISTS (SELECT 1 FROM work_time_entries WHERE coverage_id = v_maint AND automation_id = v_wf2 AND voided_at IS NULL), NULL);

    -- Reasignar a otro cliente: las derivadas no bloquean (las manuales sí, probado en 215/216).
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_direction'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    PERFORM classify_automation(v_wf2, 'client', v_company_a, v_project_a);
    BEGIN PERFORM classify_automation(v_wf2, 'client', (SELECT v FROM ids WHERE k='company_b'), v_project_a);
        INSERT INTO r(name,ok,detail) VALUES ('224: no se vincula a un proyecto de otro cliente', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name,ok,detail) VALUES ('224: no se vincula a un proyecto de otro cliente', true, left(SQLERRM, 80)); END;
    RESET ROLE;

    -- Contrato real de mantenimiento con proyecto: una automatización nueva vinculada a su proyecto queda cubierta.
    SELECT mcp.project_id, sc.id INTO v_mc_project, v_mc_cov
    FROM maintenance_contracts mc JOIN maintenance_contract_projects mcp ON mcp.maintenance_contract_id = mc.id
    JOIN service_coverages sc ON sc.maintenance_contract_id = mc.id
    WHERE mc.estado = 'activo' AND sc.status = 'active' LIMIT 1;
    IF v_mc_project IS NOT NULL THEN
        -- 238: solo cubre automatizaciones confirmadas (un alta manual en el CRM queda confirmada).
        INSERT INTO automations (nombre, estado, scope, company_id, project_id, provider_code)
        SELECT 'Trazabilidad: propuesta', 'activo', 'client', p.company_id, p.id, 'custom' FROM projects p WHERE p.id = v_mc_project
        RETURNING id INTO v_wf3;
        INSERT INTO r(name,ok,detail) VALUES ('238: una automatización sin confirmar no queda cubierta por el proyecto',
            NOT EXISTS (SELECT 1 FROM service_coverage_items WHERE coverage_id = v_mc_cov AND automation_id = v_wf3), NULL);
        INSERT INTO automations (nombre, estado, scope, company_id, project_id, provider_code, client_assignment_confirmed_at)
        SELECT 'Trazabilidad: contrato', 'activo', 'client', p.company_id, p.id, 'custom', now() FROM projects p WHERE p.id = v_mc_project
        RETURNING id INTO v_wf3;
        INSERT INTO r(name,ok,detail) VALUES ('224: automatización vinculada al proyecto de un contrato activo queda cubierta por su mantenimiento',
            EXISTS (SELECT 1 FROM service_coverage_items WHERE coverage_id = v_mc_cov AND automation_id = v_wf3 AND origin = 'project'), NULL);
    ELSE
        INSERT INTO r(name,ok,detail) VALUES ('224: (sin contrato activo con proyecto para probar)', true, 'omitido');
    END IF;
    INSERT INTO r(name,ok,detail) VALUES ('224: cada contrato cubre todos sus proyectos',
        NOT EXISTS (SELECT 1 FROM maintenance_contract_projects mcp JOIN service_coverages sc ON sc.maintenance_contract_id = mcp.maintenance_contract_id
                    JOIN projects p ON p.id = mcp.project_id
                    JOIN maintenance_contracts mc ON mc.id = mcp.maintenance_contract_id AND mc.company_id = p.company_id
                    WHERE NOT EXISTS (SELECT 1 FROM service_coverage_items i WHERE i.coverage_id = sc.id AND i.item_type = 'project' AND i.project_id = mcp.project_id)), NULL);

    -- Notas: soporte (time.log) sí, contabilidad (solo lectura) no.
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_support'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    PERFORM add_service_coverage_note(v_cov, 'El cliente confirma que el fallo se reproduce solo los lunes.');
    RESET ROLE;
    INSERT INTO r(name,ok,detail) VALUES ('224: soporte deja una nota con autoría',
        EXISTS (SELECT 1 FROM service_coverage_events WHERE coverage_id = v_cov AND event_type = 'note' AND actor_worker_id = (SELECT v FROM ids WHERE k='w_support')), NULL);
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_accounting'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    BEGIN PERFORM add_service_coverage_note(v_cov, 'Nota no permitida');
        INSERT INTO r(name,ok,detail) VALUES ('224: contabilidad no deja notas', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name,ok,detail) VALUES ('224: contabilidad no deja notas', true, left(SQLERRM, 80)); END;
    RESET ROLE;

    -- Ficha de empresa y aislamiento.
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_direction'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    v_res := get_company_service_trace(v_company_a);
    INSERT INTO r(name,ok,detail) VALUES ('224: ficha de empresa con proyectos, automatizaciones y coberturas',
        jsonb_array_length(v_res -> 'projects') >= 1 AND jsonb_array_length(v_res -> 'automations') >= 2 AND jsonb_array_length(v_res -> 'coverages') >= 2,
        NULL);
    RESET ROLE;
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_client_a'),'role','authenticated','aal','aal1')::text, true);
    SET LOCAL ROLE authenticated;
    BEGIN PERFORM get_project_service_trace(v_project_a);
        INSERT INTO r(name,ok,detail) VALUES ('224: un cliente no usa la vista de trazabilidad', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name,ok,detail) VALUES ('224: un cliente no usa la vista de trazabilidad', true, left(SQLERRM, 80)); END;
    RESET ROLE;
END $$;

-- 225: la vigencia de un contrato termina el día anterior al fin de Stripe y no deja periodos sueltos.
INSERT INTO r(name,ok,detail) SELECT '225: coberturas de contrato sin periodos fuera de su vigencia',
    NOT EXISTS (SELECT 1 FROM service_coverage_periods p JOIN service_coverages c ON c.id = p.coverage_id
                WHERE c.maintenance_contract_id IS NOT NULL AND c.ends_on IS NOT NULL AND p.period_end > c.ends_on), NULL;
INSERT INTO r(name,ok,detail) SELECT '225: fin de cobertura = fin de contrato − 1 día',
    NOT EXISTS (SELECT 1 FROM service_coverages c JOIN maintenance_contracts mc ON mc.id = c.maintenance_contract_id
                WHERE mc.fecha_fin IS NOT NULL AND mc.fecha_fin > mc.fecha_inicio AND c.ends_on <> mc.fecha_fin - 1), NULL;
-- ===================== Migración 226: vista del cliente =====================
DO $$
DECLARE
    v_cov uuid := (SELECT v FROM ids WHERE k = 'cov');
    v_task uuid := (SELECT v FROM ids WHERE k = 'task');
    v_wf uuid := (SELECT v FROM ids WHERE k = 'wf_cli');
    v_hidden uuid; v_res jsonb; v_txt text; v_c jsonb;
BEGIN
    PERFORM set_config('request.jwt.claims', '', true);
    UPDATE project_tasks SET status = 'completed', progress = 100, completed_at = now(), intervention_result = 'Se corrigió la llamada HTTP y se añadió un reintento.' WHERE id = v_task;
    INSERT INTO project_tasks (project_id, title, description, status, completed_at, service_coverage_id, intervention_type, progress, created_by_worker_id)
    SELECT project_id, 'Tarea interna OCULTA', 'interno', 'completed', now(), v_cov, 'review', 100, created_by_worker_id FROM project_tasks WHERE id = v_task
    RETURNING id INTO v_hidden;
    UPDATE automations SET last_error_message = 'SECRETO-ERR-TECNICO', external_url = 'https://n8n.interno/workflow/x' WHERE id = v_wf;
    -- Desde la 235 una asignación por etiqueta es solo una propuesta: el cliente
    -- no la ve hasta que un trabajador la confirma.
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_developer'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    PERFORM confirm_automation_assignment(v_wf);
    RESET ROLE;

    -- Desarrollo oculta una tarea; soporte no puede (sin project_tasks.update).
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_developer'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    PERFORM set_coverage_task_client_visible(v_hidden, false);
    v_res := get_service_coverage_detail(v_cov);
    INSERT INTO r(name,ok,detail) VALUES ('226: el CRM ve la marca client_visible de cada tarea',
        EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'tasks') t WHERE (t ->> 'id')::uuid = v_hidden AND (t ->> 'client_visible')::boolean = false), NULL);
    RESET ROLE;
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_support'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    BEGIN PERFORM set_coverage_task_client_visible(v_hidden, true);
        INSERT INTO r(name,ok,detail) VALUES ('226: soporte no cambia la visibilidad', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name,ok,detail) VALUES ('226: soporte no cambia la visibilidad', true, left(SQLERRM, 80)); END;
    RESET ROLE;

    -- Cliente A
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_client_a'),'role','authenticated','aal','aal1')::text, true);
    SET LOCAL ROLE authenticated;
    v_res := get_client_service_overview();
    RESET ROLE;
    v_txt := v_res::text;
    SELECT x INTO v_c FROM jsonb_array_elements(v_res -> 'coverages') x WHERE (x ->> 'id')::uuid = v_cov;
    INSERT INTO r(name,ok,detail) VALUES ('226: el cliente ve su garantía con periodo actual',
        v_c IS NOT NULL AND v_c -> 'current_period' IS NOT NULL, left(v_txt, 120));
    INSERT INTO r(name,ok,detail) VALUES ('226: horas restantes = (incluidas + arrastre) − consumidas',
        v_c -> 'current_period' ->> 'remaining_minutes' IS NULL
        OR ((v_c -> 'current_period' ->> 'remaining_minutes')::numeric
            = round(((v_c -> 'current_period' ->> 'allowance_hours')::numeric + COALESCE((v_c -> 'current_period' ->> 'carried_over_hours')::numeric, 0)) * 60)
              - (v_c -> 'current_period' ->> 'minutes_counted')::numeric), (v_c -> 'current_period')::text);
    INSERT INTO r(name,ok,detail) VALUES ('226: minutos consumidos coinciden con el registro real',
        (v_c -> 'current_period' ->> 'minutes_counted')::bigint =
        (SELECT COALESCE(sum(minutes),0) FROM work_time_entries w JOIN service_coverage_periods sp ON sp.coverage_id = w.coverage_id
          WHERE w.coverage_id = v_cov AND w.voided_at IS NULL AND w.counts_toward_allowance
            AND (now() AT TIME ZONE 'Europe/Madrid')::date BETWEEN sp.period_start AND sp.period_end
            AND w.work_date BETWEEN sp.period_start AND sp.period_end), NULL);
    INSERT INTO r(name,ok,detail) VALUES ('226: el cliente ve la tarea realizada con su resultado',
        EXISTS (SELECT 1 FROM jsonb_array_elements(v_c -> 'tasks') t WHERE (t ->> 'id')::uuid = v_task AND t ->> 'result' LIKE 'Se corrigió%'), NULL);
    INSERT INTO r(name,ok,detail) VALUES ('226: la tarea oculta no aparece',
        position('OCULTA' in v_txt) = 0, NULL);
    INSERT INTO r(name,ok,detail) VALUES ('226: sin descripciones de tiempo, nombres de trabajadores ni errores técnicos',
        position('Diagnóstico del nodo HTTP' in v_txt) = 0 AND position('Revisión de logs' in v_txt) = 0
        AND position('Prueba developer' in v_txt) = 0 AND position('Prueba support' in v_txt) = 0
        AND position('SECRETO-ERR-TECNICO' in v_txt) = 0 AND position('n8n.interno' in v_txt) = 0
        AND position('Analizar el nodo' in v_txt) = 0, NULL);
    INSERT INTO r(name,ok,detail) VALUES ('226: sin automatizaciones internas ni de otros clientes',
        NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'automations') a JOIN automations x ON x.id = (a ->> 'id')::uuid
                    WHERE x.scope <> 'client' OR x.company_id <> (SELECT v FROM ids WHERE k='company_a'))
        AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'automations') a WHERE (a ->> 'id')::uuid = v_wf), NULL);
    INSERT INTO r(name,ok,detail) VALUES ('226: «incidencia abierta» coincide con el estado real',
        EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'automations') a WHERE (a ->> 'id')::uuid = v_wf
                AND (a ->> 'open_incident')::boolean = EXISTS (SELECT 1 FROM automation_incidents i WHERE i.automation_id = v_wf AND i.status IN ('open','investigating'))), NULL);

    -- Cliente B no ve nada de A
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_client_b'),'role','authenticated','aal','aal1')::text, true);
    SET LOCAL ROLE authenticated;
    v_res := get_client_service_overview();
    RESET ROLE;
    INSERT INTO r(name,ok,detail) VALUES ('226: otro cliente no ve coberturas ni automatizaciones ajenas',
        NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'coverages') x JOIN service_coverages c ON c.id = (x ->> 'id')::uuid WHERE c.company_id <> (SELECT v FROM ids WHERE k='company_b'))
        AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'automations') x JOIN automations a ON a.id = (x ->> 'id')::uuid WHERE a.company_id <> (SELECT v FROM ids WHERE k='company_b')), NULL);

    -- Un trabajador no usa la vista de cliente
    PERFORM set_config('request.jwt.claims', json_build_object('sub',(SELECT v FROM ids WHERE k='u_direction'),'role','authenticated','aal','aal2')::text, true);
    SET LOCAL ROLE authenticated;
    BEGIN PERFORM get_client_service_overview();
        INSERT INTO r(name,ok,detail) VALUES ('226: un trabajador no usa la vista de cliente', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN INSERT INTO r(name,ok,detail) VALUES ('226: un trabajador no usa la vista de cliente', true, left(SQLERRM, 80)); END;
    RESET ROLE;
END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN PERFORM get_client_service_overview();
    INSERT INTO r(name,ok,detail) VALUES ('226: anónimo no ejecuta la vista de cliente', false, 'permitido');
EXCEPTION WHEN OTHERS THEN INSERT INTO r(name,ok,detail) VALUES ('226: anónimo no ejecuta la vista de cliente', true, left(SQLERRM, 80)); END $$;
RESET ROLE;

SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
