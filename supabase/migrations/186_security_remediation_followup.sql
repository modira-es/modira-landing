-- ============================================================
-- 186 — Remediación de auditoría: segunda pasada de verificación
--
-- Hallazgos detectados al revisar de nuevo, tras 182-185, todas las
-- funciones SECURITY DEFINER ejecutables por authenticated y todas
-- las policies de storage:
--
--   1. F-07  storage: la rama q.user_id = auth.uid() de
--            quotation_documents_client_select permitía a una cuenta
--            BLOQUEADA con JWT aún vigente descargar sus PDF de
--            presupuesto. Se añade una policy RESTRICTIVE global que
--            exige cuenta activa para cualquier acceso a
--            storage.objects de un usuario autenticado.
--   2. storage: invoices_company_select no excluía borradores (la
--            policy de la tabla invoices sí). Hoy no hay borradores
--            con PDF; se alinea por defensa en profundidad.
--   3. reject_project_ownership_transfer no comprobaba cuenta activa.
--   4. C-14  support_tickets: el cliente podía fijar estado y
--            fecha_cierre al crear un ticket. Se limita el INSERT a las
--            columnas que decide el cliente y el UPDATE (solo workers
--            con support.update por RLS) a las que gestiona soporte.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. STORAGE: CUENTA ACTIVA OBLIGATORIA
-- ============================================================

DROP POLICY IF EXISTS storage_objects_require_active_account ON storage.objects;

CREATE POLICY storage_objects_require_active_account
    ON storage.objects
    AS RESTRICTIVE
    FOR ALL
    TO authenticated
    USING (public.current_user_is_active())
    WITH CHECK (public.current_user_is_active());


-- ============================================================
-- 2. STORAGE: PDF DE FACTURAS EN BORRADOR NO VISIBLES AL CLIENTE
-- ============================================================

DROP POLICY IF EXISTS invoices_company_select ON storage.objects;

CREATE POLICY invoices_company_select
    ON storage.objects
    FOR SELECT
    TO authenticated
    USING (
        bucket_id = 'invoices'
        AND EXISTS (
            SELECT 1
            FROM public.invoices i
            WHERE i.document_path = objects.name
              AND i.company_id = public.current_user_company_id()
              AND i.estado IS DISTINCT FROM 'borrador'
        )
    );


-- ============================================================
-- 3. RECHAZO DE TRANSFERENCIA: CUENTA ACTIVA
-- ============================================================

CREATE OR REPLACE FUNCTION public.reject_project_ownership_transfer(p_transfer_id uuid)
RETURNS public.project_ownership_transfers
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_transfer public.project_ownership_transfers;
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado';
    END IF;

    IF NOT public.current_user_is_active() THEN
        RAISE EXCEPTION 'La cuenta no está activa';
    END IF;

    SELECT *
    INTO v_transfer
    FROM public.project_ownership_transfers
    WHERE id = p_transfer_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Transferencia no encontrada';
    END IF;

    IF v_transfer.requested_new_owner_id IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'Solo el nuevo propietario puede rechazar la transferencia';
    END IF;

    IF v_transfer.status <> 'pending_acceptance' THEN
        RAISE EXCEPTION 'La transferencia no está pendiente de aceptación';
    END IF;

    UPDATE public.project_ownership_transfers
    SET
        status = 'rejected',
        accepted_by = auth.uid(),
        accepted_at = CURRENT_TIMESTAMP,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_transfer_id
    RETURNING * INTO v_transfer;

    RETURN v_transfer;

END;
$function$;


-- ============================================================
-- 4. SUPPORT_TICKETS: COLUMNAS ESCRIBIBLES
-- ============================================================

REVOKE INSERT, UPDATE ON TABLE public.support_tickets FROM authenticated, anon;

GRANT INSERT (user_id, company_id, titulo, descripcion, prioridad)
    ON TABLE public.support_tickets TO authenticated;

GRANT UPDATE (titulo, descripcion, estado, prioridad)
    ON TABLE public.support_tickets TO authenticated;

COMMIT;
