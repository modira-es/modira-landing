-- Pruebas de la migración 235 (ajustadas a la 260, decisión D1: en una confirmada solo Dirección cambia algo): confirmación y bloqueo de la asignación de
-- automatizaciones, solicitudes de cambio, visibilidad y complejidad.
-- Se ejecutan SIEMPRE dentro de una transacción con ROLLBACK:
--   node security-audit/tests/dryrun.mjs modira-client <migración 235 o empty.sql> <este archivo>
-- Usuarios ficticios creados en la propia transacción (@example.invalid).
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
GRANT ALL ON ids TO authenticated;
ALTER TABLE public.profiles DISABLE TRIGGER profiles_guard_activation_terms;

CREATE FUNCTION pg_temp.claims(p_key text, p_aal text DEFAULT 'aal2') RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims',
        json_build_object('sub', (SELECT v FROM ids WHERE k = p_key), 'role', 'authenticated', 'aal', p_aal)::text, true);
$$;

DO $$
DECLARE
    v_company_a uuid; v_company_b uuid; v_project_a uuid; v_code_a text;
    u record; v_id uuid; v_tok jsonb; v_conn uuid; v_res jsonb; v_req uuid; v_req2 uuid;
    v_batch jsonb;
BEGIN
    -- Empresa A: la de un proyecto ya entregado (para probar el motivo obligatorio).
    SELECT p.company_id, p.id INTO v_company_a, v_project_a FROM projects p
    WHERE p.company_id IS NOT NULL AND p.estado = 'Entregado' ORDER BY p.created_at LIMIT 1;
    IF v_company_a IS NULL THEN
        SELECT p.company_id, p.id INTO v_company_a, v_project_a FROM projects p WHERE p.company_id IS NOT NULL ORDER BY p.created_at LIMIT 1;
    END IF;
    SELECT company_code INTO v_code_a FROM companies WHERE id = v_company_a;
    SELECT id INTO v_company_b FROM companies WHERE id <> v_company_a AND is_active ORDER BY created_at LIMIT 1;
    INSERT INTO ids VALUES ('company_a', v_company_a), ('company_b', v_company_b), ('project_a', v_project_a);

    FOR u IN SELECT * FROM (VALUES
        ('direction', '33333333-aaaa-4aaa-8aaa-000000000001'::uuid, true),
        ('developer', '33333333-aaaa-4aaa-8aaa-000000000002'::uuid, true),
        ('support',   '33333333-aaaa-4aaa-8aaa-000000000003'::uuid, true),
        ('client_a',  '33333333-aaaa-4aaa-8aaa-000000000004'::uuid, false)
    ) t(role_code, uid, is_worker) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't235-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status, company_id)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't235-' || u.role_code || '@example.invalid', 'user', 'active',
                CASE u.role_code WHEN 'client_a' THEN v_company_a END)
        ON CONFLICT (id) DO UPDATE SET status = 'active', company_id = EXCLUDED.company_id;
        IF u.is_worker THEN
            INSERT INTO workers (auth_user_id, display_name, is_active) VALUES (u.uid, 'Prueba ' || u.role_code, true) RETURNING id INTO v_id;
            INSERT INTO worker_role_assignments (worker_auth_user_id, role_id) SELECT u.uid, id FROM worker_roles WHERE code = u.role_code;
            INSERT INTO ids VALUES ('w_' || u.role_code, v_id);
        END IF;
        INSERT INTO ids VALUES ('u_' || u.role_code, u.uid);
    END LOOP;
    EXECUTE 'ALTER TABLE public.profiles ENABLE TRIGGER profiles_guard_activation_terms';

    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    v_tok := create_automation_connection('n8n', 'n8n prueba 235', 'local', 'http://localhost:5678', 300);
    RESET ROLE;
    v_conn := (v_tok ->> 'connection_id')::uuid;
    INSERT INTO ids VALUES ('conn', v_conn);

    -- Ingesta: propuesta por etiqueta, auxiliar y sin clasificar.
    v_batch := jsonb_build_object('batch_id', '44444444-bbbb-4bbb-8bbb-000000000001', 'kind', 'full', 'trigger', 'initial',
        'workflows', jsonb_build_array(
            jsonb_build_object('external_id', 't235-tag', 'name', 'Captación de leads', 'active', true,
                               'tags', jsonb_build_array('cliente-' || lower(substr(v_code_a, 1, 12)))),
            jsonb_build_object('external_id', 't235-aux', 'name', 'Gestor de errores', 'active', true,
                               'tags', jsonb_build_array('cliente-' || lower(substr(v_code_a, 1, 12)), 'modira-auxiliar')),
            jsonb_build_object('external_id', 't235-unc', 'name', 'Sincronizar pedidos', 'active', true)),
        'present_workflow_ids', jsonb_build_array('t235-tag', 't235-aux', 't235-unc'));
    PERFORM automation_ingest(v_conn, v_batch);
    INSERT INTO ids SELECT 'a_' || replace(external_id, 't235-', ''), id FROM automations WHERE connection_id = v_conn;

    INSERT INTO r(name, ok, detail) SELECT 'etiqueta cliente-…: propone el cliente sin confirmar',
        scope = 'client' AND company_id = v_company_a AND client_assignment_confirmed_at IS NULL AND client_visible, NULL
        FROM automations WHERE id = (SELECT v FROM ids WHERE k = 'a_tag');
    INSERT INTO r(name, ok, detail) SELECT 'etiqueta modira-auxiliar: client_visible = false al crear',
        NOT client_visible, NULL FROM automations WHERE id = (SELECT v FROM ids WHERE k = 'a_aux');
    INSERT INTO r(name, ok, detail) SELECT 'la ingesta no escribe la complejidad', complexity IS NULL, NULL
        FROM automations WHERE id = (SELECT v FROM ids WHERE k = 'a_tag');
