-- ============================================================
-- 196 — Recursos Humanos: roles, permisos, tablas y almacenamiento
--
-- Contexto (análisis previo del esquema)
--   - Trabajadores: public.workers (auth_user_id → profiles). RBAC:
--     worker_roles / worker_permissions / worker_role_permissions /
--     worker_role_assignments; comprobación en BD con
--     current_worker_has_permission() y current_user_is_worker().
--   - Nóminas: módulo existente (payroll_templates, payroll_records,
--     payroll_documents, bucket payroll-documents; permisos payroll.*).
--     NO se duplica: RRHH obtiene payroll.read/create/update y cada
--     trabajador ve sus propias nóminas aprobadas/pagadas (197).
--   - Permisos system.salaries.read/update ya existían sin uso: se
--     reutilizan como llave de los datos salariales de los contratos.
--
-- Qué añade
--   1. Rol de sistema `human_resources` (Recursos Humanos) y rol
--      `employee` (Empleado: sin acceso al CRM, solo su espacio
--      personal). Dirección recibe todos los permisos nuevos.
--   2. Permisos hr.*.
--   3. Tablas hr_* (ficha laboral, contratos, documentos, ausencias,
--      ajustes de vacaciones, festivos, registro horario, formación,
--      evaluaciones, incorporación/baja, eventos) y hr_audit_log
--      (trazabilidad sin copiar datos personales).
--   4. Bucket privado hr-documents y sus políticas.
--
-- Seguridad
--   Las tablas hr_* tienen RLS activado y NINGUNA política para
--   authenticated/anon: todo acceso pasa por las funciones SECURITY
--   DEFINER de la migración 197, que comprueban permiso, relación de
--   responsable directo o identidad propia. Nada de RRHH es visible
--   para cuentas de cliente (todas exigen trabajador activo).
-- ============================================================

BEGIN;

-- ------------------------------------------------------------
-- 1. PERMISOS
-- ------------------------------------------------------------

INSERT INTO public.worker_permissions (code, resource, action, description)
SELECT v.code, v.resource, v.action, v.description
FROM (VALUES
    ('hr.read',             'hr',           'read',     'Consultar las fichas laborales de la plantilla'),
    ('hr.manage',           'hr',           'manage',   'Gestionar fichas, contratos, incorporaciones, bajas y calendario laboral'),
    ('hr.documents.read',   'hr.documents', 'read',     'Ver la documentación laboral de la plantilla'),
    ('hr.documents.manage', 'hr.documents', 'manage',   'Subir y retirar documentación laboral'),
    ('hr.leave.approve',    'hr.leave',     'approve',  'Aprobar o rechazar vacaciones y ausencias de toda la plantilla'),
    ('hr.time.read',        'hr.time',      'read',     'Consultar el registro horario de la plantilla'),
    ('hr.time.manage',      'hr.time',      'manage',   'Corregir registros horarios (con motivo obligatorio)'),
    ('hr.training.manage',  'hr.training',  'manage',   'Gestionar formación y certificaciones'),
    ('hr.reviews.manage',   'hr.reviews',   'manage',   'Gestionar evaluaciones de desempeño')
) AS v(code, resource, action, description)
WHERE NOT EXISTS (
    SELECT 1 FROM public.worker_permissions p WHERE p.code = v.code
);


-- ------------------------------------------------------------
-- 2. ROLES
-- ------------------------------------------------------------

INSERT INTO public.worker_roles (code, name, description, is_system_role, is_active)
SELECT v.code, v.name, v.description, TRUE, TRUE
FROM (VALUES
    ('human_resources',
     'Recursos Humanos',
     'Gestión del personal: fichas, contratos, salarios, nóminas, vacaciones y ausencias, control horario, formación, evaluaciones, incorporaciones y bajas. Sin acceso a clientes, proyectos ni facturación.'),
    ('employee',
     'Empleado',
     'Solo espacio personal: sus datos laborales, documentos, vacaciones, ausencias, jornada, nóminas y formación. Sin acceso al CRM.')
) AS v(code, name, description)
WHERE NOT EXISTS (
    SELECT 1 FROM public.worker_roles r WHERE r.code = v.code
);

