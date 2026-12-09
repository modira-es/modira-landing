-- =============================================================================
-- 240 · Datos para las pantallas de las Fases 2 (CRM) y 3 (área de cliente).
-- PROMPT_automatizaciones_cliente.md, puntos 2.5, 2.7, 2.11, 3.1 y 3.3.
--
--  - automation_incidents.client_summary (máx. 500) + set_automation_incident_client_summary.
--  - Ficha interna de servicio por automatización (automation_service_sheet), añadida a
--    get_automations_registry y get_automation_detail. El cobro del hosting (Fase 4)
--    se devuelve como pending_setup; no se inventan valores.
--  - Soporte: comentarios del trabajador y del cliente, y create_automation_support_request
--    (modo warranty / maintenance / quote decidido por el servidor; support_tickets.request_kind).
--  - Cliente: get_client_service_overview amplía cada automatización (instalación, garantía,
--    mantenimiento, consumo de 30 días, support_mode); get_client_automation_detail,
--    get_client_pending_deliveries y get_client_projects_service.
--
-- Solo añade: ninguna fila existente cambia (columnas nuevas nulas). Sin bloque hosting
-- del cliente: llegará con la Fase 4.
-- Reversión: docs/propuestas/reversion-240.md
-- =============================================================================
BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Resumen para el cliente en las incidencias de automatización (Fase 2.7)
-- -----------------------------------------------------------------------------
ALTER TABLE public.automation_incidents
    ADD COLUMN IF NOT EXISTS client_summary text,
    ADD COLUMN IF NOT EXISTS client_summary_updated_at timestamptz,
    ADD COLUMN IF NOT EXISTS client_summary_updated_by uuid REFERENCES public.workers(id) ON DELETE SET NULL;
ALTER TABLE public.automation_incidents DROP CONSTRAINT IF EXISTS automation_incidents_client_summary_len;
ALTER TABLE public.automation_incidents ADD CONSTRAINT automation_incidents_client_summary_len
    CHECK (client_summary IS NULL OR char_length(client_summary) <= 500);
COMMENT ON COLUMN public.automation_incidents.client_summary IS
    'Único texto de la incidencia que ve el cliente (máx. 500). Nunca el mensaje de error de n8n.';

CREATE OR REPLACE FUNCTION public.set_automation_incident_client_summary(p_incident_id uuid, p_summary text)
RETURNS public.automation_incidents
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old public.automation_incidents;
    v_new public.automation_incidents;
    v_text text := NULLIF(btrim(COALESCE(p_summary, '')), '');
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:incident:' || auth.uid()::text, 120, 3600);
    IF v_text IS NOT NULL AND char_length(v_text) > 500 THEN
        RAISE EXCEPTION 'El resumen para el cliente no puede superar 500 caracteres';
    END IF;
    SELECT * INTO v_old FROM public.automation_incidents WHERE id = p_incident_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Incidencia no encontrada'; END IF;
    UPDATE public.automation_incidents SET
        client_summary = v_text, client_summary_updated_at = now(),
        client_summary_updated_by = public.current_worker_id()
    WHERE id = p_incident_id
    RETURNING * INTO v_new;
    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
    VALUES (auth.uid(), v_new.company_id, 'automation_incident.client_summary_set', 'automation_incident', v_new.id,
            'Resumen para el cliente de la incidencia actualizado',
            jsonb_build_object('automation_id', v_new.automation_id, 'had_summary', v_old.client_summary IS NOT NULL,
                               'has_summary', v_text IS NOT NULL, 'worker_id', public.current_worker_id()));
    RETURN v_new;