END $$;

-- ---------------------------------------------------------------------------
-- Cliente: la propuesta sin confirmar no aparece
-- ---------------------------------------------------------------------------
DO $$ DECLARE v_res jsonb; BEGIN
    PERFORM pg_temp.claims('u_client_a', 'aal1');
    SET LOCAL ROLE authenticated;
    v_res := get_client_service_overview();
    RESET ROLE;
    INSERT INTO r(name, ok, detail) VALUES ('propuesta sin confirmar no aparece en get_client_service_overview',
        NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'automations') x WHERE (x ->> 'id')::uuid = (SELECT v FROM ids WHERE k = 'a_tag')), NULL);
END $$;

-- ---------------------------------------------------------------------------
-- Trabajador (developer): confirma, asigna, y choca con el bloqueo
-- ---------------------------------------------------------------------------
DO $$ DECLARE v_a uuid; v_ok boolean; BEGIN
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    PERFORM confirm_automation_assignment((SELECT v FROM ids WHERE k = 'a_tag'));
    PERFORM confirm_automation_assignment((SELECT v FROM ids WHERE k = 'a_aux'));
    INSERT INTO r(name, ok, detail) SELECT 'confirm_automation_assignment confirma sin cambiar',
        client_assignment_confirmed_at IS NOT NULL AND client_assignment_confirmed_by = (SELECT v FROM ids WHERE k = 'w_developer')
        AND company_id = (SELECT v FROM ids WHERE k = 'company_a') AND classification_source = 'tag', NULL
        FROM automations WHERE id = (SELECT v FROM ids WHERE k = 'a_tag');

    PERFORM classify_automation((SELECT v FROM ids WHERE k = 'a_unc'), 'client', (SELECT v FROM ids WHERE k = 'company_a'), NULL);
    INSERT INTO r(name, ok, detail) SELECT 'asignar una sin clasificar la deja confirmada',
        scope = 'client' AND client_assignment_confirmed_at IS NOT NULL AND classification_source = 'manual', NULL
        FROM automations WHERE id = (SELECT v FROM ids WHERE k = 'a_unc');

    BEGIN
        PERFORM classify_automation((SELECT v FROM ids WHERE k = 'a_tag'), 'client', (SELECT v FROM ids WHERE k = 'company_b'), NULL);
        INSERT INTO r(name, ok, detail) VALUES ('trabajador no reasigna a otro cliente una confirmada', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('trabajador no reasigna a otro cliente una confirmada', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    BEGIN
        PERFORM classify_automation((SELECT v FROM ids WHERE k = 'a_tag'), 'internal', NULL, NULL);
        INSERT INTO r(name, ok, detail) VALUES ('trabajador no pasa a interna una confirmada', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('trabajador no pasa a interna una confirmada', SQLSTATE = '42501', left(SQLERRM, 90));
    END;

    -- 260 (D1): confirmada, el trabajador tampoco cambia el proyecto del mismo cliente.
    BEGIN
        PERFORM classify_automation((SELECT v FROM ids WHERE k = 'a_tag'), 'client', (SELECT v FROM ids WHERE k = 'company_a'), (SELECT v FROM ids WHERE k = 'project_a'));
        INSERT INTO r(name, ok, detail) VALUES ('trabajador no cambia el proyecto de una confirmada (260)', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('trabajador no cambia el proyecto de una confirmada (260)', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    RESET ROLE;
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM classify_automation((SELECT v FROM ids WHERE k = 'a_tag'), 'client', (SELECT v FROM ids WHERE k = 'company_a'), (SELECT v FROM ids WHERE k = 'project_a'));
    RESET ROLE;
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    INSERT INTO r(name, ok, detail) SELECT 'Dirección cambia el proyecto dentro del mismo cliente y conserva la confirmación',
        project_id = (SELECT v FROM ids WHERE k = 'project_a') AND client_assignment_confirmed_by = (SELECT v FROM ids WHERE k = 'w_developer')
        AND classification_source = 'tag', NULL
        FROM automations WHERE id = (SELECT v FROM ids WHERE k = 'a_tag');

    -- Escritura directa con la API (política automations_rbac_update)
    BEGIN
        UPDATE automations SET company_id = (SELECT v FROM ids WHERE k = 'company_b') WHERE id = (SELECT v FROM ids WHERE k = 'a_tag');
        INSERT INTO r(name, ok, detail) VALUES ('UPDATE directo de company_id bloqueado', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('UPDATE directo de company_id bloqueado', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    BEGIN
        UPDATE automations SET client_assignment_confirmed_at = NULL WHERE id = (SELECT v FROM ids WHERE k = 'a_tag');
        INSERT INTO r(name, ok, detail) VALUES ('UPDATE directo para desconfirmar bloqueado', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('UPDATE directo para desconfirmar bloqueado', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    BEGIN
        UPDATE automations SET complexity = 'advanced' WHERE id = (SELECT v FROM ids WHERE k = 'a_tag');
        INSERT INTO r(name, ok, detail) VALUES ('UPDATE directo de complejidad bloqueado', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('UPDATE directo de complejidad bloqueado', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    RESET ROLE;
    -- Hoy authenticated solo tiene SELECT sobre automations; la guarda del trigger
    -- es una segunda capa por si alguien vuelve a conceder UPDATE.
    INSERT INTO r(name, ok, detail) VALUES ('authenticated no tiene UPDATE/INSERT sobre automations',
        NOT has_table_privilege('authenticated', 'public.automations', 'UPDATE')
        AND NOT has_table_privilege('authenticated', 'public.automations', 'INSERT'), NULL);
    -- La guarda actúa aunque exista el privilegio.
    GRANT UPDATE ON public.automations TO authenticated;
    SET LOCAL ROLE authenticated;
    BEGIN
        UPDATE automations SET company_id = (SELECT v FROM ids WHERE k = 'company_b') WHERE id = (SELECT v FROM ids WHERE k = 'a_tag');
        INSERT INTO r(name, ok, detail) VALUES ('guarda: con privilegio UPDATE tampoco cambia company_id', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('guarda: con privilegio UPDATE tampoco cambia company_id', SQLERRM LIKE '%solo se cambian con sus RPC%', left(SQLERRM, 90));
    END;
    BEGIN
        UPDATE automations SET complexity = 'advanced' WHERE id = (SELECT v FROM ids WHERE k = 'a_tag');
        INSERT INTO r(name, ok, detail) VALUES ('guarda: con privilegio UPDATE tampoco cambia la complejidad', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('guarda: con privilegio UPDATE tampoco cambia la complejidad', SQLERRM LIKE '%solo se cambian con sus RPC%', left(SQLERRM, 90));
    END;
    -- 260 (D1): en una confirmada, tampoco los demás campos (salvo Dirección).
    BEGIN
        UPDATE automations SET purpose = 'Prueba de campo libre' WHERE id = (SELECT v FROM ids WHERE k = 'a_tag');
        INSERT INTO r(name, ok, detail) VALUES ('guarda 260: el trabajador no cambia la ficha de una confirmada', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('guarda 260: el trabajador no cambia la ficha de una confirmada',
            SQLERRM LIKE '%solo Dirección puede cambiar sus datos%', left(SQLERRM, 90));
    END;
    RESET ROLE;
    REVOKE UPDATE ON public.automations FROM authenticated;
END $$;

-- ---------------------------------------------------------------------------
-- Solicitudes de cambio
-- ---------------------------------------------------------------------------
DO $$ DECLARE v_req public.automation_assignment_change_requests; v_req2 public.automation_assignment_change_requests; v_n int; BEGIN
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM request_automation_assignment_change((SELECT v FROM ids WHERE k = 'a_tag'), 'client', (SELECT v FROM ids WHERE k = 'company_b'), NULL, 'corto');
        INSERT INTO r(name, ok, detail) VALUES ('solicitud: motivo de menos de 10 caracteres rechazado', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('solicitud: motivo de menos de 10 caracteres rechazado', true, left(SQLERRM, 90));
    END;
    v_req := request_automation_assignment_change((SELECT v FROM ids WHERE k = 'a_tag'), 'client', (SELECT v FROM ids WHERE k = 'company_b'), NULL,
                                                  'La etiqueta del workflow era del cliente equivocado');
    INSERT INTO ids VALUES ('req1', v_req.id);
    INSERT INTO r(name, ok, detail) VALUES ('solicitud creada en pending con el origen guardado',
        v_req.status = 'pending' AND v_req.from_company_id = (SELECT v FROM ids WHERE k = 'company_a')
        AND v_req.from_project_id = (SELECT v FROM ids WHERE k = 'project_a'), NULL);
    BEGIN
        PERFORM request_automation_assignment_change((SELECT v FROM ids WHERE k = 'a_tag'), 'internal', NULL, NULL, 'Segunda solicitud a la vez');
        INSERT INTO r(name, ok, detail) VALUES ('no se pueden crear dos solicitudes pending', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('no se pueden crear dos solicitudes pending', true, left(SQLERRM, 90));
    END;
    BEGIN
        PERFORM approve_automation_assignment_change(v_req.id, NULL);
        INSERT INTO r(name, ok, detail) VALUES ('un trabajador sin Dirección no aprueba', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('un trabajador sin Dirección no aprueba', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    -- 260 (D1): el cambio de proyecto dentro del mismo cliente también se pide a Dirección.
    v_req2 := request_automation_assignment_change((SELECT v FROM ids WHERE k = 'a_unc'), 'client', (SELECT v FROM ids WHERE k = 'company_a'), (SELECT v FROM ids WHERE k = 'project_a'),
                                                   'Solo cambia el proyecto del mismo cliente');
    INSERT INTO r(name, ok, detail) VALUES ('mismo cliente, otro proyecto: se pide a Dirección (260)', v_req2.status = 'pending', NULL);
    PERFORM cancel_automation_assignment_change(v_req2.id);
    v_n := jsonb_array_length(list_automation_assignment_change_requests('pending'));
    INSERT INTO r(name, ok, detail) VALUES ('list_automation_assignment_change_requests devuelve la pendiente', v_n >= 1, v_n::text);
    RESET ROLE;

    INSERT INTO r(name, ok, detail) VALUES ('Dirección recibe la notificación de la solicitud',
        EXISTS (SELECT 1 FROM notifications WHERE user_id = (SELECT v FROM ids WHERE k = 'u_direction')
                AND metadata ->> 'request_id' = v_req.id::text), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('soporte (sin Dirección) no recibe la notificación',
        NOT EXISTS (SELECT 1 FROM notifications WHERE user_id = (SELECT v FROM ids WHERE k = 'u_support')
                    AND metadata ->> 'request_id' = v_req.id::text), NULL);

    -- Soporte no tiene automations.update
    PERFORM pg_temp.claims('u_support');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM cancel_automation_assignment_change(v_req.id);
        INSERT INTO r(name, ok, detail) VALUES ('otro trabajador no cancela la solicitud ajena', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('otro trabajador no cancela la solicitud ajena', true, left(SQLERRM, 90));
    END;
    RESET ROLE;

    -- Dirección aprueba
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    v_req := approve_automation_assignment_change(v_req.id, 'Comprobado con el cliente');
    RESET ROLE;
    INSERT INTO r(name, ok, detail) SELECT 'aprobación aplica el cambio y deja la asignación confirmada',
        a.company_id = (SELECT v FROM ids WHERE k = 'company_b') AND a.project_id IS NULL
        AND a.client_assignment_confirmed_by = (SELECT v FROM ids WHERE k = 'w_direction') AND v_req.status = 'approved', NULL
        FROM automations a WHERE a.id = (SELECT v FROM ids WHERE k = 'a_tag');
    INSERT INTO r(name, ok, detail) VALUES ('quien pidió el cambio recibe el aviso de la decisión',
        EXISTS (SELECT 1 FROM notifications WHERE user_id = (SELECT v FROM ids WHERE k = 'u_developer')
                AND metadata ->> 'event' = 'automation_assignment_change_approved'), NULL);
END $$;

DO $$ DECLARE v_req public.automation_assignment_change_requests; v_before public.automations; BEGIN
    -- Solicitud → rechazo: no cambia nada
    SELECT * INTO v_before FROM automations WHERE id = (SELECT v FROM ids WHERE k = 'a_unc');
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    v_req := request_automation_assignment_change((SELECT v FROM ids WHERE k = 'a_unc'), 'internal', NULL, NULL, 'Creo que en realidad es interna');
    RESET ROLE;
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM reject_automation_assignment_change(v_req.id, '');
        INSERT INTO r(name, ok, detail) VALUES ('rechazar exige nota', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('rechazar exige nota', true, left(SQLERRM, 90));
    END;
    v_req := reject_automation_assignment_change(v_req.id, 'Es del cliente, está en su contrato');
    RESET ROLE;
    INSERT INTO r(name, ok, detail) SELECT 'rechazo no cambia la automatización',
        a.scope = v_before.scope AND a.company_id = v_before.company_id
        AND a.client_assignment_confirmed_at = v_before.client_assignment_confirmed_at AND v_req.status = 'rejected', NULL
        FROM automations a WHERE a.id = v_before.id;

    -- Solicitud → cancelada por quien la creó
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    v_req := request_automation_assignment_change((SELECT v FROM ids WHERE k = 'a_unc'), 'internal', NULL, NULL, 'Otra vez, con más datos');
    v_req := cancel_automation_assignment_change(v_req.id);
    INSERT INTO r(name, ok, detail) VALUES ('quien la creó puede cancelarla', v_req.status = 'cancelled', NULL);
    -- Solicitud que queda obsoleta
    v_req := request_automation_assignment_change((SELECT v FROM ids WHERE k = 'a_unc'), 'internal', NULL, NULL, 'Tercera solicitud de prueba');
    RESET ROLE;
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM classify_automation((SELECT v FROM ids WHERE k = 'a_unc'), 'client', (SELECT v FROM ids WHERE k = 'company_b'), NULL);
    INSERT INTO r(name, ok, detail) SELECT 'Dirección cambia directamente una confirmada y queda en auditoría',
        a.company_id = (SELECT v FROM ids WHERE k = 'company_b')
        AND EXISTS (SELECT 1 FROM automation_events e WHERE e.automation_id = a.id AND e.event_type = 'reassigned_by_direction'), NULL
        FROM automations a WHERE a.id = (SELECT v FROM ids WHERE k = 'a_unc');
    BEGIN
        PERFORM approve_automation_assignment_change(v_req.id, NULL);
        INSERT INTO r(name, ok, detail) VALUES ('no se aprueba una solicitud cuyo origen cambió', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('no se aprueba una solicitud cuyo origen cambió', true, left(SQLERRM, 90));
    END;
    RESET ROLE;
END $$;

-- ---------------------------------------------------------------------------
-- Visibilidad para el cliente
-- ---------------------------------------------------------------------------
DO $$ DECLARE v_res jsonb; v_res2 jsonb; BEGIN
    -- Volvemos a dejar una visible y confirmada en la empresa A
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM classify_automation((SELECT v FROM ids WHERE k = 'a_tag'), 'client', (SELECT v FROM ids WHERE k = 'company_a'), NULL);
    RESET ROLE;
    PERFORM pg_temp.claims('u_client_a', 'aal1');
    SET LOCAL ROLE authenticated;
    v_res := get_client_service_overview();
    RESET ROLE;
    INSERT INTO r(name, ok, detail) VALUES ('confirmada y visible aparece al cliente',
        EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'automations') x WHERE (x ->> 'id')::uuid = (SELECT v FROM ids WHERE k = 'a_tag')), NULL);
    INSERT INTO r(name, ok, detail) VALUES ('auxiliar (client_visible = false) no aparece aunque esté confirmada',
        NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_res -> 'automations') x WHERE (x ->> 'id')::uuid = (SELECT v FROM ids WHERE k = 'a_aux')), NULL);

    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM set_automation_client_settings((SELECT v FROM ids WHERE k = 'a_tag'), false, DATE '2026-11-15', false);
        INSERT INTO r(name, ok, detail) VALUES ('trabajador no cambia la visibilidad de una confirmada (260)', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('trabajador no cambia la visibilidad de una confirmada (260)', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    RESET ROLE;
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM set_automation_client_settings((SELECT v FROM ids WHERE k = 'a_tag'), false, DATE '2026-11-15', false);
    RESET ROLE;
    PERFORM pg_temp.claims('u_client_a', 'aal1');
    SET LOCAL ROLE authenticated;
    v_res2 := get_client_service_overview();
    RESET ROLE;
    INSERT INTO r(name, ok, detail) VALUES ('client_visible = false la oculta al cliente',
        NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_res2 -> 'automations') x WHERE (x ->> 'id')::uuid = (SELECT v FROM ids WHERE k = 'a_tag')), NULL);
    INSERT INTO r(name, ok, detail) SELECT 'installed_on editable por Dirección', installed_on = DATE '2026-11-15', NULL
        FROM automations WHERE id = (SELECT v FROM ids WHERE k = 'a_tag');
END $$;

-- ---------------------------------------------------------------------------
-- Complejidad
-- ---------------------------------------------------------------------------
DO $$ DECLARE v_res jsonb; v_estado text; BEGIN
    PERFORM pg_temp.claims('u_developer');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM set_automation_complexity((SELECT v FROM ids WHERE k = 'a_aux'), 'professional', NULL);
        INSERT INTO r(name, ok, detail) VALUES ('trabajador no fija la complejidad de una confirmada (260)', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('trabajador no fija la complejidad de una confirmada (260)', SQLSTATE = '42501', left(SQLERRM, 90));
    END;
    RESET ROLE;
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    v_res := set_automation_complexity((SELECT v FROM ids WHERE k = 'a_aux'), 'professional', NULL);
    INSERT INTO r(name, ok, detail) VALUES ('Dirección fija la complejidad de una confirmada', (v_res ->> 'changed')::boolean, NULL);
    v_res := preview_automation_complexity_change((SELECT v FROM ids WHERE k = 'a_aux'), 'advanced');
    INSERT INTO r(name, ok, detail) VALUES ('preview_automation_complexity_change es solo lectura',
        v_res ->> 'proposed_complexity' = 'advanced' AND v_res ->> 'current_complexity' = 'professional', NULL);
    RESET ROLE;
    INSERT INTO r(name, ok, detail) SELECT 'el cambio queda en el historial',
        count(*) = 1 AND bool_and(to_complexity = 'professional' AND from_complexity IS NULL
                                  AND changed_by = (SELECT v FROM ids WHERE k = 'w_direction')), count(*)::text
        FROM automation_complexity_changes WHERE automation_id = (SELECT v FROM ids WHERE k = 'a_aux');

    -- Proyecto entregado: motivo obligatorio
    SELECT estado INTO v_estado FROM projects WHERE id = (SELECT v FROM ids WHERE k = 'project_a');
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    PERFORM classify_automation((SELECT v FROM ids WHERE k = 'a_aux'), 'client', (SELECT v FROM ids WHERE k = 'company_a'), (SELECT v FROM ids WHERE k = 'project_a'));
    RESET ROLE;
    PERFORM pg_temp.claims('u_direction');
    SET LOCAL ROLE authenticated;
    IF v_estado NOT IN ('Pendiente', 'Activo', 'Pausado') THEN
        BEGIN
            PERFORM set_automation_complexity((SELECT v FROM ids WHERE k = 'a_aux'), 'advanced', NULL);
            INSERT INTO r(name, ok, detail) VALUES ('proyecto entregado: el motivo es obligatorio', false, 'permitido');
        EXCEPTION WHEN OTHERS THEN
            INSERT INTO r(name, ok, detail) VALUES ('proyecto entregado: el motivo es obligatorio', true, left(SQLERRM, 90));
        END;
        PERFORM set_automation_complexity((SELECT v FROM ids WHERE k = 'a_aux'), 'advanced', 'Se añadió una integración con el ERP');
        INSERT INTO r(name, ok, detail) VALUES ('proyecto entregado: con motivo se acepta', true, v_estado);
    ELSE
        INSERT INTO r(name, ok, detail) VALUES ('proyecto entregado: (no hay proyecto entregado para probarlo)', true, v_estado);
    END IF;
    RESET ROLE;

    -- El cliente no puede cambiarla por ninguna RPC
    PERFORM pg_temp.claims('u_client_a', 'aal1');
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM set_automation_complexity((SELECT v FROM ids WHERE k = 'a_aux'), 'basic', 'Intento desde el cliente');
        INSERT INTO r(name, ok, detail) VALUES ('el cliente no cambia la complejidad', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('el cliente no cambia la complejidad', true, left(SQLERRM, 90));
    END;
    BEGIN
        PERFORM classify_automation((SELECT v FROM ids WHERE k = 'a_aux'), 'internal', NULL, NULL);
        INSERT INTO r(name, ok, detail) VALUES ('el cliente no clasifica', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('el cliente no clasifica', true, left(SQLERRM, 90));
    END;
    BEGIN
        PERFORM list_automation_assignment_change_requests(NULL);
        INSERT INTO r(name, ok, detail) VALUES ('el cliente no lista solicitudes', false, 'permitido');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('el cliente no lista solicitudes', true, left(SQLERRM, 90));
    END;
    INSERT INTO r(name, ok, detail) VALUES ('el cliente no lee el historial de complejidad ni las solicitudes por la API',
        NOT EXISTS (SELECT 1 FROM automation_complexity_changes) AND NOT EXISTS (SELECT 1 FROM automation_assignment_change_requests), NULL);
    BEGIN
        UPDATE automations SET complexity = 'basic' WHERE id = (SELECT v FROM ids WHERE k = 'a_aux');
        INSERT INTO r(name, ok, detail) SELECT 'el cliente no escribe automations', complexity = 'advanced' OR complexity = 'professional', 'sin filas'
            FROM automations WHERE id = (SELECT v FROM ids WHERE k = 'a_aux');
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO r(name, ok, detail) VALUES ('el cliente no escribe automations', true, left(SQLERRM, 90));
    END;
    RESET ROLE;

    -- Una nueva sincronización no toca complejidad, visibilidad ni confirmación
    PERFORM automation_ingest((SELECT v FROM ids WHERE k = 'conn'), jsonb_build_object(
        'batch_id', '44444444-bbbb-4bbb-8bbb-000000000002', 'kind', 'incremental',
        'workflows', jsonb_build_array(
            jsonb_build_object('external_id', 't235-aux', 'name', 'Gestor de errores', 'active', true, 'tags', jsonb_build_array()),
            jsonb_build_object('external_id', 't235-tag', 'name', 'Captación de leads', 'active', true, 'tags', jsonb_build_array('modira-auxiliar')))));
    INSERT INTO r(name, ok, detail) SELECT 'la sincronización no modifica complejidad, visibilidad ni confirmación',
        bool_and(CASE WHEN id = (SELECT v FROM ids WHERE k = 'a_aux') THEN complexity IS NOT NULL AND NOT client_visible
                      ELSE NOT client_visible END)   -- a_tag se ocultó a mano antes; la etiqueta no la vuelve a tocar
        AND bool_and(client_assignment_confirmed_at IS NOT NULL), NULL
        FROM automations WHERE id IN ((SELECT v FROM ids WHERE k = 'a_aux'), (SELECT v FROM ids WHERE k = 'a_tag'));
END $$;

SET LOCAL ROLE anon;
DO $$ BEGIN PERFORM list_automation_assignment_change_requests(NULL);
    INSERT INTO r(name, ok, detail) VALUES ('anónimo no ejecuta las RPC nuevas', false, 'permitido');
EXCEPTION WHEN OTHERS THEN INSERT INTO r(name, ok, detail) VALUES ('anónimo no ejecuta las RPC nuevas', true, left(SQLERRM, 80)); END $$;
RESET ROLE;

-- Ninguna función nueva es ejecutable por anon; las internas tampoco por authenticated.
INSERT INTO r(name, ok, detail)
SELECT 'permisos de EXECUTE de las funciones nuevas',
       bool_and(NOT has_function_privilege('anon', p.oid, 'execute'))
       AND bool_and(CASE WHEN p.proname IN ('notify_direction_workers', 'automation_validate_assignment_target',
                                            'automation_assignment_is_locked', 'automation_apply_assignment',
                                            'automations_guard_governed_columns')
                         THEN NOT has_function_privilege('authenticated', p.oid, 'execute') ELSE true END),
       string_agg(p.proname, ',')
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
WHERE p.proname IN ('notify_direction_workers', 'automation_validate_assignment_target', 'automation_assignment_is_locked',
                    'automation_apply_assignment', 'automations_guard_governed_columns', 'confirm_automation_assignment',
                    'set_automation_client_settings', 'request_automation_assignment_change', 'approve_automation_assignment_change',
                    'reject_automation_assignment_change', 'cancel_automation_assignment_change',
                    'list_automation_assignment_change_requests', 'set_automation_complexity', 'preview_automation_complexity_change');

SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
