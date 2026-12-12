-- =============================================================================
-- 274 · Cuota mensual de Modira AI (funciones por rol, 4).
--
-- La cuota actual (ai_quota_config.budget_cents) es por hora y usuario. Se
-- añade un presupuesto MENSUAL solo informativo:
-- - ai_quota_config.monthly_budget_cents (nulo = sin presupuesto). Ninguna
--   función de cuota lo lee: no corta ni limita nada. Las cuotas actuales no
--   cambian.
-- - Coste real del mes: ai_usage_reservations consumidas (actual_cost_cents)
--   finalizadas en el mes (Europe/Madrid). ai_usage_periods no sirve: se
--   sobrescribe en cada periodo.
-- - Aviso a Dirección al 80 % y al 100 %, una sola vez por mes y umbral
--   (ai_budget_alerts), con un cron horario (modira-ai-monthly-budget).
-- - RPC: get_ai_monthly_cost(p_month) (ai.read) y set_ai_monthly_budget(p_cents)
--   (Dirección).
-- Reversión: docs/qa/funciones-por-rol/reversion-274.sql (fuera del repo).
-- =============================================================================
BEGIN;

ALTER TABLE public.ai_quota_config ADD COLUMN IF NOT EXISTS monthly_budget_cents numeric(14,2);
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ai_quota_config_monthly_budget_check') THEN
        ALTER TABLE public.ai_quota_config ADD CONSTRAINT ai_quota_config_monthly_budget_check
            CHECK (monthly_budget_cents IS NULL OR (monthly_budget_cents >= 0 AND monthly_budget_cents <= 100000000));
    END IF;
END $$;
COMMENT ON COLUMN public.ai_quota_config.monthly_budget_cents IS
    '274: presupuesto mensual de gasto en IA, en céntimos. Solo informativo (avisos al 80 % y al 100 %); no limita el servicio.';

CREATE TABLE IF NOT EXISTS public.ai_budget_alerts (
    month date NOT NULL,
    threshold integer NOT NULL CHECK (threshold IN (80, 100)),
    cost_cents numeric(14,4) NOT NULL,
    budget_cents numeric(14,2) NOT NULL,
    notified_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (month, threshold)
);
ALTER TABLE public.ai_budget_alerts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ai_budget_alerts FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.ai_budget_alerts IS '274: avisos de presupuesto mensual de IA ya enviados (uno por mes y umbral).';

-- Coste real de un mes (uso interno).
CREATE OR REPLACE FUNCTION public.ai_month_cost_cents(p_month date)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT COALESCE(sum(r.actual_cost_cents), 0)
    FROM public.ai_usage_reservations r
    WHERE r.status = 'consumed' AND r.finalized_at IS NOT NULL
      AND (r.finalized_at AT TIME ZONE 'Europe/Madrid')::date >= date_trunc('month', p_month)::date
      AND (r.finalized_at AT TIME ZONE 'Europe/Madrid')::date < (date_trunc('month', p_month) + interval '1 month')::date;
