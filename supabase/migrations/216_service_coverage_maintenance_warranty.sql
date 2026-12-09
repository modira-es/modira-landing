-- =====================================================================
-- 216 · Mantenimientos y garantías: coberturas, tareas y tiempo
-- =====================================================================
-- Capa operativa sobre lo que ya existe:
--   * maintenance_contracts sigue siendo el contrato comercial (Stripe).
--     Cada contrato tiene una cobertura de tipo maintenance que se crea y
--     actualiza sola (trigger) con sus fechas, estado y proyecto.
--   * Las garantías son coberturas de tipo warranty, independientes del
--     mantenimiento contratado, que registra un trabajador (sin datos
--     inventados: no se crea ninguna garantía automáticamente).
--   * Las tareas de mantenimiento/garantía SON tareas de proyecto
--     (project_tasks) con el vínculo a la cobertura: mismo flujo de
--     asignación, revisión y visibilidad que el módulo existente.
--   * work_time_entries registra el tiempo dedicado por trabajador.
--     hr_time_entries (fichaje de jornada) no se toca.
--   * La bolsa de horas es un modelo más entre varios (allowance_model):
--     none · hours_per_period · hours_pool · interventions_per_period ·
--     unlimited · custom.
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- 1. Coberturas
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.service_coverages (
    id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    coverage_type           text NOT NULL CHECK (coverage_type IN ('maintenance', 'warranty')),
    origin                  text NOT NULL DEFAULT 'manual' CHECK (origin IN ('maintenance_contract', 'manual')),
    company_id              uuid NOT NULL REFERENCES public.companies(id) ON DELETE RESTRICT,
    project_id              uuid REFERENCES public.projects(id) ON DELETE SET NULL,
    maintenance_contract_id uuid UNIQUE REFERENCES public.maintenance_contracts(id) ON DELETE SET NULL,
    source_quotation_id     uuid REFERENCES public.quotations(id) ON DELETE SET NULL,
    title                   text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 1 AND 200),
    conditions              text CHECK (conditions IS NULL OR char_length(conditions) <= 10000),
    exclusions              text CHECK (exclusions IS NULL OR char_length(exclusions) <= 5000),
    starts_on               date NOT NULL,
    ends_on                 date,
    status                  text NOT NULL DEFAULT 'active'
                            CHECK (status IN ('scheduled', 'active', 'paused', 'expired', 'cancelled', 'completed')),
    responsible_worker_id   uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    allowance_model         text NOT NULL DEFAULT 'none'
                            CHECK (allowance_model IN ('none', 'hours_per_period', 'hours_pool', 'interventions_per_period', 'unlimited', 'custom')),
    allowance_period        text NOT NULL DEFAULT 'monthly'
                            CHECK (allowance_period IN ('monthly', 'quarterly', 'semiannual', 'yearly', 'coverage_term')),
    allowance_hours         numeric(8,2) CHECK (allowance_hours IS NULL OR allowance_hours >= 0),
    allowance_interventions integer CHECK (allowance_interventions IS NULL OR allowance_interventions >= 0),
    allowance_notes         text CHECK (allowance_notes IS NULL OR char_length(allowance_notes) <= 2000),
    rollover_unused         boolean NOT NULL DEFAULT false,
    response_time           text CHECK (response_time IS NULL OR char_length(response_time) <= 200),
    support_hours           text CHECK (support_hours IS NULL OR char_length(support_hours) <= 200),
    sla                     text CHECK (sla IS NULL OR char_length(sla) <= 500),
    terms_snapshot          jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (pg_column_size(terms_snapshot) <= 65536),
    status_reason           text CHECK (status_reason IS NULL OR char_length(status_reason) <= 1000),
    created_by              uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    updated_by              uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    created_at              timestamptz NOT NULL DEFAULT now(),
    updated_at              timestamptz NOT NULL DEFAULT now(),
    CHECK (ends_on IS NULL OR ends_on >= starts_on),
    CHECK (coverage_type <> 'warranty' OR ends_on IS NOT NULL),
    CHECK (origin <> 'maintenance_contract' OR coverage_type = 'maintenance'),
    CHECK (allowance_model NOT IN ('hours_per_period', 'hours_pool') OR allowance_hours IS NOT NULL),
    CHECK (allowance_model <> 'interventions_per_period' OR allowance_interventions IS NOT NULL),
    CHECK (allowance_model <> 'hours_pool' OR allowance_period = 'coverage_term'),
    CHECK (allowance_period <> 'coverage_term' OR ends_on IS NOT NULL OR allowance_model IN ('none', 'unlimited', 'custom'))
);
COMMENT ON TABLE public.service_coverages IS
  'Cobertura operativa de servicios y automatizaciones de un cliente: mantenimiento (derivado de maintenance_contracts o manual) o garantía. Define vigencia, condiciones, responsables y el modelo de consumo (horas, intervenciones u otros).';
COMMENT ON COLUMN public.service_coverages.allowance_model IS
  'none = sin límite pactado de consumo · hours_per_period = horas incluidas por periodo · hours_pool = bolsa de horas para toda la vigencia · interventions_per_period = número de intervenciones · unlimited = sin límite · custom = condiciones descritas en allowance_notes.';

CREATE INDEX IF NOT EXISTS service_coverages_company_idx ON public.service_coverages (company_id);
CREATE INDEX IF NOT EXISTS service_coverages_project_idx ON public.service_coverages (project_id) WHERE project_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS service_coverages_status_idx ON public.service_coverages (coverage_type, status, ends_on);
CREATE INDEX IF NOT EXISTS service_coverages_responsible_idx ON public.service_coverages (responsible_worker_id) WHERE responsible_worker_id IS NOT NULL;

-- ---------------------------------------------------------------------
-- 2. Elementos cubiertos
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.service_coverage_items (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    coverage_id   uuid NOT NULL REFERENCES public.service_coverages(id) ON DELETE CASCADE,
    item_type     text NOT NULL CHECK (item_type IN ('automation', 'project', 'service', 'other')),
    automation_id uuid REFERENCES public.automations(id) ON DELETE CASCADE,
    project_id    uuid REFERENCES public.projects(id) ON DELETE CASCADE,
    label         text CHECK (label IS NULL OR char_length(btrim(label)) BETWEEN 1 AND 200),
    notes         text CHECK (notes IS NULL OR char_length(notes) <= 2000),
    covered_from  date,
    covered_until date,
    origin        text NOT NULL DEFAULT 'manual' CHECK (origin IN ('manual', 'maintenance_contract')),
    created_by    uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),
    CHECK (item_type <> 'automation' OR automation_id IS NOT NULL),
    CHECK (item_type <> 'project' OR project_id IS NOT NULL),
    CHECK (item_type NOT IN ('service', 'other') OR label IS NOT NULL),
    CHECK (covered_until IS NULL OR covered_from IS NULL OR covered_until >= covered_from)
);
CREATE UNIQUE INDEX IF NOT EXISTS service_coverage_items_automation_uidx ON public.service_coverage_items (coverage_id, automation_id) WHERE automation_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS service_coverage_items_project_uidx ON public.service_coverage_items (coverage_id, project_id) WHERE item_type = 'project';
CREATE INDEX IF NOT EXISTS service_coverage_items_automation_idx ON public.service_coverage_items (automation_id) WHERE automation_id IS NOT NULL;

-- ---------------------------------------------------------------------
-- 3. Trabajadores de la cobertura
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.service_coverage_workers (
    coverage_id uuid NOT NULL REFERENCES public.service_coverages(id) ON DELETE CASCADE,
    worker_id   uuid NOT NULL REFERENCES public.workers(id) ON DELETE CASCADE,
    role        text NOT NULL DEFAULT 'technician' CHECK (role IN ('technician', 'backup', 'account_manager')),
    assigned_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    assigned_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (coverage_id, worker_id)
);
CREATE INDEX IF NOT EXISTS service_coverage_workers_worker_idx ON public.service_coverage_workers (worker_id);

-- ---------------------------------------------------------------------
-- 4. Periodos (consumo y evolución)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.service_coverage_periods (
    id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    coverage_id             uuid NOT NULL REFERENCES public.service_coverages(id) ON DELETE CASCADE,
    period_start            date NOT NULL,
    period_end              date NOT NULL,
    allowance_model         text NOT NULL,
    allowance_hours         numeric(8,2),
    allowance_interventions integer,
    carried_over_hours      numeric(8,2) NOT NULL DEFAULT 0 CHECK (carried_over_hours >= 0),
    notes                   text CHECK (notes IS NULL OR char_length(notes) <= 2000),
    created_at              timestamptz NOT NULL DEFAULT now(),
    UNIQUE (coverage_id, period_start),
    CHECK (period_end >= period_start)
);
COMMENT ON TABLE public.service_coverage_periods IS
  'Periodos de una cobertura con la foto de lo contratado en ese periodo (horas/intervenciones). El consumo se calcula a partir de work_time_entries y de las tareas completadas en el rango.';

