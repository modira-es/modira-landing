-- ============================================================================
-- 229 · Facturación: emisor configurable, numeración correlativa por series y
--       fotografía fiscal inmutable en la emisión
-- ============================================================================
-- Problemas que corrige (auditoría 2026-12-04, P0-2):
--  * Las facturas de proyecto tenían número aleatorio (MODIRA-26-XXXXXX).
--  * Las RPC y la Edge Function rellenaban issuer_* con los datos de la
--    empresa CLIENTE y el PDF imprimía «MODIRA / 999999 / A DETERMINAR».
--  * El mantenimiento usaba una secuencia global (huecos en rollback, sin año).
--
-- Diseño:
--  * fiscal_issuer_settings: datos fiscales de Modira. Vacía hasta que
--    Dirección los introduzca (set_fiscal_issuer_settings). Mientras esté
--    incompleta NO se puede emitir ninguna factura: no se inventa nada.
--  * invoice_number_series: contador por serie y año, bloqueado con
--    FOR UPDATE dentro de la transacción de emisión. Sin huecos (si la
--    transacción falla, el contador vuelve atrás) ni duplicados (índices
--    únicos). Series: F (proyecto), FR (rectificativa de proyecto),
--    M (mantenimiento), MR (rectificativa de mantenimiento).
--  * Proyecto: el borrador lleva un número provisional BORRADOR-xxxx.
--    prepare_invoice_issuance (solo service_role, la llama la Edge Function
--    tras autorizar al trabajador) asigna el número definitivo, fija la
--    fecha de emisión y copia emisor y destinatario a la propia factura.
--    El PDF se genera SOLO con esos campos. La transición a emitida exige
--    esa fotografía; después, los guards existentes la hacen inmutable.
--  * Mantenimiento: al insertar una factura emitida (webhook de Stripe o
--    rectificativa) un trigger asigna serie/número y copia el emisor. El
--    destinatario ya lo fijaba guard_maintenance_invoice_fiscal_data.
--  * Un borrador con número definitivo no se puede borrar (crearía un hueco).
--  * Las facturas históricas (de prueba) no se tocan.
-- ============================================================================

-- 1. Datos fiscales del emisor ------------------------------------------------
CREATE TABLE IF NOT EXISTS public.fiscal_issuer_settings (
  id           boolean PRIMARY KEY DEFAULT TRUE CHECK (id),
  legal_name   text,
  tax_id       text,
  address      text,
  postal_code  text,
  city         text,
  province     text,
  country      text NOT NULL DEFAULT 'ES',
  email        text,
  updated_at   timestamptz NOT NULL DEFAULT now(),
  updated_by   uuid
);
INSERT INTO public.fiscal_issuer_settings (id) VALUES (TRUE) ON CONFLICT (id) DO NOTHING;
ALTER TABLE public.fiscal_issuer_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.fiscal_issuer_settings FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.fiscal_issuer_settings TO authenticated;
DROP POLICY IF EXISTS fiscal_issuer_settings_worker_select ON public.fiscal_issuer_settings;
CREATE POLICY fiscal_issuer_settings_worker_select ON public.fiscal_issuer_settings
  FOR SELECT TO authenticated
  USING (public.current_worker_has_any_permission(ARRAY['invoices.read','billing.read','finance.read']));

