-- ============================================================
-- 197 — Recursos Humanos: funciones de acceso (RPC) y políticas de
--       almacenamiento
--
-- Modelo de acceso (comprobado SIEMPRE en BD):
--   - Propio ("self"): cualquier trabajador activo, sea cual sea su
--     rol (incluido `employee`), ve y gestiona SUS datos: ficha
--     (salvo notas internas), contratos con salario, documentos
--     visibles, vacaciones y ausencias, fichaje, nóminas aprobadas o
--     pagadas, formación, evaluaciones compartidas.
--   - Responsable directo ("manager", hr_employee_profiles.
--     manager_worker_id): ve de su equipo los datos laborales (puesto,
--     ausencias, saldo, fichajes, formación) y aprueba sus ausencias.
--     Nunca datos personales, salario ni documentos. No requiere
--     permiso: los roles actuales no cambian de responsabilidades.
--   - RRHH ("hr"): permisos hr.* (rol human_resources y Dirección).
--     Salario de contratos: system.salaries.read / .update.
--   - Nadie gestiona su propia ficha laboral, contrato, saldo,
--     fichajes corregidos ni evaluación salvo Dirección.
--
-- Trazabilidad: hr_audit_log (quién, qué entidad y qué campos; sin
-- valores para no duplicar datos personales). Las correcciones de
-- fichaje conservan la hora original.
-- ============================================================

BEGIN;

-- ------------------------------------------------------------
-- 1. AYUDANTES
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.hr_current_worker_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT w.id
    FROM public.workers w
    WHERE auth.uid() IS NOT NULL
      AND w.auth_user_id = auth.uid()
      AND public.current_user_is_worker()
    LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.hr_require_worker()
RETURNS UUID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_worker_id UUID;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Inicia sesión para continuar' USING ERRCODE = '42501';
    END IF;

    v_worker_id := public.hr_current_worker_id();

    IF v_worker_id IS NULL THEN
        RAISE EXCEPTION 'Solo los trabajadores activos tienen espacio personal' USING ERRCODE = '42501';
    END IF;

    RETURN v_worker_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.hr_require_permission(p_permission TEXT)
RETURNS UUID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_worker_id UUID := public.hr_require_worker();
BEGIN
    IF NOT public.current_worker_has_permission(p_permission) THEN
        RAISE EXCEPTION 'No tienes permiso para esta acción de Recursos Humanos' USING ERRCODE = '42501';
    END IF;
    RETURN v_worker_id;
END;
$function$;

-- Impide que alguien de RRHH gestione su propia ficha (salvo Dirección).
CREATE OR REPLACE FUNCTION public.hr_guard_not_self(p_worker_id UUID)
RETURNS VOID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
    IF p_worker_id = public.hr_current_worker_id()
       AND NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'No puedes gestionar tu propia ficha laboral. Pídeselo a otra persona de RRHH o a Dirección'
            USING ERRCODE = '42501';
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.hr_require_existing_worker(p_worker_id UUID)
RETURNS VOID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
    IF p_worker_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.workers w WHERE w.id = p_worker_id) THEN
        RAISE EXCEPTION 'El trabajador indicado no existe' USING ERRCODE = '22023';
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.hr_is_manager_of(p_worker_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT p_worker_id IS NOT NULL
       AND EXISTS (
           SELECT 1
           FROM public.hr_employee_profiles ep
           WHERE ep.worker_id = p_worker_id
             AND ep.manager_worker_id IS NOT NULL
             AND ep.manager_worker_id = public.hr_current_worker_id()
       );
$function$;

CREATE OR REPLACE FUNCTION public.hr_worker_name(p_worker_id UUID)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT COALESCE(
        NULLIF(BTRIM(w.display_name), ''),
        NULLIF(BTRIM(p.nombre), ''),
        p.email::TEXT,
        'Sin nombre'
    )
    FROM public.workers w
    LEFT JOIN public.profiles p ON p.id = w.auth_user_id
    WHERE w.id = p_worker_id;
$function$;

CREATE OR REPLACE FUNCTION public.hr_log(
    p_worker_id UUID,
    p_entity TEXT,
    p_entity_id TEXT,
    p_action TEXT,
    p_fields TEXT[] DEFAULT '{}'::TEXT[]
)
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    INSERT INTO public.hr_audit_log (actor_user_id, worker_id, entity, entity_id, action, changed_fields)
    VALUES (auth.uid(), p_worker_id, p_entity, p_entity_id, p_action, COALESCE(p_fields, '{}'::TEXT[]));
$function$;

-- Lectura segura de valores de un jsonb de entrada
CREATE OR REPLACE FUNCTION public.hr_jtext(p_data JSONB, p_key TEXT, p_max INTEGER)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $function$
    SELECT LEFT(NULLIF(BTRIM(p_data ->> p_key), ''), p_max);
$function$;

CREATE OR REPLACE FUNCTION public.hr_jdate(p_data JSONB, p_key TEXT)
RETURNS DATE
LANGUAGE plpgsql
IMMUTABLE
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_text TEXT := NULLIF(BTRIM(p_data ->> p_key), '');
BEGIN
    IF v_text IS NULL THEN
        RETURN NULL;
    END IF;
    RETURN v_text::DATE;
EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'Fecha no válida en el campo %', p_key USING ERRCODE = '22023';
END;
$function$;

CREATE OR REPLACE FUNCTION public.hr_jnum(p_data JSONB, p_key TEXT)
RETURNS NUMERIC
LANGUAGE plpgsql
IMMUTABLE
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_text TEXT := NULLIF(BTRIM(p_data ->> p_key), '');
BEGIN
    IF v_text IS NULL THEN
        RETURN NULL;
    END IF;
    RETURN REPLACE(v_text, ',', '.')::NUMERIC;
EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'Número no válido en el campo %', p_key USING ERRCODE = '22023';
END;
$function$;

-- Días laborables (lunes a viernes, sin festivos de empresa)
CREATE OR REPLACE FUNCTION public.hr_count_working_days(
    p_start DATE,
    p_end DATE,
    p_half_day BOOLEAN DEFAULT FALSE
)
RETURNS NUMERIC
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT CASE
        WHEN p_start IS NULL OR p_end IS NULL OR p_end < p_start THEN 0::NUMERIC
        ELSE (
            SELECT CASE
                WHEN COALESCE(p_half_day, FALSE) AND COUNT(*) > 0 THEN 0.5
                ELSE COUNT(*)::NUMERIC
            END
            FROM generate_series(p_start::TIMESTAMP, p_end::TIMESTAMP, INTERVAL '1 day') AS g(d)
            WHERE EXTRACT(ISODOW FROM g.d) < 6
              AND NOT EXISTS (
                  SELECT 1 FROM public.hr_holidays h WHERE h.holiday_date = g.d::DATE
              )
        )
    END;
$function$;

-- Saldo de vacaciones de un año (prorrateado por alta/baja)
CREATE OR REPLACE FUNCTION public.hr_vacation_balance(p_worker_id UUID, p_year INTEGER)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_allowance NUMERIC := 22;
    v_hire DATE;
    v_term DATE;
    v_year_start DATE := make_date(p_year, 1, 1);
    v_year_end DATE := make_date(p_year, 12, 31);
    v_from DATE;
    v_to DATE;
    v_adjust NUMERIC;
    v_used NUMERIC;
    v_pending NUMERIC;
BEGIN
    SELECT ep.annual_vacation_days, ep.hire_date, ep.termination_date
    INTO v_allowance, v_hire, v_term
    FROM public.hr_employee_profiles ep
    WHERE ep.worker_id = p_worker_id;

    v_allowance := COALESCE(v_allowance, 22);
    v_from := GREATEST(v_year_start, COALESCE(v_hire, v_year_start));
    v_to := LEAST(v_year_end, COALESCE(v_term, v_year_end));

    IF v_to < v_from THEN
        v_allowance := 0;
    ELSIF v_from > v_year_start OR v_to < v_year_end THEN
        v_allowance := ROUND(
            v_allowance * ((v_to - v_from + 1)::NUMERIC / (v_year_end - v_year_start + 1)) * 2
        ) / 2;
    END IF;

    SELECT COALESCE(SUM(a.days), 0)
    INTO v_adjust
    FROM public.hr_vacation_adjustments a
    WHERE a.worker_id = p_worker_id AND a.year = p_year;

    SELECT
        COALESCE(SUM(l.working_days) FILTER (WHERE l.status = 'approved'), 0),
        COALESCE(SUM(l.working_days) FILTER (WHERE l.status = 'pending'), 0)
    INTO v_used, v_pending
    FROM public.hr_leave_requests l
    WHERE l.worker_id = p_worker_id
      AND l.leave_type = 'vacation'
      AND EXTRACT(YEAR FROM l.start_date) = p_year;

    RETURN jsonb_build_object(
        'year', p_year,
        'allowance', v_allowance,
        'adjustments', v_adjust,
        'used', v_used,
        'pending', v_pending,
        'available', v_allowance + v_adjust - v_used - v_pending
    );
END;
$function$;

-- Nivel de acceso del usuario actual sobre un trabajador
CREATE OR REPLACE FUNCTION public.hr_access_level(p_worker_id UUID)
RETURNS TEXT
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_current_worker_id();
BEGIN
    IF v_me IS NULL OR p_worker_id IS NULL THEN
        RETURN NULL;
    END IF;

    IF p_worker_id = v_me AND NOT public.current_worker_is_direction() THEN
        RETURN 'self';
    END IF;

    IF public.current_worker_has_permission('hr.read') THEN
        RETURN 'hr';
    END IF;

    IF p_worker_id = v_me THEN
        RETURN 'self';
    END IF;

    IF public.hr_is_manager_of(p_worker_id) THEN
        RETURN 'manager';
    END IF;

    RETURN NULL;
END;
$function$;


-- ------------------------------------------------------------
-- 2. LECTURA
-- ------------------------------------------------------------

-- Ficha completa según el nivel de acceso. p_worker_id NULL = la propia.
CREATE OR REPLACE FUNCTION public.hr_get_employee(p_worker_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_target UUID := COALESCE(p_worker_id, v_me);
    v_level TEXT;
    v_worker RECORD;
    v_ep public.hr_employee_profiles;
    v_has_profile BOOLEAN;
    v_is_hr BOOLEAN;
    v_is_self BOOLEAN;
    v_not_self_or_direction BOOLEAN;
    v_salary_visible BOOLEAN;
    v_profile JSONB;
    v_result JSONB;
BEGIN
    PERFORM public.hr_require_existing_worker(v_target);

    v_level := public.hr_access_level(v_target);
    IF v_level IS NULL THEN
        RAISE EXCEPTION 'No tienes acceso a la ficha de este trabajador' USING ERRCODE = '42501';
    END IF;

    v_is_hr := v_level = 'hr';
    v_is_self := v_level = 'self';
    v_not_self_or_direction := v_target <> v_me OR public.current_worker_is_direction();
    v_salary_visible := v_is_self OR (v_is_hr AND public.current_worker_has_permission('system.salaries.read'));

    SELECT w.id, w.auth_user_id, w.is_active, p.email::TEXT AS email, p.status::TEXT AS account_status
    INTO v_worker
    FROM public.workers w
    LEFT JOIN public.profiles p ON p.id = w.auth_user_id
    WHERE w.id = v_target;

    SELECT * INTO v_ep FROM public.hr_employee_profiles WHERE worker_id = v_target;
    v_has_profile := FOUND;

    -- Datos laborales (todos los niveles)
    v_profile := jsonb_build_object(
        'employee_code', v_ep.employee_code,
        'job_title', v_ep.job_title,
        'department', v_ep.department,
        'manager_worker_id', v_ep.manager_worker_id,
        'manager_name', CASE WHEN v_ep.manager_worker_id IS NOT NULL THEN public.hr_worker_name(v_ep.manager_worker_id) END,
        'employment_status', COALESCE(v_ep.employment_status, 'active'),
        'hire_date', v_ep.hire_date,
        'work_location', v_ep.work_location,
        'work_mode', v_ep.work_mode,
        'weekly_hours', COALESCE(v_ep.weekly_hours, 40),
        'annual_vacation_days', COALESCE(v_ep.annual_vacation_days, 22)
    );

    -- Datos personales (propio y RRHH)
    IF v_is_self OR v_is_hr THEN
        v_profile := v_profile || jsonb_build_object(
            'legal_name', v_ep.legal_name,
            'national_id', v_ep.national_id,
            'social_security_number', v_ep.social_security_number,
            'birth_date', v_ep.birth_date,
            'personal_email', v_ep.personal_email,
            'phone', v_ep.phone,
            'address', v_ep.address,
            'postal_code', v_ep.postal_code,
            'city', v_ep.city,
            'province', v_ep.province,
            'country', COALESCE(v_ep.country, 'ES'),
            'iban', v_ep.iban,
            'emergency_contact_name', v_ep.emergency_contact_name,
            'emergency_contact_phone', v_ep.emergency_contact_phone,
            'emergency_contact_relation', v_ep.emergency_contact_relation,
            'termination_date', v_ep.termination_date
        );
    END IF;

    -- Solo RRHH
    IF v_is_hr THEN
        v_profile := v_profile || jsonb_build_object(
            'termination_reason', v_ep.termination_reason,
            'hr_notes', v_ep.hr_notes,
            'updated_at', v_ep.updated_at
        );
    END IF;

    v_result := jsonb_build_object(
        'access', v_level,
        'worker', jsonb_build_object(
            'worker_id', v_worker.id,
            'name', public.hr_worker_name(v_target),
            'email', v_worker.email,
            'is_active', v_worker.is_active,
            'account_status', v_worker.account_status,
            'roles', COALESCE((
                SELECT jsonb_agg(jsonb_build_object('code', r.code, 'name', r.name) ORDER BY r.name)
                FROM public.worker_role_assignments a
                JOIN public.worker_roles r ON r.id = a.role_id
                WHERE a.worker_auth_user_id = v_worker.auth_user_id AND r.is_active
            ), '[]'::JSONB)
        ),
        'has_profile', v_has_profile,
        'profile', v_profile,
        'capabilities', jsonb_build_object(
            'edit_personal', v_is_self,
            'manage', v_is_hr AND v_not_self_or_direction AND public.current_worker_has_permission('hr.manage'),
            'view_salary', v_salary_visible,
            'edit_salary', v_is_hr AND v_not_self_or_direction AND public.current_worker_has_permission('system.salaries.update'),
            'view_documents', v_is_self OR (v_is_hr AND public.current_worker_has_permission('hr.documents.read')),
            'manage_documents', v_is_hr AND v_not_self_or_direction AND public.current_worker_has_permission('hr.documents.manage'),
            'upload_own_documents', v_is_self,
            'approve_leave', (v_target <> v_me) AND (public.current_worker_has_permission('hr.leave.approve') OR public.hr_is_manager_of(v_target)),
            'record_leave', v_is_hr AND v_not_self_or_direction AND public.current_worker_has_permission('hr.manage'),
            'manage_time', v_is_hr AND v_not_self_or_direction AND public.current_worker_has_permission('hr.time.manage'),
            'manage_training', v_is_hr AND v_not_self_or_direction AND public.current_worker_has_permission('hr.training.manage'),
            'manage_reviews', v_is_hr AND v_not_self_or_direction AND public.current_worker_has_permission('hr.reviews.manage')
        ),
        'vacation', public.hr_vacation_balance(v_target, EXTRACT(YEAR FROM CURRENT_DATE)::INTEGER),
        'open_time_entry', (
            SELECT jsonb_build_object('id', t.id, 'clock_in', t.clock_in, 'notes', t.notes)
            FROM public.hr_time_entries t
            WHERE t.worker_id = v_target AND t.clock_out IS NULL
            LIMIT 1
        ),
        'direct_reports', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'worker_id', ep2.worker_id,
                'name', public.hr_worker_name(ep2.worker_id),
                'job_title', ep2.job_title
            ) ORDER BY public.hr_worker_name(ep2.worker_id))
            FROM public.hr_employee_profiles ep2
            JOIN public.workers w2 ON w2.id = ep2.worker_id
            WHERE ep2.manager_worker_id = v_target AND w2.is_active
        ), '[]'::JSONB),
        'leave_requests', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', l.id,
                'leave_type', l.leave_type,
                'start_date', l.start_date,
                'end_date', l.end_date,
                'half_day', l.half_day,
                'working_days', l.working_days,
                'reason', l.reason,
                'status', l.status,
                'review_comment', l.review_comment,
                'reviewed_at', l.reviewed_at,
                'reviewer_name', (SELECT COALESCE(NULLIF(BTRIM(rp.nombre), ''), rp.email::TEXT) FROM public.profiles rp WHERE rp.id = l.reviewed_by),
                'created_at', l.created_at,
                'has_document', EXISTS (SELECT 1 FROM public.hr_documents d WHERE d.leave_request_id = l.id)
            ) ORDER BY l.start_date DESC, l.created_at DESC)
            FROM (
                SELECT * FROM public.hr_leave_requests
                WHERE worker_id = v_target
                ORDER BY start_date DESC, created_at DESC
                LIMIT 100
            ) l
        ), '[]'::JSONB),
        'trainings', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', t.id,
                'kind', t.kind,
                'title', t.title,
                'provider', t.provider,
                'start_date', t.start_date,
                'end_date', t.end_date,
                'hours', t.hours,
                'status', t.status,
                'expires_on', t.expires_on,
                'notes', CASE WHEN v_level = 'manager' THEN NULL ELSE t.notes END,
                'document_id', CASE WHEN v_level = 'manager' THEN NULL ELSE t.document_id END
            ) ORDER BY COALESCE(t.start_date, t.created_at::DATE) DESC)
            FROM public.hr_trainings t
            WHERE t.worker_id = v_target
        ), '[]'::JSONB)
    );

    -- Contratos (propio y RRHH); salario solo si procede
    IF v_is_self OR v_is_hr THEN
        v_result := v_result || jsonb_build_object('contracts', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', c.id,
                'contract_type', c.contract_type,
                'start_date', c.start_date,
                'end_date', c.end_date,
                'trial_period_end', c.trial_period_end,
                'weekly_hours', c.weekly_hours,
                'working_schedule', c.working_schedule,
                'professional_category', c.professional_category,
                'collective_agreement', c.collective_agreement,
                'gross_annual_salary', CASE WHEN v_salary_visible THEN c.gross_annual_salary END,
                'salary_payments', CASE WHEN v_salary_visible THEN c.salary_payments END,
                'status', c.status,
                'notes', CASE WHEN v_is_hr THEN c.notes END,
                'updated_at', c.updated_at
            ) ORDER BY c.start_date DESC)
            FROM public.hr_contracts c
            WHERE c.worker_id = v_target
              AND (v_is_hr OR c.status <> 'draft')
        ), '[]'::JSONB));
    ELSE
        v_result := v_result || jsonb_build_object('contracts', '[]'::JSONB);
    END IF;

    -- Documentos
    IF v_is_self OR (v_is_hr AND public.current_worker_has_permission('hr.documents.read')) THEN
        v_result := v_result || jsonb_build_object('documents', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', d.id,
                'category', d.category,
                'title', d.title,
                'file_name', d.file_name,
                'storage_path', d.storage_path,
                'mime_type', d.mime_type,
                'file_size', d.file_size,
                'visible_to_employee', d.visible_to_employee,
                'uploaded_by_employee', d.uploaded_by_employee,
                'leave_request_id', d.leave_request_id,
                'created_at', d.created_at
            ) ORDER BY d.created_at DESC)
            FROM public.hr_documents d
            WHERE d.worker_id = v_target
              AND (v_is_hr OR d.visible_to_employee)
        ), '[]'::JSONB));
    ELSE
        v_result := v_result || jsonb_build_object('documents', '[]'::JSONB);
    END IF;

    -- Evaluaciones
    v_result := v_result || jsonb_build_object('reviews', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', r.id,
            'period_label', r.period_label,
            'review_date', r.review_date,
            'reviewer_worker_id', r.reviewer_worker_id,
            'reviewer_name', CASE WHEN r.reviewer_worker_id IS NOT NULL THEN public.hr_worker_name(r.reviewer_worker_id) END,
            'overall_rating', r.overall_rating,
            'strengths', r.strengths,
            'improvements', r.improvements,
            'goals', r.goals,
            'status', r.status,
            'employee_comment', r.employee_comment,
            'shared_at', r.shared_at,
            'acknowledged_at', r.acknowledged_at
        ) ORDER BY r.review_date DESC)
        FROM public.hr_performance_reviews r
        WHERE r.worker_id = v_target
          AND (
              v_is_hr
              OR (v_is_self AND r.status IN ('shared', 'acknowledged'))
              OR (v_level = 'manager' AND r.reviewer_worker_id = v_me)
          )
    ), '[]'::JSONB));

    -- Solo RRHH: incorporación/baja, historial, trazabilidad
    IF v_is_hr THEN
        v_result := v_result || jsonb_build_object(
            'lifecycle_tasks', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', t.id,
                    'process', t.process,
                    'title', t.title,
                    'due_date', t.due_date,
                    'position', t.position,
                    'is_done', t.is_done,
                    'done_at', t.done_at
                ) ORDER BY t.process, t.position, t.created_at)
                FROM public.hr_lifecycle_tasks t
                WHERE t.worker_id = v_target
            ), '[]'::JSONB),
            'events', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', e.id,
                    'event_type', e.event_type,
                    'effective_date', e.effective_date,
                    'title', e.title,
                    'description', e.description,
                    'visible_to_employee', e.visible_to_employee,
                    'created_at', e.created_at
                ) ORDER BY e.effective_date DESC, e.created_at DESC)
                FROM public.hr_events e
                WHERE e.worker_id = v_target
            ), '[]'::JSONB),
            'audit', COALESCE((
                SELECT jsonb_agg(x.item ORDER BY x.created_at DESC)
                FROM (
                    SELECT a.created_at, jsonb_build_object(
                        'created_at', a.created_at,
                        'entity', a.entity,
                        'action', a.action,
                        'changed_fields', a.changed_fields,
                        'actor_name', (SELECT COALESCE(NULLIF(BTRIM(ap.nombre), ''), ap.email::TEXT) FROM public.profiles ap WHERE ap.id = a.actor_user_id)
                    ) AS item
                    FROM public.hr_audit_log a
                    WHERE a.worker_id = v_target
                    ORDER BY a.created_at DESC
                    LIMIT 50
                ) x
            ), '[]'::JSONB)
        );
    ELSIF v_is_self THEN
        v_result := v_result || jsonb_build_object(
            'events', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', e.id,
                    'event_type', e.event_type,
                    'effective_date', e.effective_date,
                    'title', e.title,
                    'description', e.description
                ) ORDER BY e.effective_date DESC)
                FROM public.hr_events e
                WHERE e.worker_id = v_target AND e.visible_to_employee
            ), '[]'::JSONB)
        );
    END IF;

    RETURN v_result;
