-- ============================================================
-- 184 — Remediación de auditoría: reglas de negocio y
--        correcciones funcionales verificadas
--
--   1. F-04/C-04  respond_to_quotation permitía aceptar un presupuesto
--                 con versión oficial sin el documento firmado que
--                 introdujeron las migraciones 171/172 (la firma solo
--                 se exigía en una pantalla). Para presupuestos con
--                 flujo oficial la aceptación exige ahora la firma de
--                 esa versión por el propio cliente.
--                 finalize_quotation_signed_acceptance inserta la firma
--                 antes de llamar a respond_to_quotation, por lo que el
--                 flujo firmado no cambia. Los presupuestos antiguos
--                 sin flujo oficial (ruta legacy) no tienen proceso de
--                 firma y se mantienen como estaban.
--   2. F-08       invoices.estado sin CHECK; una factura 'cancelada'
--                 podía reactivarse.
--   3. P-03       request/accept_project_ownership_transfer usaban la
--                 columna inexistente projects.state (fallaban siempre).
--   4. F-01       Permisos expenses.pay, expenses.documents y
--                 expenses.allocate exigidos por 8 RPC de gastos pero
--                 inexistentes en el catálogo: nadie podía pagar,
--                 adjuntar ni imputar gastos. Se crean y asignan a los
--                 roles de sistema direction y accounting (los que ya
--                 tienen expenses.create/update).
--   5. F-12/P-15  can_user_pay_project_invoice aceptaba un p_user_id
--                 arbitrario (oráculo dentro de la empresa).
--   6. RBAC-11    create_client_notification: exigir projects.update.
--   7. RBAC-06    log_activity: sin llamadas desde ninguna app; solo lo
--                 usan funciones internas SECURITY DEFINER. Se retira
--                 EXECUTE a authenticated para evitar falsificar el log.
--   8. LAN-02     Las páginas legales públicas leen legal_documents sin
--                 sesión, pero anon no tenía SELECT. Se concede lectura
--                 únicamente de los documentos vigentes.
--   9. P-16       create_project_task sin pg_temp en search_path.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. ACEPTACIÓN DE PRESUPUESTOS CON VERSIÓN OFICIAL => FIRMA
-- ============================================================

CREATE OR REPLACE FUNCTION public.respond_to_quotation(
    p_estado text,
    p_quotation_id uuid
)
RETURNS public.quotations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $function$
DECLARE
  v_state public.quotation_workflow_state%ROWTYPE;
  v_version public.quotation_official_versions%ROWTYPE;
  v_quotation public.quotations%ROWTYPE;
  v_result public.quotations%ROWTYPE;
  v_action text;
