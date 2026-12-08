-- =============================================================================
-- 242 · Cobro del hosting (Fase 4.3, docs/propuestas/hosting-modira.md con las
-- decisiones del 2026-12-04 y hosting-en-presupuesto.md).
--
--  - maintenance_plans.plan_kind ('maintenance' | 'hosting') y tres planes de hosting
--    (Básico 24,90 / Profesional 34,90 / Avanzado 49,90 €/mes, IVA incluido) SIN ids de
--    Stripe y desactivados: mientras no lleguen los precios de test, todo queda en
--    pending_setup y no se cobra nada.
--  - maintenance_contracts.contract_kind: el contrato de hosting de una empresa vive en
--    la misma tabla (reutiliza facturas, numeración y documento fiscal), pero sus
--    proyectos van en hosting_contract_projects. Nunca genera coberturas, horas ni
--    vínculos de mantenimiento (guardas en las tablas de mantenimiento).
--  - Una cuota por empresa, a la modalidad más alta de sus proyectos En servicio que no
--    cubra un mantenimiento vivo. Los cambios de modalidad se aplican en la renovación.
--  - Cola hosting_billing_requests (una solicitud por activación, una resincronización
--    abierta por empresa) que procesa la Edge Function hosting-stripe con claves de
--    idempotencia derivadas de la solicitud.
--  - Puntos únicos fáciles de cambiar: hosting_vat_configuration (IVA provisional =
--    iva_recomendado_*, pendiente de la asesoría) e invoice_series_for (series H / HR).
--  - Capacidades por modalidad editables por Dirección (vacías), medición y alertas
--    (solo con 3 meses de datos), modalidad por encima del plan de mantenimiento,
--    impagos (aviso al cliente y a Dirección; nunca se pausa nada) y solicitudes de
--    baja del servicio.
--
-- Contratos y facturas existentes: no cambian (columnas nuevas con valor por defecto
-- 'maintenance'). Reversión: docs/propuestas/reversion-241-243.md
-- =============================================================================
BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Planes: tipo y modalidad incluida
-- -----------------------------------------------------------------------------
ALTER TABLE public.maintenance_plans
    ADD COLUMN IF NOT EXISTS plan_kind text NOT NULL DEFAULT 'maintenance',
    ADD COLUMN IF NOT EXISTS hosting_tier text,
    ADD COLUMN IF NOT EXISTS included_hosting_tier text;
ALTER TABLE public.maintenance_plans DROP CONSTRAINT IF EXISTS maintenance_plans_plan_kind_check;
ALTER TABLE public.maintenance_plans ADD CONSTRAINT maintenance_plans_plan_kind_check
    CHECK (plan_kind IN ('maintenance', 'hosting'));
ALTER TABLE public.maintenance_plans DROP CONSTRAINT IF EXISTS maintenance_plans_hosting_tier_check;
ALTER TABLE public.maintenance_plans ADD CONSTRAINT maintenance_plans_hosting_tier_check
    CHECK ((plan_kind = 'hosting' AND hosting_tier IN ('basic', 'professional', 'advanced'))
           OR (plan_kind = 'maintenance' AND hosting_tier IS NULL));
ALTER TABLE public.maintenance_plans DROP CONSTRAINT IF EXISTS maintenance_plans_included_hosting_check;
ALTER TABLE public.maintenance_plans ADD CONSTRAINT maintenance_plans_included_hosting_check
    CHECK (included_hosting_tier IS NULL OR (plan_kind = 'maintenance' AND included_hosting_tier IN ('basic', 'professional', 'advanced')));
CREATE UNIQUE INDEX IF NOT EXISTS maintenance_plans_hosting_tier_uidx
    ON public.maintenance_plans (hosting_tier) WHERE plan_kind = 'hosting';
COMMENT ON COLUMN public.maintenance_plans.plan_kind IS
    'maintenance = plan de mantenimiento; hosting = cuota de hosting por empresa (242). Las pantallas y RPC de mantenimiento filtran plan_kind = ''maintenance''.';
COMMENT ON COLUMN public.maintenance_plans.included_hosting_tier IS
    'Modalidad de hosting que incluye el plan de mantenimiento (242). Por encima, el CRM avisa a Dirección: no se cobra suplemento.';

-- Modalidad incluida en cada plan de mantenimiento (decisión 5). El personalizado la
-- lleva en el plan_snapshot del contrato; si no la lleva, el CRM lo muestra «sin definir».
UPDATE public.maintenance_plans SET included_hosting_tier = 'basic'        WHERE code = 'essential' AND included_hosting_tier IS NULL;
UPDATE public.maintenance_plans SET included_hosting_tier = 'professional' WHERE code = 'growth'    AND included_hosting_tier IS NULL;
UPDATE public.maintenance_plans SET included_hosting_tier = 'advanced'     WHERE code = 'business'  AND included_hosting_tier IS NULL;

-- Planes de hosting. stripe_product_id / stripe_price_id: NULL a propósito. Los rellena
-- la migración de precios (plantilla docs/propuestas/plantilla-precios-hosting.sql)
-- cuando Adrián cree los precios en el sandbox; hasta entonces activo = false y las
-- solicitudes quedan en pending_setup.
INSERT INTO public.maintenance_plans (code, nombre, descripcion, precio, moneda, periodicidad, es_personalizado, activo,
                                      stripe_product_id, stripe_price_id, plan_kind, hosting_tier)
VALUES
    ('hosting_basic', 'Hosting Básico', 'Alojamiento y ejecución de las automatizaciones (modalidad Básica).',
     24.90, 'EUR', 'mensual', false, false, NULL, NULL, 'hosting', 'basic'),
    ('hosting_professional', 'Hosting Profesional', 'Alojamiento y ejecución de las automatizaciones (modalidad Profesional).',
     34.90, 'EUR', 'mensual', false, false, NULL, NULL, 'hosting', 'professional'),
    ('hosting_advanced', 'Hosting Avanzado', 'Alojamiento y ejecución de las automatizaciones (modalidad Avanzada).',
     49.90, 'EUR', 'mensual', false, false, NULL, NULL, 'hosting', 'advanced')
ON CONFLICT (code) DO NOTHING;
COMMENT ON COLUMN public.maintenance_plans.stripe_price_id IS
    'Precio de Stripe del plan. En los planes de hosting es NULL hasta recibir los ids de test: mientras sea NULL no se crea ninguna suscripción (pending_setup).';

-- El precio de catálogo del presupuesto sale ahora de los planes de hosting.
CREATE OR REPLACE FUNCTION public.hosting_tier_catalog_price(p_tier text)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT CASE WHEN p_tier = 'none' THEN 0::numeric
                ELSE (SELECT mp.precio FROM public.maintenance_plans mp WHERE mp.plan_kind = 'hosting' AND mp.hosting_tier = p_tier) END;
$$;
REVOKE ALL ON FUNCTION public.hosting_tier_catalog_price(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hosting_tier_catalog_price(text) TO authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 2. Contratos: tipo, coherencia con el plan y un hosting vivo por empresa
-- -----------------------------------------------------------------------------
ALTER TABLE public.maintenance_contracts
    ADD COLUMN IF NOT EXISTS contract_kind text NOT NULL DEFAULT 'maintenance';
ALTER TABLE public.maintenance_contracts DROP CONSTRAINT IF EXISTS maintenance_contracts_contract_kind_check;
ALTER TABLE public.maintenance_contracts ADD CONSTRAINT maintenance_contracts_contract_kind_check
    CHECK (contract_kind IN ('maintenance', 'hosting'));
CREATE UNIQUE INDEX IF NOT EXISTS maintenance_contracts_one_live_hosting_uidx
    ON public.maintenance_contracts (company_id) WHERE contract_kind = 'hosting' AND estado IN ('activo', 'pausado');
CREATE INDEX IF NOT EXISTS maintenance_contracts_kind_idx ON public.maintenance_contracts (contract_kind, company_id);
COMMENT ON COLUMN public.maintenance_contracts.contract_kind IS
    'maintenance = contrato de mantenimiento; hosting = cuota de hosting de la empresa (242). Un contrato de hosting nunca tiene maintenance_contract_projects, automatizaciones, coberturas ni horas.';

CREATE OR REPLACE FUNCTION public.guard_maintenance_contract_kind()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_plan_kind text;
BEGIN
    IF TG_OP = 'UPDATE' AND NEW.contract_kind IS DISTINCT FROM OLD.contract_kind THEN
        RAISE EXCEPTION 'El tipo de un contrato no se puede cambiar';
    END IF;
    IF NEW.plan_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.plan_id IS DISTINCT FROM OLD.plan_id) THEN
        SELECT plan_kind INTO v_plan_kind FROM public.maintenance_plans WHERE id = NEW.plan_id;
        IF v_plan_kind IS DISTINCT FROM NEW.contract_kind THEN
            RAISE EXCEPTION 'El plan no corresponde al tipo de contrato (%)', NEW.contract_kind;
        END IF;
    END IF;
    IF NEW.pending_plan_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.pending_plan_id IS DISTINCT FROM OLD.pending_plan_id) THEN
        SELECT plan_kind INTO v_plan_kind FROM public.maintenance_plans WHERE id = NEW.pending_plan_id;
        IF v_plan_kind IS DISTINCT FROM NEW.contract_kind THEN
            RAISE EXCEPTION 'El plan pendiente no corresponde al tipo de contrato (%)', NEW.contract_kind;
        END IF;
    END IF;
    -- El IVA de un contrato de hosting lo fija hosting_vat_configuration al crearlo;
    -- las RPC de cambio de IVA de mantenimiento no lo tocan.
    IF TG_OP = 'UPDATE' AND NEW.contract_kind = 'hosting'
       AND (NEW.iva_aplicado IS DISTINCT FROM OLD.iva_aplicado OR NEW.iva_porcentaje IS DISTINCT FROM OLD.iva_porcentaje)
       AND COALESCE(current_setting('modira.hosting_billing', true), '') <> 'on' THEN
        RAISE EXCEPTION 'El IVA del hosting no se cambia desde mantenimiento';
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS maintenance_contracts_a0_kind ON public.maintenance_contracts;
CREATE TRIGGER maintenance_contracts_a0_kind
    BEFORE INSERT OR UPDATE ON public.maintenance_contracts
    FOR EACH ROW EXECUTE FUNCTION public.guard_maintenance_contract_kind();

-- Un contrato de hosting no entra en ninguna tabla de mantenimiento.
CREATE OR REPLACE FUNCTION public.reject_hosting_contract_in_maintenance_table()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NEW.maintenance_contract_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.maintenance_contracts mc WHERE mc.id = NEW.maintenance_contract_id AND mc.contract_kind = 'hosting') THEN
        RAISE EXCEPTION 'Un contrato de hosting no admite proyectos, automatizaciones ni cambios de mantenimiento';
    END IF;
    RETURN NEW;
