-- ============================================================
-- 191 — Segunda ronda de revisión independiente (28-nov-2026)
--
-- Confirmados con PoC en transacción revertida:
--
--   M1  finalize_quotation_signed_acceptance aceptaba cualquier ruta
--       del bucket quotations como "PDF firmado"; esa ruta pasaba a
--       ser legible por el cliente (quotation_signed_documents_client_select).
--       Un cliente podía declarar como firmado el PDF de otra empresa
--       y leerlo, y aceptar sin un documento firmado real. La Edge
--       Function set-quotation-document-hash genera siempre
--       <company_id>/<numero_presupuesto>_signed.pdf y lo sube con
--       service_role (los clientes no pueden escribir en storage): se
--       exige exactamente esa ruta y que el documento fuente sea el de
--       la versión oficial vigente del mismo presupuesto.
--   M2  Policies de storage del bucket invoices permitían a un worker
--       sobrescribir o borrar el PDF de una factura ya emitida (la fila
--       y su hash seguían apuntando al original). Solo borradores,
--       igual que maintenance-invoices.
--   B1  get_project_task_history, update_project_task y
--       add_project_task_comment no aplicaban la visibilidad de tareas
--       que sí aplica get_project_task. Se centraliza en
--       current_worker_can_view_project_task() y se impone en triggers
--       de project_tasks y project_task_updates (todas las RPC).
--   B2  Con system.roles.manage se podía retirar el rol direction (o
--       cualquier rol con permisos que el actor no posee) a otro
--       trabajador. Regla simétrica a la de concesión (migración 182).
--   B3  set_profile_status / admin_set_profile_status podían activar
--       una cuenta pending_legal sin aceptación de las condiciones.
--   B4  Policies de lectura de quotation_acceptances,
--       project_scope_acceptances y project_scope_change_requests
--       filtraban solo por user_id: un ex-miembro seguía leyendo los
--       snapshots de su empresa anterior.
-- ============================================================

BEGIN;

-- ============================================================
-- M1. PDF FIRMADO: RUTA CANÓNICA Y DOCUMENTO FUENTE VIGENTE
-- ============================================================

CREATE OR REPLACE FUNCTION public.validate_quotation_signed_document()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_quotation public.quotations;
    v_version public.quotation_official_versions;
BEGIN

    SELECT * INTO v_quotation
    FROM public.quotations
    WHERE id = NEW.quotation_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Presupuesto no encontrado';
    END IF;

    SELECT * INTO v_version
    FROM public.quotation_official_versions
    WHERE id = NEW.official_version_id
      AND quotation_id = NEW.quotation_id
      AND is_current = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La versión oficial no corresponde al presupuesto o no está vigente';
    END IF;

    IF NEW.signed_document_path IS DISTINCT FROM
       (v_quotation.company_id::text || '/' || v_quotation.numero_presupuesto || '_signed.pdf')
    THEN
        RAISE EXCEPTION 'Ruta del documento firmado no válida'
            USING ERRCODE = '42501';
    END IF;

    IF NEW.source_document_path IS DISTINCT FROM v_version.document_path
       OR lower(COALESCE(NEW.source_document_sha256, '')) IS DISTINCT FROM lower(COALESCE(v_version.document_sha256, ''))
    THEN
        RAISE EXCEPTION 'El documento fuente no coincide con la versión oficial vigente'
            USING ERRCODE = '42501';
    END IF;

    RETURN NEW;

END;
$function$;

REVOKE ALL ON FUNCTION public.validate_quotation_signed_document()
    FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS quotation_signed_documents_validate ON public.quotation_signed_documents;

CREATE TRIGGER quotation_signed_documents_validate
    BEFORE INSERT ON public.quotation_signed_documents
    FOR EACH ROW
    EXECUTE FUNCTION public.validate_quotation_signed_document();


-- ============================================================
-- M2. PDF DE FACTURAS: SOLO SE MODIFICA/BORRA EN BORRADOR
-- ============================================================

DROP POLICY IF EXISTS invoice_documents_worker_update ON storage.objects;
CREATE POLICY invoice_documents_worker_update
    ON storage.objects FOR UPDATE TO authenticated
    USING (
        bucket_id = 'invoices'
        AND public.current_user_is_worker()
        AND EXISTS (
            SELECT 1 FROM public.invoices i
            WHERE objects.name = (i.numero_factura || '.pdf')
              AND i.estado = 'borrador'
        )
    )
    WITH CHECK (
        bucket_id = 'invoices'
        AND public.current_user_is_worker()
        AND EXISTS (
            SELECT 1 FROM public.invoices i
            WHERE objects.name = (i.numero_factura || '.pdf')
              AND i.estado = 'borrador'
        )
    );

