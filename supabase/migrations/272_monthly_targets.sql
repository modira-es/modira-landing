-- =============================================================================
-- 272 · Objetivos mensuales (funciones por rol, 1).
--
-- - monthly_targets: objetivo por mes y métrica:
--     collected = ingresos cobrados (Dirección): payments succeeded por paid_at;
--     accepted  = importe aceptado en presupuestos (Comercial): precio_total de
--                 los presupuestos por su primera aceptación (271).
--   Sin acceso directo: solo por RPC.
-- - Permisos nuevos: targets.manage (Dirección), targets.collected.read
--   (Dirección), targets.accepted.read (Dirección y Comercial). Cada rol lee
--   solo los objetivos de su métrica.
-- - RPC: set_monthly_target, list_monthly_targets (Configuración) y
--   get_monthly_target_progress (objetivo, real, lo que falta) para los inicios.
-- Reversión: docs/qa/funciones-por-rol/reversion-272.sql (fuera del repo).
-- =============================================================================
BEGIN;

INSERT INTO public.worker_permissions (code, resource, action, description) VALUES
    ('targets.manage', 'targets', 'manage', 'Fijar los objetivos mensuales (cobrado y aceptado).'),
    ('targets.collected.read', 'targets.collected', 'read', 'Ver el objetivo mensual de ingresos cobrados y su avance.'),
    ('targets.accepted.read', 'targets.accepted', 'read', 'Ver el objetivo mensual de importe aceptado en presupuestos y su avance.')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM (VALUES ('direction', 'targets.manage'), ('direction', 'targets.collected.read'),
             ('direction', 'targets.accepted.read'), ('commercial', 'targets.accepted.read')) g(role_code, perm)
JOIN public.worker_roles r ON r.code = g.role_code
JOIN public.worker_permissions p ON p.code = g.perm
ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS public.monthly_targets (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    month date NOT NULL CHECK (month = date_trunc('month', month)::date),
    metric text NOT NULL CHECK (metric IN ('collected', 'accepted')),
    amount numeric(14,2) NOT NULL CHECK (amount >= 0 AND amount <= 99999999.99),
    notes text CHECK (notes IS NULL OR length(notes) <= 500),
    created_by uuid,
    updated_by uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (month, metric)
);
ALTER TABLE public.monthly_targets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.monthly_targets FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.monthly_targets IS
    '272: objetivos mensuales. collected = cobrado (payments), accepted = aceptado en presupuestos (primera aceptación). Solo por RPC.';