-- ---------------------------------------------------------------------
-- 5. Tareas: project_tasks ampliado
-- ---------------------------------------------------------------------
ALTER TABLE public.project_tasks
    ADD COLUMN IF NOT EXISTS service_coverage_id uuid REFERENCES public.service_coverages(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS automation_id uuid REFERENCES public.automations(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS automation_incident_id uuid REFERENCES public.automation_incidents(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS intervention_type text,
    ADD COLUMN IF NOT EXISTS intervention_result text,
    ADD COLUMN IF NOT EXISTS performed_on date;

ALTER TABLE public.project_tasks
    ADD CONSTRAINT project_tasks_intervention_type_check CHECK (intervention_type IS NULL OR intervention_type IN
        ('preventive', 'corrective', 'evolutive', 'monitoring', 'review', 'incident', 'support', 'other')),
    ADD CONSTRAINT project_tasks_intervention_result_length CHECK (intervention_result IS NULL OR char_length(intervention_result) <= 5000);

CREATE INDEX IF NOT EXISTS project_tasks_coverage_idx ON public.project_tasks (service_coverage_id) WHERE service_coverage_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS project_tasks_automation_idx ON public.project_tasks (automation_id) WHERE automation_id IS NOT NULL;

COMMENT ON COLUMN public.project_tasks.service_coverage_id IS 'Cobertura (mantenimiento o garantía) a la que se imputa la tarea. NULL = tarea de proyecto normal.';

CREATE OR REPLACE FUNCTION public.validate_project_task_coverage_links()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cov public.service_coverages;
    v_company uuid;
BEGIN
    SELECT company_id INTO v_company FROM public.projects WHERE id = NEW.project_id;
    IF NEW.service_coverage_id IS NOT NULL THEN
        SELECT * INTO v_cov FROM public.service_coverages WHERE id = NEW.service_coverage_id;
        IF v_cov.company_id IS DISTINCT FROM v_company THEN
            RAISE EXCEPTION 'La cobertura no pertenece al cliente del proyecto de la tarea';
        END IF;
    END IF;
    IF NEW.automation_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.automations a WHERE a.id = NEW.automation_id AND a.company_id = v_company) THEN
        RAISE EXCEPTION 'La automatización no pertenece al cliente del proyecto de la tarea';
    END IF;
    IF NEW.automation_incident_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.automation_incidents i WHERE i.id = NEW.automation_incident_id AND i.company_id = v_company) THEN
        RAISE EXCEPTION 'La incidencia no pertenece al cliente del proyecto de la tarea';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS project_tasks_validate_coverage_links ON public.project_tasks;
CREATE TRIGGER project_tasks_validate_coverage_links
    BEFORE INSERT OR UPDATE OF project_id, service_coverage_id, automation_id, automation_incident_id ON public.project_tasks
    FOR EACH ROW
    WHEN (NEW.service_coverage_id IS NOT NULL OR NEW.automation_id IS NOT NULL OR NEW.automation_incident_id IS NOT NULL)
    EXECUTE FUNCTION public.validate_project_task_coverage_links();

-- ---------------------------------------------------------------------
-- 6. Registro de tiempo
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.work_time_entries (
    id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    worker_id               uuid NOT NULL REFERENCES public.workers(id) ON DELETE RESTRICT,
    coverage_id             uuid REFERENCES public.service_coverages(id) ON DELETE RESTRICT,
    project_task_id         uuid REFERENCES public.project_tasks(id) ON DELETE SET NULL,
    automation_id           uuid REFERENCES public.automations(id) ON DELETE SET NULL,
    automation_incident_id  uuid REFERENCES public.automation_incidents(id) ON DELETE SET NULL,
    work_date               date NOT NULL,
    minutes                 integer NOT NULL CHECK (minutes BETWEEN 1 AND 1440),
    activity_type           text NOT NULL DEFAULT 'other' CHECK (activity_type IN
                            ('preventive', 'corrective', 'evolutive', 'monitoring', 'review', 'incident', 'support', 'meeting', 'other')),
    description             text NOT NULL CHECK (char_length(btrim(description)) BETWEEN 3 AND 2000),
    counts_toward_allowance boolean NOT NULL DEFAULT true,
    created_by              uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    created_at              timestamptz NOT NULL DEFAULT now(),
    updated_at              timestamptz NOT NULL DEFAULT now(),
    voided_at               timestamptz,
    voided_by               uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    void_reason             text CHECK (void_reason IS NULL OR char_length(void_reason) <= 500),
    CHECK (coverage_id IS NOT NULL OR project_task_id IS NOT NULL),
    CHECK (voided_at IS NULL OR void_reason IS NOT NULL)
);
COMMENT ON TABLE public.work_time_entries IS
  'Tiempo dedicado por un trabajador a una cobertura y/o tarea. Las correcciones anulan (voided_at) en lugar de borrar, para conservar la trazabilidad. Independiente del fichaje de jornada (hr_time_entries).';
CREATE INDEX IF NOT EXISTS work_time_entries_coverage_idx ON public.work_time_entries (coverage_id, work_date) WHERE voided_at IS NULL;
CREATE INDEX IF NOT EXISTS work_time_entries_worker_idx ON public.work_time_entries (worker_id, work_date);
CREATE INDEX IF NOT EXISTS work_time_entries_task_idx ON public.work_time_entries (project_task_id) WHERE project_task_id IS NOT NULL;

-- ---------------------------------------------------------------------
-- 7. Historial de coberturas
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.service_coverage_events (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    coverage_id     uuid NOT NULL REFERENCES public.service_coverages(id) ON DELETE CASCADE,
    event_type      text NOT NULL CHECK (event_type ~ '^[a-z0-9_]{3,60}$'),
    title           text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 300),
    detail          text CHECK (detail IS NULL OR char_length(detail) <= 4000),
    data            jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (pg_column_size(data) <= 16384),
    actor_worker_id uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    created_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS service_coverage_events_coverage_idx ON public.service_coverage_events (coverage_id, created_at DESC);
CREATE INDEX IF NOT EXISTS service_coverage_events_dedupe_idx ON public.service_coverage_events (coverage_id, event_type);

DROP TRIGGER IF EXISTS service_coverages_updated_at ON public.service_coverages;
CREATE TRIGGER service_coverages_updated_at BEFORE UPDATE ON public.service_coverages
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();
DROP TRIGGER IF EXISTS work_time_entries_updated_at ON public.work_time_entries;
CREATE TRIGGER work_time_entries_updated_at BEFORE UPDATE ON public.work_time_entries
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

-- Elementos coherentes con el cliente de la cobertura.
CREATE OR REPLACE FUNCTION public.validate_service_coverage_item()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_company uuid;
BEGIN
    SELECT company_id INTO v_company FROM public.service_coverages WHERE id = NEW.coverage_id;
    IF NEW.automation_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.automations a WHERE a.id = NEW.automation_id AND a.scope = 'client' AND a.company_id = v_company) THEN
        RAISE EXCEPTION 'Solo se pueden cubrir automatizaciones de este mismo cliente';
    END IF;
    IF NEW.project_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.projects p WHERE p.id = NEW.project_id AND p.company_id = v_company) THEN
        RAISE EXCEPTION 'El proyecto no pertenece al cliente de la cobertura';
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS service_coverage_items_validate ON public.service_coverage_items;
CREATE TRIGGER service_coverage_items_validate BEFORE INSERT OR UPDATE ON public.service_coverage_items
    FOR EACH ROW EXECUTE FUNCTION public.validate_service_coverage_item();

CREATE OR REPLACE FUNCTION public.validate_service_coverage_project()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NEW.project_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.projects p WHERE p.id = NEW.project_id AND p.company_id = NEW.company_id) THEN
        RAISE EXCEPTION 'El proyecto no pertenece al cliente de la cobertura';
    END IF;
    IF NEW.maintenance_contract_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.maintenance_contracts mc WHERE mc.id = NEW.maintenance_contract_id AND mc.company_id = NEW.company_id) THEN
        RAISE EXCEPTION 'El contrato de mantenimiento no pertenece al cliente de la cobertura';
    END IF;
    IF NEW.source_quotation_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.quotations q WHERE q.id = NEW.source_quotation_id AND q.company_id = NEW.company_id) THEN
        RAISE EXCEPTION 'El presupuesto no pertenece al cliente de la cobertura';
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS service_coverages_validate_links ON public.service_coverages;
CREATE TRIGGER service_coverages_validate_links BEFORE INSERT OR UPDATE OF company_id, project_id, maintenance_contract_id, source_quotation_id
    ON public.service_coverages FOR EACH ROW EXECUTE FUNCTION public.validate_service_coverage_project();

-- ---------------------------------------------------------------------
-- 8. Permisos (aditivos)
-- ---------------------------------------------------------------------
INSERT INTO public.worker_permissions (code, resource, action, description) VALUES
  ('service_coverage.read', 'service_coverage', 'read', 'Consultar mantenimientos y garantías: coberturas, elementos cubiertos, tareas, tiempos e incidencias.'),
  ('service_coverage.manage', 'service_coverage', 'manage', 'Crear garantías y coberturas manuales, editar condiciones, elementos cubiertos y trabajadores asignados.'),
  ('service_coverage.time.log', 'service_coverage', 'time.log', 'Registrar el tiempo propio dedicado a mantenimientos y garantías.'),
  ('service_coverage.time.manage', 'service_coverage', 'time.manage', 'Corregir o anular registros de tiempo de cualquier trabajador.')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM (VALUES
    ('direction', 'service_coverage.read'), ('direction', 'service_coverage.manage'),
    ('direction', 'service_coverage.time.log'), ('direction', 'service_coverage.time.manage'),
    ('commercial', 'service_coverage.read'), ('commercial', 'service_coverage.manage'),
    ('developer', 'service_coverage.read'), ('developer', 'service_coverage.time.log'),
    ('support', 'service_coverage.read'), ('support', 'service_coverage.time.log'),
    ('accounting', 'service_coverage.read')
) g(role_code, perm_code)
JOIN public.worker_roles r ON r.code = g.role_code
JOIN public.worker_permissions p ON p.code = g.perm_code
ON CONFLICT DO NOTHING;

-- ---------------------------------------------------------------------
-- 9. RLS
-- ---------------------------------------------------------------------
ALTER TABLE public.service_coverages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.service_coverage_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.service_coverage_workers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.service_coverage_periods ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.service_coverage_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_time_entries ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.service_coverages, public.service_coverage_items, public.service_coverage_workers,
    public.service_coverage_periods, public.service_coverage_events, public.work_time_entries FROM anon;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.service_coverages, public.service_coverage_items, public.service_coverage_workers,
    public.service_coverage_periods, public.service_coverage_events, public.work_time_entries FROM authenticated;
GRANT SELECT ON public.service_coverages, public.service_coverage_items, public.service_coverage_workers,
    public.service_coverage_periods, public.service_coverage_events, public.work_time_entries TO authenticated;
GRANT ALL ON public.service_coverages, public.service_coverage_items, public.service_coverage_workers,
    public.service_coverage_periods, public.service_coverage_events, public.work_time_entries TO service_role;

DO $$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['service_coverages', 'service_coverage_items', 'service_coverage_workers', 'service_coverage_periods', 'service_coverage_events'] LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_worker_select', t);
        EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (public.current_user_is_worker() AND public.current_worker_has_permission(''service_coverage.read''))', t || '_worker_select', t);
    END LOOP;
END;
$$;

DROP POLICY IF EXISTS work_time_entries_worker_select ON public.work_time_entries;
CREATE POLICY work_time_entries_worker_select ON public.work_time_entries FOR SELECT TO authenticated USING (
    public.current_user_is_worker()
    AND (public.current_worker_has_permission('service_coverage.read') OR worker_id = public.current_worker_id())
);

