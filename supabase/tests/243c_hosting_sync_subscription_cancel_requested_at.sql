-- Pruebas de la migración 242 (cobro del hosting), punto 4.4 del prompt:
--   no hay hosting antes de En servicio; «Sin hosting» nunca crea suscripción; varios
--   proyectos = una sola cuota; exclusión por mantenimiento y sin solape al cancelarlo;
--   un cambio de modalidad no toca facturas emitidas, se aplica en su fecha y avisa una
--   vez; reprocesar la cola o el webhook no duplica; contratos existentes intactos.
-- Además: guardas de las tablas de mantenimiento, coberturas, calendario, series, IVA
-- provisional, impagos sin pausa, bajas del servicio, capacidades y permisos.
-- Se ejecutan SIEMPRE dentro de una transacción con ROLLBACK (241 + 242 concatenadas):
--   node dryrun.mjs modira-client m241_242.sql <este archivo>
-- Empresa y usuarios ficticios creados en la propia transacción (@example.invalid).
CREATE TEMP TABLE r(n serial, name text, ok boolean, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated, anon, service_role;
GRANT USAGE ON SEQUENCE r_n_seq TO authenticated, anon, service_role;
CREATE TEMP TABLE ids(k text PRIMARY KEY, v uuid) ON COMMIT DROP;
GRANT ALL ON ids TO authenticated, anon, service_role;
CREATE TEMP TABLE before_h ON COMMIT DROP AS
SELECT (SELECT md5(string_agg((to_jsonb(mc) - 'contract_kind')::text, '' ORDER BY mc.id)) FROM public.maintenance_contracts mc) AS contracts,
       (SELECT md5(string_agg((to_jsonb(mi) - 'invoice_kind')::text, '' ORDER BY mi.id)) FROM public.maintenance_invoices mi) AS invoices,
       (SELECT md5(string_agg((to_jsonb(mp) - 'plan_kind' - 'hosting_tier' - 'included_hosting_tier' - 'updated_at')::text, '' ORDER BY mp.id))
        FROM public.maintenance_plans mp WHERE mp.plan_kind = 'maintenance') AS plans,
       (SELECT array_agg(id) FROM public.maintenance_contracts) AS contract_ids;
ALTER TABLE public.profiles DISABLE TRIGGER profiles_guard_activation_terms;

CREATE FUNCTION pg_temp.id(p_key text) RETURNS uuid LANGUAGE sql AS $$ SELECT v FROM ids WHERE k = p_key; $$;
CREATE FUNCTION pg_temp.t(p_name text, p_ok boolean, p_detail text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
    INSERT INTO r(name, ok, detail) VALUES (p_name, COALESCE(p_ok, false), left(p_detail, 180));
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
-- Como la Edge Function (service_role, sin usuario).
CREATE FUNCTION pg_temp.as_service(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
    PERFORM set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
    EXECUTE 'SET LOCAL ROLE service_role';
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
-- Pone un proyecto en un estado y modalidad sin pasar por el ciclo de vida (solo datos de prueba).
CREATE FUNCTION pg_temp.force_project(p_key text, p_estado text, p_tier text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    ALTER TABLE public.projects DISABLE TRIGGER projects_enforce_lifecycle;
    ALTER TABLE public.projects DISABLE TRIGGER enforce_project_status_worker_only;
    ALTER TABLE public.projects DISABLE TRIGGER guard_project_scope_activation_update;
    UPDATE public.projects SET estado = p_estado, hosting_tier = p_tier WHERE id = pg_temp.id(p_key);
    ALTER TABLE public.projects ENABLE TRIGGER projects_enforce_lifecycle;
    ALTER TABLE public.projects ENABLE TRIGGER enforce_project_status_worker_only;
    ALTER TABLE public.projects ENABLE TRIGGER guard_project_scope_activation_update;
END;
$$;
CREATE FUNCTION pg_temp.sub(p_period_start date, p_period_end date, p_extra jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
    SELECT jsonb_build_object('id', 'sub_t242test', 'item_id', 'si_t242', 'customer_id', 'cus_t242', 'price_id', 'price_t242adv',
                              'period_start', p_period_start, 'period_end', p_period_end, 'status', 'active',
                              'collection_method', 'send_invoice') || p_extra;
$$;

-- -----------------------------------------------------------------------------
-- Datos: empresa C con P1 (Básico, En servicio), P2 (Avanzado, En servicio),
-- P3 (Profesional, En servicio, cubierto por mantenimiento Growth), P4 (Sin hosting,
-- Aprobado), P5 (Profesional, Aprobado), P6 (Básico, Aprobado, nunca en servicio).
-- -----------------------------------------------------------------------------
DO $$
DECLARE u record; v_id uuid; v_c uuid; v_d uuid; v_plan uuid; v_m uuid; k text;
BEGIN
    INSERT INTO public.companies (company_code, company_name, legal_name, cif_vat, address, postal_code, city, country,
                                  iva_recomendado_aplicado, iva_recomendado_porcentaje)
    VALUES ('T242', 't242 Empresa', 't242 Empresa SL', 'B00000242', 'Calle Prueba 1', '28001', 'Madrid', 'ES', true, 21)
    RETURNING id INTO v_c;
    SELECT id INTO v_d FROM public.companies WHERE id <> v_c ORDER BY created_at LIMIT 1;
    INSERT INTO ids VALUES ('c', v_c), ('d', v_d);

    FOR u IN SELECT * FROM (VALUES
        ('direction', '42424242-aaaa-4aaa-8aaa-000000000001'::uuid, true, NULL::uuid),
        ('support',   '42424242-aaaa-4aaa-8aaa-000000000002'::uuid, true, NULL),
        ('client_c',  '42424242-aaaa-4aaa-8aaa-000000000003'::uuid, false, v_c),
        ('client_d',  '42424242-aaaa-4aaa-8aaa-000000000004'::uuid, false, v_d)
    ) t(role_code, uid, is_worker, company) LOOP
        INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data)
        VALUES (u.uid, 't242-' || u.role_code || '@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}'::jsonb);
        INSERT INTO profiles (id, nombre, email, rol, status, company_id)
        VALUES (u.uid, 'Prueba ' || u.role_code, 't242-' || u.role_code || '@example.invalid', 'user', 'active', u.company)
        ON CONFLICT (id) DO UPDATE SET status = 'active', company_id = EXCLUDED.company_id;
        IF u.is_worker THEN
            INSERT INTO workers (auth_user_id, display_name, is_active) VALUES (u.uid, 'Prueba ' || u.role_code, true) RETURNING id INTO v_id;
            INSERT INTO worker_role_assignments (worker_auth_user_id, role_id) SELECT u.uid, id FROM worker_roles WHERE code = u.role_code;
            INSERT INTO ids VALUES ('w_' || u.role_code, v_id);
        END IF;
        INSERT INTO ids VALUES ('u_' || u.role_code, u.uid);
    END LOOP;
    EXECUTE 'ALTER TABLE public.profiles ENABLE TRIGGER profiles_guard_activation_terms';

    FOREACH k IN ARRAY ARRAY['p1', 'p2', 'p3', 'p4', 'p5', 'p6'] LOOP
        INSERT INTO public.projects (user_id, company_id, nombre, estado)
        VALUES (pg_temp.id('u_client_c'), v_c, 't242 ' || k, 'Pendiente') RETURNING id INTO v_id;
        INSERT INTO ids VALUES (k, v_id);
    END LOOP;
    PERFORM pg_temp.force_project('p1', 'En servicio', 'basic');
    PERFORM pg_temp.force_project('p2', 'En servicio', 'advanced');
    PERFORM pg_temp.force_project('p3', 'En servicio', 'professional');
    PERFORM pg_temp.force_project('p4', 'Aprobado', 'none');
    PERFORM pg_temp.force_project('p5', 'Aprobado', 'professional');
    PERFORM pg_temp.force_project('p6', 'Aprobado', 'basic');

    -- Mantenimiento Growth (incluye Profesional) que cubre P3.
    SELECT id INTO v_plan FROM public.maintenance_plans WHERE code = 'growth';
    INSERT INTO public.maintenance_contracts (user_id, company_id, plan_id, nombre_plan, precio, periodicidad, estado, fecha_inicio,
                                              current_period_start, current_period_end)
    VALUES (pg_temp.id('u_client_c'), v_c, v_plan, 'Growth', 299, 'mensual', 'activo', CURRENT_DATE - 10, CURRENT_DATE - 10, CURRENT_DATE + 20)
    RETURNING id INTO v_m;
    INSERT INTO public.maintenance_contract_projects (maintenance_contract_id, project_id) VALUES (v_m, pg_temp.id('p3'));
    INSERT INTO ids VALUES ('m', v_m);
    -- Las solicitudes que genera la preparación de datos no son objeto de prueba.
    DELETE FROM public.hosting_billing_requests WHERE company_id = v_c;
END $$;

-- 0. La 243 configura los precios de Stripe de los 3 planes de hosting. Estas pruebas se
--    escribieron antes y comprueban también el estado sin precio (pending_setup): se
--    comprueba lo que deja la 243 y se vuelve, solo en esta transacción, al estado previo.
DO $$ BEGIN
    PERFORM pg_temp.t('243: los 3 planes de hosting tienen precio y producto de Stripe y están activos',
        (SELECT count(*) = 3 AND bool_and(stripe_price_id IS NOT NULL AND stripe_product_id IS NOT NULL AND activo)
         FROM public.maintenance_plans WHERE plan_kind = 'hosting'));
    UPDATE public.maintenance_plans SET stripe_price_id = NULL, stripe_product_id = NULL, activo = false WHERE plan_kind = 'hosting';
END $$;

-- 1. Requisito: una cuota por empresa a la modalidad más alta, sin hosting antes de En servicio.
DO $$ DECLARE v jsonb := public.company_hosting_requirement(pg_temp.id('c')); BEGIN
    PERFORM pg_temp.t('varios proyectos → una cuota a la modalidad más alta (Avanzado)', v ->> 'required_tier' = 'advanced', v::text);
    PERFORM pg_temp.t('sin hosting antes de En servicio: P5/P6 (Aprobado) no cuentan',
        NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'projects') e
                    WHERE e ->> 'project_id' IN (pg_temp.id('p5')::text, pg_temp.id('p6')::text)));
    PERFORM pg_temp.t('P3 cubierto por mantenimiento: no se cobra',
        EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'projects') e
                WHERE e ->> 'project_id' = pg_temp.id('p3')::text AND (e ->> 'covered_by_maintenance')::boolean AND NOT (e ->> 'billable')::boolean));
    PERFORM pg_temp.t('sin precio de Stripe: price_configured = false', NOT (v ->> 'price_configured')::boolean);
    PERFORM pg_temp.t('3 planes de hosting sin ids de Stripe y desactivados',
        (SELECT count(*) = 3 AND bool_and(stripe_price_id IS NULL AND stripe_product_id IS NULL AND NOT activo)
         FROM public.maintenance_plans WHERE plan_kind = 'hosting'));
    PERFORM pg_temp.t('planes de mantenimiento con su modalidad incluida',
        (SELECT string_agg(code || '=' || COALESCE(included_hosting_tier, '-'), ',' ORDER BY code) FROM public.maintenance_plans WHERE plan_kind = 'maintenance')
        = 'business=advanced,custom=-,essential=basic,growth=professional');
    PERFORM pg_temp.t('precio de catálogo desde los planes', public.hosting_tier_catalog_price('professional') = 34.90);