DROP POLICY IF EXISTS invoice_documents_worker_delete ON storage.objects;
CREATE POLICY invoice_documents_worker_delete
    ON storage.objects FOR DELETE TO authenticated
    USING (
        bucket_id = 'invoices'
        AND public.current_user_is_worker()
        AND EXISTS (
            SELECT 1 FROM public.invoices i
            WHERE objects.name = (i.numero_factura || '.pdf')
              AND i.estado = 'borrador'
        )
    );


-- ============================================================
-- B1. VISIBILIDAD DE TAREAS DE PROYECTO CENTRALIZADA
-- ============================================================

CREATE OR REPLACE FUNCTION public.current_worker_can_view_project_task(p_task_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_worker_id UUID;
BEGIN
    IF auth.uid() IS NULL OR NOT public.current_user_is_worker() THEN
        RETURN FALSE;
    END IF;

    IF public.current_worker_is_direction() THEN
        RETURN TRUE;
    END IF;

    v_worker_id := public.current_project_task_worker_id();

    -- Mismo criterio que get_project_task.
    RETURN EXISTS (
        SELECT 1
        FROM public.project_tasks pt
        WHERE pt.id = p_task_id
          AND (
              pt.created_by_worker_id = v_worker_id
              OR pt.assigned_to_worker_id = v_worker_id
              OR EXISTS (
                  SELECT 1
                  FROM public.project_task_visibility v
                  WHERE v.task_id = pt.id
                    AND (
                        v.worker_id = v_worker_id
                        OR EXISTS (
                            SELECT 1
                            FROM public.worker_role_assignments wra
                            WHERE wra.worker_auth_user_id = auth.uid()
                              AND wra.role_id = v.role_id
                        )
                    )
              )
          )
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.current_worker_can_view_project_task(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_worker_can_view_project_task(uuid) TO authenticated;


CREATE OR REPLACE FUNCTION public.enforce_project_task_visibility()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_task_id UUID;
BEGIN
    -- service_role / procesos internos.
    IF auth.uid() IS NULL THEN
        RETURN COALESCE(NEW, OLD);
    END IF;

    IF TG_TABLE_NAME = 'project_tasks' THEN
        -- La creación la controla create_project_task; aquí se protege
        -- la modificación y el borrado de tareas existentes.
        IF TG_OP = 'INSERT' THEN
            RETURN NEW;
        END IF;
        v_task_id := OLD.id;
    ELSE
        v_task_id := NEW.task_id;
    END IF;

    IF NOT public.current_worker_can_view_project_task(v_task_id) THEN
        RAISE EXCEPTION 'Tarea no encontrada o no tienes acceso a ella'
            USING ERRCODE = '42501';
    END IF;

    RETURN COALESCE(NEW, OLD);
END;
$function$;

REVOKE ALL ON FUNCTION public.enforce_project_task_visibility() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS project_tasks_enforce_visibility ON public.project_tasks;
CREATE TRIGGER project_tasks_enforce_visibility
    BEFORE UPDATE OR DELETE ON public.project_tasks
    FOR EACH ROW
    EXECUTE FUNCTION public.enforce_project_task_visibility();

DROP TRIGGER IF EXISTS project_task_updates_enforce_visibility ON public.project_task_updates;
CREATE TRIGGER project_task_updates_enforce_visibility
    BEFORE INSERT ON public.project_task_updates
    FOR EACH ROW
    EXECUTE FUNCTION public.enforce_project_task_visibility();


CREATE OR REPLACE FUNCTION public.get_project_task_history(
    p_task_id uuid,
    p_limit integer DEFAULT 100
)
RETURNS SETOF public.project_task_updates
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_limit INTEGER;
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Debes iniciar sesión';
    END IF;

    PERFORM public.require_current_worker_permission('project_tasks.read');

    PERFORM public.enforce_security_rate_limit(
        'project_tasks:history:' || auth.uid()::TEXT,
        120,
        600
    );

    IF NOT public.current_worker_can_view_project_task(p_task_id) THEN
        RAISE EXCEPTION 'Tarea no encontrada o no tienes acceso a ella';
    END IF;

    v_limit := LEAST(GREATEST(COALESCE(p_limit, 100), 1), 200);

    RETURN QUERY
    SELECT ptu.*
    FROM public.project_task_updates ptu
    WHERE ptu.task_id = p_task_id
    ORDER BY ptu.created_at DESC
    LIMIT v_limit;

END;
$function$;


-- ============================================================
-- B2. RETIRAR ROLES: MISMA REGLA QUE CONCEDERLOS
-- ============================================================

CREATE OR REPLACE FUNCTION public.guard_worker_role_assignment_revoke()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_missing TEXT;
BEGIN

    IF auth.uid() IS NULL OR public.current_user_is_admin() THEN
        RETURN OLD;
    END IF;

    -- Solo se puede retirar un rol cuyos permisos ya posee quien
    -- lo retira (impide que un gestor parcial deje sin Dirección).
    SELECT p.code
    INTO v_missing
    FROM public.worker_role_permissions rp
    JOIN public.worker_permissions p ON p.id = rp.permission_id
    WHERE rp.role_id = OLD.role_id
      AND NOT public.current_worker_has_permission(p.code)
    LIMIT 1;

    IF v_missing IS NOT NULL THEN
        RAISE EXCEPTION 'No puedes retirar un rol con permisos que no posees (%)', v_missing
            USING ERRCODE = '42501';
    END IF;

    RETURN OLD;

END;
$function$;

REVOKE ALL ON FUNCTION public.guard_worker_role_assignment_revoke() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS worker_role_assignments_guard_revoke ON public.worker_role_assignments;
CREATE TRIGGER worker_role_assignments_guard_revoke
    BEFORE DELETE ON public.worker_role_assignments
    FOR EACH ROW
    EXECUTE FUNCTION public.guard_worker_role_assignment_revoke();


-- ============================================================
-- B3. ACTIVAR UNA CUENTA PENDING_LEGAL EXIGE CONDICIONES ACEPTADAS
-- ============================================================

CREATE OR REPLACE FUNCTION public.guard_profile_activation_requires_terms()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
    IF OLD.status = 'pending_legal'
       AND NEW.status = 'active'
       AND NOT EXISTS (
           SELECT 1
           FROM public.legal_acceptances la
           JOIN public.legal_documents ld ON ld.id = la.document_id
           WHERE la.user_id = NEW.id
             AND ld.document_type = 'terms_of_use'
             AND la.action_type = 'accepted'
       )
    THEN
        RAISE EXCEPTION 'La cuenta no puede activarse sin aceptar las condiciones de uso'
            USING ERRCODE = '42501';
    END IF;

    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.guard_profile_activation_requires_terms() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS profiles_guard_activation_terms ON public.profiles;
CREATE TRIGGER profiles_guard_activation_terms
    BEFORE UPDATE OF status ON public.profiles
    FOR EACH ROW
    WHEN (OLD.status = 'pending_legal' AND NEW.status = 'active')
    EXECUTE FUNCTION public.guard_profile_activation_requires_terms();


-- ============================================================
-- B4. LECTURA DE ACEPTACIONES SOLO EN LA EMPRESA ACTUAL
-- ============================================================

DROP POLICY IF EXISTS project_scope_acceptances_select ON public.project_scope_acceptances;
CREATE POLICY project_scope_acceptances_select
    ON public.project_scope_acceptances FOR SELECT TO authenticated
    USING (
        (public.current_user_is_worker() AND public.current_worker_has_permission('projects.read'))
        OR (
            public.current_user_is_active()
            AND NOT public.current_user_is_worker()
            AND user_id = auth.uid()
            AND company_id = public.current_user_company_id()
        )
    );

DROP POLICY IF EXISTS project_scope_change_requests_select ON public.project_scope_change_requests;
CREATE POLICY project_scope_change_requests_select
    ON public.project_scope_change_requests FOR SELECT TO authenticated
    USING (
        (public.current_user_is_worker() AND public.current_worker_has_permission('projects.read'))
        OR (
            public.current_user_is_active()
            AND NOT public.current_user_is_worker()
            AND user_id = auth.uid()
            AND company_id = public.current_user_company_id()
        )
    );

DROP POLICY IF EXISTS quotation_acceptances_client_select ON public.quotation_acceptances;
CREATE POLICY quotation_acceptances_client_select
    ON public.quotation_acceptances FOR SELECT TO authenticated
    USING (
        public.current_user_is_active()
        AND NOT public.current_user_is_worker()
        AND user_id = auth.uid()
        AND company_id = public.current_user_company_id()
    );

COMMIT;
