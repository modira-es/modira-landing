-- =============================================================================
-- 282 · Los cambios de IVA de una empresa los aprueban solo Contabilidad y
--       Dirección (decisión del titular, 2026-12-12).
--
-- Hasta ahora Comercial cambiaba el IVA por tres vías, con permisos generales:
--   · resolve_company_iva_change_request (IVA aprobado, a petición del
--     cliente): companies.update;
--   · resolve_maintenance_iva_change_request (IVA de un contrato de Care y el
--     recomendado de la empresa, a petición del cliente): maintenance.update;
--   · set_company_iva_recommendation (IVA recomendado, que toman por defecto
--     presupuestos, facturas y el cobro de Care): companies.update.
-- Comercial necesita companies.update y maintenance.update para otras cosas, así
-- que no se le quitan: las tres funciones pasan a exigir el permiso nuevo
-- companies.iva.manage, que solo tienen Dirección y Contabilidad.
--
-- Cuerpos copiados de producción (2026-12-12); solo cambia el permiso exigido.
-- Contabilidad puede además leer las solicitudes de IVA de empresa por RLS
-- (antes solo con companies.update; Comercial las sigue viendo).
-- Sin cambios de datos. Reversión: docs/qa/iva-contabilidad/reversion-282.sql
-- (fuera del repo).
-- =============================================================================
BEGIN;

INSERT INTO public.worker_permissions (code, resource, action, description) VALUES
    ('companies.iva.manage', 'companies.iva', 'manage',
     'Aprobar o rechazar los cambios de IVA que piden los clientes y fijar el IVA recomendado de una empresa.')
ON CONFLICT (code) DO NOTHING;
INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM public.worker_roles r JOIN public.worker_permissions p ON p.code = 'companies.iva.manage'
WHERE r.code IN ('direction', 'accounting')
ON CONFLICT DO NOTHING;

-- 1. Solicitud de IVA de la empresa (IVA aprobado).
CREATE OR REPLACE FUNCTION public.resolve_company_iva_change_request(p_request_id uuid, p_action text, p_worker_notes text DEFAULT NULL)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_request public.company_iva_change_requests%ROWTYPE;
    v_user_id uuid := auth.uid();
    v_action text := lower(trim(COALESCE(p_action, '')));
    v_notes text := NULLIF(btrim(COALESCE(p_worker_notes, '')), '');
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado.';
    END IF;

    -- 282: antes companies.update.
    PERFORM public.require_current_worker_permission('companies.iva.manage');

    IF v_action NOT IN ('approved', 'rejected') THEN
        RAISE EXCEPTION 'La acción debe ser approved o rejected.';
    END IF;

    IF v_notes IS NOT NULL AND (length(v_notes) > 2000 OR pg_column_size(v_notes) > 16384) THEN
        RAISE EXCEPTION 'Las notas de revisión no pueden superar los 2000 caracteres.';
    END IF;

    SELECT * INTO v_request FROM public.company_iva_change_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'La solicitud de cambio de IVA no existe.';
    END IF;

    IF v_request.status NOT IN ('pending', 'in_review') THEN
        RAISE EXCEPTION 'La solicitud de cambio de IVA ya ha sido resuelta.';
    END IF;

    IF v_action = 'approved' THEN
        UPDATE public.companies
        SET iva_aprobado_aplicado = v_request.requested_iva_aplicado,
            iva_aprobado_porcentaje = CASE WHEN v_request.requested_iva_aplicado THEN v_request.requested_iva_porcentaje ELSE 0 END,
            iva_aprobado_por = v_user_id,
            iva_aprobado_at = CURRENT_TIMESTAMP,
            updated_at = CURRENT_TIMESTAMP
        WHERE id = v_request.company_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'La empresa asociada a la solicitud no existe.';
        END IF;
    END IF;

    UPDATE public.company_iva_change_requests
    SET status = v_action,
        reviewed_by = v_user_id,
        reviewed_at = CURRENT_TIMESTAMP,
        worker_notes = v_notes,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = v_request.id;

    RETURN TRUE;
