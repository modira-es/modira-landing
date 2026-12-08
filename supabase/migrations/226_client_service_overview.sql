-- 226 · Área de cliente: seguimiento del servicio (mantenimiento y garantía).
--
-- El cliente no tiene acceso directo a coberturas, periodos, tiempo ni tareas
-- (todas sin política para clientes). Esta migración le da UNA vista curada:
--
-- 1. project_tasks.client_visible: el equipo decide qué tareas de cobertura ve
--    el cliente (título, tipo, fecha, resultado y tiempo). Por defecto sí; el
--    CRM lo indica al crearla y permite ocultarla.
-- 2. set_coverage_task_client_visible(tarea, visible): project_tasks.update y
--    acceso a la tarea (como update_coverage_task_details).
-- 3. get_service_coverage_detail devuelve client_visible en cada tarea.
-- 4. get_client_service_overview(): para el cliente activo de una empresa.
--    Devuelve sus coberturas (vigencia, renovación y cancelación del contrato,
--    horas o intervenciones del periodo y restantes, historial de periodos,
--    tareas visibles y registro de tiempo) y el estado de sus automatizaciones.
--    NUNCA devuelve: descripciones de tiempo, notas internas, nombres de
--    trabajadores, mensajes de error técnicos, URLs del editor ni etiquetas.
BEGIN;

ALTER TABLE public.project_tasks
    ADD COLUMN IF NOT EXISTS client_visible boolean NOT NULL DEFAULT true;
COMMENT ON COLUMN public.project_tasks.client_visible IS
  'Solo tareas de cobertura: si el cliente ve su título, tipo, fecha, resultado y tiempo en el área de cliente.';

