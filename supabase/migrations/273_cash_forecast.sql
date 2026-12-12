-- =============================================================================
-- 273 · Caja prevista (funciones por rol, 2). Después de 270 (hitos facturables).
--
-- get_cash_forecast(p_days) devuelve los cobros y los pagos esperados en los
-- próximos p_days días (1-90; por defecto 30), con el detalle por concepto y lo
-- que no incluye. Lectura: finance.read (Dirección y Contabilidad). Solo lee.
--
-- Cobros:
--   · facturas de proyecto emitidas sin pagar que vencen en la ventana (lo ya
--     vencido va aparte y no suma); sin rectificativas;
--   · facturas de Care y hosting pendientes que vencen en la ventana;
--   · próxima cuota de cada contrato de Care y hosting activo que se renueva en
--     la ventana (current_period_end + 1, mensual), salvo baja antes de esa
--     fecha o cobro bloqueado; importe = agreed_monthly_price o precio, que es el
--     precio final IVA incluido que cobra Stripe; si ya hay factura de ese
--     periodo, cuenta la factura y no la cuota;
--   · hitos con importe sin factura emitida (270): completados (se esperan ya)
--     o con fecha prevista en la ventana.
-- Pagos:
--   · gastos aprobados o por pagar: total menos pagos realizados;
--   · gastos recurrentes activos y aprobados: previsiones pendientes de los
--     últimos 31 días y próximas fechas (misma regla que
--     generate_recurring_expense_forecasts);
--   · nóminas: payroll_records sin pagar del mes o, si no hay, las plantillas
--     activas (coste total de empresa), el último día de cada mes de la ventana.
-- Reversión: docs/qa/funciones-por-rol/reversion-273.sql (fuera del repo).
-- =============================================================================
BEGIN;

-- Fechas de un gasto recurrente entre dos días (misma regla que generate_recurring_expense_forecasts).
CREATE OR REPLACE FUNCTION public.recurring_expense_occurrences(p_template_id uuid, p_from date, p_to date)
RETURNS SETOF date
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    t public.recurring_expense_templates;
    v_occ date;
    v_next date;
    v_month date;
    v_day integer;
    v_guard integer := 0;
BEGIN
    SELECT * INTO t FROM public.recurring_expense_templates WHERE id = p_template_id;
    IF NOT FOUND THEN RETURN; END IF;
    v_occ := t.start_date;
    WHILE v_occ <= p_to AND (t.end_date IS NULL OR v_occ <= t.end_date) AND v_guard < 2000 LOOP
        v_guard := v_guard + 1;
        IF v_occ >= p_from THEN RETURN NEXT v_occ; END IF;
        IF t.frequency = 'weekly' THEN
            v_next := v_occ + 7;
        ELSE
            v_month := (date_trunc('month', v_occ)::date +
                CASE t.frequency WHEN 'quarterly' THEN interval '3 months' WHEN 'yearly' THEN interval '12 months' ELSE interval '1 month' END)::date;
            v_day := COALESCE(t.day_of_month, extract(day FROM t.start_date)::integer);
            v_next := v_month + (least(v_day, extract(day FROM (v_month + interval '1 month - 1 day'))::integer) - 1);
        END IF;
        EXIT WHEN v_next <= v_occ;
        v_occ := v_next;
    END LOOP;
END;
$$;
REVOKE ALL ON FUNCTION public.recurring_expense_occurrences(uuid, date, date) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_cash_forecast(p_days integer DEFAULT 30)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_today date := public.madrid_today();
    v_to date;
    v_in jsonb;
    v_out jsonb;
    v_overdue jsonb;
    v_in_total numeric;
    v_out_total numeric;