END;
$$;
REVOKE ALL ON FUNCTION public.resolve_company_iva_change_request(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_company_iva_change_request(uuid, text, text) TO authenticated;

-- 2. Solicitud de IVA de Care (contrato y recomendado de la empresa).
CREATE OR REPLACE FUNCTION public.resolve_maintenance_iva_change_request(p_request_id uuid, p_action text, p_worker_notes text DEFAULT NULL)
RETURNS public.maintenance_iva_change_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_request public.maintenance_iva_change_requests;
    v_action text;
BEGIN
    -- 282: antes maintenance.update.
    PERFORM public.require_current_worker_permission('companies.iva.manage');

    v_action := lower(btrim(COALESCE(p_action, '')));
    IF v_action NOT IN ('in_review', 'approved', 'rejected') THEN
        RAISE EXCEPTION 'Acción no válida';
    END IF;

    SELECT * INTO v_request FROM public.maintenance_iva_change_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Solicitud de cambio de IVA no encontrada';
    END IF;

    IF v_request.status IN ('approved', 'rejected', 'cancelled') THEN
        RAISE EXCEPTION 'La solicitud ya está cerrada';
    END IF;

    IF v_action = 'in_review' THEN
        UPDATE public.maintenance_iva_change_requests
        SET status = 'in_review', reviewed_by = auth.uid(), reviewed_at = CURRENT_TIMESTAMP,
            worker_notes = NULLIF(btrim(p_worker_notes), ''), updated_at = CURRENT_TIMESTAMP
        WHERE id = p_request_id
        RETURNING * INTO v_request;
        RETURN v_request;
    END IF;

    IF v_action = 'rejected' THEN
        UPDATE public.maintenance_iva_change_requests
        SET status = 'rejected', reviewed_by = auth.uid(), reviewed_at = CURRENT_TIMESTAMP,
            worker_notes = NULLIF(btrim(p_worker_notes), ''), updated_at = CURRENT_TIMESTAMP
        WHERE id = p_request_id
        RETURNING * INTO v_request;
        RETURN v_request;
    END IF;

    IF v_action = 'approved' THEN
        UPDATE public.companies
        SET iva_recomendado_aplicado = v_request.requested_iva_aplicado,
            iva_recomendado_porcentaje = v_request.requested_iva_porcentaje,
            iva_recomendado_updated_by = auth.uid(),
            iva_recomendado_updated_at = CURRENT_TIMESTAMP,
            updated_at = CURRENT_TIMESTAMP
        WHERE id = v_request.company_id;

        IF v_request.maintenance_contract_id IS NOT NULL THEN
            UPDATE public.maintenance_contracts
            SET iva_aplicado = v_request.requested_iva_aplicado,
                iva_porcentaje = v_request.requested_iva_porcentaje,
                iva_source = 'client_request',
                iva_configured_by = auth.uid(),
                iva_configured_at = CURRENT_TIMESTAMP,
                updated_at = CURRENT_TIMESTAMP
            WHERE id = v_request.maintenance_contract_id
              AND company_id = v_request.company_id;
        END IF;

        UPDATE public.maintenance_iva_change_requests
        SET status = 'approved', reviewed_by = auth.uid(), reviewed_at = CURRENT_TIMESTAMP,
            worker_notes = NULLIF(btrim(p_worker_notes), ''), updated_at = CURRENT_TIMESTAMP
        WHERE id = p_request_id
        RETURNING * INTO v_request;
        RETURN v_request;
    END IF;

    RAISE EXCEPTION 'No se pudo resolver la solicitud';
END;
$$;
REVOKE ALL ON FUNCTION public.resolve_maintenance_iva_change_request(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_maintenance_iva_change_request(uuid, text, text) TO authenticated;

-- 3. IVA recomendado de la empresa (la lógica sigue en __legacy_113, sin EXECUTE para la API).
CREATE OR REPLACE FUNCTION public.set_company_iva_recommendation(p_company_id uuid, p_iva_aplicado boolean, p_iva_porcentaje numeric)
RETURNS public.companies
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    -- 282: antes companies.update.
    PERFORM public.require_current_worker_permission('companies.iva.manage');
    RETURN public.set_company_iva_recommendation__legacy_113(p_company_id, p_iva_aplicado, p_iva_porcentaje);
END;
$$;
REVOKE ALL ON FUNCTION public.set_company_iva_recommendation(uuid, boolean, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_company_iva_recommendation(uuid, boolean, numeric) TO authenticated;

-- 4. Lectura de las solicitudes de IVA de empresa: también con el permiso nuevo.
DROP POLICY IF EXISTS company_iva_change_requests_worker_select ON public.company_iva_change_requests;
CREATE POLICY company_iva_change_requests_worker_select ON public.company_iva_change_requests
    FOR SELECT TO authenticated
    USING (public.current_user_is_worker()
           AND (public.current_worker_has_permission('companies.update')
                OR public.current_worker_has_permission('companies.iva.manage')));

COMMIT;
