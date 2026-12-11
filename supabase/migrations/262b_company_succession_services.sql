-- 262b · Cambio de empresa con servicios activos (F2/D2).
--
-- Con 262, al aprobar un cambio de empresa (razón social y/o NIF) la empresa de origen queda
-- marcada como sustituida, pero todo lo vigente seguía colgando de ella: Care y hosting, sus
-- coberturas y garantías, los proyectos en servicio, las automatizaciones, los tickets y los
-- presupuestos pendientes. El cliente, que ya pertenece a la empresa nueva, dejaba de verlo
-- en el portal; las renovaciones se facturaban con los datos fiscales antiguos; y el CRM
-- mostraba servicios activos en una empresa sustituida.
--
-- Regla (solo cuando la empresa de origen queda SUSTITUIDA, es decir, no le quedan usuarios):
--   * Pasa a la empresa nueva lo vigente: todos sus proyectos; los contratos activos o
--     pausados (Care y hosting); sus coberturas y garantías; el método de cobro del hosting
--     y las solicitudes de la cola sin terminar; las automatizaciones y sus ejecuciones e
--     incidencias; los tickets; los presupuestos pendientes (con los datos del cliente
--     nuevos; su PDF se invalida y el personal debe regenerarlo) y sus borradores; y las
--     solicitudes de baja pendientes.
--   * Se queda en la empresa antigua lo emitido o firmado: facturas, pagos, presupuestos
--     aceptados, aceptaciones legales y de entrega, activaciones, contratos cancelados o
--     finalizados y el registro de actividad.
--   * El cliente sigue viendo ese historial: las políticas de lectura del cliente aceptan las
--     empresas a las que sustituye la suya (current_user_company_lineage()).
--   * Las renovaciones posteriores se facturan con los datos fiscales nuevos, porque la
--     factura toma la empresa del contrato (maintenance-stripe/hosting-stripe).
-- Si a la empresa de origen le quedan usuarios, no se marca como sustituida y no se mueve
-- nada salvo lo que ya movía la aprobación (perfil y proyectos sin facturas, si se pidió).

-- 1. Linaje: una empresa y todas las que sustituye (directa o indirectamente).
CREATE OR REPLACE FUNCTION public.company_lineage(p_company_id uuid)
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    WITH RECURSIVE l(id, depth) AS (
        SELECT p_company_id, 0 WHERE p_company_id IS NOT NULL
        UNION
        SELECT c.id, l.depth + 1 FROM public.companies c JOIN l ON c.superseded_by = l.id
        WHERE l.depth < 20
    )
    SELECT COALESCE(array_agg(id), ARRAY[]::uuid[]) FROM l;
$$;

CREATE OR REPLACE FUNCTION public.current_user_company_lineage()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT public.company_lineage(public.current_user_company_id());
$$;

REVOKE ALL ON FUNCTION public.company_lineage(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.current_user_company_lineage() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_user_company_lineage() TO authenticated;

-- 2. Lectura del cliente: su empresa y las que esta sustituye. Solo políticas SELECT (las de
--    escritura siguen exigiendo la empresa vigente). Se reescribe la comparación exacta
--    «[alias.]company_id = current_user_company_id()».
DO $$
DECLARE
    r record;
    v_new text;
    v_n integer := 0;
BEGIN
    FOR r IN
        SELECT schemaname, tablename, policyname, qual
        FROM pg_policies
        WHERE schemaname IN ('public', 'storage') AND cmd = 'SELECT'
          AND qual ~ 'company_id = current_user_company_id\(\)'
    LOOP
        v_new := regexp_replace(r.qual, '((\w+\.)?company_id) = current_user_company_id\(\)',
                                '\1 = ANY (current_user_company_lineage())', 'g');
        EXECUTE format('ALTER POLICY %I ON %I.%I USING (%s)', r.policyname, r.schemaname, r.tablename, v_new);
        v_n := v_n + 1;
    END LOOP;
    RAISE NOTICE '262b: % políticas de lectura usan el linaje de empresa', v_n;
END $$;

-- 3. Validaciones que comparan empresas: una cobertura puede apuntar a un contrato o a un
--    presupuesto firmado por la empresa a la que sustituye la suya.
CREATE OR REPLACE FUNCTION public.validate_service_coverage_project()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.project_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.projects p WHERE p.id = NEW.project_id AND p.company_id = NEW.company_id) THEN
        RAISE EXCEPTION 'El proyecto no pertenece al cliente de la cobertura';
    END IF;
    IF NEW.maintenance_contract_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.maintenance_contracts mc WHERE mc.id = NEW.maintenance_contract_id
          AND mc.company_id = ANY (public.company_lineage(NEW.company_id))) THEN
        RAISE EXCEPTION 'El contrato de mantenimiento no pertenece al cliente de la cobertura';
    END IF;
    IF NEW.source_quotation_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.quotations q WHERE q.id = NEW.source_quotation_id
          AND q.company_id = ANY (public.company_lineage(NEW.company_id))) THEN
        RAISE EXCEPTION 'El presupuesto no pertenece al cliente de la cobertura';
    END IF;
    RETURN NEW;