END;
$function$;


-- Plantilla completa (RRHH)
CREATE OR REPLACE FUNCTION public.hr_list_employees()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
    PERFORM public.hr_require_permission('hr.read');

    RETURN COALESCE((
        SELECT jsonb_agg(row_data ORDER BY row_name)
        FROM (
            SELECT
                public.hr_worker_name(w.id) AS row_name,
                jsonb_build_object(
                    'worker_id', w.id,
                    'name', public.hr_worker_name(w.id),
                    'email', p.email,
                    'is_active', w.is_active,
                    'account_status', p.status,
                    'roles', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object('code', r.code, 'name', r.name) ORDER BY r.name)
                        FROM public.worker_role_assignments a
                        JOIN public.worker_roles r ON r.id = a.role_id
                        WHERE a.worker_auth_user_id = w.auth_user_id AND r.is_active
                    ), '[]'::JSONB),
                    'has_profile', ep.worker_id IS NOT NULL,
                    'employee_code', ep.employee_code,
                    'job_title', ep.job_title,
                    'department', ep.department,
                    'manager_name', CASE WHEN ep.manager_worker_id IS NOT NULL THEN public.hr_worker_name(ep.manager_worker_id) END,
                    'employment_status', COALESCE(ep.employment_status, 'active'),
                    'hire_date', ep.hire_date,
                    'termination_date', ep.termination_date,
                    'contract_type', ac.contract_type,
                    'contract_end_date', ac.end_date,
                    'clocked_in', EXISTS (SELECT 1 FROM public.hr_time_entries t WHERE t.worker_id = w.id AND t.clock_out IS NULL),
                    'on_leave_today', EXISTS (
                        SELECT 1 FROM public.hr_leave_requests l
                        WHERE l.worker_id = w.id AND l.status = 'approved'
                          AND CURRENT_DATE BETWEEN l.start_date AND l.end_date
                    ),
                    'pending_requests', (
                        SELECT COUNT(*) FROM public.hr_leave_requests l
                        WHERE l.worker_id = w.id AND l.status = 'pending'
                    )
                ) AS row_data
            FROM public.workers w
            LEFT JOIN public.profiles p ON p.id = w.auth_user_id
            LEFT JOIN public.hr_employee_profiles ep ON ep.worker_id = w.id
            LEFT JOIN LATERAL (
                SELECT c.contract_type, c.end_date
                FROM public.hr_contracts c
                WHERE c.worker_id = w.id AND c.status = 'active'
                ORDER BY c.start_date DESC
                LIMIT 1
            ) ac ON TRUE
        ) s
    ), '[]'::JSONB);
END;
$function$;