END;
$$;
REVOKE ALL ON FUNCTION public.set_automation_incident_client_summary(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_automation_incident_client_summary(uuid, text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 2. Ayudantes internos: coberturas de una automatización, nombres de modalidad,
--    contrato de mantenimiento de un proyecto y modo de ayuda del cliente.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.hosting_tier_label(p_tier text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT CASE p_tier
        WHEN 'none' THEN 'Sin hosting'
        WHEN 'basic' THEN 'Hosting Básico'
        WHEN 'professional' THEN 'Hosting Profesional'
        WHEN 'advanced' THEN 'Hosting Avanzado'
    END;
$$;
REVOKE ALL ON FUNCTION public.hosting_tier_label(text) FROM PUBLIC, anon, authenticated;

-- Todas las coberturas (no programadas) que alcanzan a una automatización: por
-- elemento propio o, si su asignación está confirmada, por su proyecto.
CREATE OR REPLACE FUNCTION public.automation_coverages(p_automation_id uuid)
RETURNS TABLE (coverage_id uuid, coverage_type text, title text, starts_on date, ends_on date,
               lifecycle text, maintenance_contract_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT c.id, c.coverage_type, c.title, c.starts_on, c.ends_on,
           public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on, public.madrid_today()),
           c.maintenance_contract_id
    FROM public.automations a
    JOIN public.service_coverages c ON c.company_id = a.company_id
    WHERE a.id = p_automation_id
      AND c.status <> 'scheduled'
      AND (EXISTS (SELECT 1 FROM public.service_coverage_items i WHERE i.coverage_id = c.id AND i.automation_id = a.id)
           OR (a.project_id IS NOT NULL AND a.client_assignment_confirmed_at IS NOT NULL
               AND (c.project_id = a.project_id
                    OR EXISTS (SELECT 1 FROM public.service_coverage_items i
                               WHERE i.coverage_id = c.id AND i.item_type = 'project' AND i.project_id = a.project_id))));
$$;
REVOKE ALL ON FUNCTION public.automation_coverages(uuid) FROM PUBLIC, anon, authenticated;

-- Contrato de mantenimiento vigente (activo o pausado) que incluye el proyecto.
CREATE OR REPLACE FUNCTION public.project_maintenance_contract(p_project_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT jsonb_build_object('id', mc.id, 'plan_name', mc.nombre_plan, 'estado', mc.estado,
                              'fecha_inicio', mc.fecha_inicio, 'contracted_at', mc.contracted_at)
    FROM public.maintenance_contract_projects mcp
    JOIN public.maintenance_contracts mc ON mc.id = mcp.maintenance_contract_id
    WHERE mcp.project_id = p_project_id AND mc.estado IN ('activo', 'pausado')
    ORDER BY (mc.estado = 'activo') DESC, mc.fecha_inicio DESC NULLS LAST
    LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.project_maintenance_contract(uuid) FROM PUBLIC, anon, authenticated;

-- Tabla de 3.3: garantía vigente → warranty; si no, mantenimiento vigente →
-- maintenance; si no, todo fallo se presupuesta (quote). El hosting no cuenta.
CREATE OR REPLACE FUNCTION public.client_automation_support_mode(p_automation_id uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT CASE
        WHEN EXISTS (SELECT 1 FROM public.automation_coverages(p_automation_id) c
                     WHERE c.coverage_type = 'warranty' AND c.lifecycle IN ('active', 'expiring')) THEN 'warranty'
        WHEN EXISTS (SELECT 1 FROM public.automation_coverages(p_automation_id) c
                     WHERE c.coverage_type = 'maintenance' AND c.lifecycle IN ('active', 'expiring', 'paused')) THEN 'maintenance'
        ELSE 'quote'
    END;
$$;
REVOKE ALL ON FUNCTION public.client_automation_support_mode(uuid) FROM PUBLIC, anon, authenticated;

-- ¿Puede el cliente actual ver esta automatización? (misma regla que la 226/235)
CREATE OR REPLACE FUNCTION public.current_client_can_see_automation(p_automation_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT auth.uid() IS NOT NULL AND public.current_user_is_active() AND NOT public.current_user_is_worker_account()
       AND EXISTS (SELECT 1 FROM public.automations a
                   WHERE a.id = p_automation_id AND a.scope = 'client'
                     AND a.company_id IS NOT NULL AND a.company_id = public.current_user_company_id()
                     AND a.client_visible AND a.client_assignment_confirmed_at IS NOT NULL
                     AND NOT COALESCE(a.external_archived, false));
$$;
REVOKE ALL ON FUNCTION public.current_client_can_see_automation(uuid) FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 3. Ficha interna de servicio de una automatización (Fase 2.5). Lo que depende
--    de la Fase 4 (cobro del hosting) se devuelve como pending_setup, sin inventar.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.automation_service_sheet(p_automation_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT jsonb_build_object(
        'project_estado', p.estado,
        'project_closure_type', p.closure_type,
        'hosting_tier', p.hosting_tier,
        'hosting_tier_label', public.hosting_tier_label(p.hosting_tier),
        'delivered_at', p.delivered_at,
        'approved_at', p.approved_at,
        'approval_method', p.approval_method,
        'in_service_at', p.in_service_at,
        'hosting_status', CASE
            WHEN p.id IS NULL THEN 'no_project'
            WHEN p.hosting_tier IS NULL THEN 'not_set'
            WHEN p.hosting_tier = 'none' THEN 'not_applicable'
            WHEN s.id IS NULL THEN 'not_started'
            ELSE s.hosting_billing_status END,
        'hosting_billing', CASE
            WHEN p.id IS NULL OR p.hosting_tier IS NULL OR p.hosting_tier = 'none' THEN NULL
            WHEN public.project_maintenance_contract(p.id) IS NOT NULL THEN 'included_in_maintenance'
            ELSE 'billed_separately' END,
        'warranty', (
            SELECT CASE
                WHEN bool_or(c.lifecycle IN ('active', 'expiring')) THEN
                    jsonb_build_object('state', 'active', 'until', max(c.ends_on) FILTER (WHERE c.lifecycle IN ('active', 'expiring')))
                WHEN count(*) > 0 THEN jsonb_build_object('state', 'finished', 'until', max(c.ends_on))
                ELSE jsonb_build_object('state', 'none') END
            FROM public.automation_coverages(a.id) c WHERE c.coverage_type = 'warranty'),
        'maintenance', COALESCE(
            (SELECT jsonb_build_object('plan_name', COALESCE(mc.nombre_plan, c.title), 'contract_id', mc.id,
                                       'estado', mc.estado, 'via', 'coverage')
             FROM public.automation_coverages(a.id) c
             LEFT JOIN public.maintenance_contracts mc ON mc.id = c.maintenance_contract_id
             WHERE c.coverage_type = 'maintenance' AND c.lifecycle IN ('active', 'expiring', 'paused')
             ORDER BY c.starts_on DESC LIMIT 1),
            (SELECT x || jsonb_build_object('contract_id', x ->> 'id', 'via', 'project')
             FROM public.project_maintenance_contract(p.id) x WHERE x IS NOT NULL)),
        'activation', CASE WHEN s.id IS NULL THEN NULL ELSE jsonb_build_object(
            'activated_at', s.activated_at, 'activation_date', s.activation_date,
            'hosting_billing_status', s.hosting_billing_status, 'warranty_coverage_id', s.warranty_coverage_id) END
    )
    FROM public.automations a
    LEFT JOIN public.projects p ON p.id = a.project_id
    LEFT JOIN public.project_service_activations s ON s.project_id = p.id
    WHERE a.id = p_automation_id;
$$;
REVOKE ALL ON FUNCTION public.automation_service_sheet(uuid) FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 4. Soporte: comentarios del trabajador y solicitudes de ayuda por automatización
-- -----------------------------------------------------------------------------
ALTER TABLE public.support_tickets
    ADD COLUMN IF NOT EXISTS request_kind text;
ALTER TABLE public.support_tickets DROP CONSTRAINT IF EXISTS support_tickets_request_kind_check;
ALTER TABLE public.support_tickets ADD CONSTRAINT support_tickets_request_kind_check
    CHECK (request_kind IS NULL OR request_kind IN ('warranty', 'maintenance', 'quote'));
ALTER TABLE public.support_tickets DROP CONSTRAINT IF EXISTS support_tickets_automation_requires_id;
ALTER TABLE public.support_tickets ADD CONSTRAINT support_tickets_automation_requires_id
    CHECK (category <> 'automation' OR automation_id IS NOT NULL);
COMMENT ON COLUMN public.support_tickets.request_kind IS
    'Solicitudes de automatización: warranty (sin coste), maintenance (horas del plan) o quote (presupuesto de corrección). Lo fija el servidor según lo contratado.';

CREATE OR REPLACE FUNCTION public.add_support_ticket_comment(p_ticket_id uuid, p_body text, p_visible_to_client boolean DEFAULT true)
RETURNS public.support_ticket_events
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_ticket public.support_tickets;
    v_event public.support_ticket_events;
    v_body text := btrim(COALESCE(p_body, ''));
BEGIN
    PERFORM public.require_current_worker_permission('support.update');
    PERFORM public.enforce_security_rate_limit('support:comment:' || auth.uid()::text, 120, 3600);
    IF char_length(v_body) < 2 OR char_length(v_body) > 5000 THEN
        RAISE EXCEPTION 'El comentario debe tener entre 2 y 5000 caracteres';
    END IF;
    SELECT * INTO v_ticket FROM public.support_tickets WHERE id = p_ticket_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud no encontrada'; END IF;
    INSERT INTO public.support_ticket_events (ticket_id, author_type, author_user_id, event_type, body, visible_to_client)
    VALUES (p_ticket_id, 'worker', auth.uid(), 'comment', v_body, COALESCE(p_visible_to_client, true))
    RETURNING * INTO v_event;
    RETURN v_event;
END;
$$;
REVOKE ALL ON FUNCTION public.add_support_ticket_comment(uuid, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.add_support_ticket_comment(uuid, text, boolean) TO authenticated;

-- El cliente añade información a una solicitud suya abierta (incidencias incluidas).
CREATE OR REPLACE FUNCTION public.add_client_support_ticket_comment(p_ticket_id uuid, p_body text)
RETURNS public.support_ticket_events
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_ticket public.support_tickets;
    v_event public.support_ticket_events;
    v_body text := btrim(COALESCE(p_body, ''));
BEGIN
    IF auth.uid() IS NULL OR NOT public.current_user_is_active() OR public.current_user_is_worker_account() THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('support:client_comment:' || auth.uid()::text, 30, 3600);
    IF char_length(v_body) < 2 OR char_length(v_body) > 5000 THEN
        RAISE EXCEPTION 'El mensaje debe tener entre 2 y 5000 caracteres';
    END IF;
    SELECT * INTO v_ticket FROM public.support_tickets WHERE id = p_ticket_id;
    IF NOT FOUND OR NOT ((v_ticket.company_id IS NOT NULL AND v_ticket.company_id = public.current_user_company_id())
                         OR (v_ticket.company_id IS NULL AND v_ticket.user_id = auth.uid())) THEN
        RAISE EXCEPTION 'Solicitud no encontrada';
    END IF;
    IF v_ticket.estado = 'cerrado' THEN RAISE EXCEPTION 'La solicitud ya está cerrada'; END IF;
    INSERT INTO public.support_ticket_events (ticket_id, author_type, author_user_id, event_type, body, visible_to_client)
    VALUES (p_ticket_id, 'client', auth.uid(), 'comment', v_body, true)
    RETURNING * INTO v_event;
    PERFORM public.notify_workers(NULL, 'support.update', 'system', 'Nuevo mensaje del cliente',
        'El cliente ha añadido información a «' || COALESCE(v_ticket.titulo, 'una solicitud') || '».',
        jsonb_build_object('ticket_id', p_ticket_id, 'event', 'support_client_comment'));
    RETURN v_event;
END;
$$;
REVOKE ALL ON FUNCTION public.add_client_support_ticket_comment(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.add_client_support_ticket_comment(uuid, text) TO authenticated;

-- Botón de ayuda según lo contratado (3.3). El modo lo decide el servidor.
CREATE OR REPLACE FUNCTION public.create_automation_support_request(p_automation_id uuid, p_titulo text, p_descripcion text)
RETURNS public.support_tickets
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_a public.automations;
    v_ticket public.support_tickets;
    v_mode text;
    v_title text := btrim(COALESCE(p_titulo, ''));
    v_desc text := btrim(COALESCE(p_descripcion, ''));
    v_incident uuid;
BEGIN
    IF NOT public.current_client_can_see_automation(p_automation_id) THEN
        RAISE EXCEPTION 'Automatización no encontrada' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('support:create:' || auth.uid()::text, 20, 3600);
    IF char_length(v_title) < 3 OR char_length(v_title) > 200 THEN
        RAISE EXCEPTION 'El asunto debe tener entre 3 y 200 caracteres';
    END IF;
    IF char_length(v_desc) < 10 OR char_length(v_desc) > 5000 THEN
        RAISE EXCEPTION 'Describe el problema (entre 10 y 5.000 caracteres)';
    END IF;
    SELECT * INTO v_a FROM public.automations WHERE id = p_automation_id;
    v_mode := public.client_automation_support_mode(p_automation_id);

    INSERT INTO public.support_tickets (user_id, company_id, titulo, descripcion, prioridad, estado, category,
                                        automation_id, project_id, request_kind)
    VALUES (auth.uid(), v_a.company_id, v_title, v_desc, 'normal', 'abierto', 'automation',
            v_a.id, v_a.project_id, v_mode)
    RETURNING * INTO v_ticket;
    INSERT INTO public.support_ticket_events (ticket_id, author_type, author_user_id, event_type, body, visible_to_client)
    VALUES (v_ticket.id, 'client', auth.uid(), 'comment', v_desc, true);

    -- Vincula la incidencia abierta de la automatización, si no tenía solicitud.
    SELECT i.id INTO v_incident FROM public.automation_incidents i
    WHERE i.automation_id = v_a.id AND i.status IN ('open', 'investigating') AND i.support_ticket_id IS NULL
    ORDER BY i.opened_at DESC LIMIT 1;
    IF v_incident IS NOT NULL THEN
        UPDATE public.automation_incidents SET support_ticket_id = v_ticket.id WHERE id = v_incident;
    END IF;

    PERFORM public.notify_workers(v_a.owner_worker_id, CASE WHEN v_mode = 'quote' THEN 'quotations.create' ELSE 'support.update' END,
        'automation',
        CASE v_mode WHEN 'warranty' THEN 'Fallo reportado en garantía'
                    WHEN 'maintenance' THEN 'Incidencia de mantenimiento'
                    ELSE 'Solicitud de presupuesto de corrección' END,
        'El cliente ha abierto una solicitud sobre «' || v_a.nombre || '»: ' || v_title,
        jsonb_build_object('ticket_id', v_ticket.id, 'automation_id', v_a.id, 'request_kind', v_mode,
                           'event', 'automation_support_request'));
    RETURN v_ticket;
END;
$$;
REVOKE ALL ON FUNCTION public.create_automation_support_request(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_automation_support_request(uuid, text, text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 5. Área de cliente: detalle de automatización, entregas pendientes y servicio
--    de cada proyecto (Fase 3.1). Sin errores en bruto, nodos, ids externos ni URLs.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_client_automation_detail(p_automation_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_a public.automations;
    v_today date := public.madrid_today();
    v_maint jsonb;
BEGIN
    IF NOT public.current_client_can_see_automation(p_automation_id) THEN
        RAISE EXCEPTION 'Automatización no encontrada' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_a FROM public.automations WHERE id = p_automation_id;

    SELECT jsonb_build_object(
        'plan_name', COALESCE(mc.nombre_plan, c.title),
        'period_end', sp.period_end,
        'remaining_minutes', CASE WHEN sp.allowance_hours IS NULL THEN NULL
            ELSE round((sp.allowance_hours + COALESCE(sp.carried_over_hours, 0)) * 60) - (u ->> 'minutes_counted')::bigint END,
        'allowance_minutes', CASE WHEN sp.allowance_hours IS NULL THEN NULL
            ELSE round((sp.allowance_hours + COALESCE(sp.carried_over_hours, 0)) * 60) END)
    INTO v_maint
    FROM public.automation_coverages(p_automation_id) c
    LEFT JOIN public.maintenance_contracts mc ON mc.id = c.maintenance_contract_id
    LEFT JOIN LATERAL (SELECT * FROM public.service_coverage_periods p
                       WHERE p.coverage_id = c.coverage_id AND v_today BETWEEN p.period_start AND p.period_end
                       ORDER BY p.period_start DESC LIMIT 1) sp ON true
    LEFT JOIN LATERAL public.service_coverage_period_usage(sp.id) u ON sp.id IS NOT NULL
    WHERE c.coverage_type = 'maintenance' AND c.lifecycle IN ('active', 'expiring', 'paused')
    ORDER BY c.starts_on DESC LIMIT 1;

    RETURN jsonb_build_object(
        'generated_at', now(),
        'automation', jsonb_build_object(
            'id', v_a.id, 'name', v_a.nombre, 'purpose', v_a.purpose,
            'project_name', (SELECT p.nombre FROM public.projects p WHERE p.id = v_a.project_id AND p.company_id = v_a.company_id),
            'installed_on', v_a.installed_on,
            'health', CASE WHEN v_a.external_missing_since IS NOT NULL THEN 'review' ELSE v_a.health_status END,
            'active', COALESCE(v_a.external_active, v_a.estado = 'activo'),
            'last_execution_at', v_a.last_execution_at,
            'last_execution_ok', CASE WHEN v_a.last_execution_status IS NULL THEN NULL ELSE v_a.last_execution_status = 'exito' END),
        'warranty_until', (SELECT max(c.ends_on) FROM public.automation_coverages(p_automation_id) c
                           WHERE c.coverage_type = 'warranty' AND c.lifecycle IN ('active', 'expiring')),
        'maintenance', v_maint,
        'support_mode', public.client_automation_support_mode(p_automation_id),
        'runs', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'started_at', COALESCE(r.inicio, r.created_at),
                'result', CASE WHEN r.estado = 'exito' THEN 'success' WHEN r.estado = 'error' THEN 'error'
                               WHEN r.estado IN ('pendiente', 'ejecutando', 'en_espera') THEN 'running' ELSE 'other' END,
                'duration_seconds', CASE WHEN r.duracion_ms IS NULL THEN NULL ELSE round(r.duracion_ms / 1000.0, 1) END)
                ORDER BY COALESCE(r.inicio, r.created_at) DESC)
            FROM (SELECT * FROM public.automation_runs WHERE automation_id = p_automation_id
                  ORDER BY COALESCE(inicio, created_at) DESC LIMIT 50) r
        ), '[]'::jsonb),
        'incidents', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', i.id, 'opened_at', i.opened_at,
                'status', CASE WHEN i.status IN ('open', 'investigating') THEN 'open' ELSE 'resolved' END,
                'resolved_at', i.resolved_at,
                'summary', COALESCE(i.client_summary, 'Detectamos un fallo y lo estamos revisando'))
                ORDER BY i.opened_at DESC)
            FROM public.automation_incidents i
            WHERE i.automation_id = p_automation_id AND i.company_id = v_a.company_id
              AND (i.opened_at > now() - interval '90 days' OR i.status IN ('open', 'investigating'))
        ), '[]'::jsonb),
        'stats_30d', (
            SELECT jsonb_build_object(
                'runs', count(*),
                'success_rate', round(100.0 * count(*) FILTER (WHERE r.estado = 'exito')
                                      / NULLIF(count(*) FILTER (WHERE r.estado IN ('exito', 'error')), 0), 1),
                'avg_duration_seconds', round(avg(r.duracion_ms) FILTER (WHERE r.estado = 'exito') / 1000.0, 1))
            FROM public.automation_runs r
            WHERE r.automation_id = p_automation_id AND COALESCE(r.inicio, r.created_at) > now() - interval '30 days'),
        'usage_monthly', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'month', to_char(m.month, 'YYYY-MM'), 'runs', m.runs, 'success_rate', m.success_rate,
                'avg_duration_seconds', m.avg_s) ORDER BY m.month)
            FROM (
                SELECT g.month,
                       count(r.id) AS runs,
                       round(100.0 * count(r.id) FILTER (WHERE r.estado = 'exito')
                             / NULLIF(count(r.id) FILTER (WHERE r.estado IN ('exito', 'error')), 0), 1) AS success_rate,
                       round(avg(r.duracion_ms) FILTER (WHERE r.estado = 'exito') / 1000.0, 1) AS avg_s
                FROM generate_series(date_trunc('month', v_today::timestamp) - interval '5 months',
                                     date_trunc('month', v_today::timestamp), interval '1 month') g(month)
                LEFT JOIN public.automation_runs r ON r.automation_id = p_automation_id
                     AND date_trunc('month', (COALESCE(r.inicio, r.created_at) AT TIME ZONE 'Europe/Madrid')) = g.month
                GROUP BY g.month
            ) m
        ), '[]'::jsonb),
        'open_requests', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('id', t.id, 'titulo', t.titulo, 'estado', t.estado,
                                                'request_kind', t.request_kind, 'created_at', t.created_at)
                             ORDER BY t.created_at DESC)
            FROM public.support_tickets t
            WHERE t.automation_id = p_automation_id AND t.company_id = v_a.company_id AND t.estado <> 'cerrado'
        ), '[]'::jsonb)
    );
