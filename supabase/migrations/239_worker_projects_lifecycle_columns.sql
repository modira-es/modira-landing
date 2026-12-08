-- =============================================================================
-- 239 · get_worker_projects devuelve también los datos del ciclo de vida (236):
--       tipo de cierre (para distinguir cancelados de terminados en el CRM),
--       modalidad de hosting y forma de aprobación.
-- Cambia el tipo de retorno, así que hay que borrarla y crearla de nuevo; mismas
-- comprobaciones, permisos y orden que la versión anterior. Sin cambios de datos.
-- Reversión: docs/propuestas/reversion-236-237.md (sección 239)
-- =============================================================================
BEGIN;

DROP FUNCTION IF EXISTS public.get_worker_projects();

CREATE FUNCTION public.get_worker_projects()
RETURNS TABLE (
    id uuid, nombre text, descripcion text, estado text,
    fecha_inicio timestamptz, fecha_fin timestamptz, company_id uuid, user_id uuid, created_at timestamptz,
    cliente_nombre text, cliente_email text, empresa_nombre text,
    closure_type text, hosting_tier text, approval_method text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'pg_temp'
AS $$
BEGIN
    IF NOT public.current_user_is_worker() THEN
        RAISE EXCEPTION 'Acceso denegado: se requiere rol de trabajador activo';
    END IF;
    IF NOT public.current_worker_has_permission('projects.read') THEN
        RAISE EXCEPTION 'Acceso denegado: se requiere el permiso projects.read';
    END IF;

    RETURN QUERY
    SELECT
        p.id, p.nombre, p.descripcion, p.estado, p.fecha_inicio, p.fecha_fin, p.company_id, p.user_id, p.created_at,
        COALESCE(pr.nombre, 'Sin nombre') AS cliente_nombre,
        u.email::text AS cliente_email,
        c.company_name AS empresa_nombre,
        p.closure_type, p.hosting_tier, p.approval_method
    FROM public.projects p
    LEFT JOIN public.profiles pr ON p.user_id = pr.id
    LEFT JOIN public.companies c ON p.company_id = c.id
    LEFT JOIN auth.users u ON p.user_id = u.id
    ORDER BY p.created_at DESC;
END;
$$;

REVOKE ALL ON FUNCTION public.get_worker_projects() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_worker_projects() TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
