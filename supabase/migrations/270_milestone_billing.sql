-- =============================================================================
-- 270 · Hitos facturables (funciones por rol, 3).
--
-- Importe a facturar de cada hito y enlace hito ↔ factura.
-- - Tabla aparte (project_milestone_billing, 1:1 con el hito) y no columnas en
--   project_milestones ni en invoices:
--     · el cliente lee todas las columnas de project_milestones (su RLS) y no
--       debe ver importes internos;
--     · una factura no se modifica nunca: el enlace vive fuera de invoices.
-- - El enlace solo se fija con la factura en BORRADOR y del mismo proyecto.
--   En cuanto la factura se emite, el enlace queda congelado (trigger). Si la
--   factura emitida se cancela, el hito se puede volver a enlazar con otra; la
--   cancelada no se toca. Si se borra un borrador, el enlace se libera.
-- - amount = importe a facturar del hito, IVA incluido.
-- RPC:
--   get_project_milestone_billing(p_project_id)  ficha del proyecto
--   set_milestone_billing_amount(p_milestone_id, p_amount)  project_milestones.update
--   list_billable_milestones(p_project_id)  al crear la factura (invoices.create/update)
--   link_milestone_invoice(p_milestone_id, p_invoice_id)  invoices.create/update
--   get_unbilled_milestones()  Contabilidad: completados sin factura emitida (invoices.read)
-- Reversión: docs/qa/funciones-por-rol/reversion-270.sql (fuera del repo).
-- =============================================================================
BEGIN;

CREATE TABLE IF NOT EXISTS public.project_milestone_billing (
    milestone_id uuid PRIMARY KEY REFERENCES public.project_milestones(id) ON DELETE CASCADE,
    amount numeric(14,2) CHECK (amount IS NULL OR (amount >= 0 AND amount <= 99999999.99)),
    invoice_id uuid REFERENCES public.invoices(id) ON DELETE SET NULL,
    linked_at timestamptz,
    linked_by uuid,
    updated_by uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS project_milestone_billing_invoice_uidx
    ON public.project_milestone_billing (invoice_id) WHERE invoice_id IS NOT NULL;
ALTER TABLE public.project_milestone_billing ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.project_milestone_billing FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.project_milestone_billing IS
    '270: importe a facturar (IVA incluido) de cada hito y su factura. El enlace solo se fija con la factura en borrador y no cambia una vez emitida.';

-- Guarda del enlace: nunca toca la factura; solo decide si el enlace puede cambiar.
CREATE OR REPLACE FUNCTION public.project_milestone_billing_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_old_estado text;
    v_inv public.invoices;
    v_project uuid;
BEGIN
    IF TG_OP = 'UPDATE' AND OLD.invoice_id IS NOT NULL THEN
        SELECT estado INTO v_old_estado FROM public.invoices WHERE id = OLD.invoice_id;
        -- Factura emitida (no borrador ni cancelada): el enlace y el importe quedan fijos.
        IF FOUND AND v_old_estado NOT IN ('borrador', 'cancelada') THEN
            IF NEW.invoice_id IS DISTINCT FROM OLD.invoice_id THEN
                RAISE EXCEPTION 'El hito ya está facturado con una factura emitida: el enlace no se puede cambiar' USING ERRCODE = '42501';
            END IF;
            IF NEW.amount IS DISTINCT FROM OLD.amount THEN
                RAISE EXCEPTION 'El hito ya está facturado: su importe no se puede cambiar' USING ERRCODE = '42501';
            END IF;
        END IF;
    END IF;
    IF NEW.invoice_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.invoice_id IS DISTINCT FROM OLD.invoice_id) THEN
        SELECT * INTO v_inv FROM public.invoices WHERE id = NEW.invoice_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'La factura no existe'; END IF;
        IF v_inv.estado <> 'borrador' THEN
            RAISE EXCEPTION 'Solo se puede enlazar un hito con una factura en borrador' USING ERRCODE = '42501';
        END IF;
        SELECT project_id INTO v_project FROM public.project_milestones WHERE id = NEW.milestone_id;
        IF v_inv.project_id IS DISTINCT FROM v_project THEN
            RAISE EXCEPTION 'La factura y el hito deben ser del mismo proyecto';
        END IF;
        NEW.linked_at := now();
        NEW.linked_by := auth.uid();
    ELSIF NEW.invoice_id IS NULL THEN
        NEW.linked_at := NULL;
        NEW.linked_by := NULL;
    END IF;
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.project_milestone_billing_guard() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS project_milestone_billing_guard ON public.project_milestone_billing;
CREATE TRIGGER project_milestone_billing_guard
    BEFORE INSERT OR UPDATE ON public.project_milestone_billing
    FOR EACH ROW EXECUTE FUNCTION public.project_milestone_billing_guard();