BEGIN
    PERFORM public.require_current_worker_permission('finance.read');
    IF p_days IS NULL OR p_days < 1 OR p_days > 90 THEN
        RAISE EXCEPTION 'La ventana debe ser de 1 a 90 días';
    END IF;
    v_to := v_today + p_days;

    -- ---------------------------------------------------------------- cobros
    WITH inv AS (
        SELECT i.id, i.numero_factura AS ref, i.company_id,
               COALESCE(i.fecha_vencimiento, i.fecha_emision)::date AS due,
               round(i.importe_a_pagar - COALESCE((SELECT sum(p.amount) / 100.0 FROM public.payments p
                                                    WHERE p.invoice_id = i.id AND p.status = 'succeeded'), 0), 2) AS amount
        FROM public.invoices i
        WHERE i.estado IN ('pendiente', 'vencida') AND i.rectifies_invoice_id IS NULL
    ),
    minv AS (
        SELECT m.id, m.serie || '-' || m.numero AS ref, m.company_id, m.maintenance_contract_id,
               m.periodo_inicio, COALESCE(m.fecha_vencimiento, m.fecha_emision) AS due, m.invoice_kind,
               round(m.importe_a_pagar - COALESCE((SELECT sum(p.amount) / 100.0 FROM public.payments p
                                                    WHERE p.maintenance_invoice_id = m.id AND p.status = 'succeeded'), 0), 2) AS amount
        FROM public.maintenance_invoices m
        WHERE m.estado IN ('pendiente', 'enviada', 'impagada') AND m.rectifies_invoice_id IS NULL
    ),
    fees AS (
        SELECT mc.id, mc.company_id, mc.contract_kind, d::date AS due,
               COALESCE(mc.agreed_monthly_price, mc.precio) AS amount, mc.iva_aplicado, mc.iva_porcentaje,
               COALESCE(mc.nombre_plan, mc.contract_kind) AS plan
        FROM public.maintenance_contracts mc
        CROSS JOIN LATERAL generate_series((mc.current_period_end + 1)::timestamp, v_to::timestamp, interval '1 month') d
        WHERE mc.estado = 'activo' AND mc.billing_blocked_at IS NULL AND mc.current_period_end IS NOT NULL
          AND NOT COALESCE(mc.cancel_at_period_end, false)
          AND d::date >= v_today
          AND (mc.cancel_effective_at IS NULL OR d::date < mc.cancel_effective_at)
          AND (mc.fecha_fin IS NULL OR d::date <= mc.fecha_fin)
          AND NOT EXISTS (SELECT 1 FROM public.maintenance_invoices x
                          WHERE x.maintenance_contract_id = mc.id AND x.periodo_inicio = d::date AND x.rectifies_invoice_id IS NULL)
    ),
    ms AS (
        SELECT m.id, m.nombre, p.company_id, p.nombre AS project, b.amount,
               CASE WHEN m.estado = 'completado' THEN v_today ELSE greatest(m.fecha_prevista::date, v_today) END AS due,
               m.estado = 'completado' AS completed
        FROM public.project_milestone_billing b
        JOIN public.project_milestones m ON m.id = b.milestone_id
        JOIN public.projects p ON p.id = m.project_id
        LEFT JOIN public.invoices i ON i.id = b.invoice_id
        WHERE b.amount IS NOT NULL
          AND public.milestone_billing_state(b.amount, i.estado) IN ('pendiente', 'borrador')
          AND (m.estado = 'completado' OR m.fecha_prevista::date <= v_to)
    ),
    items AS (
        SELECT 'invoice' AS kind, 'Factura ' || ref AS concept, ref, company_id, due, amount FROM inv
            WHERE amount > 0 AND due >= v_today AND due <= v_to
        UNION ALL
        SELECT 'maintenance_invoice', CASE invoice_kind WHEN 'hosting' THEN 'Factura de hosting ' ELSE 'Factura de Care ' END || ref,
               ref, company_id, due, amount FROM minv
            WHERE amount > 0 AND due >= v_today AND due <= v_to
        UNION ALL
        SELECT 'subscription_fee', CASE contract_kind WHEN 'hosting' THEN 'Cuota de hosting · ' ELSE 'Cuota de Care · ' END || plan,
               NULL, company_id, due, amount FROM fees WHERE amount > 0
        UNION ALL
        SELECT 'milestone', 'Hito · ' || nombre || ' (' || project || ')', NULL, company_id, due, amount FROM ms
    )
    SELECT COALESCE(sum(amount), 0),
           COALESCE(jsonb_agg(jsonb_build_object('kind', it.kind, 'concept', it.concept, 'reference', it.ref,
                     'company_id', it.company_id, 'company', COALESCE(NULLIF(c.legal_name, ''), c.company_name),
                     'date', it.due, 'amount', it.amount) ORDER BY it.due, it.concept), '[]'::jsonb)
    INTO v_in_total, v_in
    FROM items it LEFT JOIN public.companies c ON c.id = it.company_id;

    -- Vencido (no suma en la previsión).
    WITH o AS (
        SELECT i.importe_a_pagar - COALESCE((SELECT sum(p.amount) / 100.0 FROM public.payments p
                                             WHERE p.invoice_id = i.id AND p.status = 'succeeded'), 0) AS amount
        FROM public.invoices i
        WHERE i.estado IN ('pendiente', 'vencida') AND i.rectifies_invoice_id IS NULL
          AND COALESCE(i.fecha_vencimiento, i.fecha_emision)::date < v_today
        UNION ALL
        SELECT m.importe_a_pagar - COALESCE((SELECT sum(p.amount) / 100.0 FROM public.payments p
                                             WHERE p.maintenance_invoice_id = m.id AND p.status = 'succeeded'), 0)
        FROM public.maintenance_invoices m
        WHERE m.estado IN ('pendiente', 'enviada', 'impagada') AND m.rectifies_invoice_id IS NULL
          AND COALESCE(m.fecha_vencimiento, m.fecha_emision) < v_today
    )
    SELECT jsonb_build_object('amount', round(COALESCE(sum(amount) FILTER (WHERE amount > 0), 0), 2),
                              'count', count(*) FILTER (WHERE amount > 0))
    INTO v_overdue FROM o;

    -- ---------------------------------------------------------------- pagos
    WITH exp AS (
        SELECT e.id, e.expense_number AS ref, e.description, e.expense_date AS due,
               round(e.total_amount - COALESCE((SELECT sum(ep.amount) FROM public.expense_payments ep
                                                 WHERE ep.expense_id = e.id AND ep.status = 'succeeded'), 0), 2) AS amount
        FROM public.expenses e
        WHERE e.status IN ('approved', 'pending_payment', 'partially_paid')
    ),
    rec_pending AS (
        SELECT f.recurring_template_id, f.description, f.occurrence_date AS due, f.total_amount AS amount
        FROM public.recurring_expense_forecasts f
        JOIN public.recurring_expense_templates t ON t.id = f.recurring_template_id
        WHERE f.status = 'pending' AND f.occurrence_date BETWEEN v_today - 31 AND v_today
          AND t.lifecycle_status = 'active' AND t.approval_status = 'approved'
    ),
    rec_next AS (
        SELECT t.id, t.description, d AS due, t.total_amount AS amount
        FROM public.recurring_expense_templates t
        CROSS JOIN LATERAL public.recurring_expense_occurrences(t.id, v_today + 1, v_to) d
        WHERE t.lifecycle_status = 'active' AND t.approval_status = 'approved'
          AND NOT EXISTS (SELECT 1 FROM public.recurring_expense_forecasts f
                          WHERE f.recurring_template_id = t.id AND f.occurrence_date = d)
    ),
    months AS (
        SELECT (date_trunc('month', m) + interval '1 month - 1 day')::date AS pay_day,
               extract(year FROM m)::int AS y, extract(month FROM m)::int AS mo
        FROM generate_series(date_trunc('month', v_today::timestamp), date_trunc('month', v_to::timestamp), interval '1 month') m
    ),
    payroll AS (
        SELECT mo.pay_day AS due,
               CASE WHEN EXISTS (SELECT 1 FROM public.payroll_records r WHERE r.period_year = mo.y AND r.period_month = mo.mo AND r.status <> 'cancelled')
                    THEN (SELECT COALESCE(sum(r.total_employer_cost), 0) FROM public.payroll_records r
                          WHERE r.period_year = mo.y AND r.period_month = mo.mo AND r.status IN ('draft', 'approved'))
                    ELSE (SELECT COALESCE(sum(pt.total_employer_cost), 0) FROM public.payroll_templates pt WHERE pt.is_active)
               END AS amount,
               EXISTS (SELECT 1 FROM public.payroll_records r WHERE r.period_year = mo.y AND r.period_month = mo.mo AND r.status <> 'cancelled') AS from_records
        FROM months mo
        WHERE mo.pay_day BETWEEN v_today AND v_to
    ),
    items AS (
        SELECT 'expense' AS kind, 'Gasto ' || COALESCE(ref, '') || ' · ' || left(description, 120) AS concept, ref, due, amount
            FROM exp WHERE amount > 0
        UNION ALL
        SELECT 'recurring_expense', 'Gasto recurrente · ' || left(description, 120), NULL, due, amount FROM rec_pending WHERE amount > 0
        UNION ALL
        SELECT 'recurring_expense', 'Gasto recurrente · ' || left(description, 120), NULL, due, amount FROM rec_next WHERE amount > 0
        UNION ALL
        SELECT 'payroll', CASE WHEN from_records THEN 'Nóminas del mes' ELSE 'Nóminas del mes (según plantillas)' END, NULL, due, amount
            FROM payroll WHERE amount > 0
    )
    SELECT COALESCE(sum(amount), 0),
           COALESCE(jsonb_agg(jsonb_build_object('kind', kind, 'concept', concept, 'reference', ref, 'date', due, 'amount', amount)
                    ORDER BY due, concept), '[]'::jsonb)
    INTO v_out_total, v_out
    FROM items;

    RETURN jsonb_build_object(
        'from', v_today, 'to', v_to, 'days', p_days,
        'inflows', jsonb_build_object('total', round(v_in_total, 2), 'items', v_in),
        'outflows', jsonb_build_object('total', round(v_out_total, 2), 'items', v_out),
        'net', round(v_in_total - v_out_total, 2),
        'overdue_receivables', v_overdue,
        'excluded', jsonb_build_array(
            'Saldo bancario actual (no está en la base de datos)',
            'Impuestos: IVA, retenciones de IRPF e Impuesto sobre Sociedades',
            'Facturas ya vencidas (se muestran aparte y no suman)',
            'Facturas rectificativas',
            'Gastos aún no registrados ni previstos',
            'Cuotas de contratos con el cobro bloqueado o con la baja antes de la renovación',
            'Cambios de plan de Care programados (se usa el precio actual)')
    );
END;
$$;
REVOKE ALL ON FUNCTION public.get_cash_forecast(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_cash_forecast(integer) TO authenticated;

COMMIT;
