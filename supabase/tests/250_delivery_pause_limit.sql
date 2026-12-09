-- Pruebas de la migración 250: retirada de incidencias sin mínimo de 5 días y límite de
-- pausas del plazo de aceptación por entrega.
-- Se ejecutan SIEMPRE dentro de una transacción con ROLLBACK (e2e/scripts/sql-tests.mjs o
-- security-audit/tests/dryrun.mjs). Crean su propia empresa, usuarios (@example.invalid)
-- y proyecto, así que no dependen de los datos existentes.
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
GRANT ALL ON ids TO authenticated, anon;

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
-- Abre una incidencia como el cliente y devuelve su id.
CREATE FUNCTION pg_temp.incident(p_title text) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
    v := pg_temp.as_user('u_client', format('SELECT (open_delivery_incident(%L, %L, %L)).id',
        pg_temp.id('p'), p_title, 'Descripción de la incidencia de prueba de la 250'));
    IF v NOT LIKE 'ok:%' THEN RAISE EXCEPTION 'open_delivery_incident: %', v; END IF;
    RETURN substr(v, 4)::uuid;
END;
$$;
CREATE FUNCTION pg_temp.open_cycle() RETURNS public.project_delivery_acceptances LANGUAGE sql AS $$
    SELECT * FROM public.project_delivery_acceptances WHERE project_id = pg_temp.id('p') AND status IN ('pending', 'paused');
$$;
-- Simula el paso del tiempo: el plazo del ciclo abierto vence dentro de p_days días hábiles.
CREATE FUNCTION pg_temp.deadline_in(p_days integer) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE d date := public.add_business_days(public.madrid_today(), p_days);
BEGIN
    UPDATE public.project_delivery_acceptances SET deadline_on = d, deadline_at = (d + time '23:59') AT TIME ZONE 'Europe/Madrid'
    WHERE project_id = pg_temp.id('p') AND status = 'pending';
    RETURN public.business_days_between(public.madrid_today(), d);
END;
$$;

-- -----------------------------------------------------------------------------
-- Datos: empresa, cliente, Dirección, Desarrollo y Soporte; proyecto Activo.
-- -----------------------------------------------------------------------------
DO $$
DECLARE u record; v_id uuid;
    v_company uuid := '25025025-0000-4000-8000-0000000000c0';
    v_project uuid := '25025025-0000-4000-8000-0000000000a0';
BEGIN
    SET LOCAL session_replication_role = replica;
    INSERT INTO companies (id, company_code, company_name, legal_name, cif_vat, address, postal_code, city, country, is_active)
    VALUES (v_company, 'CLI-25025025000000000000000000000', 'T250 Empresa', 'T250 Empresa SL', 'B25025025', 'Calle Prueba 250', '28001', 'Madrid', 'ES', true);
    FOR u IN SELECT * FROM (VALUES
        ('direction', '25025025-aaaa-4aaa-8aaa-000000000001'::uuid, true, NULL::uuid),
        ('developer', '25025025-aaaa-4aaa-8aaa-000000000002'::uuid, true, NULL),
        ('support',   '25025025-aaaa-4aaa-8aaa-000000000003'::uuid, true, NULL),
        ('client',    '25025025-aaaa-4aaa-8aaa-000000000004'::uuid, false, v_company)
    ) t(role_code, uid, is_worker, company) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't250-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status, company_id)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't250-' || u.role_code || '@example.invalid', 'user', 'active', u.company)
        ON CONFLICT (id) DO UPDATE SET status = 'active', company_id = EXCLUDED.company_id;
        IF u.is_worker THEN
            INSERT INTO workers (auth_user_id, display_name, is_active) VALUES (u.uid, 'Prueba ' || u.role_code, true) RETURNING id INTO v_id;
            INSERT INTO worker_role_assignments (worker_auth_user_id, role_id) SELECT u.uid, id FROM worker_roles WHERE code = u.role_code;
            INSERT INTO ids VALUES ('w_' || u.role_code, v_id);
        END IF;
        INSERT INTO ids VALUES ('u_' || u.role_code, u.uid);
    END LOOP;
    INSERT INTO projects (id, user_id, company_id, nombre, estado)
    VALUES (v_project, pg_temp.id('u_client'), v_company, 'T250 proyecto', 'Activo');
    INSERT INTO ids VALUES ('c', v_company), ('p', v_project);
    SET LOCAL session_replication_role = origin;
END $$;