-- ---------------------------------------------------------------------
-- 10. Funciones internas
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.service_coverage_log_event(
    p_coverage_id uuid, p_event_type text, p_title text, p_detail text DEFAULT NULL,
    p_data jsonb DEFAULT '{}'::jsonb, p_actor uuid DEFAULT NULL
) RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    INSERT INTO public.service_coverage_events (coverage_id, event_type, title, detail, data, actor_worker_id)
    VALUES (p_coverage_id, p_event_type, left(p_title, 300), left(p_detail, 4000), COALESCE(p_data, '{}'::jsonb), p_actor);
$$;

CREATE OR REPLACE FUNCTION public.service_coverage_period_step(p_period text)
RETURNS interval
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT CASE p_period WHEN 'monthly' THEN interval '1 month' WHEN 'quarterly' THEN interval '3 months'
                         WHEN 'semiannual' THEN interval '6 months' WHEN 'yearly' THEN interval '1 year' ELSE NULL END;
$$;

-- Estado visible: combina el estado guardado con las fechas.
CREATE OR REPLACE FUNCTION public.service_coverage_lifecycle(p_status text, p_starts_on date, p_ends_on date, p_today date DEFAULT NULL)
RETURNS text
LANGUAGE sql
STABLE
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT CASE
        WHEN p_status IN ('cancelled', 'completed') THEN p_status
        WHEN p_ends_on IS NOT NULL AND p_ends_on < COALESCE(p_today, CURRENT_DATE) THEN 'expired'
        WHEN p_starts_on > COALESCE(p_today, CURRENT_DATE) THEN 'upcoming'
        WHEN p_status = 'paused' THEN 'paused'
        WHEN p_ends_on IS NOT NULL AND p_ends_on - COALESCE(p_today, CURRENT_DATE) <= 30 THEN 'expiring'
        ELSE 'active'
    END;
$$;