-- Recursos Humanos: todo hr.*, salarios, nóminas (sin borrado) y las
-- tareas internas básicas que comparten todos los roles operativos.
INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM public.worker_roles r
JOIN public.worker_permissions p
    ON p.code IN (
        'hr.read', 'hr.manage',
        'hr.documents.read', 'hr.documents.manage',
        'hr.leave.approve',
        'hr.time.read', 'hr.time.manage',
        'hr.training.manage', 'hr.reviews.manage',
        'system.salaries.read', 'system.salaries.update',
        'payroll.read', 'payroll.create', 'payroll.update',
        'internal_tasks.read', 'internal_tasks.create', 'internal_tasks.update',
        'task_workers.read'
    )
WHERE r.code = 'human_resources'
  AND NOT EXISTS (
      SELECT 1 FROM public.worker_role_permissions rp
      WHERE rp.role_id = r.id AND rp.permission_id = p.id
  );

-- Dirección conserva el acceso completo: recibe los permisos nuevos.
INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM public.worker_roles r
JOIN public.worker_permissions p
    ON p.code LIKE 'hr.%'
WHERE r.code = 'direction'
  AND NOT EXISTS (
      SELECT 1 FROM public.worker_role_permissions rp
      WHERE rp.role_id = r.id AND rp.permission_id = p.id
  );

-- El rol `employee` no recibe ningún permiso: su acceso al espacio
-- personal se basa en la identidad (trabajador activo), no en RBAC.


-- ------------------------------------------------------------
-- 3. TABLAS
-- ------------------------------------------------------------

-- 3.1 Ficha laboral (1:1 con workers)
CREATE TABLE IF NOT EXISTS public.hr_employee_profiles (
    worker_id UUID PRIMARY KEY
        REFERENCES public.workers(id) ON DELETE RESTRICT,

    -- Datos personales
    legal_name TEXT,
    national_id TEXT,
    social_security_number TEXT,
    birth_date DATE,
    personal_email TEXT,
    phone TEXT,
    address TEXT,
    postal_code TEXT,
    city TEXT,
    province TEXT,
    country TEXT NOT NULL DEFAULT 'ES',
    iban TEXT,
    emergency_contact_name TEXT,
    emergency_contact_phone TEXT,
    emergency_contact_relation TEXT,

    -- Datos laborales
    employee_code TEXT UNIQUE,
    job_title TEXT,
    department TEXT,
    manager_worker_id UUID
        REFERENCES public.workers(id) ON DELETE SET NULL,
    employment_status TEXT NOT NULL DEFAULT 'active'
        CHECK (employment_status IN ('onboarding', 'active', 'on_leave', 'offboarding', 'terminated')),
    hire_date DATE,
    termination_date DATE,
    termination_reason TEXT,
    work_location TEXT,
    work_mode TEXT
        CHECK (work_mode IS NULL OR work_mode IN ('onsite', 'remote', 'hybrid')),
    weekly_hours NUMERIC(5,2) NOT NULL DEFAULT 40
        CHECK (weekly_hours > 0 AND weekly_hours <= 60),
    annual_vacation_days NUMERIC(5,1) NOT NULL DEFAULT 22
        CHECK (annual_vacation_days >= 0 AND annual_vacation_days <= 60),

    -- Notas internas de RRHH (nunca visibles para el trabajador)
    hr_notes TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,

    CONSTRAINT hr_employee_profiles_manager_not_self
        CHECK (manager_worker_id IS NULL OR manager_worker_id <> worker_id),
    CONSTRAINT hr_employee_profiles_dates
        CHECK (termination_date IS NULL OR hire_date IS NULL OR termination_date >= hire_date)
);

CREATE INDEX IF NOT EXISTS idx_hr_employee_profiles_manager
    ON public.hr_employee_profiles (manager_worker_id);


-- 3.2 Contratos y condiciones
CREATE TABLE IF NOT EXISTS public.hr_contracts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    worker_id UUID NOT NULL
        REFERENCES public.workers(id) ON DELETE RESTRICT,
    contract_type TEXT NOT NULL
        CHECK (contract_type IN ('indefinido', 'temporal', 'practicas', 'formacion', 'fijo_discontinuo', 'autonomo', 'otro')),
    start_date DATE NOT NULL,
    end_date DATE,
    trial_period_end DATE,
    weekly_hours NUMERIC(5,2)
        CHECK (weekly_hours IS NULL OR (weekly_hours > 0 AND weekly_hours <= 60)),
    working_schedule TEXT,
    professional_category TEXT,
    collective_agreement TEXT,
    gross_annual_salary NUMERIC(12,2)
        CHECK (gross_annual_salary IS NULL OR gross_annual_salary >= 0),
    salary_payments SMALLINT
        CHECK (salary_payments IS NULL OR salary_payments IN (12, 14, 15, 16)),
    status TEXT NOT NULL DEFAULT 'active'
        CHECK (status IN ('draft', 'active', 'ended', 'cancelled')),
    notes TEXT,
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT hr_contracts_dates CHECK (end_date IS NULL OR end_date >= start_date)
);

