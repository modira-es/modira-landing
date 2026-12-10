-- =============================================================================
-- 264 · get_service_overview(): Care, hosting, garantías y avisos por empresa en
-- una sola llamada (D4). Sustituye la llamada a get_company_hosting por cada
-- empresa del Resumen de Servicio del CRM.
--
-- Permisos equivalentes por construcción: cada bloque sale de la misma fuente que
-- usaba el CRM y solo si el trabajador ya podía leerla.
--   care / hosting_contract  maintenance_contracts       maintenance.read (RLS de la tabla)
--   warranties, avisos de cobertura  get_service_coverage_overview()  service_coverage.read
--   avisos de hosting        get_hosting_overview()       Dirección
--   hosting                  get_company_hosting(id)      Dirección, billing/maintenance/companies/projects.read
-- Sin ninguno de esos permisos: error 42501. Las funciones internas se llaman con
-- la identidad del trabajador (auth.uid()), así que aplican sus propias comprobaciones.
-- Las empresas son las mismas que juntaba el CRM: con contrato, cobertura o aviso de hosting.
-- Reversión: DROP FUNCTION public.get_service_overview();
-- =============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.get_service_overview()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_care boolean := public.current_worker_has_permission('maintenance.read');
    v_coverage boolean := public.current_worker_has_permission('service_coverage.read');
    v_direction boolean := public.current_worker_is_direction();
    v_company_hosting boolean := public.current_worker_is_direction()
        OR public.current_worker_has_any_permission(ARRAY['billing.read', 'maintenance.read', 'companies.read', 'projects.read']);
    v_cov jsonb := '{}'::jsonb;
    v_host jsonb := '{}'::jsonb;
    v_companies jsonb;
BEGIN
    IF NOT public.current_user_is_worker() OR NOT (v_care OR v_coverage OR v_direction OR v_company_hosting) THEN
        RAISE EXCEPTION 'No tienes permiso para ver el resumen de servicio' USING ERRCODE = '42501';
    END IF;
    IF v_coverage THEN v_cov := COALESCE(public.get_service_coverage_overview(), '{}'::jsonb); END IF;
    IF v_direction THEN v_host := COALESCE(public.get_hosting_overview(), '{}'::jsonb); END IF;

    WITH contracts AS (
        SELECT k.* FROM public.maintenance_contracts k
        WHERE v_care AND k.contract_kind IN ('maintenance', 'hosting')
    ),
    coverages AS (
        SELECT c FROM jsonb_array_elements(COALESCE(v_cov -> 'coverages', '[]'::jsonb)) c
    ),
    host_items AS (
        SELECT (a ->> 'company_id')::uuid AS company_id, a ->> 'company' AS company, 'alert' AS kind, NULL::text AS status
          FROM jsonb_array_elements(COALESCE(v_host -> 'alerts', '[]'::jsonb)) a
        UNION ALL
        SELECT (q ->> 'company_id')::uuid, q ->> 'company', 'queue', q ->> 'status'
          FROM jsonb_array_elements(COALESCE(v_host -> 'queue', '[]'::jsonb)) q
        UNION ALL
        SELECT (r ->> 'company_id')::uuid, r ->> 'company', 'cancellation', NULL
          FROM jsonb_array_elements(COALESCE(v_host -> 'cancellation_requests', '[]'::jsonb)) r
    ),
    ids AS (
        SELECT company_id FROM contracts WHERE company_id IS NOT NULL
        UNION SELECT (c ->> 'company_id')::uuid FROM coverages WHERE c ->> 'company_id' IS NOT NULL
        UNION SELECT company_id FROM host_items WHERE company_id IS NOT NULL
    )
    SELECT COALESCE(jsonb_agg(row ORDER BY (row ->> 'alerts')::int DESC, row ->> 'company_name'), '[]'::jsonb)
      INTO v_companies
    FROM (
        SELECT jsonb_build_object(
            'company_id', i.company_id,
            'company_name', COALESCE(co.company_name, co.legal_name, 'Empresa'),
            'care', (SELECT to_jsonb(k) FROM contracts k
                      WHERE k.company_id = i.company_id AND k.contract_kind = 'maintenance' AND lower(k.estado) IN ('activo', 'pausado')
                      ORDER BY k.created_at DESC LIMIT 1),
            'hosting_contract', (SELECT to_jsonb(k) FROM contracts k
                      WHERE k.company_id = i.company_id AND k.contract_kind = 'hosting' AND lower(k.estado) IN ('activo', 'pausado')
                      ORDER BY k.created_at DESC LIMIT 1),
            'hosting', CASE WHEN v_company_hosting THEN public.get_company_hosting(i.company_id) END,
            'warranties', COALESCE((SELECT jsonb_agg(c ORDER BY c ->> 'ends_on') FROM coverages
                      WHERE (c ->> 'company_id')::uuid = i.company_id AND c ->> 'coverage_type' = 'warranty'), '[]'::jsonb),
            'maintenance_coverages', COALESCE((SELECT jsonb_agg(c) FROM coverages
                      WHERE (c ->> 'company_id')::uuid = i.company_id AND c ->> 'coverage_type' = 'maintenance'), '[]'::jsonb),
            -- Mismas reglas que el CRM (buildCompanies): avisos y bajas de hosting, cola fallida,
            -- Care con cobros fallidos, garantía que vence pronto e incidencias abiertas.
            'alerts',
                (SELECT count(*) FROM host_items h WHERE h.company_id = i.company_id
                   AND (h.kind IN ('alert', 'cancellation') OR (h.kind = 'queue' AND h.status = 'failed')))
              + (SELECT count(*) FROM contracts k WHERE k.company_id = i.company_id AND k.contract_kind = 'maintenance'
                   AND lower(k.estado) IN ('activo', 'pausado') AND COALESCE(k.billing_failure_count, 0) > 0)
              + (SELECT count(*) FROM coverages WHERE (c ->> 'company_id')::uuid = i.company_id
                   AND c ->> 'lifecycle' = 'expiring' AND c ->> 'coverage_type' = 'warranty')
              + (SELECT count(*) FROM coverages WHERE (c ->> 'company_id')::uuid = i.company_id
                   AND COALESCE((c ->> 'open_incidents')::int, 0) > 0)
        ) AS row
        FROM ids i
        LEFT JOIN public.companies co ON co.id = i.company_id
    ) s;

    RETURN jsonb_build_object(
        'generated_at', now(),
        'access', jsonb_build_object('care', v_care, 'coverage', v_coverage, 'direction', v_direction, 'company_hosting', v_company_hosting),
        'companies', v_companies
    );
END;
$$;
REVOKE ALL ON FUNCTION public.get_service_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_service_overview() TO authenticated;

COMMIT;
