-- =============================================================================
-- 271 · Ciclo de venta (funciones por rol, 8).
--
-- quotations no guarda cuándo se aceptó (updated_at cambia con cualquier
-- edición). La fecha real está en quotation_acceptances.accepted_at
-- (inmutable). Se expone sin columnas nuevas:
-- - quotation_acceptance_dates: vista con la primera aceptación de cada
--   presupuesto. security_invoker: aplica las RLS de quotation_acceptances
--   (personal con quotations.read; el cliente, solo las suyas).
-- - quotation_first_accepted_at(id): la misma fecha para otras RPC; si un
--   presupuesto Aceptado no tiene fila de aceptación (datos anteriores a 113),
--   usa updated_at y lo marca como estimado.
-- - get_sales_cycle(p_from, p_to): presupuestos aceptados en el periodo con su
--   lead (marketing_lead_quotations) y los días del lead a la aceptación.
--   Media y mediana. quotations.read + marketing.leads.read.
-- Reversión: docs/qa/funciones-por-rol/reversion-271.sql (fuera del repo).
-- =============================================================================
BEGIN;

CREATE OR REPLACE VIEW public.quotation_acceptance_dates
WITH (security_invoker = true) AS
SELECT DISTINCT ON (a.quotation_id)
       a.quotation_id, a.accepted_at, a.quotation_version, a.company_id
FROM public.quotation_acceptances a
ORDER BY a.quotation_id, a.accepted_at ASC, a.id ASC;
REVOKE ALL ON public.quotation_acceptance_dates FROM PUBLIC, anon;
GRANT SELECT ON public.quotation_acceptance_dates TO authenticated;
COMMENT ON VIEW public.quotation_acceptance_dates IS
    '271: primera aceptación de cada presupuesto (fecha de aceptación real). Con las RLS de quotation_acceptances.';

-- Uso interno de otras RPC (no se concede a authenticated).
CREATE OR REPLACE FUNCTION public.quotation_first_accepted_at(p_quotation_id uuid)
RETURNS TABLE (accepted_at timestamptz, estimated boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT COALESCE(
               (SELECT min(a.accepted_at) FROM public.quotation_acceptances a WHERE a.quotation_id = q.id),
               q.updated_at),
           NOT EXISTS (SELECT 1 FROM public.quotation_acceptances a WHERE a.quotation_id = q.id)
    FROM public.quotations q
    WHERE q.id = p_quotation_id AND q.estado = 'Aceptado';
$$;
REVOKE ALL ON FUNCTION public.quotation_first_accepted_at(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_sales_cycle(p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_from date := COALESCE(p_from, public.madrid_today() - 89);
    v_to date := COALESCE(p_to, public.madrid_today());
    v_result jsonb;
BEGIN
    PERFORM public.require_current_worker_permission('quotations.read');
    PERFORM public.require_current_worker_permission('marketing.leads.read');
    IF v_from > v_to THEN RAISE EXCEPTION 'El inicio del periodo no puede ser posterior al final.'; END IF;
    IF v_to - v_from > 1095 THEN RAISE EXCEPTION 'El periodo máximo es de 3 años.'; END IF;

    WITH accepted AS (
        SELECT q.id, q.numero_presupuesto::text AS numero, q.titulo::text AS titulo, q.precio_total,
               x.accepted_at, x.estimated
        FROM public.quotations q
        CROSS JOIN LATERAL public.quotation_first_accepted_at(q.id) x
        WHERE q.estado = 'Aceptado'
          AND (x.accepted_at AT TIME ZONE 'Europe/Madrid')::date BETWEEN v_from AND v_to
    ),
    with_lead AS (
        SELECT a.*, l.id AS lead_id, l.name AS lead_name, l.first_seen_at,
               round(extract(epoch FROM (a.accepted_at - l.first_seen_at)) / 86400.0, 1) AS days
        FROM accepted a
        LEFT JOIN LATERAL (
            SELECT ml.* FROM public.marketing_lead_quotations mlq
            JOIN public.marketing_leads ml ON ml.id = mlq.lead_id
            WHERE mlq.quotation_id = a.id
            ORDER BY ml.first_seen_at ASC LIMIT 1
        ) l ON true
    )
    SELECT jsonb_build_object(
        'from', v_from, 'to', v_to,
        'accepted', (SELECT count(*) FROM with_lead),
        'with_lead', (SELECT count(*) FROM with_lead WHERE lead_id IS NOT NULL),
        'without_lead', (SELECT count(*) FROM with_lead WHERE lead_id IS NULL),
        'avg_days', (SELECT round(avg(days), 1) FROM with_lead WHERE days IS NOT NULL),
        'median_days', (SELECT round((percentile_cont(0.5) WITHIN GROUP (ORDER BY days))::numeric, 1) FROM with_lead WHERE days IS NOT NULL),
        'items', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                    'quotation_id', id, 'numero', numero, 'titulo', titulo, 'precio_total', precio_total,
                    'accepted_at', accepted_at, 'accepted_at_estimated', estimated,
                    'lead_id', lead_id, 'lead_name', lead_name, 'lead_first_seen_at', first_seen_at, 'days', days)
                    ORDER BY accepted_at DESC) FROM with_lead), '[]'::jsonb)
    ) INTO v_result;
    RETURN v_result;
END;
$$;
REVOKE ALL ON FUNCTION public.get_sales_cycle(date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_sales_cycle(date, date) TO authenticated;

COMMIT;
