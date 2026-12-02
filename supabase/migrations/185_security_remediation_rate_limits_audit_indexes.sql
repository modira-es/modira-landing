-- ============================================================
-- 185 — Remediación de auditoría: rate limiting, limpieza,
--        registro de cambios de seguridad e índices
--
--   1. M-16   consume_maintenance_contract_checkout_rate_limit estaba
--             vaciada "para pruebas". Se restaura la lógica original
--             de la migración 072 (4 intentos / empresa / 24 h).
--   2. M-17   record_cookie_consent (anon) sin ningún límite. Se limita
--             por IP observada (hash) y con un techo global.
--             submit_audit_request (anon) solo limitaba por IP; se
--             añade un techo global por hora sobre audit_requests para
--             acotar el abuso rotando IP (IPv6) o con cabecera ausente.
--   3. M-18   Las funciones de limpieza de rate limits existían pero no
--             estaban programadas; worker_write_rate_limits y
--             ai_anonymous_quota_periods no tenían limpieza.
--   4. RBAC-08/EMP-11  Sin rastro de cambios de roles, permisos,
--             estado de trabajadores, rol/estado/empresa de perfiles ni
--             nóminas. Nueva tabla append-only security_audit_log.
--             Para nóminas solo se registran identificadores y nombres
--             de columnas modificadas, nunca importes (minimización).
--   5. F-16   92 claves foráneas sin índice de cobertura.
--   6. F-14   Índice único duplicado en stripe_webhook_events.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. RATE LIMIT DE CONTRATACIÓN DE MANTENIMIENTO
-- ============================================================

