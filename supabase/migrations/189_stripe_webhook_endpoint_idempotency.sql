-- ============================================================
-- 189 — Idempotencia de webhooks Stripe por endpoint
--
-- E-1 (revisión final): stripe-webhook y maintenance-stripe
-- compartían stripe_webhook_events con UNIQUE(stripe_event_id).
-- Stripe entrega el MISMO evt_ a cada endpoint suscrito, de modo que
-- el endpoint que llegaba primero "consumía" el evento y el otro lo
-- daba por procesado sin hacer su parte (p. ej. un pago de factura de
-- proyecto podía quedar sin registrar si maintenance-stripe recibía
-- antes el checkout.session.completed).
--
-- Se añade la columna endpoint y la unicidad pasa a ser
-- (endpoint, stripe_event_id). Las filas existentes no se pueden
-- atribuir con certeza a un endpoint: quedan como 'legacy' y ambas
-- funciones las siguen respetando para no reprocesar nada histórico.
-- El DEFAULT 'legacy' evita fallos del código anterior durante el
-- intervalo entre esta migración y el redespliegue de las funciones.
-- No se borra ni modifica ningún evento.
-- ============================================================

BEGIN;

ALTER TABLE public.stripe_webhook_events
    ADD COLUMN IF NOT EXISTS endpoint TEXT NOT NULL DEFAULT 'legacy';

ALTER TABLE public.stripe_webhook_events
    DROP CONSTRAINT IF EXISTS stripe_webhook_events_endpoint_check;

ALTER TABLE public.stripe_webhook_events
    ADD CONSTRAINT stripe_webhook_events_endpoint_check
    CHECK (endpoint IN ('legacy', 'stripe-webhook', 'maintenance-stripe'));

ALTER TABLE public.stripe_webhook_events
    DROP CONSTRAINT IF EXISTS stripe_webhook_events_stripe_event_id_key;

DROP INDEX IF EXISTS public.idx_stripe_webhook_events_event_id;

CREATE UNIQUE INDEX IF NOT EXISTS stripe_webhook_events_endpoint_event_key
    ON public.stripe_webhook_events (endpoint, stripe_event_id);

CREATE INDEX IF NOT EXISTS idx_stripe_webhook_events_stripe_event_id
    ON public.stripe_webhook_events (stripe_event_id);

COMMENT ON COLUMN public.stripe_webhook_events.endpoint IS
'Edge Function que registró el evento. Idempotencia por (endpoint, stripe_event_id). legacy = registrado antes de la migración 189.';

COMMIT;