-- Genera los periodos que faltan hasta hoy (o hasta el fin de la cobertura).
CREATE OR REPLACE FUNCTION public.ensure_service_coverage_periods(p_coverage_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cov public.service_coverages;
    v_step interval;
    v_start date;
    v_end date;
    v_limit date;
    v_count integer := 0;
    v_prev public.service_coverage_periods;
    v_carry numeric(8,2);
    v_used_minutes bigint;
BEGIN
    SELECT * INTO v_cov FROM public.service_coverages WHERE id = p_coverage_id;
    IF NOT FOUND THEN RETURN 0; END IF;

    IF v_cov.allowance_period = 'coverage_term' THEN
        IF v_cov.ends_on IS NULL THEN RETURN 0; END IF;
        INSERT INTO public.service_coverage_periods (coverage_id, period_start, period_end, allowance_model, allowance_hours, allowance_interventions)
        VALUES (v_cov.id, v_cov.starts_on, v_cov.ends_on, v_cov.allowance_model, v_cov.allowance_hours, v_cov.allowance_interventions)
        ON CONFLICT (coverage_id, period_start) DO NOTHING;
        GET DIAGNOSTICS v_count = ROW_COUNT;
        -- Si cambiaron las fechas de la vigencia, el periodo único las sigue.
        UPDATE public.service_coverage_periods SET period_end = v_cov.ends_on
        WHERE coverage_id = v_cov.id AND period_start = v_cov.starts_on AND period_end <> v_cov.ends_on;
        RETURN v_count;
    END IF;

    v_step := public.service_coverage_period_step(v_cov.allowance_period);
    v_limit := LEAST(CURRENT_DATE, COALESCE(v_cov.ends_on, CURRENT_DATE));
    v_start := v_cov.starts_on;
    FOR i IN 1..240 LOOP
        EXIT WHEN v_start > v_limit;
        v_end := LEAST((v_start + v_step)::date - 1, COALESCE(v_cov.ends_on, (v_start + v_step)::date - 1));
        IF NOT EXISTS (SELECT 1 FROM public.service_coverage_periods WHERE coverage_id = v_cov.id AND period_start = v_start) THEN
            v_carry := 0;
            IF v_cov.rollover_unused AND v_cov.allowance_model = 'hours_per_period' THEN
                SELECT * INTO v_prev FROM public.service_coverage_periods
                WHERE coverage_id = v_cov.id AND period_start < v_start ORDER BY period_start DESC LIMIT 1;
                IF FOUND AND v_prev.allowance_hours IS NOT NULL THEN
                    SELECT COALESCE(sum(minutes), 0) INTO v_used_minutes FROM public.work_time_entries
                    WHERE coverage_id = v_cov.id AND voided_at IS NULL AND counts_toward_allowance
                      AND work_date BETWEEN v_prev.period_start AND v_prev.period_end;
                    v_carry := GREATEST(0, v_prev.allowance_hours + v_prev.carried_over_hours - v_used_minutes / 60.0);
                END IF;
            END IF;
            INSERT INTO public.service_coverage_periods (coverage_id, period_start, period_end, allowance_model,
                allowance_hours, allowance_interventions, carried_over_hours)
            VALUES (v_cov.id, v_start, v_end, v_cov.allowance_model, v_cov.allowance_hours, v_cov.allowance_interventions, v_carry);
            v_count := v_count + 1;
        END IF;
        v_start := (v_start + v_step)::date;
    END LOOP;
    RETURN v_count;
END;
$$;

-- Sincroniza la cobertura de mantenimiento de un contrato comercial.
-- Nunca debe romper el flujo del contrato (Stripe, cambios de proyecto…):
-- cualquier error se registra como aviso y se ignora.
CREATE OR REPLACE FUNCTION public.sync_service_coverage_from_contract(p_contract_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_mc public.maintenance_contracts;
    v_project uuid;
    v_cov public.service_coverages;
    v_status text;
    v_ends date;
    v_hours numeric;
    v_period text;
    v_new boolean;
BEGIN
    SELECT * INTO v_mc FROM public.maintenance_contracts WHERE id = p_contract_id;
    IF NOT FOUND THEN RETURN NULL; END IF;

    SELECT mcp.project_id INTO v_project FROM public.maintenance_contract_projects mcp
    JOIN public.projects p ON p.id = mcp.project_id AND p.company_id = v_mc.company_id
    WHERE mcp.maintenance_contract_id = v_mc.id ORDER BY mcp.created_at DESC LIMIT 1;

    v_status := CASE v_mc.estado WHEN 'activo' THEN 'active' WHEN 'pausado' THEN 'paused'
                                 WHEN 'cancelado' THEN 'cancelled' WHEN 'finalizado' THEN 'completed' ELSE 'active' END;
    v_ends := COALESCE(v_mc.fecha_fin, CASE WHEN v_mc.cancel_at_period_end THEN v_mc.cancel_effective_at END);
    IF v_ends IS NOT NULL AND v_ends < v_mc.fecha_inicio THEN v_ends := v_mc.fecha_inicio; END IF;
    v_period := CASE v_mc.periodicidad WHEN 'trimestral' THEN 'quarterly' WHEN 'semestral' THEN 'semiannual'
                                       WHEN 'anual' THEN 'yearly' ELSE 'monthly' END;
    -- Horas pactadas solo si constan en el alcance firmado (propuesta Custom).
    BEGIN
        v_hours := NULLIF((v_mc.scope_snapshot ->> 'hours_monthly')::numeric, 0);
    EXCEPTION WHEN OTHERS THEN v_hours := NULL;
    END;

    SELECT * INTO v_cov FROM public.service_coverages WHERE maintenance_contract_id = v_mc.id FOR UPDATE;
    v_new := NOT FOUND;
    IF v_new THEN
        INSERT INTO public.service_coverages (
            coverage_type, origin, company_id, project_id, maintenance_contract_id, title, conditions,
            starts_on, ends_on, status, allowance_model, allowance_period, allowance_hours,
            response_time, support_hours, sla, terms_snapshot
        ) VALUES (
            'maintenance', 'maintenance_contract', v_mc.company_id, v_project, v_mc.id,
            left('Mantenimiento ' || COALESCE(v_mc.nombre_plan, 'contratado'), 200),
            NULLIF(left(COALESCE(v_mc.scope_snapshot ->> 'description', v_mc.descripcion, v_mc.plan_snapshot ->> 'descripcion'), 10000), ''),
            v_mc.fecha_inicio, v_ends, v_status,
            CASE WHEN v_hours IS NOT NULL THEN 'hours_per_period' ELSE 'none' END,
            CASE WHEN v_hours IS NOT NULL THEN 'monthly' ELSE v_period END,
            v_hours,
            left(v_mc.scope_snapshot ->> 'response_time', 200), left(v_mc.scope_snapshot ->> 'support_hours', 200),
            left(v_mc.scope_snapshot ->> 'sla', 500),
            jsonb_build_object('plan', v_mc.plan_snapshot, 'scope', v_mc.scope_snapshot, 'periodicidad', v_mc.periodicidad)
        ) RETURNING * INTO v_cov;
        PERFORM public.service_coverage_log_event(v_cov.id, 'created_from_contract',
            'Cobertura creada desde el contrato de mantenimiento', NULL,
            jsonb_build_object('maintenance_contract_id', v_mc.id, 'plan', v_mc.nombre_plan, 'hours_monthly', v_hours));
    ELSE
        IF v_cov.status IS DISTINCT FROM v_status OR v_cov.starts_on IS DISTINCT FROM v_mc.fecha_inicio
           OR v_cov.ends_on IS DISTINCT FROM v_ends OR v_cov.project_id IS DISTINCT FROM v_project THEN
            UPDATE public.service_coverages SET
                status = v_status, starts_on = v_mc.fecha_inicio, ends_on = v_ends, project_id = v_project,
                title = left('Mantenimiento ' || COALESCE(v_mc.nombre_plan, 'contratado'), 200),
                terms_snapshot = jsonb_build_object('plan', v_mc.plan_snapshot, 'scope', v_mc.scope_snapshot, 'periodicidad', v_mc.periodicidad)
            WHERE id = v_cov.id;
            PERFORM public.service_coverage_log_event(v_cov.id, 'contract_synced',
                'Actualizada desde el contrato', NULL,
                jsonb_build_object('status', jsonb_build_array(v_cov.status, v_status),
                                   'ends_on', jsonb_build_array(v_cov.ends_on, v_ends),
                                   'project_id', jsonb_build_array(v_cov.project_id, v_project)));
        END IF;
    END IF;

    -- Elementos que vienen del contrato: proyecto y automatizaciones cubiertas.
    DELETE FROM public.service_coverage_items i
    WHERE i.coverage_id = v_cov.id AND i.origin = 'maintenance_contract' AND i.item_type = 'project'
      AND i.project_id IS DISTINCT FROM v_project;
    IF v_project IS NOT NULL THEN
        INSERT INTO public.service_coverage_items (coverage_id, item_type, project_id, origin)
        VALUES (v_cov.id, 'project', v_project, 'maintenance_contract')
        ON CONFLICT DO NOTHING;
    END IF;
    INSERT INTO public.service_coverage_items (coverage_id, item_type, automation_id, origin)
    SELECT v_cov.id, 'automation', mca.automation_id, 'maintenance_contract'
    FROM public.maintenance_contract_automations mca
    JOIN public.automations a ON a.id = mca.automation_id AND a.scope = 'client' AND a.company_id = v_mc.company_id
    WHERE mca.maintenance_contract_id = v_mc.id
    ON CONFLICT DO NOTHING;
    DELETE FROM public.service_coverage_items i
    WHERE i.coverage_id = v_cov.id AND i.origin = 'maintenance_contract' AND i.item_type = 'automation'
      AND NOT EXISTS (SELECT 1 FROM public.maintenance_contract_automations mca
                      WHERE mca.maintenance_contract_id = v_mc.id AND mca.automation_id = i.automation_id);

    PERFORM public.ensure_service_coverage_periods(v_cov.id);
    RETURN v_cov.id;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_sync_service_coverage_from_contract()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_contract uuid;
BEGIN
    v_contract := CASE TG_TABLE_NAME
        WHEN 'maintenance_contracts' THEN COALESCE(NEW.id, OLD.id)
        ELSE COALESCE((to_jsonb(NEW) ->> 'maintenance_contract_id')::uuid, (to_jsonb(OLD) ->> 'maintenance_contract_id')::uuid) END;
    BEGIN
        PERFORM public.sync_service_coverage_from_contract(v_contract);
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'sync_service_coverage_from_contract(%): %', v_contract, SQLERRM;
    END;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS maintenance_contracts_sync_coverage ON public.maintenance_contracts;
CREATE TRIGGER maintenance_contracts_sync_coverage
    AFTER INSERT OR UPDATE OF estado, fecha_inicio, fecha_fin, cancel_at_period_end, cancel_effective_at, company_id, nombre_plan, scope_snapshot
    ON public.maintenance_contracts FOR EACH ROW EXECUTE FUNCTION public.trg_sync_service_coverage_from_contract();
DROP TRIGGER IF EXISTS maintenance_contract_projects_sync_coverage ON public.maintenance_contract_projects;
CREATE TRIGGER maintenance_contract_projects_sync_coverage
    AFTER INSERT OR DELETE OR UPDATE ON public.maintenance_contract_projects
    FOR EACH ROW EXECUTE FUNCTION public.trg_sync_service_coverage_from_contract();
DROP TRIGGER IF EXISTS maintenance_contract_automations_sync_coverage ON public.maintenance_contract_automations;
CREATE TRIGGER maintenance_contract_automations_sync_coverage
    AFTER INSERT OR DELETE OR UPDATE ON public.maintenance_contract_automations
    FOR EACH ROW EXECUTE FUNCTION public.trg_sync_service_coverage_from_contract();

-- Consumo de un periodo (horas e intervenciones).
CREATE OR REPLACE FUNCTION public.service_coverage_period_usage(p_period_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT jsonb_build_object(
        'id', sp.id, 'period_start', sp.period_start, 'period_end', sp.period_end,
        'allowance_model', sp.allowance_model, 'allowance_hours', sp.allowance_hours,
        'allowance_interventions', sp.allowance_interventions, 'carried_over_hours', sp.carried_over_hours,
        'minutes_total', COALESCE((SELECT sum(t.minutes) FROM public.work_time_entries t
                                   WHERE t.coverage_id = sp.coverage_id AND t.voided_at IS NULL
                                     AND t.work_date BETWEEN sp.period_start AND sp.period_end), 0),
        'minutes_counted', COALESCE((SELECT sum(t.minutes) FROM public.work_time_entries t
                                     WHERE t.coverage_id = sp.coverage_id AND t.voided_at IS NULL AND t.counts_toward_allowance
                                       AND t.work_date BETWEEN sp.period_start AND sp.period_end), 0),
        'interventions_done', (SELECT count(*) FROM public.project_tasks pt
                               WHERE pt.service_coverage_id = sp.coverage_id AND pt.status = 'completed'
                                 AND COALESCE(pt.performed_on, (pt.completed_at AT TIME ZONE 'Europe/Madrid')::date) BETWEEN sp.period_start AND sp.period_end),
        'is_current', CURRENT_DATE BETWEEN sp.period_start AND sp.period_end
    )
    FROM public.service_coverage_periods sp WHERE sp.id = p_period_id;
$$;

-- Fila resumen de una cobertura (para el panel y la ficha).
CREATE OR REPLACE FUNCTION public.service_coverage_summary(p_coverage_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    WITH c AS (SELECT * FROM public.service_coverages WHERE id = p_coverage_id),
    autos AS (SELECT i.automation_id FROM public.service_coverage_items i JOIN c ON i.coverage_id = c.id WHERE i.automation_id IS NOT NULL),
    cur AS (SELECT sp.id FROM public.service_coverage_periods sp JOIN c ON sp.coverage_id = c.id
            WHERE CURRENT_DATE BETWEEN sp.period_start AND sp.period_end
            ORDER BY sp.period_start DESC LIMIT 1),
    lastp AS (SELECT sp.id FROM public.service_coverage_periods sp JOIN c ON sp.coverage_id = c.id
              ORDER BY sp.period_start DESC LIMIT 1)
    SELECT jsonb_build_object(
        'id', c.id, 'coverage_type', c.coverage_type, 'origin', c.origin, 'title', c.title,
        'company_id', c.company_id, 'company_name', co.company_name,
        'project_id', c.project_id, 'project_name', p.nombre,
        'maintenance_contract_id', c.maintenance_contract_id,
        'contract', CASE WHEN mc.id IS NOT NULL THEN jsonb_build_object(
            'id', mc.id, 'plan', mc.nombre_plan, 'estado', mc.estado, 'periodicidad', mc.periodicidad,
            'current_period_start', mc.current_period_start, 'current_period_end', mc.current_period_end,
            'cancel_at_period_end', mc.cancel_at_period_end) END,
        'source_quotation_id', c.source_quotation_id, 'quotation_title', q.titulo,
        'starts_on', c.starts_on, 'ends_on', c.ends_on, 'status', c.status,
        'lifecycle', public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on),
        'days_to_end', CASE WHEN c.ends_on IS NOT NULL THEN c.ends_on - CURRENT_DATE END,
        'responsible_worker_id', c.responsible_worker_id, 'responsible_name', rw.display_name,
        'allowance_model', c.allowance_model, 'allowance_period', c.allowance_period,
        'allowance_hours', c.allowance_hours, 'allowance_interventions', c.allowance_interventions,
        'allowance_notes', c.allowance_notes, 'rollover_unused', c.rollover_unused,
        'response_time', c.response_time, 'support_hours', c.support_hours, 'sla', c.sla,
        'conditions', c.conditions, 'exclusions', c.exclusions, 'status_reason', c.status_reason,
        'items_count', (SELECT count(*) FROM public.service_coverage_items i WHERE i.coverage_id = c.id),
        'automations_count', (SELECT count(*) FROM autos),
        'automations_failing', (SELECT count(*) FROM public.automations a JOIN autos ON autos.automation_id = a.id WHERE a.health_status = 'failing'),
        'open_incidents', (SELECT count(*) FROM public.automation_incidents ai JOIN autos ON autos.automation_id = ai.automation_id
                           WHERE ai.status IN ('open', 'investigating')),
        'workers', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', w.id, 'name', w.display_name, 'role', sw.role) ORDER BY w.display_name)
                             FROM public.service_coverage_workers sw JOIN public.workers w ON w.id = sw.worker_id
                             WHERE sw.coverage_id = c.id), '[]'::jsonb),
        'tasks', (SELECT jsonb_build_object(
                    'total', count(*) FILTER (WHERE pt.status <> 'cancelled'),
                    'completed', count(*) FILTER (WHERE pt.status = 'completed'),
                    'pending', count(*) FILTER (WHERE pt.status IN ('to_do', 'in_progress', 'pending_review')),
                    'overdue', count(*) FILTER (WHERE pt.status IN ('to_do', 'in_progress', 'pending_review') AND pt.due_at < now()))
                  FROM public.project_tasks pt WHERE pt.service_coverage_id = c.id),
        'minutes_total', COALESCE((SELECT sum(t.minutes) FROM public.work_time_entries t WHERE t.coverage_id = c.id AND t.voided_at IS NULL), 0),
        'current_period', (SELECT public.service_coverage_period_usage(cur.id) FROM cur),
        'last_period', (SELECT public.service_coverage_period_usage(lastp.id) FROM lastp),
        'last_activity_at', GREATEST(
            (SELECT max(t.created_at) FROM public.work_time_entries t WHERE t.coverage_id = c.id),
            (SELECT max(pt.updated_at) FROM public.project_tasks pt WHERE pt.service_coverage_id = c.id),
            (SELECT max(e.created_at) FROM public.service_coverage_events e WHERE e.coverage_id = c.id)),
        'updated_at', c.updated_at
    )
    FROM c
    JOIN public.companies co ON co.id = c.company_id
    LEFT JOIN public.projects p ON p.id = c.project_id
    LEFT JOIN public.maintenance_contracts mc ON mc.id = c.maintenance_contract_id
    LEFT JOIN public.quotations q ON q.id = c.source_quotation_id
    LEFT JOIN public.workers rw ON rw.id = c.responsible_worker_id;
$$;

-- ---------------------------------------------------------------------
-- 11. RPC de lectura
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_service_coverage_overview()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('service_coverage.read');
    RETURN jsonb_build_object(
        'generated_at', now(),
        'today', CURRENT_DATE,
        'coverages', COALESCE((SELECT jsonb_agg(public.service_coverage_summary(c.id) ORDER BY c.ends_on NULLS LAST, c.title)
                               FROM public.service_coverages c), '[]'::jsonb),
        'time_by_worker_30d', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('worker_id', w.id, 'name', w.display_name, 'minutes', x.minutes, 'coverages', x.coverages) ORDER BY x.minutes DESC)
            FROM (SELECT t.worker_id, sum(t.minutes) AS minutes, count(DISTINCT t.coverage_id) AS coverages
                  FROM public.work_time_entries t
                  WHERE t.voided_at IS NULL AND t.coverage_id IS NOT NULL AND t.work_date >= CURRENT_DATE - 29
                  GROUP BY t.worker_id) x
            JOIN public.workers w ON w.id = x.worker_id
        ), '[]'::jsonb),
        'pending_tasks', COALESCE((
            SELECT jsonb_agg(row_to_json(x) ORDER BY x.due_at NULLS LAST, x.created_at)
            FROM (SELECT pt.id, pt.title, pt.status, pt.priority, pt.due_at, pt.created_at, pt.intervention_type,
                         pt.service_coverage_id, sc.title AS coverage_title, sc.coverage_type, co.company_name,
                         pt.assigned_to_worker_id, w.display_name AS assigned_name
                  FROM public.project_tasks pt
                  JOIN public.service_coverages sc ON sc.id = pt.service_coverage_id
                  JOIN public.companies co ON co.id = sc.company_id
                  LEFT JOIN public.workers w ON w.id = pt.assigned_to_worker_id
                  WHERE pt.status IN ('to_do', 'in_progress', 'pending_review')
                  ORDER BY pt.due_at NULLS LAST LIMIT 200) x
        ), '[]'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.get_service_coverage_detail(p_coverage_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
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
                         pt.intervention_type, pt.intervention_result, pt.performed_on, pt.automation_id, a.nombre AS automation_name,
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
$$;

-- Opciones para formularios.
CREATE OR REPLACE FUNCTION public.get_service_coverage_options()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('service_coverage.read');
    RETURN jsonb_build_object(
        'companies', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'name', c.company_name) ORDER BY c.company_name)
                               FROM public.companies c WHERE c.is_active), '[]'::jsonb),
        'projects', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', p.id, 'name', p.nombre, 'company_id', p.company_id, 'estado', p.estado, 'fecha_fin', p.fecha_fin) ORDER BY p.nombre)
                              FROM public.projects p WHERE p.company_id IS NOT NULL), '[]'::jsonb),
        'quotations', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', q.id, 'title', q.titulo, 'company_id', q.company_id, 'project_id', q.project_id) ORDER BY q.created_at DESC)
                                FROM public.quotations q WHERE q.estado = 'Aceptado' AND q.company_id IS NOT NULL), '[]'::jsonb),
        'automations', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', a.id, 'name', a.nombre, 'company_id', a.company_id, 'project_id', a.project_id, 'health_status', a.health_status) ORDER BY a.nombre)
                                 FROM public.automations a WHERE a.scope = 'client'), '[]'::jsonb),
        'workers', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', w.id, 'name', w.display_name) ORDER BY w.display_name)
                             FROM public.workers w WHERE w.is_active), '[]'::jsonb),
        'me', public.current_worker_id()
    );
