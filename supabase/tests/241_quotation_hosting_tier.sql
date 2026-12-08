-- Pruebas de la migración 241: modalidad de hosting en el presupuesto.
-- Se ejecutan SIEMPRE dentro de una transacción con ROLLBACK:
--   node dryrun.mjs modira-client 241_quotation_hosting_tier.sql <este archivo>
-- Usuarios ficticios creados en la propia transacción (@example.invalid).
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
GRANT ALL ON ids TO authenticated, anon;
-- Huella de los presupuestos existentes sin las columnas nuevas.
CREATE TEMP TABLE q_before ON COMMIT DROP AS
SELECT md5(string_agg((to_jsonb(q) - 'hosting_tier' - 'hosting_monthly_price' - 'hosting_tier_set_at' - 'hosting_tier_set_by')::text, '' ORDER BY q.id)) h
FROM public.quotations q;
ALTER TABLE public.profiles DISABLE TRIGGER profiles_guard_activation_terms;
-- Los datos de prueba tienen clientes de otra empresa en sus proyectos; esta regla
-- (anterior a la 241) no es objeto de la prueba.
ALTER TABLE public.quotations DISABLE TRIGGER quotations_validate_pending_client;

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
-- Datos: un proyecto Pendiente sin modalidad y un presupuesto nuevo sin aceptar.
-- -----------------------------------------------------------------------------
DO $$
DECLARE u record; v_id uuid; v_project public.projects; v_q uuid;
BEGIN
    -- Proyecto con un presupuesto pendiente válido: copiamos su cliente.
    SELECT p.* INTO v_project FROM public.projects p
    WHERE p.estado = 'Pendiente' AND p.hosting_tier IS NULL
      AND EXISTS (SELECT 1 FROM public.quotations q WHERE q.project_id = p.id AND q.estado = 'Pendiente' AND q.client_id IS NOT NULL)
    ORDER BY p.created_at LIMIT 1;
    INSERT INTO ids VALUES ('p', v_project.id), ('c', v_project.company_id), ('owner', v_project.user_id),
        ('client_row', (SELECT q.client_id FROM public.quotations q WHERE q.project_id = v_project.id AND q.estado = 'Pendiente'
                        AND q.client_id IS NOT NULL ORDER BY q.created_at DESC LIMIT 1));

    FOR u IN SELECT * FROM (VALUES
        ('direction',  '41414141-aaaa-4aaa-8aaa-000000000001'::uuid, true),
        ('commercial', '41414141-aaaa-4aaa-8aaa-000000000002'::uuid, true),
        ('support',    '41414141-aaaa-4aaa-8aaa-000000000003'::uuid, true),
        ('client',     '41414141-aaaa-4aaa-8aaa-000000000004'::uuid, false)
    ) t(role_code, uid, is_worker) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't241-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status, company_id)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't241-' || u.role_code || '@example.invalid', 'user', 'active',
                CASE WHEN u.is_worker THEN NULL ELSE v_project.company_id END)
        ON CONFLICT (id) DO UPDATE SET status = 'active', company_id = EXCLUDED.company_id;
        IF u.is_worker THEN
            INSERT INTO workers (auth_user_id, display_name, is_active) VALUES (u.uid, 'Prueba ' || u.role_code, true) RETURNING id INTO v_id;
            INSERT INTO worker_role_assignments (worker_auth_user_id, role_id) SELECT u.uid, id FROM worker_roles WHERE code = u.role_code;
            INSERT INTO ids VALUES ('w_' || u.role_code, v_id);
        END IF;
        INSERT INTO ids VALUES ('u_' || u.role_code, u.uid);
    END LOOP;
    EXECUTE 'ALTER TABLE public.profiles ENABLE TRIGGER profiles_guard_activation_terms';

    -- Presupuesto de prueba: copia de uno existente del mismo proyecto o uno mínimo.
    INSERT INTO public.quotations (project_id, client_id, user_id, company_id, titulo, descripcion_detallada, precio_base, iva_porcentaje, estado,
                                   hosting_tier, hosting_monthly_price)
    VALUES (v_project.id, pg_temp.id('client_row'), v_project.user_id, v_project.company_id, 't241 Presupuesto', 'Prueba', 1000, 21, 'Pendiente',
            'advanced', 1)
    RETURNING id INTO v_q;
    INSERT INTO ids VALUES ('q', v_q);
END $$;

CREATE TEMP TABLE p_before ON COMMIT DROP AS
SELECT md5(string_agg(row_to_json(p)::text, '' ORDER BY p.id)) h FROM public.projects p WHERE p.id <> pg_temp.id('p');

-- 1. Alta: un presupuesto no nace con modalidad (solo la RPC la fija).
DO $$ BEGIN
    PERFORM pg_temp.t('un presupuesto nuevo no trae modalidad aunque la indique el INSERT',
        (SELECT hosting_tier IS NULL AND hosting_monthly_price IS NULL FROM public.quotations WHERE id = pg_temp.id('q')));
END $$;

