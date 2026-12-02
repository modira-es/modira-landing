-- ============================================================
-- 188 — Revisión final: alcance por empresa en acciones de cliente
--
-- Hallazgos de la revisión independiente posterior a 182-187
-- (confirmados con PoC en transacción revertida):
--
--   A1  apply_approved_company_change_fiscal_data sobrescribía los
--       datos fiscales (razón social, CIF, email de facturación,
--       dirección) de una empresa EXISTENTE de otros clientes cuando
--       se aprobaba una solicitud de "unirse" a ella con datos
--       inventados. Ahora solo se aplican a una empresa sin otros
--       miembros y sin historial fiscal (la creada para la solicitud
--       o una vacía); una empresa en uso conserva sus datos.
--   A2  respond_to_quotation, finalize_quotation_signed_acceptance,
--   M1  request_quotation_changes, record_*_document_acknowledgement,
--       request_project_change, accept_project_scope,
--       request_project_ownership_transfer y create_automation_run
--       autorizaban al cliente solo por user_id. Un usuario que había
--       cambiado de empresa seguía actuando sobre presupuestos y
--       proyectos de la anterior (que ya no puede ver por RLS).
--       Se impone de forma CENTRAL, con triggers sobre las tablas que
--       escriben esas RPC (también las rutas __legacy_113): un cliente
--       solo actúa sobre recursos de su empresa actual y con la cuenta
--       activa. Los workers y service_role no se ven afectados.
--   B1  record_invoice_document_acknowledgement no exigía cuenta
--       activa ni empresa: cubierto por el mismo trigger.
--   M2  assign_/unassign_maintenance_contract_project permitían a
--       cualquier miembro cambiar el proyecto de un contrato activo
--       sin el flujo de solicitud y aprobación. Ninguna app las usa
--       (el backoffice usa worker_assign/worker_unassign_*): se retira
--       EXECUTE a authenticated.
--   B2  current_user_is_admin() no exigía worker activo.
--   B3  workers_select_own y user_subscriptions_select_own no exigían
--       cuenta activa.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. A1: DATOS FISCALES SOLO EN EMPRESAS NUEVAS / SIN USO
-- ============================================================

CREATE OR REPLACE FUNCTION public.apply_approved_company_change_fiscal_data()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_target_company_id UUID;
    v_profile_company_id UUID;
BEGIN

    -- Solo en la transición pending -> approved.
    IF OLD.status IS DISTINCT FROM 'pending'
       OR NEW.status IS DISTINCT FROM 'approved'
    THEN
        RETURN NEW;
    END IF;

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION '066: no se puede aplicar un cambio fiscal sin usuario autenticado';
    END IF;

    IF NOT public.current_user_is_worker() THEN
        RAISE EXCEPTION '066: solo un trabajador activo puede aprobar cambios fiscales';
    END IF;

    v_target_company_id := NEW.requested_company_id;

    IF v_target_company_id IS NULL THEN
        SELECT p.company_id
        INTO v_profile_company_id
        FROM public.profiles p
        WHERE p.id = NEW.user_id
        LIMIT 1;

        v_target_company_id := v_profile_company_id;
    END IF;

    IF v_target_company_id IS NULL THEN
        RAISE EXCEPTION '066: no se pudo determinar la empresa destino de la solicitud aprobada';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.companies c WHERE c.id = v_target_company_id
    ) THEN
        RAISE EXCEPTION '066: la empresa destino de la solicitud aprobada no existe';
    END IF;

    -- Una empresa con otros miembros o con historial fiscal es de
    -- terceros: el solicitante se une a ella, pero sus datos fiscales
    -- NO se sustituyen por los propuestos en la solicitud.
    IF EXISTS (
           SELECT 1
           FROM public.profiles p
           WHERE p.company_id = v_target_company_id
             AND p.id <> NEW.user_id
       )
       OR EXISTS (SELECT 1 FROM public.invoices i WHERE i.company_id = v_target_company_id)
       OR EXISTS (SELECT 1 FROM public.quotations q WHERE q.company_id = v_target_company_id)
       OR EXISTS (SELECT 1 FROM public.maintenance_contracts m WHERE m.company_id = v_target_company_id)
    THEN
        RETURN NEW;
    END IF;

    UPDATE public.companies
    SET
        legal_name = NEW.requested_legal_name,
        cif_vat = NEW.requested_cif_vat,
        billing_email = NEW.requested_billing_email,
        address = NEW.requested_address,
        postal_code = NEW.requested_postal_code,
        city = NEW.requested_city,
        province = NEW.requested_province,
        country = NEW.requested_country,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = v_target_company_id;

    RETURN NEW;

END;
$function$;

REVOKE ALL ON FUNCTION public.apply_approved_company_change_fiscal_data()
    FROM PUBLIC, anon, authenticated;


-- ============================================================
-- 2. A2/M1/B1: UN CLIENTE SOLO ACTÚA SOBRE SU EMPRESA ACTUAL
-- ============================================================

CREATE OR REPLACE FUNCTION public.enforce_client_company_scope()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_row JSONB := to_jsonb(NEW);
    v_user_company UUID;
    v_target_company UUID;
