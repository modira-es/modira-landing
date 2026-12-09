-- ============================================================================
-- 232 · Permisos de las funciones nuevas (228-231)
-- ============================================================================
-- Las funciones de trigger heredaban EXECUTE para PUBLIC (anon incluido).
-- No son invocables por RPC con efecto, pero el linter las señala y no hay
-- razón para exponerlas. invoice_number_is_provisional recibe search_path fijo.
-- ============================================================================
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'public.guard_invoice_fiscal_issuance()',
    'public.require_new_invoice_is_draft()',
    'public.assign_maintenance_invoice_number_and_issuer()',
    'public.guard_legal_acceptance_document()',
    'public.require_quotation_contract_acceptance()',
    'public.protect_maintenance_invoice_snapshot_at()'
  ] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
END $$;

REVOKE ALL ON FUNCTION public.fiscal_issuer_missing_fields() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fiscal_issuer_missing_fields() TO authenticated, service_role;

ALTER FUNCTION public.invoice_number_is_provisional(text) SET search_path TO 'pg_catalog', 'public', 'pg_temp';
REVOKE ALL ON FUNCTION public.legal_document_quality_issues(text, text) FROM PUBLIC, anon;