-- 2. Permisos de la RPC.
DO $$ DECLARE v text; BEGIN
    v := pg_temp.as_user('u_client', format('SELECT set_quotation_hosting_tier(%L, %L)::text', pg_temp.id('q'), 'basic'));
    PERFORM pg_temp.t('el cliente no fija la modalidad del presupuesto', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_support', format('SELECT set_quotation_hosting_tier(%L, %L)::text', pg_temp.id('q'), 'basic'));
    PERFORM pg_temp.t('soporte (sin quotations.create/update) no la fija', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_commercial', format('SELECT set_quotation_hosting_tier(%L, %L)::text', pg_temp.id('q'), 'gold'));
    PERFORM pg_temp.t('modalidad desconocida rechazada', v LIKE 'err:%Modalidad%', v);
    v := pg_temp.as_user('u_commercial', format('SELECT set_quotation_hosting_tier(%L, %L)::text', pg_temp.id('q'), 'basic'));
    PERFORM pg_temp.t('comercial fija Básico', v LIKE 'ok:%"changed": true%', v);
    PERFORM pg_temp.t('precio de catálogo 24,90 guardado',
        (SELECT hosting_tier = 'basic' AND hosting_monthly_price = 24.90 FROM public.quotations WHERE id = pg_temp.id('q')));
END $$;

-- 3. Cambiar la modalidad invalida el documento del presupuesto.
DO $$ DECLARE v text; BEGIN
    PERFORM pg_temp.as_system(format($q$UPDATE public.quotations SET document_path = 'quotations/t241.pdf', document_sha256 = repeat('a', 64) WHERE id = %L RETURNING id::text$q$, pg_temp.id('q')));
    v := pg_temp.as_user('u_direction', format('SELECT set_quotation_hosting_tier(%L, %L)::text', pg_temp.id('q'), 'professional'));
    PERFORM pg_temp.t('Dirección cambia a Profesional', v LIKE 'ok:%"document_invalidated": true%', v);
    PERFORM pg_temp.t('el documento queda invalidado',
        (SELECT document_path IS NULL AND document_sha256 IS NULL AND hosting_monthly_price = 34.90 FROM public.quotations WHERE id = pg_temp.id('q')));
    v := pg_temp.as_user('u_direction', format('SELECT set_quotation_hosting_tier(%L, %L)::text', pg_temp.id('q'), 'professional'));
    PERFORM pg_temp.t('repetir la misma modalidad no cambia nada', v LIKE 'ok:%"changed": false%', v);
    v := pg_temp.as_system(format($q$UPDATE public.quotations SET hosting_tier = 'advanced' WHERE id = %L RETURNING id::text$q$, pg_temp.id('q')));
    PERFORM pg_temp.t('escritura directa de la modalidad rechazada', v LIKE 'err:%set_quotation_hosting_tier%', v);
    PERFORM pg_temp.t('queda registro en activity_log',
        (SELECT count(*) = 2 FROM public.activity_log WHERE action = 'quotation.hosting_tier_set' AND resource_id = pg_temp.id('q')));
END $$;

-- 4. La versión oficial publicada guarda la modalidad.
DO $$ DECLARE v_snap jsonb; BEGIN
    INSERT INTO public.quotation_official_versions (quotation_id, version_major, version_minor, version_label, content_snapshot, published_by, is_current)
    VALUES (pg_temp.id('q'), 1, 0, 'V1', jsonb_build_object('titulo', 't241 Presupuesto'), pg_temp.id('u_direction'), true)
    RETURNING content_snapshot INTO v_snap;
    PERFORM pg_temp.t('content_snapshot incluye la modalidad y la cuota',
        v_snap ->> 'hosting_tier' = 'professional' AND (v_snap ->> 'hosting_monthly_price')::numeric = 34.90, v_snap::text);
END $$;

-- 5. Al aceptar, la modalidad pasa al proyecto con origen 'quotation'.
DO $$ DECLARE v_acc uuid; v text; BEGIN
    INSERT INTO public.quotation_acceptances (quotation_id, user_id, company_id, previous_state, quotation_version,
        quotation_snapshot, quotation_snapshot_hash, contract_terms_version, contract_terms_snapshot, contract_terms_hash)
    SELECT q.id, pg_temp.id('owner'), q.company_id, 'Pendiente', 1, to_jsonb(q), repeat('b', 64), 't', 't', repeat('c', 64)
    FROM public.quotations q WHERE q.id = pg_temp.id('q')
    RETURNING id INTO v_acc;
    INSERT INTO ids VALUES ('acc', v_acc);
    PERFORM pg_temp.t('el proyecto toma la modalidad del presupuesto',
        (SELECT hosting_tier = 'professional' FROM public.projects WHERE id = pg_temp.id('p')));
    PERFORM pg_temp.t('el cambio queda registrado con origen quotation y la aceptación',
        (SELECT count(*) = 1 FROM public.project_hosting_tier_changes
         WHERE project_id = pg_temp.id('p') AND source = 'quotation' AND quotation_acceptance_id = v_acc AND to_tier = 'professional'));
    PERFORM pg_temp.t('la aceptación conserva la modalidad en su snapshot',
        (SELECT quotation_snapshot ->> 'hosting_tier' = 'professional' FROM public.quotation_acceptances WHERE id = v_acc));
    v := pg_temp.as_user('u_direction', format('SELECT set_quotation_hosting_tier(%L, %L)::text', pg_temp.id('q'), 'basic'));
    PERFORM pg_temp.t('un presupuesto aceptado no cambia de modalidad', v LIKE 'err:%aceptado%', v);
END $$;

-- 6. El cambio desde el presupuesto no cuenta para el límite de 2 cambios al día.
DO $$ DECLARE v text; BEGIN
    v := pg_temp.as_user('u_direction', format('SELECT set_project_hosting_tier(%L, %L, %L)::text', pg_temp.id('p'), 'advanced', 'Ampliación pactada t241'));
    PERFORM pg_temp.t('Dirección cambia la modalidad (1.º del día)', v LIKE 'ok:%"changes_left_today": 1%', v);
    v := pg_temp.as_user('u_direction', format('SELECT set_project_hosting_tier(%L, %L, %L)::text', pg_temp.id('p'), 'basic', 'Corrección pactada t241'));
    PERFORM pg_temp.t('2.º cambio del día permitido', v LIKE 'ok:%"changes_left_today": 0%', v);
    v := pg_temp.as_user('u_direction', format('SELECT set_project_hosting_tier(%L, %L, %L)::text', pg_temp.id('p'), 'none', 'Tercer cambio t241'));
    PERFORM pg_temp.t('3.º cambio del día rechazado', v LIKE 'err:%2 veces hoy%', v);
    v := pg_temp.as_user('u_commercial', format('SELECT set_project_hosting_tier(%L, %L, %L)::text', pg_temp.id('p'), 'none', 'Intento comercial t241'));
    PERFORM pg_temp.t('comercial no cambia una modalidad ya fijada', v LIKE 'err:%Solo Dirección%', v);
END $$;

-- 7. Presupuesto «No aplica» no toca el proyecto.
DO $$ DECLARE v_q uuid; v_tier text; BEGIN
    SELECT hosting_tier INTO v_tier FROM public.projects WHERE id = pg_temp.id('p');
    INSERT INTO public.quotations (project_id, client_id, user_id, company_id, titulo, descripcion_detallada, precio_base, iva_porcentaje, estado)
    VALUES (pg_temp.id('p'), pg_temp.id('client_row'), pg_temp.id('owner'), pg_temp.id('c'), 't241 Cambio', 'Prueba', 100, 21, 'Pendiente')
    RETURNING id INTO v_q;
    PERFORM pg_temp.as_user('u_commercial', format('SELECT set_quotation_hosting_tier(%L, %L)::text', v_q, 'not_applicable'));
    INSERT INTO public.quotation_acceptances (quotation_id, user_id, company_id, previous_state, quotation_version,
        quotation_snapshot, quotation_snapshot_hash, contract_terms_version, contract_terms_snapshot, contract_terms_hash)
    SELECT q.id, pg_temp.id('owner'), q.company_id, 'Pendiente', 1, to_jsonb(q), repeat('d', 64), 't', 't', repeat('e', 64)
    FROM public.quotations q WHERE q.id = v_q;
    PERFORM pg_temp.t('«No aplica» no cambia la modalidad del proyecto',
        (SELECT hosting_tier IS NOT DISTINCT FROM v_tier FROM public.projects WHERE id = pg_temp.id('p')));
END $$;

-- 8. Permisos de ejecución y datos existentes intactos.
DO $$ BEGIN
    PERFORM pg_temp.t('anon no ejecuta las RPC nuevas',
        NOT has_function_privilege('anon', 'public.set_quotation_hosting_tier(uuid,text)', 'execute')
        AND NOT has_function_privilege('anon', 'public.set_project_hosting_tier(uuid,text,text)', 'execute'));
    PERFORM pg_temp.t('los triggers internos no son invocables por authenticated',
        NOT has_function_privilege('authenticated', 'public.apply_quotation_hosting_on_acceptance()', 'execute')
        AND NOT has_function_privilege('authenticated', 'public.guard_quotation_hosting_columns()', 'execute'));
    PERFORM pg_temp.t('los presupuestos existentes no cambian',
        (SELECT h FROM q_before) IS NOT DISTINCT FROM
        (SELECT md5(string_agg((to_jsonb(q) - 'hosting_tier' - 'hosting_monthly_price' - 'hosting_tier_set_at' - 'hosting_tier_set_by')::text, '' ORDER BY q.id))
         FROM public.quotations q WHERE q.titulo NOT LIKE 't241 %'));
    PERFORM pg_temp.t('ningún otro proyecto ha cambiado',
        (SELECT h FROM p_before) IS NOT DISTINCT FROM
        (SELECT md5(string_agg(row_to_json(p)::text, '' ORDER BY p.id)) FROM public.projects p WHERE p.id <> pg_temp.id('p')));
END $$;

SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