END;
$$;

-- Coberturas que incluyen una automatización (ficha de automatización).
CREATE OR REPLACE FUNCTION public.get_automation_coverages(p_automation_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('automations.read');
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object('id', c.id, 'coverage_type', c.coverage_type, 'title', c.title,
                                            'starts_on', c.starts_on, 'ends_on', c.ends_on,
                                            'lifecycle', public.service_coverage_lifecycle(c.status, c.starts_on, c.ends_on))
                         ORDER BY c.ends_on NULLS LAST)
        FROM public.service_coverages c
        JOIN public.service_coverage_items i ON i.coverage_id = c.id AND i.automation_id = p_automation_id
    ), '[]'::jsonb);
END;
$$;

-- ---------------------------------------------------------------------
-- 12. RPC de escritura
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_service_coverage(
    p_coverage_type text, p_company_id uuid, p_title text, p_starts_on date, p_ends_on date DEFAULT NULL,
    p_project_id uuid DEFAULT NULL, p_source_quotation_id uuid DEFAULT NULL, p_conditions text DEFAULT NULL,
    p_exclusions text DEFAULT NULL, p_responsible_worker_id uuid DEFAULT NULL,
    p_allowance_model text DEFAULT 'none', p_allowance_period text DEFAULT 'monthly',
    p_allowance_hours numeric DEFAULT NULL, p_allowance_interventions integer DEFAULT NULL,
    p_allowance_notes text DEFAULT NULL, p_rollover_unused boolean DEFAULT false,
    p_response_time text DEFAULT NULL, p_support_hours text DEFAULT NULL, p_sla text DEFAULT NULL,
    p_automation_ids uuid[] DEFAULT '{}'
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id uuid;
    v_me uuid := public.current_worker_id();
    v_auto uuid;
BEGIN
    PERFORM public.require_current_worker_permission('service_coverage.manage');
    PERFORM public.enforce_security_rate_limit('coverage:create:' || auth.uid()::text, 30, 3600);
    IF p_coverage_type NOT IN ('maintenance', 'warranty') THEN RAISE EXCEPTION 'Tipo de cobertura no válido'; END IF;
    IF p_company_id IS NULL THEN RAISE EXCEPTION 'Selecciona el cliente'; END IF;
    IF p_starts_on IS NULL THEN RAISE EXCEPTION 'Indica la fecha de inicio'; END IF;
    IF p_coverage_type = 'warranty' AND p_ends_on IS NULL THEN RAISE EXCEPTION 'Una garantía necesita fecha de finalización'; END IF;
    IF p_ends_on IS NOT NULL AND p_ends_on < p_starts_on THEN RAISE EXCEPTION 'La fecha de fin no puede ser anterior al inicio'; END IF;
    IF p_responsible_worker_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.workers WHERE id = p_responsible_worker_id AND is_active) THEN
        RAISE EXCEPTION 'El responsable debe ser un trabajador activo';
    END IF;

    INSERT INTO public.service_coverages (
        coverage_type, origin, company_id, project_id, source_quotation_id, title, conditions, exclusions,
        starts_on, ends_on, status, responsible_worker_id, allowance_model, allowance_period, allowance_hours,
        allowance_interventions, allowance_notes, rollover_unused, response_time, support_hours, sla, created_by, updated_by
    ) VALUES (
        p_coverage_type, 'manual', p_company_id, p_project_id, p_source_quotation_id, btrim(p_title),
        NULLIF(btrim(p_conditions), ''), NULLIF(btrim(p_exclusions), ''), p_starts_on, p_ends_on,
        CASE WHEN p_starts_on > CURRENT_DATE THEN 'scheduled' WHEN p_ends_on < CURRENT_DATE THEN 'expired' ELSE 'active' END,
        p_responsible_worker_id, COALESCE(p_allowance_model, 'none'),
        CASE WHEN p_allowance_model = 'hours_pool' THEN 'coverage_term' ELSE COALESCE(p_allowance_period, 'monthly') END,
        p_allowance_hours, p_allowance_interventions, NULLIF(btrim(p_allowance_notes), ''), COALESCE(p_rollover_unused, false),
        NULLIF(btrim(p_response_time), ''), NULLIF(btrim(p_support_hours), ''), NULLIF(btrim(p_sla), ''), v_me, v_me
    ) RETURNING id INTO v_id;

    IF p_project_id IS NOT NULL THEN
        INSERT INTO public.service_coverage_items (coverage_id, item_type, project_id, created_by)
        VALUES (v_id, 'project', p_project_id, v_me);
    END IF;
    FOREACH v_auto IN ARRAY COALESCE(p_automation_ids, '{}') LOOP
        INSERT INTO public.service_coverage_items (coverage_id, item_type, automation_id, created_by)
        VALUES (v_id, 'automation', v_auto, v_me) ON CONFLICT DO NOTHING;
    END LOOP;

    PERFORM public.ensure_service_coverage_periods(v_id);
    PERFORM public.service_coverage_log_event(v_id, 'created',
        CASE p_coverage_type WHEN 'warranty' THEN 'Garantía registrada' ELSE 'Mantenimiento registrado' END,
        NULL, jsonb_build_object('starts_on', p_starts_on, 'ends_on', p_ends_on, 'allowance_model', p_allowance_model), v_me);
    IF p_responsible_worker_id IS NOT NULL AND p_responsible_worker_id IS DISTINCT FROM v_me THEN
        PERFORM public.notify_workers(p_responsible_worker_id, NULL, 'service_coverage',
            'Eres responsable de una cobertura', '«' || btrim(p_title) || '».',
            jsonb_build_object('coverage_id', v_id, 'event', 'coverage_responsible_assigned'));
    END IF;
    RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_service_coverage(
    p_coverage_id uuid,
    p_title text DEFAULT NULL, p_conditions text DEFAULT NULL, p_exclusions text DEFAULT NULL,
    p_starts_on date DEFAULT NULL, p_ends_on date DEFAULT NULL, p_status text DEFAULT NULL, p_status_reason text DEFAULT NULL,
    p_project_id uuid DEFAULT NULL, p_responsible_worker_id uuid DEFAULT NULL, p_clear_responsible boolean DEFAULT false,
    p_allowance_model text DEFAULT NULL, p_allowance_period text DEFAULT NULL, p_allowance_hours numeric DEFAULT NULL,
    p_allowance_interventions integer DEFAULT NULL, p_allowance_notes text DEFAULT NULL, p_rollover_unused boolean DEFAULT NULL,
    p_response_time text DEFAULT NULL, p_support_hours text DEFAULT NULL, p_sla text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old public.service_coverages;
    v_new public.service_coverages;
    v_me uuid := public.current_worker_id();
    v_changes jsonb := '{}'::jsonb;
    v_terms_changed boolean;
BEGIN
    PERFORM public.require_current_worker_permission('service_coverage.manage');
    PERFORM public.enforce_security_rate_limit('coverage:update:' || auth.uid()::text, 120, 3600);
    SELECT * INTO v_old FROM public.service_coverages WHERE id = p_coverage_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Cobertura no encontrada'; END IF;
    IF v_old.origin = 'maintenance_contract' AND (p_starts_on IS NOT NULL OR p_ends_on IS NOT NULL OR p_status IS NOT NULL OR p_project_id IS NOT NULL) THEN
        RAISE EXCEPTION 'Las fechas, el estado y el proyecto de este mantenimiento vienen del contrato. Cámbialos desde el contrato de mantenimiento.';
    END IF;
    IF p_status IS NOT NULL AND p_status NOT IN ('scheduled', 'active', 'paused', 'expired', 'cancelled', 'completed') THEN
        RAISE EXCEPTION 'Estado no válido';
    END IF;
    IF p_status IN ('cancelled', 'paused') AND char_length(COALESCE(btrim(p_status_reason), '')) < 3 THEN
        RAISE EXCEPTION 'Indica el motivo';
    END IF;
    IF p_responsible_worker_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.workers WHERE id = p_responsible_worker_id AND is_active) THEN
        RAISE EXCEPTION 'El responsable debe ser un trabajador activo';
    END IF;

    UPDATE public.service_coverages SET
        title = COALESCE(NULLIF(btrim(p_title), ''), title),
        conditions = CASE WHEN p_conditions IS NULL THEN conditions ELSE NULLIF(btrim(p_conditions), '') END,
        exclusions = CASE WHEN p_exclusions IS NULL THEN exclusions ELSE NULLIF(btrim(p_exclusions), '') END,
        starts_on = COALESCE(p_starts_on, starts_on),
        ends_on = COALESCE(p_ends_on, ends_on),
        status = COALESCE(p_status, status),
        status_reason = CASE WHEN p_status IS NOT NULL THEN NULLIF(btrim(p_status_reason), '') ELSE status_reason END,
        project_id = COALESCE(p_project_id, project_id),
        responsible_worker_id = CASE WHEN p_clear_responsible THEN NULL ELSE COALESCE(p_responsible_worker_id, responsible_worker_id) END,
        allowance_model = COALESCE(p_allowance_model, allowance_model),
        allowance_period = CASE WHEN COALESCE(p_allowance_model, allowance_model) = 'hours_pool' THEN 'coverage_term'
                                ELSE COALESCE(p_allowance_period, allowance_period) END,
        allowance_hours = CASE WHEN COALESCE(p_allowance_model, allowance_model) IN ('hours_per_period', 'hours_pool')
                               THEN COALESCE(p_allowance_hours, allowance_hours) ELSE NULL END,
        allowance_interventions = CASE WHEN COALESCE(p_allowance_model, allowance_model) = 'interventions_per_period'
                                       THEN COALESCE(p_allowance_interventions, allowance_interventions) ELSE NULL END,
        allowance_notes = CASE WHEN p_allowance_notes IS NULL THEN allowance_notes ELSE NULLIF(btrim(p_allowance_notes), '') END,
        rollover_unused = COALESCE(p_rollover_unused, rollover_unused),
        response_time = CASE WHEN p_response_time IS NULL THEN response_time ELSE NULLIF(btrim(p_response_time), '') END,
        support_hours = CASE WHEN p_support_hours IS NULL THEN support_hours ELSE NULLIF(btrim(p_support_hours), '') END,
        sla = CASE WHEN p_sla IS NULL THEN sla ELSE NULLIF(btrim(p_sla), '') END,
        updated_by = v_me
    WHERE id = p_coverage_id
    RETURNING * INTO v_new;

    v_terms_changed := v_new.allowance_model IS DISTINCT FROM v_old.allowance_model
        OR v_new.allowance_period IS DISTINCT FROM v_old.allowance_period
        OR v_new.allowance_hours IS DISTINCT FROM v_old.allowance_hours
        OR v_new.allowance_interventions IS DISTINCT FROM v_old.allowance_interventions;

    -- Cambiar la periodicidad o las fechas rehace los periodos sin consumo
    -- histórico propio (el consumo se calcula por fechas, no se pierde).
    IF v_new.allowance_period IS DISTINCT FROM v_old.allowance_period OR v_new.starts_on IS DISTINCT FROM v_old.starts_on THEN
        DELETE FROM public.service_coverage_periods WHERE coverage_id = p_coverage_id;
    ELSIF v_terms_changed THEN
        -- Las condiciones nuevas rigen desde el periodo en curso.
        UPDATE public.service_coverage_periods SET allowance_model = v_new.allowance_model, allowance_hours = v_new.allowance_hours,
            allowance_interventions = v_new.allowance_interventions
        WHERE coverage_id = p_coverage_id AND period_end >= CURRENT_DATE;
    END IF;
    IF v_new.ends_on IS DISTINCT FROM v_old.ends_on THEN
        DELETE FROM public.service_coverage_periods WHERE coverage_id = p_coverage_id AND period_start > COALESCE(v_new.ends_on, 'infinity'::date);
        UPDATE public.service_coverage_periods SET period_end = v_new.ends_on
        WHERE coverage_id = p_coverage_id AND v_new.ends_on IS NOT NULL AND period_end > v_new.ends_on;
    END IF;
    PERFORM public.ensure_service_coverage_periods(p_coverage_id);

    IF v_new.project_id IS DISTINCT FROM v_old.project_id AND v_new.project_id IS NOT NULL THEN
        INSERT INTO public.service_coverage_items (coverage_id, item_type, project_id, created_by)
        VALUES (p_coverage_id, 'project', v_new.project_id, v_me) ON CONFLICT DO NOTHING;
    END IF;

    SELECT jsonb_object_agg(o.key, jsonb_build_array(o.value, n.value)) INTO v_changes
    FROM jsonb_each(to_jsonb(v_old) - 'updated_at' - 'updated_by') o
    JOIN jsonb_each(to_jsonb(v_new) - 'updated_at' - 'updated_by') n ON n.key = o.key
    WHERE o.value IS DISTINCT FROM n.value;

    IF v_changes IS NOT NULL THEN
        PERFORM public.service_coverage_log_event(p_coverage_id,
            CASE WHEN v_new.status IS DISTINCT FROM v_old.status THEN 'status_changed'
                 WHEN v_terms_changed THEN 'terms_changed' ELSE 'updated' END,
            CASE WHEN v_new.status IS DISTINCT FROM v_old.status THEN 'Estado cambiado'
                 WHEN v_terms_changed THEN 'Condiciones de consumo modificadas' ELSE 'Cobertura actualizada' END,
            v_new.status_reason, v_changes, v_me);
    END IF;
    IF v_new.responsible_worker_id IS DISTINCT FROM v_old.responsible_worker_id AND v_new.responsible_worker_id IS NOT NULL
       AND v_new.responsible_worker_id IS DISTINCT FROM v_me THEN
        PERFORM public.notify_workers(v_new.responsible_worker_id, NULL, 'service_coverage',
            'Eres responsable de una cobertura', '«' || v_new.title || '».',
            jsonb_build_object('coverage_id', v_new.id, 'event', 'coverage_responsible_assigned'));
    END IF;
    RETURN public.service_coverage_summary(p_coverage_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.add_service_coverage_item(
    p_coverage_id uuid, p_item_type text, p_automation_id uuid DEFAULT NULL, p_project_id uuid DEFAULT NULL,
    p_label text DEFAULT NULL, p_notes text DEFAULT NULL, p_covered_from date DEFAULT NULL, p_covered_until date DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id uuid;
    v_me uuid := public.current_worker_id();
    v_name text;
BEGIN
    PERFORM public.require_current_worker_permission('service_coverage.manage');
    PERFORM public.enforce_security_rate_limit('coverage:item:' || auth.uid()::text, 120, 3600);
    IF NOT EXISTS (SELECT 1 FROM public.service_coverages WHERE id = p_coverage_id) THEN RAISE EXCEPTION 'Cobertura no encontrada'; END IF;
    IF p_item_type NOT IN ('automation', 'project', 'service', 'other') THEN RAISE EXCEPTION 'Tipo de elemento no válido'; END IF;
    IF p_item_type = 'automation' AND EXISTS (SELECT 1 FROM public.service_coverage_items WHERE coverage_id = p_coverage_id AND automation_id = p_automation_id) THEN
        RAISE EXCEPTION 'Esta automatización ya está incluida';
    END IF;
    IF p_item_type = 'project' AND EXISTS (SELECT 1 FROM public.service_coverage_items WHERE coverage_id = p_coverage_id AND item_type = 'project' AND project_id = p_project_id) THEN
        RAISE EXCEPTION 'Este proyecto ya está incluido';
    END IF;
    INSERT INTO public.service_coverage_items (coverage_id, item_type, automation_id, project_id, label, notes, covered_from, covered_until, created_by)
    VALUES (p_coverage_id, p_item_type,
            CASE WHEN p_item_type = 'automation' THEN p_automation_id END,
            CASE WHEN p_item_type = 'project' THEN p_project_id END,
            CASE WHEN p_item_type IN ('service', 'other') THEN NULLIF(btrim(p_label), '') END,
            NULLIF(btrim(p_notes), ''), p_covered_from, p_covered_until, v_me)
    RETURNING id INTO v_id;
    SELECT COALESCE(a.nombre, p.nombre, NULLIF(btrim(p_label), '')) INTO v_name
    FROM (SELECT 1) d LEFT JOIN public.automations a ON a.id = p_automation_id LEFT JOIN public.projects p ON p.id = p_project_id;
    PERFORM public.service_coverage_log_event(p_coverage_id, 'item_added', 'Incluido: ' || COALESCE(v_name, p_item_type), NULL,
        jsonb_build_object('item_id', v_id, 'item_type', p_item_type), v_me);
    RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.remove_service_coverage_item(p_item_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_item public.service_coverage_items;
    v_name text;
BEGIN
    PERFORM public.require_current_worker_permission('service_coverage.manage');
    SELECT * INTO v_item FROM public.service_coverage_items WHERE id = p_item_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Elemento no encontrado'; END IF;
    IF v_item.origin = 'maintenance_contract' THEN
        RAISE EXCEPTION 'Este elemento viene del contrato de mantenimiento: cámbialo desde el contrato';
    END IF;
    SELECT COALESCE(a.nombre, p.nombre, v_item.label) INTO v_name
    FROM (SELECT 1) d LEFT JOIN public.automations a ON a.id = v_item.automation_id LEFT JOIN public.projects p ON p.id = v_item.project_id;
    DELETE FROM public.service_coverage_items WHERE id = p_item_id;
    PERFORM public.service_coverage_log_event(v_item.coverage_id, 'item_removed', 'Excluido: ' || COALESCE(v_name, v_item.item_type), NULL,
        jsonb_build_object('item_type', v_item.item_type), public.current_worker_id());
END;
$$;

CREATE OR REPLACE FUNCTION public.set_service_coverage_worker(p_coverage_id uuid, p_worker_id uuid, p_role text DEFAULT 'technician', p_remove boolean DEFAULT false)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_me uuid := public.current_worker_id();
    v_name text;
    v_title text;
BEGIN
    PERFORM public.require_current_worker_permission('service_coverage.manage');
    SELECT title INTO v_title FROM public.service_coverages WHERE id = p_coverage_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Cobertura no encontrada'; END IF;
    SELECT display_name INTO v_name FROM public.workers WHERE id = p_worker_id;
    IF p_remove THEN
        DELETE FROM public.service_coverage_workers WHERE coverage_id = p_coverage_id AND worker_id = p_worker_id;
        PERFORM public.service_coverage_log_event(p_coverage_id, 'worker_removed', 'Trabajador retirado: ' || COALESCE(v_name, '—'), NULL, '{}'::jsonb, v_me);
        RETURN;
    END IF;
    IF p_role NOT IN ('technician', 'backup', 'account_manager') THEN RAISE EXCEPTION 'Rol no válido'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.workers WHERE id = p_worker_id AND is_active) THEN RAISE EXCEPTION 'El trabajador no está activo'; END IF;
    INSERT INTO public.service_coverage_workers (coverage_id, worker_id, role, assigned_by)
    VALUES (p_coverage_id, p_worker_id, p_role, v_me)
    ON CONFLICT (coverage_id, worker_id) DO UPDATE SET role = EXCLUDED.role;
    PERFORM public.service_coverage_log_event(p_coverage_id, 'worker_assigned', 'Trabajador asignado: ' || COALESCE(v_name, '—'), NULL,
        jsonb_build_object('worker_id', p_worker_id, 'role', p_role), v_me);
    IF p_worker_id IS DISTINCT FROM v_me THEN
        PERFORM public.notify_workers(p_worker_id, NULL, 'service_coverage', 'Asignado a una cobertura', '«' || v_title || '».',
            jsonb_build_object('coverage_id', p_coverage_id, 'event', 'coverage_worker_assigned'));
    END IF;
END;
$$;

-- Tarea de mantenimiento/garantía = tarea de proyecto del proyecto cubierto,
-- creada por la misma RPC del módulo de tareas (mismos permisos y reglas:
-- p. ej. solo Dirección asigna directamente).
CREATE OR REPLACE FUNCTION public.create_coverage_task(
    p_coverage_id uuid, p_title text, p_description text DEFAULT NULL, p_intervention_type text DEFAULT 'preventive',
    p_automation_id uuid DEFAULT NULL, p_automation_incident_id uuid DEFAULT NULL,
    p_assigned_to_worker_id uuid DEFAULT NULL, p_recommended_worker_id uuid DEFAULT NULL,
    p_priority text DEFAULT 'normal', p_due_at timestamptz DEFAULT NULL, p_project_id uuid DEFAULT NULL
) RETURNS public.project_tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cov public.service_coverages;
    v_task public.project_tasks;
    v_project uuid;
BEGIN
    PERFORM public.require_current_worker_permission('service_coverage.read');
    SELECT * INTO v_cov FROM public.service_coverages WHERE id = p_coverage_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Cobertura no encontrada'; END IF;
    IF p_intervention_type IS NOT NULL AND p_intervention_type NOT IN ('preventive', 'corrective', 'evolutive', 'monitoring', 'review', 'incident', 'support', 'other') THEN
        RAISE EXCEPTION 'Tipo de actuación no válido';
    END IF;
    v_project := COALESCE(p_project_id, v_cov.project_id,
        (SELECT a.project_id FROM public.automations a WHERE a.id = p_automation_id));
    IF v_project IS NULL THEN
        RAISE EXCEPTION 'La cobertura no tiene proyecto: asígnale uno (o elige una automatización vinculada a un proyecto) para poder crear tareas';
    END IF;
    IF p_automation_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.service_coverage_items WHERE coverage_id = p_coverage_id AND automation_id = p_automation_id) THEN
        RAISE EXCEPTION 'La automatización no está incluida en esta cobertura';
    END IF;

    v_task := public.create_project_task(v_project, p_title, p_description, NULL, p_assigned_to_worker_id,
                                         p_recommended_worker_id, p_priority, p_due_at);
    UPDATE public.project_tasks SET
        service_coverage_id = p_coverage_id, automation_id = p_automation_id, automation_incident_id = p_automation_incident_id,
        intervention_type = COALESCE(p_intervention_type, 'other')
    WHERE id = v_task.id
    RETURNING * INTO v_task;

    PERFORM public.service_coverage_log_event(p_coverage_id, 'task_created', 'Tarea creada: ' || v_task.title, NULL,
        jsonb_build_object('task_id', v_task.id, 'intervention_type', v_task.intervention_type), public.current_worker_id());
    RETURN v_task;
END;
$$;

-- Datos de actuación de una tarea (tipo, resultado, fecha de realización).
CREATE OR REPLACE FUNCTION public.update_coverage_task_details(
    p_task_id uuid, p_intervention_type text DEFAULT NULL, p_intervention_result text DEFAULT NULL,
    p_performed_on date DEFAULT NULL, p_automation_incident_id uuid DEFAULT NULL
) RETURNS public.project_tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_task public.project_tasks;
BEGIN
    PERFORM public.require_current_worker_permission('project_tasks.update');
    IF NOT public.current_worker_can_view_project_task(p_task_id) THEN
        RAISE EXCEPTION 'Tarea no encontrada o no tienes acceso a ella';
    END IF;
    IF p_intervention_type IS NOT NULL AND p_intervention_type NOT IN ('preventive', 'corrective', 'evolutive', 'monitoring', 'review', 'incident', 'support', 'other') THEN
        RAISE EXCEPTION 'Tipo de actuación no válido';
    END IF;
    IF p_performed_on IS NOT NULL AND p_performed_on > CURRENT_DATE + 1 THEN
        RAISE EXCEPTION 'La fecha de realización no puede ser futura';
    END IF;
    UPDATE public.project_tasks SET
        intervention_type = COALESCE(p_intervention_type, intervention_type),
        intervention_result = CASE WHEN p_intervention_result IS NULL THEN intervention_result ELSE NULLIF(btrim(p_intervention_result), '') END,
        performed_on = COALESCE(p_performed_on, performed_on),
        automation_incident_id = COALESCE(p_automation_incident_id, automation_incident_id)
    WHERE id = p_task_id AND service_coverage_id IS NOT NULL
    RETURNING * INTO v_task;
    IF NOT FOUND THEN RAISE EXCEPTION 'La tarea no pertenece a ninguna cobertura'; END IF;
    PERFORM public.record_project_task_update(p_task_id, 'intervention_updated', NULL, NULL, NULL, NULL,
        left('Actuación: ' || COALESCE(v_task.intervention_type, '—') || COALESCE(' · ' || v_task.intervention_result, ''), 5000));
    RETURN v_task;
END;
$$;

-- Registro de tiempo propio.
CREATE OR REPLACE FUNCTION public.log_work_time(
    p_coverage_id uuid, p_work_date date, p_minutes integer, p_description text,
    p_activity_type text DEFAULT 'other', p_project_task_id uuid DEFAULT NULL, p_automation_id uuid DEFAULT NULL,
    p_automation_incident_id uuid DEFAULT NULL, p_counts_toward_allowance boolean DEFAULT true
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_me uuid := public.current_worker_id();
    v_task public.project_tasks;
    v_coverage uuid := p_coverage_id;
    v_day_total integer;
    v_id uuid;
BEGIN
    PERFORM public.require_current_worker_permission('service_coverage.time.log');
    PERFORM public.enforce_security_rate_limit('coverage:time:' || auth.uid()::text, 120, 3600);
    IF v_me IS NULL THEN RAISE EXCEPTION 'Se requiere un trabajador activo'; END IF;
    IF p_work_date IS NULL OR p_work_date > CURRENT_DATE + 1 THEN RAISE EXCEPTION 'La fecha no puede ser futura'; END IF;
    IF p_work_date < CURRENT_DATE - 366 THEN RAISE EXCEPTION 'No se puede registrar tiempo de hace más de un año'; END IF;
    IF p_minutes IS NULL OR p_minutes NOT BETWEEN 1 AND 1440 THEN RAISE EXCEPTION 'Indica entre 1 minuto y 24 horas'; END IF;
    IF char_length(COALESCE(btrim(p_description), '')) < 3 THEN RAISE EXCEPTION 'Describe brevemente lo que has hecho'; END IF;
    IF p_project_task_id IS NOT NULL THEN
        IF NOT public.current_worker_can_view_project_task(p_project_task_id) THEN
            RAISE EXCEPTION 'Tarea no encontrada o no tienes acceso a ella';
        END IF;
        SELECT * INTO v_task FROM public.project_tasks WHERE id = p_project_task_id;
        IF v_coverage IS NULL THEN v_coverage := v_task.service_coverage_id; END IF;
        IF v_task.service_coverage_id IS DISTINCT FROM v_coverage THEN
            RAISE EXCEPTION 'La tarea no pertenece a esta cobertura';
        END IF;
    END IF;
    IF v_coverage IS NULL THEN RAISE EXCEPTION 'Indica la cobertura o la tarea'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.service_coverages WHERE id = v_coverage) THEN RAISE EXCEPTION 'Cobertura no encontrada'; END IF;
    IF p_automation_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.service_coverage_items WHERE coverage_id = v_coverage AND automation_id = p_automation_id) THEN
        RAISE EXCEPTION 'La automatización no está incluida en esta cobertura';
    END IF;
    SELECT COALESCE(sum(minutes), 0) INTO v_day_total FROM public.work_time_entries
    WHERE worker_id = v_me AND work_date = p_work_date AND voided_at IS NULL;
    IF v_day_total + p_minutes > 1440 THEN RAISE EXCEPTION 'Superas las 24 horas registradas en ese día'; END IF;

    INSERT INTO public.work_time_entries (worker_id, coverage_id, project_task_id, automation_id, automation_incident_id,
        work_date, minutes, activity_type, description, counts_toward_allowance, created_by)
    VALUES (v_me, v_coverage, p_project_task_id, p_automation_id, p_automation_incident_id, p_work_date, p_minutes,
        COALESCE(p_activity_type, 'other'), btrim(p_description), COALESCE(p_counts_toward_allowance, true), v_me)
    RETURNING id INTO v_id;
    PERFORM public.ensure_service_coverage_periods(v_coverage);
    RETURN v_id;