BEGIN

    -- Procesos de sistema (service_role, migraciones) y personal
    -- interno: fuera del alcance de esta regla (tienen su propio RBAC).
    IF auth.uid() IS NULL OR public.current_user_is_worker() THEN
        RETURN NEW;
    END IF;

    IF NOT public.current_user_is_active() THEN
        RAISE EXCEPTION 'La cuenta no está activa'
            USING ERRCODE = '42501';
    END IF;

    v_user_company := public.current_user_company_id();

    CASE TG_ARGV[0]
        WHEN 'self' THEN
            v_target_company := (v_row ->> 'company_id')::uuid;
        WHEN 'quotation' THEN
            SELECT q.company_id INTO v_target_company
            FROM public.quotations q
            WHERE q.id = (v_row ->> 'quotation_id')::uuid;
        WHEN 'project' THEN
            SELECT p.company_id INTO v_target_company
            FROM public.projects p
            WHERE p.id = (v_row ->> 'project_id')::uuid;
        WHEN 'invoice' THEN
            SELECT i.company_id INTO v_target_company
            FROM public.invoices i
            WHERE i.id = (v_row ->> 'invoice_id')::uuid;
        WHEN 'automation' THEN
            SELECT a.company_id INTO v_target_company
            FROM public.automations a
            WHERE a.id = (v_row ->> 'automation_id')::uuid;
        ELSE
            RAISE EXCEPTION 'enforce_client_company_scope: ámbito desconocido %', TG_ARGV[0];
    END CASE;

    IF v_user_company IS NULL
       OR v_target_company IS NULL
       OR v_target_company <> v_user_company
    THEN
        RAISE EXCEPTION 'No tienes acceso a este recurso'
            USING ERRCODE = '42501';
    END IF;

    RETURN NEW;

END;
$function$;

REVOKE ALL ON FUNCTION public.enforce_client_company_scope()
    FROM PUBLIC, anon, authenticated;


-- Respuesta del cliente a un presupuesto (cambio de estado).
DROP TRIGGER IF EXISTS quotations_client_company_scope ON public.quotations;
CREATE TRIGGER quotations_client_company_scope
    BEFORE UPDATE OF estado ON public.quotations
    FOR EACH ROW
    WHEN (OLD.estado IS DISTINCT FROM NEW.estado)
    EXECUTE FUNCTION public.enforce_client_company_scope('self');

DO $$
DECLARE
    v_item RECORD;
BEGIN
    FOR v_item IN
        SELECT * FROM (VALUES
            ('quotation_document_acknowledgements',     'quotation'),
            ('quotation_change_requests',               'quotation'),
            ('quotation_signed_documents',              'quotation'),
            ('quotation_acceptances',                   'quotation'),
            ('project_change_requests',                 'project'),
            ('project_scope_acceptances',               'project'),
            ('project_scope_change_requests',           'project'),
            ('project_scope_document_acknowledgements', 'project'),
            ('project_ownership_transfers',             'project'),
            ('automation_runs',                         'automation'),
            ('invoice_document_acknowledgements',       'invoice')
        ) AS t(table_name, scope)
    LOOP
        EXECUTE format(
            'DROP TRIGGER IF EXISTS %I ON public.%I',
            v_item.table_name || '_client_company_scope', v_item.table_name
        );
        EXECUTE format(
            'CREATE TRIGGER %I BEFORE INSERT ON public.%I FOR EACH ROW '
            'EXECUTE FUNCTION public.enforce_client_company_scope(%L)',
            v_item.table_name || '_client_company_scope', v_item.table_name, v_item.scope
        );
    END LOOP;
END;
$$;


-- ============================================================
-- 3. M2: RPC DE CLIENTE SIN USO QUE SALTABAN LA APROBACIÓN
-- ============================================================

REVOKE ALL ON FUNCTION public.assign_maintenance_contract_project(uuid, uuid)
    FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.unassign_maintenance_contract_project(uuid, uuid)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assign_maintenance_contract_project(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.unassign_maintenance_contract_project(uuid, uuid) TO service_role;


-- ============================================================
-- 4. B2: ADMIN = PERFIL ADMIN ACTIVO + WORKER ACTIVO
-- ============================================================

CREATE OR REPLACE FUNCTION public.current_user_is_admin()
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.profiles p
        JOIN public.workers w ON w.auth_user_id = p.id
        WHERE p.id = auth.uid()
          AND p.rol = 'admin'
          AND p.status = 'active'
          AND w.is_active = TRUE
    );
$function$;


-- ============================================================
-- 5. B3: LECTURAS PROPIAS SOLO CON CUENTA ACTIVA
-- ============================================================

DROP POLICY IF EXISTS workers_select_own ON public.workers;
CREATE POLICY workers_select_own
    ON public.workers
    FOR SELECT
    TO authenticated
    USING (
        auth_user_id = auth.uid()
        AND public.current_user_is_active()
    );

DROP POLICY IF EXISTS user_subscriptions_select_own ON public.user_subscriptions;
CREATE POLICY user_subscriptions_select_own
    ON public.user_subscriptions
    FOR SELECT
    TO authenticated
    USING (
        user_id = auth.uid()
        AND public.current_user_is_active()
    );

COMMIT;