END;
$$;

-- 4. Guardas que impiden cambiar la empresa: la sucesión (y solo ella, con la marca de la
--    transacción modira.company_succession) puede mover la empresa de tickets y de
--    automatizaciones confirmadas, sin tocar nada más.
CREATE OR REPLACE FUNCTION public.protect_support_ticket_owner()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF COALESCE(current_setting('modira.company_succession', true), '') = 'on'
       AND NEW.user_id IS NOT DISTINCT FROM OLD.user_id THEN
        RETURN NEW;
    END IF;
    IF public.current_user_is_worker() THEN
        IF NEW.user_id IS DISTINCT FROM OLD.user_id
           OR NEW.company_id IS DISTINCT FROM OLD.company_id THEN
            RAISE EXCEPTION 'user_id y company_id no pueden modificarse';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.automations_guard_locked_direction_only()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT public.automation_assignment_is_locked(OLD) THEN
        RETURN NEW;
    END IF;
    IF (NEW.scope, NEW.company_id, NEW.project_id, NEW.client_visible, NEW.installed_on, NEW.complexity,
        NEW.nombre, NEW.descripcion, NEW.purpose, NEW.technology, NEW.owner_worker_id, NEW.criticality,
        NEW.estado, NEW.frecuencia, NEW.client_assignment_confirmed_at, NEW.client_assignment_confirmed_by)
       IS NOT DISTINCT FROM
       (OLD.scope, OLD.company_id, OLD.project_id, OLD.client_visible, OLD.installed_on, OLD.complexity,
        OLD.nombre, OLD.descripcion, OLD.purpose, OLD.technology, OLD.owner_worker_id, OLD.criticality,
        OLD.estado, OLD.frecuencia, OLD.client_assignment_confirmed_at, OLD.client_assignment_confirmed_by) THEN
        RETURN NEW;
    END IF;
    -- 262b: la sucesión de empresa solo cambia company_id; la asignación sigue confirmada.
    IF COALESCE(current_setting('modira.company_succession', true), '') = 'on'
       AND (NEW.scope, NEW.project_id, NEW.client_visible, NEW.installed_on, NEW.complexity,
            NEW.nombre, NEW.descripcion, NEW.purpose, NEW.technology, NEW.owner_worker_id, NEW.criticality,
            NEW.estado, NEW.frecuencia, NEW.client_assignment_confirmed_at, NEW.client_assignment_confirmed_by)
           IS NOT DISTINCT FROM
           (OLD.scope, OLD.project_id, OLD.client_visible, OLD.installed_on, OLD.complexity,
            OLD.nombre, OLD.descripcion, OLD.purpose, OLD.technology, OLD.owner_worker_id, OLD.criticality,
            OLD.estado, OLD.frecuencia, OLD.client_assignment_confirmed_at, OLD.client_assignment_confirmed_by) THEN
        RETURN NEW;
    END IF;
    -- Sin trabajador en la sesión (sincronización, cron, service_role) no se aplica.
    IF public.current_worker_id() IS NULL OR public.current_worker_is_direction() THEN
        RETURN NEW;
    END IF;
    RAISE EXCEPTION 'La asignación de esta automatización está confirmada: solo Dirección puede cambiar sus datos (cliente, proyecto, visibilidad, complejidad y ficha). Pídeselo a Dirección.'
        USING ERRCODE = '42501';
END;
$$;

