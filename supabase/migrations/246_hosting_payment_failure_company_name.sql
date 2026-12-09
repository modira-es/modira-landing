-- =============================================================================
-- 246 · Aviso de impago de hosting a Dirección: dice qué empresa es.
--
-- Encontrado en la batería E2E (docs/qa/informe-e2e.md): el aviso decía «Una empresa
-- tiene un cobro de hosting fallido» y el CRM no usa metadata.company_id, así que
-- Dirección no podía saber a quién llamar. Ahora incluye el nombre de la empresa.
-- Lo demás de la función (contador, avisos al cliente, nada se pausa) no cambia.
--
-- Reversión: volver a aplicar la definición de la 242 (mensaje «Una empresa …»).
-- =============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.hosting_register_payment_failure(p_subscription_id text, p_stripe_invoice_id text, p_reason text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
        'La empresa «' || COALESCE((SELECT NULLIF(btrim(COALESCE(c.company_name, c.legal_name)), '') FROM public.companies c WHERE c.id = v_mc.company_id), 'sin nombre') || '» tiene un cobro de hosting fallido (' || v_mc.billing_failure_count || ' seguido/s). No se ha pausado nada.',
        jsonb_build_object('kind', 'hosting_payment_failed', 'contract_id', v_mc.id, 'company_id', v_mc.company_id,
                           'failure_count', v_mc.billing_failure_count));
    RETURN v_mc.billing_failure_count;
END;
$function$;

DO $$
BEGIN
    IF (SELECT prosrc FROM pg_proc WHERE oid = 'public.hosting_register_payment_failure'::regproc) LIKE '%Una empresa tiene%' THEN
        RAISE EXCEPTION 'El aviso sigue sin nombrar la empresa';
    END IF;
END $$;

COMMIT;
