-- 262 · Empresas sustituidas tras un cambio de empresa (F2 + D2, 2026-12-10)
--
-- Al aprobar un cambio de empresa (resolve_company_change_request), el perfil del solicitante
-- pasa a la empresa destino (existente o nueva) y la de origen se quedaba tal cual: el CRM lo
-- deducía («sin usuarios y origen de un cambio aprobado») y podía haber dos empresas vigentes
-- con el mismo CIF/NIF.
--
-- Decisión: la empresa antigua se conserva (sus facturas, presupuestos y documentos siguen a su
-- nombre) y queda marcada como sustituida (superseded_by, superseded_at, superseded_request_id)
-- al aprobar el cambio, siempre que no le queden usuarios. Si le quedan (otra persona de la misma
-- empresa sigue en ella), sigue siendo su empresa y no se marca.
--
-- No puede haber dos empresas vigentes (activas y no sustituidas) con el mismo CIF/NIF
-- normalizado: índice único parcial y, delante, un trigger con un mensaje claro. La solicitud del
-- portal también se rechaza con un mensaje claro si el NIF ya es de otra empresa vigente.
--
-- Contratos, hosting, proyectos y facturas NO se mueven aquí: lo que mueve la aprobación (el
-- perfil y, si el cliente lo pidió, sus proyectos sin facturas) no cambia.
-- Reversión: docs/qa/arreglos-funcionales/reversion-262.sql

BEGIN;

ALTER TABLE public.companies
    ADD COLUMN IF NOT EXISTS superseded_by uuid REFERENCES public.companies(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS superseded_at timestamptz,
    ADD COLUMN IF NOT EXISTS superseded_request_id uuid REFERENCES public.company_change_requests(id) ON DELETE SET NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'companies_superseded_consistent') THEN
        ALTER TABLE public.companies ADD CONSTRAINT companies_superseded_consistent
            CHECK ((superseded_at IS NULL) = (superseded_by IS NULL) AND (superseded_by IS NULL OR superseded_by <> id));
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_companies_superseded_by ON public.companies (superseded_by) WHERE superseded_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_companies_superseded_request ON public.companies (superseded_request_id) WHERE superseded_request_id IS NOT NULL;

COMMENT ON COLUMN public.companies.superseded_by IS 'Empresa vigente que sustituye a esta tras un cambio de empresa aprobado (262).';
COMMENT ON COLUMN public.companies.superseded_at IS 'Cuándo quedó sustituida. NULL = no sustituida.';

-- CIF/NIF normalizado: mayúsculas, sin espacios, guiones ni puntos.
CREATE OR REPLACE FUNCTION public.normalize_tax_id(p_value text)
RETURNS text
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path TO 'pg_catalog'
AS $$ SELECT NULLIF(upper(regexp_replace(COALESCE(p_value, ''), '[^A-Za-z0-9]', '', 'g')), '') $$;

-- Empresas de origen de cambios ya aprobados que se quedaron sin usuarios (datos anteriores).
UPDATE public.companies c SET
    superseded_by = r.requested_company_id,
    superseded_at = COALESCE(r.reviewed_at, r.updated_at, now()),
    superseded_request_id = r.id
FROM (
    SELECT DISTINCT ON (ccr.current_company_id) ccr.*
    FROM public.company_change_requests ccr
    WHERE ccr.status = 'approved' AND ccr.current_company_id IS NOT NULL
      AND ccr.requested_company_id IS NOT NULL AND ccr.requested_company_id <> ccr.current_company_id
    ORDER BY ccr.current_company_id, ccr.reviewed_at DESC NULLS LAST
) r
WHERE c.id = r.current_company_id AND c.superseded_at IS NULL
  AND NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.company_id = c.id);

-- Si aun así quedan dos vigentes con el mismo NIF, se para: hay que decidir a mano.
DO $$
DECLARE
    v_dups integer;