-- -----------------------------------------------------------------------------
-- 1. Funciones nuevas y permisos
-- -----------------------------------------------------------------------------
DO $$ BEGIN
    PERFORM pg_temp.t('delivery_max_pauses() = 3', public.delivery_max_pauses() = 3);
    PERFORM pg_temp.t('authenticated no ejecuta delivery_max_pauses ni delivery_pause_count',
        NOT has_function_privilege('authenticated', 'public.delivery_max_pauses()', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.delivery_pause_count(uuid, integer)', 'EXECUTE'));
    PERFORM pg_temp.t('anon no ejecuta delivery_pause_count',
        NOT has_function_privilege('anon', 'public.delivery_pause_count(uuid, integer)', 'EXECUTE'));
    PERFORM pg_temp.t('delivery_try_resume sigue sin EXECUTE para authenticated',
        NOT has_function_privilege('authenticated', 'public.delivery_try_resume(uuid)', 'EXECUTE'));
    PERFORM pg_temp.t('open_delivery_incident y get_client_pending_deliveries: authenticated sí, anon no',
        has_function_privilege('authenticated', 'public.open_delivery_incident(uuid, text, text)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.open_delivery_incident(uuid, text, text)', 'EXECUTE')
        AND has_function_privilege('authenticated', 'public.get_client_pending_deliveries()', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.get_client_pending_deliveries()', 'EXECUTE'));
    PERFORM pg_temp.t('las funciones cambiadas tienen search_path fijo',
        (SELECT bool_and(p.proconfig IS NOT NULL AND array_to_string(p.proconfig, ',') LIKE '%search_path%')
         FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
           AND p.proname IN ('delivery_max_pauses', 'delivery_pause_count', 'delivery_try_resume',
                             'open_delivery_incident', 'get_client_pending_deliveries')));
END $$;

-- -----------------------------------------------------------------------------
-- 2. Entrega y primera pausa retirada por el cliente: sin mínimo de 5 días
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text; a project_delivery_acceptances; t uuid; v_rem int; v_old_deadline date;
BEGIN
    v := pg_temp.as_user('u_developer', format('SELECT set_project_hosting_tier(%L, %L, NULL)::text', pg_temp.id('p'), 'basic'));
    PERFORM pg_temp.t('preparación: modalidad de hosting fijada', (SELECT hosting_tier = 'basic' FROM projects WHERE id = pg_temp.id('p')), v);
    v := pg_temp.as_user('u_developer', format('SELECT deliver_project(%L, %L)->>%L', pg_temp.id('p'), 'Entrega de la prueba 250', 'estado'));
    PERFORM pg_temp.t('preparación: entrega → Aprobación pendiente', v = 'ok:Aprobación pendiente', v);

    v_rem := pg_temp.deadline_in(2);
    v_old_deadline := (pg_temp.open_cycle()).deadline_on;
    PERFORM pg_temp.t('sin pausas todavía', delivery_pause_count(pg_temp.id('p'), 1) = 0);
    t := pg_temp.incident('Primera duda');
    a := pg_temp.open_cycle();
    PERFORM pg_temp.t('1.ª incidencia: el plazo se pausa y guarda los días que quedaban',
        a.status = 'paused' AND a.remaining_business_days_at_pause = v_rem, a.status || ' ' || a.remaining_business_days_at_pause || '/' || v_rem);
    PERFORM pg_temp.t('1.ª incidencia: cuenta como 1 pausa', delivery_pause_count(pg_temp.id('p'), 1) = 1);
    PERFORM pg_temp.t('1.ª incidencia: el aviso al trabajador dice que el plazo queda en pausa',
        EXISTS (SELECT 1 FROM notifications WHERE metadata ->> 'ticket_id' = t::text AND metadata ->> 'event' = 'delivery_incident_opened'
                AND mensaje LIKE '%queda en pausa%' AND (metadata ->> 'deadline_paused')::boolean));

    v := pg_temp.as_user('u_client', format('SELECT withdraw_delivery_incident(%L)->>%L', t, 'review_resumed'));
    PERFORM pg_temp.t('el cliente retira su incidencia y el plazo se reanuda', v = 'ok:true', v);
    a := pg_temp.open_cycle();
    PERFORM pg_temp.t('retirada por el cliente: continúa con los días que quedaban, sin mínimo de 5',
        a.status = 'pending' AND a.review_business_days = GREATEST(v_rem, 1)
        AND a.deadline_on = add_business_days(madrid_today(), GREATEST(v_rem, 1)),
        a.review_business_days || ' días (quedaban ' || v_rem || ')');
    PERFORM pg_temp.t('retirada por el cliente: la revisión sigue siendo completa (no hay correcciones)',
        a.review_scope = 'full' AND a.review_subject IS NOT DISTINCT FROM (SELECT review_subject FROM project_delivery_acceptances WHERE id = a.previous_acceptance_id));
END $$;

-- -----------------------------------------------------------------------------
-- 3. Segunda pausa resuelta por Soporte: se mantiene el mínimo de 5 días
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text; a project_delivery_acceptances; t uuid; v_rem int;
BEGIN
    v_rem := pg_temp.deadline_in(1);
    t := pg_temp.incident('El formulario no envía');
    PERFORM pg_temp.t('2.ª incidencia: el plazo se pausa (2 pausas)',
        (pg_temp.open_cycle()).status = 'paused' AND delivery_pause_count(pg_temp.id('p'), 1) = 2);
    v := pg_temp.as_user('u_support', format('SELECT resolve_delivery_incident(%L, %L)->>%L', t, 'Corregido el envío del formulario', 'review_scope'));
    PERFORM pg_temp.t('Soporte resuelve: periodo limitado a lo corregido', v = 'ok:correction', v);
    a := pg_temp.open_cycle();
    PERFORM pg_temp.t('resuelta por Modira: máx(días que quedaban, 5)',
        a.review_business_days = GREATEST(v_rem, 5), a.review_business_days || ' días (quedaban ' || v_rem || ')');
END $$;

-- -----------------------------------------------------------------------------
-- 4. Tercera pausa: una resuelta por Soporte y otra retirada después por el cliente
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text; a project_delivery_acceptances; t1 uuid; t2 uuid; v_rem int;
BEGIN
    v_rem := pg_temp.deadline_in(1);
    t1 := pg_temp.incident('Falta un campo');
    t2 := pg_temp.incident('Duda sobre el informe');
    PERFORM pg_temp.t('dos incidencias en el mismo periodo cuentan como una sola pausa (3)',
        delivery_pause_count(pg_temp.id('p'), 1) = 3);
    v := pg_temp.as_user('u_support', format('SELECT resolve_delivery_incident(%L, %L)->>%L', t1, 'Añadido el campo que faltaba', 'review_resumed'));
    PERFORM pg_temp.t('con otra incidencia abierta el plazo sigue en pausa', v = 'ok:false' AND (pg_temp.open_cycle()).status = 'paused', v);
    v := pg_temp.as_user('u_client', format('SELECT withdraw_delivery_incident(%L)->>%L', t2, 'review_resumed'));
    PERFORM pg_temp.t('al retirar la última se reanuda', v = 'ok:true', v);
    a := pg_temp.open_cycle();
    PERFORM pg_temp.t('si Modira corrigió algo en el periodo, se mantiene el mínimo de 5 aunque la última la retire el cliente',
        a.review_business_days = GREATEST(v_rem, 5) AND a.review_scope = 'correction' AND a.review_subject LIKE '%Añadido el campo%',
        a.review_business_days || ' ' || a.review_scope);
    PERFORM pg_temp.t('el texto de lo corregido no incluye la incidencia retirada', a.review_subject NOT LIKE '%Duda sobre el informe%');
END $$;

-- -----------------------------------------------------------------------------
-- 5. Cuarta incidencia: límite alcanzado, el plazo no se pausa
-- -----------------------------------------------------------------------------
DO $$
DECLARE v text; a project_delivery_acceptances; b project_delivery_acceptances; t uuid; n_dir int; j jsonb;
BEGIN
    PERFORM pg_temp.deadline_in(2);
    a := pg_temp.open_cycle();
    SELECT count(*) INTO n_dir FROM notifications WHERE user_id = pg_temp.id('u_direction') AND metadata ->> 'event' = 'delivery_pause_limit_reached';
    t := pg_temp.incident('Otra cosa más');
    b := pg_temp.open_cycle();
    PERFORM pg_temp.t('4.ª incidencia: se registra como incidencia de entrega',
        (SELECT category = 'delivery_incident' AND estado = 'abierto' AND delivery_acceptance_id = a.id FROM support_tickets WHERE id = t));
    PERFORM pg_temp.t('4.ª incidencia: el plazo NO se pausa (mismo ciclo, pendiente, misma fecha)',
        b.id = a.id AND b.status = 'pending' AND b.paused_at IS NULL AND b.deadline_on = a.deadline_on, b.status);
    PERFORM pg_temp.t('4.ª incidencia: el contador sigue en 3', delivery_pause_count(pg_temp.id('p'), 1) = 3);
    PERFORM pg_temp.t('4.ª incidencia: el cliente ve en el seguimiento que el plazo sigue corriendo y hasta cuándo',
        EXISTS (SELECT 1 FROM support_ticket_events WHERE ticket_id = t AND visible_to_client AND author_type = 'system'
                AND body LIKE '%sigue corriendo hasta el ' || to_char(a.deadline_on, 'DD/MM/YYYY') || '%'));
    PERFORM pg_temp.t('4.ª incidencia: se avisa a Dirección (una vez)',
        (SELECT count(*) FROM notifications WHERE user_id = pg_temp.id('u_direction') AND metadata ->> 'event' = 'delivery_pause_limit_reached'
            AND metadata ->> 'ticket_id' = t::text) = 1
        AND (SELECT count(*) FROM notifications WHERE user_id = pg_temp.id('u_direction') AND metadata ->> 'event' = 'delivery_pause_limit_reached') = n_dir + 1);
    PERFORM pg_temp.t('4.ª incidencia: el aviso al trabajador no dice que el plazo queda en pausa',
        EXISTS (SELECT 1 FROM notifications WHERE metadata ->> 'ticket_id' = t::text AND metadata ->> 'event' = 'delivery_incident_opened'
                AND mensaje LIKE '%sigue corriendo%' AND mensaje NOT LIKE '%queda en pausa%' AND NOT (metadata ->> 'deadline_paused')::boolean));

    j := (SELECT substr(pg_temp.as_user('u_client', 'SELECT get_client_pending_deliveries()::text'), 4)::jsonb);
    PERFORM pg_temp.t('el portal recibe pause_count = 3, pause_limit = 3 y paused = false',
        (j -> 0 ->> 'pause_count')::int = 3 AND (j -> 0 ->> 'pause_limit')::int = 3 AND NOT (j -> 0 ->> 'paused')::boolean, j::text);
    PERFORM pg_temp.t('el portal recibe las incidencias de toda la entrega (5)', jsonb_array_length(j -> 0 -> 'incidents') = 5);

    v := pg_temp.as_user('u_client', format('SELECT (accept_project_delivery(%L)).estado', pg_temp.id('p')));
    PERFORM pg_temp.t('no se acepta con la incidencia abierta', v LIKE 'err:%incidencia%', v);

    -- Vence el plazo con la incidencia abierta: no se acepta sola.
    UPDATE project_delivery_acceptances SET deadline_on = madrid_today() - 1, deadline_at = now() - interval '1 minute' WHERE id = a.id;
    PERFORM process_expired_delivery_acceptances();
    PERFORM pg_temp.t('con el plazo vencido y la incidencia abierta, no se acepta sola',
        (SELECT estado FROM projects WHERE id = pg_temp.id('p')) = 'Aprobación pendiente');
    v := pg_temp.as_user('u_client', format('SELECT (open_delivery_incident(%L, %L, %L)).id', pg_temp.id('p'), 'Tarde', 'Una incidencia con el plazo ya vencido'));
    PERFORM pg_temp.t('con el plazo vencido no se abren incidencias nuevas', v LIKE 'err:%ya ha terminado%', v);

    v := pg_temp.as_user('u_client', format('SELECT withdraw_delivery_incident(%L)->>%L', t, 'review_resumed'));
    PERFORM pg_temp.t('retirar la incidencia de un ciclo sin pausa no abre otro periodo', v = 'ok:false' AND (pg_temp.open_cycle()).id = a.id, v);
    PERFORM process_expired_delivery_acceptances();
    PERFORM pg_temp.t('cerrada la incidencia, el plazo vencido acepta la entrega',
        (SELECT estado = 'Aprobado' AND approval_method = 'automatic' FROM projects WHERE id = pg_temp.id('p')));
END $$;

-- -----------------------------------------------------------------------------
-- 6. El contador es por entrega
-- -----------------------------------------------------------------------------
DO $$ BEGIN
    PERFORM pg_temp.t('una entrega posterior empieza sin pausas', delivery_pause_count(pg_temp.id('p'), 2) = 0);
    PERFORM pg_temp.t('siempre como mucho un ciclo abierto por proyecto',
        (SELECT count(*) FROM project_delivery_acceptances WHERE project_id = pg_temp.id('p') AND status IN ('pending', 'paused')) <= 1);
END $$;

SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
