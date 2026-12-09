-- 259 · Mantenimiento: purga de los datos de prueba de clientes antes del primer cliente real.
--
-- Decisión del titular (2026-12-09): todos los datos de clientes que hay en producción son de
-- prueba. Se borra todo lo relacionado con clientes (empresas, cuentas de cliente, proyectos,
-- presupuestos, contratos, coberturas, facturas numeradas y rectificativas, pagos, tickets,
-- documentos, notificaciones, leads, diagnósticos, aceptaciones legales de esas cuentas y
-- asociaciones de automatizaciones) y se reinician los contadores para que el primer cliente real
-- empiece en 1. Se conserva el personal (cuentas, roles, permisos, RRHH, nóminas), los gastos
-- internos (pierden solo el enlace a proyectos borrados), los documentos legales y el catálogo
-- (planes, precios, configuración, cron).
--
-- Seguridad:
--   · Guarda: si existe cualquier dato de cliente creado desde el 2026-12-10, la migración aborta.
--     Así nunca puede borrar datos reales; en una base vacía (entorno local) no hace nada.
--   · Los triggers de usuario de `public` (inmutabilidad, ciclo de vida, emisión fiscal) se
--     desactivan SOLO dentro de esta transacción y se reactivan antes de borrar las cuentas; al
--     final se comprueba que no queda ninguno desactivado o la transacción se deshace.
--   · Las claves ajenas no se desactivan: el borrado se hace por pasadas hasta vaciar las tablas.
--   · Los archivos de Storage no se borran desde SQL: se borran con la API de Storage después.
-- Los precios live de Stripe pasan a la migración 260.
DO $purga$
DECLARE
    c_corte constant timestamptz := '2026-12-10 00:00:00+00';
    v_tablas_cliente text[] := ARRAY[
        'payments', 'invoice_document_acknowledgements', 'marketing_lead_invoices', 'marketing_lead_quotations',
        'marketing_lead_sources', 'marketing_attribution_events', 'marketing_leads', 'audit_requests',
        'invoices', 'maintenance_invoices', 'maintenance_iva_change_requests', 'maintenance_checkout_locks',
        'maintenance_contract_automations', 'maintenance_contract_project_change_requests', 'maintenance_contract_projects',
        'maintenance_custom_proposal_document_acknowledgements', 'maintenance_custom_proposal_documents',
        'maintenance_custom_proposal_events', 'maintenance_custom_proposals', 'maintenance_contracts',
        'hosting_billing_requests', 'hosting_contract_projects', 'company_hosting_billing',
        'service_cancellation_requests', 'service_coverage_events', 'service_coverage_items', 'service_coverage_periods',
        'service_coverage_workers', 'project_service_activations', 'service_coverages',
        'support_ticket_events', 'support_tickets',
        'automation_incidents', 'automation_runs', 'automation_assignment_change_requests', 'automation_complexity_changes',
        'automation_events', 'automations',
        'work_time_entries', 'project_task_updates', 'project_task_visibility', 'project_tasks',
        'project_hosting_tier_changes', 'project_delivery_acceptances', 'project_scope_acceptances',
        'project_scope_change_requests', 'project_scope_document_acknowledgements',
        'quotation_change_requests', 'quotation_signed_documents', 'quotation_workflow_drafts', 'quotation_workflow_state',
        'quotation_acceptances', 'quotation_document_acknowledgements', 'quotation_official_versions', 'quotations',
        'project_scope_versions', 'project_documents', 'project_milestones', 'project_updates', 'project_change_requests',
        'project_ownership_history', 'project_ownership_transfers', 'budgets', 'expense_allocations', 'projects',
        'company_change_requests', 'company_iva_change_requests', 'company_worker_notes', 'clients', 'companies',
        'notifications', 'invoice_number_series'
    ];
    v_trabajadores uuid[];
    v_tablas_trigger text[];
    t text;
    v_pasada integer := 0;
    v_quedan integer;
    v_n bigint;
    v_resumen text := '';
    v_bloqueos text;