END;
$$;
DO $$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['maintenance_contract_projects', 'maintenance_contract_automations',
                             'maintenance_contract_project_change_requests', 'maintenance_iva_change_requests'] LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS %I ON public.%I', t || '_a0_no_hosting', t);
        EXECUTE format('CREATE TRIGGER %I BEFORE INSERT OR UPDATE OF maintenance_contract_id ON public.%I
                        FOR EACH ROW EXECUTE FUNCTION public.reject_hosting_contract_in_maintenance_table()', t || '_a0_no_hosting', t);
    END LOOP;
END $$;

-- La sincronización de coberturas (215-226) ignora los contratos de hosting. Se
-- parchea la definición desplegada comprobando que el punto de inserción es único.
DO $$
DECLARE
    v_def text := pg_get_functiondef('public.sync_service_coverage_from_contract(uuid)'::regprocedure);
    v_marker text := 'SELECT * INTO v_mc FROM public.maintenance_contracts WHERE id = p_contract_id;';
BEGIN
    IF position('contract_kind' IN v_def) > 0 THEN RETURN; END IF;
    IF (length(v_def) - length(replace(v_def, v_marker, ''))) / length(v_marker) <> 1 THEN
        RAISE EXCEPTION '242: no se encuentra el punto de inserción en sync_service_coverage_from_contract';
    END IF;
    EXECUTE replace(v_def, v_marker,
        v_marker || ' IF FOUND AND v_mc.contract_kind = ''hosting'' THEN RETURN NULL; END IF;  -- 242: el hosting no genera coberturas');
END $$;

CREATE OR REPLACE FUNCTION public.trg_sync_service_coverage_from_contract()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_contract uuid;
BEGIN
    v_contract := CASE TG_TABLE_NAME
        WHEN 'maintenance_contracts' THEN COALESCE(NEW.id, OLD.id)
        ELSE COALESCE((to_jsonb(NEW) ->> 'maintenance_contract_id')::uuid, (to_jsonb(OLD) ->> 'maintenance_contract_id')::uuid) END;
    -- 242: los contratos de hosting no generan coberturas ni horas de mantenimiento.
    -- (El trigger se usa también en las tablas de vínculos: se consulta el contrato.)
    IF EXISTS (SELECT 1 FROM public.maintenance_contracts mc WHERE mc.id = v_contract AND mc.contract_kind = 'hosting') THEN
        RETURN NULL;
    END IF;
    BEGIN
        PERFORM public.sync_service_coverage_from_contract(v_contract);
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'sync_service_coverage_from_contract(%): %', v_contract, SQLERRM;
    END;
    RETURN NULL;
END;
$function$;

-- «Tiene mantenimiento activo» cuenta solo mantenimiento (la usa activate_project_service).
CREATE OR REPLACE FUNCTION public.company_has_active_maintenance(p_company_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
    SELECT p_company_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.maintenance_contracts mc
        WHERE mc.company_id = p_company_id AND mc.estado = 'activo' AND mc.contract_kind = 'maintenance');
$function$;

-- -----------------------------------------------------------------------------
-- 3. Proyectos cubiertos por el contrato de hosting (tabla aparte, decisión 4.3)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.hosting_contract_projects (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    hosting_contract_id uuid NOT NULL REFERENCES public.maintenance_contracts(id) ON DELETE RESTRICT,
    project_id uuid NOT NULL REFERENCES public.projects(id) ON DELETE RESTRICT,
    company_id uuid NOT NULL REFERENCES public.companies(id) ON DELETE RESTRICT,
    hosting_tier text NOT NULL CHECK (hosting_tier IN ('basic', 'professional', 'advanced')),
    added_at timestamptz NOT NULL DEFAULT now(),
    removed_at timestamptz,
    CHECK (removed_at IS NULL OR removed_at >= added_at)
);
CREATE UNIQUE INDEX IF NOT EXISTS hosting_contract_projects_live_uidx
    ON public.hosting_contract_projects (project_id) WHERE removed_at IS NULL;
CREATE INDEX IF NOT EXISTS hosting_contract_projects_contract_idx ON public.hosting_contract_projects (hosting_contract_id);
ALTER TABLE public.hosting_contract_projects ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hosting_contract_projects FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.hosting_contract_projects IS
    'Proyectos que paga la cuota de hosting de la empresa (242). Solo la escriben las funciones de cobro del hosting.';

CREATE OR REPLACE FUNCTION public.validate_hosting_contract_project()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_mc public.maintenance_contracts;
BEGIN
    SELECT * INTO v_mc FROM public.maintenance_contracts WHERE id = NEW.hosting_contract_id;
    IF NOT FOUND OR v_mc.contract_kind <> 'hosting' THEN
        RAISE EXCEPTION 'El contrato no es de hosting';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.projects p WHERE p.id = NEW.project_id AND p.company_id = v_mc.company_id) THEN
        RAISE EXCEPTION 'El proyecto no pertenece a la empresa del contrato de hosting';
    END IF;
    NEW.company_id := v_mc.company_id;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS hosting_contract_projects_validate ON public.hosting_contract_projects;
CREATE TRIGGER hosting_contract_projects_validate
    BEFORE INSERT OR UPDATE OF hosting_contract_id, project_id ON public.hosting_contract_projects
    FOR EACH ROW EXECUTE FUNCTION public.validate_hosting_contract_project();

-- -----------------------------------------------------------------------------
-- 4. Facturas: tipo y serie (punto único)
-- -----------------------------------------------------------------------------
ALTER TABLE public.maintenance_invoices
    ADD COLUMN IF NOT EXISTS invoice_kind text NOT NULL DEFAULT 'maintenance';
ALTER TABLE public.maintenance_invoices DROP CONSTRAINT IF EXISTS maintenance_invoices_invoice_kind_check;
ALTER TABLE public.maintenance_invoices ADD CONSTRAINT maintenance_invoices_invoice_kind_check
    CHECK (invoice_kind IN ('maintenance', 'hosting'));
COMMENT ON COLUMN public.maintenance_invoices.invoice_kind IS
    'maintenance | hosting (242). Lo fija la BD a partir del contrato; decide la serie con invoice_series_for().';

-- PUNTO ÚNICO de las series de facturación recurrente. Hosting = H / HR, PROVISIONAL
-- hasta que lo valide la asesoría (docs/propuestas/pendientes-legales.md): para cambiar
-- la serie basta con redefinir esta función; las facturas ya emitidas no cambian.
CREATE OR REPLACE FUNCTION public.invoice_series_for(p_kind text, p_rectification boolean)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'pg_catalog', 'pg_temp'
AS $$
    SELECT CASE WHEN p_kind = 'hosting' THEN CASE WHEN p_rectification THEN 'HR' ELSE 'H' END
                ELSE CASE WHEN p_rectification THEN 'MR' ELSE 'M' END END;
$$;

CREATE OR REPLACE FUNCTION public.set_maintenance_invoice_kind()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF NEW.invoice_kind IS DISTINCT FROM OLD.invoice_kind THEN
            RAISE EXCEPTION 'El tipo de una factura no se puede cambiar';
        END IF;
        RETURN NEW;
    END IF;
    SELECT mc.contract_kind INTO NEW.invoice_kind
    FROM public.maintenance_contracts mc WHERE mc.id = NEW.maintenance_contract_id;
    NEW.invoice_kind := COALESCE(NEW.invoice_kind, 'maintenance');
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS maintenance_invoices_a0_kind ON public.maintenance_invoices;
CREATE TRIGGER maintenance_invoices_a0_kind
    BEFORE INSERT OR UPDATE OF invoice_kind ON public.maintenance_invoices
    FOR EACH ROW EXECUTE FUNCTION public.set_maintenance_invoice_kind();

-- Numeración (229) con la serie según el tipo. Para mantenimiento el resultado es el
-- mismo que antes (M / MR + año).
CREATE OR REPLACE FUNCTION public.assign_maintenance_invoice_number_and_issuer()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_issuer public.fiscal_issuer_settings;
  v_series text;
  v_date date;
BEGIN
  IF coalesce(NEW.estado, 'borrador') = 'borrador' THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND OLD.estado <> 'borrador' THEN
    RETURN NEW;  -- ya emitida: la protegen los guards existentes
  END IF;
  v_issuer := public.require_fiscal_issuer();
  v_series := public.invoice_series_for(coalesce(NEW.invoice_kind, 'maintenance'), NEW.rectifies_invoice_id IS NOT NULL);
  v_date := coalesce(NEW.fecha_emision, current_date);
  NEW.serie := v_series || extract(year FROM v_date)::int;
  NEW.numero := public.allocate_invoice_number(v_series, v_date);
  NEW.issuer_legal_name := v_issuer.legal_name;
  NEW.issuer_tax_id := v_issuer.tax_id;
  NEW.issuer_address := v_issuer.address;
  NEW.issuer_postal_code := v_issuer.postal_code;
  NEW.issuer_city := v_issuer.city;
  NEW.issuer_province := v_issuer.province;
  NEW.issuer_country := v_issuer.country;
  NEW.fiscal_snapshot_at := now();
  RETURN NEW;
END;
$function$;

-- Calendario del CRM: renovaciones y vencimientos de mantenimiento, sin el hosting
-- (tiene su propio panel). Parche comprobado de la definición desplegada.
DO $$
DECLARE
    v_def text := pg_get_functiondef('public.get_worker_calendar(date,date)'::regprocedure);
    v_mc text := 'FROM public.maintenance_contracts mc';
    v_mi text := 'FROM public.maintenance_invoices mi';
BEGIN
    IF position('contract_kind' IN v_def) > 0 THEN RETURN; END IF;
    IF (length(v_def) - length(replace(v_def, v_mc, ''))) / length(v_mc) <> 1
       OR (length(v_def) - length(replace(v_def, v_mi, ''))) / length(v_mi) <> 1 THEN
        RAISE EXCEPTION '242: get_worker_calendar no tiene la forma esperada';
    END IF;
    v_def := replace(v_def, v_mc, 'FROM (SELECT * FROM public.maintenance_contracts WHERE contract_kind = ''maintenance'') mc');
    v_def := replace(v_def, v_mi, 'FROM (SELECT * FROM public.maintenance_invoices WHERE invoice_kind = ''maintenance'') mi');
    EXECUTE v_def;
END $$;