END $$;

-- 2. «Sin hosting» nunca crea suscripción; la activación encola una solicitud única.
DO $$ DECLARE v text; v_act uuid; BEGIN
    v := pg_temp.as_user('u_direction', format('SELECT activate_project_service(%L)::text', pg_temp.id('p4')));
    PERFORM pg_temp.t('activar P4 (Sin hosting)', v LIKE 'ok:%not_applicable%', v);
    PERFORM pg_temp.t('«Sin hosting» no encola ningún cobro',
        NOT EXISTS (SELECT 1 FROM public.hosting_billing_requests q JOIN public.project_service_activations a ON a.id = q.activation_id
                    WHERE a.project_id = pg_temp.id('p4')));
    -- Activación con cobro pendiente (insertada como lo haría activate_project_service sin mantenimiento).
    INSERT INTO public.project_service_activations (project_id, company_id, activation_date, hosting_tier_snapshot, hosting_billing_status)
    VALUES (pg_temp.id('p6'), pg_temp.id('c'), CURRENT_DATE, 'basic', 'pending_setup') RETURNING id INTO v_act;
    INSERT INTO ids VALUES ('act6', v_act);
    PERFORM pg_temp.t('la activación deja una solicitud en pending_setup con mensaje claro',
        (SELECT count(*) = 1 AND bool_and(status = 'pending_setup' AND status_message LIKE '%ninguna suscripción%' AND idempotency_key = 'hosting:activation:' || v_act)
         FROM public.hosting_billing_requests WHERE activation_id = v_act));
    v := pg_temp.as_system(format($q$INSERT INTO public.hosting_billing_requests (company_id, kind, activation_id, idempotency_key)
                                     VALUES (%L, 'activation', %L, 'otra') RETURNING id::text$q$, pg_temp.id('c'), v_act));
    PERFORM pg_temp.t('una segunda solicitud para la misma activación es imposible', v LIKE 'err:%duplicate%', v);
    v := pg_temp.as_service('SELECT count(*)::text FROM hosting_claim_billing_requests(10)');
    PERFORM pg_temp.t('pending_setup no se procesa (no se llama a Stripe)', v = 'ok:0', v);
    PERFORM pg_temp.t('el plan de cobro dice pending_setup',
        public.hosting_billing_plan((SELECT id FROM public.hosting_billing_requests WHERE activation_id = v_act)) ->> 'action' = 'pending_setup');
