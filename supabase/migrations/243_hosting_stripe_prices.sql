-- ============================================================
-- 243 · Precios de Stripe del hosting (sandbox / modo test)
--
-- Generada el 2026-12-06 desde docs/propuestas/plantilla-precios-hosting.sql.
-- Productos y precios creados en el sandbox acct_1U26OeLxsioWVxfG (livemode=false):
--   Hosting Básico       prod_Vl9rJYniP3yjDG  price_1UjdXeLxsioWVxfGwJDo6MDm  24,90 €/mes
--   Hosting Profesional  prod_Vl9rsXPdnHykZ1  price_1UjdXeLxsioWVxfGdKqVKbjs  34,90 €/mes
--   Hosting Avanzado     prod_Vl9rJDt5Vp6Vuj  price_1UjdXfLxsioWVxfGftzhpFM4  49,90 €/mes
-- Mismo tratamiento del IVA que los planes de mantenimiento: importe con IVA incluido,
-- tax_behavior sin especificar; el Tax Rate inclusivo lo adjunta la Edge Function.
-- Metadatos en producto y precio: modira_plan_kind=hosting, modira_plan_code=<code>.
--
-- Efecto: rellena stripe_product_id / stripe_price_id de los tres planes de hosting,
-- los activa y pasa a 'queued' las solicitudes en 'pending_setup' cuya modalidad ya
-- tiene precio. No crea nada en Stripe (eso lo hace hosting-stripe al procesar la cola).
--
-- Reversión: docs/propuestas/reversion-241-243.md (sección 243).
-- ============================================================

BEGIN;

UPDATE public.maintenance_plans
SET stripe_product_id = CASE code
        WHEN 'hosting_basic'        THEN 'prod_Vl9rJYniP3yjDG'
        WHEN 'hosting_professional' THEN 'prod_Vl9rsXPdnHykZ1'
        WHEN 'hosting_advanced'     THEN 'prod_Vl9rJDt5Vp6Vuj'
    END,
    stripe_price_id = CASE code
        WHEN 'hosting_basic'        THEN 'price_1UjdXeLxsioWVxfGwJDo6MDm'
        WHEN 'hosting_professional' THEN 'price_1UjdXeLxsioWVxfGdKqVKbjs'
        WHEN 'hosting_advanced'     THEN 'price_1UjdXfLxsioWVxfGftzhpFM4'
    END,
    activo = true,
    updated_at = now()
WHERE code IN ('hosting_basic', 'hosting_professional', 'hosting_advanced')
  AND plan_kind = 'hosting';

DO $$
DECLARE
    v_count integer;
BEGIN
    SELECT count(*) INTO v_count
    FROM public.maintenance_plans
    WHERE plan_kind = 'hosting'
      AND code IN ('hosting_basic', 'hosting_professional', 'hosting_advanced')
      AND stripe_price_id LIKE 'price\_%'
      AND stripe_product_id LIKE 'prod\_%'
      AND activo;
    IF v_count <> 3 THEN
        RAISE EXCEPTION 'Precios de hosting incompletos: se esperaban 3 planes con price_/prod_ y se encontraron %. ¿Quedan marcadores <...>?', v_count;
    END IF;
    IF (SELECT count(DISTINCT stripe_price_id) FROM public.maintenance_plans WHERE plan_kind = 'hosting') <> 3 THEN
        RAISE EXCEPTION 'Los tres planes de hosting deben tener precios distintos.';
    END IF;
END $$;

-- Solicitudes que esperaban precio: a la cola (solo si su modalidad ya lo tiene).
UPDATE public.hosting_billing_requests r
SET status = 'queued',
    status_message = NULL,
    updated_at = now()
WHERE r.status = 'pending_setup'
  AND (public.company_hosting_requirement(r.company_id) ->> 'price_configured')::boolean;

COMMIT;