BEGIN
  v_action := initcap(lower(btrim(COALESCE(p_estado, ''))));
  IF v_action NOT IN ('Aceptado', 'Rechazado') THEN
    RAISE EXCEPTION 'Respuesta no válida';
  END IF;

  -- Bloquear primero quotations y después el estado, en el mismo orden que
  -- request_quotation_changes/publish para reducir el riesgo de deadlocks.
  SELECT * INTO v_quotation
  FROM public.quotations
  WHERE id = p_quotation_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Presupuesto no encontrado'; END IF;

  -- Compatibilidad con presupuestos antiguos/no migrados.
  SELECT * INTO v_state
  FROM public.quotation_workflow_state
  WHERE quotation_id = p_quotation_id
  FOR UPDATE;
  IF NOT FOUND THEN
    IF public.current_user_is_worker() THEN
      PERFORM public.require_current_worker_permission('quotations.update');
    END IF;
    RETURN public.respond_to_quotation__legacy_113(v_action, p_quotation_id);
  END IF;

  IF auth.uid() IS NULL OR public.current_user_is_worker() THEN
    RAISE EXCEPTION 'La respuesta formal debe realizarla el cliente autenticado';
  END IF;
  IF NOT public.current_user_is_active() THEN
    RAISE EXCEPTION 'La cuenta no está activa';
  END IF;
  IF v_state.workflow_status <> 'presented' THEN
    RAISE EXCEPTION 'No puedes responder mientras el presupuesto está en revisión o ya ha sido resuelto';
  END IF;

  IF NOT (
    v_quotation.user_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.clients c
      WHERE c.id = v_quotation.client_id AND c.profile_id = auth.uid()
    )
  ) THEN
    RAISE EXCEPTION 'No tienes acceso a este presupuesto';
  END IF;

  SELECT * INTO v_version
  FROM public.quotation_official_versions
  WHERE id = v_state.current_version_id
    AND quotation_id = p_quotation_id
    AND is_current = true
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'No se encuentra la versión oficial actual'; END IF;

  IF v_version.document_path IS NULL OR v_version.document_sha256 IS NULL
     OR v_quotation.document_path IS DISTINCT FROM v_version.document_path
     OR lower(COALESCE(v_quotation.document_sha256, '')) IS DISTINCT FROM lower(COALESCE(v_version.document_sha256, '')) THEN
    RAISE EXCEPTION 'El PDF de la versión oficial no está generado o no coincide con su huella digital';
  END IF;

  -- La aceptación de una versión oficial exige su firma por el
  -- cliente (finalize_quotation_signed_acceptance la registra justo
  -- antes de llamar a esta función, en la misma transacción).
  IF v_action = 'Aceptado' AND NOT EXISTS (
    SELECT 1
    FROM public.quotation_signed_documents s
    WHERE s.quotation_id = p_quotation_id
      AND s.official_version_id = v_version.id
      AND s.signer_user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Para aceptar este presupuesto debes firmar el documento oficial'
      USING ERRCODE = '42501';
  END IF;

  PERFORM public.enforce_security_rate_limit(
    'quotation_response:' || v_action || ':' || auth.uid()::text, 10, 3600
  );

  -- Mantiene las validaciones, el acuse PDF, la instantánea y la aceptación
  -- contractual de la función legacy actual.
  v_result := public.respond_to_quotation__legacy_113(v_action, p_quotation_id);

  UPDATE public.quotation_workflow_state
  SET workflow_status = CASE WHEN v_action = 'Aceptado' THEN 'accepted' ELSE 'rejected' END,
      updated_at = now(),
      updated_by = auth.uid()
  WHERE quotation_id = p_quotation_id;

  UPDATE public.quotation_official_versions
  SET client_response = v_action,
      responded_by = auth.uid(),
      responded_at = now()
  WHERE id = v_version.id;

  -- Notificación al trabajador que publicó la versión vigente.
  INSERT INTO public.notifications (user_id, project_id, tipo, titulo, mensaje, metadata)
  VALUES (
    v_version.published_by,
    v_quotation.project_id,
    'quotation',
    CASE WHEN v_action = 'Aceptado' THEN 'Presupuesto aceptado' ELSE 'Presupuesto rechazado' END,
    'El cliente ha ' || CASE WHEN v_action = 'Aceptado' THEN 'aceptado' ELSE 'rechazado' END
      || ' el presupuesto ' || COALESCE(v_quotation.numero_presupuesto, '')
      || ' (' || v_version.version_label || ').',
    jsonb_build_object(
      'event', CASE WHEN v_action = 'Aceptado' THEN 'quotation_accepted' ELSE 'quotation_rejected' END,
      'quotation_id', v_quotation.id,
      'version_id', v_version.id,
      'version_label', v_version.version_label
    )
  );

  RETURN v_result;
END;
$function$;


-- ============================================================
-- 2. ESTADOS DE FACTURA
-- ============================================================

ALTER TABLE public.invoices
    DROP CONSTRAINT IF EXISTS invoices_estado_check;

ALTER TABLE public.invoices
    ADD CONSTRAINT invoices_estado_check
    CHECK (estado IN ('borrador', 'pendiente', 'pagada', 'vencida', 'cancelada'))
    NOT VALID;

-- Los valores actuales (borrador, pagada, pendiente, vencida) cumplen
-- el CHECK; se valida explícitamente.
ALTER TABLE public.invoices
    VALIDATE CONSTRAINT invoices_estado_check;


CREATE OR REPLACE FUNCTION public.guard_invoice_cancelled_terminal()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
BEGIN
    -- Una factura anulada no se reactiva: la corrección se hace con
    -- una factura rectificativa.
    IF OLD.estado = 'cancelada'
       AND NEW.estado IS DISTINCT FROM 'cancelada'
    THEN
        RAISE EXCEPTION 'Una factura cancelada no puede cambiar de estado; emite una factura rectificativa'
            USING ERRCODE = '42501';
    END IF;

    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.guard_invoice_cancelled_terminal()
    FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS invoices_guard_cancelled_terminal ON public.invoices;

CREATE TRIGGER invoices_guard_cancelled_terminal
    BEFORE UPDATE OF estado ON public.invoices
    FOR EACH ROW
    EXECUTE FUNCTION public.guard_invoice_cancelled_terminal();


-- ============================================================
-- 3. TRANSFERENCIA DE PROPIEDAD DE PROYECTOS (projects.estado)
-- ============================================================

CREATE OR REPLACE FUNCTION public.request_project_ownership_transfer(
    p_project_id uuid,
    p_new_owner_id uuid,
    p_reason text DEFAULT NULL::text
)
RETURNS public.project_ownership_transfers
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $function$
DECLARE
    v_project public.projects;
    v_new_owner public.profiles;
    v_transfer public.project_ownership_transfers;
    v_snapshot JSONB;
    v_hash TEXT;
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado';
    END IF;

    IF NOT public.current_user_is_active() THEN
        RAISE EXCEPTION 'La cuenta no está activa';
    END IF;

    SELECT *
    INTO v_project
    FROM public.projects
    WHERE id = p_project_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Proyecto no encontrado';
    END IF;

    -- Solo el propietario actual puede solicitar la transferencia.
    IF v_project.user_id IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'Solo el propietario actual puede solicitar la transferencia';
    END IF;

    IF p_new_owner_id IS NULL THEN
        RAISE EXCEPTION 'El nuevo propietario es obligatorio';
    END IF;

    IF p_new_owner_id = auth.uid() THEN
        RAISE EXCEPTION 'El nuevo propietario debe ser diferente al propietario actual';
    END IF;

    IF p_reason IS NOT NULL AND LENGTH(p_reason) > 2000 THEN
        RAISE EXCEPTION 'El motivo no puede superar 2000 caracteres';
    END IF;

    SELECT *
    INTO v_new_owner
    FROM public.profiles
    WHERE id = p_new_owner_id
      AND status = 'active'
      AND company_id = v_project.company_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'El nuevo propietario debe ser un usuario activo de la misma empresa';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.project_ownership_transfers t
        WHERE t.project_id = v_project.id
          AND t.status IN ('pending_approval', 'pending_acceptance')
    ) THEN
        RAISE EXCEPTION 'Ya existe una transferencia pendiente para este proyecto';
    END IF;

    v_snapshot := jsonb_build_object(
        'project_id', v_project.id,
        'company_id', v_project.company_id,
        'previous_owner_id', v_project.user_id,
        'new_owner_id', p_new_owner_id,
        'project_state', v_project.estado,
        'project_client_id', v_project.client_id,
        'created_at', v_project.created_at,
        'captured_at', CURRENT_TIMESTAMP
    );

    v_hash := encode(extensions.digest(v_snapshot::text, 'sha256'), 'hex');

    INSERT INTO public.project_ownership_transfers (
        project_id,
        company_id,
        previous_owner_id,
        requested_new_owner_id,
        requested_by,
        reason,
        status,
        project_snapshot,
        project_snapshot_hash,
        acknowledgement_text_version
    )
    VALUES (
        v_project.id,
        v_project.company_id,
        v_project.user_id,
        p_new_owner_id,
        auth.uid(),
        p_reason,
        'pending_approval',
        v_snapshot,
        v_hash,
        'project_ownership_transfer_v1'
    )
    RETURNING * INTO v_transfer;

    RETURN v_transfer;

