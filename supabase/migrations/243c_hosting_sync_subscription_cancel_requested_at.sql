-- ============================================================
-- 243c_hosting_sync_subscription_cancel_requested_at.sql
-- hosting_sync_subscription (242) rellenaba cancel_effective_at al programarse una
-- baja en Stripe (cancel_at_period_end) sin cancel_requested_at, lo que viola
-- maintenance_contracts_cancel_dates_check (049). Mismo fallo que
-- handleSubscriptionUpdated/Deleted de maintenance-stripe (corregido en la v58).
-- Único cambio respecto a 242: la línea de cancel_requested_at.
-- Reversión: volver a ejecutar la definición de hosting_sync_subscription de 242.
-- ============================================================

BEGIN;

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
           -- 243c: maintenance_contracts_cancel_dates_check exige la fecha de solicitud.
           cancel_requested_at = CASE WHEN COALESCE((p_subscription ->> 'cancel_at_period_end')::boolean, false)
                                      THEN COALESCE(cancel_requested_at, now()) ELSE cancel_requested_at END,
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



COMMIT;