CREATE OR REPLACE FUNCTION public.fiscal_issuer_missing_fields()
RETURNS text[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
  SELECT array_remove(ARRAY[
    CASE WHEN nullif(btrim(s.legal_name), '') IS NULL THEN 'razón social' END,
    CASE WHEN nullif(btrim(s.tax_id), '') IS NULL THEN 'NIF' END,
    CASE WHEN nullif(btrim(s.address), '') IS NULL THEN 'domicilio fiscal' END,
    CASE WHEN nullif(btrim(s.postal_code), '') IS NULL THEN 'código postal' END,
    CASE WHEN nullif(btrim(s.city), '') IS NULL THEN 'localidad' END,
    CASE WHEN nullif(btrim(s.country), '') IS NULL THEN 'país' END
  ], NULL)
  FROM public.fiscal_issuer_settings s WHERE s.id;
$$;
REVOKE ALL ON FUNCTION public.fiscal_issuer_missing_fields() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fiscal_issuer_missing_fields() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.require_fiscal_issuer()
RETURNS public.fiscal_issuer_settings
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE
  v public.fiscal_issuer_settings;
  v_missing text[] := public.fiscal_issuer_missing_fields();
BEGIN
  IF v_missing IS NULL OR cardinality(v_missing) > 0 THEN
    RAISE EXCEPTION 'No se puede emitir la factura: faltan los datos fiscales de Modira como emisor (%). Dirección debe completarlos antes de emitir.',
      array_to_string(coalesce(v_missing, ARRAY['todos']), ', ')
      USING ERRCODE = 'P0001';
  END IF;
  SELECT * INTO v FROM public.fiscal_issuer_settings WHERE id;
  RETURN v;
END;
$$;
REVOKE ALL ON FUNCTION public.require_fiscal_issuer() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.set_fiscal_issuer_settings(
  p_legal_name text, p_tax_id text, p_address text, p_postal_code text,
  p_city text, p_province text, p_country text DEFAULT 'ES', p_email text DEFAULT NULL)
RETURNS public.fiscal_issuer_settings
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE
  v public.fiscal_issuer_settings;
  v_tax text := upper(regexp_replace(coalesce(p_tax_id, ''), '[\s.-]', '', 'g'));
BEGIN
  -- Desde el SQL editor (sin auth.uid()) o por Dirección con MFA.
  IF auth.uid() IS NOT NULL AND NOT public.current_worker_is_direction() THEN
    RAISE EXCEPTION 'Solo Dirección puede cambiar los datos fiscales del emisor.' USING ERRCODE = '42501';
  END IF;
  IF nullif(btrim(p_legal_name), '') IS NULL OR v_tax = '' OR nullif(btrim(p_address), '') IS NULL
     OR nullif(btrim(p_postal_code), '') IS NULL OR nullif(btrim(p_city), '') IS NULL THEN
    RAISE EXCEPTION 'Razón social, NIF, domicilio, código postal y localidad son obligatorios.';
  END IF;
  IF v_tax !~ '^([0-9]{8}[A-Z]|[XYZ][0-9]{7}[A-Z]|[ABCDEFGHJNPQRSUVW][0-9]{7}[0-9A-J]|[A-Z]{2}[0-9A-Z]{2,13})$' THEN
    RAISE EXCEPTION 'El NIF no tiene un formato válido.';
  END IF;
  IF v_tax ~ '^(0+|9+)[A-Z]?$' THEN
    RAISE EXCEPTION 'El NIF indicado parece un valor de prueba.';
  END IF;
  UPDATE public.fiscal_issuer_settings
     SET legal_name = btrim(p_legal_name), tax_id = v_tax, address = btrim(p_address),
         postal_code = btrim(p_postal_code), city = btrim(p_city),
         province = nullif(btrim(p_province), ''),
         country = upper(coalesce(nullif(btrim(p_country), ''), 'ES')),
         email = nullif(btrim(p_email), ''), updated_at = now(), updated_by = auth.uid()
   WHERE id
  RETURNING * INTO v;
  INSERT INTO public.activity_log (user_id, action, resource_type, description, metadata)
  VALUES (auth.uid(), 'fiscal_issuer_updated', 'fiscal_issuer_settings',
          'Datos fiscales del emisor actualizados',
          jsonb_build_object('tax_id', v.tax_id, 'legal_name', v.legal_name));
  RETURN v;
END;
$$;
REVOKE ALL ON FUNCTION public.set_fiscal_issuer_settings(text,text,text,text,text,text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_fiscal_issuer_settings(text,text,text,text,text,text,text,text) TO authenticated, service_role;

-- 2. Series y contador ----------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.invoice_number_series (
  series       text NOT NULL CHECK (series IN ('F','FR','M','MR')),
  fiscal_year  integer NOT NULL CHECK (fiscal_year BETWEEN 2000 AND 2999),
  last_number  bigint NOT NULL DEFAULT 0 CHECK (last_number >= 0),
  updated_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (series, fiscal_year)
);
ALTER TABLE public.invoice_number_series ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.invoice_number_series FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.allocate_invoice_number(p_series text, p_date date)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE
  v_year integer := extract(year FROM coalesce(p_date, current_date))::integer;
  v_next bigint;
BEGIN
  INSERT INTO public.invoice_number_series (series, fiscal_year) VALUES (p_series, v_year)
  ON CONFLICT (series, fiscal_year) DO NOTHING;
  -- El UPDATE bloquea la fila hasta el final de la transacción: dos emisiones
  -- simultáneas se serializan y nunca obtienen el mismo número.
  UPDATE public.invoice_number_series
     SET last_number = last_number + 1, updated_at = now()
   WHERE series = p_series AND fiscal_year = v_year
  RETURNING last_number INTO v_next;
  RETURN v_next;
END;
$$;
REVOKE ALL ON FUNCTION public.allocate_invoice_number(text, date) FROM PUBLIC, anon, authenticated;

-- 3. Facturas de proyecto ------------------------------------------------------------
ALTER TABLE public.invoices ADD COLUMN IF NOT EXISTS invoice_series text;
ALTER TABLE public.invoices ADD COLUMN IF NOT EXISTS fiscal_snapshot_at timestamptz;

-- Número provisional para borradores.
CREATE OR REPLACE FUNCTION public.generate_invoice_number()
RETURNS text
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
  SELECT 'BORRADOR-' || upper(replace(gen_random_uuid()::text, '-', ''));
$$;

CREATE OR REPLACE FUNCTION public.invoice_number_is_provisional(p_numero text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$ SELECT p_numero IS NULL OR p_numero ~ '^(BORRADOR-|MODIRA-)'; $$;

-- El guard existente prohibía cualquier cambio de número. Se permite solo
-- en la preparación de la emisión de un borrador con número provisional.
DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.guard_invoice_draft_and_issued_changes()'::regprocedure);
  v_new text;
BEGIN
  v_new := replace(v_def,
    'IF NEW.numero_factura IS DISTINCT FROM OLD.numero_factura THEN',
    'IF NEW.numero_factura IS DISTINCT FROM OLD.numero_factura AND NOT (COALESCE(current_setting(''modira.invoice_prepare'', true), '''') = ''on'' AND OLD.estado = ''borrador'' AND OLD.document_path IS NULL AND public.invoice_number_is_provisional(OLD.numero_factura)) THEN');
  IF v_new = v_def THEN
    RAISE EXCEPTION 'No se encontró la comprobación de número en guard_invoice_draft_and_issued_changes';
  END IF;
  EXECUTE v_new;
END
$patch$;

-- Mientras sea borrador, cualquier cambio de contenido invalida la fotografía;
-- la emisión exige número definitivo y fotografía completa.
CREATE OR REPLACE FUNCTION public.guard_invoice_fiscal_issuance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE
  v_prepare boolean := coalesce(current_setting('modira.invoice_prepare', true), '') = 'on';
  -- Las RPC de borradores pasan por un estado transitorio 'pendiente' sin
  -- documento dentro de la misma transacción (migración 168).
  v_draft_flow boolean := coalesce(current_setting('modira.invoice_create_draft', true), '') = 'on'
                       OR coalesce(current_setting('modira.invoice_save_draft', true), '') = 'on';
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NOT public.invoice_number_is_provisional(NEW.numero_factura) THEN
      NEW.numero_factura := public.generate_invoice_number();
    END IF;
    NEW.fiscal_snapshot_at := NULL;
    NEW.invoice_series := NULL;
    RETURN NEW;  -- invoices_zz_require_issued_snapshot lo revisa al confirmar
  END IF;

  IF v_prepare THEN
    RETURN NEW;  -- prepare_invoice_issuance controla número y fotografía
  END IF;

  -- Edición de borrador (incluido el estado transitorio): la fotografía
  -- deja de valer y el número no cambia.
  IF NEW.document_path IS NULL AND NEW.document_sha256 IS NULL
     AND (OLD.estado = 'borrador' OR v_draft_flow)
     AND (NEW.estado = 'borrador' OR v_draft_flow) THEN
    NEW.fiscal_snapshot_at := NULL;
    NEW.numero_factura := OLD.numero_factura;
    NEW.invoice_series := OLD.invoice_series;
    RETURN NEW;
  END IF;

  -- Emisión: solo con número definitivo y fotografía completa.
  IF OLD.estado = 'borrador' AND NEW.estado <> 'borrador' THEN
    IF NEW.fiscal_snapshot_at IS NULL OR public.invoice_number_is_provisional(NEW.numero_factura)
       OR nullif(btrim(NEW.issuer_legal_name), '') IS NULL OR nullif(btrim(NEW.issuer_tax_id), '') IS NULL
       OR nullif(btrim(NEW.issuer_address), '') IS NULL
       OR nullif(btrim(NEW.customer_legal_name), '') IS NULL OR nullif(btrim(NEW.customer_tax_id), '') IS NULL
       OR nullif(btrim(NEW.customer_address), '') IS NULL THEN
      RAISE EXCEPTION 'La factura no puede emitirse sin número definitivo y sin la fotografía fiscal completa de emisor y destinatario.' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  IF OLD.estado <> 'borrador' AND (
       NEW.invoice_series IS DISTINCT FROM OLD.invoice_series
       OR NEW.fiscal_snapshot_at IS DISTINCT FROM OLD.fiscal_snapshot_at) THEN
    RAISE EXCEPTION 'La serie y la fotografía fiscal de una factura emitida son inmutables.' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS invoices_aa_fiscal_issuance ON public.invoices;
CREATE TRIGGER invoices_aa_fiscal_issuance
  BEFORE INSERT OR UPDATE ON public.invoices
  FOR EACH ROW EXECUTE FUNCTION public.guard_invoice_fiscal_issuance();

-- Al confirmar la transacción, una factura nueva solo puede quedar como
-- borrador: no existe ningún camino para crearla ya emitida.
CREATE OR REPLACE FUNCTION public.require_new_invoice_is_draft()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE
  v_estado text;
  v_snapshot timestamptz;
BEGIN
  SELECT estado, fiscal_snapshot_at INTO v_estado, v_snapshot FROM public.invoices WHERE id = NEW.id;
  IF FOUND AND v_estado <> 'borrador' AND v_snapshot IS NULL THEN
    RAISE EXCEPTION 'Las facturas se crean como borrador y se emiten mediante el procedimiento de emisión.' USING ERRCODE = '42501';
  END IF;
  RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS invoices_zz_require_issued_snapshot ON public.invoices;
CREATE CONSTRAINT TRIGGER invoices_zz_require_issued_snapshot
  AFTER INSERT ON public.invoices
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION public.require_new_invoice_is_draft();

CREATE OR REPLACE FUNCTION public.prevent_numbered_invoice_draft_delete()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
BEGIN
  IF NOT public.invoice_number_is_provisional(OLD.numero_factura) AND OLD.invoice_series IS NOT NULL THEN
    RAISE EXCEPTION 'Este borrador ya tiene número de factura definitivo; no puede borrarse sin dejar un hueco en la serie. Emítelo y, si procede, rectifícalo.';
  END IF;
  RETURN OLD;
END;
$$;
DROP TRIGGER IF EXISTS invoices_aa_no_numbered_delete ON public.invoices;
CREATE TRIGGER invoices_aa_no_numbered_delete
  BEFORE DELETE ON public.invoices
  FOR EACH ROW EXECUTE FUNCTION public.prevent_numbered_invoice_draft_delete();

-- Prepara la emisión: número definitivo + fotografía fiscal. Idempotente.
CREATE OR REPLACE FUNCTION public.prepare_invoice_issuance(p_invoice_id uuid)
RETURNS public.invoices
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE
  v_inv public.invoices;
  v_orig public.invoices;
  v_company public.companies;
  v_issuer public.fiscal_issuer_settings;
  v_series text;
  v_date date := current_date;
  v_number bigint;
BEGIN
  SELECT * INTO v_inv FROM public.invoices WHERE id = p_invoice_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Factura no encontrada'; END IF;
  IF v_inv.estado <> 'borrador' OR v_inv.document_path IS NOT NULL OR v_inv.document_sha256 IS NOT NULL THEN
    RETURN v_inv;  -- ya emitida: no se toca
  END IF;

  v_issuer := public.require_fiscal_issuer();

  IF v_inv.company_id IS NULL THEN RAISE EXCEPTION 'La factura no tiene empresa destinataria.'; END IF;
  SELECT * INTO v_company FROM public.companies WHERE id = v_inv.company_id;

  IF v_inv.rectifies_invoice_id IS NOT NULL THEN
    SELECT * INTO v_orig FROM public.invoices WHERE id = v_inv.rectifies_invoice_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'No existe la factura que se rectifica.'; END IF;
  END IF;

  PERFORM set_config('modira.invoice_prepare', 'on', true);

  IF public.invoice_number_is_provisional(v_inv.numero_factura) THEN
    v_series := CASE WHEN v_inv.rectifies_invoice_id IS NOT NULL THEN 'FR' ELSE 'F' END;
    v_number := public.allocate_invoice_number(v_series, v_date);
    v_inv.numero_factura := v_series || extract(year FROM v_date)::int || '-' || lpad(v_number::text, 6, '0');
    v_inv.invoice_series := v_series;
  END IF;
  v_inv.fecha_emision := now();

  IF v_inv.fecha_vencimiento IS NULL OR v_inv.fecha_vencimiento < v_inv.fecha_emision THEN
    v_inv.fecha_vencimiento := v_inv.fecha_emision + interval '30 days';
  END IF;

  -- Destinatario: datos de la rectificada o de la empresa en este momento.
  IF v_inv.rectifies_invoice_id IS NOT NULL
     AND coalesce(v_inv.rectification_customer_data_source, 'original_invoice') = 'original_invoice' THEN
    v_inv.customer_legal_name := v_orig.customer_legal_name;
    v_inv.customer_tax_id := v_orig.customer_tax_id;
    v_inv.customer_address := v_orig.customer_address;
    v_inv.customer_postal_code := v_orig.customer_postal_code;
    v_inv.customer_city := v_orig.customer_city;
    v_inv.customer_province := v_orig.customer_province;
    v_inv.customer_country := v_orig.customer_country;
  ELSE
    v_inv.customer_legal_name := coalesce(nullif(btrim(v_company.legal_name), ''), nullif(btrim(v_company.company_name), ''));
    v_inv.customer_tax_id := nullif(btrim(v_company.cif_vat), '');
    v_inv.customer_address := nullif(btrim(v_company.address), '');
    v_inv.customer_postal_code := nullif(btrim(v_company.postal_code), '');
    v_inv.customer_city := nullif(btrim(v_company.city), '');
    v_inv.customer_province := nullif(btrim(v_company.province), '');
    v_inv.customer_country := upper(coalesce(nullif(btrim(v_company.country), ''), 'ES'));
  END IF;
  IF v_inv.customer_legal_name IS NULL OR v_inv.customer_tax_id IS NULL OR v_inv.customer_address IS NULL
     OR v_inv.customer_postal_code IS NULL OR v_inv.customer_city IS NULL THEN
    RAISE EXCEPTION 'No se puede emitir: faltan datos fiscales del cliente (razón social, NIF, domicilio, código postal o localidad). Complétalos en la ficha de la empresa.';
  END IF;

  UPDATE public.invoices SET
    numero_factura = v_inv.numero_factura,
    invoice_series = v_inv.invoice_series,
    fecha_emision = v_inv.fecha_emision,
    fecha_vencimiento = v_inv.fecha_vencimiento,
    issuer_legal_name = v_issuer.legal_name,
    issuer_tax_id = v_issuer.tax_id,
    issuer_address = v_issuer.address,
    issuer_postal_code = v_issuer.postal_code,
    issuer_city = v_issuer.city,
    issuer_province = v_issuer.province,
    issuer_country = v_issuer.country,
    customer_legal_name = v_inv.customer_legal_name,
    customer_tax_id = v_inv.customer_tax_id,
    customer_address = v_inv.customer_address,
    customer_postal_code = v_inv.customer_postal_code,
    customer_city = v_inv.customer_city,
    customer_province = v_inv.customer_province,
    customer_country = v_inv.customer_country,
    fiscal_snapshot_at = now()
  WHERE id = p_invoice_id
  RETURNING * INTO v_inv;

  PERFORM set_config('modira.invoice_prepare', 'off', true);
  RETURN v_inv;
END;
$$;
REVOKE ALL ON FUNCTION public.prepare_invoice_issuance(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.prepare_invoice_issuance(uuid) TO service_role;

-- La creación directa como emitida queda reservada al flujo de borradores.
REVOKE EXECUTE ON FUNCTION public.create_invoice_by_worker(uuid, uuid, timestamptz, timestamptz, text, numeric, numeric, uuid) FROM authenticated;

-- 4. Facturas de mantenimiento --------------------------------------------------
ALTER TABLE public.maintenance_invoices ADD COLUMN IF NOT EXISTS fiscal_snapshot_at timestamptz;

CREATE OR REPLACE FUNCTION public.assign_maintenance_invoice_number_and_issuer()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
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
  v_series := CASE WHEN NEW.rectifies_invoice_id IS NOT NULL THEN 'MR' ELSE 'M' END;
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
$$;
DROP TRIGGER IF EXISTS maintenance_invoices_aa_number_and_issuer ON public.maintenance_invoices;
CREATE TRIGGER maintenance_invoices_aa_number_and_issuer
  BEFORE INSERT OR UPDATE OF estado ON public.maintenance_invoices
  FOR EACH ROW EXECUTE FUNCTION public.assign_maintenance_invoice_number_and_issuer();

-- fiscal_snapshot_at también inmutable una vez emitida.
CREATE OR REPLACE FUNCTION public.protect_maintenance_invoice_snapshot_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
BEGIN
  IF OLD.estado <> 'borrador' AND NEW.fiscal_snapshot_at IS DISTINCT FROM OLD.fiscal_snapshot_at THEN
    RAISE EXCEPTION 'La fotografía fiscal de una factura emitida es inmutable.';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS maintenance_invoices_protect_snapshot_at ON public.maintenance_invoices;
CREATE TRIGGER maintenance_invoices_protect_snapshot_at
  BEFORE UPDATE ON public.maintenance_invoices
  FOR EACH ROW EXECUTE FUNCTION public.protect_maintenance_invoice_snapshot_at();
