-- =============================================================================
-- 255 · Verificación funcional final: integridad y permisos
-- =============================================================================
-- 1. Una automatización con la asignación confirmada (cliente o interna) solo la
--    puede borrar Dirección. Defensa adicional: hoy authenticated no tiene
--    privilegio DELETE sobre automations (solo SELECT), así que por la API nadie
--    la borra; pero la policy automations_rbac_delete (106) solo pide
--    automations.delete y la guarda de la 235 actúa al crear o modificar, no al
--    borrar. Si algún día se concede DELETE, la regla seguirá valiendo.
-- 2. Los PDF del bucket maintenance-proposals: antes los leía o subía cualquier
--    trabajador activo; ahora hace falta maintenance_proposals.read (leer) o
--    maintenance_proposals.create/update (subir), como el resto del módulo.
-- 3. Las horas de Modira Care no se acumulan en ningún plan, tampoco en Custom
--    (condiciones 3.1, decisión del titular): una cobertura de mantenimiento no puede
--    tener rollover_unused. En producción no hay ninguna (comprobado 2026-12-09).
-- 4. get_company_profile_names(uuid[]) existe en producción y la usa el portal, pero
--    no estaba en ninguna migración: se recoge aquí, idéntica a producción, para que
--    una base reconstruida desde las migraciones la tenga.
-- 5. release_maintenance_change_rate_limit: si Stripe rechaza un cambio de plan
--    de Care, maintenance-stripe devuelve el cupo semanal (solo service_role).
-- 6. Contabilidad (invoices.create, sin companies.read ni projects.read) no podía
--    elegir empresa ni proyecto en «Nueva factura» del CRM. Como en la 247, no se
--    le da la ficha completa: dos RPC devuelven solo las columnas que necesita el
--    formulario (nombre e IVA de la empresa; nombre, empresa y estado del proyecto).
-- Reversión: guion en la documentación interna (restaura las definiciones previas).
-- =============================================================================

-- 1. Borrado de automatizaciones bloqueadas -----------------------------------
CREATE OR REPLACE FUNCTION public.automations_guard_locked_delete()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    -- Las RPC y procesos internos (SECURITY DEFINER, service_role) no pasan por aquí.
    IF current_user NOT IN ('authenticated', 'anon') THEN
        RETURN OLD;
    END IF;
    IF OLD.client_assignment_confirmed_at IS NOT NULL
       AND OLD.scope IN ('client', 'internal')
       AND NOT COALESCE(public.current_worker_is_direction(), false) THEN
        RAISE EXCEPTION 'Esta automatización tiene la asignación confirmada: solo Dirección puede borrarla. Solicita el cambio.'
            USING ERRCODE = '42501';
    END IF;
    RETURN OLD;
END;
$$;
REVOKE ALL ON FUNCTION public.automations_guard_locked_delete() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS automations_guard_locked_delete ON public.automations;
CREATE TRIGGER automations_guard_locked_delete
    BEFORE DELETE ON public.automations
    FOR EACH ROW EXECUTE FUNCTION public.automations_guard_locked_delete();

