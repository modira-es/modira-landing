-- ============================================================
-- 198 — RRHH: capacidades de autoservicio sobre la propia ficha
--
-- En hr_get_employee (197) edit_personal y upload_own_documents
-- dependían del nivel de acceso "self". Dirección (que tiene hr.read)
-- recibe el nivel "hr" también sobre su propia ficha, así que en «Mi
-- espacio» no podía editar sus datos personales ni subir justificantes,
-- aunque hr_update_my_personal_data y hr_register_document sí lo
-- permiten. Ahora ambas capacidades dependen de que la ficha sea la
-- propia, sea cual sea el nivel. Nada más cambia.
-- ============================================================

BEGIN;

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
            'edit_personal', v_target = v_me,
            'manage', v_is_hr AND v_not_self_or_direction AND public.current_worker_has_permission('hr.manage'),
            'view_salary', v_salary_visible,
            'edit_salary', v_is_hr AND v_not_self_or_direction AND public.current_worker_has_permission('system.salaries.update'),
            'view_documents', v_is_self OR (v_is_hr AND public.current_worker_has_permission('hr.documents.read')),
            'manage_documents', v_is_hr AND v_not_self_or_direction AND public.current_worker_has_permission('hr.documents.manage'),
            'upload_own_documents', v_target = v_me,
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

REVOKE ALL ON FUNCTION public.hr_get_employee(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hr_get_employee(uuid) TO authenticated, service_role;

COMMIT;