END;
$$;
REVOKE ALL ON FUNCTION public.get_client_automation_detail(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_client_automation_detail(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_client_pending_deliveries()
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_company uuid;
    v_today date := public.madrid_today();
BEGIN
    IF auth.uid() IS NULL OR NOT public.current_user_is_active() OR public.current_user_is_worker_account() THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    v_company := public.current_user_company_id();
    IF v_company IS NULL THEN RETURN '[]'::jsonb; END IF;

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'project_id', p.id,
            'project_name', p.nombre,
            'acceptance_id', a.id,
            'delivery_number', a.delivery_number,
            'delivered_at', a.delivered_at,
            'delivery_note', a.delivery_note,
            'review_scope', a.review_scope,
            'review_subject', a.review_subject,
            'status', a.status,
            'paused', a.status = 'paused',
            'deadline_on', a.deadline_on,
            'deadline_at', a.deadline_at,
            'remaining_business_days', CASE WHEN a.status = 'paused' THEN a.remaining_business_days_at_pause
                                            ELSE GREATEST(public.business_days_between(v_today, a.deadline_on), 0) END,
            'incidents', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', t.id, 'titulo', t.titulo, 'descripcion', t.descripcion, 'estado', t.estado,
                    'created_at', t.created_at, 'resolution', t.resolution, 'resolution_type', t.resolution_type,
                    'resolved_at', t.resolved_at,
                    'events', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object('id', e.id, 'author_type', e.author_type, 'event_type', e.event_type,
                                                            'body', e.body, 'created_at', e.created_at) ORDER BY e.created_at)
                        FROM public.support_ticket_events e WHERE e.ticket_id = t.id AND e.visible_to_client
                    ), '[]'::jsonb)) ORDER BY t.created_at)
                FROM public.support_tickets t
                WHERE t.category = 'delivery_incident' AND t.delivery_acceptance_id IN (
                    SELECT x.id FROM public.project_delivery_acceptances x
                    WHERE x.project_id = p.id AND x.delivery_number = a.delivery_number)
            ), '[]'::jsonb)) ORDER BY a.deadline_on NULLS LAST)
        FROM public.projects p
        JOIN public.project_delivery_acceptances a ON a.project_id = p.id AND a.status IN ('pending', 'paused')
        WHERE p.company_id = v_company AND p.estado = 'Aprobación pendiente'
    ), '[]'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION public.get_client_pending_deliveries() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_client_pending_deliveries() TO authenticated;