CREATE INDEX IF NOT EXISTS idx_hr_contracts_worker
    ON public.hr_contracts (worker_id, start_date DESC);


-- 3.3 Documentación laboral (bucket hr-documents)
CREATE TABLE IF NOT EXISTS public.hr_documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    worker_id UUID NOT NULL
        REFERENCES public.workers(id) ON DELETE RESTRICT,
    category TEXT NOT NULL
        CHECK (category IN ('contract', 'identity', 'certificate', 'medical', 'justification', 'training', 'review', 'payroll_other', 'other')),
    title TEXT NOT NULL CHECK (length(btrim(title)) BETWEEN 1 AND 200),
    file_name TEXT NOT NULL CHECK (length(btrim(file_name)) BETWEEN 1 AND 255),
    storage_path TEXT NOT NULL UNIQUE,
    mime_type TEXT NOT NULL
        CHECK (mime_type IN ('application/pdf', 'image/jpeg', 'image/png')),
    file_size BIGINT NOT NULL CHECK (file_size BETWEEN 1 AND 10485760),
    visible_to_employee BOOLEAN NOT NULL DEFAULT TRUE,
    uploaded_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    uploaded_by_employee BOOLEAN NOT NULL DEFAULT FALSE,
    leave_request_id UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT hr_documents_path_format CHECK (
        storage_path ~* ('^' || worker_id::TEXT || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png)$')
    )
);

CREATE INDEX IF NOT EXISTS idx_hr_documents_worker
    ON public.hr_documents (worker_id, created_at DESC);


-- 3.4 Calendario laboral (festivos de empresa)
CREATE TABLE IF NOT EXISTS public.hr_holidays (
    holiday_date DATE PRIMARY KEY,
    name TEXT NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 120),
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);


-- 3.5 Vacaciones, permisos y ausencias
CREATE TABLE IF NOT EXISTS public.hr_leave_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    worker_id UUID NOT NULL
        REFERENCES public.workers(id) ON DELETE RESTRICT,
    leave_type TEXT NOT NULL
        CHECK (leave_type IN ('vacation', 'personal', 'sick', 'medical_appointment', 'parental', 'marriage', 'bereavement', 'unpaid', 'training', 'other')),
    start_date DATE NOT NULL,
    end_date DATE NOT NULL,
    half_day BOOLEAN NOT NULL DEFAULT FALSE,
    working_days NUMERIC(5,1) NOT NULL DEFAULT 0 CHECK (working_days >= 0),
    reason TEXT,
    status TEXT NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'approved', 'rejected', 'cancelled')),
    reviewed_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    reviewed_at TIMESTAMPTZ,
    review_comment TEXT,
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT hr_leave_requests_dates CHECK (end_date >= start_date),
    CONSTRAINT hr_leave_requests_half_day CHECK (NOT half_day OR start_date = end_date),
    CONSTRAINT hr_leave_requests_span CHECK (end_date - start_date <= 366)
);

CREATE INDEX IF NOT EXISTS idx_hr_leave_requests_worker
    ON public.hr_leave_requests (worker_id, start_date DESC);
CREATE INDEX IF NOT EXISTS idx_hr_leave_requests_status
    ON public.hr_leave_requests (status, start_date);

ALTER TABLE public.hr_documents
    DROP CONSTRAINT IF EXISTS hr_documents_leave_request_fkey;
ALTER TABLE public.hr_documents
    ADD CONSTRAINT hr_documents_leave_request_fkey
    FOREIGN KEY (leave_request_id) REFERENCES public.hr_leave_requests(id) ON DELETE SET NULL;


-- 3.6 Ajustes del saldo de vacaciones (arrastre, días extra…)
CREATE TABLE IF NOT EXISTS public.hr_vacation_adjustments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    worker_id UUID NOT NULL
        REFERENCES public.workers(id) ON DELETE RESTRICT,
    year SMALLINT NOT NULL CHECK (year BETWEEN 2000 AND 2200),
    days NUMERIC(5,1) NOT NULL CHECK (days <> 0 AND days BETWEEN -60 AND 60),
    reason TEXT NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 500),
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_hr_vacation_adjustments_worker
    ON public.hr_vacation_adjustments (worker_id, year);


