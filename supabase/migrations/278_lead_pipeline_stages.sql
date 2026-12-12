-- =============================================================================
-- 278 · Embudo con «Propuesta», «Negociación» y «Perdido» y canal del lead
--       (funciones por rol, 7).
--
-- Estados del lead hoy: new, contacted, qualified, disqualified, customer.
-- - Se AMPLÍA el CHECK con negotiation (manual) y lost (perdido, con motivo,
--   distinto de disqualified = «no encaja»). Ninguna fila actual queda fuera y
--   los valores existentes conservan su significado. «Ganado» sigue siendo
--   customer.
-- - «Propuesta» se CALCULA (no se guarda): el lead está en new, contacted o
--   qualified y tiene enlazado un presupuesto Pendiente con una versión oficial
--   enviada al cliente. Sin escrituras automáticas que choquen con el estado
--   manual ni con las analíticas.
-- - lost_reason y lost_at. marketing_update_lead_status admite los estados
--   nuevos; para «Perdido» hace falta el motivo (sobrecarga de 4 parámetros sin
--   valores por defecto, para que la llamada de 3 siga siendo única).
-- - Analíticas existentes: negotiation cuenta como cualificado y lost se
--   devuelve aparte (clave nueva 'lost'). Con los datos de hoy ningún número
--   cambia.
-- - Canal del lead (first_source, first_medium, first_channel, first_touch_at):
--   copia del primer evento de atribución, con la misma fórmula que el embudo
--   («source / medium»). Trigger en marketing_attribution_events (alta y
--   enlace del lead), que nunca hace fallar el registro del evento, y backfill.
--   Así el canal sobrevive a la purga de eventos.
-- - marketing_lead_stage() y get_lead_pipeline(p_from, p_to): leads por etapa
--   y por canal para el inicio de Comercial y Dirección; marketing_get_lead_stages
--   para la lista de leads.
-- - Supresión: si se anonimiza el lead, se borra el motivo de pérdida.
-- Reversión: docs/qa/funciones-por-rol/reversion-278.sql (fuera del repo).
-- =============================================================================
BEGIN;

-- 1. Estados y motivo.
ALTER TABLE public.marketing_leads
    ADD COLUMN IF NOT EXISTS lost_reason text,
    ADD COLUMN IF NOT EXISTS lost_at timestamptz,
    ADD COLUMN IF NOT EXISTS first_source text,
    ADD COLUMN IF NOT EXISTS first_medium text,
    ADD COLUMN IF NOT EXISTS first_channel text,
    ADD COLUMN IF NOT EXISTS first_touch_at timestamptz;

ALTER TABLE public.marketing_leads DROP CONSTRAINT IF EXISTS marketing_leads_status_check;
ALTER TABLE public.marketing_leads ADD CONSTRAINT marketing_leads_status_check
    CHECK (status = ANY (ARRAY['new'::text, 'contacted'::text, 'qualified'::text, 'disqualified'::text, 'customer'::text,
                               'negotiation'::text, 'lost'::text]));
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'marketing_leads_lost_reason_check') THEN
        ALTER TABLE public.marketing_leads ADD CONSTRAINT marketing_leads_lost_reason_check
            CHECK (lost_reason IS NULL OR length(lost_reason) <= 1000);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'marketing_leads_first_channel_check') THEN
        ALTER TABLE public.marketing_leads ADD CONSTRAINT marketing_leads_first_channel_check
            CHECK ((first_source IS NULL OR length(first_source) <= 300)
               AND (first_medium IS NULL OR length(first_medium) <= 300)
               AND (first_channel IS NULL OR length(first_channel) <= 610));
    END IF;
END $$;
COMMENT ON COLUMN public.marketing_leads.lost_reason IS '278: motivo de pérdida (estado lost). Distinto de disqualified (no encaja).';
COMMENT ON COLUMN public.marketing_leads.first_channel IS '278: canal del primer evento de atribución («source / medium»), copiado al registrarse el evento.';