BEGIN
    SELECT count(*) INTO v_dups FROM (
        SELECT public.normalize_tax_id(cif_vat) FROM public.companies
        WHERE is_active AND superseded_at IS NULL AND public.normalize_tax_id(cif_vat) IS NOT NULL
        GROUP BY 1 HAVING count(*) > 1) d;
    IF v_dups > 0 THEN
        RAISE EXCEPTION '262: hay % NIF/CIF repetidos entre empresas vigentes; resuélvelos antes de aplicar la migración', v_dups;
    END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS companies_current_tax_id_unique
    ON public.companies (public.normalize_tax_id(cif_vat))
    WHERE is_active AND superseded_at IS NULL AND public.normalize_tax_id(cif_vat) IS NOT NULL;

-- Mensaje claro antes de que salte el índice.
CREATE OR REPLACE FUNCTION public.companies_guard_unique_tax_id()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_other record;
BEGIN
    IF NOT NEW.is_active OR NEW.superseded_at IS NOT NULL OR public.normalize_tax_id(NEW.cif_vat) IS NULL THEN
        RETURN NEW;
    END IF;
    SELECT c.id, c.company_name INTO v_other FROM public.companies c
    WHERE c.id <> NEW.id AND c.is_active AND c.superseded_at IS NULL
      AND public.normalize_tax_id(c.cif_vat) = public.normalize_tax_id(NEW.cif_vat)
    LIMIT 1;
    IF FOUND THEN
        RAISE EXCEPTION 'Ya hay otra empresa vigente con el NIF/CIF %: «%». Dos empresas vigentes no pueden compartir NIF.', NEW.cif_vat, v_other.company_name
            USING ERRCODE = 'unique_violation',
                  HINT = 'Si es la misma empresa, usa esa ficha o aprueba el cambio de empresa que la sustituye.';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS companies_guard_unique_tax_id ON public.companies;
CREATE TRIGGER companies_guard_unique_tax_id
    BEFORE INSERT OR UPDATE OF cif_vat, is_active, superseded_at ON public.companies
    FOR EACH ROW EXECUTE FUNCTION public.companies_guard_unique_tax_id();

-- Al aprobar: la empresa de origen sin usuarios queda sustituida por la de destino. Se ejecuta
-- antes de copiar los datos fiscales propuestos a la de destino (el nombre del trigger ordena:
-- «a0_» va antes que «apply_»), para que un cambio de razón social con el mismo NIF no choque.
CREATE OR REPLACE FUNCTION public.company_change_mark_superseded()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_target uuid;
    v_origin uuid := NEW.current_company_id;
    v_others integer;
BEGIN
    IF OLD.status IS DISTINCT FROM 'pending' OR NEW.status IS DISTINCT FROM 'approved' THEN
        RETURN NEW;
    END IF;
    SELECT p.company_id INTO v_target FROM public.profiles p WHERE p.id = NEW.user_id;
    v_target := COALESCE(NEW.requested_company_id, v_target);
    IF v_origin IS NULL OR v_target IS NULL OR v_origin = v_target THEN
        RETURN NEW;
    END IF;
    SELECT count(*) INTO v_others FROM public.profiles p WHERE p.company_id = v_origin;
    IF v_others = 0 THEN
        UPDATE public.companies SET superseded_by = v_target, superseded_at = now(), superseded_request_id = NEW.id,
               updated_at = now()
        WHERE id = v_origin AND superseded_at IS NULL;
        PERFORM public.log_activity('company_superseded', 'company', v_origin,
            'Empresa sustituida por un cambio de empresa aprobado',
            jsonb_build_object('superseded_by', v_target, 'request_id', NEW.id));
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS company_change_requests_a0_mark_superseded ON public.company_change_requests;
CREATE TRIGGER company_change_requests_a0_mark_superseded
    AFTER UPDATE OF status ON public.company_change_requests
    FOR EACH ROW
    WHEN (OLD.status::text = 'pending' AND NEW.status::text = 'approved')
    EXECUTE FUNCTION public.company_change_mark_superseded();