-- 2. PDF de propuestas de mantenimiento ---------------------------------------
CREATE OR REPLACE FUNCTION public.worker_can_read_maintenance_proposal_storage_path(p_storage_path text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN FALSE;
    END IF;
    IF NOT public.current_user_is_worker() THEN
        RETURN FALSE;
    END IF;
    -- 255: además de ser trabajador, permiso del módulo.
    IF NOT public.current_worker_has_permission('maintenance_proposals.read') THEN
        RETURN FALSE;
    END IF;
    IF p_storage_path IS NULL
       OR p_storage_path !~ '^[0-9a-fA-F-]{36}/[^/]+\.pdf$'
    THEN
        RETURN FALSE;
    END IF;
    RETURN EXISTS (
        SELECT 1
        FROM public.maintenance_custom_proposals p
        WHERE p.id::TEXT = SPLIT_PART(p_storage_path, '/', 1)
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.worker_can_write_maintenance_proposal_storage_path(p_storage_path text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN FALSE;
    END IF;
    IF NOT public.current_user_is_worker() THEN
        RETURN FALSE;
    END IF;
    -- 255: además de ser trabajador, permiso del módulo.
    IF NOT (public.current_worker_has_permission('maintenance_proposals.update')
            OR public.current_worker_has_permission('maintenance_proposals.create')) THEN
        RETURN FALSE;
    END IF;
    IF p_storage_path IS NULL THEN
        RETURN FALSE;
    END IF;
    -- Formato: <proposal_uuid>/<archivo>.pdf
    IF p_storage_path !~ '^[0-9a-fA-F-]{36}/[^/]+\.pdf$' THEN
        RETURN FALSE;
    END IF;
    IF NOT EXISTS (
        SELECT 1
        FROM public.maintenance_custom_proposals p
        WHERE p.id::TEXT = SPLIT_PART(p_storage_path, '/', 1)
          AND p.status IN ('submitted', 'in_review', 'clarification_requested')
    ) THEN
        RETURN FALSE;
    END IF;
    PERFORM public.enforce_security_rate_limit(
        'maintenance_proposal_storage_upload:' || auth.uid()::TEXT, 20, 3600);
    RETURN TRUE;
END;
$function$;

-- 3. Horas de Care sin acumular -----------------------------------------------
ALTER TABLE public.service_coverages DROP CONSTRAINT IF EXISTS service_coverages_care_no_rollover;
ALTER TABLE public.service_coverages ADD CONSTRAINT service_coverages_care_no_rollover
    CHECK (coverage_type <> 'maintenance' OR rollover_unused = false);
COMMENT ON CONSTRAINT service_coverages_care_no_rollover ON public.service_coverages IS
    'Las horas de Modira Care no se acumulan en ningún plan, tampoco en Custom (255).';

-- 4. get_company_profile_names (ya en producción; se recoge en el historial) ---
CREATE OR REPLACE FUNCTION public.get_company_profile_names(p_user_ids uuid[])
 RETURNS TABLE(id uuid, nombre text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
    SELECT p.id, p.nombre
    FROM public.profiles p
    WHERE p.id = ANY(COALESCE(p_user_ids, ARRAY[]::UUID[]))
      AND p.company_id = public.current_user_company_id()
      AND p.status = 'active'
      AND public.current_user_is_active()
      AND NOT public.current_user_is_worker();
$function$;
REVOKE ALL ON FUNCTION public.get_company_profile_names(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_company_profile_names(uuid[]) TO authenticated;

-- 5. Cambio de plan de Care: si Stripe falla, se devuelve el cupo semanal ------
-- maintenance-stripe consume el cupo (091, 1 cada 7 días) antes de llamar a Stripe
-- para que dos peticiones simultáneas no pasen las dos. Si después Stripe rechaza la
-- programación, el cliente no debe perder su cambio de la semana: la función llama a
-- esta RPC (solo service_role) para deshacer ese consumo.
CREATE OR REPLACE FUNCTION public.release_maintenance_change_rate_limit(p_company_id uuid, p_action text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_key text;
BEGIN
    IF p_company_id IS NULL OR p_action NOT IN ('maintenance_project_change', 'maintenance_plan_change') THEN
        RAISE EXCEPTION 'Parámetros no válidos';
    END IF;
    v_key := 'maintenance-change:' || p_action || ':company:' || p_company_id::text;
    PERFORM pg_advisory_xact_lock(hashtextextended(v_key, 0));
    UPDATE public.security_rate_limits
       SET request_count = GREATEST(request_count - 1, 0), updated_at = CURRENT_TIMESTAMP
     WHERE rate_key = v_key;
END;
$$;
REVOKE ALL ON FUNCTION public.release_maintenance_change_rate_limit(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_maintenance_change_rate_limit(uuid, text) TO service_role;

-- 6. Contabilidad emite facturas: empresas y proyectos para el formulario ------
CREATE OR REPLACE FUNCTION public.list_invoicing_companies()
RETURNS TABLE(id uuid, company_name text, currency text, iva_recomendado_aplicado boolean,
              iva_recomendado_porcentaje numeric, iva_aprobado_aplicado boolean,
              iva_aprobado_porcentaje numeric, iva_aprobado_at timestamptz)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NOT (public.current_user_is_worker()
            AND (public.current_worker_has_permission('invoices.create')
                 OR public.current_worker_has_permission('companies.read'))) THEN
        RAISE EXCEPTION 'No tienes permiso para emitir facturas' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT c.id, c.company_name::text, c.currency::text, c.iva_recomendado_aplicado,
           c.iva_recomendado_porcentaje::numeric, c.iva_aprobado_aplicado,
           c.iva_aprobado_porcentaje::numeric, c.iva_aprobado_at
      FROM public.companies c
     ORDER BY c.company_name;
END;
$$;
REVOKE ALL ON FUNCTION public.list_invoicing_companies() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_invoicing_companies() TO authenticated;

CREATE OR REPLACE FUNCTION public.list_invoicing_projects()
RETURNS TABLE(id uuid, nombre text, company_id uuid, client_id uuid, user_id uuid, estado text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NOT (public.current_user_is_worker()
            AND (public.current_worker_has_permission('invoices.create')
                 OR public.current_worker_has_permission('projects.read'))) THEN
        RAISE EXCEPTION 'No tienes permiso para emitir facturas' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT p.id, p.nombre::text, p.company_id, p.client_id, p.user_id, p.estado::text
      FROM public.projects p
     ORDER BY p.nombre;
END;
$$;
REVOKE ALL ON FUNCTION public.list_invoicing_projects() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_invoicing_projects() TO authenticated;