-- 5. El traspaso.
CREATE OR REPLACE FUNCTION public.transfer_company_services(p_origin uuid, p_target uuid, p_request_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_target public.companies%ROWTYPE;
    v_counts jsonb := '{}'::jsonb;
    v_n integer;
BEGIN
    IF p_origin IS NULL OR p_target IS NULL OR p_origin = p_target THEN
        RETURN v_counts;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.companies WHERE id = p_origin AND superseded_by = p_target) THEN
        RAISE EXCEPTION 'Solo se traspasan los servicios de una empresa sustituida a la que la sustituye';
    END IF;
    SELECT * INTO v_target FROM public.companies WHERE id = p_target;
    PERFORM set_config('modira.company_succession', 'on', true);

    UPDATE public.projects SET company_id = p_target, updated_at = now() WHERE company_id = p_origin;
    GET DIAGNOSTICS v_n = ROW_COUNT; v_counts := v_counts || jsonb_build_object('projects', v_n);

    UPDATE public.maintenance_contracts SET company_id = p_target, updated_at = now()
    WHERE company_id = p_origin AND estado IN ('activo', 'pausado');
    GET DIAGNOSTICS v_n = ROW_COUNT; v_counts := v_counts || jsonb_build_object('contracts', v_n);

    UPDATE public.hosting_contract_projects h SET company_id = p_target
    WHERE h.company_id = p_origin
      AND EXISTS (SELECT 1 FROM public.maintenance_contracts mc WHERE mc.id = h.hosting_contract_id AND mc.company_id = p_target);
    GET DIAGNOSTICS v_n = ROW_COUNT; v_counts := v_counts || jsonb_build_object('hosting_contract_projects', v_n);

    IF NOT EXISTS (SELECT 1 FROM public.company_hosting_billing WHERE company_id = p_target) THEN
        UPDATE public.company_hosting_billing SET company_id = p_target WHERE company_id = p_origin;
        GET DIAGNOSTICS v_n = ROW_COUNT; v_counts := v_counts || jsonb_build_object('hosting_billing', v_n);
    END IF;

    UPDATE public.hosting_billing_requests SET company_id = p_target
    WHERE company_id = p_origin AND status IN ('pending_setup', 'queued', 'processing', 'failed');
    GET DIAGNOSTICS v_n = ROW_COUNT; v_counts := v_counts || jsonb_build_object('hosting_requests', v_n);

    UPDATE public.service_coverages sc SET company_id = p_target, updated_at = now()
    WHERE sc.company_id = p_origin
      AND (sc.maintenance_contract_id IS NULL
           OR EXISTS (SELECT 1 FROM public.maintenance_contracts mc WHERE mc.id = sc.maintenance_contract_id AND mc.company_id = p_target));
    GET DIAGNOSTICS v_n = ROW_COUNT; v_counts := v_counts || jsonb_build_object('coverages', v_n);

    UPDATE public.automations SET company_id = p_target WHERE company_id = p_origin;
    GET DIAGNOSTICS v_n = ROW_COUNT; v_counts := v_counts || jsonb_build_object('automations', v_n);
    UPDATE public.automation_runs SET company_id = p_target WHERE company_id = p_origin;
    UPDATE public.automation_incidents SET company_id = p_target WHERE company_id = p_origin;

    UPDATE public.support_tickets SET company_id = p_target WHERE company_id = p_origin;
    GET DIAGNOSTICS v_n = ROW_COUNT; v_counts := v_counts || jsonb_build_object('tickets', v_n);

    -- Presupuestos pendientes: los acepta la empresa nueva, con sus datos. El cambio de
    -- datos invalida el PDF (invalidate_quotation_document_on_content_change).
    UPDATE public.quotations q SET
        company_id = p_target,
        customer_legal_name = CASE WHEN q.customer_legal_name IS NULL THEN NULL ELSE COALESCE(NULLIF(v_target.legal_name, ''), v_target.company_name) END,
        customer_tax_id = CASE WHEN q.customer_tax_id IS NULL THEN NULL ELSE v_target.cif_vat END,
        customer_address = CASE WHEN q.customer_address IS NULL THEN NULL ELSE v_target.address END,
        customer_postal_code = CASE WHEN q.customer_postal_code IS NULL THEN NULL ELSE v_target.postal_code END,
        customer_city = CASE WHEN q.customer_city IS NULL THEN NULL ELSE v_target.city END,
        customer_province = CASE WHEN q.customer_province IS NULL THEN NULL ELSE v_target.province END,
        customer_country = CASE WHEN q.customer_country IS NULL THEN NULL ELSE v_target.country END
    WHERE q.company_id = p_origin AND q.estado = 'Pendiente'
      AND NOT EXISTS (SELECT 1 FROM public.quotation_acceptances a WHERE a.quotation_id = q.id);
    GET DIAGNOSTICS v_n = ROW_COUNT; v_counts := v_counts || jsonb_build_object('pending_quotations', v_n);
    UPDATE public.quotation_workflow_drafts d SET company_id = p_target
    WHERE d.company_id = p_origin
      AND (d.quotation_id IS NULL OR EXISTS (SELECT 1 FROM public.quotations q WHERE q.id = d.quotation_id AND q.company_id = p_target));

    UPDATE public.service_cancellation_requests r SET company_id = p_target
    WHERE r.company_id = p_origin AND r.status = 'pending';

    PERFORM public.enqueue_hosting_resync(p_target, 'Cambio de empresa: servicios traspasados');
    PERFORM public.log_activity('company_services_transferred', 'company', p_target,
        'Servicios vigentes traspasados desde la empresa sustituida',
        jsonb_build_object('from_company_id', p_origin, 'request_id', p_request_id) || v_counts);
    RETURN v_counts;
END;
$$;

REVOKE ALL ON FUNCTION public.transfer_company_services(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;

-- 6. Al aprobar: después de marcar la sustituida (a0_…) y de copiar los datos fiscales al
--    destino (apply_approved_…), para que los contratos encuentren los datos nuevos.
CREATE OR REPLACE FUNCTION public.company_change_transfer_services()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_origin public.companies%ROWTYPE;
BEGIN
    SELECT * INTO v_origin FROM public.companies
    WHERE id = NEW.current_company_id AND superseded_request_id = NEW.id;
    IF FOUND THEN
        PERFORM public.transfer_company_services(v_origin.id, v_origin.superseded_by, NEW.id);
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS company_change_requests_b0_transfer_services ON public.company_change_requests;
CREATE TRIGGER company_change_requests_b0_transfer_services
    AFTER UPDATE OF status ON public.company_change_requests
    FOR EACH ROW
    WHEN (OLD.status = 'pending' AND NEW.status = 'approved')
    EXECUTE FUNCTION public.company_change_transfer_services();
