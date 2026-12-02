-- ============================================================
-- 182 — Remediación de auditoría: cuentas, RBAC y perfiles
--
-- Hallazgos de la auditoría del 28-nov-2026 corregidos aquí:
--
--   1. RBAC-01  resolve_account_deletion solo exigía "worker activo".
--               Ahora exige system.data.delete (el mismo permiso que
--               la Edge Function process-account-deletion) y deja de
--               borrar auth.users directamente: la decisión se toma
--               aquí y la ejecución la hace únicamente la Edge
--               Function, que es la que aplica las comprobaciones de
--               bloqueo (proyectos activos, facturas pendientes) y los
--               estados blocked/failed/completed. Un único camino de
--               borrado en lugar de dos contradictorios.
--   2. RBAC-02  El trigger de inmutabilidad de age_declarations
--               abortaba el borrado en cascada de cualquier cuenta
--               nueva. Se permite el DELETE solo cuando procede de la
--               eliminación de la cuenta (la fila de auth.users ya no
--               existe). La modificación manual sigue prohibida.
--   3. RBAC-04  current_worker_is_direction() ignoraba workers.is_active
--               y profiles.status.
--   4. RBAC-09  admin_set_worker_status(false) no revocaba sesiones.
--   5. RBAC-03  Autoescalada de privilegios: un gestor de roles podía
--               asignarse cualquier rol o añadir a un rol permisos que
--               no posee. Se controla con triggers centrales sobre las
--               tablas de asignación (cubren todas las RPC actuales y
--               futuras). Los administradores (profiles.rol='admin')
--               y los procesos sin JWT (service_role/migraciones)
--               mantienen su comportamiento.
--   6. RBAC-07  Solo un trabajador activo puede ser promovido a admin.
--   7. RBAC-12  Protección de columnas privilegiadas de profiles
--               (rol, status, company_id, email, id) frente a escritura
--               directa por la API.
--   8. RBAC-13  El default de profiles.status pasa a 'pending_legal' y
--               se retira el INSERT directo de perfiles (handle_new_user
--               ya crea el perfil en el alta).
--   9. C-02     Nueva RPC update_own_profile(nombre, telefono): la
--               edición de perfil del portal fallaba siempre porque
--               authenticated no tiene UPDATE sobre profiles.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. ELIMINACIÓN DE CUENTAS: DECISIÓN (RPC) / EJECUCIÓN (EDGE)
-- ============================================================

CREATE OR REPLACE FUNCTION public.resolve_account_deletion(
    p_request_id uuid,
    p_decision text,
    p_rejection_reason text DEFAULT NULL::text
)
RETURNS public.account_deletion_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $function$
DECLARE
    v_request public.account_deletion_requests;
    v_target_profile public.profiles;
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado';
    END IF;

    -- Mismo permiso que exige la Edge Function process-account-deletion.
    -- require_current_worker_permission ya exige worker activo,
    -- perfil activo y rol activo.
    PERFORM public.require_current_worker_permission('system.data.delete');

    IF p_decision IS NULL OR p_decision NOT IN ('approved', 'rejected') THEN
        RAISE EXCEPTION 'Decisión no válida';
    END IF;

    IF p_decision = 'rejected'
       AND p_rejection_reason IS NOT NULL
       AND LENGTH(TRIM(p_rejection_reason)) > 1000
    THEN
        RAISE EXCEPTION 'El motivo de rechazo no puede superar los 1000 caracteres';
    END IF;

    SELECT *
    INTO v_request
    FROM public.account_deletion_requests
    WHERE id = p_request_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Solicitud de eliminación no encontrada';
    END IF;

    IF v_request.status <> 'pending' THEN
        RAISE EXCEPTION 'La solicitud ya ha sido resuelta';
    END IF;

    IF v_request.user_id IS NULL THEN
        RAISE EXCEPTION 'La solicitud no tiene un usuario asociado';
    END IF;

    SELECT *
    INTO v_target_profile
    FROM public.profiles
    WHERE id = v_request.user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Perfil del usuario solicitado no encontrado';
    END IF;

    IF v_target_profile.rol <> 'user' THEN
        RAISE EXCEPTION 'La solicitud no corresponde a una cuenta de cliente';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.workers
        WHERE auth_user_id = v_request.user_id
    ) THEN
        RAISE EXCEPTION 'No se puede eliminar una cuenta de trabajador mediante esta solicitud';
    END IF;

    IF p_decision = 'rejected' THEN
        UPDATE public.account_deletion_requests
        SET
            status = 'rejected',
            reviewed_at = CURRENT_TIMESTAMP,
            reviewed_by = auth.uid(),
            rejection_reason = NULLIF(BTRIM(p_rejection_reason), '')
        WHERE id = p_request_id
        RETURNING * INTO v_request;

        RETURN v_request;
    END IF;

    -- --------------------------------------------------------
    -- APROBAR
    --
    -- Solo se registra la decisión. La eliminación real la ejecuta
    -- la Edge Function process-account-deletion (service_role), que
    -- vuelve a comprobar proyectos activos y facturas pendientes y
    -- deja la solicitud en completed / blocked / failed.
    -- --------------------------------------------------------

    UPDATE public.account_deletion_requests
    SET
        status = 'approved',
        reviewed_at = CURRENT_TIMESTAMP,
        reviewed_by = auth.uid(),
        rejection_reason = NULL
    WHERE id = p_request_id
    RETURNING * INTO v_request;

    RETURN v_request;