END;
$function$;


CREATE OR REPLACE FUNCTION public.accept_project_ownership_transfer(p_transfer_id uuid)
RETURNS public.project_ownership_transfers
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $function$
DECLARE
    v_transfer public.project_ownership_transfers;
    v_project public.projects;
    v_snapshot JSONB;
    v_hash TEXT;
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

    IF v_transfer.status <> 'pending_acceptance' THEN
        RAISE EXCEPTION 'La transferencia no está pendiente de aceptación';
    END IF;

    IF v_transfer.requested_new_owner_id IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'Solo el nuevo propietario puede aceptar esta transferencia';
    END IF;

    SELECT *
    INTO v_project
    FROM public.projects
    WHERE id = v_transfer.project_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Proyecto no encontrado';
    END IF;

    IF v_project.user_id IS DISTINCT FROM v_transfer.previous_owner_id THEN
        RAISE EXCEPTION 'El propietario actual del proyecto ya no coincide con la transferencia';
    END IF;

    -- El nuevo propietario debe seguir perteneciendo a la empresa del
    -- proyecto en el momento de aceptar.
    IF public.current_user_company_id() IS DISTINCT FROM v_project.company_id THEN
        RAISE EXCEPTION 'Ya no perteneces a la empresa de este proyecto';
    END IF;

    v_snapshot := jsonb_build_object(
        'transfer_id', v_transfer.id,
        'project_id', v_project.id,
        'company_id', v_project.company_id,
        'previous_owner_id', v_transfer.previous_owner_id,
        'new_owner_id', auth.uid(),
        'project_state', v_project.estado,
        'project_client_id', v_project.client_id,
        'transfer_project_snapshot', v_transfer.project_snapshot,
        'accepted_at', CURRENT_TIMESTAMP
    );

    v_hash := encode(extensions.digest(v_snapshot::text, 'sha256'), 'hex');

    -- Cerrar propietario anterior.
    UPDATE public.project_ownership_history
    SET ended_at = CURRENT_TIMESTAMP
    WHERE project_id = v_project.id
      AND ended_at IS NULL;

    -- Crear nuevo periodo de propiedad.
    INSERT INTO public.project_ownership_history (
        project_id,
        owner_user_id,
        started_at,
        reason
    )
    VALUES (
        v_project.id,
        auth.uid(),
        CURRENT_TIMESTAMP,
        'ownership_transfer'
    );

    -- El cambio real de propietario ocurre SOLO aquí.
    UPDATE public.projects
    SET
        user_id = auth.uid(),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = v_project.id;

    UPDATE public.project_ownership_transfers
    SET
        status = 'accepted',
        accepted_by = auth.uid(),
        accepted_at = CURRENT_TIMESTAMP,
        terms_snapshot = v_snapshot,
        terms_hash = v_hash,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_transfer_id
    RETURNING * INTO v_transfer;

    RETURN v_transfer;