-- Permiso de lectura de cada métrica.
CREATE OR REPLACE FUNCTION public.monthly_target_read_permission(p_metric text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$ SELECT CASE p_metric WHEN 'collected' THEN 'targets.collected.read' WHEN 'accepted' THEN 'targets.accepted.read' END; $$;
REVOKE ALL ON FUNCTION public.monthly_target_read_permission(text) FROM PUBLIC, anon;

-- Valor real de una métrica en un mes (Europe/Madrid). Uso interno.
CREATE OR REPLACE FUNCTION public.monthly_target_actual(p_month date, p_metric text)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT CASE p_metric
        WHEN 'collected' THEN (
            SELECT COALESCE(sum(p.amount), 0) / 100.0
            FROM public.payments p
            WHERE p.status = 'succeeded'
              AND (COALESCE(p.paid_at, p.created_at) AT TIME ZONE 'Europe/Madrid')::date >= p_month
              AND (COALESCE(p.paid_at, p.created_at) AT TIME ZONE 'Europe/Madrid')::date < (p_month + interval '1 month')::date)
        WHEN 'accepted' THEN (
            SELECT COALESCE(sum(q.precio_total), 0)
            FROM public.quotations q
            CROSS JOIN LATERAL public.quotation_first_accepted_at(q.id) x
            WHERE q.estado = 'Aceptado'
              AND (x.accepted_at AT TIME ZONE 'Europe/Madrid')::date >= p_month
              AND (x.accepted_at AT TIME ZONE 'Europe/Madrid')::date < (p_month + interval '1 month')::date)
    END;
$$;
REVOKE ALL ON FUNCTION public.monthly_target_actual(date, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.set_monthly_target(p_month date, p_metric text, p_amount numeric, p_notes text DEFAULT NULL)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_month date := date_trunc('month', p_month)::date;
    v_id uuid;
BEGIN
    PERFORM public.require_current_worker_permission('targets.manage');
    PERFORM public.enforce_security_rate_limit('targets:set:' || auth.uid()::text, 120, 3600);
    IF p_month IS NULL THEN RAISE EXCEPTION 'Indica el mes'; END IF;
    IF p_metric NOT IN ('collected', 'accepted') THEN RAISE EXCEPTION 'La métrica no es válida'; END IF;
    IF p_amount IS NULL THEN
        DELETE FROM public.monthly_targets WHERE month = v_month AND metric = p_metric;
        RETURN NULL;
    END IF;
    IF p_amount < 0 OR p_amount > 99999999.99 THEN RAISE EXCEPTION 'El objetivo debe estar entre 0 y 99.999.999,99 €'; END IF;
    INSERT INTO public.monthly_targets (month, metric, amount, notes, created_by, updated_by)
    VALUES (v_month, p_metric, round(p_amount, 2), NULLIF(btrim(p_notes), ''), auth.uid(), auth.uid())
    ON CONFLICT (month, metric) DO UPDATE
        SET amount = EXCLUDED.amount, notes = EXCLUDED.notes, updated_by = EXCLUDED.updated_by, updated_at = now()
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$$;
REVOKE ALL ON FUNCTION public.set_monthly_target(date, text, numeric, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_monthly_target(date, text, numeric, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.list_monthly_targets(p_year integer)
RETURNS TABLE (month date, metric text, amount numeric, notes text, updated_at timestamptz)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('targets.manage');
    IF p_year IS NULL OR p_year < 2020 OR p_year > 2100 THEN RAISE EXCEPTION 'El año no es válido'; END IF;
    RETURN QUERY
    SELECT t.month, t.metric, t.amount, t.notes, t.updated_at
    FROM public.monthly_targets t
    WHERE t.month >= make_date(p_year, 1, 1) AND t.month < make_date(p_year + 1, 1, 1)
    ORDER BY t.month, t.metric;
END;
$$;
REVOKE ALL ON FUNCTION public.list_monthly_targets(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_monthly_targets(integer) TO authenticated;

-- Avance del mes: una fila por métrica que el rol puede leer (aunque no haya objetivo fijado).
CREATE OR REPLACE FUNCTION public.get_monthly_target_progress(p_month date DEFAULT NULL)
RETURNS TABLE (month date, metric text, target numeric, actual numeric, remaining numeric, percent numeric)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_month date := date_trunc('month', COALESCE(p_month, public.madrid_today()))::date;
    v_metric text;
    v_target numeric;
    v_actual numeric;
    v_any boolean := false;
BEGIN
    IF NOT public.current_user_is_worker() THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    FOREACH v_metric IN ARRAY ARRAY['collected', 'accepted'] LOOP
        CONTINUE WHEN NOT public.current_worker_has_permission(public.monthly_target_read_permission(v_metric));
        v_any := true;
        SELECT t.amount INTO v_target FROM public.monthly_targets t WHERE t.month = v_month AND t.metric = v_metric;
        IF NOT FOUND THEN v_target := NULL; END IF;
        v_actual := round(public.monthly_target_actual(v_month, v_metric), 2);
        month := v_month; metric := v_metric; target := v_target; actual := v_actual;
        remaining := CASE WHEN v_target IS NULL THEN NULL ELSE greatest(v_target - v_actual, 0) END;
        percent := CASE WHEN v_target IS NULL OR v_target = 0 THEN NULL ELSE round(v_actual * 100 / v_target, 1) END;
        RETURN NEXT;
    END LOOP;
    IF NOT v_any THEN
        RAISE EXCEPTION 'No tienes permiso para ver objetivos' USING ERRCODE = '42501';
    END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.get_monthly_target_progress(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_monthly_target_progress(date) TO authenticated;

COMMIT;
