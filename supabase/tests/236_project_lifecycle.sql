-- Pruebas de las migraciones 236 y 237: estados y transiciones del proyecto, entrega y
-- aceptación (plazos en días hábiles, pausa por incidencia, nuevo periodo limitado a lo
-- corregido, aceptación automática, uso real, reapertura), soporte por RPC, modalidad de
-- hosting, cierres, proyectos anteriores y activación del servicio con garantía.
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
        ('direction', '36363636-aaaa-4aaa-8aaa-000000000001'::uuid, true, NULL::uuid),
        ('developer', '36363636-aaaa-4aaa-8aaa-000000000002'::uuid, true, NULL),
        ('support',   '36363636-aaaa-4aaa-8aaa-000000000003'::uuid, true, NULL),
        ('client_a',  '36363636-aaaa-4aaa-8aaa-000000000004'::uuid, false, v_c1),
        ('client_b',  '36363636-aaaa-4aaa-8aaa-000000000005'::uuid, false, v_c2),
        ('client_d',  '36363636-aaaa-4aaa-8aaa-000000000006'::uuid, false, v_c4)
    ) t(role_code, uid, is_worker, company) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't236-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status, company_id)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't236-' || u.role_code || '@example.invalid', 'user', 'active', u.company)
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
-- 1. Estado de partida, días hábiles y permisos
-- -----------------------------------------------------------------------------
DO $$ BEGIN
    PERFORM pg_temp.t('ningún proyecto existente queda en un estado imposible',
        NOT EXISTS (SELECT 1 FROM projects WHERE estado NOT IN ('Pendiente','Activo','Pausado','Entregado','Aprobación pendiente','Aprobado','En servicio','Completado')
                    OR (closure_type IS NOT NULL AND estado <> 'Completado')
                    OR (estado IN ('Aprobación pendiente','Aprobado','En servicio') AND id NOT IN (SELECT v FROM ids))),
        (SELECT string_agg(estado || '=' || n, ', ') FROM (SELECT estado, count(*) n FROM projects GROUP BY 1) s));
    PERFORM pg_temp.t('días hábiles: 4/12 + 1 = 7/12 (fin de semana)', add_business_days('2026-12-04', 1) = '2026-12-07');
    PERFORM pg_temp.t('días hábiles: 4/12 + 3 = 10/12 (salta el 8, Inmaculada)', add_business_days('2026-12-04', 3) = '2026-12-10');
    PERFORM pg_temp.t('días hábiles: 4/12 + 10 = 21/12', add_business_days('2026-12-04', 10) = '2026-12-21');
    PERFORM pg_temp.t('días hábiles entre 4 y 10/12 = 4', business_days_between('2026-12-04', '2026-12-10') = 4);
    PERFORM pg_temp.t('un proyecto nuevo no nace con datos del ciclo',
        pg_temp.as_system(format('INSERT INTO projects (user_id, company_id, nombre, estado, hosting_tier) VALUES (%L, %L, %L, %L, %L) RETURNING id',
            pg_temp.id('u_client_a'), pg_temp.id('c1'), 't236 nuevo', 'Pendiente', 'basic')) LIKE 'err:%');
END $$;

INSERT INTO r(name, ok, detail)
SELECT 'anon no ejecuta ninguna RPC nueva; authenticated no ejecuta las internas',
       bool_and(NOT has_function_privilege('anon', p.oid, 'execute'))
       AND bool_and(CASE WHEN p.proname IN ('project_set_transition', 'projects_enforce_lifecycle', 'projects_log_status_transition',
                                            'notify_project_client_users', 'project_open_delivery_incidents', 'delivery_open_review_cycle',
                                            'delivery_try_resume', 'delivery_mark_approved', 'current_client_owns_project',
                                            'process_expired_delivery_acceptances', 'support_tickets_guard_reserved',
                                            'project_unpaid_invoices', 'project_existing_warranty', 'company_has_active_maintenance')
                         THEN NOT has_function_privilege('authenticated', p.oid, 'execute') ELSE true END),
       string_agg(p.proname, ',') FILTER (WHERE has_function_privilege('anon', p.oid, 'execute'))
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
WHERE p.proname IN ('project_set_transition', 'projects_enforce_lifecycle', 'projects_log_status_transition', 'notify_project_client_users',
                    'project_open_delivery_incidents', 'delivery_open_review_cycle', 'delivery_try_resume', 'delivery_mark_approved',
                    'current_client_owns_project', 'process_expired_delivery_acceptances', 'support_tickets_guard_reserved',
                    'project_unpaid_invoices', 'project_existing_warranty', 'company_has_active_maintenance',
                    'update_project_by_worker', 'set_business_holiday', 'delete_business_holiday', 'create_support_ticket',
                    'close_support_ticket', 'open_delivery_incident', 'withdraw_delivery_incident', 'resolve_delivery_incident',
                    'set_project_hosting_tier', 'preview_automation_complexity_change', 'deliver_project', 'reopen_project_delivery',
                    'accept_project_delivery', 'register_project_real_use_acceptance', 'complete_project', 'resolve_legacy_project',
                    'get_project_activation_preview', 'activate_project_service', 'list_legacy_projects');