BEGIN
    -- Guarda: solo datos anteriores al corte.
    IF EXISTS (SELECT 1 FROM public.companies WHERE created_at >= c_corte)
       OR EXISTS (SELECT 1 FROM public.projects WHERE created_at >= c_corte)
       OR EXISTS (SELECT 1 FROM public.quotations WHERE created_at >= c_corte)
       OR EXISTS (SELECT 1 FROM public.invoices WHERE created_at >= c_corte)
       OR EXISTS (SELECT 1 FROM public.maintenance_invoices WHERE created_at >= c_corte)
       OR EXISTS (SELECT 1 FROM public.maintenance_contracts WHERE created_at >= c_corte)
       OR EXISTS (SELECT 1 FROM auth.users u WHERE u.created_at >= c_corte
                   AND NOT EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = u.id)) THEN
        RAISE EXCEPTION '259: hay datos de cliente posteriores al %; la purga de datos de prueba no se aplica', c_corte;
    END IF;

    SELECT coalesce(array_agg(auth_user_id), '{}') INTO v_trabajadores FROM public.workers WHERE auth_user_id IS NOT NULL;

    SELECT array_agg(DISTINCT format('%I.%I', ns.nspname, c.relname)) INTO v_tablas_trigger
      FROM pg_trigger tg JOIN pg_class c ON c.oid = tg.tgrelid JOIN pg_namespace ns ON ns.oid = c.relnamespace
     WHERE NOT tg.tgisinternal AND ns.nspname = 'public';
    FOREACH t IN ARRAY coalesce(v_tablas_trigger, '{}') LOOP EXECUTE format('ALTER TABLE %s DISABLE TRIGGER USER', t); END LOOP;

    -- Datos internos que se conservan: se suelta el enlace con datos de cliente.
    UPDATE public.expenses SET project_id = NULL WHERE project_id IS NOT NULL;
    UPDATE public.recurring_expense_templates SET project_id = NULL WHERE project_id IS NOT NULL;
    UPDATE public.recurring_expense_forecasts SET project_id = NULL WHERE project_id IS NOT NULL;
    UPDATE public.profiles SET company_id = NULL WHERE company_id IS NOT NULL AND id = ANY (v_trabajadores);
    DELETE FROM public.activity_log
     WHERE company_id IS NOT NULL
        OR resource_type IN ('company', 'company_change_request', 'company_fiscal_change_request', 'quotation', 'invoice',
                             'maintenance_contract', 'maintenance_invoice', 'support_ticket', 'automation')
        OR resource_type LIKE 'project%'
        OR (user_id IS NOT NULL AND NOT user_id = ANY (v_trabajadores));
    DELETE FROM public.account_provisioning_log WHERE company_id IS NOT NULL OR NOT created_user_id = ANY (v_trabajadores);
    DELETE FROM public.ai_usage_reservations WHERE company_id IS NOT NULL
        OR conversation_id IN (SELECT id FROM public.ai_conversations WHERE company_id IS NOT NULL);
    DELETE FROM public.ai_usage_periods WHERE company_id IS NOT NULL;
    DELETE FROM public.ai_messages WHERE conversation_id IN (SELECT id FROM public.ai_conversations WHERE company_id IS NOT NULL);
    DELETE FROM public.ai_conversations WHERE company_id IS NOT NULL;
    -- Aceptaciones legales: solo se conservan las del personal.
    DELETE FROM public.legal_acceptances WHERE user_id IS NULL OR NOT user_id = ANY (v_trabajadores);
    UPDATE public.legal_acceptances SET company_id = NULL WHERE company_id IS NOT NULL;

    -- Referencia circular propuesta Custom ↔ documento vigente.
    UPDATE public.maintenance_custom_proposals SET current_document_id = NULL WHERE current_document_id IS NOT NULL;

    -- Tablas de cliente: por pasadas, hasta vaciarlas (las claves ajenas siguen activas).
    LOOP
        v_pasada := v_pasada + 1;
        v_quedan := 0;
        v_bloqueos := '';
        FOREACH t IN ARRAY v_tablas_cliente LOOP
            CONTINUE WHEN to_regclass('public.' || t) IS NULL;
            BEGIN
                EXECUTE format('DELETE FROM public.%I', t);
                GET DIAGNOSTICS v_n = ROW_COUNT;
                IF v_n > 0 THEN v_resumen := v_resumen || format('%s=%s ', t, v_n); END IF;
            EXCEPTION WHEN foreign_key_violation OR restrict_violation THEN
                v_quedan := v_quedan + 1;
                v_bloqueos := v_bloqueos || format('[%s: %s] ', t, SQLERRM);
            END;
        END LOOP;
        EXIT WHEN v_quedan = 0;
        IF v_pasada >= 12 THEN
            RAISE EXCEPTION '259: tras % pasadas quedan % tablas de cliente con filas bloqueadas: %', v_pasada, v_quedan, v_bloqueos;
        END IF;
    END LOOP;

    FOREACH t IN ARRAY coalesce(v_tablas_trigger, '{}') LOOP EXECUTE format('ALTER TABLE %s ENABLE TRIGGER USER', t); END LOOP;
    IF EXISTS (SELECT 1 FROM pg_trigger tg WHERE NOT tg.tgisinternal AND tg.tgenabled <> 'O') THEN
        RAISE EXCEPTION '259: alguna protección no ha quedado activa';
    END IF;

    -- Cuentas de cliente (todas las que no son del personal), con las protecciones activas: el
    -- trigger de la 257 redacta su rastro en security_audit_log.
    DELETE FROM auth.users u WHERE NOT u.id = ANY (v_trabajadores);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_resumen := v_resumen || format('auth.users=%s ', v_n);

    -- Contadores: el primer cliente real empieza en 1 (facturas F/H/MNT y rectificativas: tabla
    -- invoice_number_series vaciada arriba; secuencias de mantenimiento y de tickets).
    IF to_regclass('public.maintenance_invoice_number_seq') IS NOT NULL THEN
        PERFORM setval('public.maintenance_invoice_number_seq', 1, false);
    END IF;
    IF to_regclass('public.support_ticket_number_seq') IS NOT NULL THEN
        PERFORM setval('public.support_ticket_number_seq', 1, false);
    END IF;

    RAISE NOTICE '259: % pasadas; borrado: %', v_pasada, v_resumen;
END
$purga$;