-- Servicio de cada proyecto que ve el cliente: modalidad con nombre comercial,
-- garantía vigente y mantenimiento que lo cubre (3.1, último punto).
CREATE OR REPLACE FUNCTION public.get_client_projects_service()
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_company uuid;
    v_today date := public.madrid_today();
BEGIN
    IF auth.uid() IS NULL OR NOT public.current_user_is_active() OR public.current_user_is_worker_account() THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    v_company := public.current_user_company_id();
    IF v_company IS NULL THEN RETURN '[]'::jsonb; END IF;
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'project_id', p.id,
            'hosting_label', public.hosting_tier_label(p.hosting_tier),
            'delivered_at', p.delivered_at,
            'approved_at', p.approved_at,
            'approval_method', CASE WHEN p.approval_method IS NULL THEN NULL
                WHEN p.approval_method IN ('client', 'automatic') THEN p.approval_method ELSE 'modira' END,
            'in_service_at', p.in_service_at,
            'warranty_until', (
                SELECT max(c.ends_on) FROM public.service_coverages c
                WHERE c.company_id = v_company AND c.coverage_type = 'warranty' AND c.status <> 'scheduled'
                  AND public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on, v_today) IN ('active', 'expiring')
                  AND (c.project_id = p.id OR EXISTS (SELECT 1 FROM public.service_coverage_items i
                                                      WHERE i.coverage_id = c.id AND i.item_type = 'project' AND i.project_id = p.id))),
            'maintenance_plan', (public.project_maintenance_contract(p.id) ->> 'plan_name')))
        FROM public.projects p
        WHERE p.company_id = v_company
    ), '[]'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION public.get_client_projects_service() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_client_projects_service() TO authenticated;