CREATE OR REPLACE FUNCTION public.get_service_coverage_detail(p_coverage_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_cov public.service_coverages;
BEGIN
    PERFORM public.require_current_worker_permission('service_coverage.read');
    SELECT * INTO v_cov FROM public.service_coverages WHERE id = p_coverage_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Cobertura no encontrada'; END IF;
    RETURN jsonb_build_object(
        'coverage', public.service_coverage_summary(p_coverage_id),
        'items', COALESCE((
            SELECT jsonb_agg(row_to_json(x) ORDER BY x.item_type, x.label_resolved)
            FROM (SELECT i.id, i.item_type, i.automation_id, i.project_id, i.label, i.notes, i.covered_from, i.covered_until, i.origin, i.created_at,
                         COALESCE(a.nombre, p.nombre, i.label) AS label_resolved,
                         a.health_status, a.external_active, a.provider_code, a.last_execution_at, a.last_execution_status,
                         (SELECT count(*) FROM public.automation_incidents ai WHERE ai.automation_id = i.automation_id AND ai.status IN ('open', 'investigating')) AS open_incidents
                  FROM public.service_coverage_items i
                  LEFT JOIN public.automations a ON a.id = i.automation_id
                  LEFT JOIN public.projects p ON p.id = i.project_id
                  WHERE i.coverage_id = p_coverage_id) x
        ), '[]'::jsonb),
        'periods', COALESCE((
            SELECT jsonb_agg(public.service_coverage_period_usage(sp.id) ORDER BY sp.period_start DESC)
            FROM public.service_coverage_periods sp WHERE sp.coverage_id = p_coverage_id
        ), '[]'::jsonb),
        'tasks', COALESCE((
            SELECT jsonb_agg(row_to_json(x) ORDER BY x.sort_at DESC)
            FROM (SELECT pt.id, pt.title, pt.description, pt.status, pt.progress, pt.priority, pt.due_at, pt.created_at, pt.completed_at,
                         pt.intervention_type, pt.intervention_result, pt.performed_on, pt.client_visible, pt.automation_id, a.nombre AS automation_name,
                         pt.automation_incident_id, pt.assigned_to_worker_id, w.display_name AS assigned_name,
                         COALESCE((SELECT sum(t.minutes) FROM public.work_time_entries t WHERE t.project_task_id = pt.id AND t.voided_at IS NULL), 0) AS minutes,
                         COALESCE(pt.completed_at, pt.created_at) AS sort_at
                  FROM public.project_tasks pt
                  LEFT JOIN public.automations a ON a.id = pt.automation_id
                  LEFT JOIN public.workers w ON w.id = pt.assigned_to_worker_id
                  WHERE pt.service_coverage_id = p_coverage_id) x
        ), '[]'::jsonb),
        'time_entries', COALESCE((
            SELECT jsonb_agg(row_to_json(x) ORDER BY x.work_date DESC, x.created_at DESC)
            FROM (SELECT t.id, t.worker_id, w.display_name AS worker_name, t.work_date, t.minutes, t.activity_type, t.description,
                         t.counts_toward_allowance, t.project_task_id, pt.title AS task_title, t.automation_id, a.nombre AS automation_name,
                         t.automation_incident_id, t.created_at, t.voided_at, t.void_reason, vw.display_name AS voided_by_name
                  FROM public.work_time_entries t
                  JOIN public.workers w ON w.id = t.worker_id
                  LEFT JOIN public.project_tasks pt ON pt.id = t.project_task_id
                  LEFT JOIN public.automations a ON a.id = t.automation_id
                  LEFT JOIN public.workers vw ON vw.id = t.voided_by
                  WHERE t.coverage_id = p_coverage_id
                  ORDER BY t.work_date DESC, t.created_at DESC LIMIT 500) x
        ), '[]'::jsonb),
        'time_by_worker', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('worker_id', w.id, 'name', w.display_name, 'minutes', x.minutes,
                                                'minutes_current_period', x.minutes_cur, 'entries', x.entries) ORDER BY x.minutes DESC)
            FROM (SELECT t.worker_id, sum(t.minutes) AS minutes, count(*) AS entries,
                         sum(t.minutes) FILTER (WHERE EXISTS (SELECT 1 FROM public.service_coverage_periods sp
                                                              WHERE sp.coverage_id = p_coverage_id AND CURRENT_DATE BETWEEN sp.period_start AND sp.period_end
                                                                AND t.work_date BETWEEN sp.period_start AND sp.period_end)) AS minutes_cur
                  FROM public.work_time_entries t WHERE t.coverage_id = p_coverage_id AND t.voided_at IS NULL
                  GROUP BY t.worker_id) x
            JOIN public.workers w ON w.id = x.worker_id
        ), '[]'::jsonb),
        'incidents', COALESCE((
            SELECT jsonb_agg(row_to_json(x) ORDER BY x.opened_at DESC)
            FROM (SELECT ai.id, ai.automation_id, a.nombre AS automation_name, ai.title, ai.severity, ai.status, ai.source,
                         ai.opened_at, ai.failure_count, ai.last_failure_at, ai.recovered_at, ai.resolved_at, ai.resolution,
                         w.display_name AS assigned_name,
                         (ai.opened_at::date BETWEEN v_cov.starts_on AND COALESCE(v_cov.ends_on, 'infinity'::date)) AS within_coverage
                  FROM public.automation_incidents ai
                  JOIN public.service_coverage_items i ON i.automation_id = ai.automation_id AND i.coverage_id = p_coverage_id
                  JOIN public.automations a ON a.id = ai.automation_id
                  LEFT JOIN public.workers w ON w.id = ai.assigned_worker_id
                  ORDER BY ai.opened_at DESC LIMIT 200) x
        ), '[]'::jsonb),
        'events', COALESCE((
            SELECT jsonb_agg(row_to_json(x) ORDER BY x.created_at DESC)
            FROM (SELECT e.id, e.event_type, e.title, e.detail, e.data, e.created_at, w.display_name AS actor_name
                  FROM public.service_coverage_events e LEFT JOIN public.workers w ON w.id = e.actor_worker_id
                  WHERE e.coverage_id = p_coverage_id ORDER BY e.created_at DESC LIMIT 200) x
        ), '[]'::jsonb)
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.set_coverage_task_client_visible(p_task_id uuid, p_visible boolean)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_task public.project_tasks;
BEGIN
    -- Mismo permiso que editar la actuación de la tarea (update_coverage_task_details).
    PERFORM public.require_current_worker_permission('project_tasks.update');
    IF NOT public.current_worker_can_view_project_task(p_task_id) THEN
        RAISE EXCEPTION 'Tarea no encontrada o no tienes acceso a ella' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('coverage:task_visibility:' || auth.uid()::text, 120, 3600);
    SELECT * INTO v_task FROM public.project_tasks WHERE id = p_task_id FOR UPDATE;
    IF NOT FOUND OR v_task.service_coverage_id IS NULL THEN
        RAISE EXCEPTION 'La tarea no existe o no pertenece a una cobertura' USING ERRCODE = 'P0002';
    END IF;
    IF v_task.client_visible = COALESCE(p_visible, false) THEN RETURN; END IF;
    UPDATE public.project_tasks SET client_visible = COALESCE(p_visible, false), updated_at = now() WHERE id = p_task_id;
    PERFORM public.service_coverage_log_event(v_task.service_coverage_id, 'task_updated',
        CASE WHEN p_visible THEN 'Tarea visible para el cliente' ELSE 'Tarea oculta al cliente' END,
        v_task.title, jsonb_build_object('task_id', p_task_id, 'client_visible', COALESCE(p_visible, false)),
        public.current_worker_id());
END;
$$;

CREATE OR REPLACE FUNCTION public.get_client_service_overview()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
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
                                'automation_name', CASE WHEN a.scope = 'client' AND a.company_id = v_company THEN a.nombre END,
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
                WHERE a.company_id = v_company AND a.scope = 'client' AND NOT COALESCE(a.external_archived, false)
            ) s
        ), '[]'::jsonb)
    );
END;
$$;

REVOKE ALL ON FUNCTION public.set_coverage_task_client_visible(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_coverage_task_client_visible(uuid, boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.get_client_service_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_client_service_overview() TO authenticated;

COMMIT;