-- -----------------------------------------------------------------------------
-- 5. IVA del hosting: PUNTO ÚNICO, PROVISIONAL
-- -----------------------------------------------------------------------------
-- Provisional hasta la asesoría (pendientes-legales.md, punto 14): el hosting usa el
-- mismo IVA que el mantenimiento (companies.iva_recomendado_*). No cambia la validación
-- de porcentajes ni toca contratos o facturas existentes. Para cambiarlo, redefinir
-- solo esta función.
CREATE OR REPLACE FUNCTION public.hosting_vat_configuration(p_company_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT jsonb_build_object(
        'iva_aplicado', COALESCE(c.iva_recomendado_aplicado, true),
        'iva_porcentaje', CASE WHEN COALESCE(c.iva_recomendado_aplicado, true) THEN COALESCE(c.iva_recomendado_porcentaje, 21) ELSE 0 END,
        'source', 'company_default',
        'provisional', true)
    FROM public.companies c WHERE c.id = p_company_id;
$$;

-- -----------------------------------------------------------------------------
-- 6. Qué debe pagar cada empresa
-- -----------------------------------------------------------------------------
-- Modalidad incluida por el contrato de mantenimiento que cubre un proyecto.
CREATE OR REPLACE FUNCTION public.maintenance_contract_included_hosting_tier(p_contract_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT COALESCE(NULLIF(mc.plan_snapshot ->> 'included_hosting_tier', ''), mp.included_hosting_tier)
    FROM public.maintenance_contracts mc
    LEFT JOIN public.maintenance_plans mp ON mp.id = mc.plan_id
    WHERE mc.id = p_contract_id;
$$;

-- Requisito de hosting de una empresa. p_project/p_tier simulan un cambio de modalidad
-- (vista previa e impacto económico) sin escribir nada.
CREATE OR REPLACE FUNCTION public.company_hosting_requirement(p_company_id uuid, p_project_id uuid DEFAULT NULL, p_tier text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_projects jsonb;
    v_required text;
    v_plan public.maintenance_plans;
BEGIN
    WITH p AS (
        SELECT pr.id, pr.nombre, pr.estado,
               CASE WHEN pr.id = p_project_id AND p_tier IS NOT NULL THEN p_tier ELSE pr.hosting_tier END AS tier
        FROM public.projects pr
        WHERE pr.company_id = p_company_id AND pr.estado = 'En servicio'
    ), cov AS (
        SELECT DISTINCT ON (mcp.project_id) mcp.project_id, mc.id AS contract_id, mc.nombre_plan, mc.estado
        FROM public.maintenance_contract_projects mcp
        JOIN public.maintenance_contracts mc ON mc.id = mcp.maintenance_contract_id
        WHERE mc.contract_kind = 'maintenance' AND mc.estado IN ('activo', 'pausado')
          AND mcp.project_id IN (SELECT id FROM p)
        ORDER BY mcp.project_id, mc.created_at DESC
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'project_id', p.id, 'nombre', p.nombre, 'tier', p.tier,
               'covered_by_maintenance', cov.contract_id IS NOT NULL,
               'maintenance_contract_id', cov.contract_id, 'maintenance_plan', cov.nombre_plan,
               'included_tier', public.maintenance_contract_included_hosting_tier(cov.contract_id),
               'above_plan', cov.contract_id IS NOT NULL
                   AND public.hosting_tier_rank(p.tier) > public.hosting_tier_rank(public.maintenance_contract_included_hosting_tier(cov.contract_id))
                   AND public.maintenance_contract_included_hosting_tier(cov.contract_id) IS NOT NULL,
               'billable', cov.contract_id IS NULL AND public.hosting_tier_rank(p.tier) > 0)
             ORDER BY p.nombre), '[]'::jsonb),
           (SELECT p2.tier FROM p p2 LEFT JOIN cov c2 ON c2.project_id = p2.id
            WHERE c2.contract_id IS NULL AND public.hosting_tier_rank(p2.tier) > 0
            ORDER BY public.hosting_tier_rank(p2.tier) DESC LIMIT 1)
      INTO v_projects, v_required
    FROM p LEFT JOIN cov ON cov.project_id = p.id;

    v_required := COALESCE(v_required, 'none');
    SELECT * INTO v_plan FROM public.maintenance_plans WHERE plan_kind = 'hosting' AND hosting_tier = v_required;
    RETURN jsonb_build_object(
        'company_id', p_company_id,
        'required_tier', v_required,
        'projects', v_projects,
        'plan_id', v_plan.id, 'plan_code', v_plan.code, 'plan_name', v_plan.nombre,
        'monthly_price', CASE WHEN v_required = 'none' THEN 0 ELSE v_plan.precio END,
        'price_configured', v_required = 'none' OR v_plan.stripe_price_id IS NOT NULL);
END;
$$;

CREATE OR REPLACE FUNCTION public.company_live_hosting_contract(p_company_id uuid)
RETURNS public.maintenance_contracts
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT mc.* FROM public.maintenance_contracts mc
    WHERE mc.company_id = p_company_id AND mc.contract_kind = 'hosting' AND mc.estado IN ('activo', 'pausado')
    ORDER BY mc.created_at DESC LIMIT 1;
$$;

-- -----------------------------------------------------------------------------
-- 7. Cola de solicitudes de cobro
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.hosting_billing_requests (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    company_id uuid NOT NULL REFERENCES public.companies(id) ON DELETE RESTRICT,
    kind text NOT NULL CHECK (kind IN ('activation', 'resync')),
    activation_id uuid REFERENCES public.project_service_activations(id) ON DELETE RESTRICT,
    reason text,
    status text NOT NULL DEFAULT 'queued'
        CHECK (status IN ('pending_setup', 'queued', 'processing', 'done', 'failed', 'cancelled')),
    status_message text,
    idempotency_key text NOT NULL UNIQUE,
    attempts integer NOT NULL DEFAULT 0,
    last_error text,
    locked_at timestamptz,
    result jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    processed_at timestamptz,
    CHECK ((kind = 'activation') = (activation_id IS NOT NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS hosting_billing_requests_activation_uidx
    ON public.hosting_billing_requests (activation_id) WHERE activation_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS hosting_billing_requests_open_resync_uidx
    ON public.hosting_billing_requests (company_id) WHERE kind = 'resync' AND status IN ('pending_setup', 'queued');
CREATE INDEX IF NOT EXISTS hosting_billing_requests_status_idx ON public.hosting_billing_requests (status, created_at);
ALTER TABLE public.hosting_billing_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hosting_billing_requests FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.hosting_billing_requests IS
    'Cola de cobro del hosting (242). activate_project_service no llama a Stripe: deja aquí la solicitud y la procesa hosting-stripe con idempotency_key. pending_setup = falta el precio de Stripe del plan: no se cobra nada.';

CREATE OR REPLACE FUNCTION public.hosting_request_initial_status(p_company_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT CASE WHEN (public.company_hosting_requirement(p_company_id) ->> 'price_configured')::boolean THEN 'queued' ELSE 'pending_setup' END;
$$;

CREATE OR REPLACE FUNCTION public.hosting_pending_setup_message()
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT 'Pendiente de configurar: el plan de hosting todavía no tiene precio en Stripe. No se ha creado ninguna suscripción ni se cobra nada hasta configurarlo.'::text;
$$;

-- Encola una resincronización de la empresa (una abierta como máximo).
CREATE OR REPLACE FUNCTION public.enqueue_hosting_resync(p_company_id uuid, p_reason text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id uuid;
    v_status text;
BEGIN
    IF p_company_id IS NULL THEN RETURN NULL; END IF;
    -- Solo si hay algo que cobrar o un hosting vivo que ajustar.
    IF (public.company_hosting_requirement(p_company_id) ->> 'required_tier') = 'none'
       AND (public.company_live_hosting_contract(p_company_id)).id IS NULL THEN
        RETURN NULL;
    END IF;
    v_status := public.hosting_request_initial_status(p_company_id);
    v_id := gen_random_uuid();
    INSERT INTO public.hosting_billing_requests (id, company_id, kind, reason, status, status_message, idempotency_key)
    VALUES (v_id, p_company_id, 'resync', left(p_reason, 500), v_status,
            CASE WHEN v_status = 'pending_setup' THEN public.hosting_pending_setup_message() END,
            'hosting:resync:' || v_id::text)
    ON CONFLICT (company_id) WHERE kind = 'resync' AND status IN ('pending_setup', 'queued')
    -- Una resincronización abierta en pending_setup pasa a queued en cuanto hay precio.
    DO UPDATE SET status = EXCLUDED.status, status_message = EXCLUDED.status_message,
                  reason = EXCLUDED.reason, updated_at = now()
       WHERE hosting_billing_requests.status = 'pending_setup' AND EXCLUDED.status = 'queued';
    SELECT id INTO v_id FROM public.hosting_billing_requests
    WHERE company_id = p_company_id AND kind = 'resync' AND status IN ('pending_setup', 'queued');
    RETURN v_id;
END;
$$;

-- Activación del servicio → una solicitud por activación (índice único).
CREATE OR REPLACE FUNCTION public.enqueue_hosting_on_activation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_status text;
BEGIN
    IF NEW.hosting_billing_status <> 'pending_setup' THEN RETURN NEW; END IF;
    v_status := public.hosting_request_initial_status(NEW.company_id);
    INSERT INTO public.hosting_billing_requests (company_id, kind, activation_id, reason, status, status_message, idempotency_key)
    VALUES (NEW.company_id, 'activation', NEW.id, 'Activación del servicio', v_status,
            CASE WHEN v_status = 'pending_setup' THEN public.hosting_pending_setup_message() END,
            'hosting:activation:' || NEW.id::text)
    ON CONFLICT DO NOTHING;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS project_service_activations_enqueue_hosting ON public.project_service_activations;
CREATE TRIGGER project_service_activations_enqueue_hosting
    AFTER INSERT ON public.project_service_activations
    FOR EACH ROW EXECUTE FUNCTION public.enqueue_hosting_on_activation();

-- Cambios que alteran lo que paga la empresa.
CREATE OR REPLACE FUNCTION public.enqueue_hosting_on_project_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF (OLD.estado = 'En servicio' OR NEW.estado = 'En servicio')
       AND (NEW.estado IS DISTINCT FROM OLD.estado OR NEW.hosting_tier IS DISTINCT FROM OLD.hosting_tier) THEN
        PERFORM public.enqueue_hosting_resync(NEW.company_id,
            CASE WHEN NEW.estado IS DISTINCT FROM OLD.estado THEN 'Proyecto ' || COALESCE(OLD.estado, '—') || ' → ' || NEW.estado
                 ELSE 'Cambio de modalidad de un proyecto en servicio' END);
    END IF;
    RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS projects_enqueue_hosting ON public.projects;
CREATE TRIGGER projects_enqueue_hosting
    AFTER UPDATE OF estado, hosting_tier ON public.projects
    FOR EACH ROW EXECUTE FUNCTION public.enqueue_hosting_on_project_change();

CREATE OR REPLACE FUNCTION public.enqueue_hosting_on_maintenance_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_company uuid;
BEGIN
    IF TG_TABLE_NAME = 'maintenance_contracts' THEN
        IF NEW.contract_kind <> 'maintenance' THEN RETURN NULL; END IF;
        IF TG_OP = 'UPDATE' AND NEW.estado IS NOT DISTINCT FROM OLD.estado THEN RETURN NULL; END IF;
        v_company := NEW.company_id;
    ELSE
        SELECT mc.company_id INTO v_company FROM public.maintenance_contracts mc
        WHERE mc.id = COALESCE(NEW.maintenance_contract_id, OLD.maintenance_contract_id) AND mc.contract_kind = 'maintenance';
    END IF;
    PERFORM public.enqueue_hosting_resync(v_company, 'Cambio en el mantenimiento de la empresa');
    RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS maintenance_contracts_enqueue_hosting ON public.maintenance_contracts;
CREATE TRIGGER maintenance_contracts_enqueue_hosting
    AFTER INSERT OR UPDATE OF estado ON public.maintenance_contracts
    FOR EACH ROW EXECUTE FUNCTION public.enqueue_hosting_on_maintenance_change();
DROP TRIGGER IF EXISTS maintenance_contract_projects_enqueue_hosting ON public.maintenance_contract_projects;
CREATE TRIGGER maintenance_contract_projects_enqueue_hosting
    AFTER INSERT OR UPDATE OR DELETE ON public.maintenance_contract_projects
    FOR EACH ROW EXECUTE FUNCTION public.enqueue_hosting_on_maintenance_change();

-- -----------------------------------------------------------------------------
-- 8. Cambios de modalidad: impacto económico, fecha efectiva y aviso único
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.hosting_change_impact(p_project_id uuid, p_to_tier text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_before jsonb;
    v_after jsonb;
    v_contract public.maintenance_contracts;
    v_changes boolean;
BEGIN
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id;
    IF NOT FOUND THEN RETURN NULL; END IF;
    v_before := public.company_hosting_requirement(v_project.company_id);
    v_after := public.company_hosting_requirement(v_project.company_id, p_project_id, p_to_tier);
    v_contract := public.company_live_hosting_contract(v_project.company_id);
    v_changes := (v_before ->> 'required_tier') IS DISTINCT FROM (v_after ->> 'required_tier');
    RETURN jsonb_build_object(
        'project_status', v_project.estado,
        'billable', v_project.estado = 'En servicio',
        'changes_fee', v_changes,
        'before_tier', v_before ->> 'required_tier', 'after_tier', v_after ->> 'required_tier',
        'before_monthly_price', (v_before ->> 'monthly_price')::numeric,
        'after_monthly_price', (v_after ->> 'monthly_price')::numeric,
        'monthly_difference', COALESCE((v_after ->> 'monthly_price')::numeric, 0) - COALESCE((v_before ->> 'monthly_price')::numeric, 0),
        'covered_by_maintenance', EXISTS (SELECT 1 FROM jsonb_array_elements(v_after -> 'projects') e
                                          WHERE e ->> 'project_id' = p_project_id::text AND (e ->> 'covered_by_maintenance')::boolean),
        'price_configured', (v_after ->> 'price_configured')::boolean,
        'hosting_contract_id', v_contract.id,
        -- Con un hosting en marcha, el cambio se aplica en la siguiente renovación; las
        -- facturas emitidas no cambian.
        'effective_from', CASE WHEN NOT v_changes OR v_project.estado <> 'En servicio' THEN NULL
                               WHEN v_contract.id IS NOT NULL THEN COALESCE(v_contract.current_period_end, public.madrid_today())
                               ELSE public.madrid_today() END);
END;
$$;

CREATE OR REPLACE FUNCTION public.fill_hosting_tier_change_impact()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_impact jsonb := public.hosting_change_impact(NEW.project_id, NEW.to_tier);
BEGIN
    NEW.economic_impact := COALESCE(NEW.economic_impact, v_impact);
    NEW.effective_from := COALESCE(NEW.effective_from, (v_impact ->> 'effective_from')::date);
    -- Sin efecto en la cuota: no queda nada que aplicar en la facturación.
    IF NOT COALESCE((v_impact ->> 'changes_fee')::boolean, false) OR NOT COALESCE((v_impact ->> 'billable')::boolean, false) THEN
        NEW.billing_applied_at := COALESCE(NEW.billing_applied_at, now());
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS project_hosting_tier_changes_impact ON public.project_hosting_tier_changes;
CREATE TRIGGER project_hosting_tier_changes_impact
    BEFORE INSERT ON public.project_hosting_tier_changes
    FOR EACH ROW EXECUTE FUNCTION public.fill_hosting_tier_change_impact();

CREATE OR REPLACE FUNCTION public.notify_hosting_tier_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_impact jsonb := NEW.economic_impact;
    v_msg text;
BEGIN
    IF NEW.from_tier IS NULL OR NOT COALESCE((v_impact ->> 'billable')::boolean, false) THEN RETURN NULL; END IF;
    v_msg := 'La modalidad de hosting de tu proyecto pasa de ' || public.hosting_tier_label(NEW.from_tier) || ' a '
             || public.hosting_tier_label(NEW.to_tier) || '. ';
    IF COALESCE((v_impact ->> 'changes_fee')::boolean, false) THEN
        v_msg := v_msg || 'Tu cuota mensual de hosting pasará de '
                 || to_char(COALESCE((v_impact ->> 'before_monthly_price')::numeric, 0), 'FM999990D00') || ' € a '
                 || to_char(COALESCE((v_impact ->> 'after_monthly_price')::numeric, 0), 'FM999990D00') || ' € (IVA incluido)'
                 || COALESCE(' a partir del ' || to_char((v_impact ->> 'effective_from')::date, 'DD/MM/YYYY'), '')
                 || '. Las facturas ya emitidas no cambian.';
    ELSE
        v_msg := v_msg || 'Tu cuota mensual de hosting no cambia.';
    END IF;
    UPDATE public.project_hosting_tier_changes SET client_notified_at = now() WHERE id = NEW.id AND client_notified_at IS NULL;
    PERFORM public.notify_project_client_users(NEW.project_id, 'Cambio en tu modalidad de hosting', v_msg,
        jsonb_build_object('kind', 'hosting_tier_change', 'change_id', NEW.id), 'hosting-tier-change:' || NEW.id::text);
    RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS project_hosting_tier_changes_notify ON public.project_hosting_tier_changes;
CREATE TRIGGER project_hosting_tier_changes_notify
    AFTER INSERT ON public.project_hosting_tier_changes
    FOR EACH ROW EXECUTE FUNCTION public.notify_hosting_tier_change();

-- Vista previa para el CRM antes de cambiar la modalidad.
CREATE OR REPLACE FUNCTION public.preview_hosting_tier_change(p_project_id uuid, p_tier text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NOT public.current_worker_has_any_permission(ARRAY['projects.update', 'projects.read', 'quotations.create', 'billing.read']) THEN
        RAISE EXCEPTION 'No tienes permiso para ver el impacto del hosting' USING ERRCODE = '42501';
    END IF;
    IF p_tier NOT IN ('none', 'basic', 'professional', 'advanced') THEN RAISE EXCEPTION 'Modalidad de hosting no válida'; END IF;
    RETURN public.hosting_change_impact(p_project_id, p_tier);
END;
$$;

-- -----------------------------------------------------------------------------
-- 9. Método de pago (opción (a)) y avisos
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.company_hosting_billing (
    company_id uuid PRIMARY KEY REFERENCES public.companies(id) ON DELETE RESTRICT,
    stripe_customer_id text,
    payment_method_id text,
    payment_method_brand text,
    payment_method_last4 text CHECK (payment_method_last4 IS NULL OR payment_method_last4 ~ '^[0-9]{4}$'),
    setup_session_id text UNIQUE,
    saved_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
    saved_at timestamptz,
    last_payment_failed_at timestamptz,
    last_payment_failure_reason text,
    updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.company_hosting_billing ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.company_hosting_billing FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.notify_company_client_users(p_company_id uuid, p_tipo text, p_title text, p_message text,
                                                              p_metadata jsonb, p_dedup_key text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_count integer;
BEGIN
    INSERT INTO public.notifications (user_id, tipo, titulo, mensaje, metadata)
    SELECT DISTINCT pr.id, p_tipo, left(p_title, 200), left(p_message, 2000),
           COALESCE(p_metadata, '{}'::jsonb) || jsonb_build_object('company_id', p_company_id, 'dedup_key', p_dedup_key)
    FROM public.profiles pr
    WHERE pr.status = 'active' AND pr.company_id = p_company_id
      AND NOT EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = pr.id)
    ON CONFLICT (user_id, (metadata ->> 'dedup_key')) WHERE metadata ? 'dedup_key' DO NOTHING;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

-- -----------------------------------------------------------------------------
-- 10. Capacidades por modalidad (decisión 2): configuración vacía y alertas
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.hosting_tier_capacities (
    tier text PRIMARY KEY CHECK (tier IN ('basic', 'professional', 'advanced')),
    max_runs_30d integer CHECK (max_runs_30d IS NULL OR max_runs_30d > 0),
    max_active_automations integer CHECK (max_active_automations IS NULL OR max_active_automations > 0),
    notes text CHECK (notes IS NULL OR char_length(notes) <= 1000),
    updated_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.hosting_tier_capacities (tier) VALUES ('basic'), ('professional'), ('advanced') ON CONFLICT DO NOTHING;
ALTER TABLE public.hosting_tier_capacities ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hosting_tier_capacities FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.hosting_tier_capacities IS
    'Capacidad de cada modalidad (242). Vacía por defecto: la fija Dirección. Las alertas de capacidad solo se activan con 3 meses de datos en automation_runs.';

CREATE OR REPLACE FUNCTION public.set_hosting_tier_capacity(p_tier text, p_max_runs_30d integer, p_max_active_automations integer, p_notes text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_row public.hosting_tier_capacities;
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección configura las capacidades del hosting' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('hosting:capacity:' || auth.uid()::text, 30, 3600);
    UPDATE public.hosting_tier_capacities
       SET max_runs_30d = p_max_runs_30d, max_active_automations = p_max_active_automations,
           notes = NULLIF(btrim(COALESCE(p_notes, '')), ''), updated_by = public.current_worker_id(), updated_at = now()
     WHERE tier = p_tier RETURNING * INTO v_row;
    IF NOT FOUND THEN RAISE EXCEPTION 'Modalidad de hosting no válida'; END IF;
    INSERT INTO public.activity_log (user_id, action, resource_type, description, metadata)
    VALUES (auth.uid(), 'hosting.capacity_updated', 'hosting_tier_capacity', 'Capacidad de hosting actualizada', to_jsonb(v_row));
    RETURN to_jsonb(v_row);
END;
$$;

-- Uso de una empresa (últimos 30 días) y desde cuándo hay datos.
CREATE OR REPLACE FUNCTION public.company_hosting_usage(p_company_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT jsonb_build_object(
        'runs_30d', (SELECT count(*) FROM public.automation_runs r WHERE r.company_id = p_company_id AND r.inicio >= now() - interval '30 days'),
        'active_automations', (SELECT count(*) FROM public.automations a WHERE a.company_id = p_company_id AND a.estado = 'activo'),
        'data_since', (SELECT min(r.inicio) FROM public.automation_runs r WHERE r.company_id = p_company_id),
        'measurement_ready', COALESCE((SELECT min(r.inicio) <= now() - interval '3 months' FROM public.automation_runs r WHERE r.company_id = p_company_id), false));
$$;

-- -----------------------------------------------------------------------------
-- 11. Funciones de servicio para hosting-stripe (solo service_role)
-- -----------------------------------------------------------------------------
-- Toma solicitudes en cola (una por empresa a la vez). Las que llevan más de 10 min
-- en processing se consideran abandonadas y se pueden reintentar con la misma clave.
CREATE OR REPLACE FUNCTION public.hosting_claim_billing_requests(p_limit integer DEFAULT 10)
RETURNS SETOF public.hosting_billing_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN QUERY
    WITH candidates AS (
        SELECT DISTINCT ON (r.company_id) r.id
        FROM public.hosting_billing_requests r
        WHERE (r.status = 'queued' OR (r.status = 'processing' AND r.locked_at < now() - interval '10 minutes'))
          AND r.attempts < 5
          AND NOT EXISTS (SELECT 1 FROM public.hosting_billing_requests o
                          WHERE o.company_id = r.company_id AND o.id <> r.id
                            AND o.status = 'processing' AND o.locked_at >= now() - interval '10 minutes')
        ORDER BY r.company_id, r.created_at
        LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 10), 50))
    ), locked AS (
        SELECT r.id FROM public.hosting_billing_requests r JOIN candidates c ON c.id = r.id
        FOR UPDATE OF r SKIP LOCKED
    )
    UPDATE public.hosting_billing_requests r
       SET status = 'processing', locked_at = now(), attempts = r.attempts + 1, updated_at = now()
      FROM locked WHERE r.id = locked.id
    RETURNING r.*;
END;
$$;

-- Qué hay que hacer en Stripe para una solicitud.
CREATE OR REPLACE FUNCTION public.hosting_billing_plan(p_request_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_req public.hosting_billing_requests;
    v_need jsonb;
    v_contract public.maintenance_contracts;
    v_plan public.maintenance_plans;
    v_billing public.company_hosting_billing;
    v_company public.companies;
    v_current_tier text;
    v_action text;
    v_user uuid;
BEGIN
    SELECT * INTO v_req FROM public.hosting_billing_requests WHERE id = p_request_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud de hosting no encontrada'; END IF;
    SELECT * INTO v_company FROM public.companies WHERE id = v_req.company_id;
    v_need := public.company_hosting_requirement(v_req.company_id);
    v_contract := public.company_live_hosting_contract(v_req.company_id);
    SELECT * INTO v_plan FROM public.maintenance_plans WHERE id = (v_need ->> 'plan_id')::uuid;
    SELECT * INTO v_billing FROM public.company_hosting_billing WHERE company_id = v_req.company_id;
    SELECT mp.hosting_tier INTO v_current_tier FROM public.maintenance_plans mp
    WHERE mp.id = COALESCE(v_contract.pending_plan_id, v_contract.plan_id);

    v_action := CASE
        WHEN v_need ->> 'required_tier' = 'none' AND v_contract.id IS NULL THEN 'none'
        WHEN v_need ->> 'required_tier' = 'none' THEN CASE WHEN v_contract.cancel_at_period_end THEN 'none' ELSE 'cancel_at_period_end' END
        WHEN NOT (v_need ->> 'price_configured')::boolean THEN 'pending_setup'
        WHEN v_contract.id IS NULL THEN 'create'
        WHEN v_current_tier IS DISTINCT FROM v_need ->> 'required_tier' THEN 'change_price'
        WHEN v_contract.cancel_at_period_end THEN 'resume'
        ELSE 'none' END;

    -- Titular del contrato: el propietario de un proyecto cobrado (maintenance_contracts.user_id es obligatorio).
    SELECT p.user_id INTO v_user FROM public.projects p
    WHERE p.company_id = v_req.company_id AND p.estado = 'En servicio' AND p.user_id IS NOT NULL
    ORDER BY p.created_at LIMIT 1;

    RETURN jsonb_build_object(
        'request_id', v_req.id, 'company_id', v_req.company_id, 'idempotency_key', v_req.idempotency_key,
        'action', v_action,
        'requirement', v_need,
        'plan', CASE WHEN v_plan.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id', v_plan.id, 'code', v_plan.code, 'nombre', v_plan.nombre, 'precio', v_plan.precio,
            'stripe_price_id', v_plan.stripe_price_id, 'hosting_tier', v_plan.hosting_tier) END,
        'contract', CASE WHEN v_contract.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id', v_contract.id, 'stripe_subscription_id', v_contract.stripe_subscription_id,
            'stripe_subscription_item_id', v_contract.stripe_subscription_item_id,
            'current_period_end', v_contract.current_period_end, 'cancel_at_period_end', v_contract.cancel_at_period_end,
            'tier', v_current_tier) END,
        'customer', jsonb_build_object(
            'stripe_customer_id', COALESCE(v_billing.stripe_customer_id, v_company.stripe_customer_id),
            'payment_method_id', v_billing.payment_method_id),
        -- Con método guardado: cobro automático; sin él, factura a 15 días (opción (b)).
        -- Clave de idempotencia del alta en Stripe: la misma para cualquier solicitud hasta
        -- que se registre el contrato (un reintento o una segunda solicitud no duplican).
        'create_idempotency_key', 'hosting:' || v_req.company_id::text || ':create:'
            || (SELECT count(*) FROM public.maintenance_contracts mc WHERE mc.company_id = v_req.company_id AND mc.contract_kind = 'hosting'),
        'collection_method', CASE WHEN v_billing.payment_method_id IS NOT NULL THEN 'charge_automatically' ELSE 'send_invoice' END,
        'days_until_due', 15,
        'vat', public.hosting_vat_configuration(v_req.company_id),
        'user_id', v_user);
END;
$$;

-- Registra (idempotente por stripe_subscription_id) la suscripción creada o cambiada.
CREATE OR REPLACE FUNCTION public.hosting_record_subscription(p_request_id uuid, p_subscription jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_req public.hosting_billing_requests;
    v_plan_info jsonb;
    v_plan public.maintenance_plans;
    v_vat jsonb;
    v_contract public.maintenance_contracts;
    v_sub_id text := p_subscription ->> 'id';
    v_change_effective date := NULLIF(p_subscription ->> 'change_effective_at', '')::date;
BEGIN
    IF v_sub_id IS NULL OR v_sub_id !~ '^sub_[A-Za-z0-9]+$' THEN RAISE EXCEPTION 'Suscripción no válida'; END IF;
    SELECT * INTO v_req FROM public.hosting_billing_requests WHERE id = p_request_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud de hosting no encontrada'; END IF;
    v_plan_info := public.hosting_billing_plan(p_request_id);
    SELECT * INTO v_plan FROM public.maintenance_plans WHERE id = COALESCE((p_subscription ->> 'plan_id')::uuid, (v_plan_info -> 'plan' ->> 'id')::uuid);
    IF v_plan.id IS NULL OR v_plan.plan_kind <> 'hosting' THEN RAISE EXCEPTION 'Plan de hosting no válido'; END IF;
    v_vat := public.hosting_vat_configuration(v_req.company_id);
    PERFORM set_config('modira.hosting_billing', 'on', true);

    SELECT * INTO v_contract FROM public.maintenance_contracts WHERE stripe_subscription_id = v_sub_id;
    IF NOT FOUND THEN
        INSERT INTO public.maintenance_contracts (
            user_id, company_id, contract_kind, plan_id, nombre_plan, descripcion, precio, moneda, periodicidad, estado,
            fecha_inicio, contracted_at, stripe_customer_id, stripe_subscription_id, stripe_subscription_item_id, stripe_price_id,
            current_period_start, current_period_end, renewal_day, iva_aplicado, iva_porcentaje, iva_source, iva_configured_at,
            plan_snapshot)
        VALUES (
            COALESCE((p_subscription ->> 'user_id')::uuid, (v_plan_info ->> 'user_id')::uuid), v_req.company_id, 'hosting',
            v_plan.id, v_plan.nombre, v_plan.descripcion, v_plan.precio, v_plan.moneda, 'mensual', 'activo',
            COALESCE((p_subscription ->> 'period_start')::date, public.madrid_today()), now(),
            p_subscription ->> 'customer_id', v_sub_id, p_subscription ->> 'item_id', p_subscription ->> 'price_id',
            (p_subscription ->> 'period_start')::date, (p_subscription ->> 'period_end')::date,
            extract(day FROM COALESCE((p_subscription ->> 'period_start')::date, public.madrid_today()))::int,
            (v_vat ->> 'iva_aplicado')::boolean, (v_vat ->> 'iva_porcentaje')::numeric, 'company_default', now(),
            jsonb_build_object('code', v_plan.code, 'nombre', v_plan.nombre, 'hosting_tier', v_plan.hosting_tier,
                               'precio_catalogo', v_plan.precio, 'moneda', v_plan.moneda, 'periodicidad', 'mensual',
                               'collection_method', p_subscription ->> 'collection_method',
                               'iva_provisional', true, 'captured_at', now()))
        RETURNING * INTO v_contract;
        -- Alta: los cambios de modalidad pendientes quedan aplicados con esta suscripción.
        UPDATE public.project_hosting_tier_changes ch SET billing_applied_at = now()
        FROM public.projects p
        WHERE p.id = ch.project_id AND p.company_id = v_req.company_id AND ch.billing_applied_at IS NULL;
    ELSIF v_contract.plan_id IS DISTINCT FROM v_plan.id THEN
        -- Cambio de modalidad: Stripe cobra el nuevo precio desde la siguiente renovación
        -- (sin prorrateo); el contrato lo aplica al llegar esa fecha (hosting_sync_subscription).
        UPDATE public.maintenance_contracts
           SET pending_plan_id = v_plan.id,
               pending_change_effective_at = COALESCE(v_change_effective, current_period_end),
               stripe_price_id = COALESCE(p_subscription ->> 'price_id', stripe_price_id),
               cancel_at_period_end = false, cancel_requested_at = NULL, cancel_effective_at = NULL,
               updated_at = now()
         WHERE id = v_contract.id RETURNING * INTO v_contract;
    ELSE
        UPDATE public.maintenance_contracts
           SET pending_plan_id = NULL, pending_change_effective_at = NULL,
               cancel_at_period_end = COALESCE((p_subscription ->> 'cancel_at_period_end')::boolean, cancel_at_period_end),
               updated_at = now()
         WHERE id = v_contract.id RETURNING * INTO v_contract;
    END IF;
    PERFORM public.hosting_sync_contract_projects(v_contract.id);
    PERFORM set_config('modira.hosting_billing', '', true);
    RETURN v_contract.id;
END;
$$;

-- Proyectos cobrados por el contrato = proyectos En servicio no cubiertos por mantenimiento.
CREATE OR REPLACE FUNCTION public.hosting_sync_contract_projects(p_contract_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_mc public.maintenance_contracts;
    v_need jsonb;
BEGIN
    SELECT * INTO v_mc FROM public.maintenance_contracts WHERE id = p_contract_id AND contract_kind = 'hosting';
    IF NOT FOUND THEN RETURN; END IF;
    IF v_mc.estado NOT IN ('activo', 'pausado') THEN
        UPDATE public.hosting_contract_projects SET removed_at = now() WHERE hosting_contract_id = v_mc.id AND removed_at IS NULL;
        RETURN;
    END IF;
    v_need := public.company_hosting_requirement(v_mc.company_id);
    UPDATE public.hosting_contract_projects h SET removed_at = now()
    WHERE h.hosting_contract_id = v_mc.id AND h.removed_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_need -> 'projects') e
                      WHERE (e ->> 'project_id')::uuid = h.project_id AND (e ->> 'billable')::boolean AND e ->> 'tier' = h.hosting_tier);
    INSERT INTO public.hosting_contract_projects (hosting_contract_id, project_id, company_id, hosting_tier)
    SELECT v_mc.id, (e ->> 'project_id')::uuid, v_mc.company_id, e ->> 'tier'
    FROM jsonb_array_elements(v_need -> 'projects') e
    WHERE (e ->> 'billable')::boolean
      AND NOT EXISTS (SELECT 1 FROM public.hosting_contract_projects h
                      WHERE h.project_id = (e ->> 'project_id')::uuid AND h.removed_at IS NULL);
END;
$$;

-- Webhook: periodos, cancelación y aplicación del cambio de modalidad en la renovación.
CREATE OR REPLACE FUNCTION public.hosting_sync_subscription(p_subscription jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_mc public.maintenance_contracts;
    v_status text := p_subscription ->> 'status';
    v_start date := (p_subscription ->> 'period_start')::date;
    v_end date := (p_subscription ->> 'period_end')::date;
    v_plan public.maintenance_plans;
    v_estado text;
BEGIN
    SELECT * INTO v_mc FROM public.maintenance_contracts
    WHERE stripe_subscription_id = p_subscription ->> 'id' AND contract_kind = 'hosting' FOR UPDATE;
    IF NOT FOUND THEN RETURN NULL; END IF;
    PERFORM set_config('modira.hosting_billing', 'on', true);
    -- Un impago nunca pausa el hosting: past_due/unpaid siguen como activo (solo avisos).
    v_estado := CASE WHEN v_status IN ('canceled', 'incomplete_expired') THEN 'cancelado' ELSE 'activo' END;
    IF v_mc.pending_plan_id IS NOT NULL AND v_start IS NOT NULL AND v_mc.pending_change_effective_at IS NOT NULL
       AND v_start >= v_mc.pending_change_effective_at THEN
        SELECT * INTO v_plan FROM public.maintenance_plans WHERE id = v_mc.pending_plan_id;
        UPDATE public.maintenance_contracts
           SET plan_id = v_plan.id, nombre_plan = v_plan.nombre, descripcion = v_plan.descripcion, precio = v_plan.precio,
               pending_plan_id = NULL, pending_change_effective_at = NULL,
               plan_snapshot = plan_snapshot || jsonb_build_object('code', v_plan.code, 'nombre', v_plan.nombre,
                   'hosting_tier', v_plan.hosting_tier, 'precio_catalogo', v_plan.precio, 'captured_at', now())
         WHERE id = v_mc.id;
        UPDATE public.project_hosting_tier_changes ch SET billing_applied_at = now()
        FROM public.projects p
        WHERE p.id = ch.project_id AND p.company_id = v_mc.company_id AND ch.billing_applied_at IS NULL
          AND ch.effective_from <= v_start;
    END IF;
    UPDATE public.maintenance_contracts
       SET estado = v_estado,
           current_period_start = COALESCE(v_start, current_period_start),
           current_period_end = COALESCE(v_end, current_period_end),
           cancel_at_period_end = COALESCE((p_subscription ->> 'cancel_at_period_end')::boolean, cancel_at_period_end),
           cancel_effective_at = CASE WHEN COALESCE((p_subscription ->> 'cancel_at_period_end')::boolean, false)
                                      THEN COALESCE((p_subscription ->> 'cancel_at')::date, v_end) ELSE NULL END,
           fecha_fin = CASE WHEN v_estado = 'cancelado' THEN COALESCE((p_subscription ->> 'ended_at')::date, public.madrid_today()) ELSE fecha_fin END,
           updated_at = now()
     WHERE id = v_mc.id;
    PERFORM public.hosting_sync_contract_projects(v_mc.id);
    PERFORM set_config('modira.hosting_billing', '', true);
    RETURN v_mc.id;
END;
$$;

CREATE OR REPLACE FUNCTION public.hosting_complete_request(p_request_id uuid, p_status text, p_message text DEFAULT NULL, p_result jsonb DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_req public.hosting_billing_requests;
BEGIN
    IF p_status NOT IN ('done', 'failed', 'pending_setup', 'queued') THEN RAISE EXCEPTION 'Estado no válido'; END IF;
    UPDATE public.hosting_billing_requests
       SET status = p_status, status_message = left(p_message, 1000), result = COALESCE(p_result, result),
           last_error = CASE WHEN p_status = 'failed' THEN left(p_message, 4000) ELSE last_error END,
           locked_at = NULL, processed_at = CASE WHEN p_status IN ('done', 'failed') THEN now() ELSE processed_at END,
           updated_at = now()
     WHERE id = p_request_id RETURNING * INTO v_req;
    IF FOUND AND p_status = 'failed' AND v_req.attempts >= 5 THEN
        PERFORM public.notify_direction_workers('system', 'Cobro de hosting fallido',
            'No se ha podido sincronizar el hosting de una empresa tras 5 intentos. Revísalo en el panel de hosting.',
            jsonb_build_object('kind', 'hosting_request_failed', 'request_id', v_req.id, 'company_id', v_req.company_id));
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.hosting_save_payment_method(p_company_id uuid, p_user_id uuid, p_customer_id text,
    p_payment_method_id text, p_brand text, p_last4 text, p_session_id text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF p_customer_id !~ '^cus_[A-Za-z0-9]+$' OR p_payment_method_id !~ '^pm_[A-Za-z0-9]+$' THEN
        RAISE EXCEPTION 'Datos de Stripe no válidos';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.profiles pr WHERE pr.id = p_user_id AND pr.company_id = p_company_id) THEN
        RAISE EXCEPTION 'El usuario no pertenece a la empresa';
    END IF;
    INSERT INTO public.company_hosting_billing (company_id, stripe_customer_id, payment_method_id, payment_method_brand,
                                                payment_method_last4, setup_session_id, saved_by, saved_at, updated_at)
    VALUES (p_company_id, p_customer_id, p_payment_method_id, left(p_brand, 40), p_last4, p_session_id, p_user_id, now(), now())
    ON CONFLICT (company_id) DO UPDATE
       SET stripe_customer_id = EXCLUDED.stripe_customer_id, payment_method_id = EXCLUDED.payment_method_id,
           payment_method_brand = EXCLUDED.payment_method_brand, payment_method_last4 = EXCLUDED.payment_method_last4,
           setup_session_id = EXCLUDED.setup_session_id, saved_by = EXCLUDED.saved_by, saved_at = now(), updated_at = now()
     WHERE company_hosting_billing.setup_session_id IS DISTINCT FROM EXCLUDED.setup_session_id;
    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, description, metadata)
    SELECT p_user_id, p_company_id, 'hosting.payment_method_saved', 'company', 'Método de pago guardado para el hosting',
           jsonb_build_object('brand', left(p_brand, 40), 'last4', p_last4)
    WHERE NOT EXISTS (SELECT 1 FROM public.activity_log a WHERE a.action = 'hosting.payment_method_saved'
                      AND a.company_id = p_company_id AND a.created_at > now() - interval '1 minute');
END;
$$;

-- Impago: avisos al cliente y alerta a Dirección. Nunca se pausa ninguna automatización
-- ni la suscripción (a diferencia del mantenimiento).
CREATE OR REPLACE FUNCTION public.hosting_register_payment_failure(p_subscription_id text, p_stripe_invoice_id text, p_reason text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_mc public.maintenance_contracts;
BEGIN
    SELECT * INTO v_mc FROM public.maintenance_contracts
    WHERE stripe_subscription_id = p_subscription_id AND contract_kind = 'hosting' FOR UPDATE;
    IF NOT FOUND THEN RETURN NULL; END IF;
    -- Idempotente por factura de Stripe: un reintento del webhook no cuenta dos veces.
    IF EXISTS (SELECT 1 FROM public.activity_log a WHERE a.action = 'hosting.payment_failed'
               AND a.resource_id = v_mc.id AND a.metadata ->> 'stripe_invoice_id' = p_stripe_invoice_id) THEN
        RETURN v_mc.billing_failure_count;
    END IF;
    UPDATE public.maintenance_contracts
       SET billing_failure_count = billing_failure_count + 1, last_payment_failed_at = now(), updated_at = now()
     WHERE id = v_mc.id RETURNING * INTO v_mc;
    INSERT INTO public.company_hosting_billing (company_id, last_payment_failed_at, last_payment_failure_reason)
    VALUES (v_mc.company_id, now(), left(p_reason, 500))
    ON CONFLICT (company_id) DO UPDATE SET last_payment_failed_at = now(), last_payment_failure_reason = left(p_reason, 500), updated_at = now();
    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
    VALUES (NULL, v_mc.company_id, 'hosting.payment_failed', 'maintenance_contract', v_mc.id, 'Cobro del hosting fallido',
            jsonb_build_object('stripe_invoice_id', p_stripe_invoice_id, 'failure_count', v_mc.billing_failure_count));
    PERFORM public.notify_company_client_users(v_mc.company_id, 'invoice', 'No hemos podido cobrar tu hosting',
        'El cobro de la cuota de hosting no se ha completado. Tus automatizaciones siguen funcionando: revisa tu método de pago o paga la factura pendiente desde Facturación.',
        jsonb_build_object('kind', 'hosting_payment_failed', 'contract_id', v_mc.id), 'hosting-payment-failed:' || p_stripe_invoice_id);
    PERFORM public.notify_direction_workers('invoice', 'Impago de hosting',
        'Una empresa tiene un cobro de hosting fallido (' || v_mc.billing_failure_count || ' seguido/s). No se ha pausado nada.',
        jsonb_build_object('kind', 'hosting_payment_failed', 'contract_id', v_mc.id, 'company_id', v_mc.company_id,
                           'failure_count', v_mc.billing_failure_count));
    RETURN v_mc.billing_failure_count;
END;
$$;

CREATE OR REPLACE FUNCTION public.hosting_register_payment_success(p_subscription_id text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    UPDATE public.maintenance_contracts
       SET billing_failure_count = 0, last_payment_failed_at = NULL, updated_at = now()
     WHERE stripe_subscription_id = p_subscription_id AND contract_kind = 'hosting' AND billing_failure_count > 0;
END;
$$;

-- -----------------------------------------------------------------------------
-- 12. Solicitudes de baja del servicio (el cliente siempre puede pedirla)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.service_cancellation_requests (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    company_id uuid NOT NULL REFERENCES public.companies(id) ON DELETE RESTRICT,
    project_id uuid NOT NULL REFERENCES public.projects(id) ON DELETE RESTRICT,
    requested_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
    reason text NOT NULL CHECK (char_length(reason) BETWEEN 10 AND 2000),
    status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'withdrawn', 'approved', 'rejected')),
    resolution text CHECK (resolution IS NULL OR char_length(resolution) <= 2000),
    resolved_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    resolved_at timestamptz,
    effective_on date,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS service_cancellation_requests_pending_uidx
    ON public.service_cancellation_requests (project_id) WHERE status = 'pending';
ALTER TABLE public.service_cancellation_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.service_cancellation_requests FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.request_service_cancellation(p_project_id uuid, p_reason text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_company uuid := public.current_user_company_id();
    v_project public.projects;
    v_reason text := btrim(COALESCE(p_reason, ''));
    v_id uuid;
BEGIN
    IF auth.uid() IS NULL OR v_company IS NULL OR public.current_worker_id() IS NOT NULL THEN
        RAISE EXCEPTION 'Solo el cliente puede solicitar la baja' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('service:cancel:' || auth.uid()::text, 10, 3600);
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id AND company_id = v_company;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;
    IF v_project.estado <> 'En servicio' THEN
        RAISE EXCEPTION 'Solo se puede pedir la baja de un proyecto en servicio';
    END IF;
    IF char_length(v_reason) < 10 THEN RAISE EXCEPTION 'Cuéntanos el motivo (mínimo 10 caracteres)'; END IF;
    IF char_length(v_reason) > 2000 THEN RAISE EXCEPTION 'El motivo no puede superar 2000 caracteres'; END IF;
    IF EXISTS (SELECT 1 FROM public.service_cancellation_requests WHERE project_id = p_project_id AND status = 'pending') THEN
        RAISE EXCEPTION 'Ya hay una solicitud de baja pendiente para este proyecto';
    END IF;
    INSERT INTO public.service_cancellation_requests (company_id, project_id, requested_by, reason)
    VALUES (v_company, p_project_id, auth.uid(), v_reason) RETURNING id INTO v_id;
    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
    VALUES (auth.uid(), v_company, 'service.cancellation_requested', 'project', p_project_id, 'Solicitud de baja del servicio',
            jsonb_build_object('request_id', v_id));
    PERFORM public.notify_direction_workers('system', 'Solicitud de baja del servicio',
        'Un cliente ha pedido la baja del servicio de «' || COALESCE(v_project.nombre, 'un proyecto') || '».',
        jsonb_build_object('kind', 'service_cancellation_requested', 'request_id', v_id, 'project_id', p_project_id));
    RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.withdraw_service_cancellation(p_request_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.enforce_security_rate_limit('service:cancel:' || COALESCE(auth.uid()::text, 'anon'), 10, 3600);
    UPDATE public.service_cancellation_requests SET status = 'withdrawn', updated_at = now()
    WHERE id = p_request_id AND status = 'pending' AND company_id = public.current_user_company_id();
    IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud no encontrada o ya resuelta'; END IF;
END;
$$;

-- Dirección resuelve. Aprobar = el proyecto pasa a «Sin hosting» (queda en el historial
-- de modalidades) y la cuota se ajusta o se cancela al final del periodo pagado.
CREATE OR REPLACE FUNCTION public.resolve_service_cancellation(p_request_id uuid, p_approve boolean, p_resolution text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_req public.service_cancellation_requests;
    v_project public.projects;
    v_resolution text := NULLIF(btrim(COALESCE(p_resolution, '')), '');
    v_contract public.maintenance_contracts;
    v_reason text;
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección resuelve las bajas del servicio' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('service:cancel:resolve:' || auth.uid()::text, 30, 3600);
    IF v_resolution IS NULL OR char_length(v_resolution) < 10 THEN
        RAISE EXCEPTION 'Explica la resolución (mínimo 10 caracteres)';
    END IF;
    SELECT * INTO v_req FROM public.service_cancellation_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND OR v_req.status <> 'pending' THEN RAISE EXCEPTION 'Solicitud no encontrada o ya resuelta'; END IF;
    SELECT * INTO v_project FROM public.projects WHERE id = v_req.project_id FOR UPDATE;
    v_contract := public.company_live_hosting_contract(v_req.company_id);
    IF p_approve AND v_project.hosting_tier IS DISTINCT FROM 'none' THEN
        v_reason := 'Baja del servicio solicitada por el cliente: ' || left(v_resolution, 400);
        INSERT INTO public.project_hosting_tier_changes (project_id, from_tier, to_tier, reason, changed_by, project_status_at_change, source)
        VALUES (v_project.id, v_project.hosting_tier, 'none', v_reason, public.current_worker_id(), v_project.estado, 'direction');
        PERFORM public.project_set_transition('hosting_tier', v_reason);
        UPDATE public.projects SET hosting_tier = 'none', hosting_tier_set_at = now(), hosting_tier_set_by = public.current_worker_id()
        WHERE id = v_project.id;
        PERFORM public.project_set_transition(NULL);
    END IF;
    UPDATE public.service_cancellation_requests
       SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END, resolution = v_resolution,
           resolved_by = public.current_worker_id(), resolved_at = now(), updated_at = now(),
           effective_on = CASE WHEN p_approve THEN COALESCE(v_contract.current_period_end, public.madrid_today()) END
     WHERE id = v_req.id RETURNING * INTO v_req;
    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
    VALUES (auth.uid(), v_req.company_id, 'service.cancellation_resolved', 'project', v_req.project_id,
            CASE WHEN p_approve THEN 'Baja del servicio aprobada' ELSE 'Baja del servicio rechazada' END,
            jsonb_build_object('request_id', v_req.id, 'approved', p_approve, 'effective_on', v_req.effective_on));
    PERFORM public.notify_project_client_users(v_req.project_id,
        CASE WHEN p_approve THEN 'Baja del servicio aceptada' ELSE 'Solicitud de baja revisada' END,
        CASE WHEN p_approve THEN 'Hemos tramitado la baja del servicio de tu proyecto'
                 || COALESCE('. Dejarás de pagar el hosting a partir del ' || to_char(v_req.effective_on, 'DD/MM/YYYY'), '')
                 || '. ' || v_resolution
             ELSE v_resolution END,
        jsonb_build_object('kind', 'service_cancellation_resolved', 'request_id', v_req.id),
        'service-cancellation:' || v_req.id::text);
    RETURN to_jsonb(v_req);
END;
$$;

-- -----------------------------------------------------------------------------
-- 13. Lecturas: cliente, ficha de empresa y panel de Dirección
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.hosting_company_snapshot(p_company_id uuid, p_internal boolean)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_need jsonb := public.company_hosting_requirement(p_company_id);
    v_contract public.maintenance_contracts := public.company_live_hosting_contract(p_company_id);
    v_billing public.company_hosting_billing;
    v_pending_plan text;
    v_status text;
    v_request public.hosting_billing_requests;
    v_warnings jsonb := '[]'::jsonb;
BEGIN
    SELECT * INTO v_billing FROM public.company_hosting_billing WHERE company_id = p_company_id;
    SELECT nombre INTO v_pending_plan FROM public.maintenance_plans WHERE id = v_contract.pending_plan_id;
    SELECT * INTO v_request FROM public.hosting_billing_requests
    WHERE company_id = p_company_id ORDER BY created_at DESC LIMIT 1;

    v_status := CASE
        WHEN v_contract.id IS NOT NULL AND v_contract.cancel_at_period_end THEN 'cancel_scheduled'
        WHEN v_contract.id IS NOT NULL THEN 'active'
        WHEN v_need ->> 'required_tier' <> 'none' THEN 'pending_setup'
        WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_need -> 'projects') e WHERE (e ->> 'covered_by_maintenance')::boolean)
            THEN 'included_in_maintenance'
        ELSE 'none' END;

    -- Proyectos En servicio sin hosting activo (ni mantenimiento): aviso con su acción.
    IF v_status = 'pending_setup' THEN
        v_warnings := v_warnings || jsonb_build_array(jsonb_build_object(
            'code', 'pending_setup',
            'message', CASE WHEN v_billing.payment_method_id IS NULL
                THEN 'Tienes proyectos en servicio sin la cuota de hosting en marcha. Guarda tu método de pago para que podamos activarla; mientras tanto no se te cobra nada.'
                ELSE 'Tienes proyectos en servicio con la cuota de hosting pendiente de activar. No se te cobra nada hasta entonces.' END,
            'action', CASE WHEN v_billing.payment_method_id IS NULL THEN 'save_payment_method' END));
    END IF;
    IF COALESCE(v_contract.billing_failure_count, 0) > 0 THEN
        v_warnings := v_warnings || jsonb_build_array(jsonb_build_object(
            'code', 'payment_failed',
            'message', 'No hemos podido cobrar la última cuota de hosting. Tus automatizaciones siguen funcionando; revisa tu método de pago o paga la factura pendiente.',
            'action', 'update_payment_method'));
    END IF;

    RETURN jsonb_build_object(
        'company_id', p_company_id,
        'status', v_status,
        'required_tier', v_need ->> 'required_tier',
        'required_tier_label', public.hosting_tier_label(v_need ->> 'required_tier'),
        'monthly_price', (v_need ->> 'monthly_price')::numeric,
        'vat_included', true,
        'contract', CASE WHEN v_contract.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id', v_contract.id, 'plan', v_contract.nombre_plan, 'price', v_contract.precio, 'estado', v_contract.estado,
            'started_on', v_contract.fecha_inicio, 'next_renewal', v_contract.current_period_end,
            'cancel_at_period_end', v_contract.cancel_at_period_end, 'cancel_effective_at', v_contract.cancel_effective_at,
            'pending_plan', v_pending_plan, 'pending_change_effective_at', v_contract.pending_change_effective_at,
            'billing_failure_count', v_contract.billing_failure_count) END,
        'projects', (SELECT COALESCE(jsonb_agg(e || jsonb_build_object('tier_label', public.hosting_tier_label(e ->> 'tier'))), '[]'::jsonb)
                     FROM jsonb_array_elements(v_need -> 'projects') e),
        'scheduled_changes', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                                  'project_id', ch.project_id, 'project', p.nombre,
                                  'from_tier_label', public.hosting_tier_label(ch.from_tier),
                                  'to_tier_label', public.hosting_tier_label(ch.to_tier),
                                  'effective_from', ch.effective_from,
                                  'monthly_difference', (ch.economic_impact ->> 'monthly_difference')::numeric) ORDER BY ch.changed_at), '[]'::jsonb)
                              FROM public.project_hosting_tier_changes ch JOIN public.projects p ON p.id = ch.project_id
                              WHERE p.company_id = p_company_id AND ch.billing_applied_at IS NULL),
        'payment_method', jsonb_build_object('saved', v_billing.payment_method_id IS NOT NULL,
                                             'brand', v_billing.payment_method_brand, 'last4', v_billing.payment_method_last4),
        'warnings', v_warnings,
        'cancellation_requests', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                                      'id', r.id, 'project_id', r.project_id, 'project', p.nombre, 'status', r.status,
                                      'reason', r.reason, 'resolution', r.resolution, 'effective_on', r.effective_on,
                                      'created_at', r.created_at) ORDER BY r.created_at DESC), '[]'::jsonb)
                                  FROM public.service_cancellation_requests r JOIN public.projects p ON p.id = r.project_id
                                  WHERE r.company_id = p_company_id AND (r.status = 'pending' OR r.updated_at > now() - interval '60 days')),
        'request', CASE WHEN NOT p_internal OR v_request.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id', v_request.id, 'status', v_request.status, 'message', v_request.status_message, 'attempts', v_request.attempts,
            'last_error', v_request.last_error, 'created_at', v_request.created_at, 'processed_at', v_request.processed_at) END,
        'usage', CASE WHEN p_internal THEN public.company_hosting_usage(p_company_id) END);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_client_hosting()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_company uuid := public.current_user_company_id();
BEGIN
    IF auth.uid() IS NULL OR v_company IS NULL THEN RETURN NULL; END IF;
    RETURN public.hosting_company_snapshot(v_company, false);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_company_hosting(p_company_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NOT (public.current_worker_is_direction()
            OR public.current_worker_has_any_permission(ARRAY['billing.read', 'maintenance.read', 'companies.read', 'projects.read'])) THEN
        RAISE EXCEPTION 'No tienes permiso para ver el hosting de la empresa' USING ERRCODE = '42501';
    END IF;
    RETURN public.hosting_company_snapshot(p_company_id, true);
END;
$$;

-- Panel de Dirección: cola, alertas (impagos, capacidad, modalidad por encima del plan),
-- bajas pendientes y capacidades.
CREATE OR REPLACE FUNCTION public.get_hosting_overview()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_alerts jsonb := '[]'::jsonb;
    r record;
    v_need jsonb;
    v_usage jsonb;
    v_cap public.hosting_tier_capacities;
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección ve el panel de hosting' USING ERRCODE = '42501';
    END IF;
    FOR r IN
        SELECT DISTINCT c.id, COALESCE(c.company_name, c.legal_name) AS name
        FROM public.companies c
        WHERE EXISTS (SELECT 1 FROM public.projects p WHERE p.company_id = c.id AND p.estado = 'En servicio')
           OR EXISTS (SELECT 1 FROM public.maintenance_contracts mc WHERE mc.company_id = c.id AND mc.contract_kind = 'hosting')
    LOOP
        v_need := public.company_hosting_requirement(r.id);
        -- Modalidad por encima de la incluida en el mantenimiento: mejorar el plan.
        v_alerts := v_alerts || COALESCE((SELECT jsonb_agg(jsonb_build_object(
            'code', 'above_plan', 'company_id', r.id, 'company', r.name, 'project_id', e ->> 'project_id', 'project', e ->> 'nombre',
            'message', 'El proyecto usa ' || public.hosting_tier_label(e ->> 'tier') || ' y su plan de mantenimiento ('
                       || COALESCE(e ->> 'maintenance_plan', '—') || ') incluye ' || public.hosting_tier_label(e ->> 'included_tier')
                       || '. Propón mejorar el plan; no se cobra suplemento.'))
            FROM jsonb_array_elements(v_need -> 'projects') e WHERE (e ->> 'above_plan')::boolean), '[]'::jsonb);
        -- Capacidad: solo con 3 meses de datos y capacidad configurada.
        v_usage := public.company_hosting_usage(r.id);
        SELECT * INTO v_cap FROM public.hosting_tier_capacities WHERE tier = v_need ->> 'required_tier';
        IF FOUND AND (v_usage ->> 'measurement_ready')::boolean
           AND ((v_cap.max_runs_30d IS NOT NULL AND (v_usage ->> 'runs_30d')::int > v_cap.max_runs_30d)
                OR (v_cap.max_active_automations IS NOT NULL AND (v_usage ->> 'active_automations')::int > v_cap.max_active_automations)) THEN
            v_alerts := v_alerts || jsonb_build_array(jsonb_build_object(
                'code', 'capacity', 'company_id', r.id, 'company', r.name, 'usage', v_usage,
                'message', 'El uso supera la capacidad de la modalidad ' || public.hosting_tier_label(v_need ->> 'required_tier') || '.'));
        END IF;
    END LOOP;
    -- Impagos.
    v_alerts := v_alerts || COALESCE((SELECT jsonb_agg(jsonb_build_object(
        'code', 'payment_failed', 'company_id', mc.company_id, 'company', COALESCE(c.company_name, c.legal_name), 'contract_id', mc.id,
        'failure_count', mc.billing_failure_count, 'last_failed_at', mc.last_payment_failed_at,
        'message', 'Cobro de hosting fallido (' || mc.billing_failure_count || '). No se ha pausado nada.'))
        FROM public.maintenance_contracts mc JOIN public.companies c ON c.id = mc.company_id
        WHERE mc.contract_kind = 'hosting' AND mc.billing_failure_count > 0 AND mc.estado IN ('activo', 'pausado')), '[]'::jsonb);

    RETURN jsonb_build_object(
        'alerts', v_alerts,
        'queue', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                      'id', q.id, 'company_id', q.company_id, 'company', COALESCE(c.company_name, c.legal_name), 'kind', q.kind, 'status', q.status,
                      'message', q.status_message, 'reason', q.reason, 'attempts', q.attempts, 'last_error', q.last_error,
                      'created_at', q.created_at) ORDER BY q.created_at DESC), '[]'::jsonb)
                  FROM public.hosting_billing_requests q JOIN public.companies c ON c.id = q.company_id
                  WHERE q.status IN ('pending_setup', 'queued', 'processing', 'failed')),
        'cancellation_requests', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                      'id', s.id, 'company_id', s.company_id, 'company', COALESCE(c.company_name, c.legal_name), 'project_id', s.project_id,
                      'project', p.nombre, 'reason', s.reason, 'created_at', s.created_at) ORDER BY s.created_at), '[]'::jsonb)
                  FROM public.service_cancellation_requests s
                  JOIN public.companies c ON c.id = s.company_id JOIN public.projects p ON p.id = s.project_id
                  WHERE s.status = 'pending'),
        'capacities', (SELECT jsonb_agg(to_jsonb(t) ORDER BY public.hosting_tier_rank(t.tier)) FROM public.hosting_tier_capacities t),
        'plans', (SELECT jsonb_agg(jsonb_build_object('code', mp.code, 'nombre', mp.nombre, 'precio', mp.precio,
                      'hosting_tier', mp.hosting_tier, 'price_configured', mp.stripe_price_id IS NOT NULL) ORDER BY mp.precio)
                  FROM public.maintenance_plans mp WHERE mp.plan_kind = 'hosting'),
        'hosting_contracts', (SELECT count(*) FROM public.maintenance_contracts mc
                              WHERE mc.contract_kind = 'hosting' AND mc.estado IN ('activo', 'pausado')));