CREATE OR REPLACE FUNCTION public.consume_maintenance_contract_checkout_rate_limit(
    p_company_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN

    IF p_company_id IS NULL THEN
        RAISE EXCEPTION 'company_id es obligatorio para aplicar el rate limit.';
    END IF;

    PERFORM public.enforce_security_rate_limit(
        'maintenance:contract_checkout:' || p_company_id::TEXT,
        4,
        86400
    );

END;
$function$;

REVOKE ALL ON FUNCTION public.consume_maintenance_contract_checkout_rate_limit(uuid)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.consume_maintenance_contract_checkout_rate_limit(uuid)
    TO service_role;


-- ============================================================
-- 2. FORMULARIOS ANÓNIMOS
-- ============================================================

CREATE OR REPLACE FUNCTION public.record_cookie_consent(p_analytics boolean)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_policy_version CONSTANT TEXT := '2026-09';
    v_consent_id UUID;
    v_ip TEXT;
BEGIN

    -- La decisión debe ser explícitamente TRUE o FALSE.
    IF p_analytics IS NULL THEN
        RAISE EXCEPTION 'Decisión de cookies no válida.';
    END IF;

    -- Límite por IP observada (se guarda solo su hash en la clave) y
    -- techo global para que no pueda inflarse la tabla.
    v_ip := public.observed_request_ip();

    IF v_ip IS NOT NULL THEN
        PERFORM public.enforce_security_rate_limit(
            'cookie_consent:ip:' || encode(
                extensions.digest(convert_to(v_ip, 'UTF8'), 'sha256'),
                'hex'
            ),
            30,
            3600
        );
    END IF;

    PERFORM public.enforce_security_rate_limit(
        'cookie_consent:global',
        1000,
        3600
    );

    INSERT INTO public.cookie_consents (analytics, policy_version)
    VALUES (p_analytics, v_policy_version)
    RETURNING id INTO v_consent_id;

    RETURN v_consent_id;

END;
$function$;

REVOKE ALL ON FUNCTION public.record_cookie_consent(boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.record_cookie_consent(boolean) TO anon, authenticated;


CREATE OR REPLACE FUNCTION public.limit_audit_requests_global()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
    -- Complementa el límite por IP de submit_audit_request.
    PERFORM public.enforce_security_rate_limit(
        'audit_requests:global',
        30,
        3600
    );
    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.limit_audit_requests_global()
    FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS audit_requests_global_rate_limit ON public.audit_requests;

CREATE TRIGGER audit_requests_global_rate_limit
    BEFORE INSERT ON public.audit_requests
    FOR EACH ROW
    EXECUTE FUNCTION public.limit_audit_requests_global();


-- ============================================================
-- 3. LIMPIEZA PROGRAMADA DE TABLAS DE RATE LIMIT
-- ============================================================

CREATE OR REPLACE FUNCTION public.cleanup_worker_write_rate_limits()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
    v_deleted INTEGER;
BEGIN
    DELETE FROM public.worker_write_rate_limits
    WHERE updated_at < clock_timestamp() - INTERVAL '48 hours';

    GET DIAGNOSTICS v_deleted = ROW_COUNT;
    RETURN v_deleted;
END;
$function$;

CREATE OR REPLACE FUNCTION public.cleanup_ai_anonymous_quota_periods()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
    v_deleted INTEGER;
BEGIN
    -- Solo periodos ya cerrados y sin reservas en curso.
    DELETE FROM public.ai_anonymous_quota_periods
    WHERE period_ends_at < clock_timestamp() - INTERVAL '7 days'
      AND COALESCE(reserved_requests, 0) = 0;

    GET DIAGNOSTICS v_deleted = ROW_COUNT;
    RETURN v_deleted;
END;
$function$;

REVOKE ALL ON FUNCTION public.cleanup_worker_write_rate_limits() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cleanup_ai_anonymous_quota_periods() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cleanup_security_rate_limits() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cleanup_public_form_rate_limits() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cleanup_ai_rate_limits() FROM PUBLIC, anon, authenticated;

DO $$
DECLARE
    v_job RECORD;
BEGIN
    FOR v_job IN
        SELECT * FROM (VALUES
            ('modira-cleanup-security-rate-limits',    '7 * * * *',  'SELECT public.cleanup_security_rate_limits();'),
            ('modira-cleanup-public-form-rate-limits', '9 * * * *',  'SELECT public.cleanup_public_form_rate_limits();'),
            ('modira-cleanup-ai-rate-limits',          '11 * * * *', 'SELECT public.cleanup_ai_rate_limits();'),
            ('modira-cleanup-worker-write-rate-limits','13 * * * *', 'SELECT public.cleanup_worker_write_rate_limits();'),
            ('modira-cleanup-ai-anonymous-quota',      '25 4 * * *', 'SELECT public.cleanup_ai_anonymous_quota_periods();')
        ) AS j(jobname, schedule, command)
    LOOP
        IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = v_job.jobname) THEN
            PERFORM cron.unschedule(v_job.jobname);
        END IF;
        PERFORM cron.schedule(v_job.jobname, v_job.schedule, v_job.command);
    END LOOP;
END;
$$;


-- ============================================================
-- 4. REGISTRO DE CAMBIOS DE SEGURIDAD (APPEND-ONLY)
-- ============================================================

CREATE TABLE IF NOT EXISTS public.security_audit_log (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    occurred_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    actor_user_id UUID,
    db_role       TEXT NOT NULL DEFAULT current_user,
    action        TEXT NOT NULL CHECK (action IN ('INSERT', 'UPDATE', 'DELETE')),
    target_table  TEXT NOT NULL,
    target_id     TEXT,
    changed_columns TEXT[],
    old_data      JSONB,
    new_data      JSONB
);

CREATE INDEX IF NOT EXISTS idx_security_audit_log_occurred_at
    ON public.security_audit_log (occurred_at DESC);
CREATE INDEX IF NOT EXISTS idx_security_audit_log_target
    ON public.security_audit_log (target_table, target_id);
CREATE INDEX IF NOT EXISTS idx_security_audit_log_actor
    ON public.security_audit_log (actor_user_id);

ALTER TABLE public.security_audit_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.security_audit_log FORCE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.security_audit_log FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.security_audit_log TO authenticated;
GRANT SELECT, INSERT ON TABLE public.security_audit_log TO service_role;

DROP POLICY IF EXISTS security_audit_log_worker_select ON public.security_audit_log;

CREATE POLICY security_audit_log_worker_select
    ON public.security_audit_log
    FOR SELECT
    TO authenticated
    USING (
        public.current_user_is_worker()
        AND public.current_worker_has_permission('system.audit.read')
    );

COMMENT ON TABLE public.security_audit_log IS
'Registro append-only de cambios de roles, permisos, estado de trabajadores, rol/estado/empresa de perfiles y operaciones de nóminas (sin importes). Escrito solo por triggers.';


CREATE OR REPLACE FUNCTION public.prevent_security_audit_log_mutation()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
BEGIN
    RAISE EXCEPTION 'El registro de auditoría de seguridad no puede modificarse ni eliminarse';
END;
$function$;

REVOKE ALL ON FUNCTION public.prevent_security_audit_log_mutation()
    FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS security_audit_log_immutable ON public.security_audit_log;

CREATE TRIGGER security_audit_log_immutable
    BEFORE UPDATE OR DELETE ON public.security_audit_log
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_security_audit_log_mutation();


CREATE OR REPLACE FUNCTION public.record_security_audit_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_old JSONB;
    v_new JSONB;
    v_changed TEXT[];
    v_target_id TEXT;
    v_minimize BOOLEAN := TG_TABLE_NAME LIKE 'payroll\_%';
BEGIN

    IF TG_OP IN ('UPDATE', 'DELETE') THEN
        v_old := to_jsonb(OLD);
    END IF;

    IF TG_OP IN ('INSERT', 'UPDATE') THEN
        v_new := to_jsonb(NEW);
    END IF;

    IF TG_OP = 'UPDATE' THEN
        SELECT array_agg(k ORDER BY k)
        INTO v_changed
        FROM jsonb_object_keys(v_new) k
        WHERE v_new -> k IS DISTINCT FROM v_old -> k
          AND k NOT IN ('updated_at');

        -- Sin cambios relevantes: no registrar.
        IF v_changed IS NULL THEN
            RETURN NULL;
        END IF;
    END IF;

    v_target_id := COALESCE(
        v_new ->> 'id', v_old ->> 'id',
        v_new ->> 'auth_user_id', v_old ->> 'auth_user_id',
        CASE
            WHEN COALESCE(v_new, v_old) ? 'worker_auth_user_id'
                THEN COALESCE(v_new, v_old) ->> 'worker_auth_user_id'
                     || ':' || (COALESCE(v_new, v_old) ->> 'role_id')
            WHEN COALESCE(v_new, v_old) ? 'permission_id'
                THEN COALESCE(v_new, v_old) ->> 'role_id'
                     || ':' || (COALESCE(v_new, v_old) ->> 'permission_id')
        END
    );

    IF v_minimize THEN
        -- Nóminas: solo identificadores, nunca importes ni notas.
        v_old := CASE WHEN v_old IS NULL THEN NULL ELSE jsonb_strip_nulls(jsonb_build_object(
            'id', v_old -> 'id',
            'worker_id', v_old -> 'worker_id',
            'payroll_id', v_old -> 'payroll_id',
            'period_year', v_old -> 'period_year',
            'period_month', v_old -> 'period_month',
            'status', v_old -> 'status'
        )) END;
        v_new := CASE WHEN v_new IS NULL THEN NULL ELSE jsonb_strip_nulls(jsonb_build_object(
            'id', v_new -> 'id',
            'worker_id', v_new -> 'worker_id',
            'payroll_id', v_new -> 'payroll_id',
            'period_year', v_new -> 'period_year',
            'period_month', v_new -> 'period_month',
            'status', v_new -> 'status'
        )) END;
    END IF;

    INSERT INTO public.security_audit_log (
        actor_user_id,
        db_role,
        action,
        target_table,
        target_id,
        changed_columns,
        old_data,
        new_data
    )
    VALUES (
        auth.uid(),
        current_user,
        TG_OP,
        TG_TABLE_NAME,
        v_target_id,
        v_changed,
        v_old,
        v_new
    );

    RETURN NULL;

END;
$function$;

REVOKE ALL ON FUNCTION public.record_security_audit_event()
    FROM PUBLIC, anon, authenticated;


DO $$
DECLARE
    v_table TEXT;
BEGIN
    FOREACH v_table IN ARRAY ARRAY[
        'worker_role_assignments',
        'worker_role_permissions',
        'worker_roles',
        'worker_permissions',
        'workers',
        'payroll_records',
        'payroll_templates',
        'payroll_documents'
    ]
    LOOP
        EXECUTE format(
            'DROP TRIGGER IF EXISTS %I ON public.%I',
            v_table || '_security_audit', v_table
        );
        EXECUTE format(
            'CREATE TRIGGER %I AFTER INSERT OR UPDATE OR DELETE ON public.%I '
            'FOR EACH ROW EXECUTE FUNCTION public.record_security_audit_event()',
            v_table || '_security_audit', v_table
        );
    END LOOP;
END;
$$;

-- profiles: solo cambios de campos de seguridad (rol, estado, empresa).
DROP TRIGGER IF EXISTS profiles_security_audit ON public.profiles;

CREATE TRIGGER profiles_security_audit
    AFTER UPDATE OF rol, status, company_id ON public.profiles
    FOR EACH ROW
    WHEN (
        OLD.rol IS DISTINCT FROM NEW.rol
        OR OLD.status IS DISTINCT FROM NEW.status
        OR OLD.company_id IS DISTINCT FROM NEW.company_id
    )
    EXECUTE FUNCTION public.record_security_audit_event();


-- ============================================================
-- 5. ÍNDICES EN CLAVES FORÁNEAS
-- ============================================================

CREATE INDEX IF NOT EXISTS idx_account_deletion_requests_reviewed_by ON public.account_deletion_requests (reviewed_by);
CREATE INDEX IF NOT EXISTS idx_ai_usage_reservations_company_id ON public.ai_usage_reservations (company_id);
CREATE INDEX IF NOT EXISTS idx_ai_usage_reservations_user_id ON public.ai_usage_reservations (user_id);
CREATE INDEX IF NOT EXISTS idx_automations_user_id ON public.automations (user_id);
CREATE INDEX IF NOT EXISTS idx_budgets_user_id ON public.budgets (user_id);
CREATE INDEX IF NOT EXISTS idx_budgets_project_id ON public.budgets (project_id);
CREATE INDEX IF NOT EXISTS idx_companies_iva_aprobado_por ON public.companies (iva_aprobado_por);
CREATE INDEX IF NOT EXISTS idx_companies_iva_recomendado_por ON public.companies (iva_recomendado_por);
CREATE INDEX IF NOT EXISTS idx_companies_iva_recomendado_updated_by ON public.companies (iva_recomendado_updated_by);
CREATE INDEX IF NOT EXISTS idx_companies_created_by ON public.companies (created_by);
CREATE INDEX IF NOT EXISTS idx_company_iva_change_requests_reviewed_by ON public.company_iva_change_requests (reviewed_by);
CREATE INDEX IF NOT EXISTS idx_expense_approval_rules_category_id ON public.expense_approval_rules (category_id);
CREATE INDEX IF NOT EXISTS idx_expenses_updated_by ON public.expenses (updated_by);
CREATE INDEX IF NOT EXISTS idx_internal_tasks_completed_by_worker_id ON public.internal_tasks (completed_by_worker_id);
CREATE INDEX IF NOT EXISTS idx_internal_tasks_cancelled_by_worker_id ON public.internal_tasks (cancelled_by_worker_id);
CREATE INDEX IF NOT EXISTS idx_invoices_quotation_id ON public.invoices (quotation_id);
CREATE INDEX IF NOT EXISTS idx_invoices_user_id ON public.invoices (user_id);
CREATE INDEX IF NOT EXISTS idx_maintenance_checkout_locks_user_id ON public.maintenance_checkout_locks (user_id);
CREATE INDEX IF NOT EXISTS idx_maintenance_checkout_locks_plan_id ON public.maintenance_checkout_locks (plan_id);
CREATE INDEX IF NOT EXISTS idx_mcpcr_current_project_id ON public.maintenance_contract_project_change_requests (current_project_id);
CREATE INDEX IF NOT EXISTS idx_mcpcr_reviewed_by ON public.maintenance_contract_project_change_requests (reviewed_by);
CREATE INDEX IF NOT EXISTS idx_mcpcr_requested_by ON public.maintenance_contract_project_change_requests (requested_by);
CREATE INDEX IF NOT EXISTS idx_mcpcr_requested_project_id ON public.maintenance_contract_project_change_requests (requested_project_id);
CREATE INDEX IF NOT EXISTS idx_maintenance_contracts_iva_configured_by ON public.maintenance_contracts (iva_configured_by);
CREATE INDEX IF NOT EXISTS idx_mcpda_user_id ON public.maintenance_custom_proposal_document_acknowledgements (user_id);
CREATE INDEX IF NOT EXISTS idx_mcpda_company_id ON public.maintenance_custom_proposal_document_acknowledgements (company_id);
CREATE INDEX IF NOT EXISTS idx_mcpd_document_uploaded_by ON public.maintenance_custom_proposal_documents (document_uploaded_by);
CREATE INDEX IF NOT EXISTS idx_maintenance_custom_proposal_events_actor_id ON public.maintenance_custom_proposal_events (actor_id);
CREATE INDEX IF NOT EXISTS idx_maintenance_custom_proposals_reviewed_by ON public.maintenance_custom_proposals (reviewed_by);
CREATE INDEX IF NOT EXISTS idx_maintenance_custom_proposals_rejected_by ON public.maintenance_custom_proposals (rejected_by);
CREATE INDEX IF NOT EXISTS idx_maintenance_custom_proposals_quoted_by ON public.maintenance_custom_proposals (quoted_by);
CREATE INDEX IF NOT EXISTS idx_maintenance_custom_proposals_plan_id ON public.maintenance_custom_proposals (plan_id);
CREATE INDEX IF NOT EXISTS idx_maintenance_custom_proposals_accepted_by ON public.maintenance_custom_proposals (accepted_by);
CREATE INDEX IF NOT EXISTS idx_mcp_clarification_requested_by ON public.maintenance_custom_proposals (clarification_requested_by);
CREATE INDEX IF NOT EXISTS idx_maintenance_invoices_user_id ON public.maintenance_invoices (user_id);
CREATE INDEX IF NOT EXISTS idx_maintenance_iva_change_requests_reviewed_by ON public.maintenance_iva_change_requests (reviewed_by);
CREATE INDEX IF NOT EXISTS idx_marketing_campaign_daily_metrics_integration_id ON public.marketing_campaign_daily_metrics (integration_id);
CREATE INDEX IF NOT EXISTS idx_marketing_campaign_expenses_linked_by ON public.marketing_campaign_expenses (linked_by);
CREATE INDEX IF NOT EXISTS idx_marketing_campaigns_created_by ON public.marketing_campaigns (created_by);
CREATE INDEX IF NOT EXISTS idx_marketing_integrations_created_by ON public.marketing_integrations (created_by);
CREATE INDEX IF NOT EXISTS idx_marketing_lead_invoices_linked_by ON public.marketing_lead_invoices (linked_by);
CREATE INDEX IF NOT EXISTS idx_marketing_lead_quotations_linked_by ON public.marketing_lead_quotations (linked_by);
CREATE INDEX IF NOT EXISTS idx_marketing_leads_client_id ON public.marketing_leads (client_id);
CREATE INDEX IF NOT EXISTS idx_payments_quotation_id ON public.payments (quotation_id);
CREATE INDEX IF NOT EXISTS idx_payments_user_id ON public.payments (user_id);
CREATE INDEX IF NOT EXISTS idx_payroll_documents_uploaded_by ON public.payroll_documents (uploaded_by);
CREATE INDEX IF NOT EXISTS idx_payroll_records_updated_by ON public.payroll_records (updated_by);
CREATE INDEX IF NOT EXISTS idx_payroll_records_created_by ON public.payroll_records (created_by);
CREATE INDEX IF NOT EXISTS idx_payroll_templates_updated_by ON public.payroll_templates (updated_by);
CREATE INDEX IF NOT EXISTS idx_payroll_templates_created_by ON public.payroll_templates (created_by);
CREATE INDEX IF NOT EXISTS idx_project_milestones_created_by ON public.project_milestones (created_by);
CREATE INDEX IF NOT EXISTS idx_project_ownership_transfers_previous_owner_id ON public.project_ownership_transfers (previous_owner_id);
CREATE INDEX IF NOT EXISTS idx_project_ownership_transfers_accepted_by ON public.project_ownership_transfers (accepted_by);
CREATE INDEX IF NOT EXISTS idx_project_ownership_transfers_requested_by ON public.project_ownership_transfers (requested_by);
CREATE INDEX IF NOT EXISTS idx_project_ownership_transfers_approved_by ON public.project_ownership_transfers (approved_by);
CREATE INDEX IF NOT EXISTS idx_project_scope_acceptances_user_id ON public.project_scope_acceptances (user_id);
CREATE INDEX IF NOT EXISTS idx_project_scope_acceptances_company_id ON public.project_scope_acceptances (company_id);
CREATE INDEX IF NOT EXISTS idx_psa_scope_version_project ON public.project_scope_acceptances (scope_version_id, project_id);
CREATE INDEX IF NOT EXISTS idx_project_scope_change_requests_user_id ON public.project_scope_change_requests (user_id);
CREATE INDEX IF NOT EXISTS idx_project_scope_change_requests_company_id ON public.project_scope_change_requests (company_id);
CREATE INDEX IF NOT EXISTS idx_project_scope_change_requests_reviewed_by ON public.project_scope_change_requests (reviewed_by);
CREATE INDEX IF NOT EXISTS idx_pscr_scope_version_project ON public.project_scope_change_requests (scope_version_id, project_id);
CREATE INDEX IF NOT EXISTS idx_psda_scope_version_project ON public.project_scope_document_acknowledgements (scope_version_id, project_id);
CREATE INDEX IF NOT EXISTS idx_psda_company_id ON public.project_scope_document_acknowledgements (company_id);
CREATE INDEX IF NOT EXISTS idx_psda_user_id ON public.project_scope_document_acknowledgements (user_id);
CREATE INDEX IF NOT EXISTS idx_project_scope_versions_published_by ON public.project_scope_versions (published_by);
CREATE INDEX IF NOT EXISTS idx_project_scope_versions_created_by ON public.project_scope_versions (created_by);
CREATE INDEX IF NOT EXISTS idx_project_tasks_completed_by_worker_id ON public.project_tasks (completed_by_worker_id);
CREATE INDEX IF NOT EXISTS idx_project_tasks_cancelled_by_worker_id ON public.project_tasks (cancelled_by_worker_id);
CREATE INDEX IF NOT EXISTS idx_project_tasks_recommended_worker_id ON public.project_tasks (recommended_worker_id);
CREATE INDEX IF NOT EXISTS idx_quotation_change_requests_official_version_id ON public.quotation_change_requests (official_version_id);
CREATE INDEX IF NOT EXISTS idx_quotation_change_requests_resolved_by ON public.quotation_change_requests (resolved_by);
CREATE INDEX IF NOT EXISTS idx_quotation_change_requests_resolved_version_id ON public.quotation_change_requests (resolved_version_id);
CREATE INDEX IF NOT EXISTS idx_quotation_change_requests_requested_by ON public.quotation_change_requests (requested_by);
CREATE INDEX IF NOT EXISTS idx_quotation_official_versions_published_by ON public.quotation_official_versions (published_by);
CREATE INDEX IF NOT EXISTS idx_quotation_official_versions_responded_by ON public.quotation_official_versions (responded_by);
CREATE INDEX IF NOT EXISTS idx_quotation_workflow_drafts_company_id ON public.quotation_workflow_drafts (company_id);
CREATE INDEX IF NOT EXISTS idx_quotation_workflow_drafts_published_version_id ON public.quotation_workflow_drafts (published_version_id);
CREATE INDEX IF NOT EXISTS idx_quotation_workflow_drafts_created_by ON public.quotation_workflow_drafts (created_by);
CREATE INDEX IF NOT EXISTS idx_quotation_workflow_drafts_based_on_version_id ON public.quotation_workflow_drafts (based_on_version_id);
CREATE INDEX IF NOT EXISTS idx_quotation_workflow_state_updated_by ON public.quotation_workflow_state (updated_by);
CREATE INDEX IF NOT EXISTS idx_quotation_workflow_state_current_version_id ON public.quotation_workflow_state (current_version_id);
CREATE INDEX IF NOT EXISTS idx_quotations_client_id ON public.quotations (client_id);
CREATE INDEX IF NOT EXISTS idx_quotations_user_id ON public.quotations (user_id);
CREATE INDEX IF NOT EXISTS idx_quotations_project_scope_version_id ON public.quotations (project_scope_version_id);
CREATE INDEX IF NOT EXISTS idx_recurring_expense_forecasts_category_id ON public.recurring_expense_forecasts (category_id);
CREATE INDEX IF NOT EXISTS idx_recurring_expense_forecasts_supplier_id ON public.recurring_expense_forecasts (supplier_id);
CREATE INDEX IF NOT EXISTS idx_recurring_expense_forecasts_project_id ON public.recurring_expense_forecasts (project_id);
CREATE INDEX IF NOT EXISTS idx_recurring_expense_templates_category_id ON public.recurring_expense_templates (category_id);
CREATE INDEX IF NOT EXISTS idx_recurring_expense_templates_project_id ON public.recurring_expense_templates (project_id);
CREATE INDEX IF NOT EXISTS idx_recurring_expense_templates_supplier_id ON public.recurring_expense_templates (supplier_id);
CREATE INDEX IF NOT EXISTS idx_support_tickets_user_id ON public.support_tickets (user_id);


-- ============================================================
-- 6. ÍNDICE ÚNICO DUPLICADO
-- ============================================================
--
-- stripe_event_id ya está cubierto por la constraint UNIQUE
-- stripe_webhook_events_stripe_event_id_key; este índice es idéntico.

DROP INDEX IF EXISTS public.idx_stripe_webhook_events_event_id;

COMMIT;