-- -----------------------------------------------------------------------------
-- 6. RPC existentes ampliadas (misma firma y tipo de retorno)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_automations_registry()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    PERFORM public.require_current_worker_permission('automations.read');
    RETURN jsonb_build_object(
        'generated_at', now(),
        'automations', COALESCE((
            SELECT jsonb_agg(row_to_json(x) ORDER BY x.nombre)
            FROM (
                SELECT a.id, a.nombre, a.descripcion, a.estado, a.scope, a.company_id, c.company_name,
                       a.project_id, p.nombre AS project_name, a.provider_code, pr.name AS provider_name,
                       a.connection_id, cn.name AS connection_name,
                       a.external_id, a.external_url, a.external_project_name, a.external_folder_path, a.external_tags,
                       a.external_active, a.external_archived, a.external_missing_since, a.trigger_types, a.integrations,
                       a.frecuencia, a.owner_worker_id, w.display_name AS owner_name, a.purpose, a.technology,
                       a.criticality, a.health_status, a.health_changed_at, a.last_execution_at, a.last_execution_status,
                       a.ultima_ejecucion_exitosa AS last_success_at, a.last_error_at, a.last_error_message, a.last_synced_at,
                       a.classification_source, a.error_workflow_configured, a.created_at,
                       -- 235
                       a.classified_at, a.client_visible, a.client_assignment_confirmed_at, a.client_assignment_confirmed_by,
                       a.installed_on, a.complexity,
                       -- 240: ficha de servicio (proyecto, modalidad, entrega, garantía, mantenimiento)
                       public.automation_service_sheet(a.id) AS service,
                       public.automation_assignment_is_locked(a) AS assignment_locked,
                       (SELECT q.id FROM public.automation_assignment_change_requests q
                        WHERE q.automation_id = a.id AND q.status = 'pending') AS pending_assignment_request_id,
                       (SELECT count(*) FROM public.automation_runs r WHERE r.automation_id = a.id AND COALESCE(r.inicio, r.created_at) > now() - interval '24 hours') AS runs_24h,
                       (SELECT count(*) FROM public.automation_runs r WHERE r.automation_id = a.id AND r.estado = 'error' AND COALESCE(r.inicio, r.created_at) > now() - interval '24 hours') AS errors_24h,
                       (SELECT count(*) FROM public.automation_runs r WHERE r.automation_id = a.id AND COALESCE(r.inicio, r.created_at) > now() - interval '7 days') AS runs_7d,
                       (SELECT count(*) FROM public.automation_runs r WHERE r.automation_id = a.id AND r.estado = 'error' AND COALESCE(r.inicio, r.created_at) > now() - interval '7 days') AS errors_7d,
                       (SELECT count(*) FROM public.automation_incidents i WHERE i.automation_id = a.id AND i.status IN ('open', 'investigating')) AS open_incidents
                FROM public.automations a
                LEFT JOIN public.companies c ON c.id = a.company_id
                LEFT JOIN public.projects p ON p.id = a.project_id
                LEFT JOIN public.automation_providers pr ON pr.code = a.provider_code
                LEFT JOIN public.automation_connections cn ON cn.id = a.connection_id
                LEFT JOIN public.workers w ON w.id = a.owner_worker_id
            ) x
        ), '[]'::jsonb),
        'connections', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', cn.id, 'name', cn.name, 'provider_code', cn.provider_code, 'status', cn.status,
                'last_sync_at', cn.last_sync_at, 'last_sync_status', cn.last_sync_status,
                'expected_sync_interval_seconds', cn.expected_sync_interval_seconds) ORDER BY cn.name)
            FROM public.automation_connections cn
        ), '[]'::jsonb),
        'incidents', COALESCE((
            SELECT jsonb_agg(row_to_json(x) ORDER BY x.opened_at DESC)
            FROM (
                SELECT i.id, i.automation_id, a.nombre AS automation_name, i.scope, i.company_id, c.company_name,
                       i.title, i.severity, i.status, i.source, i.opened_at, i.last_failure_at, i.failure_count,
                       i.last_error_message, i.recovered_at, i.assigned_worker_id, w.display_name AS assigned_name,
                       i.resolved_at, i.resolution
                FROM public.automation_incidents i
                JOIN public.automations a ON a.id = i.automation_id
                LEFT JOIN public.companies c ON c.id = i.company_id
                LEFT JOIN public.workers w ON w.id = i.assigned_worker_id
                WHERE i.status IN ('open', 'investigating') OR i.resolved_at > now() - interval '30 days'
                ORDER BY i.opened_at DESC
                LIMIT 300
            ) x
        ), '[]'::jsonb),
        'recent_failures', COALESCE((
            SELECT jsonb_agg(row_to_json(x))
            FROM (
                SELECT r.id, r.automation_id, a.nombre AS automation_name, a.scope, c.company_name,
                       COALESCE(r.inicio, r.created_at) AS started_at, r.error, r.error_node, r.trigger_mode
                FROM public.automation_runs r
                JOIN public.automations a ON a.id = r.automation_id
                LEFT JOIN public.companies c ON c.id = a.company_id
                WHERE r.estado = 'error'
                ORDER BY COALESCE(r.inicio, r.created_at) DESC
                LIMIT 20
            ) x
        ), '[]'::jsonb)
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_automation_detail(p_automation_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_result jsonb;
BEGIN
    PERFORM public.require_current_worker_permission('automations.read');
    SELECT jsonb_build_object(
        'automation', row_to_json(x),
        'service', public.automation_service_sheet(p_automation_id),
        'stats', (
            SELECT jsonb_build_object(
                'runs_24h', count(*) FILTER (WHERE COALESCE(r.inicio, r.created_at) > now() - interval '24 hours'),
                'errors_24h', count(*) FILTER (WHERE r.estado = 'error' AND COALESCE(r.inicio, r.created_at) > now() - interval '24 hours'),
                'runs_7d', count(*) FILTER (WHERE COALESCE(r.inicio, r.created_at) > now() - interval '7 days'),
                'errors_7d', count(*) FILTER (WHERE r.estado = 'error' AND COALESCE(r.inicio, r.created_at) > now() - interval '7 days'),
                'runs_30d', count(*) FILTER (WHERE COALESCE(r.inicio, r.created_at) > now() - interval '30 days'),
                'errors_30d', count(*) FILTER (WHERE r.estado = 'error' AND COALESCE(r.inicio, r.created_at) > now() - interval '30 days'),
                'avg_duration_ms_30d', round(avg(r.duracion_ms) FILTER (WHERE r.estado = 'exito' AND COALESCE(r.inicio, r.created_at) > now() - interval '30 days')),
                'total', count(*)
            ) FROM public.automation_runs r WHERE r.automation_id = p_automation_id
        ),
        'daily', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('day', d.day, 'ok', d.ok, 'error', d.err) ORDER BY d.day)
            FROM (
                SELECT g.day::date AS day,
                       count(r.id) FILTER (WHERE r.estado = 'exito') AS ok,
                       count(r.id) FILTER (WHERE r.estado = 'error') AS err
                FROM generate_series((now() AT TIME ZONE 'Europe/Madrid')::date - 13, (now() AT TIME ZONE 'Europe/Madrid')::date, interval '1 day') g(day)
                LEFT JOIN public.automation_runs r ON r.automation_id = p_automation_id
                     AND (COALESCE(r.inicio, r.created_at) AT TIME ZONE 'Europe/Madrid')::date = g.day::date
                GROUP BY g.day
            ) d
        ), '[]'::jsonb),
        'incidents', COALESCE((
            SELECT jsonb_agg(row_to_json(i) ORDER BY i.opened_at DESC)
            FROM (
                SELECT i.*, w.display_name AS assigned_name, rw.display_name AS resolved_by_name
                FROM public.automation_incidents i
                LEFT JOIN public.workers w ON w.id = i.assigned_worker_id
                LEFT JOIN public.workers rw ON rw.id = i.resolved_by
                WHERE i.automation_id = p_automation_id
                ORDER BY i.opened_at DESC LIMIT 100
            ) i
        ), '[]'::jsonb),
        'events', COALESCE((
            SELECT jsonb_agg(row_to_json(e) ORDER BY e.occurred_at DESC)
            FROM (
                SELECT ev.id, ev.event_type, ev.severity, ev.title, ev.detail, ev.data, ev.source, ev.occurred_at,
                       w.display_name AS actor_name
                FROM public.automation_events ev
                LEFT JOIN public.workers w ON w.id = ev.actor_worker_id
                WHERE ev.automation_id = p_automation_id
                ORDER BY ev.occurred_at DESC LIMIT 150
            ) e
        ), '[]'::jsonb)
    ) INTO v_result
    FROM (
        SELECT a.*, c.company_name, p.nombre AS project_name, pr.name AS provider_name,
               pr.integration_status AS provider_integration_status, cn.name AS connection_name,
               cn.last_sync_at AS connection_last_sync_at, cn.status AS connection_status,
               w.display_name AS owner_name, cw.display_name AS classified_by_name
        FROM public.automations a
        LEFT JOIN public.companies c ON c.id = a.company_id
        LEFT JOIN public.projects p ON p.id = a.project_id
        LEFT JOIN public.automation_providers pr ON pr.code = a.provider_code
        LEFT JOIN public.automation_connections cn ON cn.id = a.connection_id
        LEFT JOIN public.workers w ON w.id = a.owner_worker_id
        LEFT JOIN public.workers cw ON cw.id = a.classified_by
        WHERE a.id = p_automation_id
    ) x;
    IF v_result IS NULL THEN
        RAISE EXCEPTION 'Automatización no encontrada';
    END IF;
    RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_client_service_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_company uuid;
    v_today date := (now() AT TIME ZONE 'Europe/Madrid')::date;