END $$;

-- 3. Con precios configurados: cola, idempotencia y alta de la suscripción.
DO $$ DECLARE v text; v_req uuid; v_plan jsonb; v_c1 uuid; v_c2 uuid; BEGIN
    UPDATE public.maintenance_plans SET stripe_price_id = 'price_t242' || hosting_tier, stripe_product_id = 'prod_t242' || hosting_tier
    WHERE plan_kind = 'hosting';
    SELECT id INTO v_req FROM public.hosting_billing_requests WHERE activation_id = pg_temp.id('act6');
    INSERT INTO ids VALUES ('req', v_req);
    v := pg_temp.as_user('u_support', format('SELECT retry_hosting_billing_request(%L)', v_req));
    PERFORM pg_temp.t('solo Dirección reencola', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_direction', format('SELECT retry_hosting_billing_request(%L)', v_req));
    PERFORM pg_temp.t('Dirección reencola: queued', v = 'ok:queued', v);
    v := pg_temp.as_service('SELECT string_agg(id::text, '','') FROM hosting_claim_billing_requests(10)');
    PERFORM pg_temp.t('la Edge Function toma la solicitud', v = 'ok:' || v_req, v);
    v := pg_temp.as_service('SELECT count(*)::text FROM hosting_claim_billing_requests(10)');
    PERFORM pg_temp.t('reprocesar la cola no la vuelve a tomar', v = 'ok:0', v);
    v := pg_temp.as_user('u_client_c', 'SELECT count(*)::text FROM hosting_claim_billing_requests(10)');
    PERFORM pg_temp.t('un usuario no ejecuta las funciones de servicio', v LIKE 'err:%permission denied%', v);

    v_plan := public.hosting_billing_plan(v_req);
    PERFORM pg_temp.t('acción create, Avanzado, factura a 15 días sin método guardado',
        v_plan ->> 'action' = 'create' AND v_plan -> 'plan' ->> 'hosting_tier' = 'advanced'
        AND v_plan ->> 'collection_method' = 'send_invoice' AND (v_plan ->> 'days_until_due')::int = 15, v_plan::text);
    PERFORM pg_temp.t('IVA provisional = recomendado de la empresa (21 %)',
        (v_plan -> 'vat' ->> 'iva_porcentaje')::numeric = 21 AND (v_plan -> 'vat' ->> 'provisional')::boolean);
    PERFORM pg_temp.t('clave de alta estable por empresa', v_plan ->> 'create_idempotency_key' = 'hosting:' || pg_temp.id('c') || ':create:0');

    v := pg_temp.as_service(format('SELECT hosting_record_subscription(%L, %L)::text', v_req, pg_temp.sub(CURRENT_DATE, CURRENT_DATE + 30)));
    v_c1 := substr(v, 4)::uuid;
    v := pg_temp.as_service(format('SELECT hosting_record_subscription(%L, %L)::text', v_req, pg_temp.sub(CURRENT_DATE, CURRENT_DATE + 30)));
    v_c2 := substr(v, 4)::uuid;
    INSERT INTO ids VALUES ('h', v_c1);
    PERFORM pg_temp.t('reprocesar el alta no duplica el contrato', v_c1 = v_c2 AND
        (SELECT count(*) = 1 FROM public.maintenance_contracts WHERE company_id = pg_temp.id('c') AND contract_kind = 'hosting'), v);
    PERFORM pg_temp.t('contrato de hosting: Avanzado, IVA 21, activo',
        (SELECT contract_kind = 'hosting' AND nombre_plan = 'Hosting Avanzado' AND precio = 49.90 AND iva_porcentaje = 21 AND estado = 'activo'
         FROM public.maintenance_contracts WHERE id = v_c1));
    PERFORM pg_temp.t('cubre P1 y P2 (no P3, con mantenimiento)',
        (SELECT string_agg(p.nombre, ',' ORDER BY p.nombre) FROM public.hosting_contract_projects h JOIN public.projects p ON p.id = h.project_id
         WHERE h.hosting_contract_id = v_c1 AND h.removed_at IS NULL) = 't242 p1,t242 p2');
    PERFORM pg_temp.t('el hosting no genera coberturas ni horas',
        NOT EXISTS (SELECT 1 FROM public.service_coverages sc WHERE sc.maintenance_contract_id = v_c1));
    PERFORM pg_temp.t('tras el alta, nada que hacer', public.hosting_billing_plan(v_req) ->> 'action' = 'none');
    PERFORM pg_temp.as_service(format('SELECT hosting_complete_request(%L, %L, %L)::text', v_req, 'done', 'Alta hecha'));
END $$;

-- 4. Guardas: un contrato de hosting nunca es mantenimiento.
DO $$ DECLARE v text; BEGIN
    v := pg_temp.as_system(format('INSERT INTO public.maintenance_contract_projects (maintenance_contract_id, project_id) VALUES (%L, %L) RETURNING id::text',
                                  pg_temp.id('h'), pg_temp.id('p1')));
    PERFORM pg_temp.t('el hosting no admite proyectos de mantenimiento', v LIKE 'err:%contrato de hosting%', v);
    v := pg_temp.as_system(format('UPDATE public.maintenance_contracts SET iva_porcentaje = 10 WHERE id = %L RETURNING id::text', pg_temp.id('h')));
    PERFORM pg_temp.t('el IVA del hosting no se cambia desde mantenimiento', v LIKE 'err:%IVA del hosting%', v);
    v := pg_temp.as_system(format('UPDATE public.maintenance_contracts SET contract_kind = ''maintenance'' WHERE id = %L RETURNING id::text', pg_temp.id('h')));
    PERFORM pg_temp.t('el tipo de contrato es inmutable', v LIKE 'err:%tipo%', v);
    v := pg_temp.as_system(format($q$INSERT INTO public.maintenance_contracts (user_id, company_id, plan_id, nombre_plan, precio, estado)
        SELECT %L, %L, id, 'x', 24.90, 'cancelado' FROM public.maintenance_plans WHERE code = 'hosting_basic' RETURNING id::text$q$,
        pg_temp.id('u_client_c'), pg_temp.id('c')));
    PERFORM pg_temp.t('un plan de hosting no sirve para un contrato de mantenimiento', v LIKE 'err:%no corresponde%', v);
    PERFORM pg_temp.t('mantenimiento activo cuenta solo mantenimiento', public.company_has_active_maintenance(pg_temp.id('c')));
    PERFORM pg_temp.t('serie H / HR para hosting, M / MR para mantenimiento',
        public.invoice_series_for('hosting', false) = 'H' AND public.invoice_series_for('hosting', true) = 'HR'
        AND public.invoice_series_for('maintenance', false) = 'M' AND public.invoice_series_for('maintenance', true) = 'MR');
    v := pg_temp.as_system(format($q$INSERT INTO public.maintenance_invoices (maintenance_contract_id, company_id, user_id, estado, periodo_inicio, periodo_fin,
            descripcion, subtotal, customer_legal_name, customer_tax_id, invoice_kind)
        VALUES (%L, %L, %L, 'borrador', CURRENT_DATE, CURRENT_DATE + 30, 'Hosting', 41.24, 't242', 'B00000242', 'maintenance') RETURNING invoice_kind$q$,
        pg_temp.id('h'), pg_temp.id('c'), pg_temp.id('u_client_c')));
    PERFORM pg_temp.t('la factura de un contrato de hosting es de tipo hosting (lo fija la BD)', v = 'ok:hosting', v);
    v := pg_temp.as_user('u_direction', format('SELECT count(*)::text FROM jsonb_array_elements(get_worker_calendar(%L, %L) -> ''items'') i WHERE i::text LIKE %L',
                                               CURRENT_DATE - 40, CURRENT_DATE + 60, '%' || pg_temp.id('h') || '%'));
    PERFORM pg_temp.t('el calendario de mantenimiento no muestra el hosting', v = 'ok:0' OR v LIKE 'err:%', v);
END $$;

-- 5. Modalidad por encima de la incluida en el mantenimiento: alerta, sin suplemento.
DO $$ DECLARE v text; v_o jsonb; BEGIN
    v := pg_temp.as_user('u_direction', format('SELECT set_project_hosting_tier(%L, %L, %L)::text', pg_temp.id('p3'), 'advanced', 'Necesita más capacidad t242'));
    PERFORM pg_temp.t('P3 pasa a Avanzado', v LIKE 'ok:%', v);
    v := pg_temp.as_user('u_direction', 'SELECT get_hosting_overview()::text');
    v_o := substr(v, 4)::jsonb;
    PERFORM pg_temp.t('alerta above_plan para P3 (Growth incluye Profesional)',
        EXISTS (SELECT 1 FROM jsonb_array_elements(v_o -> 'alerts') a WHERE a ->> 'code' = 'above_plan' AND a ->> 'project_id' = pg_temp.id('p3')::text), v);
    PERFORM pg_temp.t('sin 3 meses de datos no hay alertas de capacidad',
        NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_o -> 'alerts') a WHERE a ->> 'code' = 'capacity'));
    PERFORM pg_temp.t('P3 sigue sin cobrarse en el hosting',
        NOT EXISTS (SELECT 1 FROM public.hosting_contract_projects WHERE project_id = pg_temp.id('p3') AND removed_at IS NULL));
    v := pg_temp.as_user('u_support', 'SELECT get_hosting_overview()::text');
    PERFORM pg_temp.t('el panel de hosting es solo de Dirección', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_direction', 'SELECT set_hosting_tier_capacity(''basic'', 5000, 10, ''t242'')::text');
    PERFORM pg_temp.t('Dirección configura la capacidad', v LIKE 'ok:%5000%', v);
    v := pg_temp.as_user('u_support', 'SELECT set_hosting_tier_capacity(''basic'', 1, 1)::text');
    PERFORM pg_temp.t('soporte no configura la capacidad', v LIKE 'err:%', v);
END $$;

-- 6. Cambio de modalidad: no toca facturas emitidas, se aplica en la renovación y avisa una vez.
DO $$ DECLARE v text; v_ch public.project_hosting_tier_changes; v_inv text; v_end date; BEGIN
    SELECT md5(string_agg(to_jsonb(mi)::text, '' ORDER BY mi.id)) INTO v_inv FROM public.maintenance_invoices mi;
    SELECT current_period_end INTO v_end FROM public.maintenance_contracts WHERE id = pg_temp.id('h');
    v := pg_temp.as_user('u_direction', format('SELECT preview_hosting_tier_change(%L, %L)::text', pg_temp.id('p2'), 'basic'));
    PERFORM pg_temp.t('vista previa: P3 (Avanzado, cubierto) no cuenta; la cuota baja a Básico',
        v LIKE 'ok:%"after_tier": "basic"%' AND v LIKE '%"monthly_difference": -25.00%', v);
    v := pg_temp.as_user('u_direction', format('SELECT set_project_hosting_tier(%L, %L, %L)::text', pg_temp.id('p2'), 'basic', 'Reducción pactada t242'));
    SELECT * INTO v_ch FROM public.project_hosting_tier_changes WHERE project_id = pg_temp.id('p2') ORDER BY changed_at DESC LIMIT 1;
    PERFORM pg_temp.t('impacto económico y fecha efectiva = siguiente renovación',
        v_ch.effective_from = v_end AND (v_ch.economic_impact ->> 'monthly_difference')::numeric = -25.00 AND v_ch.billing_applied_at IS NULL,
        v_ch.economic_impact::text);
    PERFORM pg_temp.t('el cliente recibe un único aviso',
        (SELECT count(*) = 1 FROM public.notifications WHERE user_id = pg_temp.id('u_client_c')
         AND metadata ->> 'dedup_key' = 'hosting-tier-change:' || v_ch.id) AND v_ch.client_notified_at IS NOT NULL);
    PERFORM pg_temp.t('se encola una resincronización (una abierta por empresa)',
        (SELECT count(*) = 1 FROM public.hosting_billing_requests WHERE company_id = pg_temp.id('c') AND kind = 'resync' AND status = 'queued'));
    PERFORM pg_temp.t('el plan pide cambiar el precio', (SELECT public.hosting_billing_plan(id) ->> 'action' = 'change_price'
        FROM public.hosting_billing_requests WHERE company_id = pg_temp.id('c') AND kind = 'resync' AND status = 'queued'));
    -- La Edge Function cambia el precio (sin prorrateo) y lo registra.
    PERFORM pg_temp.as_service(format('SELECT hosting_record_subscription(%L, %L)::text', pg_temp.id('req'),
        pg_temp.sub(CURRENT_DATE, v_end, jsonb_build_object('price_id', 'price_t242basic',
            'plan_id', (SELECT id FROM public.maintenance_plans WHERE code = 'hosting_basic'), 'change_effective_at', v_end))));
    PERFORM pg_temp.t('hasta la renovación el contrato sigue en Avanzado con el cambio pendiente',
        (SELECT nombre_plan = 'Hosting Avanzado' AND pending_change_effective_at = v_end
                AND pending_plan_id = (SELECT id FROM public.maintenance_plans WHERE code = 'hosting_basic')
         FROM public.maintenance_contracts WHERE id = pg_temp.id('h')));
    PERFORM pg_temp.as_service(format('SELECT hosting_sync_subscription(%L)::text', pg_temp.sub(CURRENT_DATE, v_end)));
    PERFORM pg_temp.t('un webhook antes de la fecha no aplica el cambio',
        (SELECT nombre_plan = 'Hosting Avanzado' FROM public.maintenance_contracts WHERE id = pg_temp.id('h')));
    PERFORM pg_temp.as_service(format('SELECT hosting_sync_subscription(%L)::text', pg_temp.sub(v_end, v_end + 30)));
    PERFORM pg_temp.as_service(format('SELECT hosting_sync_subscription(%L)::text', pg_temp.sub(v_end, v_end + 30)));
    PERFORM pg_temp.t('en la renovación se aplica (y repetir el webhook no cambia nada)',
        (SELECT nombre_plan = 'Hosting Básico' AND precio = 24.90 AND pending_plan_id IS NULL AND current_period_start = v_end
         FROM public.maintenance_contracts WHERE id = pg_temp.id('h'))
        AND (SELECT billing_applied_at IS NOT NULL FROM public.project_hosting_tier_changes WHERE id = v_ch.id));
    PERFORM pg_temp.t('las facturas emitidas no cambian',
        v_inv = (SELECT md5(string_agg(to_jsonb(mi)::text, '' ORDER BY mi.id)) FROM public.maintenance_invoices mi));
    PERFORM pg_temp.t('sigue habiendo un único aviso',
        (SELECT count(*) = 1 FROM public.notifications WHERE metadata ->> 'dedup_key' = 'hosting-tier-change:' || v_ch.id));
END $$;

-- 7. Exclusión por mantenimiento sin solape: al cancelarlo, P3 pasa al hosting.
DO $$ DECLARE v jsonb; BEGIN
    DELETE FROM public.hosting_billing_requests WHERE company_id = pg_temp.id('c') AND kind = 'resync';
    UPDATE public.maintenance_contracts SET estado = 'cancelado', fecha_fin = CURRENT_DATE WHERE id = pg_temp.id('m');
    PERFORM pg_temp.t('cancelar el mantenimiento encola una resincronización',
        (SELECT count(*) = 1 FROM public.hosting_billing_requests WHERE company_id = pg_temp.id('c') AND kind = 'resync'));
    v := public.company_hosting_requirement(pg_temp.id('c'));
    PERFORM pg_temp.t('P3 pasa a cobrarse en el hosting (Avanzado)',
        v ->> 'required_tier' = 'advanced' AND EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'projects') e
            WHERE e ->> 'project_id' = pg_temp.id('p3')::text AND (e ->> 'billable')::boolean), v::text);
    PERFORM public.hosting_sync_contract_projects(pg_temp.id('h'));
    PERFORM pg_temp.t('sin solape: P3 queda en el hosting y en ningún mantenimiento vivo',
        EXISTS (SELECT 1 FROM public.hosting_contract_projects WHERE project_id = pg_temp.id('p3') AND removed_at IS NULL)
        AND NOT EXISTS (SELECT 1 FROM public.maintenance_contract_projects mcp JOIN public.maintenance_contracts mc ON mc.id = mcp.maintenance_contract_id
                        WHERE mcp.project_id = pg_temp.id('p3') AND mc.estado IN ('activo', 'pausado')));
    PERFORM pg_temp.t('mantenimiento activo = false aunque haya hosting', NOT public.company_has_active_maintenance(pg_temp.id('c')));