END;
$$;

-- Reencolar una solicitud fallida o pendiente (Dirección).
CREATE OR REPLACE FUNCTION public.retry_hosting_billing_request(p_request_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_req public.hosting_billing_requests;
    v_status text;
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección reintenta el cobro del hosting' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('hosting:retry:' || auth.uid()::text, 30, 3600);
    SELECT * INTO v_req FROM public.hosting_billing_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND OR v_req.status NOT IN ('failed', 'pending_setup') THEN RAISE EXCEPTION 'La solicitud no se puede reintentar'; END IF;
    v_status := public.hosting_request_initial_status(v_req.company_id);
    UPDATE public.hosting_billing_requests
       SET status = v_status, attempts = 0, last_error = NULL, locked_at = NULL, updated_at = now(),
           status_message = CASE WHEN v_status = 'pending_setup' THEN public.hosting_pending_setup_message() END
     WHERE id = v_req.id;
    RETURN v_status;
END;
$$;

-- -----------------------------------------------------------------------------
-- 14. Permisos
-- -----------------------------------------------------------------------------
DO $$
DECLARE f text;
BEGIN
    -- Internas y de triggers: nadie las ejecuta directamente.
    FOREACH f IN ARRAY ARRAY[
        'guard_maintenance_contract_kind()', 'reject_hosting_contract_in_maintenance_table()',
        'validate_hosting_contract_project()', 'set_maintenance_invoice_kind()',
        'enqueue_hosting_on_activation()', 'enqueue_hosting_on_project_change()', 'enqueue_hosting_on_maintenance_change()',
        'fill_hosting_tier_change_impact()', 'notify_hosting_tier_change()',
        'enqueue_hosting_resync(uuid,text)', 'hosting_request_initial_status(uuid)',
        'company_hosting_requirement(uuid,uuid,text)', 'company_live_hosting_contract(uuid)',
        'maintenance_contract_included_hosting_tier(uuid)', 'hosting_change_impact(uuid,text)',
        'notify_company_client_users(uuid,text,text,text,jsonb,text)', 'company_hosting_usage(uuid)',
        'hosting_company_snapshot(uuid,boolean)', 'hosting_vat_configuration(uuid)'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
    END LOOP;
    -- Solo la Edge Function hosting-stripe (service_role).
    FOREACH f IN ARRAY ARRAY[
        'hosting_claim_billing_requests(integer)', 'hosting_billing_plan(uuid)', 'hosting_record_subscription(uuid,jsonb)',
        'hosting_sync_contract_projects(uuid)', 'hosting_sync_subscription(jsonb)',
        'hosting_complete_request(uuid,text,text,jsonb)',
        'hosting_save_payment_method(uuid,uuid,text,text,text,text,text)',
        'hosting_register_payment_failure(text,text,text)', 'hosting_register_payment_success(text)'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
    END LOOP;
    -- RPC de la app (comprueban permisos dentro).
    FOREACH f IN ARRAY ARRAY[
        'preview_hosting_tier_change(uuid,text)', 'set_hosting_tier_capacity(text,integer,integer,text)',
        'request_service_cancellation(uuid,text)', 'withdraw_service_cancellation(uuid)',
        'resolve_service_cancellation(uuid,boolean,text)', 'get_client_hosting()', 'get_company_hosting(uuid)',
        'get_hosting_overview()', 'retry_hosting_billing_request(uuid)'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
    END LOOP;
END $$;

COMMIT;
