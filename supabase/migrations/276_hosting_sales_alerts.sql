-- =============================================================================
-- 276 · Alertas de hosting para Comercial (funciones por rol, 10).
--
-- get_hosting_overview() solo la lee Dirección (impagos, cola de cobro,
-- precios y capacidades configuradas). Comercial necesita solo las dos
-- oportunidades de venta:
--   above_plan  el hosting del proyecto queda por encima del plan de Care;
--   capacity    el uso supera la capacidad de la modalidad contratada.
-- - Permiso nuevo hosting.alerts.read (Dirección y Comercial).
-- - get_hosting_sales_alerts(): las dos alertas con empresa, proyecto, mensaje y
--   el uso medido (ejecuciones en 30 días y automatizaciones activas). Sin datos
--   de cobro ni la capacidad configurada. Misma lógica y mismas funciones
--   auxiliares que get_hosting_overview, que no se modifica.
-- No hay asignación de empresas a comerciales: se devuelven todas.
-- Reversión: docs/qa/funciones-por-rol/reversion-276.sql (fuera del repo).
-- =============================================================================
BEGIN;

INSERT INTO public.worker_permissions (code, resource, action, description) VALUES
    ('hosting.alerts.read', 'hosting.alerts', 'read',
     'Ver las alertas comerciales de hosting (por encima del plan de Care y capacidad), sin datos de cobro.')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM public.worker_roles r JOIN public.worker_permissions p ON p.code = 'hosting.alerts.read'
WHERE r.code IN ('direction', 'commercial')
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.get_hosting_sales_alerts()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_alerts jsonb := '[]'::jsonb;
    r record;
    v_need jsonb;
    v_usage jsonb;
    v_cap public.hosting_tier_capacities;
BEGIN
    PERFORM public.require_current_worker_permission('hosting.alerts.read');
    FOR r IN
        SELECT DISTINCT c.id, COALESCE(c.company_name, c.legal_name) AS name
        FROM public.companies c
        WHERE EXISTS (SELECT 1 FROM public.projects p WHERE p.company_id = c.id AND p.estado = 'En servicio')
           OR EXISTS (SELECT 1 FROM public.maintenance_contracts mc WHERE mc.company_id = c.id AND mc.contract_kind = 'hosting')
    LOOP
        v_need := public.company_hosting_requirement(r.id);
        v_alerts := v_alerts || COALESCE((SELECT jsonb_agg(jsonb_build_object(
            'code', 'above_plan', 'company_id', r.id, 'company', r.name, 'project_id', e ->> 'project_id', 'project', e ->> 'nombre',
            'tier', e ->> 'tier', 'included_tier', e ->> 'included_tier', 'maintenance_plan', e ->> 'maintenance_plan',
            'message', 'El proyecto usa ' || public.hosting_tier_label(e ->> 'tier') || ' y su plan de mantenimiento ('
                       || COALESCE(e ->> 'maintenance_plan', '—') || ') incluye ' || public.hosting_tier_label(e ->> 'included_tier')
                       || '. Propón mejorar el plan.'))
            FROM jsonb_array_elements(v_need -> 'projects') e WHERE (e ->> 'above_plan')::boolean), '[]'::jsonb);
        v_usage := public.company_hosting_usage(r.id);
        SELECT * INTO v_cap FROM public.hosting_tier_capacities WHERE tier = v_need ->> 'required_tier';
        IF FOUND AND (v_usage ->> 'measurement_ready')::boolean
           AND ((v_cap.max_runs_30d IS NOT NULL AND (v_usage ->> 'runs_30d')::int > v_cap.max_runs_30d)
                OR (v_cap.max_active_automations IS NOT NULL AND (v_usage ->> 'active_automations')::int > v_cap.max_active_automations)) THEN
            v_alerts := v_alerts || jsonb_build_array(jsonb_build_object(
                'code', 'capacity', 'company_id', r.id, 'company', r.name,
                'tier', v_need ->> 'required_tier',
                'runs_30d', (v_usage ->> 'runs_30d')::int,
                'active_automations', (v_usage ->> 'active_automations')::int,
                'message', 'El uso supera la capacidad de la modalidad ' || public.hosting_tier_label(v_need ->> 'required_tier')
                           || '. Propón la modalidad superior.'));
        END IF;
    END LOOP;
    RETURN jsonb_build_object('alerts', v_alerts, 'generated_at', now());
END;
$$;
REVOKE ALL ON FUNCTION public.get_hosting_sales_alerts() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_hosting_sales_alerts() TO authenticated;

COMMIT;