END $$;

-- 8. Impagos: avisos una vez por factura, alerta a Dirección y nunca se pausa nada.
DO $$ DECLARE v text; BEGIN
    v := pg_temp.as_service('SELECT hosting_register_payment_failure(''sub_t242test'', ''in_t242a'', ''Tarjeta rechazada'')::text');
    v := pg_temp.as_service('SELECT hosting_register_payment_failure(''sub_t242test'', ''in_t242a'', ''Tarjeta rechazada'')::text');
    PERFORM pg_temp.t('el mismo impago reintentado cuenta una vez', v = 'ok:1', v);
    PERFORM pg_temp.t('el cliente recibe un aviso',
        (SELECT count(*) = 1 FROM public.notifications WHERE user_id = pg_temp.id('u_client_c') AND metadata ->> 'dedup_key' = 'hosting-payment-failed:in_t242a'));
    PERFORM pg_temp.t('Dirección recibe la alerta',
        EXISTS (SELECT 1 FROM public.notifications n JOIN public.workers w ON w.auth_user_id = n.user_id
                WHERE w.id = pg_temp.id('w_direction') AND n.metadata ->> 'kind' = 'hosting_payment_failed'));
    PERFORM pg_temp.as_service(format('SELECT hosting_sync_subscription(%L)::text',
        pg_temp.sub(CURRENT_DATE, CURRENT_DATE + 30, '{"status": "past_due"}'::jsonb)));
    PERFORM pg_temp.t('past_due no pausa el hosting', (SELECT estado = 'activo' FROM public.maintenance_contracts WHERE id = pg_temp.id('h')));
    v := pg_temp.as_user('u_client_c', 'SELECT get_client_hosting()::text');
    PERFORM pg_temp.t('el cliente ve el aviso de impago', v LIKE '%payment_failed%', v);
    PERFORM pg_temp.as_service('SELECT hosting_register_payment_success(''sub_t242test'')::text');
    PERFORM pg_temp.t('un pago correcto limpia el contador', (SELECT billing_failure_count = 0 FROM public.maintenance_contracts WHERE id = pg_temp.id('h')));