-- 3.7 Registro de jornada (control horario)
CREATE TABLE IF NOT EXISTS public.hr_time_entries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    worker_id UUID NOT NULL
        REFERENCES public.workers(id) ON DELETE RESTRICT,
    work_date DATE NOT NULL,
    clock_in TIMESTAMPTZ NOT NULL,
    clock_out TIMESTAMPTZ,
    break_minutes INTEGER NOT NULL DEFAULT 0 CHECK (break_minutes BETWEEN 0 AND 720),
    source TEXT NOT NULL DEFAULT 'self' CHECK (source IN ('self', 'hr')),
    notes TEXT,
    -- Trazabilidad de correcciones (se conserva el fichaje original)
    original_clock_in TIMESTAMPTZ,
    original_clock_out TIMESTAMPTZ,
    is_corrected BOOLEAN NOT NULL DEFAULT FALSE,
    correction_reason TEXT,
    corrected_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    corrected_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT hr_time_entries_order CHECK (clock_out IS NULL OR clock_out > clock_in),
    CONSTRAINT hr_time_entries_max CHECK (clock_out IS NULL OR clock_out - clock_in <= INTERVAL '24 hours')
);

-- Una sola jornada abierta por trabajador.
CREATE UNIQUE INDEX IF NOT EXISTS uq_hr_time_entries_open
    ON public.hr_time_entries (worker_id) WHERE clock_out IS NULL;
CREATE INDEX IF NOT EXISTS idx_hr_time_entries_worker_date
    ON public.hr_time_entries (worker_id, work_date DESC);


-- 3.8 Formación y certificaciones
CREATE TABLE IF NOT EXISTS public.hr_trainings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    worker_id UUID NOT NULL
        REFERENCES public.workers(id) ON DELETE RESTRICT,
    kind TEXT NOT NULL DEFAULT 'training' CHECK (kind IN ('training', 'certification')),
    title TEXT NOT NULL CHECK (length(btrim(title)) BETWEEN 2 AND 200),
    provider TEXT,
    start_date DATE,
    end_date DATE,
    hours NUMERIC(6,1) CHECK (hours IS NULL OR hours >= 0),
    status TEXT NOT NULL DEFAULT 'planned'
        CHECK (status IN ('planned', 'in_progress', 'completed', 'cancelled')),
    expires_on DATE,
    notes TEXT,
    document_id UUID REFERENCES public.hr_documents(id) ON DELETE SET NULL,
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT hr_trainings_dates CHECK (end_date IS NULL OR start_date IS NULL OR end_date >= start_date)
);

CREATE INDEX IF NOT EXISTS idx_hr_trainings_worker
    ON public.hr_trainings (worker_id, start_date DESC);


-- 3.9 Evaluaciones de desempeño
CREATE TABLE IF NOT EXISTS public.hr_performance_reviews (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    worker_id UUID NOT NULL
        REFERENCES public.workers(id) ON DELETE RESTRICT,
    reviewer_worker_id UUID
        REFERENCES public.workers(id) ON DELETE SET NULL,
    period_label TEXT NOT NULL CHECK (length(btrim(period_label)) BETWEEN 2 AND 80),
    review_date DATE NOT NULL DEFAULT CURRENT_DATE,
    overall_rating SMALLINT CHECK (overall_rating IS NULL OR overall_rating BETWEEN 1 AND 5),
    strengths TEXT,
    improvements TEXT,
    goals TEXT,
    status TEXT NOT NULL DEFAULT 'draft'
        CHECK (status IN ('draft', 'shared', 'acknowledged')),
    employee_comment TEXT,
    shared_at TIMESTAMPTZ,
    acknowledged_at TIMESTAMPTZ,
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT hr_reviews_not_self CHECK (reviewer_worker_id IS NULL OR reviewer_worker_id <> worker_id)
);

CREATE INDEX IF NOT EXISTS idx_hr_reviews_worker
    ON public.hr_performance_reviews (worker_id, review_date DESC);


