-- ============================================================
-- 187 — Alineación de permisos Storage ↔ RPC y notas de revisión
--
-- Detectado al alinear modira-employee con la BD (28-nov-2026):
--
--   1. Las policies RESTRICTIVE de subida exigían "<recurso>.create"
--      mientras la RPC que registra el documento exige otro permiso,
--      de modo que una misma operación requería dos permisos:
--        project-documents     storage: projects.create      RPC attach_project_document: projects.update
--        maintenance-invoices  storage: maintenance.create   RPC attach_maintenance_invoice_document: maintenance.update
--        maintenance-proposals storage: maintenance_proposals.create  RPC (revisión/adjunto): maintenance_proposals.update
--        expense-documents     storage: expenses.create      RPC attach_expense_document: expenses.documents
--      Storage pasa a exigir el mismo permiso que la RPC (una sola
--      autoridad por operación). Las policies PERMISSIVE de ruta y
--      existencia de fila se mantienen sin cambios.
--   2. F-10 storage: la subida a expense-documents no exigía que la
--      ruta perteneciera a un gasto existente y no había policy de
--      borrado (delete_expense_document dejaba el PDF huérfano).
--   3. EMP-04: el backoffice guardaba review_notes de las solicitudes
--      de cambio de empresa con UPDATE directo, que authenticated no
--      tiene. Nueva RPC con el mismo permiso que la resolución.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. PERMISO DE SUBIDA = PERMISO DE LA RPC
-- ============================================================

DROP POLICY IF EXISTS project_documents_storage_rbac_insert ON storage.objects;
CREATE POLICY project_documents_storage_rbac_insert
    ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
    WITH CHECK (
        bucket_id <> 'project-documents'
        OR NOT public.current_user_is_worker()
        OR public.current_worker_has_permission('projects.update')
    );

DROP POLICY IF EXISTS maintenance_invoices_storage_rbac_insert ON storage.objects;
CREATE POLICY maintenance_invoices_storage_rbac_insert
    ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
    WITH CHECK (
        bucket_id <> 'maintenance-invoices'
        OR NOT public.current_user_is_worker()
        OR public.current_worker_has_permission('maintenance.update')
    );

DROP POLICY IF EXISTS maintenance_proposals_storage_rbac_insert ON storage.objects;
CREATE POLICY maintenance_proposals_storage_rbac_insert
    ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
    WITH CHECK (
        bucket_id <> 'maintenance-proposals'
        OR NOT public.current_user_is_worker()
        OR public.current_worker_has_permission('maintenance_proposals.update')
    );


-- ============================================================
-- 2. EXPENSE-DOCUMENTS
-- ============================================================

DROP POLICY IF EXISTS expense_documents_storage_worker_insert ON storage.objects;
CREATE POLICY expense_documents_storage_worker_insert
    ON storage.objects FOR INSERT TO authenticated
    WITH CHECK (
        bucket_id = 'expense-documents'
        AND public.current_user_is_active()
        AND public.current_user_is_worker()
        AND public.current_worker_has_permission('expenses.documents')
        AND name ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[^/]+\.pdf$'
        AND EXISTS (
            SELECT 1
            FROM public.expenses e
            WHERE e.id::text = lower(split_part(objects.name, '/', 1))
        )
    );

DROP POLICY IF EXISTS expense_documents_storage_worker_update ON storage.objects;
CREATE POLICY expense_documents_storage_worker_update
    ON storage.objects FOR UPDATE TO authenticated
    USING (
        bucket_id = 'expense-documents'
        AND public.current_user_is_active()
        AND public.current_user_is_worker()
        AND public.current_worker_has_permission('expenses.documents')
    )
    WITH CHECK (
        bucket_id = 'expense-documents'
        AND public.current_user_is_active()
        AND public.current_user_is_worker()
        AND public.current_worker_has_permission('expenses.documents')
        AND name ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[^/]+\.pdf$'
        AND EXISTS (
            SELECT 1
            FROM public.expenses e
            WHERE e.id::text = lower(split_part(objects.name, '/', 1))
        )
    );

DROP POLICY IF EXISTS expense_documents_storage_worker_delete ON storage.objects;
CREATE POLICY expense_documents_storage_worker_delete
    ON storage.objects FOR DELETE TO authenticated
    USING (
        bucket_id = 'expense-documents'
        AND public.current_user_is_active()
        AND public.current_user_is_worker()
        AND public.current_worker_has_permission('expenses.documents')
        -- Solo PDF ya desvinculados (delete_expense_document borra la fila primero).
        AND NOT EXISTS (
            SELECT 1
            FROM public.expense_documents d
            WHERE d.storage_path = objects.name
        )
    );


-- ============================================================
-- 3. NOTAS DE REVISIÓN DE CAMBIOS DE EMPRESA
-- ============================================================

CREATE OR REPLACE FUNCTION public.set_company_change_request_review_notes(
    p_request_id uuid,
    p_review_notes text
)
RETURNS public.company_change_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_request public.company_change_requests;
    v_notes TEXT;
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado';
    END IF;

    -- Mismo permiso que resolve_company_change_request.
    PERFORM public.require_current_worker_permission('companies.update');

    IF p_request_id IS NULL THEN
        RAISE EXCEPTION 'La solicitud es obligatoria';
    END IF;

    v_notes := NULLIF(BTRIM(COALESCE(p_review_notes, '')), '');

    IF v_notes IS NOT NULL AND LENGTH(v_notes) > 5000 THEN
        RAISE EXCEPTION 'Las notas no pueden superar 5000 caracteres';
    END IF;

    PERFORM public.enforce_security_rate_limit(
        'company_change_requests:review_notes:' || auth.uid()::TEXT,
        60,
        3600
    );

    UPDATE public.company_change_requests
    SET
        review_notes = v_notes,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_request_id
    RETURNING * INTO v_request;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Solicitud no encontrada';
    END IF;

    RETURN v_request;

END;
$function$;

REVOKE ALL ON FUNCTION public.set_company_change_request_review_notes(uuid, text)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_company_change_request_review_notes(uuid, text)
    TO authenticated;

COMMIT;