END;
$$;

-- Anular (no borrar) un registro de tiempo: propio en 30 días o con time.manage.
CREATE OR REPLACE FUNCTION public.void_work_time(p_entry_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_e public.work_time_entries;
    v_me uuid := public.current_worker_id();
BEGIN
    IF v_me IS NULL THEN RAISE EXCEPTION 'Se requiere un trabajador activo'; END IF;
    SELECT * INTO v_e FROM public.work_time_entries WHERE id = p_entry_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Registro no encontrado'; END IF;
    IF v_e.voided_at IS NOT NULL THEN RAISE EXCEPTION 'El registro ya está anulado'; END IF;
    IF NOT (public.current_worker_has_permission('service_coverage.time.manage')
            OR (v_e.worker_id = v_me AND public.current_worker_has_permission('service_coverage.time.log') AND v_e.created_at > now() - interval '30 days')) THEN
        RAISE EXCEPTION 'Solo puedes anular tus registros de los últimos 30 días';
    END IF;
    IF char_length(COALESCE(btrim(p_reason), '')) < 3 THEN RAISE EXCEPTION 'Indica el motivo de la anulación'; END IF;
    UPDATE public.work_time_entries SET voided_at = now(), voided_by = v_me, void_reason = left(btrim(p_reason), 500) WHERE id = p_entry_id;
    IF v_e.coverage_id IS NOT NULL THEN
        PERFORM public.service_coverage_log_event(v_e.coverage_id, 'time_voided',
            'Registro de tiempo anulado (' || v_e.minutes || ' min)', btrim(p_reason),
            jsonb_build_object('entry_id', v_e.id, 'worker_id', v_e.worker_id, 'work_date', v_e.work_date), v_me);
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- 13. Tarea diaria: estados, periodos y avisos
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.service_coverage_daily_tick()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_c public.service_coverages;
    v_days integer;
    v_kind text;
    v_notices integer := 0;
    v_status_changes integer := 0;
    v_usage jsonb;
    v_pct numeric;
    v_label text;
BEGIN
    -- Estados derivados de las fechas (solo coberturas manuales: las de
    -- contrato siguen al contrato).
    UPDATE public.service_coverages SET status = 'active'
    WHERE origin = 'manual' AND status = 'scheduled' AND starts_on <= CURRENT_DATE;
    GET DIAGNOSTICS v_status_changes = ROW_COUNT;

    FOR v_c IN
        UPDATE public.service_coverages SET status = 'expired'
        WHERE origin = 'manual' AND status IN ('active', 'scheduled', 'paused') AND ends_on < CURRENT_DATE
        RETURNING *
    LOOP
        v_status_changes := v_status_changes + 1;
        PERFORM public.service_coverage_log_event(v_c.id, 'expired',
            CASE v_c.coverage_type WHEN 'warranty' THEN 'Garantía vencida' ELSE 'Mantenimiento vencido' END, NULL, '{}'::jsonb);
        PERFORM public.notify_workers(v_c.responsible_worker_id, 'service_coverage.manage', 'service_coverage',
            CASE v_c.coverage_type WHEN 'warranty' THEN 'Garantía vencida' ELSE 'Mantenimiento vencido' END,
            '«' || v_c.title || '» terminó el ' || to_char(v_c.ends_on, 'DD/MM/YYYY') || '.',
            jsonb_build_object('coverage_id', v_c.id, 'event', 'coverage_expired'));
        v_notices := v_notices + 1;
    END LOOP;

    FOR v_c IN SELECT * FROM public.service_coverages WHERE status NOT IN ('cancelled', 'completed', 'expired') LOOP
        PERFORM public.ensure_service_coverage_periods(v_c.id);

        -- Avisos de fin de vigencia (30 y 7 días), una sola vez cada uno.
        IF v_c.ends_on IS NOT NULL AND v_c.ends_on >= CURRENT_DATE THEN
            v_days := v_c.ends_on - CURRENT_DATE;
            v_kind := CASE WHEN v_days <= 7 THEN 'expiry_notice_7' WHEN v_days <= 30 THEN 'expiry_notice_30' END;
            IF v_kind IS NOT NULL AND NOT EXISTS (
                SELECT 1 FROM public.service_coverage_events e WHERE e.coverage_id = v_c.id AND e.event_type = v_kind
                  AND (e.data ->> 'ends_on')::date = v_c.ends_on) THEN
                PERFORM public.service_coverage_log_event(v_c.id, v_kind,
                    CASE v_c.coverage_type WHEN 'warranty' THEN 'Garantía' ELSE 'Mantenimiento' END || ' a ' || v_days || ' días de terminar',
                    NULL, jsonb_build_object('ends_on', v_c.ends_on, 'days', v_days));
                PERFORM public.notify_workers(v_c.responsible_worker_id, 'service_coverage.manage', 'service_coverage',
                    CASE v_c.coverage_type WHEN 'warranty' THEN 'Garantía próxima a finalizar' ELSE 'Mantenimiento próximo a finalizar' END,
                    '«' || v_c.title || '» termina el ' || to_char(v_c.ends_on, 'DD/MM/YYYY') || ' (' || v_days || ' días).',
                    jsonb_build_object('coverage_id', v_c.id, 'event', v_kind));
                v_notices := v_notices + 1;
            END IF;
        END IF;

        -- Consumo del periodo en curso (80 % y 100 %), una vez por periodo.
        IF v_c.allowance_model IN ('hours_per_period', 'hours_pool') THEN
            SELECT public.service_coverage_period_usage(sp.id) INTO v_usage
            FROM public.service_coverage_periods sp
            WHERE sp.coverage_id = v_c.id AND CURRENT_DATE BETWEEN sp.period_start AND sp.period_end
            ORDER BY sp.period_start DESC LIMIT 1;
            IF v_usage IS NOT NULL AND COALESCE((v_usage ->> 'allowance_hours')::numeric, 0) + COALESCE((v_usage ->> 'carried_over_hours')::numeric, 0) > 0 THEN
                v_pct := ((v_usage ->> 'minutes_counted')::numeric / 60.0)
                         / ((v_usage ->> 'allowance_hours')::numeric + (v_usage ->> 'carried_over_hours')::numeric);
                v_kind := CASE WHEN v_pct >= 1 THEN 'allowance_100' WHEN v_pct >= 0.8 THEN 'allowance_80' END;
                IF v_kind IS NOT NULL AND NOT EXISTS (
                    SELECT 1 FROM public.service_coverage_events e WHERE e.coverage_id = v_c.id AND e.event_type = v_kind
                      AND e.data ->> 'period_start' = v_usage ->> 'period_start') THEN
                    v_label := CASE v_kind WHEN 'allowance_100' THEN 'Horas incluidas agotadas' ELSE 'Horas incluidas al 80 %' END;
                    PERFORM public.service_coverage_log_event(v_c.id, v_kind, v_label, NULL,
                        jsonb_build_object('period_start', v_usage ->> 'period_start', 'pct', round(v_pct * 100)));
                    PERFORM public.notify_workers(v_c.responsible_worker_id, 'service_coverage.manage', 'service_coverage',
                        v_label, '«' || v_c.title || '»: ' || round(v_pct * 100) || ' % consumido en el periodo actual.',
                        jsonb_build_object('coverage_id', v_c.id, 'event', v_kind));
                    v_notices := v_notices + 1;
                END IF;
            END IF;
        END IF;
    END LOOP;
    RETURN jsonb_build_object('status_changes', v_status_changes, 'notices', v_notices);
END;
$$;

-- ---------------------------------------------------------------------
-- 14. Alta de coberturas para los contratos existentes (datos reales)
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_id uuid;
BEGIN
    FOR v_id IN SELECT id FROM public.maintenance_contracts ORDER BY created_at LOOP
        PERFORM public.sync_service_coverage_from_contract(v_id);
    END LOOP;
END;
$$;

-- ---------------------------------------------------------------------
-- 15. Grants
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.service_coverage_log_event(uuid, text, text, text, jsonb, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ensure_service_coverage_periods(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.sync_service_coverage_from_contract(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_sync_service_coverage_from_contract() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.service_coverage_period_usage(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.service_coverage_summary(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.service_coverage_daily_tick() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_service_coverage_item() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_service_coverage_project() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_project_task_coverage_links() FROM PUBLIC, anon, authenticated;

DO $$
DECLARE
    f text;
BEGIN
    FOREACH f IN ARRAY ARRAY[
        'public.get_service_coverage_overview()',
        'public.get_service_coverage_detail(uuid)',
        'public.get_service_coverage_options()',
        'public.get_automation_coverages(uuid)',
        'public.create_service_coverage(text, uuid, text, date, date, uuid, uuid, text, text, uuid, text, text, numeric, integer, text, boolean, text, text, text, uuid[])',
        'public.update_service_coverage(uuid, text, text, text, date, date, text, text, uuid, uuid, boolean, text, text, numeric, integer, text, boolean, text, text, text)',
        'public.add_service_coverage_item(uuid, text, uuid, uuid, text, text, date, date)',
        'public.remove_service_coverage_item(uuid)',
        'public.set_service_coverage_worker(uuid, uuid, text, boolean)',
        'public.create_coverage_task(uuid, text, text, text, uuid, uuid, uuid, uuid, text, timestamptz, uuid)',
        'public.update_coverage_task_details(uuid, text, text, date, uuid)',
        'public.log_work_time(uuid, date, integer, text, text, uuid, uuid, uuid, boolean)',
        'public.void_work_time(uuid, text)',
        'public.service_coverage_lifecycle(text, date, date, date)',
        'public.service_coverage_period_step(text)'
    ] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
    END LOOP;
END;
$$;

-- ---------------------------------------------------------------------
-- 16. pg_cron: diario a las 06:05 UTC
-- ---------------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'modira-service-coverage-daily') THEN
        PERFORM cron.unschedule('modira-service-coverage-daily');
    END IF;
    PERFORM cron.schedule('modira-service-coverage-daily', '5 6 * * *', 'SELECT public.service_coverage_daily_tick();');
END;
$$;

COMMIT;