-- 3.10 Incorporación y baja: lista de tareas
CREATE TABLE IF NOT EXISTS public.hr_lifecycle_tasks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    worker_id UUID NOT NULL
        REFERENCES public.workers(id) ON DELETE RESTRICT,
    process TEXT NOT NULL CHECK (process IN ('onboarding', 'offboarding')),
    title TEXT NOT NULL CHECK (length(btrim(title)) BETWEEN 2 AND 200),
    due_date DATE,
    position INTEGER NOT NULL DEFAULT 0,
    is_done BOOLEAN NOT NULL DEFAULT FALSE,
    done_at TIMESTAMPTZ,
    done_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_hr_lifecycle_tasks_worker
    ON public.hr_lifecycle_tasks (worker_id, process, position);


-- 3.11 Historial laboral (eventos)
CREATE TABLE IF NOT EXISTS public.hr_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    worker_id UUID NOT NULL
        REFERENCES public.workers(id) ON DELETE RESTRICT,
    event_type TEXT NOT NULL
        CHECK (event_type IN ('hire', 'termination', 'status_change', 'promotion', 'department_change', 'contract', 'salary_change', 'note')),
    effective_date DATE NOT NULL DEFAULT CURRENT_DATE,
    title TEXT NOT NULL CHECK (length(btrim(title)) BETWEEN 2 AND 200),
    description TEXT,
    visible_to_employee BOOLEAN NOT NULL DEFAULT FALSE,
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_hr_events_worker
    ON public.hr_events (worker_id, effective_date DESC);


-- 3.12 Trazabilidad de RRHH (sin valores: solo qué campos cambiaron)
CREATE TABLE IF NOT EXISTS public.hr_audit_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    worker_id UUID REFERENCES public.workers(id) ON DELETE SET NULL,
    entity TEXT NOT NULL,
    entity_id TEXT,
    action TEXT NOT NULL,
    changed_fields TEXT[] NOT NULL DEFAULT '{}'::TEXT[],
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX IF NOT EXISTS idx_hr_audit_log_worker
    ON public.hr_audit_log (worker_id, created_at DESC);


-- ------------------------------------------------------------
-- 4. RLS: solo acceso mediante funciones (migración 197)
-- ------------------------------------------------------------

DO $$
DECLARE
    v_table TEXT;
BEGIN
    FOREACH v_table IN ARRAY ARRAY[
        'hr_employee_profiles', 'hr_contracts', 'hr_documents', 'hr_holidays',
        'hr_leave_requests', 'hr_vacation_adjustments', 'hr_time_entries',
        'hr_trainings', 'hr_performance_reviews', 'hr_lifecycle_tasks',
        'hr_events', 'hr_audit_log'
    ]
    LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_table);
        EXECUTE format('REVOKE ALL ON TABLE public.%I FROM PUBLIC, anon, authenticated', v_table);
        EXECUTE format('GRANT ALL ON TABLE public.%I TO service_role', v_table);
    END LOOP;
END $$;

-- updated_at automático (función existente)
DROP TRIGGER IF EXISTS hr_employee_profiles_updated_at ON public.hr_employee_profiles;
CREATE TRIGGER hr_employee_profiles_updated_at
    BEFORE UPDATE ON public.hr_employee_profiles
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

DROP TRIGGER IF EXISTS hr_contracts_updated_at ON public.hr_contracts;
CREATE TRIGGER hr_contracts_updated_at
    BEFORE UPDATE ON public.hr_contracts
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

DROP TRIGGER IF EXISTS hr_leave_requests_updated_at ON public.hr_leave_requests;
CREATE TRIGGER hr_leave_requests_updated_at
    BEFORE UPDATE ON public.hr_leave_requests
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

DROP TRIGGER IF EXISTS hr_time_entries_updated_at ON public.hr_time_entries;
CREATE TRIGGER hr_time_entries_updated_at
    BEFORE UPDATE ON public.hr_time_entries
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

DROP TRIGGER IF EXISTS hr_trainings_updated_at ON public.hr_trainings;
CREATE TRIGGER hr_trainings_updated_at
    BEFORE UPDATE ON public.hr_trainings
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

DROP TRIGGER IF EXISTS hr_performance_reviews_updated_at ON public.hr_performance_reviews;
CREATE TRIGGER hr_performance_reviews_updated_at
    BEFORE UPDATE ON public.hr_performance_reviews
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();


-- ------------------------------------------------------------
-- 5. BUCKET PRIVADO hr-documents
-- ------------------------------------------------------------

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
    'hr-documents',
    'hr-documents',
    FALSE,
    10485760,
    ARRAY['application/pdf', 'image/jpeg', 'image/png']
)
ON CONFLICT (id) DO UPDATE SET
    public = FALSE,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

COMMIT;