END;
$function$;

REVOKE ALL ON FUNCTION public.resolve_account_deletion(uuid, text, text)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_account_deletion(uuid, text, text)
    TO authenticated;

COMMENT ON FUNCTION public.resolve_account_deletion(uuid, text, text) IS
'Registra la decisión (approved/rejected) sobre una solicitud de eliminación. Requiere system.data.delete. La eliminación efectiva la ejecuta exclusivamente la Edge Function process-account-deletion.';


-- La lectura de solicitudes debe estar disponible para quien puede
-- resolverlas (system.data.delete), además de system.workers.manage.
DROP POLICY IF EXISTS account_deletion_requests_worker_select
    ON public.account_deletion_requests;

CREATE POLICY account_deletion_requests_worker_select
    ON public.account_deletion_requests
    FOR SELECT
    TO authenticated
    USING (
        public.current_user_is_worker()
        AND public.current_worker_has_any_permission(
            ARRAY['system.workers.manage', 'system.data.delete']
        )
    );


-- ============================================================
-- 2. AGE_DECLARATIONS: PERMITIR EL BORRADO EN CASCADA DE LA CUENTA
-- ============================================================

CREATE OR REPLACE FUNCTION public.prevent_age_declaration_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
BEGIN
    -- El único DELETE admitido es el que provoca la FK
    -- ON DELETE CASCADE al eliminar la cuenta de Auth: en ese
    -- momento la fila de auth.users ya no es visible.
    IF TG_OP = 'DELETE'
       AND NOT EXISTS (
           SELECT 1
           FROM auth.users u
           WHERE u.id = OLD.user_id
       )
    THEN
        RETURN OLD;
    END IF;

    RAISE EXCEPTION
        'Las declaraciones de mayoria de edad no pueden modificarse ni eliminarse mediante la aplicacion.';
END;
$function$;

REVOKE ALL ON FUNCTION public.prevent_age_declaration_mutation()
    FROM PUBLIC, anon, authenticated;


-- ============================================================
-- 3. DIRECCIÓN: EXIGIR TRABAJADOR Y PERFIL ACTIVOS
-- ============================================================

CREATE OR REPLACE FUNCTION public.current_worker_is_direction()
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_user_id UUID;
    v_is_direction BOOLEAN;
BEGIN

    v_user_id := auth.uid();

    IF v_user_id IS NULL THEN
        RETURN FALSE;
    END IF;

    -- current_user_is_worker() comprueba workers.is_active y
    -- profiles.status = 'active'.
    IF NOT public.current_user_is_worker() THEN
        RETURN FALSE;
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM public.get_worker_roles(v_user_id) r
        WHERE r.role_code = 'direction'
          AND r.is_active = TRUE
    )
    INTO v_is_direction;

    RETURN COALESCE(v_is_direction, FALSE);

END;
$function$;


-- ============================================================
-- 4. DESACTIVAR WORKER => REVOCAR SESIONES
-- ============================================================