-- El portal no puede pedir un NIF que ya es de otra empresa vigente (la suya sí: cambio de
-- razón social con el mismo NIF).
CREATE OR REPLACE FUNCTION public.company_change_guard_requested_tax_id()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF public.normalize_tax_id(NEW.requested_cif_vat) IS NULL THEN
        RETURN NEW;
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.companies c
        WHERE c.is_active AND c.superseded_at IS NULL
          AND c.id IS DISTINCT FROM NEW.current_company_id
          AND c.id IS DISTINCT FROM NEW.requested_company_id
          AND public.normalize_tax_id(c.cif_vat) = public.normalize_tax_id(NEW.requested_cif_vat)
    ) THEN
        RAISE EXCEPTION 'El NIF/CIF % ya pertenece a otra empresa registrada en MODIRA. Revisa el dato o escríbenos a info@modira.es para unirte a esa empresa.', NEW.requested_cif_vat
            USING ERRCODE = 'unique_violation';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS company_change_requests_guard_tax_id ON public.company_change_requests;
CREATE TRIGGER company_change_requests_guard_tax_id
    BEFORE INSERT ON public.company_change_requests
    FOR EACH ROW EXECUTE FUNCTION public.company_change_guard_requested_tax_id();

-- La aprobación busca la empresa destino entre las activas (por id o por nombre): una empresa
-- sustituida ya no es destino válido. Se cambia solo esa condición de la función existente.
DO $$
DECLARE
    v_def text := pg_get_functiondef('public.resolve_company_change_request__legacy_113(uuid, text)'::regprocedure);
    v_new text;
BEGIN
    IF position('c.superseded_at IS NULL' IN v_def) > 0 THEN
        RETURN; -- ya aplicado
    END IF;
    v_new := replace(v_def, 'c.is_active = TRUE', 'c.is_active = TRUE AND c.superseded_at IS NULL');
    IF (length(v_new) - length(v_def)) <> 3 * length(' AND c.superseded_at IS NULL') THEN
        RAISE EXCEPTION '262: resolve_company_change_request__legacy_113 no tiene las 3 condiciones esperadas';
    END IF;
    -- Si el destino guardado ya no vale (inactivo o sustituido), se busca o crea por el nombre
    -- pedido: antes se perdía el nombre y la aprobación fallaba.
    v_def := v_new;
    v_new := replace(v_def,
        E'        IF v_target_company_name IS NULL THEN\n            v_target_company_id := NULL;\n        END IF;',
        E'        IF v_target_company_name IS NULL THEN\n            v_target_company_id := NULL;\n            v_target_company_name := NULLIF(TRIM(v_request.requested_company_name), \'\');\n        END IF;');
    IF v_new = v_def THEN
        RAISE EXCEPTION '262: no se encontró el bloque del destino no válido en resolve_company_change_request__legacy_113';
    END IF;
    EXECUTE v_new;
END $$;

-- La solicitud tampoco toma como destino una empresa sustituida (búsqueda por nombre).
DO $$
DECLARE
    v_def text := pg_get_functiondef('public.request_company_change_with_projects(text, text, text, text, text, text, text, text, text, text, boolean)'::regprocedure);
    v_new text;
BEGIN
    IF position('c.superseded_at IS NULL' IN v_def) > 0 THEN
        RETURN;
    END IF;
    v_new := replace(v_def, 'WHERE c.is_active = TRUE', 'WHERE c.is_active = TRUE AND c.superseded_at IS NULL');
    IF (length(v_new) - length(v_def)) <> length(' AND c.superseded_at IS NULL') THEN
        RAISE EXCEPTION '262: request_company_change_with_projects no tiene la condición esperada';
    END IF;
    EXECUTE v_new;
END $$;

REVOKE ALL ON FUNCTION public.companies_guard_unique_tax_id() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.company_change_mark_superseded() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.company_change_guard_requested_tax_id() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.normalize_tax_id(text) TO authenticated, service_role;

COMMIT;