-- Panel de RRHH
CREATE OR REPLACE FUNCTION public.hr_get_dashboard()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
    PERFORM public.hr_require_permission('hr.read');

    RETURN jsonb_build_object(
        'headcount', (
            SELECT COUNT(*) FROM public.workers w
            LEFT JOIN public.hr_employee_profiles ep ON ep.worker_id = w.id
            WHERE w.is_active AND COALESCE(ep.employment_status, 'active') <> 'terminated'
        ),
        'onboarding', (SELECT COUNT(*) FROM public.hr_employee_profiles WHERE employment_status = 'onboarding'),
        'offboarding', (SELECT COUNT(*) FROM public.hr_employee_profiles WHERE employment_status = 'offboarding'),
        'missing_profiles', (
            SELECT COUNT(*) FROM public.workers w
            WHERE w.is_active AND NOT EXISTS (SELECT 1 FROM public.hr_employee_profiles ep WHERE ep.worker_id = w.id)
        ),
        'pending_requests', (SELECT COUNT(*) FROM public.hr_leave_requests WHERE status = 'pending'),
        'on_leave_today', (
            SELECT COUNT(DISTINCT l.worker_id) FROM public.hr_leave_requests l
            WHERE l.status = 'approved' AND CURRENT_DATE BETWEEN l.start_date AND l.end_date
        ),
        'clocked_in_now', (SELECT COUNT(*) FROM public.hr_time_entries WHERE clock_out IS NULL),
        'upcoming_absences', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', l.id,
                'worker_id', l.worker_id,
                'name', public.hr_worker_name(l.worker_id),
                'leave_type', l.leave_type,
                'start_date', l.start_date,
                'end_date', l.end_date,
                'working_days', l.working_days
            ) ORDER BY l.start_date)
            FROM public.hr_leave_requests l
            WHERE l.status = 'approved'
              AND l.end_date >= CURRENT_DATE
              AND l.start_date <= CURRENT_DATE + 14
        ), '[]'::JSONB),
        'contracts_ending', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', c.id,
                'worker_id', c.worker_id,
                'name', public.hr_worker_name(c.worker_id),
                'contract_type', c.contract_type,
                'end_date', c.end_date,
                'trial_period_end', c.trial_period_end
            ) ORDER BY LEAST(COALESCE(c.end_date, 'infinity'::DATE), COALESCE(c.trial_period_end, 'infinity'::DATE)))
            FROM public.hr_contracts c
            WHERE c.status = 'active'
              AND (
                  c.end_date BETWEEN CURRENT_DATE AND CURRENT_DATE + 45
                  OR c.trial_period_end BETWEEN CURRENT_DATE AND CURRENT_DATE + 30
              )
        ), '[]'::JSONB),
        'certifications_expiring', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', t.id,
                'worker_id', t.worker_id,
                'name', public.hr_worker_name(t.worker_id),
                'title', t.title,
                'expires_on', t.expires_on
            ) ORDER BY t.expires_on)
            FROM public.hr_trainings t
            WHERE t.expires_on IS NOT NULL
              AND t.status <> 'cancelled'
              AND t.expires_on <= CURRENT_DATE + 60
        ), '[]'::JSONB),
        'reviews_pending_ack', (SELECT COUNT(*) FROM public.hr_performance_reviews WHERE status = 'shared'),
        'open_lifecycle_tasks', (SELECT COUNT(*) FROM public.hr_lifecycle_tasks WHERE NOT is_done)
    );
END;
$function$;


-- Solicitudes de ausencia: equipo (responsable) o toda la plantilla (RRHH)
CREATE OR REPLACE FUNCTION public.hr_list_leave_requests(
    p_status TEXT DEFAULT 'pending',
    p_from DATE DEFAULT NULL,
    p_to DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_all BOOLEAN := public.current_worker_has_permission('hr.leave.approve')
                     OR public.current_worker_has_permission('hr.read');
    v_can_approve_all BOOLEAN := public.current_worker_has_permission('hr.leave.approve');
    v_status TEXT := COALESCE(NULLIF(BTRIM(p_status), ''), 'pending');
BEGIN
    IF v_status NOT IN ('pending', 'approved', 'rejected', 'cancelled', 'all') THEN
        RAISE EXCEPTION 'Estado no válido' USING ERRCODE = '22023';
    END IF;

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', l.id,
            'worker_id', l.worker_id,
            'worker_name', public.hr_worker_name(l.worker_id),
            'leave_type', l.leave_type,
            'start_date', l.start_date,
            'end_date', l.end_date,
            'half_day', l.half_day,
            'working_days', l.working_days,
            'reason', l.reason,
            'status', l.status,
            'review_comment', l.review_comment,
            'reviewed_at', l.reviewed_at,
            'reviewer_name', (SELECT COALESCE(NULLIF(BTRIM(rp.nombre), ''), rp.email::TEXT) FROM public.profiles rp WHERE rp.id = l.reviewed_by),
            'created_at', l.created_at,
            'has_document', EXISTS (SELECT 1 FROM public.hr_documents d WHERE d.leave_request_id = l.id),
            'can_review', l.status = 'pending' AND l.worker_id <> v_me AND (v_can_approve_all OR mgr.is_report)
        ) ORDER BY l.start_date, l.created_at)
        FROM public.hr_leave_requests l
        CROSS JOIN LATERAL (
            SELECT EXISTS (
                SELECT 1 FROM public.hr_employee_profiles ep
                WHERE ep.worker_id = l.worker_id AND ep.manager_worker_id = v_me
            ) AS is_report
        ) mgr
        WHERE (v_all OR mgr.is_report)
          AND (v_status = 'all' OR l.status = v_status)
          AND (p_from IS NULL OR l.end_date >= p_from)
          AND (p_to IS NULL OR l.start_date <= p_to)
    ), '[]'::JSONB);
END;
$function$;


-- Fichajes: propios, de un miembro del equipo, o de toda la plantilla
CREATE OR REPLACE FUNCTION public.hr_list_time_entries(
    p_worker_id UUID DEFAULT NULL,
    p_from DATE DEFAULT NULL,
    p_to DATE DEFAULT NULL,
    p_all BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_target UUID := COALESCE(p_worker_id, v_me);
    v_from DATE := COALESCE(p_from, CURRENT_DATE - 30);
    v_to DATE := COALESCE(p_to, CURRENT_DATE);
BEGIN
    IF v_to < v_from THEN
        RAISE EXCEPTION 'El rango de fechas no es válido' USING ERRCODE = '22023';
    END IF;

    IF v_to - v_from > 93 THEN
        RAISE EXCEPTION 'Consulta como máximo tres meses de registros' USING ERRCODE = '22023';
    END IF;

    IF COALESCE(p_all, FALSE) THEN
        IF NOT public.current_worker_has_permission('hr.time.read') THEN
            RAISE EXCEPTION 'No tienes permiso para consultar el registro horario de la plantilla' USING ERRCODE = '42501';
        END IF;
    ELSIF v_target <> v_me
          AND NOT public.current_worker_has_permission('hr.time.read')
          AND NOT public.hr_is_manager_of(v_target) THEN
        RAISE EXCEPTION 'No tienes acceso a los fichajes de este trabajador' USING ERRCODE = '42501';
    END IF;

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', t.id,
            'worker_id', t.worker_id,
            'worker_name', public.hr_worker_name(t.worker_id),
            'work_date', t.work_date,
            'clock_in', t.clock_in,
            'clock_out', t.clock_out,
            'break_minutes', t.break_minutes,
            'worked_minutes', CASE
                WHEN t.clock_out IS NULL THEN NULL
                ELSE GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (t.clock_out - t.clock_in)) / 60)::INTEGER - t.break_minutes)
            END,
            'source', t.source,
            'notes', t.notes,
            'is_corrected', t.is_corrected,
            'correction_reason', t.correction_reason,
            'original_clock_in', t.original_clock_in,
            'original_clock_out', t.original_clock_out,
            'corrected_at', t.corrected_at
        ) ORDER BY t.clock_in DESC)
        FROM public.hr_time_entries t
        WHERE t.work_date BETWEEN v_from AND v_to
          AND (COALESCE(p_all, FALSE) OR t.worker_id = v_target)
    ), '[]'::JSONB);
END;
$function$;


-- Mi equipo (responsable directo)
CREATE OR REPLACE FUNCTION public.hr_get_my_team()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'worker_id', ep.worker_id,
            'name', public.hr_worker_name(ep.worker_id),
            'job_title', ep.job_title,
            'department', ep.department,
            'employment_status', ep.employment_status,
            'clocked_in', EXISTS (SELECT 1 FROM public.hr_time_entries t WHERE t.worker_id = ep.worker_id AND t.clock_out IS NULL),
            'on_leave_today', EXISTS (
                SELECT 1 FROM public.hr_leave_requests l
                WHERE l.worker_id = ep.worker_id AND l.status = 'approved'
                  AND CURRENT_DATE BETWEEN l.start_date AND l.end_date
            ),
            'pending_requests', (
                SELECT COUNT(*) FROM public.hr_leave_requests l
                WHERE l.worker_id = ep.worker_id AND l.status = 'pending'
            ),
            'vacation', public.hr_vacation_balance(ep.worker_id, EXTRACT(YEAR FROM CURRENT_DATE)::INTEGER)
        ) ORDER BY public.hr_worker_name(ep.worker_id))
        FROM public.hr_employee_profiles ep
        JOIN public.workers w ON w.id = ep.worker_id
        WHERE ep.manager_worker_id = v_me AND w.is_active
    ), '[]'::JSONB);
END;
$function$;


-- Festivos (cualquier trabajador)
CREATE OR REPLACE FUNCTION public.hr_list_holidays(p_year INTEGER DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_year INTEGER := COALESCE(p_year, EXTRACT(YEAR FROM CURRENT_DATE)::INTEGER);
BEGIN
    PERFORM public.hr_require_worker();

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object('holiday_date', h.holiday_date, 'name', h.name) ORDER BY h.holiday_date)
        FROM public.hr_holidays h
        WHERE EXTRACT(YEAR FROM h.holiday_date) = v_year
    ), '[]'::JSONB);
END;
$function$;


-- Mis nóminas (módulo de nóminas existente; solo aprobadas o pagadas)
CREATE OR REPLACE FUNCTION public.hr_list_my_payroll()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', r.id,
            'period_year', r.period_year,
            'period_month', r.period_month,
            'gross_salary', r.gross_salary,
            'employee_deductions', r.employee_deductions,
            'net_salary', r.net_salary,
            'status', r.status,
            'payment_date', r.payment_date,
            'documents', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', d.id,
                    'file_name', d.file_name,
                    'storage_path', d.storage_path,
                    'created_at', d.created_at
                ) ORDER BY d.created_at DESC)
                FROM public.payroll_documents d
                WHERE d.payroll_id = r.id
            ), '[]'::JSONB)
        ) ORDER BY r.period_year DESC, r.period_month DESC)
        FROM public.payroll_records r
        WHERE r.worker_id = v_me
          AND r.status IN ('approved', 'paid')
    ), '[]'::JSONB);
END;
$function$;


-- ------------------------------------------------------------
-- 3. ESCRITURA: AUTOSERVICIO
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.hr_update_my_personal_data(p_data JSONB)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_allowed TEXT[] := ARRAY[
        'phone', 'personal_email', 'address', 'postal_code', 'city', 'province', 'country',
        'iban', 'emergency_contact_name', 'emergency_contact_phone', 'emergency_contact_relation'
    ];
    v_keys TEXT[];
    v_email TEXT;
    v_iban TEXT;
    v_country TEXT;
