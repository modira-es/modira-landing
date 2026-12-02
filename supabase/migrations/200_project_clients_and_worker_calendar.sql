-- ============================================================
-- 200 — Clientes vigentes al crear proyectos y calendario de trabajo
--
-- 1. get_project_creation_clients()
--    Al crear un proyecto, el área de empleados listaba todas las filas
--    activas de `clients`, incluidas las históricas: cuando un usuario
--    cambia de empresa conserva la fila de su empresa anterior, así que
--    aparecía dos veces y elegir la antigua fallaba en
--    create_project_by_worker ("El usuario asociado al cliente no es
--    válido para esta empresa"). Esta función devuelve solo las filas
--    que esa RPC acepta: cliente activo, vinculado a un usuario cliente
--    (rol 'user') cuya empresa ACTUAL es la de la fila.
--    Exige projects.create; sin clients.read devuelve una lista vacía
--    (lo mismo que ocurría antes por RLS).
--
-- 2. get_worker_calendar(p_from, p_to)
--    Agenda unificada para cualquier trabajador activo. Cada origen se
--    incluye SOLO si quien consulta ya puede verlo en su módulo, con el
--    mismo criterio que ese módulo:
--      - Tareas internas (internal_tasks.read + misma visibilidad que
--        get_internal_tasks: Dirección, asignada, acceso por persona o
--        por rol).
--      - Tareas de proyecto (project_tasks.read +
--        current_worker_can_view_project_task).
--      - Hitos (project_milestones.read), fin de proyecto y fin del
--        plazo de cambios (projects.read).
--      - Validez de presupuestos pendientes (quotations.read).
--      - Vencimiento de facturas sin cobrar (invoices.read).
--      - Facturas de mantenimiento sin cobrar y renovaciones de
--        contratos activos (maintenance.read).
--      - Validez de propuestas de mantenimiento (maintenance_proposals.read).
--      - Festivos del calendario laboral (todos los trabajadores).
--      - Ausencias APROBADAS: las propias; las del equipo directo
--        (manager_worker_id) como «Vacaciones» o «Ausencia» sin el motivo;
--        las de toda la plantilla con su tipo si se tiene hr.read.
--      - Con hr.read: fin de contratos y periodos de prueba, caducidad
--        de certificaciones y tareas de incorporación/baja pendientes.
--        Sin hr.read: solo la caducidad de las certificaciones propias.
--    Nombres de cliente/empresa solo si se tiene clients.read /
--    companies.read. Rango máximo: 186 días. Límite de frecuencia con
--    enforce_security_rate_limit (mismo patrón que el resto de lecturas).
--
-- Qué NO cambia: ninguna tabla, política RLS ni RPC existente.
-- ============================================================

BEGIN;

-- ------------------------------------------------------------
-- 1. CLIENTES PARA CREAR PROYECTOS
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_project_creation_clients()
RETURNS TABLE (
    id UUID,
    company_id UUID,
    profile_id UUID,
    nombre TEXT,
    email TEXT,
    empresa TEXT,
    company_name TEXT,
    is_active BOOLEAN
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN

    PERFORM public.require_current_worker_permission('projects.create');

    IF NOT public.current_worker_has_permission('clients.read') THEN
        RETURN;
    END IF;

    RETURN QUERY
    SELECT
        c.id,
        c.company_id,
        c.profile_id,
        COALESCE(NULLIF(BTRIM(c.nombre), ''), p.nombre)::TEXT,
        COALESCE(NULLIF(BTRIM(c.email::TEXT), ''), p.email::TEXT)::TEXT,
        c.empresa::TEXT,
        co.company_name::TEXT,
        c.is_active
    FROM public.clients c
    JOIN public.profiles p
        ON p.id = c.profile_id
    LEFT JOIN public.companies co
        ON co.id = c.company_id
    WHERE c.is_active = TRUE
      AND c.profile_id IS NOT NULL
      AND p.company_id = c.company_id
      AND p.rol = 'user'
    ORDER BY 4 NULLS LAST, 7 NULLS LAST;

END;
$function$;

REVOKE ALL ON FUNCTION public.get_project_creation_clients() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_project_creation_clients() TO authenticated;


-- ------------------------------------------------------------
-- 2. CALENDARIO
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_worker_calendar(
    p_from DATE,
    p_to DATE
)
RETURNS JSONB
LANGUAGE plpgsql
VOLATILE -- enforce_security_rate_limit escribe
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID;
    v_is_direction BOOLEAN;
    v_tz CONSTANT TEXT := 'Europe/Madrid';
    v_clients BOOLEAN;
    v_companies BOOLEAN;
    v_internal BOOLEAN;
    v_ptasks BOOLEAN;
    v_milestones BOOLEAN;
    v_projects BOOLEAN;
    v_quotations BOOLEAN;
    v_invoices BOOLEAN;
    v_maintenance BOOLEAN;
    v_proposals BOOLEAN;
    v_hr BOOLEAN;
    v_result JSONB;
BEGIN

    IF auth.uid() IS NULL OR NOT public.current_user_is_worker() THEN
        RAISE EXCEPTION 'Acceso denegado: se requiere un trabajador activo'
            USING ERRCODE = '42501';
    END IF;

    v_me := public.internal_task_current_worker_id();

    IF v_me IS NULL THEN
        RAISE EXCEPTION 'Acceso denegado: se requiere un trabajador activo'
            USING ERRCODE = '42501';
    END IF;

    IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN
        RAISE EXCEPTION 'Rango de fechas no válido'
            USING ERRCODE = '22023';
    END IF;

    IF p_to - p_from > 186 THEN
        RAISE EXCEPTION 'El rango no puede superar 186 días'
            USING ERRCODE = '22023';
    END IF;

    PERFORM public.enforce_security_rate_limit(
        'calendar:read:' || auth.uid()::TEXT,
        300,
        600
    );

    v_is_direction := public.internal_task_current_worker_is_direction();
    v_clients      := public.current_worker_has_permission('clients.read');
    v_companies    := public.current_worker_has_permission('companies.read');
    v_internal     := public.current_worker_has_permission('internal_tasks.read');
    v_ptasks       := public.current_worker_has_permission('project_tasks.read');
    v_milestones   := public.current_worker_has_permission('project_milestones.read');
    v_projects     := public.current_worker_has_permission('projects.read');
    v_quotations   := public.current_worker_has_permission('quotations.read');
    v_invoices     := public.current_worker_has_permission('invoices.read');
    v_maintenance  := public.current_worker_has_permission('maintenance.read');
    v_proposals    := public.current_worker_has_permission('maintenance_proposals.read');
    v_hr           := public.current_worker_has_permission('hr.read');

    WITH events AS (

        -- Tareas internas
        SELECT
            'internal_task:' || t.id AS id,
            'internal_task' AS type,
            t.title AS title,
            NULL::TEXT AS subtitle,
            (t.due_at AT TIME ZONE v_tz)::DATE AS start_date,
            NULL::DATE AS end_date,
            t.due_at AS at,
            t.status AS status,
            (t.status IN ('completed', 'cancelled')) AS is_done,
            t.priority AS priority,
            t.assigned_to_worker_id AS worker_id,
            NULL::UUID AS company_id,
            '/employee/tasks/' || t.id AS href
        FROM public.internal_tasks t
        WHERE v_internal
          AND t.due_at IS NOT NULL
          AND (t.due_at AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to
          AND (
              v_is_direction
              OR t.assigned_to_worker_id = v_me
              OR EXISTS (
                  SELECT 1 FROM public.internal_task_user_access a
                  WHERE a.task_id = t.id AND a.worker_id = v_me
              )
              OR EXISTS (
                  SELECT 1
                  FROM public.internal_task_role_access tra
                  JOIN public.worker_role_assignments wra ON wra.role_id = tra.role_id
                  JOIN public.worker_roles wr ON wr.id = tra.role_id
                  WHERE tra.task_id = t.id
                    AND wra.worker_auth_user_id = auth.uid()
                    AND wr.is_active = TRUE
              )
          )

        UNION ALL

        -- Tareas de proyecto
        SELECT
            'project_task:' || t.id,
            'project_task',
            t.title,
            pr.nombre,
            (t.due_at AT TIME ZONE v_tz)::DATE,
            NULL::DATE,
            t.due_at,
            t.status,
            (t.status IN ('completed', 'cancelled')),
            t.priority,
            t.assigned_to_worker_id,
            pr.company_id,
            '/employee/project-tasks/' || t.id
        FROM public.project_tasks t
        JOIN public.projects pr ON pr.id = t.project_id
        WHERE v_ptasks
          AND t.due_at IS NOT NULL
          AND (t.due_at AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to
          AND public.current_worker_can_view_project_task(t.id)

        UNION ALL

        -- Hitos
        SELECT
            'milestone:' || m.id,
            'milestone',
            m.nombre,
            pr.nombre,
            (m.fecha_prevista AT TIME ZONE v_tz)::DATE,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            m.estado,
            (m.estado = 'completado' OR m.completed_at IS NOT NULL),
            NULL::TEXT,
            NULL::UUID,
            pr.company_id,
            '/employee/projects/' || pr.id
        FROM public.project_milestones m
        JOIN public.projects pr ON pr.id = m.project_id
        WHERE v_milestones
          AND m.fecha_prevista IS NOT NULL
          AND (m.fecha_prevista AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to

        UNION ALL

        -- Fin de proyecto
        SELECT
            'project_end:' || pr.id,
            'project_end',
            pr.nombre,
            NULL::TEXT,
            (pr.fecha_fin AT TIME ZONE v_tz)::DATE,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            pr.estado,
            (pr.estado IN ('Completado', 'Entregado')),
            NULL::TEXT,
            NULL::UUID,
            pr.company_id,
            '/employee/projects/' || pr.id
        FROM public.projects pr
        WHERE v_projects
          AND pr.fecha_fin IS NOT NULL
          AND (pr.fecha_fin AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to

        UNION ALL

        -- Fin del plazo de solicitudes de cambio
        SELECT
            'project_changes:' || pr.id,
            'project_changes_deadline',
            pr.nombre,
            NULL::TEXT,
            (pr.change_requests_deadline AT TIME ZONE v_tz)::DATE,
            NULL::DATE,
            pr.change_requests_deadline,
            pr.estado,
            (pr.estado IN ('Completado', 'Entregado')),
            NULL::TEXT,
            NULL::UUID,
            pr.company_id,
            '/employee/projects/' || pr.id
        FROM public.projects pr
        WHERE v_projects
          AND pr.change_requests_enabled = TRUE
          AND pr.change_requests_deadline IS NOT NULL
          AND (pr.change_requests_deadline AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to

        UNION ALL

        -- Validez de presupuestos pendientes
        SELECT
            'quotation:' || q.id,
            'quotation_expiry',
            COALESCE(NULLIF(BTRIM(q.titulo), ''), q.numero_presupuesto, 'Presupuesto'),
            q.numero_presupuesto,
            (q.fecha_validez AT TIME ZONE v_tz)::DATE,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            q.estado::TEXT,
            FALSE,
            NULL::TEXT,
            NULL::UUID,
            q.company_id,
            '/employee/quotations/' || q.id
        FROM public.quotations q
        WHERE v_quotations
          AND q.estado = 'Pendiente'
          AND q.fecha_validez IS NOT NULL
          AND (q.fecha_validez AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to

        UNION ALL

        -- Vencimiento de facturas sin cobrar
        SELECT
            'invoice:' || i.id,
            'invoice_due',
            COALESCE(NULLIF(BTRIM(i.numero_factura), ''), 'Factura'),
            NULL::TEXT,
            (i.fecha_vencimiento AT TIME ZONE v_tz)::DATE,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            i.estado,
            FALSE,
            NULL::TEXT,
            NULL::UUID,
            i.company_id,
            '/employee/billing/' || i.id
        FROM public.invoices i
        WHERE v_invoices
          AND i.estado IN ('pendiente', 'vencida')
          AND i.fecha_vencimiento IS NOT NULL
          AND (i.fecha_vencimiento AT TIME ZONE v_tz)::DATE BETWEEN p_from AND p_to

        UNION ALL

        -- Facturas de mantenimiento sin cobrar
        SELECT
            'maintenance_invoice:' || mi.id,
            'maintenance_invoice_due',
            COALESCE(mi.serie || '-' || mi.numero::TEXT, 'Factura de mantenimiento'),
            NULL::TEXT,
            mi.fecha_vencimiento,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            mi.estado,
            FALSE,
            NULL::TEXT,
            NULL::UUID,
            mi.company_id,
            '/employee/maintenance/contract/' || mi.maintenance_contract_id
        FROM public.maintenance_invoices mi
        WHERE v_maintenance
          AND mi.estado IN ('pendiente', 'vencida')
          AND mi.fecha_vencimiento BETWEEN p_from AND p_to

        UNION ALL

        -- Renovación de contratos de mantenimiento activos
        SELECT
            'maintenance_renewal:' || mc.id,
            CASE WHEN mc.cancel_at_period_end THEN 'maintenance_end' ELSE 'maintenance_renewal' END,
            mc.nombre_plan,
            NULL::TEXT,
            mc.current_period_end,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            mc.estado,
            FALSE,
            NULL::TEXT,
            NULL::UUID,
            mc.company_id,
            '/employee/maintenance/contract/' || mc.id
        FROM public.maintenance_contracts mc
        WHERE v_maintenance
          AND mc.estado = 'activo'
          AND mc.current_period_end BETWEEN p_from AND p_to

        UNION ALL

        -- Validez de propuestas de mantenimiento
        SELECT
            'maintenance_proposal:' || mp.id,
            'maintenance_proposal_expiry',
            COALESCE(NULLIF(BTRIM(mp.titulo), ''), 'Propuesta de mantenimiento'),
            NULL::TEXT,
            mp.quoted_valid_until,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            mp.status,
            FALSE,
            NULL::TEXT,
            NULL::UUID,
            mp.company_id,
            '/employee/maintenance/proposal/' || mp.id
        FROM public.maintenance_custom_proposals mp
        WHERE v_proposals
          AND mp.quoted_valid_until IS NOT NULL
          AND mp.status NOT IN ('accepted', 'rejected', 'cancelled', 'expired', 'draft')
          AND mp.quoted_valid_until BETWEEN p_from AND p_to

        UNION ALL

        -- Festivos
        SELECT
            'holiday:' || h.holiday_date,
            'holiday',
            h.name,
            NULL::TEXT,
            h.holiday_date,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            NULL::TEXT,
            FALSE,
            NULL::TEXT,
            NULL::UUID,
            NULL::UUID,
            NULL::TEXT
        FROM public.hr_holidays h
        WHERE h.holiday_date BETWEEN p_from AND p_to

        UNION ALL

        -- Ausencias aprobadas (propias, equipo directo o plantilla con hr.read)
        SELECT
            'leave:' || l.id,
            CASE WHEN l.worker_id = v_me THEN 'my_leave' ELSE 'team_leave' END,
            CASE
                WHEN l.worker_id = v_me OR v_hr THEN l.leave_type
                WHEN l.leave_type = 'vacation' THEN 'vacation'
                ELSE 'absence'
            END,
            NULL::TEXT,
            l.start_date,
            l.end_date,
            NULL::TIMESTAMPTZ,
            CASE WHEN l.half_day THEN 'half_day' ELSE 'full_day' END,
            FALSE,
            NULL::TEXT,
            l.worker_id,
            NULL::UUID,
            CASE
                WHEN l.worker_id = v_me THEN '/employee/me'
                WHEN v_hr THEN '/employee/hr/' || l.worker_id
                ELSE '/employee/me'
            END
        FROM public.hr_leave_requests l
        WHERE l.status = 'approved'
          AND l.start_date <= p_to
          AND l.end_date >= p_from
          AND (
              l.worker_id = v_me
              OR v_hr
              OR public.hr_is_manager_of(l.worker_id)
          )

        UNION ALL

        -- Fin de contrato y de periodo de prueba (hr.read)
        SELECT
            'contract_end:' || c.id,
            'contract_end',
            'Fin de contrato',
            NULL::TEXT,
            c.end_date,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            c.status,
            FALSE,
            NULL::TEXT,
            c.worker_id,
            NULL::UUID,
            '/employee/hr/' || c.worker_id
        FROM public.hr_contracts c
        WHERE v_hr
          AND c.status = 'active'
          AND c.end_date BETWEEN p_from AND p_to

        UNION ALL

        SELECT
            'trial_end:' || c.id,
            'trial_end',
            'Fin del periodo de prueba',
            NULL::TEXT,
            c.trial_period_end,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            c.status,
            FALSE,
            NULL::TEXT,
            c.worker_id,
            NULL::UUID,
            '/employee/hr/' || c.worker_id
        FROM public.hr_contracts c
        WHERE v_hr
          AND c.status = 'active'
          AND c.trial_period_end BETWEEN p_from AND p_to

        UNION ALL

        -- Caducidad de certificaciones (propias, o todas con hr.read)
        SELECT
            'certification:' || tr.id,
            'certification_expiry',
            tr.title,
            NULL::TEXT,
            tr.expires_on,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            tr.status,
            FALSE,
            NULL::TEXT,
            tr.worker_id,
            NULL::UUID,
            CASE WHEN tr.worker_id = v_me THEN '/employee/me' ELSE '/employee/hr/' || tr.worker_id END
        FROM public.hr_trainings tr
        WHERE (v_hr OR tr.worker_id = v_me)
          AND tr.status <> 'cancelled'
          AND tr.expires_on BETWEEN p_from AND p_to

        UNION ALL

        -- Tareas de incorporación y baja pendientes (hr.read)
        SELECT
            'lifecycle:' || lt.id,
            'lifecycle_task',
            lt.title,
            lt.process,
            lt.due_date,
            NULL::DATE,
            NULL::TIMESTAMPTZ,
            CASE WHEN lt.is_done THEN 'done' ELSE 'pending' END,
            lt.is_done,
            NULL::TEXT,
            lt.worker_id,
            NULL::UUID,
            '/employee/hr/' || lt.worker_id
        FROM public.hr_lifecycle_tasks lt
        WHERE v_hr
          AND lt.due_date BETWEEN p_from AND p_to
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', e.id,
            'type', e.type,
            'title', e.title,
            'subtitle', e.subtitle,
            'start_date', e.start_date,
            'end_date', e.end_date,
            'at', e.at,
            'status', e.status,
            'is_done', e.is_done,
            'priority', e.priority,
            'worker_id', e.worker_id,
            'worker_name', CASE WHEN e.worker_id IS NULL THEN NULL ELSE public.hr_worker_name(e.worker_id) END,
            'is_mine', (e.worker_id = v_me),
            'company_name', CASE WHEN v_companies OR v_clients THEN co.company_name END,
            'href', e.href
        )
        ORDER BY e.start_date, e.at NULLS LAST, e.title
    ), '[]'::JSONB)
    INTO v_result
    FROM events e
    LEFT JOIN public.companies co
        ON co.id = e.company_id;

    RETURN jsonb_build_object(
        'from', p_from,
        'to', p_to,
        'worker_id', v_me,
        'events', v_result
    );

END;
$function$;

REVOKE ALL ON FUNCTION public.get_worker_calendar(DATE, DATE) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_worker_calendar(DATE, DATE) TO authenticated;

COMMIT;