INSERT INTO r(name, ok, detail)
SELECT 'tablas nuevas: RLS activa y sin escritura para authenticated',
       bool_and(c.relrowsecurity)
       AND bool_and(NOT has_table_privilege('authenticated', c.oid, 'INSERT') AND NOT has_table_privilege('authenticated', c.oid, 'UPDATE')
                    AND NOT has_table_privilege('authenticated', c.oid, 'DELETE')),
       string_agg(c.relname, ',')
FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace
  AND c.relname IN ('business_holidays', 'project_delivery_acceptances', 'support_ticket_events', 'project_hosting_tier_changes', 'project_service_activations');

-- -----------------------------------------------------------------------------
-- 2. Transiciones prohibidas y cambio de estado libre
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text;
BEGIN
    FOREACH v IN ARRAY ARRAY['Entregado', 'Aprobación pendiente', 'Aprobado', 'En servicio', 'Completado'] LOOP
        PERFORM pg_temp.t('update_project_by_worker no pasa a ' || v,
            pg_temp.as_user('u_direction', format('SELECT (update_project_by_worker(%L, NULL, %L, NULL)).estado', pg_temp.id('p1'), v)) LIKE 'err:%');
    END LOOP;
    v := pg_temp.as_claims('u_direction', format('UPDATE projects SET estado = %L WHERE id = %L RETURNING estado', 'Aprobado', pg_temp.id('p1')));
    PERFORM pg_temp.t('escritura directa en la tabla (sin RPC): Activo → Aprobado bloqueada', v LIKE 'err:%Transición%', v);
    v := pg_temp.as_claims('u_direction', format('UPDATE projects SET estado = %L WHERE id = %L RETURNING estado', 'Entregado', pg_temp.id('p1')));
    PERFORM pg_temp.t('escritura directa: Activo → Entregado bloqueada', v LIKE 'err:%Transición%', v);
    v := pg_temp.as_system(format('UPDATE projects SET hosting_tier = %L WHERE id = %L RETURNING hosting_tier', 'basic', pg_temp.id('p1')));
    PERFORM pg_temp.t('escritura directa de hosting_tier bloqueada', v LIKE 'err:%hosting%', v);
    v := pg_temp.as_system(format('UPDATE projects SET approval_method = %L WHERE id = %L RETURNING id', 'client', pg_temp.id('p1')));
    PERFORM pg_temp.t('escritura directa de approval_method bloqueada', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_developer', format('SELECT (update_project_by_worker(%L, NULL, %L, NULL)).estado', pg_temp.id('p1'), 'Pausado'));
    PERFORM pg_temp.t('Activo → Pausado con update_project_by_worker', v = 'ok:Pausado', v);
    v := pg_temp.as_user('u_developer', format('SELECT (update_project_by_worker(%L, NULL, %L, NULL)).estado', pg_temp.id('p1'), 'Activo'));
    PERFORM pg_temp.t('Pausado → Activo con alcance aceptado', v = 'ok:Activo', v);
    v := pg_temp.as_user('u_developer', format('SELECT (update_project_by_worker(%L, NULL, %L, NULL)).estado', pg_temp.id('p2'), 'Activo'));
    PERFORM pg_temp.t('Pendiente → Activo sin alcance aceptado sigue bloqueado (163)', v LIKE 'err:%alcance%', v);
    PERFORM pg_temp.t('activity_log registra project.status_changed',
        (SELECT count(*) FROM activity_log WHERE resource_id = pg_temp.id('p1') AND action = 'project.status_changed'
            AND metadata ->> 'to' IN ('Pausado', 'Activo') AND created_at >= now()) = 2);
END $$;

-- -----------------------------------------------------------------------------
-- 3. Modalidad de hosting
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text; p uuid := pg_temp.id('p1');
BEGIN
    v := pg_temp.as_user('u_developer', format('SELECT deliver_project(%L, NULL)::text', p));
    PERFORM pg_temp.t('no se entrega sin modalidad de hosting', v LIKE 'err:%modalidad%', v);
    v := pg_temp.as_user('u_support', format('SELECT set_project_hosting_tier(%L, %L, NULL)::text', p, 'basic'));
    PERFORM pg_temp.t('soporte (sin projects.update) no fija la modalidad', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_developer', format('SELECT set_project_hosting_tier(%L, %L, NULL)->>%L', p, 'basic', 'hosting_tier'));
    PERFORM pg_temp.t('primera fijación: cualquier trabajador con projects.update', v = 'ok:basic', v);
    v := pg_temp.as_user('u_developer', format('SELECT set_project_hosting_tier(%L, %L, %L)::text', p, 'professional', 'Cambio de prueba suficiente'));
    PERFORM pg_temp.t('después solo Dirección cambia la modalidad', v LIKE 'err:%Dirección%', v);
    v := pg_temp.as_user('u_direction', format('SELECT set_project_hosting_tier(%L, %L, NULL)::text', p, 'professional'));
    PERFORM pg_temp.t('Dirección necesita motivo para cambiarla', v LIKE 'err:%motivo%', v);
    v := pg_temp.as_user('u_direction', format('SELECT set_project_hosting_tier(%L, %L, %L)->>%L', p, 'professional', 'El cliente necesita más ejecuciones', 'changes_left_today'));
    PERFORM pg_temp.t('Dirección cambia la modalidad (1.º cambio del día)', v = 'ok:1', v);
    v := pg_temp.as_user('u_direction', format('SELECT set_project_hosting_tier(%L, %L, %L)->>%L', p, 'advanced', 'Segundo ajuste del mismo día', 'changes_left_today'));
    PERFORM pg_temp.t('2.º cambio del día permitido', v = 'ok:0', v);
    v := pg_temp.as_user('u_direction', format('SELECT set_project_hosting_tier(%L, %L, %L)::text', p, 'basic', 'Tercer ajuste del mismo día'));
    PERFORM pg_temp.t('3.er cambio del mismo día bloqueado', v LIKE 'err:%2 veces%', v);
    PERFORM pg_temp.t('historial: 1 fijación + 2 cambios, con estado del proyecto',
        (SELECT count(*) = 3 AND count(*) FILTER (WHERE from_tier IS NULL) = 1 AND bool_and(project_status_at_change = 'Activo')
         FROM project_hosting_tier_changes WHERE project_id = p));
    -- P4 y L1 para más adelante.
    PERFORM pg_temp.as_user('u_developer', format('SELECT set_project_hosting_tier(%L, %L, NULL)::text', pg_temp.id('p4'), 'none'));
END $$;

-- -----------------------------------------------------------------------------
-- 4. Entrega, incidencias y nuevo periodo limitado a lo corregido
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text; p uuid := pg_temp.id('p1'); a project_delivery_acceptances; t uuid; v_rem int; n int;
BEGIN
    PERFORM pg_temp.as_system(format('UPDATE projects SET change_requests_enabled = true, change_requests_deadline = now() + interval %L WHERE id = %L RETURNING id', '30 days', p));
    v := pg_temp.as_user('u_developer', format('SELECT deliver_project(%L, %L)->>%L', p, 'Primera entrega', 'estado'));
    PERFORM pg_temp.t('deliver_project: Activo → Aprobación pendiente', v = 'ok:Aprobación pendiente', v);
    PERFORM pg_temp.t('al entregar se cierra la ventana de solicitudes de cambio',
        (SELECT NOT change_requests_enabled AND delivered_at IS NOT NULL FROM projects WHERE id = p));
    PERFORM pg_temp.t('la entrega deja dos transiciones en activity_log (Activo → Entregado → Aprobación pendiente)',
        (SELECT count(*) FROM activity_log WHERE resource_id = p AND action = 'project.status_changed'
            AND metadata ->> 'via' = 'deliver') = 2);
    SELECT * INTO a FROM project_delivery_acceptances WHERE project_id = p AND status = 'pending';
    PERFORM pg_temp.t('ciclo abierto: 10 días hábiles, revisión completa, entrega n.º 1',
        a.review_business_days = 10 AND a.review_scope = 'full' AND a.delivery_number = 1
        AND a.deadline_on = add_business_days(madrid_today(), 10), a.deadline_on::text);
    PERFORM pg_temp.t('el plazo vence a las 23:59 (hora de Madrid) del último día hábil',
        to_char(a.deadline_at AT TIME ZONE 'Europe/Madrid', 'HH24:MI') = '23:59');
    PERFORM pg_temp.t('el cliente recibe el aviso de entrega',
        EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.id('u_client_a') AND metadata ->> 'dedup_key' = 'delivery_review_opened:' || a.id));
    PERFORM pg_temp.t('el aviso no se duplica',
        notify_project_client_users(p, 'x', 'y', '{}', 'delivery_review_opened:' || a.id) = 0);

    v := pg_temp.as_user('u_client_b', format('SELECT (accept_project_delivery(%L)).estado', p));
    PERFORM pg_temp.t('otro cliente no acepta la entrega', v LIKE 'err:%denegado%', v);
    v := pg_temp.as_user('u_client_b', format('SELECT (open_delivery_incident(%L, %L, %L)).id', p, 'Algo falla', 'Descripción suficientemente larga'));
    PERFORM pg_temp.t('otro cliente no abre incidencias en el proyecto', v LIKE 'err:%denegado%', v);
    v := pg_temp.as_user('u_direction', format('SELECT (complete_project(%L, %L, %L)).estado', p, 'finished', 'Cierre de prueba con motivo'));
    PERFORM pg_temp.t('no se completa un proyecto en Aprobación pendiente', v LIKE 'err:%Aprobación pendiente%', v);

    -- Simula que han pasado días: el plazo vence dentro de 3 días hábiles.
    UPDATE project_delivery_acceptances SET deadline_on = add_business_days(madrid_today(), 3),
        deadline_at = (add_business_days(madrid_today(), 3) + time '23:59') AT TIME ZONE 'Europe/Madrid' WHERE id = a.id;
    v_rem := business_days_between(madrid_today(), add_business_days(madrid_today(), 3));
    v := pg_temp.as_user('u_client_a', format('SELECT (open_delivery_incident(%L, %L, %L)).id', p, 'El formulario no envía', 'Al pulsar enviar no llega el correo de confirmación'));
    PERFORM pg_temp.t('el cliente abre una incidencia de entrega', v LIKE 'ok:%', v);
    t := substr(v, 4)::uuid; INSERT INTO ids VALUES ('t1', t);
    SELECT * INTO a FROM project_delivery_acceptances WHERE id = a.id;
    PERFORM pg_temp.t('la incidencia pausa el plazo y guarda los días hábiles restantes',
        a.status = 'paused' AND a.remaining_business_days_at_pause = v_rem, a.status || ' ' || a.remaining_business_days_at_pause || '/' || v_rem);
    PERFORM pg_temp.t('la incidencia es de categoría delivery_incident, prioridad alta, vinculada al ciclo',
        (SELECT category = 'delivery_incident' AND prioridad = 'alta' AND delivery_acceptance_id = a.id FROM support_tickets WHERE id = t));
    v := pg_temp.as_user('u_client_a', format('SELECT (accept_project_delivery(%L)).estado', p));
    PERFORM pg_temp.t('no se acepta con una incidencia abierta', v LIKE 'err:%incidencia%', v);
    v := pg_temp.as_user('u_direction', format('SELECT (register_project_real_use_acceptance(%L, %L)).estado', p, 'Lo usa en producción desde el lunes'));
    PERFORM pg_temp.t('no se registra uso real con una incidencia abierta', v LIKE 'err:%incidencia%', v);
    PERFORM pg_temp.t('el proceso horario no acepta un ciclo en pausa',
        (process_expired_delivery_acceptances() ->> 'auto_accepted')::int = 0
        AND (SELECT estado FROM projects WHERE id = p) = 'Aprobación pendiente');

    v := pg_temp.as_user('u_support', format('UPDATE support_tickets SET estado = %L WHERE id = %L RETURNING estado', 'cerrado', t));
    PERFORM pg_temp.t('soporte no cierra la incidencia de entrega con un UPDATE directo', v LIKE 'err:%Resolver%', v);
    v := pg_temp.as_user('u_support', format('SELECT (close_support_ticket(%L)).estado', t));
    PERFORM pg_temp.t('close_support_ticket rechaza las incidencias de entrega', v LIKE 'err:%Resolver%', v);
    v := pg_temp.as_user('u_developer', format('SELECT resolve_delivery_incident(%L, %L)::text', t, 'Corregido el envío'));
    PERFORM pg_temp.t('desarrollo (sin support.update) no resuelve incidencias', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_support', format('SELECT resolve_delivery_incident(%L, %L)->>%L', t, 'Corregido el SMTP: el correo de confirmación ya se envía', 'review_scope'));
    PERFORM pg_temp.t('al resolver la última incidencia se abre un periodo limitado a lo corregido', v = 'ok:correction', v);
    SELECT * INTO a FROM project_delivery_acceptances WHERE project_id = p AND status = 'pending';
    PERFORM pg_temp.t('duración = máx(días restantes, 5) días hábiles',
        a.review_business_days = GREATEST(v_rem, 5) AND a.deadline_on = add_business_days(madrid_today(), GREATEST(v_rem, 5)),
        a.review_business_days || ' días');
    PERFORM pg_temp.t('el nuevo periodo indica qué se revisa', a.review_subject LIKE '%El formulario no envía%SMTP%', a.review_subject);
    PERFORM pg_temp.t('el ciclo anterior queda sustituido y enlazado',
        (SELECT status = 'superseded' FROM project_delivery_acceptances WHERE id = a.previous_acceptance_id));
    PERFORM pg_temp.t('la resolución queda en el seguimiento visible para el cliente',
        EXISTS (SELECT 1 FROM support_ticket_events WHERE ticket_id = t AND event_type = 'resolution' AND visible_to_client));

    -- Segunda incidencia retirada por el cliente.
    v := pg_temp.as_user('u_client_a', format('SELECT (open_delivery_incident(%L, %L, %L)).id', p, 'Duda con el panel', 'No encuentro el informe semanal en el panel'));
    t := substr(v, 4)::uuid;
    v := pg_temp.as_user('u_client_a', format('SELECT withdraw_delivery_incident(%L)->>%L', t, 'review_resumed'));
    PERFORM pg_temp.t('el cliente retira su incidencia y el plazo se reanuda', v = 'ok:true', v);
    PERFORM pg_temp.t('incidencia retirada: resolution_type withdrawn_by_client',
        (SELECT resolution_type = 'withdrawn_by_client' AND estado = 'cerrado' FROM support_tickets WHERE id = t));
    SELECT count(*) INTO n FROM project_delivery_acceptances WHERE project_id = p AND status IN ('pending', 'paused');
    PERFORM pg_temp.t('siempre un único ciclo abierto por proyecto', n = 1);
END $$;

-- -----------------------------------------------------------------------------
-- 5. Reapertura, segunda entrega y aceptación por uso real
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text; p uuid := pg_temp.id('p1'); a project_delivery_acceptances;
BEGIN
    v := pg_temp.as_user('u_developer', format('SELECT (reopen_project_delivery(%L, %L)).estado', p, 'corto'));
    PERFORM pg_temp.t('reabrir exige motivo', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_developer', format('SELECT (reopen_project_delivery(%L, %L)).estado', p, 'Hay que rehacer el flujo de altas completo'));
    PERFORM pg_temp.t('reopen_project_delivery: Aprobación pendiente → Activo (con alcance aceptado)', v = 'ok:Activo', v);
    PERFORM pg_temp.t('reabrir deja el ciclo sustituido y ninguno abierto',
        NOT EXISTS (SELECT 1 FROM project_delivery_acceptances WHERE project_id = p AND status IN ('pending', 'paused')));
    v := pg_temp.as_user('u_developer', format('SELECT deliver_project(%L, NULL)->>%L', p, 'delivery_number'));
    PERFORM pg_temp.t('la nueva entrega abre un ciclo completo (entrega n.º 2)', v = 'ok:2', v);
    SELECT * INTO a FROM project_delivery_acceptances WHERE project_id = p AND status = 'pending';
    PERFORM pg_temp.t('ciclo completo de 10 días hábiles tras rehacer', a.review_scope = 'full' AND a.review_business_days = 10);
    v := pg_temp.as_user('u_developer', format('SELECT (register_project_real_use_acceptance(%L, %L)).estado', p, 'Lo usa en producción desde el lunes'));
    PERFORM pg_temp.t('solo Dirección registra el uso real', v LIKE 'err:%Dirección%', v);
    v := pg_temp.as_user('u_direction', format('SELECT (register_project_real_use_acceptance(%L, %L)).estado', p, 'corto'));
    PERFORM pg_temp.t('el uso real exige motivo', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_direction', format('SELECT (register_project_real_use_acceptance(%L, %L)).approval_method', p, 'Factura ya con el sistema desde el día 2, consta por correo'));
    PERFORM pg_temp.t('uso real: Aprobado con approval_method direction_real_use', v = 'ok:direction_real_use', v);
    PERFORM pg_temp.t('el cliente es avisado de la aceptación por uso real',
        EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.id('u_client_a') AND metadata ->> 'event' = 'project_delivery_accepted_real_use'));
    PERFORM pg_temp.t('el ciclo queda aceptado con el trabajador y el motivo',
        (SELECT status = 'accepted' AND accepted_by_worker_id = pg_temp.id('w_direction') AND decision_reason IS NOT NULL
         FROM project_delivery_acceptances WHERE id = a.id));
END $$;

-- -----------------------------------------------------------------------------
-- 6. Aceptación expresa del cliente, recordatorios y aceptación automática (P4)
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text; p uuid := pg_temp.id('p4'); a project_delivery_acceptances; j jsonb;
BEGIN
    v := pg_temp.as_user('u_developer', format('SELECT deliver_project(%L, NULL)->>%L', p, 'estado'));
    PERFORM pg_temp.t('P4 entregado', v = 'ok:Aprobación pendiente', v);
    SELECT * INTO a FROM project_delivery_acceptances WHERE project_id = p AND status = 'pending';
    -- Último día del plazo.
    UPDATE project_delivery_acceptances SET deadline_on = madrid_today(),
        deadline_at = GREATEST((madrid_today() + time '23:59') AT TIME ZONE 'Europe/Madrid', now() + interval '1 minute') WHERE id = a.id;
    j := process_expired_delivery_acceptances();
    PERFORM pg_temp.t('recordatorio del último día enviado',
        EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.id('u_client_d') AND metadata ->> 'dedup_key' = 'delivery_reminder_last:' || a.id), j::text);
    PERFORM process_expired_delivery_acceptances();
    PERFORM pg_temp.t('el recordatorio no se repite en la siguiente ejecución',
        (SELECT count(*) FROM notifications WHERE user_id = pg_temp.id('u_client_d') AND metadata ->> 'dedup_key' = 'delivery_reminder_last:' || a.id) = 1);
    -- Vencido.
    UPDATE project_delivery_acceptances SET deadline_on = madrid_today() - 1, deadline_at = now() - interval '1 hour' WHERE id = a.id;
    v := pg_temp.as_user('u_client_d', format('SELECT (open_delivery_incident(%L, %L, %L)).id', p, 'Tarde', 'Intento abrir incidencia tras el plazo'));
    PERFORM pg_temp.t('no se abre una incidencia con el plazo vencido', v LIKE 'err:%plazo%', v);
    v := pg_temp.as_system('SELECT process_expired_delivery_acceptances()->>''auto_accepted''');
    PERFORM pg_temp.t('pg_cron (sin usuario) acepta la entrega vencida', v <> 'ok:0' AND v LIKE 'ok:%', v);
    PERFORM pg_temp.t('aceptación automática: Aprobado, approval_method automatic, ciclo auto_accepted con motivo',
        (SELECT estado = 'Aprobado' AND approval_method = 'automatic' FROM projects WHERE id = p)
        AND (SELECT status = 'auto_accepted' AND auto_reason IS NOT NULL FROM project_delivery_acceptances WHERE id = a.id));
    PERFORM pg_temp.t('segunda ejecución no hace nada (idempotente)',
        NOT EXISTS (SELECT 1 FROM project_delivery_acceptances WHERE project_id = p AND status = 'pending')
        AND (SELECT count(*) FROM notifications WHERE metadata ->> 'dedup_key' = 'delivery_accepted:' || a.id) =
            (SELECT count(*) FROM profiles WHERE company_id = pg_temp.id('c4') AND status = 'active'
                AND NOT EXISTS (SELECT 1 FROM workers w WHERE w.auth_user_id = profiles.id)));
    PERFORM pg_temp.t('Dirección recibe el aviso de proyecto aprobado pendiente de activar',
        EXISTS (SELECT 1 FROM notifications n JOIN workers w ON w.auth_user_id = n.user_id
                WHERE w.id = pg_temp.id('w_direction') AND n.metadata ->> 'event' = 'project_approved' AND (n.metadata ->> 'project_id')::uuid = p));
    PERFORM pg_temp.t('el cron de aceptación está programado',
        EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'modira-delivery-acceptance' AND schedule = '7 * * * *'));
END $$;

-- -----------------------------------------------------------------------------
-- 7. Soporte por RPC
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text;
BEGIN
    v := pg_temp.as_user('u_client_a', format('INSERT INTO support_tickets (user_id, company_id, titulo, descripcion, prioridad) VALUES (%L, %L, %L, %L, %L) RETURNING id',
        pg_temp.id('u_client_a'), pg_temp.id('c1'), 'Directo', 'Inserción directa no permitida', 'urgente'));
    PERFORM pg_temp.t('el cliente ya no inserta tickets directamente', v LIKE 'err:%permission%', v);
    v := pg_temp.as_user('u_client_a', 'SELECT row_to_json(create_support_ticket(''No puedo entrar'', ''Me da error al iniciar sesión desde el móvil''))::text');
    PERFORM pg_temp.t('create_support_ticket: prioridad normal, abierto, general y su propia empresa',
        v LIKE 'ok:%' AND (substr(v, 4)::jsonb ->> 'prioridad') = 'normal' AND (substr(v, 4)::jsonb ->> 'estado') = 'abierto'
        AND (substr(v, 4)::jsonb ->> 'category') = 'general' AND (substr(v, 4)::jsonb ->> 'company_id')::uuid = pg_temp.id('c1'), v);
    v := pg_temp.as_user('u_direction', 'SELECT (create_support_ticket(''Prueba'', ''Un trabajador no usa esta vía''))::text');
    PERFORM pg_temp.t('un trabajador no crea tickets de cliente', v LIKE 'err:%denegado%', v);
    v := pg_temp.as_user('u_client_a', 'SELECT (create_support_ticket(''x'', ''corto''))::text');
    PERFORM pg_temp.t('create_support_ticket valida asunto y descripción', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_client_b', format('SELECT count(*)::text FROM support_ticket_events WHERE ticket_id = %L', pg_temp.id('t1')));
    PERFORM pg_temp.t('otro cliente no ve el seguimiento de la incidencia', v = 'ok:0', v);
    v := pg_temp.as_user('u_client_a', format('SELECT count(*)::text FROM support_ticket_events WHERE ticket_id = %L', pg_temp.id('t1')));
    PERFORM pg_temp.t('el cliente ve el seguimiento de su incidencia', v <> 'ok:0' AND v LIKE 'ok:%', v);
    v := pg_temp.as_user('u_client_a', format('SELECT count(*)::text FROM project_delivery_acceptances WHERE project_id = %L', pg_temp.id('p1')));
    PERFORM pg_temp.t('el cliente ve los ciclos de aceptación de su proyecto', v <> 'ok:0' AND v LIKE 'ok:%', v);
    v := pg_temp.as_user('u_client_b', format('SELECT count(*)::text FROM project_delivery_acceptances WHERE project_id = %L', pg_temp.id('p1')));
    PERFORM pg_temp.t('otro cliente no los ve', v = 'ok:0', v);
END $$;

-- -----------------------------------------------------------------------------
-- 8. Activación del servicio y garantía (P1, aprobado por uso real)
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text; p uuid := pg_temp.id('p1'); j jsonb; c service_coverages;
BEGIN
    v := pg_temp.as_user('u_developer', format('SELECT activate_project_service(%L, NULL, NULL)::text', p));
    PERFORM pg_temp.t('solo Dirección activa el servicio', v LIKE 'err:%Dirección%', v);
    v := pg_temp.as_user('u_developer', format('SELECT (update_project_by_worker(%L, NULL, %L, NULL)).estado', p, 'En servicio'));
    PERFORM pg_temp.t('update_project_by_worker no activa el servicio', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_direction', format('SELECT get_project_activation_preview(%L)::text', p));
    j := substr(v, 4)::jsonb;
    PERFORM pg_temp.t('vista previa: activable, garantía hasta hoy + 89', (j ->> 'can_activate')::boolean
        AND (j ->> 'warranty_ends_on')::date = madrid_today() + 89 AND NOT (j ->> 'reason_required')::boolean, v);
    v := pg_temp.as_user('u_direction', format('SELECT activate_project_service(%L, NULL, %L)::text', p, 'Activación de prueba'));
    j := substr(v, 4)::jsonb;
    PERFORM pg_temp.t('activate_project_service: En servicio', (SELECT estado FROM projects WHERE id = p) = 'En servicio', v);
    SELECT * INTO c FROM service_coverages WHERE id = (j ->> 'warranty_coverage_id')::uuid;
    PERFORM pg_temp.t('garantía: origen project_activation, 90 días naturales, activa',
        c.coverage_type = 'warranty' AND c.origin = 'project_activation' AND c.starts_on = madrid_today()
        AND c.ends_on = madrid_today() + 89 AND c.status = 'active' AND c.project_id = p,
        c.starts_on || '→' || c.ends_on);
    PERFORM pg_temp.t('la garantía indica el motivo «Activación del servicio del proyecto»',
        c.status_reason = 'Activación del servicio del proyecto', c.status_reason);
    PERFORM pg_temp.t('la garantía cubre el proyecto (elemento project)',
        EXISTS (SELECT 1 FROM service_coverage_items WHERE coverage_id = c.id AND item_type = 'project' AND project_id = p));
    PERFORM pg_temp.t('la garantía tiene periodos y evento de creación',
        EXISTS (SELECT 1 FROM service_coverage_events WHERE coverage_id = c.id));
    PERFORM pg_temp.t('activación registrada con la modalidad y el estado de facturación del hosting',
        (SELECT hosting_tier_snapshot = 'advanced' AND hosting_billing_status IN ('included_in_maintenance', 'pending_setup')
                AND approval_method_snapshot = 'direction_real_use'
         FROM project_service_activations WHERE project_id = p));
    v := pg_temp.as_user('u_direction', format('SELECT activate_project_service(%L, NULL, NULL)->>%L', p, 'already_active'));
    PERFORM pg_temp.t('activar de nuevo es idempotente', v = 'ok:true', v);
    PERFORM pg_temp.t('una sola garantía de activación por proyecto',
        (SELECT count(*) FROM service_coverages WHERE project_id = p AND origin = 'project_activation') = 1);
    PERFORM pg_temp.t('el cliente recibe el aviso de servicio activo',
        EXISTS (SELECT 1 FROM notifications WHERE user_id = pg_temp.id('u_client_a') AND metadata ->> 'dedup_key' = 'service_activated:' || p));
    v := pg_temp.as_user('u_direction', format('SELECT set_project_hosting_tier(%L, %L, %L)::text', p, 'basic', 'Tercer cambio del día en servicio'));
    PERFORM pg_temp.t('el límite de 2 cambios por día también aplica En servicio', v LIKE 'err:%2 veces%', v);

    -- Cierre como terminado y Completado terminal.
    v := pg_temp.as_user('u_direction', format('SELECT (complete_project(%L, %L, %L)).closure_type', p, 'finished', 'Contrato finalizado de mutuo acuerdo'));
    PERFORM pg_temp.t('En servicio → Completado (finished) por Dirección', v = 'ok:finished', v);
    v := pg_temp.as_claims('u_direction', format('UPDATE projects SET estado = %L WHERE id = %L RETURNING estado', 'Activo', pg_temp.id('p1')));
    PERFORM pg_temp.t('Completado es terminal', v LIKE 'err:%Transición%', v);
    PERFORM pg_temp.t('el cierre queda en activity_log con el motivo',
        EXISTS (SELECT 1 FROM activity_log WHERE resource_id = p AND action = 'project.status_changed'
                AND metadata ->> 'to' = 'Completado' AND metadata ->> 'reason' LIKE 'Contrato finalizado%'));
END $$;

-- -----------------------------------------------------------------------------
-- 9. Cancelación y proyectos anteriores al ciclo
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text; j jsonb;
BEGIN
    v := pg_temp.as_user('u_developer', format('SELECT (complete_project(%L, %L, %L)).estado', pg_temp.id('p2'), 'cancelled', 'El cliente desiste del proyecto'));
    PERFORM pg_temp.t('solo Dirección cancela', v LIKE 'err:%Dirección%', v);
    v := pg_temp.as_user('u_direction', format('SELECT (complete_project(%L, %L, %L)).estado', pg_temp.id('p2'), 'cancelled', ''));
    PERFORM pg_temp.t('cancelar exige motivo', v LIKE 'err:%motivo%', v);
    v := pg_temp.as_user('u_direction', format('SELECT (complete_project(%L, %L, %L)).closure_type', pg_temp.id('p2'), 'cancelled', 'El cliente desiste del proyecto'));
    PERFORM pg_temp.t('Pendiente → Completado (cancelled)', v = 'ok:cancelled', v);

    v := pg_temp.as_user('u_direction', 'SELECT string_agg(project_id::text, '','') FROM list_legacy_projects()');
    PERFORM pg_temp.t('lista de proyectos anteriores: Entregado y Completado sin tipo de cierre',
        v LIKE '%' || pg_temp.id('l1') || '%' AND v LIKE '%' || pg_temp.id('l2') || '%' AND v LIKE '%' || pg_temp.id('l3') || '%'
        AND v NOT LIKE '%' || pg_temp.id('p2') || '%', v);
    v := pg_temp.as_user('u_developer', 'SELECT count(*)::text FROM list_legacy_projects()');
    PERFORM pg_temp.t('la lista es solo para Dirección', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_developer', format('SELECT (resolve_legacy_project(%L, %L, %L)).estado', pg_temp.id('l1'), 'approve', 'Entregado y en uso desde 2025'));
    PERFORM pg_temp.t('solo Dirección resuelve proyectos anteriores', v LIKE 'err:%Dirección%', v);
    v := pg_temp.as_user('u_direction', format('SELECT (resolve_legacy_project(%L, %L, %L)).approval_method', pg_temp.id('l1'), 'approve', 'Entregado y en uso desde 2025'));
    PERFORM pg_temp.t('«Dar por aprobado»: Entregado → Aprobado (direction_legacy)', v = 'ok:direction_legacy', v);
    v := pg_temp.as_user('u_direction', format('SELECT (resolve_legacy_project(%L, %L, %L)).closure_type', pg_temp.id('l2'), 'complete', 'Proyecto antiguo ya terminado'));
    PERFORM pg_temp.t('«Completar»: Entregado → Completado (finished)', v = 'ok:finished', v);
    v := pg_temp.as_user('u_direction', format('SELECT (resolve_legacy_project(%L, %L, %L)).estado', pg_temp.id('l3'), 'approve', 'Sigue en servicio aunque figuraba completado'));
    PERFORM pg_temp.t('Completado sin tipo de cierre → Aprobado (direction_legacy)', v = 'ok:Aprobado', v);
    v := pg_temp.as_user('u_direction', format('SELECT (resolve_legacy_project(%L, %L, %L)).estado', pg_temp.id('p2'), 'approve', 'No debería poder hacerse'));
    PERFORM pg_temp.t('un proyecto ya cerrado con tipo no se reabre como antiguo', v LIKE 'err:%', v);

    -- Activación con facturas pendientes (L1 tiene facturas sin pagar).
    v := pg_temp.as_user('u_direction', format('SELECT activate_project_service(%L, NULL, NULL)::text', pg_temp.id('l1')));
    PERFORM pg_temp.t('sin modalidad no se activa', v LIKE 'err:%modalidad%', v);
    PERFORM pg_temp.as_user('u_developer', format('SELECT set_project_hosting_tier(%L, %L, NULL)::text', pg_temp.id('l1'), 'basic'));
    v := pg_temp.as_user('u_direction', format('SELECT get_project_activation_preview(%L)::text', pg_temp.id('l1')));
    j := substr(v, 4)::jsonb;
    PERFORM pg_temp.t('la vista previa muestra las facturas sin pagar y pide motivo',
        jsonb_array_length(j -> 'unpaid_invoices') > 0 AND (j ->> 'reason_required')::boolean, jsonb_array_length(j -> 'unpaid_invoices')::text);
    v := pg_temp.as_user('u_direction', format('SELECT activate_project_service(%L, NULL, NULL)::text', pg_temp.id('l1')));
    PERFORM pg_temp.t('con facturas sin pagar exige motivo', v LIKE 'err:%factura%', v);
    v := pg_temp.as_user('u_direction', format('SELECT activate_project_service(%L, %L, NULL)->>%L', pg_temp.id('l1'), 'Pago aplazado acordado con el cliente', 'already_active'));
    PERFORM pg_temp.t('activación con facturas pendientes y motivo', v = 'ok:false', v);
    PERFORM pg_temp.t('la activación guarda las facturas y el motivo',
        (SELECT jsonb_array_length(unpaid_invoices) = jsonb_array_length(j -> 'unpaid_invoices') AND unpaid_invoices_reason LIKE 'Pago aplazado%'
         FROM project_service_activations WHERE project_id = pg_temp.id('l1')));
    v := pg_temp.as_user('u_direction', format('SELECT set_project_hosting_tier(%L, %L, %L)->>%L', pg_temp.id('l1'), 'professional', 'Sube de modalidad ya en servicio', 'pending_billing'));
    PERFORM pg_temp.t('cambiar la modalidad En servicio queda pendiente de facturación', v = 'ok:true', v);
END $$;

-- «Sin hosting» (P4, aprobado automáticamente): también tiene garantía.
DO $$
DECLARE v text; j jsonb;
BEGIN
    v := pg_temp.as_user('u_direction', format('SELECT activate_project_service(%L, NULL, NULL)::text', pg_temp.id('p4')));
    j := substr(v, 4)::jsonb;
    PERFORM pg_temp.t('«Sin hosting»: se activa con garantía de 90 días y hosting no aplicable',
        j ->> 'hosting_billing_status' = 'not_applicable'
        AND (SELECT ends_on - starts_on = 89 FROM service_coverages WHERE id = (j ->> 'warranty_coverage_id')::uuid), v);
END $$;

-- -----------------------------------------------------------------------------
-- 10. Estado final coherente
-- -----------------------------------------------------------------------------
DO $$ BEGIN
    PERFORM pg_temp.t('ningún proyecto queda en un estado imposible al terminar',
        NOT EXISTS (SELECT 1 FROM projects WHERE
            (estado = 'Aprobado' AND (approved_at IS NULL OR approval_method IS NULL))
            OR (estado = 'En servicio' AND (in_service_at IS NULL OR NOT EXISTS (SELECT 1 FROM project_service_activations s WHERE s.project_id = projects.id)))
            OR (estado = 'Aprobación pendiente' AND NOT EXISTS (SELECT 1 FROM project_delivery_acceptances a WHERE a.project_id = projects.id AND a.status IN ('pending', 'paused')))
            OR (closure_type IS NOT NULL AND estado <> 'Completado')));
    PERFORM pg_temp.t('ningún contrato de mantenimiento ha cambiado',
        (SELECT h FROM mc_before) IS NOT DISTINCT FROM
        (SELECT md5(string_agg(row_to_json(mc)::text, '' ORDER BY mc.id)) FROM public.maintenance_contracts mc));
END $$;

SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