BEGIN
    IF p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
        RAISE EXCEPTION 'Datos no válidos' USING ERRCODE = '22023';
    END IF;

    SELECT COALESCE(array_agg(k), '{}'::TEXT[]) INTO v_keys
    FROM jsonb_object_keys(p_data) k
    WHERE k = ANY (v_allowed);

    IF cardinality(v_keys) = 0 THEN
        RETURN;
    END IF;

    PERFORM public.enforce_security_rate_limit('hr_self_update:' || auth.uid()::TEXT, 30, 3600);

    v_email := LOWER(public.hr_jtext(p_data, 'personal_email', 254));
    IF p_data ? 'personal_email' AND v_email IS NOT NULL AND v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
        RAISE EXCEPTION 'El correo personal no es válido' USING ERRCODE = '22023';
    END IF;

    v_iban := UPPER(REPLACE(COALESCE(p_data ->> 'iban', ''), ' ', ''));
    v_iban := NULLIF(v_iban, '');
    IF p_data ? 'iban' AND v_iban IS NOT NULL AND v_iban !~ '^[A-Z]{2}[0-9]{2}[A-Z0-9]{10,30}$' THEN
        RAISE EXCEPTION 'El IBAN no tiene un formato válido' USING ERRCODE = '22023';
    END IF;

    v_country := UPPER(public.hr_jtext(p_data, 'country', 2));

    INSERT INTO public.hr_employee_profiles (worker_id)
    VALUES (v_me)
    ON CONFLICT (worker_id) DO NOTHING;

    UPDATE public.hr_employee_profiles
    SET
        phone = CASE WHEN p_data ? 'phone' THEN public.hr_jtext(p_data, 'phone', 40) ELSE phone END,
        personal_email = CASE WHEN p_data ? 'personal_email' THEN v_email ELSE personal_email END,
        address = CASE WHEN p_data ? 'address' THEN public.hr_jtext(p_data, 'address', 300) ELSE address END,
        postal_code = CASE WHEN p_data ? 'postal_code' THEN public.hr_jtext(p_data, 'postal_code', 20) ELSE postal_code END,
        city = CASE WHEN p_data ? 'city' THEN public.hr_jtext(p_data, 'city', 120) ELSE city END,
        province = CASE WHEN p_data ? 'province' THEN public.hr_jtext(p_data, 'province', 120) ELSE province END,
        country = CASE WHEN p_data ? 'country' THEN COALESCE(v_country, 'ES') ELSE country END,
        iban = CASE WHEN p_data ? 'iban' THEN v_iban ELSE iban END,
        emergency_contact_name = CASE WHEN p_data ? 'emergency_contact_name' THEN public.hr_jtext(p_data, 'emergency_contact_name', 120) ELSE emergency_contact_name END,
        emergency_contact_phone = CASE WHEN p_data ? 'emergency_contact_phone' THEN public.hr_jtext(p_data, 'emergency_contact_phone', 40) ELSE emergency_contact_phone END,
        emergency_contact_relation = CASE WHEN p_data ? 'emergency_contact_relation' THEN public.hr_jtext(p_data, 'emergency_contact_relation', 60) ELSE emergency_contact_relation END,
        updated_by = auth.uid()
    WHERE worker_id = v_me;

    PERFORM public.hr_log(v_me, 'profile', v_me::TEXT, 'self_update', v_keys);
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_request_leave(
    p_leave_type TEXT,
    p_start_date DATE,
    p_end_date DATE,
    p_half_day BOOLEAN DEFAULT FALSE,
    p_reason TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_type TEXT := LOWER(BTRIM(COALESCE(p_leave_type, '')));
    v_days NUMERIC;
    v_balance JSONB;
    v_id UUID;
BEGIN
    IF v_type NOT IN ('vacation', 'personal', 'sick', 'medical_appointment', 'parental', 'marriage', 'bereavement', 'unpaid', 'training', 'other') THEN
        RAISE EXCEPTION 'Tipo de ausencia no válido' USING ERRCODE = '22023';
    END IF;

    IF p_start_date IS NULL OR p_end_date IS NULL OR p_end_date < p_start_date THEN
        RAISE EXCEPTION 'Las fechas no son válidas' USING ERRCODE = '22023';
    END IF;

    IF p_end_date - p_start_date > 366 THEN
        RAISE EXCEPTION 'El periodo no puede superar un año' USING ERRCODE = '22023';
    END IF;

    IF COALESCE(p_half_day, FALSE) AND p_start_date <> p_end_date THEN
        RAISE EXCEPTION 'Media jornada solo es posible en un único día' USING ERRCODE = '22023';
    END IF;

    IF v_type = 'vacation' AND p_start_date < CURRENT_DATE THEN
        RAISE EXCEPTION 'Las vacaciones se solicitan con fecha futura' USING ERRCODE = '22023';
    END IF;

    IF p_start_date < CURRENT_DATE - 30 THEN
        RAISE EXCEPTION 'Solo puedes registrar ausencias de los últimos 30 días. Para fechas anteriores, contacta con RRHH' USING ERRCODE = '22023';
    END IF;

    PERFORM public.enforce_security_rate_limit('hr_leave_request:' || auth.uid()::TEXT, 20, 3600);

    v_days := public.hr_count_working_days(p_start_date, p_end_date, COALESCE(p_half_day, FALSE));

    IF v_type IN ('vacation', 'personal') AND v_days = 0 THEN
        RAISE EXCEPTION 'El periodo elegido no incluye días laborables' USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.hr_leave_requests l
        WHERE l.worker_id = v_me
          AND l.status IN ('pending', 'approved')
          AND l.start_date <= p_end_date
          AND l.end_date >= p_start_date
    ) THEN
        RAISE EXCEPTION 'Ya tienes una solicitud pendiente o aprobada que coincide con esas fechas' USING ERRCODE = '22023';
    END IF;

    IF v_type = 'vacation' THEN
        v_balance := public.hr_vacation_balance(v_me, EXTRACT(YEAR FROM p_start_date)::INTEGER);
        IF (v_balance ->> 'available')::NUMERIC < v_days THEN
            RAISE EXCEPTION 'No tienes días de vacaciones suficientes: te quedan % y solicitas %',
                (v_balance ->> 'available'), v_days USING ERRCODE = '22023';
        END IF;
    END IF;

    INSERT INTO public.hr_leave_requests (
        worker_id, leave_type, start_date, end_date, half_day, working_days, reason, status, created_by
    )
    VALUES (
        v_me, v_type, p_start_date, p_end_date, COALESCE(p_half_day, FALSE), v_days,
        LEFT(NULLIF(BTRIM(p_reason), ''), 1000), 'pending', auth.uid()
    )
    RETURNING id INTO v_id;

    PERFORM public.hr_log(v_me, 'leave_request', v_id::TEXT, 'request', ARRAY['leave_type', 'start_date', 'end_date']);

    RETURN v_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_cancel_leave_request(p_request_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_row public.hr_leave_requests;
BEGIN
    SELECT * INTO v_row FROM public.hr_leave_requests WHERE id = p_request_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Solicitud no encontrada' USING ERRCODE = '22023';
    END IF;

    IF v_row.worker_id = v_me THEN
        IF NOT (v_row.status = 'pending' OR (v_row.status = 'approved' AND v_row.start_date > CURRENT_DATE)) THEN
            RAISE EXCEPTION 'Solo puedes anular solicitudes pendientes o aprobadas que aún no han empezado' USING ERRCODE = '22023';
        END IF;
    ELSE
        IF NOT (public.current_worker_has_permission('hr.leave.approve') OR public.current_worker_has_permission('hr.manage')) THEN
            RAISE EXCEPTION 'No tienes permiso para anular esta solicitud' USING ERRCODE = '42501';
        END IF;
        IF v_row.status NOT IN ('pending', 'approved') THEN
            RAISE EXCEPTION 'La solicitud ya no se puede anular' USING ERRCODE = '22023';
        END IF;
    END IF;

    UPDATE public.hr_leave_requests
    SET status = 'cancelled'
    WHERE id = p_request_id;

    PERFORM public.hr_log(v_row.worker_id, 'leave_request', p_request_id::TEXT, 'cancel', ARRAY['status']);
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_clock_in(p_notes TEXT DEFAULT NULL)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_id UUID;
BEGIN
    IF EXISTS (SELECT 1 FROM public.hr_time_entries WHERE worker_id = v_me AND clock_out IS NULL) THEN
        RAISE EXCEPTION 'Ya tienes una jornada en curso. Registra la salida antes de iniciar otra' USING ERRCODE = '22023';
    END IF;

    PERFORM public.enforce_security_rate_limit('hr_clock:' || auth.uid()::TEXT, 30, 3600);

    INSERT INTO public.hr_time_entries (worker_id, work_date, clock_in, source, notes)
    VALUES (
        v_me,
        (clock_timestamp() AT TIME ZONE 'Europe/Madrid')::DATE,
        clock_timestamp(),
        'self',
        LEFT(NULLIF(BTRIM(p_notes), ''), 500)
    )
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_clock_out(
    p_break_minutes INTEGER DEFAULT 0,
    p_notes TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_entry public.hr_time_entries;
    v_now TIMESTAMPTZ := clock_timestamp();
    v_minutes INTEGER;
    v_break INTEGER := COALESCE(p_break_minutes, 0);
BEGIN
    SELECT * INTO v_entry
    FROM public.hr_time_entries
    WHERE worker_id = v_me AND clock_out IS NULL
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No tienes ninguna jornada en curso' USING ERRCODE = '22023';
    END IF;

    IF v_now - v_entry.clock_in > INTERVAL '24 hours' THEN
        RAISE EXCEPTION 'La jornada abierta supera 24 horas. Pide a RRHH que la corrija' USING ERRCODE = '22023';
    END IF;

    v_minutes := FLOOR(EXTRACT(EPOCH FROM (v_now - v_entry.clock_in)) / 60)::INTEGER;

    IF v_break < 0 OR v_break > v_minutes THEN
        RAISE EXCEPTION 'La pausa no puede superar el tiempo de la jornada' USING ERRCODE = '22023';
    END IF;

    UPDATE public.hr_time_entries
    SET
        clock_out = GREATEST(v_now, clock_in + INTERVAL '1 second'),
        break_minutes = v_break,
        notes = COALESCE(LEFT(NULLIF(BTRIM(p_notes), ''), 500), notes)
    WHERE id = v_entry.id;

    RETURN v_entry.id;
END;
$function$;


-- Registro de un documento ya subido al bucket hr-documents.
-- Propio (cualquier trabajador, justificantes y similares) o RRHH.
CREATE OR REPLACE FUNCTION public.hr_register_document(
    p_worker_id UUID,
    p_storage_path TEXT,
    p_file_name TEXT,
    p_file_size BIGINT,
    p_mime_type TEXT,
    p_category TEXT,
    p_title TEXT,
    p_visible_to_employee BOOLEAN DEFAULT TRUE,
    p_leave_request_id UUID DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_target UUID := COALESCE(p_worker_id, v_me);
    v_category TEXT := LOWER(BTRIM(COALESCE(p_category, '')));
    v_self_upload BOOLEAN;
    v_id UUID;
BEGIN
    PERFORM public.hr_require_existing_worker(v_target);

    v_self_upload := v_target = v_me AND NOT (
        public.current_worker_has_permission('hr.documents.manage') AND public.current_worker_is_direction()
    );

    IF v_self_upload THEN
        IF v_category NOT IN ('justification', 'certificate', 'medical', 'training', 'other') THEN
            RAISE EXCEPTION 'Categoría no permitida para tus documentos' USING ERRCODE = '22023';
        END IF;
        PERFORM public.enforce_security_rate_limit('hr_document_upload:' || auth.uid()::TEXT, 20, 3600);
    ELSE
        PERFORM public.hr_require_permission('hr.documents.manage');
        PERFORM public.hr_guard_not_self(v_target);
        IF v_category NOT IN ('contract', 'identity', 'certificate', 'medical', 'justification', 'training', 'review', 'payroll_other', 'other') THEN
            RAISE EXCEPTION 'Categoría no válida' USING ERRCODE = '22023';
        END IF;
    END IF;

    IF p_storage_path IS NULL
       OR p_storage_path !~* ('^' || v_target::TEXT || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png)$') THEN
        RAISE EXCEPTION 'Ruta de documento no válida' USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM storage.objects o
        WHERE o.bucket_id = 'hr-documents' AND o.name = p_storage_path
    ) THEN
        RAISE EXCEPTION 'No se encuentra el archivo subido' USING ERRCODE = '22023';
    END IF;

    IF p_leave_request_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.hr_leave_requests l
        WHERE l.id = p_leave_request_id AND l.worker_id = v_target
    ) THEN
        RAISE EXCEPTION 'La solicitud de ausencia no corresponde a este trabajador' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.hr_documents (
        worker_id, category, title, file_name, storage_path, mime_type, file_size,
        visible_to_employee, uploaded_by, uploaded_by_employee, leave_request_id
    )
    VALUES (
        v_target,
        v_category,
        LEFT(COALESCE(NULLIF(BTRIM(p_title), ''), NULLIF(BTRIM(p_file_name), ''), 'Documento'), 200),
        LEFT(COALESCE(NULLIF(BTRIM(p_file_name), ''), 'documento'), 255),
        p_storage_path,
        LOWER(BTRIM(COALESCE(p_mime_type, ''))),
        p_file_size,
        CASE WHEN v_self_upload THEN TRUE ELSE COALESCE(p_visible_to_employee, TRUE) END,
        auth.uid(),
        v_self_upload,
        p_leave_request_id
    )
    RETURNING id INTO v_id;

    PERFORM public.hr_log(v_target, 'document', v_id::TEXT, CASE WHEN v_self_upload THEN 'self_upload' ELSE 'upload' END, ARRAY[v_category]);

    RETURN v_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_acknowledge_review(p_review_id UUID, p_comment TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_row public.hr_performance_reviews;
BEGIN
    SELECT * INTO v_row FROM public.hr_performance_reviews WHERE id = p_review_id FOR UPDATE;

    IF NOT FOUND OR v_row.worker_id <> v_me THEN
        RAISE EXCEPTION 'Evaluación no encontrada' USING ERRCODE = '22023';
    END IF;

    IF v_row.status <> 'shared' THEN
        RAISE EXCEPTION 'Esta evaluación no está pendiente de confirmar' USING ERRCODE = '22023';
    END IF;

    UPDATE public.hr_performance_reviews
    SET status = 'acknowledged',
        employee_comment = LEFT(NULLIF(BTRIM(p_comment), ''), 2000),
        acknowledged_at = clock_timestamp()
    WHERE id = p_review_id;

    PERFORM public.hr_log(v_me, 'review', p_review_id::TEXT, 'acknowledge', ARRAY['status', 'employee_comment']);
END;
$function$;


-- ------------------------------------------------------------
-- 4. ESCRITURA: RESPONSABLE DIRECTO Y RRHH
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.hr_review_leave_request(
    p_request_id UUID,
    p_approve BOOLEAN,
    p_comment TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_row public.hr_leave_requests;
    v_comment TEXT := LEFT(NULLIF(BTRIM(p_comment), ''), 1000);
BEGIN
    IF p_approve IS NULL THEN
        RAISE EXCEPTION 'Indica si apruebas o rechazas la solicitud' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_row FROM public.hr_leave_requests WHERE id = p_request_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Solicitud no encontrada' USING ERRCODE = '22023';
    END IF;

    IF v_row.worker_id = v_me THEN
        RAISE EXCEPTION 'No puedes resolver tus propias solicitudes' USING ERRCODE = '42501';
    END IF;

    IF NOT (public.current_worker_has_permission('hr.leave.approve') OR public.hr_is_manager_of(v_row.worker_id)) THEN
        RAISE EXCEPTION 'No puedes resolver solicitudes de este trabajador' USING ERRCODE = '42501';
    END IF;

    IF v_row.status <> 'pending' THEN
        RAISE EXCEPTION 'La solicitud ya está resuelta' USING ERRCODE = '22023';
    END IF;

    IF NOT p_approve AND v_comment IS NULL THEN
        RAISE EXCEPTION 'Indica el motivo del rechazo' USING ERRCODE = '22023';
    END IF;

    UPDATE public.hr_leave_requests
    SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
        reviewed_by = auth.uid(),
        reviewed_at = clock_timestamp(),
        review_comment = v_comment
    WHERE id = p_request_id;

    PERFORM public.hr_log(v_row.worker_id, 'leave_request', p_request_id::TEXT,
        CASE WHEN p_approve THEN 'approve' ELSE 'reject' END, ARRAY['status']);
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_record_leave(
    p_worker_id UUID,
    p_leave_type TEXT,
    p_start_date DATE,
    p_end_date DATE,
    p_half_day BOOLEAN DEFAULT FALSE,
    p_reason TEXT DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_type TEXT := LOWER(BTRIM(COALESCE(p_leave_type, '')));
    v_days NUMERIC;
    v_id UUID;
BEGIN
    PERFORM public.hr_require_permission('hr.manage');
    PERFORM public.hr_require_existing_worker(p_worker_id);
    PERFORM public.hr_guard_not_self(p_worker_id);

    IF v_type NOT IN ('vacation', 'personal', 'sick', 'medical_appointment', 'parental', 'marriage', 'bereavement', 'unpaid', 'training', 'other') THEN
        RAISE EXCEPTION 'Tipo de ausencia no válido' USING ERRCODE = '22023';
    END IF;

    IF p_start_date IS NULL OR p_end_date IS NULL OR p_end_date < p_start_date OR p_end_date - p_start_date > 366 THEN
        RAISE EXCEPTION 'Las fechas no son válidas' USING ERRCODE = '22023';
    END IF;

    IF COALESCE(p_half_day, FALSE) AND p_start_date <> p_end_date THEN
        RAISE EXCEPTION 'Media jornada solo es posible en un único día' USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.hr_leave_requests l
        WHERE l.worker_id = p_worker_id
          AND l.status IN ('pending', 'approved')
          AND l.start_date <= p_end_date
          AND l.end_date >= p_start_date
    ) THEN
        RAISE EXCEPTION 'Ya hay una solicitud pendiente o aprobada que coincide con esas fechas' USING ERRCODE = '22023';
    END IF;

    v_days := public.hr_count_working_days(p_start_date, p_end_date, COALESCE(p_half_day, FALSE));

    INSERT INTO public.hr_leave_requests (
        worker_id, leave_type, start_date, end_date, half_day, working_days, reason,
        status, reviewed_by, reviewed_at, created_by
    )
    VALUES (
        p_worker_id, v_type, p_start_date, p_end_date, COALESCE(p_half_day, FALSE), v_days,
        LEFT(NULLIF(BTRIM(p_reason), ''), 1000),
        'approved', auth.uid(), clock_timestamp(), auth.uid()
    )
    RETURNING id INTO v_id;

    PERFORM public.hr_log(p_worker_id, 'leave_request', v_id::TEXT, 'record', ARRAY['leave_type', 'start_date', 'end_date']);

    RETURN v_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_save_employee_profile(p_worker_id UUID, p_data JSONB)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_allowed TEXT[] := ARRAY[
        'legal_name', 'national_id', 'social_security_number', 'birth_date', 'personal_email',
        'phone', 'address', 'postal_code', 'city', 'province', 'country', 'iban',
        'emergency_contact_name', 'emergency_contact_phone', 'emergency_contact_relation',
        'employee_code', 'job_title', 'department', 'manager_worker_id', 'hire_date',
        'work_location', 'work_mode', 'weekly_hours', 'annual_vacation_days', 'hr_notes'
    ];
    v_keys TEXT[];
    v_manager UUID;
    v_email TEXT;
    v_iban TEXT;
    v_mode TEXT;
    v_weekly NUMERIC;
    v_vacation NUMERIC;
BEGIN
    PERFORM public.hr_require_permission('hr.manage');
    PERFORM public.hr_require_existing_worker(p_worker_id);
    PERFORM public.hr_guard_not_self(p_worker_id);

    IF p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
        RAISE EXCEPTION 'Datos no válidos' USING ERRCODE = '22023';
    END IF;

    SELECT COALESCE(array_agg(k), '{}'::TEXT[]) INTO v_keys
    FROM jsonb_object_keys(p_data) k
    WHERE k = ANY (v_allowed);

    -- Responsable directo: existente, distinto y sin ciclos
    IF p_data ? 'manager_worker_id' THEN
        v_manager := NULLIF(BTRIM(p_data ->> 'manager_worker_id'), '')::UUID;
        IF v_manager IS NOT NULL THEN
            IF v_manager = p_worker_id THEN
                RAISE EXCEPTION 'Una persona no puede ser su propio responsable' USING ERRCODE = '22023';
            END IF;
            PERFORM public.hr_require_existing_worker(v_manager);
            IF EXISTS (
                WITH RECURSIVE chain(worker_id, depth) AS (
                    SELECT ep.manager_worker_id, 1
                    FROM public.hr_employee_profiles ep
                    WHERE ep.worker_id = v_manager
                    UNION ALL
                    SELECT ep.manager_worker_id, c.depth + 1
                    FROM public.hr_employee_profiles ep
                    JOIN chain c ON ep.worker_id = c.worker_id
                    WHERE c.worker_id IS NOT NULL AND c.depth < 50
                )
                SELECT 1 FROM chain WHERE worker_id = p_worker_id
            ) THEN
                RAISE EXCEPTION 'Esa asignación crearía un ciclo de responsables' USING ERRCODE = '22023';
            END IF;
        END IF;
    END IF;

    v_email := LOWER(public.hr_jtext(p_data, 'personal_email', 254));
    IF p_data ? 'personal_email' AND v_email IS NOT NULL AND v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
        RAISE EXCEPTION 'El correo personal no es válido' USING ERRCODE = '22023';
    END IF;

    v_iban := NULLIF(UPPER(REPLACE(COALESCE(p_data ->> 'iban', ''), ' ', '')), '');
    IF p_data ? 'iban' AND v_iban IS NOT NULL AND v_iban !~ '^[A-Z]{2}[0-9]{2}[A-Z0-9]{10,30}$' THEN
        RAISE EXCEPTION 'El IBAN no tiene un formato válido' USING ERRCODE = '22023';
    END IF;

    v_mode := public.hr_jtext(p_data, 'work_mode', 20);
    IF p_data ? 'work_mode' AND v_mode IS NOT NULL AND v_mode NOT IN ('onsite', 'remote', 'hybrid') THEN
        RAISE EXCEPTION 'Modalidad de trabajo no válida' USING ERRCODE = '22023';
    END IF;

    v_weekly := public.hr_jnum(p_data, 'weekly_hours');
    IF p_data ? 'weekly_hours' AND (v_weekly IS NULL OR v_weekly <= 0 OR v_weekly > 60) THEN
        RAISE EXCEPTION 'Las horas semanales deben estar entre 1 y 60' USING ERRCODE = '22023';
    END IF;

    v_vacation := public.hr_jnum(p_data, 'annual_vacation_days');
    IF p_data ? 'annual_vacation_days' AND (v_vacation IS NULL OR v_vacation < 0 OR v_vacation > 60) THEN
        RAISE EXCEPTION 'Los días de vacaciones deben estar entre 0 y 60' USING ERRCODE = '22023';
    END IF;

    IF p_data ? 'employee_code'
       AND public.hr_jtext(p_data, 'employee_code', 40) IS NOT NULL
       AND EXISTS (
           SELECT 1 FROM public.hr_employee_profiles ep
           WHERE ep.employee_code = public.hr_jtext(p_data, 'employee_code', 40)
             AND ep.worker_id <> p_worker_id
       ) THEN
        RAISE EXCEPTION 'Ese código de empleado ya está asignado' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.hr_employee_profiles (worker_id)
    VALUES (p_worker_id)
    ON CONFLICT (worker_id) DO NOTHING;

    UPDATE public.hr_employee_profiles
    SET
        legal_name = CASE WHEN p_data ? 'legal_name' THEN public.hr_jtext(p_data, 'legal_name', 200) ELSE legal_name END,
        national_id = CASE WHEN p_data ? 'national_id' THEN UPPER(public.hr_jtext(p_data, 'national_id', 20)) ELSE national_id END,
        social_security_number = CASE WHEN p_data ? 'social_security_number' THEN public.hr_jtext(p_data, 'social_security_number', 20) ELSE social_security_number END,
        birth_date = CASE WHEN p_data ? 'birth_date' THEN public.hr_jdate(p_data, 'birth_date') ELSE birth_date END,
        personal_email = CASE WHEN p_data ? 'personal_email' THEN v_email ELSE personal_email END,
        phone = CASE WHEN p_data ? 'phone' THEN public.hr_jtext(p_data, 'phone', 40) ELSE phone END,
        address = CASE WHEN p_data ? 'address' THEN public.hr_jtext(p_data, 'address', 300) ELSE address END,
        postal_code = CASE WHEN p_data ? 'postal_code' THEN public.hr_jtext(p_data, 'postal_code', 20) ELSE postal_code END,
        city = CASE WHEN p_data ? 'city' THEN public.hr_jtext(p_data, 'city', 120) ELSE city END,
        province = CASE WHEN p_data ? 'province' THEN public.hr_jtext(p_data, 'province', 120) ELSE province END,
        country = CASE WHEN p_data ? 'country' THEN COALESCE(UPPER(public.hr_jtext(p_data, 'country', 2)), 'ES') ELSE country END,
        iban = CASE WHEN p_data ? 'iban' THEN v_iban ELSE iban END,
        emergency_contact_name = CASE WHEN p_data ? 'emergency_contact_name' THEN public.hr_jtext(p_data, 'emergency_contact_name', 120) ELSE emergency_contact_name END,
        emergency_contact_phone = CASE WHEN p_data ? 'emergency_contact_phone' THEN public.hr_jtext(p_data, 'emergency_contact_phone', 40) ELSE emergency_contact_phone END,
        emergency_contact_relation = CASE WHEN p_data ? 'emergency_contact_relation' THEN public.hr_jtext(p_data, 'emergency_contact_relation', 60) ELSE emergency_contact_relation END,
        employee_code = CASE WHEN p_data ? 'employee_code' THEN public.hr_jtext(p_data, 'employee_code', 40) ELSE employee_code END,
        job_title = CASE WHEN p_data ? 'job_title' THEN public.hr_jtext(p_data, 'job_title', 120) ELSE job_title END,
        department = CASE WHEN p_data ? 'department' THEN public.hr_jtext(p_data, 'department', 120) ELSE department END,
        manager_worker_id = CASE WHEN p_data ? 'manager_worker_id' THEN v_manager ELSE manager_worker_id END,
        hire_date = CASE WHEN p_data ? 'hire_date' THEN public.hr_jdate(p_data, 'hire_date') ELSE hire_date END,
        work_location = CASE WHEN p_data ? 'work_location' THEN public.hr_jtext(p_data, 'work_location', 120) ELSE work_location END,
        work_mode = CASE WHEN p_data ? 'work_mode' THEN v_mode ELSE work_mode END,
        weekly_hours = CASE WHEN p_data ? 'weekly_hours' THEN v_weekly ELSE weekly_hours END,
        annual_vacation_days = CASE WHEN p_data ? 'annual_vacation_days' THEN v_vacation ELSE annual_vacation_days END,
        hr_notes = CASE WHEN p_data ? 'hr_notes' THEN LEFT(NULLIF(BTRIM(p_data ->> 'hr_notes'), ''), 4000) ELSE hr_notes END,
        updated_by = auth.uid()
    WHERE worker_id = p_worker_id;

    PERFORM public.hr_log(p_worker_id, 'profile', p_worker_id::TEXT, 'update', v_keys);
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_set_employment_status(
    p_worker_id UUID,
    p_status TEXT,
    p_effective_date DATE DEFAULT NULL,
    p_reason TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_status TEXT := LOWER(BTRIM(COALESCE(p_status, '')));
    v_date DATE := COALESCE(p_effective_date, CURRENT_DATE);
    v_previous TEXT;
    v_labels JSONB := '{"onboarding":"En incorporación","active":"Activo","on_leave":"De baja o excedencia","offboarding":"En proceso de baja","terminated":"Baja definitiva"}'::JSONB;
BEGIN
    PERFORM public.hr_require_permission('hr.manage');
    PERFORM public.hr_require_existing_worker(p_worker_id);
    PERFORM public.hr_guard_not_self(p_worker_id);

    IF NOT (v_labels ? v_status) THEN
        RAISE EXCEPTION 'Estado laboral no válido' USING ERRCODE = '22023';
    END IF;

    IF v_status = 'terminated' AND NULLIF(BTRIM(p_reason), '') IS NULL THEN
        RAISE EXCEPTION 'Indica el motivo de la baja' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.hr_employee_profiles (worker_id)
    VALUES (p_worker_id)
    ON CONFLICT (worker_id) DO NOTHING;

    SELECT employment_status INTO v_previous
    FROM public.hr_employee_profiles WHERE worker_id = p_worker_id FOR UPDATE;

    UPDATE public.hr_employee_profiles
    SET employment_status = v_status,
        hire_date = CASE WHEN v_status IN ('onboarding', 'active') AND hire_date IS NULL THEN v_date ELSE hire_date END,
        termination_date = CASE
            WHEN v_status = 'terminated' THEN v_date
            WHEN v_status IN ('onboarding', 'active') THEN NULL
            ELSE termination_date
        END,
        termination_reason = CASE
            WHEN v_status = 'terminated' THEN LEFT(BTRIM(p_reason), 1000)
            WHEN v_status IN ('onboarding', 'active') THEN NULL
            ELSE termination_reason
        END,
        updated_by = auth.uid()
    WHERE worker_id = p_worker_id;

    INSERT INTO public.hr_events (worker_id, event_type, effective_date, title, description, visible_to_employee, created_by)
    VALUES (
        p_worker_id,
        CASE WHEN v_status = 'terminated' THEN 'termination'
             WHEN v_status = 'onboarding' AND v_previous IS DISTINCT FROM 'onboarding' THEN 'hire'
             ELSE 'status_change' END,
        v_date,
        'Estado laboral: ' || (v_labels ->> v_status),
        LEFT(NULLIF(BTRIM(p_reason), ''), 1000),
        TRUE,
        auth.uid()
    );

    PERFORM public.hr_log(p_worker_id, 'profile', p_worker_id::TEXT, 'status_change', ARRAY['employment_status']);
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_save_contract(p_contract_id UUID, p_worker_id UUID, p_data JSONB)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_existing public.hr_contracts;
    v_type TEXT;
    v_status TEXT;
    v_start DATE;
    v_end DATE;
    v_trial DATE;
    v_hours NUMERIC;
    v_salary NUMERIC;
    v_payments NUMERIC;
    v_salary_keys BOOLEAN;
    v_id UUID;
BEGIN
    PERFORM public.hr_require_permission('hr.manage');
    PERFORM public.hr_require_existing_worker(p_worker_id);
    PERFORM public.hr_guard_not_self(p_worker_id);

    IF p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
        RAISE EXCEPTION 'Datos no válidos' USING ERRCODE = '22023';
    END IF;

    v_salary_keys := p_data ? 'gross_annual_salary' OR p_data ? 'salary_payments';
    IF v_salary_keys AND NOT public.current_worker_has_permission('system.salaries.update') THEN
        RAISE EXCEPTION 'No tienes permiso para modificar salarios' USING ERRCODE = '42501';
    END IF;

    IF p_contract_id IS NOT NULL THEN
        SELECT * INTO v_existing FROM public.hr_contracts WHERE id = p_contract_id FOR UPDATE;
        IF NOT FOUND OR v_existing.worker_id <> p_worker_id THEN
            RAISE EXCEPTION 'Contrato no encontrado' USING ERRCODE = '22023';
        END IF;
    END IF;

    v_type := COALESCE(public.hr_jtext(p_data, 'contract_type', 30), v_existing.contract_type);
    v_status := COALESCE(public.hr_jtext(p_data, 'status', 20), v_existing.status, 'active');
    v_start := CASE WHEN p_data ? 'start_date' THEN public.hr_jdate(p_data, 'start_date') ELSE v_existing.start_date END;
    v_end := CASE WHEN p_data ? 'end_date' THEN public.hr_jdate(p_data, 'end_date') ELSE v_existing.end_date END;
    v_trial := CASE WHEN p_data ? 'trial_period_end' THEN public.hr_jdate(p_data, 'trial_period_end') ELSE v_existing.trial_period_end END;
    v_hours := CASE WHEN p_data ? 'weekly_hours' THEN public.hr_jnum(p_data, 'weekly_hours') ELSE v_existing.weekly_hours END;
    v_salary := CASE WHEN p_data ? 'gross_annual_salary' THEN public.hr_jnum(p_data, 'gross_annual_salary') ELSE v_existing.gross_annual_salary END;
    v_payments := CASE WHEN p_data ? 'salary_payments' THEN public.hr_jnum(p_data, 'salary_payments') ELSE v_existing.salary_payments END;

    IF v_type IS NULL OR v_type NOT IN ('indefinido', 'temporal', 'practicas', 'formacion', 'fijo_discontinuo', 'autonomo', 'otro') THEN
        RAISE EXCEPTION 'Tipo de contrato no válido' USING ERRCODE = '22023';
    END IF;
    IF v_status NOT IN ('draft', 'active', 'ended', 'cancelled') THEN
        RAISE EXCEPTION 'Estado del contrato no válido' USING ERRCODE = '22023';
    END IF;
    IF v_start IS NULL THEN
        RAISE EXCEPTION 'La fecha de inicio es obligatoria' USING ERRCODE = '22023';
    END IF;
    IF v_end IS NOT NULL AND v_end < v_start THEN
        RAISE EXCEPTION 'La fecha de fin no puede ser anterior al inicio' USING ERRCODE = '22023';
    END IF;
    IF v_hours IS NOT NULL AND (v_hours <= 0 OR v_hours > 60) THEN
        RAISE EXCEPTION 'Las horas semanales deben estar entre 1 y 60' USING ERRCODE = '22023';
    END IF;
    IF v_salary IS NOT NULL AND v_salary < 0 THEN
        RAISE EXCEPTION 'El salario no puede ser negativo' USING ERRCODE = '22023';
    END IF;
    IF v_payments IS NOT NULL AND v_payments NOT IN (12, 14, 15, 16) THEN
        RAISE EXCEPTION 'Las pagas deben ser 12, 14, 15 o 16' USING ERRCODE = '22023';
    END IF;

    IF p_contract_id IS NULL THEN
        INSERT INTO public.hr_contracts (
            worker_id, contract_type, start_date, end_date, trial_period_end, weekly_hours,
            working_schedule, professional_category, collective_agreement,
            gross_annual_salary, salary_payments, status, notes, created_by, updated_by
        )
        VALUES (
            p_worker_id, v_type, v_start, v_end, v_trial, v_hours,
            public.hr_jtext(p_data, 'working_schedule', 300),
            public.hr_jtext(p_data, 'professional_category', 120),
            public.hr_jtext(p_data, 'collective_agreement', 200),
            v_salary, v_payments::SMALLINT, v_status,
            LEFT(NULLIF(BTRIM(p_data ->> 'notes'), ''), 2000),
            auth.uid(), auth.uid()
        )
        RETURNING id INTO v_id;

        INSERT INTO public.hr_events (worker_id, event_type, effective_date, title, visible_to_employee, created_by)
        VALUES (p_worker_id, 'contract', v_start, 'Nuevo contrato', TRUE, auth.uid());

        PERFORM public.hr_log(p_worker_id, 'contract', v_id::TEXT, 'create',
            CASE WHEN v_salary_keys THEN ARRAY['contract', 'salary'] ELSE ARRAY['contract'] END);
    ELSE
        UPDATE public.hr_contracts
        SET contract_type = v_type,
            start_date = v_start,
            end_date = v_end,
            trial_period_end = v_trial,
            weekly_hours = v_hours,
            working_schedule = CASE WHEN p_data ? 'working_schedule' THEN public.hr_jtext(p_data, 'working_schedule', 300) ELSE working_schedule END,
            professional_category = CASE WHEN p_data ? 'professional_category' THEN public.hr_jtext(p_data, 'professional_category', 120) ELSE professional_category END,
            collective_agreement = CASE WHEN p_data ? 'collective_agreement' THEN public.hr_jtext(p_data, 'collective_agreement', 200) ELSE collective_agreement END,
            gross_annual_salary = v_salary,
            salary_payments = v_payments::SMALLINT,
            status = v_status,
            notes = CASE WHEN p_data ? 'notes' THEN LEFT(NULLIF(BTRIM(p_data ->> 'notes'), ''), 2000) ELSE notes END,
            updated_by = auth.uid()
        WHERE id = p_contract_id
        RETURNING id INTO v_id;

        IF v_salary_keys AND v_salary IS DISTINCT FROM v_existing.gross_annual_salary THEN
            INSERT INTO public.hr_events (worker_id, event_type, effective_date, title, visible_to_employee, created_by)
            VALUES (p_worker_id, 'salary_change', CURRENT_DATE, 'Cambio de condiciones salariales', FALSE, auth.uid());
        END IF;

        PERFORM public.hr_log(p_worker_id, 'contract', v_id::TEXT, 'update',
            ARRAY(SELECT k FROM jsonb_object_keys(p_data) k ORDER BY k));
    END IF;

    RETURN v_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_delete_document(p_document_id UUID)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_row public.hr_documents;
BEGIN
    PERFORM public.hr_require_permission('hr.documents.manage');

    SELECT * INTO v_row FROM public.hr_documents WHERE id = p_document_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Documento no encontrado' USING ERRCODE = '22023';
    END IF;

    PERFORM public.hr_guard_not_self(v_row.worker_id);

    DELETE FROM public.hr_documents WHERE id = p_document_id;

    PERFORM public.hr_log(v_row.worker_id, 'document', p_document_id::TEXT, 'delete', ARRAY[v_row.category]);

    RETURN v_row.storage_path;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_adjust_vacation(
    p_worker_id UUID,
    p_year INTEGER,
    p_days NUMERIC,
    p_reason TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_id UUID;
BEGIN
    PERFORM public.hr_require_permission('hr.manage');
    PERFORM public.hr_require_existing_worker(p_worker_id);
    PERFORM public.hr_guard_not_self(p_worker_id);

    IF p_year IS NULL OR p_year < 2000 OR p_year > 2200 THEN
        RAISE EXCEPTION 'Año no válido' USING ERRCODE = '22023';
    END IF;
    IF p_days IS NULL OR p_days = 0 OR p_days < -60 OR p_days > 60 OR (p_days * 2) <> ROUND(p_days * 2) THEN
        RAISE EXCEPTION 'Indica un ajuste entre -60 y 60 días, en medios días' USING ERRCODE = '22023';
    END IF;
    IF length(BTRIM(COALESCE(p_reason, ''))) < 3 THEN
        RAISE EXCEPTION 'Indica el motivo del ajuste' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.hr_vacation_adjustments (worker_id, year, days, reason, created_by)
    VALUES (p_worker_id, p_year, p_days, LEFT(BTRIM(p_reason), 500), auth.uid())
    RETURNING id INTO v_id;

    PERFORM public.hr_log(p_worker_id, 'vacation_adjustment', v_id::TEXT, 'create', ARRAY['days']);

    RETURN v_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_save_time_entry(
    p_entry_id UUID,
    p_worker_id UUID,
    p_clock_in TIMESTAMPTZ,
    p_clock_out TIMESTAMPTZ,
    p_break_minutes INTEGER,
    p_reason TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_existing public.hr_time_entries;
    v_reason TEXT := LEFT(NULLIF(BTRIM(p_reason), ''), 500);
    v_break INTEGER := COALESCE(p_break_minutes, 0);
    v_id UUID;
BEGIN
    PERFORM public.hr_require_permission('hr.time.manage');
    PERFORM public.hr_require_existing_worker(p_worker_id);
    PERFORM public.hr_guard_not_self(p_worker_id);

    IF v_reason IS NULL OR length(v_reason) < 5 THEN
        RAISE EXCEPTION 'Indica el motivo de la corrección (mínimo 5 caracteres)' USING ERRCODE = '22023';
    END IF;

    IF p_clock_in IS NULL THEN
        RAISE EXCEPTION 'La hora de entrada es obligatoria' USING ERRCODE = '22023';
    END IF;

    IF p_clock_in > clock_timestamp() + INTERVAL '5 minutes' THEN
        RAISE EXCEPTION 'La entrada no puede ser futura' USING ERRCODE = '22023';
    END IF;

    IF p_clock_out IS NOT NULL THEN
        IF p_clock_out <= p_clock_in THEN
            RAISE EXCEPTION 'La salida debe ser posterior a la entrada' USING ERRCODE = '22023';
        END IF;
        IF p_clock_out - p_clock_in > INTERVAL '24 hours' THEN
            RAISE EXCEPTION 'Una jornada no puede superar 24 horas' USING ERRCODE = '22023';
        END IF;
        IF v_break < 0 OR v_break > FLOOR(EXTRACT(EPOCH FROM (p_clock_out - p_clock_in)) / 60) THEN
            RAISE EXCEPTION 'La pausa no puede superar la duración de la jornada' USING ERRCODE = '22023';
        END IF;
    ELSIF v_break <> 0 THEN
        RAISE EXCEPTION 'Indica la salida para registrar una pausa' USING ERRCODE = '22023';
    END IF;

    IF p_entry_id IS NOT NULL THEN
        SELECT * INTO v_existing FROM public.hr_time_entries WHERE id = p_entry_id FOR UPDATE;
        IF NOT FOUND OR v_existing.worker_id <> p_worker_id THEN
            RAISE EXCEPTION 'Registro no encontrado' USING ERRCODE = '22023';
        END IF;
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.hr_time_entries t
        WHERE t.worker_id = p_worker_id
          AND (p_entry_id IS NULL OR t.id <> p_entry_id)
          AND tstzrange(t.clock_in, COALESCE(t.clock_out, 'infinity'::TIMESTAMPTZ))
              && tstzrange(p_clock_in, COALESCE(p_clock_out, 'infinity'::TIMESTAMPTZ))
    ) THEN
        RAISE EXCEPTION 'El horario se solapa con otro registro de ese trabajador' USING ERRCODE = '22023';
    END IF;

    IF p_entry_id IS NULL THEN
        INSERT INTO public.hr_time_entries (
            worker_id, work_date, clock_in, clock_out, break_minutes, source,
            is_corrected, correction_reason, corrected_by, corrected_at
        )
        VALUES (
            p_worker_id,
            (p_clock_in AT TIME ZONE 'Europe/Madrid')::DATE,
            p_clock_in, p_clock_out, v_break, 'hr',
            TRUE, v_reason, auth.uid(), clock_timestamp()
        )
        RETURNING id INTO v_id;

        PERFORM public.hr_log(p_worker_id, 'time_entry', v_id::TEXT, 'create', ARRAY['clock_in', 'clock_out', 'break_minutes']);
    ELSE
        UPDATE public.hr_time_entries
        SET original_clock_in = COALESCE(original_clock_in, v_existing.clock_in),
            original_clock_out = CASE WHEN is_corrected THEN original_clock_out ELSE v_existing.clock_out END,
            work_date = (p_clock_in AT TIME ZONE 'Europe/Madrid')::DATE,
            clock_in = p_clock_in,
            clock_out = p_clock_out,
            break_minutes = v_break,
            is_corrected = TRUE,
            correction_reason = v_reason,
            corrected_by = auth.uid(),
            corrected_at = clock_timestamp()
        WHERE id = p_entry_id
        RETURNING id INTO v_id;

        PERFORM public.hr_log(p_worker_id, 'time_entry', v_id::TEXT, 'correct', ARRAY['clock_in', 'clock_out', 'break_minutes']);
    END IF;

    RETURN v_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_save_training(p_training_id UUID, p_worker_id UUID, p_data JSONB)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_existing public.hr_trainings;
    v_kind TEXT;
    v_status TEXT;
    v_title TEXT;
    v_start DATE;
    v_end DATE;
    v_hours NUMERIC;
    v_doc UUID;
    v_id UUID;
BEGIN
    PERFORM public.hr_require_permission('hr.training.manage');
    PERFORM public.hr_require_existing_worker(p_worker_id);
    PERFORM public.hr_guard_not_self(p_worker_id);

    IF p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
        RAISE EXCEPTION 'Datos no válidos' USING ERRCODE = '22023';
    END IF;

    IF p_training_id IS NOT NULL THEN
        SELECT * INTO v_existing FROM public.hr_trainings WHERE id = p_training_id FOR UPDATE;
        IF NOT FOUND OR v_existing.worker_id <> p_worker_id THEN
            RAISE EXCEPTION 'Formación no encontrada' USING ERRCODE = '22023';
        END IF;
    END IF;

    v_kind := COALESCE(public.hr_jtext(p_data, 'kind', 20), v_existing.kind, 'training');
    v_status := COALESCE(public.hr_jtext(p_data, 'status', 20), v_existing.status, 'planned');
    v_title := COALESCE(public.hr_jtext(p_data, 'title', 200), v_existing.title);
    v_start := CASE WHEN p_data ? 'start_date' THEN public.hr_jdate(p_data, 'start_date') ELSE v_existing.start_date END;
    v_end := CASE WHEN p_data ? 'end_date' THEN public.hr_jdate(p_data, 'end_date') ELSE v_existing.end_date END;
    v_hours := CASE WHEN p_data ? 'hours' THEN public.hr_jnum(p_data, 'hours') ELSE v_existing.hours END;
    v_doc := CASE WHEN p_data ? 'document_id' THEN NULLIF(BTRIM(p_data ->> 'document_id'), '')::UUID ELSE v_existing.document_id END;

    IF v_kind NOT IN ('training', 'certification') THEN
        RAISE EXCEPTION 'Tipo no válido' USING ERRCODE = '22023';
    END IF;
    IF v_status NOT IN ('planned', 'in_progress', 'completed', 'cancelled') THEN
        RAISE EXCEPTION 'Estado no válido' USING ERRCODE = '22023';
    END IF;
    IF v_title IS NULL OR length(v_title) < 2 THEN
        RAISE EXCEPTION 'El título es obligatorio' USING ERRCODE = '22023';
    END IF;
    IF v_start IS NOT NULL AND v_end IS NOT NULL AND v_end < v_start THEN
        RAISE EXCEPTION 'La fecha de fin no puede ser anterior al inicio' USING ERRCODE = '22023';
    END IF;
    IF v_hours IS NOT NULL AND v_hours < 0 THEN
        RAISE EXCEPTION 'Las horas no pueden ser negativas' USING ERRCODE = '22023';
    END IF;
    IF v_doc IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.hr_documents d WHERE d.id = v_doc AND d.worker_id = p_worker_id
    ) THEN
        RAISE EXCEPTION 'El documento no pertenece a este trabajador' USING ERRCODE = '22023';
    END IF;

    IF p_training_id IS NULL THEN
        INSERT INTO public.hr_trainings (
            worker_id, kind, title, provider, start_date, end_date, hours, status,
            expires_on, notes, document_id, created_by
        )
        VALUES (
            p_worker_id, v_kind, v_title,
            public.hr_jtext(p_data, 'provider', 200),
            v_start, v_end, v_hours, v_status,
            public.hr_jdate(p_data, 'expires_on'),
            LEFT(NULLIF(BTRIM(p_data ->> 'notes'), ''), 2000),
            v_doc, auth.uid()
        )
        RETURNING id INTO v_id;

        PERFORM public.hr_log(p_worker_id, 'training', v_id::TEXT, 'create', ARRAY['training']);
    ELSE
        UPDATE public.hr_trainings
        SET kind = v_kind,
            title = v_title,
            provider = CASE WHEN p_data ? 'provider' THEN public.hr_jtext(p_data, 'provider', 200) ELSE provider END,
            start_date = v_start,
            end_date = v_end,
            hours = v_hours,
            status = v_status,
            expires_on = CASE WHEN p_data ? 'expires_on' THEN public.hr_jdate(p_data, 'expires_on') ELSE expires_on END,
            notes = CASE WHEN p_data ? 'notes' THEN LEFT(NULLIF(BTRIM(p_data ->> 'notes'), ''), 2000) ELSE notes END,
            document_id = v_doc
        WHERE id = p_training_id
        RETURNING id INTO v_id;

        PERFORM public.hr_log(p_worker_id, 'training', v_id::TEXT, 'update',
            ARRAY(SELECT k FROM jsonb_object_keys(p_data) k ORDER BY k));
    END IF;

    RETURN v_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_delete_training(p_training_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_row public.hr_trainings;
BEGIN
    PERFORM public.hr_require_permission('hr.training.manage');

    SELECT * INTO v_row FROM public.hr_trainings WHERE id = p_training_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Formación no encontrada' USING ERRCODE = '22023';
    END IF;

    PERFORM public.hr_guard_not_self(v_row.worker_id);

    DELETE FROM public.hr_trainings WHERE id = p_training_id;

    PERFORM public.hr_log(v_row.worker_id, 'training', p_training_id::TEXT, 'delete', ARRAY['training']);
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_save_review(p_review_id UUID, p_worker_id UUID, p_data JSONB)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID;
    v_existing public.hr_performance_reviews;
    v_status TEXT;
    v_rating NUMERIC;
    v_reviewer UUID;
    v_period TEXT;
    v_id UUID;
BEGIN
    v_me := public.hr_require_permission('hr.reviews.manage');
    PERFORM public.hr_require_existing_worker(p_worker_id);
    PERFORM public.hr_guard_not_self(p_worker_id);

    IF p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
        RAISE EXCEPTION 'Datos no válidos' USING ERRCODE = '22023';
    END IF;

    IF p_review_id IS NOT NULL THEN
        SELECT * INTO v_existing FROM public.hr_performance_reviews WHERE id = p_review_id FOR UPDATE;
        IF NOT FOUND OR v_existing.worker_id <> p_worker_id THEN
            RAISE EXCEPTION 'Evaluación no encontrada' USING ERRCODE = '22023';
        END IF;
        IF v_existing.status = 'acknowledged' THEN
            RAISE EXCEPTION 'La evaluación ya fue confirmada por el trabajador y no se puede modificar' USING ERRCODE = '22023';
        END IF;
    END IF;

    v_status := COALESCE(public.hr_jtext(p_data, 'status', 20), v_existing.status, 'draft');
    IF v_status NOT IN ('draft', 'shared') THEN
        RAISE EXCEPTION 'Estado no válido' USING ERRCODE = '22023';
    END IF;

    v_rating := CASE WHEN p_data ? 'overall_rating' THEN public.hr_jnum(p_data, 'overall_rating') ELSE v_existing.overall_rating END;
    IF v_rating IS NOT NULL AND (v_rating < 1 OR v_rating > 5 OR v_rating <> ROUND(v_rating)) THEN
        RAISE EXCEPTION 'La valoración debe ser un número entero entre 1 y 5' USING ERRCODE = '22023';
    END IF;

    v_reviewer := CASE
        WHEN p_data ? 'reviewer_worker_id' THEN NULLIF(BTRIM(p_data ->> 'reviewer_worker_id'), '')::UUID
        ELSE COALESCE(v_existing.reviewer_worker_id, v_me)
    END;
    IF v_reviewer IS NOT NULL THEN
        PERFORM public.hr_require_existing_worker(v_reviewer);
        IF v_reviewer = p_worker_id THEN
            RAISE EXCEPTION 'La persona evaluadora no puede ser la evaluada' USING ERRCODE = '22023';
        END IF;
    END IF;

    v_period := COALESCE(public.hr_jtext(p_data, 'period_label', 80), v_existing.period_label);
    IF v_period IS NULL OR length(v_period) < 2 THEN
        RAISE EXCEPTION 'Indica el periodo evaluado' USING ERRCODE = '22023';
    END IF;

    IF p_review_id IS NULL THEN
        INSERT INTO public.hr_performance_reviews (
            worker_id, reviewer_worker_id, period_label, review_date, overall_rating,
            strengths, improvements, goals, status, shared_at, created_by
        )
        VALUES (
            p_worker_id, v_reviewer, v_period,
            COALESCE(public.hr_jdate(p_data, 'review_date'), CURRENT_DATE),
            v_rating::SMALLINT,
            LEFT(NULLIF(BTRIM(p_data ->> 'strengths'), ''), 4000),
            LEFT(NULLIF(BTRIM(p_data ->> 'improvements'), ''), 4000),
            LEFT(NULLIF(BTRIM(p_data ->> 'goals'), ''), 4000),
            v_status,
            CASE WHEN v_status = 'shared' THEN clock_timestamp() END,
            auth.uid()
        )
        RETURNING id INTO v_id;

        PERFORM public.hr_log(p_worker_id, 'review', v_id::TEXT, 'create', ARRAY['review']);
    ELSE
        UPDATE public.hr_performance_reviews
        SET reviewer_worker_id = v_reviewer,
            period_label = v_period,
            review_date = CASE WHEN p_data ? 'review_date' THEN COALESCE(public.hr_jdate(p_data, 'review_date'), review_date) ELSE review_date END,
            overall_rating = v_rating::SMALLINT,
            strengths = CASE WHEN p_data ? 'strengths' THEN LEFT(NULLIF(BTRIM(p_data ->> 'strengths'), ''), 4000) ELSE strengths END,
            improvements = CASE WHEN p_data ? 'improvements' THEN LEFT(NULLIF(BTRIM(p_data ->> 'improvements'), ''), 4000) ELSE improvements END,
            goals = CASE WHEN p_data ? 'goals' THEN LEFT(NULLIF(BTRIM(p_data ->> 'goals'), ''), 4000) ELSE goals END,
            status = v_status,
            shared_at = CASE WHEN v_status = 'shared' THEN COALESCE(shared_at, clock_timestamp()) ELSE NULL END
        WHERE id = p_review_id
        RETURNING id INTO v_id;

        PERFORM public.hr_log(p_worker_id, 'review', v_id::TEXT, 'update',
            ARRAY(SELECT k FROM jsonb_object_keys(p_data) k ORDER BY k));
    END IF;

    RETURN v_id;
END;
$function$;


-- Incorporación / baja: lista de tareas
CREATE OR REPLACE FUNCTION public.hr_start_lifecycle(p_worker_id UUID, p_process TEXT)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_process TEXT := LOWER(BTRIM(COALESCE(p_process, '')));
    v_titles TEXT[];
    v_count INTEGER;
BEGIN
    PERFORM public.hr_require_permission('hr.manage');
    PERFORM public.hr_require_existing_worker(p_worker_id);
    PERFORM public.hr_guard_not_self(p_worker_id);

    IF v_process NOT IN ('onboarding', 'offboarding') THEN
        RAISE EXCEPTION 'Proceso no válido' USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.hr_lifecycle_tasks
        WHERE worker_id = p_worker_id AND process = v_process
    ) THEN
        RAISE EXCEPTION 'Este proceso ya tiene una lista de tareas' USING ERRCODE = '22023';
    END IF;

    v_titles := CASE v_process
        WHEN 'onboarding' THEN ARRAY[
            'Firmar el contrato de trabajo',
            'Recoger datos personales y bancarios',
            'Alta en la Seguridad Social',
            'Entregar equipo y accesos necesarios',
            'Presentación al equipo y a su responsable',
            'Formación de bienvenida y prevención de riesgos laborales'
        ]
        ELSE ARRAY[
            'Comunicar la baja y la fecha efectiva',
            'Calcular liquidación y finiquito',
            'Baja en la Seguridad Social',
            'Recuperar equipo y material',
            'Revocar accesos (Dirección desactiva la cuenta en Equipo)',
            'Entrevista de salida'
        ]
    END;

    INSERT INTO public.hr_lifecycle_tasks (worker_id, process, title, position, created_by)
    SELECT p_worker_id, v_process, t.title, t.ord::INTEGER, auth.uid()
    FROM unnest(v_titles) WITH ORDINALITY AS t(title, ord);

    GET DIAGNOSTICS v_count = ROW_COUNT;

    PERFORM public.hr_log(p_worker_id, 'lifecycle', v_process, 'start', ARRAY[v_process]);

    RETURN v_count;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_save_lifecycle_task(
    p_task_id UUID,
    p_worker_id UUID,
    p_process TEXT,
    p_title TEXT,
    p_due_date DATE DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_process TEXT := LOWER(BTRIM(COALESCE(p_process, '')));
    v_title TEXT := LEFT(NULLIF(BTRIM(p_title), ''), 200);
    v_id UUID;
BEGIN
    PERFORM public.hr_require_permission('hr.manage');
    PERFORM public.hr_require_existing_worker(p_worker_id);
    PERFORM public.hr_guard_not_self(p_worker_id);

    IF v_title IS NULL OR length(v_title) < 2 THEN
        RAISE EXCEPTION 'Escribe la tarea' USING ERRCODE = '22023';
    END IF;

    IF p_task_id IS NULL THEN
        IF v_process NOT IN ('onboarding', 'offboarding') THEN
            RAISE EXCEPTION 'Proceso no válido' USING ERRCODE = '22023';
        END IF;
        INSERT INTO public.hr_lifecycle_tasks (worker_id, process, title, due_date, position, created_by)
        VALUES (
            p_worker_id, v_process, v_title, p_due_date,
            COALESCE((SELECT MAX(position) + 1 FROM public.hr_lifecycle_tasks WHERE worker_id = p_worker_id AND process = v_process), 1),
            auth.uid()
        )
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.hr_lifecycle_tasks
        SET title = v_title, due_date = p_due_date
        WHERE id = p_task_id AND worker_id = p_worker_id
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN
            RAISE EXCEPTION 'Tarea no encontrada' USING ERRCODE = '22023';
        END IF;
    END IF;

    RETURN v_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_set_lifecycle_task_done(p_task_id UUID, p_done BOOLEAN)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_row public.hr_lifecycle_tasks;
BEGIN
    PERFORM public.hr_require_permission('hr.manage');

    SELECT * INTO v_row FROM public.hr_lifecycle_tasks WHERE id = p_task_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tarea no encontrada' USING ERRCODE = '22023';
    END IF;

    PERFORM public.hr_guard_not_self(v_row.worker_id);

    UPDATE public.hr_lifecycle_tasks
    SET is_done = COALESCE(p_done, FALSE),
        done_at = CASE WHEN COALESCE(p_done, FALSE) THEN clock_timestamp() END,
        done_by = CASE WHEN COALESCE(p_done, FALSE) THEN auth.uid() END
    WHERE id = p_task_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_delete_lifecycle_task(p_task_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_row public.hr_lifecycle_tasks;
BEGIN
    PERFORM public.hr_require_permission('hr.manage');

    SELECT * INTO v_row FROM public.hr_lifecycle_tasks WHERE id = p_task_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tarea no encontrada' USING ERRCODE = '22023';
    END IF;

    PERFORM public.hr_guard_not_self(v_row.worker_id);

    DELETE FROM public.hr_lifecycle_tasks WHERE id = p_task_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_add_event(
    p_worker_id UUID,
    p_event_type TEXT,
    p_effective_date DATE,
    p_title TEXT,
    p_description TEXT DEFAULT NULL,
    p_visible_to_employee BOOLEAN DEFAULT FALSE
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_type TEXT := LOWER(BTRIM(COALESCE(p_event_type, '')));
    v_title TEXT := LEFT(NULLIF(BTRIM(p_title), ''), 200);
    v_id UUID;
BEGIN
    PERFORM public.hr_require_permission('hr.manage');
    PERFORM public.hr_require_existing_worker(p_worker_id);
    PERFORM public.hr_guard_not_self(p_worker_id);

    IF v_type NOT IN ('promotion', 'department_change', 'contract', 'note') THEN
        RAISE EXCEPTION 'Tipo de evento no válido' USING ERRCODE = '22023';
    END IF;
    IF v_title IS NULL OR length(v_title) < 2 THEN
        RAISE EXCEPTION 'Escribe un título' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.hr_events (worker_id, event_type, effective_date, title, description, visible_to_employee, created_by)
    VALUES (
        p_worker_id, v_type, COALESCE(p_effective_date, CURRENT_DATE), v_title,
        LEFT(NULLIF(BTRIM(p_description), ''), 2000),
        COALESCE(p_visible_to_employee, FALSE),
        auth.uid()
    )
    RETURNING id INTO v_id;

    PERFORM public.hr_log(p_worker_id, 'event', v_id::TEXT, 'create', ARRAY[v_type]);

    RETURN v_id;
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_save_holiday(p_date DATE, p_name TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_name TEXT := LEFT(NULLIF(BTRIM(p_name), ''), 120);
BEGIN
    PERFORM public.hr_require_permission('hr.manage');

    IF p_date IS NULL OR v_name IS NULL THEN
        RAISE EXCEPTION 'Indica la fecha y el nombre del festivo' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.hr_holidays (holiday_date, name, created_by)
    VALUES (p_date, v_name, auth.uid())
    ON CONFLICT (holiday_date) DO UPDATE SET name = EXCLUDED.name;

    PERFORM public.hr_log(NULL, 'holiday', p_date::TEXT, 'save', ARRAY['holiday']);
END;
$function$;


CREATE OR REPLACE FUNCTION public.hr_delete_holiday(p_date DATE)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
    PERFORM public.hr_require_permission('hr.manage');

    DELETE FROM public.hr_holidays WHERE holiday_date = p_date;

    PERFORM public.hr_log(NULL, 'holiday', p_date::TEXT, 'delete', ARRAY['holiday']);
END;
$function$;


-- Lista mínima de trabajadores para selectores (responsable, evaluador)
CREATE OR REPLACE FUNCTION public.hr_list_worker_options()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
    PERFORM public.hr_require_permission('hr.read');

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'worker_id', w.id,
            'name', public.hr_worker_name(w.id),
            'is_active', w.is_active
        ) ORDER BY public.hr_worker_name(w.id))
        FROM public.workers w
    ), '[]'::JSONB);
END;
$function$;


-- ------------------------------------------------------------
-- 5. ALMACENAMIENTO: comprobaciones para las políticas de Storage
--    (las políticas se evalúan como el usuario; las tablas hr_* no
--    son legibles directamente, de ahí estas funciones).
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.hr_can_read_document_path(p_name TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.hr_documents d
        WHERE d.storage_path = p_name
          AND (
              public.current_worker_has_permission('hr.documents.read')
              OR (d.visible_to_employee AND d.worker_id = public.hr_current_worker_id())
          )
    );
$function$;

CREATE OR REPLACE FUNCTION public.hr_can_upload_document_path(p_name TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_me UUID := public.hr_current_worker_id();
    v_folder TEXT;
BEGIN
    IF v_me IS NULL OR p_name IS NULL THEN
        RETURN FALSE;
    END IF;

    IF p_name !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png)$' THEN
        RETURN FALSE;
    END IF;

    IF EXISTS (SELECT 1 FROM public.hr_documents d WHERE d.storage_path = p_name) THEN
        RETURN FALSE;
    END IF;

    v_folder := LOWER(split_part(p_name, '/', 1));

    IF v_folder = v_me::TEXT THEN
        RETURN TRUE;
    END IF;

    RETURN public.current_worker_has_permission('hr.documents.manage')
       AND EXISTS (SELECT 1 FROM public.workers w WHERE w.id::TEXT = v_folder);
END;
$function$;

-- Borrado de objetos: solo archivos ya no registrados (retirados por
-- RRHH con hr_delete_document) o subidas propias huérfanas.
CREATE OR REPLACE FUNCTION public.hr_can_delete_document_path(p_name TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT p_name IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.hr_documents d WHERE d.storage_path = p_name)
       AND (
           public.current_worker_has_permission('hr.documents.manage')
           OR LOWER(split_part(p_name, '/', 1)) = public.hr_current_worker_id()::TEXT
       );
$function$;

-- Nómina propia (aprobada o pagada) en payroll-documents
CREATE OR REPLACE FUNCTION public.hr_can_read_own_payroll_document(p_name TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.payroll_documents pd
        JOIN public.payroll_records pr ON pr.id = pd.payroll_id
        WHERE pd.storage_path = p_name
          AND pr.worker_id = public.hr_current_worker_id()
          AND pr.status IN ('approved', 'paid')
    );
$function$;

DROP POLICY IF EXISTS hr_documents_storage_select ON storage.objects;
CREATE POLICY hr_documents_storage_select ON storage.objects
    FOR SELECT TO authenticated
    USING (bucket_id = 'hr-documents' AND public.hr_can_read_document_path(name));

DROP POLICY IF EXISTS hr_documents_storage_insert ON storage.objects;
CREATE POLICY hr_documents_storage_insert ON storage.objects
    FOR INSERT TO authenticated
    WITH CHECK (bucket_id = 'hr-documents' AND public.hr_can_upload_document_path(name));

DROP POLICY IF EXISTS hr_documents_storage_delete ON storage.objects;
CREATE POLICY hr_documents_storage_delete ON storage.objects
    FOR DELETE TO authenticated
    USING (bucket_id = 'hr-documents' AND public.hr_can_delete_document_path(name));

DROP POLICY IF EXISTS payroll_documents_storage_self_select ON storage.objects;
CREATE POLICY payroll_documents_storage_self_select ON storage.objects
    FOR SELECT TO authenticated
    USING (bucket_id = 'payroll-documents' AND public.hr_can_read_own_payroll_document(name));


-- ------------------------------------------------------------
-- 6. PRIVILEGIOS
-- ------------------------------------------------------------

DO $$
DECLARE
    v_fn TEXT;
BEGIN
    -- Internas: sin EXECUTE para clientes (se usan desde funciones
    -- SECURITY DEFINER, que se ejecutan como su propietario).
    FOREACH v_fn IN ARRAY ARRAY[
        'public.hr_require_worker()',
        'public.hr_require_permission(text)',
        'public.hr_guard_not_self(uuid)',
        'public.hr_require_existing_worker(uuid)',
        'public.hr_is_manager_of(uuid)',
        'public.hr_worker_name(uuid)',
        'public.hr_log(uuid, text, text, text, text[])',
        'public.hr_jtext(jsonb, text, integer)',
        'public.hr_jdate(jsonb, text)',
        'public.hr_jnum(jsonb, text)',
        'public.hr_count_working_days(date, date, boolean)',
        'public.hr_vacation_balance(uuid, integer)',
        'public.hr_access_level(uuid)'
    ]
    LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', v_fn);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', v_fn);
    END LOOP;

    -- Públicas para trabajadores autenticados (cada una comprueba
    -- identidad y permisos por dentro). Las de Storage las necesita
    -- el rol authenticated al evaluar las políticas.
    FOREACH v_fn IN ARRAY ARRAY[
        'public.hr_current_worker_id()',
        'public.hr_get_employee(uuid)',
        'public.hr_list_employees()',
        'public.hr_get_dashboard()',
        'public.hr_list_leave_requests(text, date, date)',
        'public.hr_list_time_entries(uuid, date, date, boolean)',
        'public.hr_get_my_team()',
        'public.hr_list_holidays(integer)',
        'public.hr_list_my_payroll()',
        'public.hr_update_my_personal_data(jsonb)',
        'public.hr_request_leave(text, date, date, boolean, text)',
        'public.hr_cancel_leave_request(uuid)',
        'public.hr_clock_in(text)',
        'public.hr_clock_out(integer, text)',
        'public.hr_register_document(uuid, text, text, bigint, text, text, text, boolean, uuid)',
        'public.hr_acknowledge_review(uuid, text)',
        'public.hr_review_leave_request(uuid, boolean, text)',
        'public.hr_record_leave(uuid, text, date, date, boolean, text)',
        'public.hr_save_employee_profile(uuid, jsonb)',
        'public.hr_set_employment_status(uuid, text, date, text)',
        'public.hr_save_contract(uuid, uuid, jsonb)',
        'public.hr_delete_document(uuid)',
        'public.hr_adjust_vacation(uuid, integer, numeric, text)',
        'public.hr_save_time_entry(uuid, uuid, timestamptz, timestamptz, integer, text)',
        'public.hr_save_training(uuid, uuid, jsonb)',
        'public.hr_delete_training(uuid)',
        'public.hr_save_review(uuid, uuid, jsonb)',
        'public.hr_start_lifecycle(uuid, text)',
        'public.hr_save_lifecycle_task(uuid, uuid, text, text, date)',
        'public.hr_set_lifecycle_task_done(uuid, boolean)',
        'public.hr_delete_lifecycle_task(uuid)',
        'public.hr_add_event(uuid, text, date, text, text, boolean)',
        'public.hr_save_holiday(date, text)',
        'public.hr_delete_holiday(date)',
        'public.hr_list_worker_options()',
        'public.hr_can_read_document_path(text)',
        'public.hr_can_upload_document_path(text)',
        'public.hr_can_delete_document_path(text)',
        'public.hr_can_read_own_payroll_document(text)'
    ]
    LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', v_fn);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', v_fn);
    END LOOP;
END $$;

COMMIT;