-- 2. Canal del lead.
CREATE OR REPLACE FUNCTION public.marketing_channel_label(p_source text, p_medium text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
    SELECT COALESCE(NULLIF(btrim(lower(p_source)), ''), '(direct)') || ' / ' || COALESCE(NULLIF(btrim(lower(p_medium)), ''), '(none)');
$$;
REVOKE ALL ON FUNCTION public.marketing_channel_label(text, text) FROM PUBLIC, anon;

CREATE OR REPLACE FUNCTION public.marketing_attribution_set_lead_channel()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.lead_id IS NULL THEN RETURN NULL; END IF;
    BEGIN
        UPDATE public.marketing_leads l
        SET first_source = left(NULLIF(btrim(lower(NEW.source)), ''), 300),
            first_medium = left(NULLIF(btrim(lower(NEW.medium)), ''), 300),
            first_channel = left(public.marketing_channel_label(NEW.source, NEW.medium), 610),
            first_touch_at = NEW.event_at
        WHERE l.id = NEW.lead_id
          AND (l.first_touch_at IS NULL OR NEW.event_at < l.first_touch_at);
    EXCEPTION WHEN OTHERS THEN
        -- Nunca impide registrar el evento.
        NULL;
    END;
    RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.marketing_attribution_set_lead_channel() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS marketing_attribution_lead_channel ON public.marketing_attribution_events;
CREATE TRIGGER marketing_attribution_lead_channel
    AFTER INSERT OR UPDATE OF lead_id ON public.marketing_attribution_events
    FOR EACH ROW EXECUTE FUNCTION public.marketing_attribution_set_lead_channel();

-- Backfill con el primer evento de cada lead.
UPDATE public.marketing_leads l
SET first_source = left(NULLIF(btrim(lower(ft.source)), ''), 300),
    first_medium = left(NULLIF(btrim(lower(ft.medium)), ''), 300),
    first_channel = left(public.marketing_channel_label(ft.source, ft.medium), 610),
    first_touch_at = ft.event_at
FROM (
    SELECT DISTINCT ON (e.lead_id) e.lead_id, e.source, e.medium, e.event_at
    FROM public.marketing_attribution_events e
    WHERE e.lead_id IS NOT NULL
    ORDER BY e.lead_id, e.event_at ASC, e.id ASC
) ft
WHERE ft.lead_id = l.id AND l.first_touch_at IS NULL;

-- Supresión: al anonimizar un lead (correo «lead+…@anonimo.invalid») se borra el motivo.
CREATE OR REPLACE FUNCTION public.marketing_leads_clear_lost_reason_on_anonymize()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.email LIKE 'lead+%@anonimo.invalid' AND OLD.email IS DISTINCT FROM NEW.email THEN
        NEW.lost_reason := NULL;
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.marketing_leads_clear_lost_reason_on_anonymize() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS marketing_leads_clear_lost_reason ON public.marketing_leads;
CREATE TRIGGER marketing_leads_clear_lost_reason
    BEFORE UPDATE OF email ON public.marketing_leads
    FOR EACH ROW EXECUTE FUNCTION public.marketing_leads_clear_lost_reason_on_anonymize();

-- 3. Cambio de estado (3 parámetros: la firma de siempre; 4: con el motivo de pérdida).
CREATE OR REPLACE FUNCTION public.marketing_update_lead_status(p_lead_id uuid, p_status text, p_qualification_notes text, p_lost_reason text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_id uuid;
    v_status text;
    v_reason text := NULLIF(btrim(COALESCE(p_lost_reason, '')), '');
BEGIN
    PERFORM public.require_current_worker_permission('marketing.leads.manage');

    v_status := lower(NULLIF(btrim(p_status), ''));
    IF v_status IS NULL OR v_status NOT IN ('new','contacted','qualified','negotiation','disqualified','lost','customer') THEN
        RAISE EXCEPTION 'El estado del lead no es válido.';
    END IF;
    IF v_status = 'lost' AND v_reason IS NULL THEN
        RAISE EXCEPTION 'Indica el motivo por el que se ha perdido el lead.';
    END IF;
    IF v_reason IS NOT NULL AND length(v_reason) > 1000 THEN
        RAISE EXCEPTION 'El motivo no puede superar los 1.000 caracteres.';
    END IF;

    UPDATE public.marketing_leads
    SET status = v_status,
        qualification_notes = CASE
            WHEN p_qualification_notes IS NULL THEN qualification_notes
            ELSE NULLIF(btrim(p_qualification_notes), '')
        END,
        qualified_at = CASE
            WHEN v_status IN ('qualified', 'negotiation') THEN COALESCE(qualified_at, now())
            ELSE qualified_at
        END,
        converted_at = CASE
            WHEN v_status = 'customer' THEN COALESCE(converted_at, now())
            ELSE converted_at
        END,
        lost_reason = CASE WHEN v_status = 'lost' THEN v_reason ELSE NULL END,
        lost_at = CASE WHEN v_status = 'lost' THEN COALESCE(CASE WHEN status = 'lost' THEN lost_at END, now()) ELSE NULL END,
        updated_at = now()
    WHERE id = p_lead_id
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
        RAISE EXCEPTION 'El lead indicado no existe.';
    END IF;

    RETURN v_id;
END;
$$;
REVOKE ALL ON FUNCTION public.marketing_update_lead_status(uuid, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.marketing_update_lead_status(uuid, text, text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.marketing_update_lead_status(p_lead_id uuid, p_status text, p_qualification_notes text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    -- Firma de siempre: mismo comportamiento; «Perdido» necesita la de 4 parámetros (motivo).
    RETURN public.marketing_update_lead_status(p_lead_id, p_status, p_qualification_notes, NULL::text);
END;
$$;

-- 4. Etapa calculada.
CREATE OR REPLACE FUNCTION public.marketing_lead_has_sent_quotation(p_lead_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.marketing_lead_quotations mlq
        JOIN public.quotations q ON q.id = mlq.quotation_id AND q.estado = 'Pendiente'
        WHERE mlq.lead_id = p_lead_id
          AND EXISTS (SELECT 1 FROM public.quotation_official_versions v
                      WHERE v.quotation_id = q.id AND v.client_notified_at IS NOT NULL));
$$;
REVOKE ALL ON FUNCTION public.marketing_lead_has_sent_quotation(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.marketing_lead_stage(p_status text, p_has_sent_quotation boolean)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
    SELECT CASE
        WHEN p_status IN ('new', 'contacted', 'qualified') AND p_has_sent_quotation THEN 'proposal'
        ELSE p_status
    END;
$$;
REVOKE ALL ON FUNCTION public.marketing_lead_stage(text, boolean) FROM PUBLIC, anon;

CREATE OR REPLACE FUNCTION public.marketing_get_lead_stages(p_lead_ids uuid[])
RETURNS TABLE (lead_id uuid, status text, stage text, first_channel text, lost_reason text, lost_at timestamptz)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('marketing.leads.read');
    IF p_lead_ids IS NULL OR cardinality(p_lead_ids) > 1000 THEN
        RAISE EXCEPTION 'Indica entre 1 y 1.000 leads';
    END IF;
    RETURN QUERY
    SELECT l.id, l.status, public.marketing_lead_stage(l.status, public.marketing_lead_has_sent_quotation(l.id)),
           l.first_channel, l.lost_reason, l.lost_at
    FROM public.marketing_leads l WHERE l.id = ANY (p_lead_ids);
END;
$$;
REVOKE ALL ON FUNCTION public.marketing_get_lead_stages(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.marketing_get_lead_stages(uuid[]) TO authenticated;

-- Embudo: leads (vistos por primera vez en el periodo, o todos si no se indica) por etapa y por canal.
CREATE OR REPLACE FUNCTION public.get_lead_pipeline(p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_result jsonb;
BEGIN
    PERFORM public.require_current_worker_permission('marketing.leads.read');
    IF p_from IS NOT NULL AND p_to IS NOT NULL AND p_from > p_to THEN
        RAISE EXCEPTION 'El inicio del periodo no puede ser posterior al final.';
    END IF;
    WITH leads AS (
        SELECT l.id, l.status, COALESCE(l.first_channel, '(sin atribución web)') AS channel,
               public.marketing_lead_stage(l.status, public.marketing_lead_has_sent_quotation(l.id)) AS stage
        FROM public.marketing_leads l
        WHERE (p_from IS NULL OR (l.first_seen_at AT TIME ZONE 'Europe/Madrid')::date >= p_from)
          AND (p_to IS NULL OR (l.first_seen_at AT TIME ZONE 'Europe/Madrid')::date <= p_to)
    ),
    stages(stage, label, ord) AS (VALUES
        ('new', 'Nuevo', 1), ('contacted', 'Contactado', 2), ('qualified', 'Cualificado', 3),
        ('proposal', 'Propuesta', 4), ('negotiation', 'Negociación', 5), ('customer', 'Ganado', 6),
        ('lost', 'Perdido', 7), ('disqualified', 'Descartado', 8))
    SELECT jsonb_build_object(
        'from', p_from, 'to', p_to,
        'total', (SELECT count(*) FROM leads),
        'stages', (SELECT jsonb_agg(jsonb_build_object('stage', s.stage, 'label', s.label,
                        'count', (SELECT count(*) FROM leads l WHERE l.stage = s.stage)) ORDER BY s.ord) FROM stages s),
        'by_channel', COALESCE((SELECT jsonb_agg(row_to_json(c) ORDER BY c.leads DESC, c.channel) FROM (
                SELECT channel, count(*) AS leads,
                       count(*) FILTER (WHERE stage = 'customer') AS won,
                       count(*) FILTER (WHERE stage IN ('proposal', 'negotiation')) AS open_deals,
                       count(*) FILTER (WHERE stage = 'lost') AS lost
                FROM leads GROUP BY channel) c), '[]'::jsonb)
    ) INTO v_result;
    RETURN v_result;
END;
$$;
REVOKE ALL ON FUNCTION public.get_lead_pipeline(date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_lead_pipeline(date, date) TO authenticated;

-- 5. Analíticas existentes (mismas funciones; solo se amplían los estados).
CREATE OR REPLACE FUNCTION public.marketing_get_acquisition_funnel(p_from_date date, p_to_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_from date := COALESCE(p_from_date, CURRENT_DATE - 28);
    v_to date := COALESCE(p_to_date, CURRENT_DATE);
    v_from_ts timestamptz;
    v_to_ts timestamptz;
    v_result jsonb;
BEGIN
    PERFORM public.require_current_worker_permission('marketing.attribution.read');

    IF v_from > v_to THEN
        RAISE EXCEPTION 'El inicio del periodo no puede ser posterior al final.';
    END IF;
    IF v_to - v_from > 1095 THEN
        RAISE EXCEPTION 'El periodo máximo permitido para esta consulta es de 3 años.';
    END IF;

    v_from_ts := v_from::timestamptz;
    v_to_ts := (v_to + 1)::timestamptz;

    WITH period_leads AS (
        SELECT l.*
        FROM public.marketing_leads l
        WHERE l.first_seen_at >= v_from_ts AND l.first_seen_at < v_to_ts
    ),
    first_touch AS (
        SELECT DISTINCT ON (e.lead_id)
               e.lead_id,
               NULLIF(btrim(lower(e.source)), '') AS source,
               NULLIF(btrim(lower(e.medium)), '') AS medium,
               e.campaign_id
        FROM public.marketing_attribution_events e
        JOIN period_leads pl ON pl.id = e.lead_id
        ORDER BY e.lead_id, e.event_at ASC, e.id ASC
    ),
    primary_source AS (
        SELECT DISTINCT ON (s.lead_id) s.lead_id, s.source_type
        FROM public.marketing_lead_sources s
        JOIN period_leads pl ON pl.id = s.lead_id
        ORDER BY s.lead_id, s.source_occurred_at ASC, s.id ASC
    ),
    lead_quotations AS (
        SELECT mlq.lead_id, q.id, q.estado, q.project_id
        FROM public.marketing_lead_quotations mlq
        JOIN period_leads pl ON pl.id = mlq.lead_id
        JOIN public.quotations q ON q.id = mlq.quotation_id
    ),
    lead_invoices AS (
        SELECT DISTINCT x.lead_id, i.id, i.estado, i.importe_a_pagar, i.fecha_pago, i.project_id
        FROM (
            SELECT mli.lead_id, mli.invoice_id FROM public.marketing_lead_invoices mli
            UNION
            SELECT mlq.lead_id, i2.id
            FROM public.marketing_lead_quotations mlq
            JOIN public.invoices i2 ON i2.quotation_id = mlq.quotation_id
        ) x
        JOIN period_leads pl ON pl.id = x.lead_id
        JOIN public.invoices i ON i.id = x.invoice_id
        WHERE lower(i.estado) NOT IN ('borrador','anulada','rectificada')
    ),
    lead_projects AS (
        SELECT lead_id, project_id FROM lead_quotations WHERE project_id IS NOT NULL
        UNION
        SELECT lead_id, project_id FROM lead_invoices WHERE project_id IS NOT NULL
        UNION
        SELECT pl.id, p.id
        FROM period_leads pl
        JOIN public.projects p
          ON (p.client_id = pl.client_id AND pl.client_id IS NOT NULL)
          OR (p.company_id = pl.company_id AND pl.company_id IS NOT NULL)
        WHERE p.created_at >= pl.first_seen_at
    ),
    per_lead AS (
        SELECT pl.id,
               pl.status,
               COALESCE(ps.source_type, 'other') AS source_type,
               CASE WHEN ft.lead_id IS NULL THEN '(sin atribución web)'
                    ELSE COALESCE(ft.source, '(direct)') || ' / ' || COALESCE(ft.medium, '(none)')
               END AS channel,
               ft.campaign_id,
               (SELECT COUNT(*) FROM lead_quotations lq WHERE lq.lead_id = pl.id) AS quotations,
               (SELECT COUNT(*) FROM lead_quotations lq WHERE lq.lead_id = pl.id AND lq.estado = 'Aceptado') AS accepted_quotations,
               (SELECT COUNT(*) FROM lead_invoices li WHERE li.lead_id = pl.id) AS invoices,
               (SELECT COALESCE(SUM(li.importe_a_pagar), 0) FROM lead_invoices li WHERE li.lead_id = pl.id) AS invoiced,
               (SELECT COALESCE(SUM(li.importe_a_pagar), 0) FROM lead_invoices li
                 WHERE li.lead_id = pl.id AND (lower(li.estado) = 'pagada' OR li.fecha_pago IS NOT NULL)) AS collected,
               (SELECT COUNT(DISTINCT lp.project_id) FROM lead_projects lp WHERE lp.lead_id = pl.id) AS projects
        FROM period_leads pl
        LEFT JOIN first_touch ft ON ft.lead_id = pl.id
        LEFT JOIN primary_source ps ON ps.lead_id = pl.id
    ),
    web AS (
        SELECT COUNT(*) AS events,
               COUNT(DISTINCT e.session_id) AS sessions,
               COUNT(DISTINCT e.anonymous_id) AS visitors,
               COUNT(*) FILTER (WHERE e.event_name = 'generate_lead') AS lead_events
        FROM public.marketing_attribution_events e
        WHERE e.event_at >= v_from_ts AND e.event_at < v_to_ts
    )
    SELECT jsonb_build_object(
        'from', v_from,
        'to', v_to,
        'web', (SELECT to_jsonb(web) FROM web),
        'totals', (
            SELECT jsonb_build_object(
                'leads', COUNT(*),
                'qualified', COUNT(*) FILTER (WHERE status IN ('qualified', 'negotiation', 'customer')),
                'customers', COUNT(*) FILTER (WHERE status = 'customer'),
                'disqualified', COUNT(*) FILTER (WHERE status = 'disqualified'),
                'lost', COUNT(*) FILTER (WHERE status = 'lost'),
                'quotations', COALESCE(SUM(quotations), 0),
                'accepted_quotations', COALESCE(SUM(accepted_quotations), 0),
                'invoices', COALESCE(SUM(invoices), 0),
                'invoiced_eur', COALESCE(SUM(invoiced), 0),
                'collected_eur', COALESCE(SUM(collected), 0),
                'projects', COALESCE(SUM(projects), 0)
            ) FROM per_lead
        ),
        'by_source', COALESCE((
            SELECT jsonb_agg(row_to_json(s) ORDER BY s.leads DESC, s.source_type)
            FROM (
                SELECT source_type, COUNT(*) AS leads,
                       COUNT(*) FILTER (WHERE status IN ('qualified', 'negotiation', 'customer')) AS qualified,
                       COUNT(*) FILTER (WHERE status = 'customer') AS customers,
                       COALESCE(SUM(invoiced), 0) AS invoiced_eur
                FROM per_lead GROUP BY source_type
            ) s
        ), '[]'::jsonb),
        'by_channel', COALESCE((
            SELECT jsonb_agg(row_to_json(c) ORDER BY c.leads DESC, c.channel)
            FROM (
                SELECT channel, COUNT(*) AS leads,
                       COUNT(*) FILTER (WHERE status IN ('qualified', 'negotiation', 'customer')) AS qualified,
                       COUNT(*) FILTER (WHERE status = 'customer') AS customers,
                       COALESCE(SUM(quotations), 0) AS quotations,
                       COALESCE(SUM(accepted_quotations), 0) AS accepted_quotations,
                       COALESCE(SUM(invoiced), 0) AS invoiced_eur,
                       COALESCE(SUM(projects), 0) AS projects
                FROM per_lead GROUP BY channel
            ) c
        ), '[]'::jsonb)
    ) INTO v_result;

    RETURN v_result;
END;
$function$

;

CREATE OR REPLACE FUNCTION public.marketing_get_dashboard_summary(p_from_date date DEFAULT NULL::date, p_to_date date DEFAULT NULL::date, p_campaign_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(campaign_uuid uuid, campaign_name text, campaign_platform text, campaign_currency character varying, ad_spend numeric, additional_campaign_costs numeric, total_marketing_cost numeric, impressions bigint, clicks bigint, landing_page_views bigint, platform_reported_leads bigint, attributed_leads bigint, qualified_leads bigint, new_customers bigint, quotations_count bigint, accepted_quotations_count bigint, invoices_count bigint, invoiced_revenue_eur numeric, collected_revenue_eur numeric, roas numeric, invoiced_roi_percent numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_from date := COALESCE(p_from_date, CURRENT_DATE - 29);
    v_to date := COALESCE(p_to_date, CURRENT_DATE);
BEGIN
    PERFORM public.require_current_worker_permission('marketing.dashboard.read');

    IF v_from > v_to THEN
        RAISE EXCEPTION 'El inicio del periodo no puede ser posterior al final.';
    END IF;

    IF v_to - v_from > 1095 THEN
        RAISE EXCEPTION 'El periodo máximo permitido para esta consulta es de 3 años.';
    END IF;

    RETURN QUERY
    WITH campaign_scope AS (
        SELECT c.id, c.name, c.platform, c.currency
        FROM public.marketing_campaigns c
        WHERE p_campaign_id IS NULL OR c.id = p_campaign_id
    ),
    metrics AS (
        SELECT m.campaign_id,
               SUM(m.spend)::numeric AS ad_spend,
               SUM(m.impressions)::bigint AS impressions,
               SUM(m.clicks)::bigint AS clicks,
               SUM(m.landing_page_views)::bigint AS landing_page_views,
               SUM(m.leads)::bigint AS platform_reported_leads
        FROM public.marketing_campaign_daily_metrics m
        WHERE m.metric_date BETWEEN v_from AND v_to
        GROUP BY m.campaign_id
    ),
    extra_costs AS (
        SELECT mce.campaign_id,
               SUM(e.total_amount)::numeric AS additional_campaign_costs
        FROM public.marketing_campaign_expenses mce
        JOIN public.expenses e ON e.id = mce.expense_id
        WHERE mce.cost_role = 'additional_campaign_cost'
          AND e.expense_date BETWEEN v_from AND v_to
          AND e.status IN ('approved','pending_payment','partially_paid','paid')
        GROUP BY mce.campaign_id
    ),
    last_touch AS (
        SELECT DISTINCT ON (e.lead_id)
               e.lead_id, e.campaign_id
        FROM public.marketing_attribution_events e
        WHERE e.lead_id IS NOT NULL
          AND e.campaign_id IS NOT NULL
          AND e.event_at >= v_from::timestamptz
          AND e.event_at < (v_to + 1)::timestamptz
        ORDER BY e.lead_id, e.event_at DESC, e.id DESC
    ),
    lead_totals AS (
        SELECT lt.campaign_id,
               COUNT(DISTINCT lt.lead_id)::bigint AS attributed_leads,
               COUNT(DISTINCT lt.lead_id) FILTER (WHERE l.status IN ('qualified', 'negotiation'))::bigint AS qualified_leads,
               COUNT(DISTINCT lt.lead_id) FILTER (
                   WHERE l.status = 'customer'
                     AND l.converted_at >= v_from::timestamptz
                     AND l.converted_at < (v_to + 1)::timestamptz
               )::bigint AS new_customers
        FROM last_touch lt
        JOIN public.marketing_leads l ON l.id = lt.lead_id
        GROUP BY lt.campaign_id
    ),
    quotation_totals AS (
        SELECT lt.campaign_id,
               COUNT(DISTINCT q.id)::bigint AS quotations_count,
               COUNT(DISTINCT q.id) FILTER (WHERE q.estado = 'Aceptado')::bigint AS accepted_quotations_count
        FROM last_touch lt
        JOIN public.marketing_lead_quotations mlq ON mlq.lead_id = lt.lead_id
        JOIN public.quotations q ON q.id = mlq.quotation_id
        WHERE q.fecha_emision >= v_from::timestamptz
          AND q.fecha_emision < (v_to + 1)::timestamptz
        GROUP BY lt.campaign_id
    ),
    invoice_lead_map AS (
        SELECT mli.lead_id, mli.invoice_id
        FROM public.marketing_lead_invoices mli
        UNION
        SELECT mlq.lead_id, i.id AS invoice_id
        FROM public.marketing_lead_quotations mlq
        JOIN public.invoices i ON i.quotation_id = mlq.quotation_id
        WHERE NOT EXISTS (
            SELECT 1 FROM public.marketing_lead_invoices direct_link
            WHERE direct_link.invoice_id = i.id
        )
    ),
    invoice_totals AS (
        SELECT lt.campaign_id,
               COUNT(DISTINCT i.id) FILTER (
                   WHERE lower(i.estado) NOT IN ('borrador','anulada','rectificada')
               )::bigint AS invoices_count,
               SUM(i.importe_a_pagar) FILTER (
                   WHERE lower(i.estado) NOT IN ('borrador','anulada','rectificada')
               )::numeric AS invoiced_revenue,
               SUM(i.importe_a_pagar) FILTER (
                   WHERE lower(i.estado) NOT IN ('borrador','anulada','rectificada')
                     AND (lower(i.estado) = 'pagada' OR i.fecha_pago IS NOT NULL)
               )::numeric AS collected_revenue
        FROM last_touch lt
        JOIN invoice_lead_map ilm ON ilm.lead_id = lt.lead_id
        JOIN public.invoices i ON i.id = ilm.invoice_id
        WHERE i.fecha_emision >= v_from::timestamptz
          AND i.fecha_emision < (v_to + 1)::timestamptz
        GROUP BY lt.campaign_id
    )
    SELECT cs.id,
           cs.name,
           cs.platform,
           cs.currency,
           COALESCE(m.ad_spend, 0)::numeric,
           COALESCE(ec.additional_campaign_costs, 0)::numeric,
           (COALESCE(m.ad_spend, 0) + COALESCE(ec.additional_campaign_costs, 0))::numeric,
           COALESCE(m.impressions, 0)::bigint,
           COALESCE(m.clicks, 0)::bigint,
           COALESCE(m.landing_page_views, 0)::bigint,
           COALESCE(m.platform_reported_leads, 0)::bigint,
           COALESCE(lt.attributed_leads, 0)::bigint,
           COALESCE(lt.qualified_leads, 0)::bigint,
           COALESCE(lt.new_customers, 0)::bigint,
           COALESCE(qt.quotations_count, 0)::bigint,
           COALESCE(qt.accepted_quotations_count, 0)::bigint,
           COALESCE(it.invoices_count, 0)::bigint,
           COALESCE(it.invoiced_revenue, 0)::numeric,
           COALESCE(it.collected_revenue, 0)::numeric,
           CASE WHEN cs.currency = 'EUR' AND COALESCE(m.ad_spend, 0) > 0
                THEN COALESCE(it.invoiced_revenue, 0) / m.ad_spend
                ELSE NULL END::numeric AS roas,
           CASE WHEN cs.currency = 'EUR' AND (COALESCE(m.ad_spend, 0) + COALESCE(ec.additional_campaign_costs, 0)) > 0
                THEN ((COALESCE(it.invoiced_revenue, 0) - (COALESCE(m.ad_spend, 0) + COALESCE(ec.additional_campaign_costs, 0)))
                     / (COALESCE(m.ad_spend, 0) + COALESCE(ec.additional_campaign_costs, 0))) * 100
                ELSE NULL END::numeric AS invoiced_roi_percent
    FROM campaign_scope cs
    LEFT JOIN metrics m ON m.campaign_id = cs.id
    LEFT JOIN extra_costs ec ON ec.campaign_id = cs.id
    LEFT JOIN lead_totals lt ON lt.campaign_id = cs.id
    LEFT JOIN quotation_totals qt ON qt.campaign_id = cs.id
    LEFT JOIN invoice_totals it ON it.campaign_id = cs.id
    ORDER BY cs.name;
END;
$function$

;

COMMIT;