CREATE OR REPLACE FUNCTION public.admin_set_worker_status(
    p_user_id uuid,
    p_is_active boolean
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_target_role TEXT;
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado.';
    END IF;

    IF NOT public.current_user_is_admin() THEN
        RAISE EXCEPTION 'Solo un administrador puede gestionar trabajadores.';
    END IF;

    IF p_user_id IS NULL THEN
        RAISE EXCEPTION 'El usuario es obligatorio.';
    END IF;

    IF p_is_active IS NULL THEN
        RAISE EXCEPTION 'El estado del worker es obligatorio.';
    END IF;

    IF p_user_id = auth.uid() THEN
        RAISE EXCEPTION 'No puedes modificar tu propio estado de worker.';
    END IF;

    SELECT rol
    INTO v_target_role
    FROM public.profiles
    WHERE id = p_user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'El perfil indicado no existe.';
    END IF;

    IF v_target_role = 'admin' THEN
        RAISE EXCEPTION 'Un administrador no puede gestionar otro administrador.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.workers
        WHERE auth_user_id = p_user_id
    ) THEN
        RAISE EXCEPTION 'El usuario indicado no es un trabajador.';
    END IF;

    UPDATE public.workers
    SET
        is_active = p_is_active,
        updated_at = CURRENT_TIMESTAMP
    WHERE auth_user_id = p_user_id;

    -- Al desactivar, invalidar refresh tokens igual que al bloquear
    -- una cuenta de cliente (admin_set_profile_status).
    IF NOT p_is_active THEN
        PERFORM public.revoke_user_sessions(p_user_id);
    END IF;

    RETURN TRUE;

END;
$function$;


-- ============================================================
-- 5. ANTI-AUTOESCALADA EN ASIGNACIÓN DE ROLES Y PERMISOS
-- ============================================================

CREATE OR REPLACE FUNCTION public.guard_worker_role_assignment_grant()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_actor UUID := auth.uid();
    v_missing TEXT;
BEGIN

    -- Procesos sin JWT de usuario (service_role, migraciones).
    IF v_actor IS NULL THEN
        RETURN NEW;
    END IF;

    -- Los administradores conservan la gestión completa.
    IF public.current_user_is_admin() THEN
        RETURN NEW;
    END IF;

    IF NEW.worker_auth_user_id = v_actor THEN
        RAISE EXCEPTION 'No puedes asignarte roles a ti mismo'
            USING ERRCODE = '42501';
    END IF;

    -- Solo se puede asignar un rol cuyos permisos ya posee quien asigna.
    SELECT p.code
    INTO v_missing
    FROM public.worker_role_permissions rp
    JOIN public.worker_permissions p ON p.id = rp.permission_id
    WHERE rp.role_id = NEW.role_id
      AND NOT public.current_worker_has_permission(p.code)
    LIMIT 1;

    IF v_missing IS NOT NULL THEN
        RAISE EXCEPTION 'No puedes asignar un rol con permisos que no posees (%)', v_missing
            USING ERRCODE = '42501';
    END IF;

    RETURN NEW;

END;
$function$;

REVOKE ALL ON FUNCTION public.guard_worker_role_assignment_grant()
    FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS worker_role_assignments_guard_grant
    ON public.worker_role_assignments;

CREATE TRIGGER worker_role_assignments_guard_grant
    BEFORE INSERT OR UPDATE ON public.worker_role_assignments
    FOR EACH ROW
    EXECUTE FUNCTION public.guard_worker_role_assignment_grant();


CREATE OR REPLACE FUNCTION public.guard_worker_role_permission_grant()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_code TEXT;
BEGIN

    IF auth.uid() IS NULL THEN
        RETURN NEW;
    END IF;

    IF public.current_user_is_admin() THEN
        RETURN NEW;
    END IF;

    SELECT code
    INTO v_code
    FROM public.worker_permissions
    WHERE id = NEW.permission_id;

    IF v_code IS NULL THEN
        RAISE EXCEPTION 'Permiso inexistente';
    END IF;

    IF NOT public.current_worker_has_permission(v_code) THEN
        RAISE EXCEPTION 'No puedes conceder un permiso que no posees (%)', v_code
            USING ERRCODE = '42501';
    END IF;

    RETURN NEW;

END;
$function$;

REVOKE ALL ON FUNCTION public.guard_worker_role_permission_grant()
    FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS worker_role_permissions_guard_grant
    ON public.worker_role_permissions;

CREATE TRIGGER worker_role_permissions_guard_grant
    BEFORE INSERT OR UPDATE ON public.worker_role_permissions
    FOR EACH ROW
    EXECUTE FUNCTION public.guard_worker_role_permission_grant();


-- ============================================================
-- 6/7. PROFILES: COLUMNAS PRIVILEGIADAS Y PROMOCIÓN A ADMIN
-- ============================================================
--
-- SECURITY INVOKER a propósito: current_user es 'authenticated'
-- cuando la escritura llega directamente por PostgREST, y es el
-- propietario de la función cuando llega desde una RPC
-- SECURITY DEFINER autorizada (admin_*, update_own_profile...).
-- ============================================================

