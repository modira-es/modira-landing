-- =============================================================================
-- 275 · Solicitudes de cambio de IVA de empresa para Contabilidad (funciones
--       por rol, 5).
--
-- company_iva_change_requests solo la lee el personal con companies.update
-- (Dirección y Comercial). Contabilidad, que factura con ese régimen, no la
-- veía. Se añade una lectura con invoices.read o finance.read, sin abrir la
-- tabla companies: solo nombre, NIF y el régimen aprobado actual.
-- No cambia quién aprueba o rechaza (resolve_company_iva_change_request,
-- companies.update). Ver la propuesta en docs/qa/funciones-por-rol/01-analisis.md.
-- Reversión: docs/qa/funciones-por-rol/reversion-275.sql (fuera del repo).
-- =============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.list_company_iva_change_requests(p_status text DEFAULT NULL, p_limit integer DEFAULT 100)
RETURNS TABLE (
    id uuid, company_id uuid, company_name text, company_tax_id text,
    current_iva_aplicado boolean, current_iva_porcentaje numeric,
    requested_iva_aplicado boolean, requested_iva_porcentaje numeric,
    reason text, status text, worker_notes text, reviewed_at timestamptz,
    created_at timestamptz, updated_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT public.current_worker_has_any_permission(ARRAY['invoices.read', 'finance.read', 'companies.update']) THEN
        RAISE EXCEPTION 'No tienes permiso para ver las solicitudes de IVA' USING ERRCODE = '42501';
    END IF;
    IF p_status IS NOT NULL AND p_status NOT IN ('pending', 'in_review', 'approved', 'rejected', 'cancelled') THEN
        RAISE EXCEPTION 'El estado no es válido';
    END IF;
    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 500 THEN
        RAISE EXCEPTION 'El límite debe estar entre 1 y 500';
    END IF;
    RETURN QUERY
    SELECT r.id, r.company_id, COALESCE(NULLIF(c.legal_name, ''), c.company_name)::text, c.cif_vat::text,
           c.iva_aprobado_aplicado, c.iva_aprobado_porcentaje,
           r.requested_iva_aplicado, r.requested_iva_porcentaje,
           r.reason, r.status, r.worker_notes, r.reviewed_at, r.created_at, r.updated_at
    FROM public.company_iva_change_requests r
    LEFT JOIN public.companies c ON c.id = r.company_id
    WHERE p_status IS NULL OR r.status = p_status
    ORDER BY (r.status IN ('pending', 'in_review')) DESC, r.created_at DESC
    LIMIT p_limit;
END;
$$;
REVOKE ALL ON FUNCTION public.list_company_iva_change_requests(text, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_company_iva_change_requests(text, integer) TO authenticated;

COMMIT;