$$;
REVOKE ALL ON FUNCTION public.ai_month_cost_cents(date) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_ai_monthly_cost(p_month date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_month date := date_trunc('month', COALESCE(p_month, public.madrid_today()))::date;
    v_cost numeric;
    v_budget numeric;
    v_requests bigint;
BEGIN
    PERFORM public.require_current_worker_permission('ai.read');
    v_cost := public.ai_month_cost_cents(v_month);
    SELECT monthly_budget_cents INTO v_budget FROM public.ai_quota_config WHERE config_key = 'modira-ai';
    SELECT count(*) INTO v_requests FROM public.ai_usage_reservations r
    WHERE r.status = 'consumed' AND r.finalized_at IS NOT NULL
      AND (r.finalized_at AT TIME ZONE 'Europe/Madrid')::date >= v_month
      AND (r.finalized_at AT TIME ZONE 'Europe/Madrid')::date < (v_month + interval '1 month')::date;
    RETURN jsonb_build_object(
        'month', v_month,
        'cost_cents', round(v_cost, 4),
        'requests', v_requests,
        'monthly_budget_cents', v_budget,
        'percent', CASE WHEN v_budget IS NULL OR v_budget = 0 THEN NULL ELSE round(v_cost * 100 / v_budget, 1) END,
        'alerts', COALESCE((SELECT jsonb_agg(jsonb_build_object('threshold', a.threshold, 'notified_at', a.notified_at) ORDER BY a.threshold)
                            FROM public.ai_budget_alerts a WHERE a.month = v_month), '[]'::jsonb),
        'limits_service', false);
END;
$$;
REVOKE ALL ON FUNCTION public.get_ai_monthly_cost(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_ai_monthly_cost(date) TO authenticated;

CREATE OR REPLACE FUNCTION public.set_ai_monthly_budget(p_cents numeric)
RETURNS numeric
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección fija el presupuesto mensual de IA' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('ai:monthly_budget:' || auth.uid()::text, 30, 3600);
    IF p_cents IS NOT NULL AND (p_cents < 0 OR p_cents > 100000000) THEN
        RAISE EXCEPTION 'El presupuesto debe estar entre 0 y 1.000.000 €';
    END IF;
    UPDATE public.ai_quota_config SET monthly_budget_cents = round(p_cents, 2), updated_at = now()
    WHERE config_key = 'modira-ai';
    IF NOT FOUND THEN RAISE EXCEPTION 'No existe la configuración de cuotas de Modira AI'; END IF;
    PERFORM public.log_activity('ai.monthly_budget_updated', 'ai_quota_config', NULL,
        'Presupuesto mensual de Modira AI actualizado', jsonb_build_object('monthly_budget_cents', p_cents));
    RETURN round(p_cents, 2);
END;
$$;
REVOKE ALL ON FUNCTION public.set_ai_monthly_budget(numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_ai_monthly_budget(numeric) TO authenticated;

-- Cron: aviso a Dirección al 80 % y al 100 % (una vez por mes y umbral). Solo avisa.
CREATE OR REPLACE FUNCTION public.check_ai_monthly_budget()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_month date := date_trunc('month', public.madrid_today())::date;
    v_budget numeric;
    v_cost numeric;
    v_threshold integer;
    v_sent integer := 0;
BEGIN
    SELECT monthly_budget_cents INTO v_budget FROM public.ai_quota_config WHERE config_key = 'modira-ai';
    IF v_budget IS NULL OR v_budget <= 0 THEN RETURN 0; END IF;
    v_cost := public.ai_month_cost_cents(v_month);
    FOREACH v_threshold IN ARRAY ARRAY[80, 100] LOOP
        CONTINUE WHEN v_cost < v_budget * v_threshold / 100.0;
        INSERT INTO public.ai_budget_alerts (month, threshold, cost_cents, budget_cents)
        VALUES (v_month, v_threshold, v_cost, v_budget)
        ON CONFLICT DO NOTHING;
        CONTINUE WHEN NOT FOUND;
        PERFORM public.notify_workers(NULL, 'system.settings.read', 'system',
            CASE v_threshold WHEN 100 THEN 'Modira AI ha alcanzado su presupuesto del mes'
                             ELSE 'Modira AI ha gastado el 80 % de su presupuesto del mes' END,
            'Coste del mes: ' || to_char(v_cost / 100.0, 'FM999G999G990D00') || ' € de ' || to_char(v_budget / 100.0, 'FM999G999G990D00')
                || ' €. Es solo un aviso: el servicio sigue funcionando con las cuotas actuales.',
            jsonb_build_object('event', 'ai_monthly_budget', 'threshold', v_threshold, 'month', v_month));
        v_sent := v_sent + 1;
    END LOOP;
    RETURN v_sent;
END;
$$;
REVOKE ALL ON FUNCTION public.check_ai_monthly_budget() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
    IF to_regnamespace('cron') IS NULL THEN
        RAISE NOTICE '274: sin pg_cron; el aviso de presupuesto de IA no se programa.';
        RETURN;
    END IF;
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'modira-ai-monthly-budget') THEN
        PERFORM cron.unschedule('modira-ai-monthly-budget');
    END IF;
    PERFORM cron.schedule('modira-ai-monthly-budget', '17 * * * *', 'SELECT public.check_ai_monthly_budget()');
END $$;

COMMIT;
