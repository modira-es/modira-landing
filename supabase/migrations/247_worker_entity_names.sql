-- =============================================================================
-- 247 · Nombres de empresa y proyecto para roles sin acceso a sus fichas.
--
-- Revisión de pantallas del 2026-12-08 (propuesta 1). Contabilidad no tiene
-- companies.read ni projects.read, y Soporte no tiene companies.read, así que las
-- pantallas de facturación, mantenimiento y soporte mostraban «Empresa vinculada»
-- o «Empresa sin identificar». En vez de ampliar los permisos (que darían acceso a
-- la ficha completa), esta RPC devuelve SOLO el nombre de las empresas y proyectos
-- pedidos, a cualquier trabajador con un permiso de lectura de esas áreas.
--
-- Reversión: DROP FUNCTION public.get_worker_entity_names(uuid[], uuid[]);
-- =============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.get_worker_entity_names(p_company_ids uuid[] DEFAULT NULL, p_project_ids uuid[] DEFAULT NULL)
 RETURNS TABLE(kind text, id uuid, name text)
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    IF NOT public.current_worker_has_any_permission(ARRAY[
        'companies.read', 'projects.read', 'billing.read', 'invoices.read', 'payments.read', 'finance.read',
        'maintenance.read', 'support.read', 'service_coverage.read', 'quotations.read'
    ]) THEN
        RAISE EXCEPTION 'No tienes permiso para consultar estos nombres' USING ERRCODE = '42501';
    END IF;
    IF coalesce(cardinality(p_company_ids), 0) + coalesce(cardinality(p_project_ids), 0) > 1000 THEN
        RAISE EXCEPTION 'Demasiados identificadores en una sola consulta (máximo 1000)' USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    SELECT 'company'::text, c.id, coalesce(nullif(btrim(c.company_name), ''), nullif(btrim(c.legal_name), ''), 'Empresa sin nombre')
      FROM public.companies c
     WHERE p_company_ids IS NOT NULL AND c.id = ANY (p_company_ids)
    UNION ALL
    SELECT 'project'::text, p.id, coalesce(nullif(btrim(p.nombre), ''), 'Proyecto sin nombre')
      FROM public.projects p
     WHERE p_project_ids IS NOT NULL AND p.id = ANY (p_project_ids);
END;
$function$;

REVOKE ALL ON FUNCTION public.get_worker_entity_names(uuid[], uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_worker_entity_names(uuid[], uuid[]) TO authenticated;

COMMIT;