END $$;

-- 9. Lecturas del cliente y del CRM.
DO $$ DECLARE v text; v_j jsonb; BEGIN
    v := pg_temp.as_user('u_client_c', 'SELECT get_client_hosting()::text');
    v_j := substr(v, 4)::jsonb;
    PERFORM pg_temp.t('cliente: estado, contrato y próxima renovación',
        v_j ->> 'status' = 'active' AND v_j -> 'contract' ->> 'next_renewal' IS NOT NULL AND v_j -> 'contract' ->> 'started_on' IS NOT NULL, v);
    PERFORM pg_temp.t('cliente: sin datos internos (cola, uso)', v_j -> 'request' = 'null'::jsonb AND v_j -> 'usage' = 'null'::jsonb);
    v := pg_temp.as_user('u_client_d', 'SELECT get_client_hosting()::text');
    PERFORM pg_temp.t('otra empresa no ve el hosting de C', v NOT LIKE '%' || pg_temp.id('c') || '%', v);
    v := pg_temp.as_user('u_client_c', format('SELECT get_company_hosting(%L)::text', pg_temp.id('c')));
    PERFORM pg_temp.t('el cliente no usa la RPC del CRM', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_direction', format('SELECT get_company_hosting(%L)::text', pg_temp.id('c')));
    PERFORM pg_temp.t('CRM: ficha con la última solicitud y el uso', v LIKE 'ok:%"request":%' AND v LIKE '%"usage":%', v);
END $$;

-- 10. Baja del servicio: el cliente siempre puede pedirla; Dirección la resuelve.
DO $$ DECLARE v text; v_req uuid; BEGIN
    v := pg_temp.as_user('u_client_c', format('SELECT request_service_cancellation(%L, %L)::text', pg_temp.id('p1'), 'corto'));
    PERFORM pg_temp.t('motivo obligatorio', v LIKE 'err:%mínimo 10%', v);
    v := pg_temp.as_user('u_client_d', format('SELECT request_service_cancellation(%L, %L)::text', pg_temp.id('p1'), 'No lo necesitamos ya'));
    PERFORM pg_temp.t('otra empresa no pide la baja de un proyecto ajeno', v LIKE 'err:%no encontrado%', v);
    v := pg_temp.as_user('u_client_c', format('SELECT request_service_cancellation(%L, %L)::text', pg_temp.id('p1'), 'Ya no usamos esta automatización'));
    PERFORM pg_temp.t('el cliente pide la baja', v LIKE 'ok:%', v);
    v_req := substr(v, 4)::uuid;
    v := pg_temp.as_user('u_client_c', format('SELECT request_service_cancellation(%L, %L)::text', pg_temp.id('p1'), 'Ya no usamos esta automatización'));
    PERFORM pg_temp.t('una sola solicitud pendiente por proyecto', v LIKE 'err:%pendiente%', v);
    PERFORM pg_temp.t('Dirección recibe la solicitud',
        EXISTS (SELECT 1 FROM public.notifications n JOIN public.workers w ON w.auth_user_id = n.user_id
                WHERE w.id = pg_temp.id('w_direction') AND n.metadata ->> 'request_id' = v_req::text));
    v := pg_temp.as_user('u_support', format('SELECT resolve_service_cancellation(%L, true, %L)::text', v_req, 'Baja aprobada por soporte'));
    PERFORM pg_temp.t('solo Dirección resuelve', v LIKE 'err:%', v);
    v := pg_temp.as_user('u_direction', format('SELECT resolve_service_cancellation(%L, true, %L)::text', v_req, 'Baja tramitada al final del periodo'));
    PERFORM pg_temp.t('Dirección aprueba la baja', v LIKE 'ok:%"approved"%', v);
    PERFORM pg_temp.t('P1 pasa a Sin hosting y queda en el historial',
        (SELECT hosting_tier = 'none' FROM public.projects WHERE id = pg_temp.id('p1'))
        AND EXISTS (SELECT 1 FROM public.project_hosting_tier_changes WHERE project_id = pg_temp.id('p1') AND to_tier = 'none' AND source = 'direction'));
    PERFORM pg_temp.t('el contrato de hosting sigue activo (sin pausa)', (SELECT estado = 'activo' FROM public.maintenance_contracts WHERE id = pg_temp.id('h')));
END $$;

-- 243c. Baja programada desde Stripe (cancel_at_period_end) sin solicitud previa.
DO $$ DECLARE v text; BEGIN
    UPDATE public.maintenance_contracts SET cancel_requested_at = NULL WHERE id = pg_temp.id('h') AND cancel_effective_at IS NULL;
    v := pg_temp.as_service(format('SELECT hosting_sync_subscription(%L)::text',
        pg_temp.sub(CURRENT_DATE, CURRENT_DATE + 30, '{"cancel_at_period_end": true}'::jsonb)));
    PERFORM pg_temp.t('243c: baja programada en Stripe sin solicitud previa no viola cancel_dates_check', v LIKE 'ok:%', v);
    PERFORM pg_temp.t('243c: queda la fecha de solicitud y la fecha efectiva',
        (SELECT cancel_requested_at IS NOT NULL AND cancel_effective_at IS NOT NULL AND cancel_at_period_end AND estado = 'activo'
         FROM public.maintenance_contracts WHERE id = pg_temp.id('h')));
    v := pg_temp.as_service(format('SELECT hosting_sync_subscription(%L)::text',
        pg_temp.sub(CURRENT_DATE, CURRENT_DATE + 30, '{"cancel_at_period_end": false}'::jsonb)));
    PERFORM pg_temp.t('243c: reanudar la suscripción quita la fecha efectiva',
        v LIKE 'ok:%' AND (SELECT cancel_effective_at IS NULL AND NOT cancel_at_period_end FROM public.maintenance_contracts WHERE id = pg_temp.id('h')), v);
END $$;

-- 11. Proyecto completado y fin del hosting al final del periodo.
DO $$ BEGIN
    PERFORM pg_temp.force_project('p2', 'Completado', 'basic');
    PERFORM pg_temp.force_project('p3', 'Completado', 'advanced');
    PERFORM pg_temp.t('sin proyectos en servicio la cuota se cancela al final del periodo',
        public.hosting_billing_plan((SELECT id FROM public.hosting_billing_requests WHERE company_id = pg_temp.id('c') AND kind = 'resync'
                                     AND status IN ('queued', 'pending_setup') LIMIT 1)) ->> 'action' = 'cancel_at_period_end');
    PERFORM pg_temp.as_service(format('SELECT hosting_sync_subscription(%L)::text',
        pg_temp.sub(CURRENT_DATE, CURRENT_DATE + 30, '{"status": "canceled", "ended_at": "2027-01-01"}'::jsonb)));
    PERFORM pg_temp.t('cancelada en Stripe: contrato cancelado y proyectos liberados',
        (SELECT estado = 'cancelado' FROM public.maintenance_contracts WHERE id = pg_temp.id('h'))
        AND NOT EXISTS (SELECT 1 FROM public.hosting_contract_projects WHERE hosting_contract_id = pg_temp.id('h') AND removed_at IS NULL));
END $$;

-- 12. Permisos y datos existentes.
DO $$ BEGIN
    PERFORM pg_temp.t('anon no ejecuta ninguna RPC nueva',
        NOT has_function_privilege('anon', 'public.get_client_hosting()', 'execute')
        AND NOT has_function_privilege('anon', 'public.request_service_cancellation(uuid,text)', 'execute')
        AND NOT has_function_privilege('anon', 'public.get_hosting_overview()', 'execute')
        AND NOT has_function_privilege('anon', 'public.preview_hosting_tier_change(uuid,text)', 'execute'));
    PERFORM pg_temp.t('authenticated no ejecuta funciones de servicio ni internas',
        NOT has_function_privilege('authenticated', 'public.hosting_record_subscription(uuid,jsonb)', 'execute')
        AND NOT has_function_privilege('authenticated', 'public.hosting_save_payment_method(uuid,uuid,text,text,text,text,text)', 'execute')
        AND NOT has_function_privilege('authenticated', 'public.hosting_register_payment_failure(text,text,text)', 'execute')
        AND NOT has_function_privilege('authenticated', 'public.company_hosting_requirement(uuid,uuid,text)', 'execute')
        AND NOT has_function_privilege('authenticated', 'public.hosting_vat_configuration(uuid)', 'execute'));
    PERFORM pg_temp.t('service_role ejecuta las de la Edge Function',
        has_function_privilege('service_role', 'public.hosting_claim_billing_requests(integer)', 'execute')
        AND has_function_privilege('service_role', 'public.hosting_sync_subscription(jsonb)', 'execute'));
    PERFORM pg_temp.t('tablas nuevas sin acceso directo de clientes',
        NOT has_table_privilege('authenticated', 'public.hosting_billing_requests', 'select')
        AND NOT has_table_privilege('authenticated', 'public.company_hosting_billing', 'select')
        AND NOT has_table_privilege('authenticated', 'public.service_cancellation_requests', 'select'));
    PERFORM pg_temp.t('los contratos existentes no cambian',
        (SELECT contracts FROM before_h) IS NOT DISTINCT FROM (SELECT md5(string_agg((to_jsonb(mc) - 'contract_kind')::text, '' ORDER BY mc.id))
                                            FROM public.maintenance_contracts mc WHERE mc.id = ANY ((SELECT contract_ids FROM before_h)::uuid[])));
    PERFORM pg_temp.t('todos los contratos existentes son de mantenimiento',
        NOT EXISTS (SELECT 1 FROM public.maintenance_contracts WHERE id = ANY ((SELECT contract_ids FROM before_h)::uuid[]) AND contract_kind <> 'maintenance'));
    PERFORM pg_temp.t('las facturas existentes no cambian',
        (SELECT invoices FROM before_h) IS NOT DISTINCT FROM (SELECT md5(string_agg((to_jsonb(mi) - 'invoice_kind')::text, '' ORDER BY mi.id))
                                           FROM public.maintenance_invoices mi WHERE mi.maintenance_contract_id <> pg_temp.id('h')));
    -- updated_at cambia en los planes a los que se asigna included_hosting_tier.
    PERFORM pg_temp.t('los planes existentes no cambian (salvo las columnas nuevas)',
        (SELECT plans FROM before_h) IS NOT DISTINCT FROM (SELECT md5(string_agg((to_jsonb(mp) - 'plan_kind' - 'hosting_tier' - 'included_hosting_tier' - 'updated_at')::text, '' ORDER BY mp.id))
                                        FROM public.maintenance_plans mp WHERE mp.plan_kind = 'maintenance'));
END $$;

SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