-- Estado de facturación de un hito, en texto: sin_importe | pendiente | borrador | facturado
CREATE OR REPLACE FUNCTION public.milestone_billing_state(p_amount numeric, p_invoice_estado text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
    SELECT CASE
        WHEN p_invoice_estado IS NOT NULL AND p_invoice_estado NOT IN ('borrador', 'cancelada') THEN 'facturado'
        WHEN p_invoice_estado = 'borrador' THEN 'borrador'
        WHEN p_amount IS NULL THEN 'sin_importe'
        ELSE 'pendiente'
    END;
$$;
REVOKE ALL ON FUNCTION public.milestone_billing_state(numeric, text) FROM PUBLIC, anon;

-- Ficha del proyecto: importe y factura de cada hito. Lo ve quien edita hitos o lee facturas.
CREATE OR REPLACE FUNCTION public.get_project_milestone_billing(p_project_id uuid)
RETURNS TABLE (milestone_id uuid, amount numeric, invoice_id uuid, invoice_number text, invoice_estado text, billing_state text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT public.current_worker_has_any_permission(ARRAY['project_milestones.update', 'invoices.read']) THEN
        RAISE EXCEPTION 'No tienes permiso para ver la facturación de los hitos' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT m.id, b.amount, b.invoice_id, i.numero_factura, i.estado, public.milestone_billing_state(b.amount, i.estado)
    FROM public.project_milestones m
    LEFT JOIN public.project_milestone_billing b ON b.milestone_id = m.id
    LEFT JOIN public.invoices i ON i.id = b.invoice_id
    WHERE m.project_id = p_project_id
    ORDER BY m.orden, m.fecha_prevista;
END;
$$;
REVOKE ALL ON FUNCTION public.get_project_milestone_billing(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_project_milestone_billing(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.set_milestone_billing_amount(p_milestone_id uuid, p_amount numeric)
RETURNS numeric
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('project_milestones.update');
    PERFORM public.enforce_security_rate_limit('milestone:billing:' || auth.uid()::text, 120, 3600);
    IF NOT EXISTS (SELECT 1 FROM public.project_milestones WHERE id = p_milestone_id) THEN
        RAISE EXCEPTION 'El hito no existe';
    END IF;
    IF p_amount IS NOT NULL AND (p_amount < 0 OR p_amount > 99999999.99) THEN
        RAISE EXCEPTION 'El importe debe estar entre 0 y 99.999.999,99 €';
    END IF;
    INSERT INTO public.project_milestone_billing (milestone_id, amount, updated_by)
    VALUES (p_milestone_id, round(p_amount, 2), auth.uid())
    ON CONFLICT (milestone_id) DO UPDATE SET amount = EXCLUDED.amount, updated_by = EXCLUDED.updated_by;
    RETURN round(p_amount, 2);
END;
$$;
REVOKE ALL ON FUNCTION public.set_milestone_billing_amount(uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_milestone_billing_amount(uuid, numeric) TO authenticated;

-- Hitos que se pueden enlazar con una factura nueva del proyecto: con importe y sin factura emitida.
CREATE OR REPLACE FUNCTION public.list_billable_milestones(p_project_id uuid)
RETURNS TABLE (milestone_id uuid, nombre text, estado text, fecha_prevista timestamptz, completed_at timestamptz,
               amount numeric, invoice_id uuid, invoice_number text, billing_state text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT public.current_worker_has_any_permission(ARRAY['invoices.create', 'invoices.update']) THEN
        RAISE EXCEPTION 'No tienes permiso para facturar' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT m.id, m.nombre, m.estado, m.fecha_prevista, m.completed_at, b.amount, b.invoice_id, i.numero_factura,
           public.milestone_billing_state(b.amount, i.estado)
    FROM public.project_milestones m
    JOIN public.project_milestone_billing b ON b.milestone_id = m.id AND b.amount IS NOT NULL
    LEFT JOIN public.invoices i ON i.id = b.invoice_id
    WHERE m.project_id = p_project_id
      AND public.milestone_billing_state(b.amount, i.estado) IN ('pendiente', 'borrador')
    ORDER BY m.orden, m.fecha_prevista;
END;
$$;
REVOKE ALL ON FUNCTION public.list_billable_milestones(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_billable_milestones(uuid) TO authenticated;

-- Enlaza (o desenlaza con p_invoice_id NULL) un hito con una factura en borrador.
CREATE OR REPLACE FUNCTION public.link_milestone_invoice(p_milestone_id uuid, p_invoice_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT public.current_worker_has_any_permission(ARRAY['invoices.create', 'invoices.update']) THEN
        RAISE EXCEPTION 'No tienes permiso para facturar' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('milestone:link:' || auth.uid()::text, 120, 3600);
    IF NOT EXISTS (SELECT 1 FROM public.project_milestone_billing WHERE milestone_id = p_milestone_id AND amount IS NOT NULL) THEN
        RAISE EXCEPTION 'El hito no tiene importe a facturar';
    END IF;
    IF p_invoice_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.project_milestone_billing WHERE invoice_id = p_invoice_id AND milestone_id <> p_milestone_id) THEN
        RAISE EXCEPTION 'Esa factura ya está enlazada con otro hito';
    END IF;
    UPDATE public.project_milestone_billing SET invoice_id = p_invoice_id, updated_by = auth.uid()
    WHERE milestone_id = p_milestone_id;
    RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.link_milestone_invoice(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.link_milestone_invoice(uuid, uuid) TO authenticated;

-- Contabilidad: hitos completados con importe y sin factura emitida. No abre el resto de hitos.
CREATE OR REPLACE FUNCTION public.get_unbilled_milestones()
RETURNS TABLE (milestone_id uuid, nombre text, completed_at timestamptz, fecha_prevista timestamptz, amount numeric,
               project_id uuid, project_name text, company_id uuid, company_name text,
               draft_invoice_id uuid, draft_invoice_number text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('invoices.read');
    RETURN QUERY
    SELECT m.id, m.nombre, m.completed_at, m.fecha_prevista, b.amount, p.id, p.nombre::text, p.company_id,
           COALESCE(NULLIF(c.legal_name, ''), c.company_name)::text,
           CASE WHEN i.estado = 'borrador' THEN i.id END, CASE WHEN i.estado = 'borrador' THEN i.numero_factura END
    FROM public.project_milestone_billing b
    JOIN public.project_milestones m ON m.id = b.milestone_id
    JOIN public.projects p ON p.id = m.project_id
    LEFT JOIN public.companies c ON c.id = p.company_id
    LEFT JOIN public.invoices i ON i.id = b.invoice_id
    WHERE m.estado = 'completado' AND b.amount IS NOT NULL
      AND public.milestone_billing_state(b.amount, i.estado) IN ('pendiente', 'borrador')
    ORDER BY m.completed_at;
END;
$$;
REVOKE ALL ON FUNCTION public.get_unbilled_milestones() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_unbilled_milestones() TO authenticated;

COMMIT;