END;
$function$;


-- ============================================================
-- 4. PERMISOS DE GASTOS INEXISTENTES
-- ============================================================

INSERT INTO public.worker_permissions (code, resource, action, description)
VALUES
    ('expenses.pay', 'expenses', 'pay',
     'Registrar, confirmar y cancelar pagos de gastos'),
    ('expenses.documents', 'expenses', 'documents',
     'Adjuntar y eliminar documentos de gastos'),
    ('expenses.allocate', 'expenses', 'allocate',
     'Imputar gastos a proyectos')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM public.worker_roles r
CROSS JOIN public.worker_permissions p
WHERE r.code IN ('direction', 'accounting')
  AND p.code IN ('expenses.pay', 'expenses.documents', 'expenses.allocate')
ON CONFLICT DO NOTHING;


-- ============================================================
-- 5. can_user_pay_project_invoice: SIN USUARIO ARBITRARIO
-- ============================================================

CREATE OR REPLACE FUNCTION public.can_user_pay_project_invoice(
    p_invoice_id uuid,
    p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_invoice public.invoices;
    v_project public.projects;
BEGIN

    IF p_user_id IS NULL THEN
        RETURN FALSE;
    END IF;

    -- Con sesión de usuario solo se puede consultar por uno mismo.
    IF auth.uid() IS NOT NULL AND p_user_id IS DISTINCT FROM auth.uid() THEN
        RETURN FALSE;
    END IF;

    SELECT *
    INTO v_invoice
    FROM public.invoices
    WHERE id = p_invoice_id;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    IF v_invoice.estado = 'borrador' THEN
        RETURN FALSE;
    END IF;

    IF v_invoice.project_id IS NULL THEN
        RETURN FALSE;
    END IF;

    SELECT *
    INTO v_project
    FROM public.projects
    WHERE id = v_invoice.project_id;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    RETURN
        v_project.user_id = p_user_id
        AND v_project.company_id = public.current_user_company_id();

END;
$function$;


-- ============================================================
-- 6. create_client_notification: PERMISO EXPLÍCITO
-- ============================================================

CREATE OR REPLACE FUNCTION public.create_client_notification(
    p_project_id uuid,
    p_tipo text,
    p_titulo text,
    p_mensaje text,
    p_metadata jsonb DEFAULT NULL::jsonb
)
RETURNS public.notifications
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado';
    END IF;

    PERFORM public.require_current_worker_permission('projects.update');

    PERFORM public.enforce_security_rate_limit(
        'notifications:create:' || auth.uid()::TEXT,
        60,
        3600
    );

    RETURN public.emit_project_client_notification(
        p_project_id,
        p_tipo,
        p_titulo,
        p_mensaje,
        p_metadata
    );

END;
$function$;


-- ============================================================
-- 7. log_activity: SOLO USO INTERNO
-- ============================================================

REVOKE ALL ON FUNCTION public.log_activity(text, text, uuid, text, jsonb)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.log_activity(text, text, uuid, text, jsonb)
    TO service_role;


-- ============================================================
-- 8. DOCUMENTOS LEGALES VIGENTES LEGIBLES SIN SESIÓN
-- ============================================================

GRANT SELECT ON TABLE public.legal_documents TO anon;

ALTER POLICY legal_documents_current_select
    ON public.legal_documents
    TO anon, authenticated;


-- ============================================================
-- 9. search_path
-- ============================================================

ALTER FUNCTION public.create_project_task(
    uuid, text, text, uuid, uuid, uuid, text, timestamp with time zone
) SET search_path = public, pg_temp;

COMMIT;
