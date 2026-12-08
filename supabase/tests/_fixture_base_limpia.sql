-- Datos de partida para ejecutar supabase/tests/*.sql sobre una base LOCAL limpia
-- (e2e/local-stack tras `supabase db reset` + bootstrap + seed).
--
-- Las pruebas 215-241 se escribieron como ensayo en transacción contra producción y
-- toman datos que allí existían: los proyectos P1, P2, P4, L1, L2 y L3 por su id, «el
-- primer proyecto entregado», un presupuesto pendiente con cliente y un contrato de
-- mantenimiento activo. Este archivo crea esos mismos datos, con los mismos ids y
-- estados, si no existen. e2e/scripts/sql-tests.mjs lo ejecuta dentro de la misma
-- transacción de cada prueba (BEGIN … ROLLBACK): no queda nada en la base.
--
--   P1 Activo con alcance aceptado (permite reabrir)     empresa FX-A
--   P2 Pendiente, con un presupuesto pendiente y cliente  empresa FX-A
--   P4 Activo sin alcance aceptado                        empresa FX-D
--   L1 Entregado antiguo con una factura sin pagar        empresa FX-A
--   L2 Entregado antiguo                                  empresa FX-A
--   L3 Completado antiguo sin tipo de cierre              empresa FX-A
--   Contrato de mantenimiento Essential activo (FX-A), con su cobertura.
DO $fixture$
DECLARE
    v_a uuid := 'f1f1f1f1-0000-4000-8000-00000000000a';
    v_d uuid := 'f1f1f1f1-0000-4000-8000-00000000000d';
    v_owner_a uuid := 'f1f1f1f1-0000-4000-8000-0000000000a1';
    v_owner_d uuid := 'f1f1f1f1-0000-4000-8000-0000000000d1';
    v_client uuid := 'f1f1f1f1-0000-4000-8000-0000000000c1';
    v_scope uuid := 'f1f1f1f1-0000-4000-8000-0000000000f1';
    v_contract uuid := 'f1f1f1f1-0000-4000-8000-0000000000e1';
    v_sha text := repeat('ab', 32);
BEGIN
    IF EXISTS (SELECT 1 FROM public.projects WHERE id = '787f3836-0e40-451b-a950-f63f479bde33') THEN
        RETURN;  -- Base con los datos reales (ensayo sobre una copia de producción).
    END IF;

    -- Sin triggers: son datos históricos, no se crean por el flujo normal.
    SET LOCAL session_replication_role = replica;

    INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data, created_at) VALUES
        (v_owner_a, 'fx-owner-a@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}', '2025-01-01'),
        (v_owner_d, 'fx-owner-d@example.invalid', 'authenticated', 'authenticated', '{"age_confirmed":"true"}', '2025-01-01');

    INSERT INTO public.companies (id, company_code, company_name, legal_name, cif_vat, address, postal_code, city, country,
                                  iva_recomendado_aplicado, iva_recomendado_porcentaje, is_active, created_at)
    VALUES (v_a, 'CLI-F1F1A0000000000000000000000000', 'FX Empresa A', 'FX Empresa A SL', 'B00000001', 'Calle Prueba 1', '28001', 'Madrid', 'ES', true, 21, true, '2025-01-01'),
           (v_d, 'CLI-F1F1D0000000000000000000000000', 'FX Empresa D', 'FX Empresa D SL', 'B00000004', 'Calle Prueba 4', '28001', 'Madrid', 'ES', true, 21, true, '2025-01-02');

    INSERT INTO public.clients (id, company_id, nombre, email, is_active)
    VALUES (v_client, v_a, 'Cliente FX A', 'fx-owner-a@example.invalid', true);

    INSERT INTO public.projects (id, user_id, company_id, client_id, nombre, estado, created_at, delivered_at) VALUES
        ('c03f2d92-fc1d-4abd-9c8d-f1fa78c40b78', v_owner_a, v_a, v_client, 'FX L1 antiguo entregado', 'Entregado', '2025-02-01', '2025-03-01'),
        ('7be695c9-d2d3-418d-836e-db9bfd2a3fe6', v_owner_a, v_a, v_client, 'FX L2 antiguo entregado', 'Entregado', '2025-02-02', '2025-03-02'),
        ('c0354e58-991a-4aa8-b1cc-cee404c36060', v_owner_a, v_a, v_client, 'FX L3 antiguo completado', 'Completado', '2025-02-03', '2025-03-03'),
        ('787f3836-0e40-451b-a950-f63f479bde33', v_owner_a, v_a, v_client, 'FX P1 activo con alcance', 'Activo', '2026-10-01', NULL),
        ('dc44c776-85c2-47a9-a083-8dfc09929752', v_owner_a, v_a, v_client, 'FX P2 pendiente', 'Pendiente', '2026-10-02', NULL),
        ('dbb62e67-8aba-4bb6-b8b7-03860282106b', v_owner_d, v_d, NULL, 'FX P4 activo sin alcance', 'Activo', '2026-10-03', NULL);

    -- Alcance vigente de P1 publicado y aceptado (mismo hash en la versión y en la aceptación).
    INSERT INTO public.project_scope_versions (id, project_id, version_number, status, content_snapshot, document_path, document_sha256,
                                               is_current, created_by, published_by, published_at)
    VALUES (v_scope, '787f3836-0e40-451b-a950-f63f479bde33', 1, 'accepted', '{"titulo":"Alcance FX P1"}', 'fx/p1/alcance-v1.pdf', v_sha,
            true, v_owner_a, v_owner_a, '2026-10-05');
    INSERT INTO public.project_scope_acceptances (project_id, scope_version_id, user_id, company_id, accepted_at, pdf_sha256,
                                                  content_snapshot, content_snapshot_sha256, acknowledged)
    VALUES ('787f3836-0e40-451b-a950-f63f479bde33', v_scope, v_owner_a, v_a, '2026-10-06', v_sha,
            '{"titulo":"Alcance FX P1"}', v_sha, true);

    -- Presupuesto pendiente con cliente para P2 (prueba 241).
    INSERT INTO public.quotations (project_id, client_id, user_id, company_id, titulo, precio_base, iva_porcentaje, precio_total, estado, created_at)
    VALUES ('dc44c776-85c2-47a9-a083-8dfc09929752', v_client, v_owner_a, v_a, 'FX Presupuesto P2', 1000, 21, 1210, 'Pendiente', '2026-10-02');

    -- Factura sin pagar de L1 (activación con facturas pendientes, prueba 236).
    INSERT INTO public.invoices (user_id, company_id, client_id, project_id, numero_factura, monto, importe_a_pagar, estado, fecha_emision, fecha_vencimiento)
    VALUES (v_owner_a, v_a, v_client, 'c03f2d92-fc1d-4abd-9c8d-f1fa78c40b78', 'FX-2025-0001', 500, 500, 'pendiente', '2025-03-01', '2025-03-31');

    -- Contrato de mantenimiento activo con su cobertura (prueba 215/216).
    INSERT INTO public.maintenance_contracts (id, user_id, company_id, plan_id, nombre_plan, precio, periodicidad, estado, fecha_inicio,
                                              current_period_start, current_period_end, created_at)
    SELECT v_contract, v_owner_a, v_a, id, 'Essential', 149, 'mensual', 'activo', CURRENT_DATE - 40, CURRENT_DATE - 10, CURRENT_DATE + 20, '2025-04-01'
    FROM public.maintenance_plans WHERE code = 'essential';

    SET LOCAL session_replication_role = origin;
    PERFORM public.sync_service_coverage_from_contract(v_contract);
END
$fixture$;