BEGIN
    IF auth.uid() IS NULL OR NOT public.current_user_is_active() OR public.current_user_is_worker_account() THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    v_company := public.current_user_company_id();
    IF v_company IS NULL THEN
        RETURN jsonb_build_object('coverages', '[]'::jsonb, 'automations', '[]'::jsonb, 'generated_at', now());
    END IF;

    RETURN jsonb_build_object(
        'generated_at', now(),
        'coverages', COALESCE((
            SELECT jsonb_agg(cov ORDER BY (cov ->> 'sort_key'))
            FROM (
                SELECT jsonb_build_object(
                    'sort_key', CASE WHEN public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on, v_today) IN ('active','expiring','paused','upcoming') THEN '0' ELSE '1' END
                                || c.coverage_type || to_char(c.starts_on, 'YYYYMMDD'),
                    'id', c.id,
                    'coverage_type', c.coverage_type,
                    'title', c.title,
                    'starts_on', c.starts_on,
                    'ends_on', c.ends_on,
                    'status', c.status,
                    'lifecycle', public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on, v_today),
                    'days_to_end', CASE WHEN c.ends_on IS NULL THEN NULL ELSE c.ends_on - v_today END,
                    'response_time', c.response_time,
                    'support_hours', c.support_hours,
                    'sla', c.sla,
                    'conditions', c.conditions,
                    'exclusions', c.exclusions,
                    'allowance', jsonb_build_object('model', c.allowance_model, 'period', c.allowance_period,
                        'hours', c.allowance_hours, 'interventions', c.allowance_interventions, 'rollover', c.rollover_unused),
                    'projects', COALESCE((
                        SELECT jsonb_agg(DISTINCT jsonb_build_object('id', p.id, 'nombre', p.nombre))
                        FROM public.projects p
                        WHERE p.company_id = v_company
                          AND (p.id = c.project_id OR EXISTS (SELECT 1 FROM public.service_coverage_items i
                                                              WHERE i.coverage_id = c.id AND i.item_type = 'project' AND i.project_id = p.id))
                    ), '[]'::jsonb),
                    'contract', (
                        SELECT jsonb_build_object('id', mc.id, 'estado', mc.estado, 'plan_name', mc.nombre_plan,
                            'periodicidad', mc.periodicidad, 'current_period_start', mc.current_period_start,
                            'current_period_end', mc.current_period_end, 'renewal_day', mc.renewal_day,
                            'cancel_at_period_end', mc.cancel_at_period_end, 'cancel_effective_at', mc.cancel_effective_at,
                            'fecha_fin', mc.fecha_fin)
                        FROM public.maintenance_contracts mc
                        WHERE mc.id = c.maintenance_contract_id AND mc.company_id = v_company
                    ),
                    'current_period', (
                        SELECT jsonb_build_object(
                            'period_start', sp.period_start, 'period_end', sp.period_end,
                            'allowance_model', sp.allowance_model, 'allowance_hours', sp.allowance_hours,
                            'carried_over_hours', sp.carried_over_hours, 'allowance_interventions', sp.allowance_interventions,
                            'minutes_counted', u.minutes_counted, 'minutes_total', u.minutes_total,
                            'interventions_done', u.interventions_done,
                            'remaining_minutes', CASE WHEN sp.allowance_hours IS NULL THEN NULL
                                ELSE round((sp.allowance_hours + COALESCE(sp.carried_over_hours, 0)) * 60) - u.minutes_counted END,
                            'remaining_interventions', CASE WHEN sp.allowance_interventions IS NULL THEN NULL
                                ELSE sp.allowance_interventions - u.interventions_done END)
                        FROM public.service_coverage_periods sp
                        CROSS JOIN LATERAL (
                            SELECT (x ->> 'minutes_counted')::bigint AS minutes_counted, (x ->> 'minutes_total')::bigint AS minutes_total,
                                   (x ->> 'interventions_done')::int AS interventions_done
                            FROM public.service_coverage_period_usage(sp.id) x) u
                        WHERE sp.coverage_id = c.id AND v_today BETWEEN sp.period_start AND sp.period_end
                        ORDER BY sp.period_start DESC LIMIT 1
                    ),
                    'periods', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                                   'period_start', sp.period_start, 'period_end', sp.period_end,
                                   'allowance_hours', sp.allowance_hours, 'carried_over_hours', sp.carried_over_hours,
                                   'allowance_interventions', sp.allowance_interventions,
                                   'minutes_counted', (u ->> 'minutes_counted')::bigint, 'minutes_total', (u ->> 'minutes_total')::bigint,
                                   'interventions_done', (u ->> 'interventions_done')::int) ORDER BY sp.period_start DESC)
                        FROM (SELECT * FROM public.service_coverage_periods WHERE coverage_id = c.id AND period_start <= v_today
                              ORDER BY period_start DESC LIMIT 12) sp
                        CROSS JOIN LATERAL public.service_coverage_period_usage(sp.id) u
                    ), '[]'::jsonb),
                    'tasks', COALESCE((
                        SELECT jsonb_agg(t ORDER BY (t ->> 'done_on') DESC NULLS LAST)
                        FROM (
                            SELECT jsonb_build_object(
                                'id', pt.id, 'title', pt.title, 'intervention_type', pt.intervention_type,
                                'result', pt.intervention_result,
                                'done_on', COALESCE(pt.performed_on, (pt.completed_at AT TIME ZONE 'Europe/Madrid')::date),
                                'automation_name', CASE WHEN a.scope = 'client' AND a.company_id = v_company AND a.client_visible
                                                          AND a.client_assignment_confirmed_at IS NOT NULL THEN a.nombre END,
                                'minutes', COALESCE((SELECT sum(w.minutes) FROM public.work_time_entries w
                                                     WHERE w.project_task_id = pt.id AND w.voided_at IS NULL), 0)) AS t
                            FROM public.project_tasks pt
                            LEFT JOIN public.automations a ON a.id = pt.automation_id
                            WHERE pt.service_coverage_id = c.id AND pt.client_visible AND pt.status = 'completed'
                            ORDER BY COALESCE(pt.performed_on, (pt.completed_at AT TIME ZONE 'Europe/Madrid')::date) DESC NULLS LAST
                            LIMIT 60
                        ) s
                    ), '[]'::jsonb),
                    'tasks_in_progress', (SELECT count(*) FROM public.project_tasks pt
                                          WHERE pt.service_coverage_id = c.id AND pt.client_visible
                                            AND pt.status IN ('to_do', 'in_progress', 'pending_review')),
                    'time_log', COALESCE((
                        SELECT jsonb_agg(e ORDER BY (e ->> 'work_date') DESC)
                        FROM (
                            SELECT jsonb_build_object(
                                'id', w.id, 'work_date', w.work_date, 'minutes', w.minutes,
                                'activity_type', w.activity_type, 'counts_toward_allowance', w.counts_toward_allowance,
                                'task_title', CASE WHEN pt.client_visible THEN pt.title END) AS e
                            FROM public.work_time_entries w
                            LEFT JOIN public.project_tasks pt ON pt.id = w.project_task_id
                            WHERE w.coverage_id = c.id AND w.voided_at IS NULL
                            ORDER BY w.work_date DESC, w.created_at DESC
                            LIMIT 100
                        ) s
                    ), '[]'::jsonb)
                ) AS cov
                FROM public.service_coverages c
                WHERE c.company_id = v_company
                  AND c.status <> 'scheduled'
                  AND (c.status NOT IN ('cancelled', 'completed', 'expired')
                       OR COALESCE(c.ends_on, (c.updated_at AT TIME ZONE 'Europe/Madrid')::date) >= v_today - 180)
            ) q
        ), '[]'::jsonb),
        'automations', COALESCE((
            SELECT jsonb_agg(x ORDER BY (x ->> 'sort_key'), (x ->> 'name'))
            FROM (
                SELECT jsonb_build_object(
                    'sort_key', CASE a.health_status WHEN 'failing' THEN '0' WHEN 'warning' THEN '1' ELSE '2' END,
                    'id', a.id,
                    'name', a.nombre,
                    'purpose', a.purpose,
                    'project_name', p.nombre,
                    'health', CASE WHEN a.external_missing_since IS NOT NULL THEN 'review' ELSE a.health_status END,
                    'active', COALESCE(a.external_active, a.estado = 'activo'),
                    'last_execution_at', a.last_execution_at,
                    'last_execution_ok', CASE WHEN a.last_execution_status IS NULL THEN NULL ELSE a.last_execution_status = 'exito' END,
                    'last_success_at', (SELECT max(r.finalizacion) FROM public.automation_runs r
                                        WHERE r.automation_id = a.id AND r.estado = 'exito'),
                    'runs_7d', (SELECT count(*) FROM public.automation_runs r
                                WHERE r.automation_id = a.id AND r.inicio >= now() - interval '7 days'),
                    'failures_7d', (SELECT count(*) FROM public.automation_runs r
                                    WHERE r.automation_id = a.id AND r.estado = 'error' AND r.inicio >= now() - interval '7 days'),
                    'open_incident', EXISTS (SELECT 1 FROM public.automation_incidents i
                                             WHERE i.automation_id = a.id AND i.status IN ('open', 'investigating')),
                    'incident_since', (SELECT min(i.opened_at) FROM public.automation_incidents i
                                       WHERE i.automation_id = a.id AND i.status IN ('open', 'investigating')),
                    -- 240 (Fase 3.1)
                    'installed_on', a.installed_on,
                    'warranty_until', (SELECT max(ac.ends_on) FROM public.automation_coverages(a.id) ac
                                       WHERE ac.coverage_type = 'warranty' AND ac.lifecycle IN ('active', 'expiring')),
                    'maintenance', CASE WHEN EXISTS (SELECT 1 FROM public.automation_coverages(a.id) ac
                                                     WHERE ac.coverage_type = 'maintenance' AND ac.lifecycle IN ('active', 'expiring', 'paused'))
                                        THEN 'active' ELSE 'none' END,
                    'runs_30d', st.runs_30d,
                    'success_rate_30d', st.success_rate_30d,
                    'avg_duration_seconds_30d', st.avg_duration_seconds_30d,
                    'support_mode', public.client_automation_support_mode(a.id),
                    'covered_by', COALESCE((
                        SELECT jsonb_agg(DISTINCT jsonb_build_object('coverage_type', c.coverage_type, 'title', c.title))
                        FROM public.service_coverage_items it
                        JOIN public.service_coverages c ON c.id = it.coverage_id
                        WHERE it.automation_id = a.id AND c.company_id = v_company
                          AND public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on, v_today) IN ('active', 'expiring', 'paused')
                    ), '[]'::jsonb)
                ) AS x
                FROM public.automations a
                LEFT JOIN public.projects p ON p.id = a.project_id AND p.company_id = v_company
                CROSS JOIN LATERAL (
                    SELECT count(*) AS runs_30d,
                           round(100.0 * count(*) FILTER (WHERE r.estado = 'exito')
                                 / NULLIF(count(*) FILTER (WHERE r.estado IN ('exito', 'error')), 0), 1) AS success_rate_30d,
                           round(avg(r.duracion_ms) FILTER (WHERE r.estado = 'exito') / 1000.0, 1) AS avg_duration_seconds_30d
                    FROM public.automation_runs r
                    WHERE r.automation_id = a.id AND COALESCE(r.inicio, r.created_at) > now() - interval '30 days') st
                WHERE a.company_id = v_company AND a.scope = 'client' AND NOT COALESCE(a.external_archived, false)
                  -- 235: solo las visibles y con la asignación confirmada por un trabajador.
                  AND a.client_visible AND a.client_assignment_confirmed_at IS NOT NULL
            ) s
        ), '[]'::jsonb)
    );
END;
$function$;

NOTIFY pgrst, 'reload schema';

COMMIT;
