-- =============================================================================
-- 245 · Series H / HR en el contador de numeración de facturas.
--
-- Encontrado en la batería E2E (docs/qa/informe-e2e.md): la 242 añadió las series
-- de hosting (invoice_series_for → H / HR) pero no amplió la restricción de
-- invoice_number_series (229), que solo admite F, FR, M y MR. La primera factura
-- de hosting fallaba al numerarse (23514) y el webhook de Stripe devolvía 500.
-- En producción no hay todavía contratos ni facturas de hosting: no hay datos que corregir.
--
-- Solo amplía la lista; ninguna fila existente cambia.
-- Reversión (solo si no hay filas H/HR en invoice_number_series):
--   ALTER TABLE public.invoice_number_series DROP CONSTRAINT invoice_number_series_series_check;
--   ALTER TABLE public.invoice_number_series ADD CONSTRAINT invoice_number_series_series_check
--     CHECK (series = ANY (ARRAY['F','FR','M','MR']));
-- =============================================================================
BEGIN;

ALTER TABLE public.invoice_number_series DROP CONSTRAINT invoice_number_series_series_check;
ALTER TABLE public.invoice_number_series ADD CONSTRAINT invoice_number_series_series_check
    CHECK (series = ANY (ARRAY['F'::text, 'FR'::text, 'M'::text, 'MR'::text, 'H'::text, 'HR'::text]));

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'invoice_number_series_series_check'
                   AND pg_get_constraintdef(oid) LIKE '%''HR''%') THEN
        RAISE EXCEPTION 'La restricción no admite las series de hosting';
    END IF;
    -- Las series de invoice_series_for deben caber en el contador.
    IF public.invoice_series_for('hosting', false) <> 'H' OR public.invoice_series_for('hosting', true) <> 'HR' THEN
        RAISE EXCEPTION 'invoice_series_for no devuelve H / HR';
    END IF;
END $$;

COMMIT;