CREATE OR REPLACE FUNCTION public.guard_profile_privileged_columns()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
BEGIN

    IF current_user IN ('authenticated', 'anon') THEN
        IF NEW.id IS DISTINCT FROM OLD.id
           OR NEW.rol IS DISTINCT FROM OLD.rol
           OR NEW.status IS DISTINCT FROM OLD.status
           OR NEW.company_id IS DISTINCT FROM OLD.company_id
           OR NEW.email IS DISTINCT FROM OLD.email
           OR NEW.created_at IS DISTINCT FROM OLD.created_at
        THEN
            RAISE EXCEPTION 'No puedes modificar campos protegidos del perfil'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF NEW.rol = 'admin'
       AND OLD.rol IS DISTINCT FROM 'admin'
       AND NOT EXISTS (
           SELECT 1
           FROM public.workers w
           WHERE w.auth_user_id = NEW.id
             AND w.is_active = TRUE
       )
    THEN
        RAISE EXCEPTION 'Solo un trabajador activo puede ser administrador'
            USING ERRCODE = '42501';
    END IF;

    RETURN NEW;

END;
$function$;

REVOKE ALL ON FUNCTION public.guard_profile_privileged_columns()
    FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS profiles_guard_privileged_columns ON public.profiles;

CREATE TRIGGER profiles_guard_privileged_columns
    BEFORE UPDATE ON public.profiles
    FOR EACH ROW
    EXECUTE FUNCTION public.guard_profile_privileged_columns();


-- ============================================================
-- 8. ALTA DE PERFILES SOLO MEDIANTE handle_new_user
-- ============================================================

ALTER TABLE public.profiles
    ALTER COLUMN status SET DEFAULT 'pending_legal';

DROP POLICY IF EXISTS profile_creation_by_self_safe ON public.profiles;

REVOKE INSERT ON TABLE public.profiles FROM authenticated, anon;
REVOKE UPDATE ON TABLE public.profiles FROM authenticated, anon;
REVOKE DELETE ON TABLE public.profiles FROM authenticated, anon;

-- La policy de UPDATE propia queda sin privilegio que la respalde: la
-- edición se hace por update_own_profile. Se elimina para que no haya
-- una vía latente si alguien concede UPDATE en el futuro.
DROP POLICY IF EXISTS profiles_update_own ON public.profiles;


-- ============================================================
-- 9. RPC DE EDICIÓN DEL PROPIO PERFIL
-- ============================================================

CREATE OR REPLACE FUNCTION public.update_own_profile(
    p_nombre text,
    p_telefono text DEFAULT NULL
)
RETURNS public.profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_nombre TEXT;
    v_telefono TEXT;
    v_profile public.profiles;
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado'
            USING ERRCODE = '42501';
    END IF;

    IF NOT public.current_user_is_active() THEN
        RAISE EXCEPTION 'La cuenta no está activa'
            USING ERRCODE = '42501';
    END IF;

    v_nombre := NULLIF(BTRIM(COALESCE(p_nombre, '')), '');
    v_telefono := NULLIF(BTRIM(COALESCE(p_telefono, '')), '');

    IF v_nombre IS NULL THEN
        RAISE EXCEPTION 'El nombre es obligatorio';
    END IF;

    IF LENGTH(v_nombre) > 200 THEN
        RAISE EXCEPTION 'El nombre no puede superar 200 caracteres';
    END IF;

    IF v_telefono IS NOT NULL
       AND (
           LENGTH(v_telefono) > 30
           OR v_telefono !~ '^[0-9+() .-]+$'
       )
    THEN
        RAISE EXCEPTION 'El teléfono no es válido';
    END IF;

    -- El trigger rate_limit_profile_update limita la frecuencia.
    UPDATE public.profiles
    SET
        nombre = v_nombre,
        telefono = v_telefono,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = auth.uid()
    RETURNING * INTO v_profile;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Perfil de usuario no encontrado';
    END IF;

    RETURN v_profile;

END;
$function$;

REVOKE ALL ON FUNCTION public.update_own_profile(text, text)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_own_profile(text, text)
    TO authenticated;

COMMENT ON FUNCTION public.update_own_profile(text, text) IS
'Edición del nombre y teléfono del propio perfil. Única vía de escritura de profiles para el usuario final.';

COMMIT;
