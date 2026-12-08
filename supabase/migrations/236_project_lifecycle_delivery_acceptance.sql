-- =============================================================================
-- 236 · Ciclo de vida del proyecto, entrega y aceptación, incidencias de entrega,
--       modalidad de hosting y cierres.
-- PROMPT_automatizaciones_cliente.md, Fase 1, puntos 1.7 a 1.10, con las decisiones
-- de Adrián sobre el análisis 1.6 (docs/propuestas/ciclo-de-vida-proyecto.md).
--
-- Pendiente → Activo («En curso») ⇄ Pausado → Entregado → Aprobación pendiente
--   → Aprobado → En servicio (237) → Completado (Dirección, tipo de cierre)
--
-- Aditiva: no cambia el estado de ningún proyecto existente. Los proyectos que hoy
-- están en Entregado o Completado se quedan como están y Dirección decide uno a uno
-- con resolve_legacy_project.
-- Reversión: docs/propuestas/reversion-236-237.md
-- =============================================================================
BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Estados y columnas
-- -----------------------------------------------------------------------------
ALTER TABLE public.projects DROP CONSTRAINT IF EXISTS projects_estado_check;
ALTER TABLE public.projects ADD CONSTRAINT projects_estado_check CHECK (estado IN (
    'Pendiente', 'Activo', 'Pausado', 'Entregado', 'Aprobación pendiente', 'Aprobado', 'En servicio', 'Completado'));

ALTER TABLE public.projects
    ADD COLUMN IF NOT EXISTS delivered_at timestamptz,
    ADD COLUMN IF NOT EXISTS delivered_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS approved_at timestamptz,
    ADD COLUMN IF NOT EXISTS approval_method text,
    ADD COLUMN IF NOT EXISTS approved_by_user_id uuid,
    ADD COLUMN IF NOT EXISTS approved_by_worker_id uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS in_service_at timestamptz,
    ADD COLUMN IF NOT EXISTS in_service_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS closure_type text,
    ADD COLUMN IF NOT EXISTS closed_at timestamptz,
    ADD COLUMN IF NOT EXISTS closed_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS hosting_tier text,
    ADD COLUMN IF NOT EXISTS hosting_tier_set_at timestamptz,
    ADD COLUMN IF NOT EXISTS hosting_tier_set_by uuid REFERENCES public.workers(id) ON DELETE SET NULL;

DO $$ BEGIN
    ALTER TABLE public.projects ADD CONSTRAINT projects_approval_method_check
        CHECK (approval_method IS NULL OR approval_method IN ('client', 'automatic', 'direction_legacy', 'direction_real_use'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
    ALTER TABLE public.projects ADD CONSTRAINT projects_closure_type_check
        CHECK (closure_type IS NULL OR closure_type IN ('finished', 'cancelled'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
    ALTER TABLE public.projects ADD CONSTRAINT projects_hosting_tier_check
        CHECK (hosting_tier IS NULL OR hosting_tier IN ('none', 'basic', 'professional', 'advanced'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE INDEX IF NOT EXISTS projects_delivered_by_idx ON public.projects (delivered_by) WHERE delivered_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS projects_approved_by_worker_idx ON public.projects (approved_by_worker_id) WHERE approved_by_worker_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS projects_in_service_by_idx ON public.projects (in_service_by) WHERE in_service_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS projects_closed_by_idx ON public.projects (closed_by) WHERE closed_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS projects_hosting_tier_set_by_idx ON public.projects (hosting_tier_set_by) WHERE hosting_tier_set_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS projects_estado_idx ON public.projects (estado);

COMMENT ON COLUMN public.projects.approval_method IS 'client (el cliente acepta), automatic (vence el plazo sin incidencias), direction_legacy (proyecto anterior al ciclo, aprobado por Dirección), direction_real_use (Dirección registra que el cliente ya lo usa en su actividad real).';
COMMENT ON COLUMN public.projects.approved_by_user_id IS 'Usuario cliente (auth.users.id) que aceptó la entrega, si la aceptó expresamente.';
COMMENT ON COLUMN public.projects.closure_type IS 'Al pasar a Completado: finished (terminado) o cancelled (cancelado). NULL en los Completado anteriores a la 236.';
COMMENT ON COLUMN public.projects.hosting_tier IS 'Modalidad de hosting del proyecto: none, basic (Hosting Básico), professional (Hosting Profesional), advanced (Hosting Avanzado). La fija una vez un trabajador con projects.update; después solo Dirección (2 cambios por día). Solo por set_project_hosting_tier.';

-- -----------------------------------------------------------------------------
-- 2. Transiciones (trigger) y registro en activity_log
-- -----------------------------------------------------------------------------
-- Las RPC autorizadas ponen modira.project_transition (y el motivo en
-- modira.project_transition_reason) solo durante su UPDATE y lo limpian después.
CREATE OR REPLACE FUNCTION public.project_set_transition(p_kind text, p_reason text DEFAULT NULL)
RETURNS void
LANGUAGE sql
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT set_config('modira.project_transition', COALESCE(p_kind, ''), true),
           set_config('modira.project_transition_reason', COALESCE(left(p_reason, 2000), ''), true);
$$;
REVOKE ALL ON FUNCTION public.project_set_transition(text, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.projects_enforce_lifecycle()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_kind text := COALESCE(current_setting('modira.project_transition', true), '');
    v_ok boolean := false;
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.estado IS DISTINCT FROM 'Pendiente' THEN
            RAISE EXCEPTION 'Un proyecto nuevo empieza siempre en Pendiente' USING ERRCODE = '23514';
        END IF;
        IF NEW.delivered_at IS NOT NULL OR NEW.approved_at IS NOT NULL OR NEW.approval_method IS NOT NULL
           OR NEW.in_service_at IS NOT NULL OR NEW.closure_type IS NOT NULL OR NEW.closed_at IS NOT NULL
           OR NEW.hosting_tier IS NOT NULL THEN
            RAISE EXCEPTION 'Los datos de entrega, aprobación, servicio, cierre y hosting se fijan con sus acciones' USING ERRCODE = '42501';
        END IF;
        RETURN NEW;
    END IF;

    -- Columnas del ciclo: solo con una transición autorizada en curso.
    IF (NEW.delivered_at, NEW.delivered_by, NEW.approved_at, NEW.approval_method, NEW.approved_by_user_id,
        NEW.approved_by_worker_id, NEW.in_service_at, NEW.in_service_by, NEW.closure_type, NEW.closed_at, NEW.closed_by)
       IS DISTINCT FROM
       (OLD.delivered_at, OLD.delivered_by, OLD.approved_at, OLD.approval_method, OLD.approved_by_user_id,
        OLD.approved_by_worker_id, OLD.in_service_at, OLD.in_service_by, OLD.closure_type, OLD.closed_at, OLD.closed_by)
       AND v_kind NOT IN ('deliver', 'accept', 'reopen', 'activate', 'complete', 'legacy') THEN
        RAISE EXCEPTION 'Los datos de entrega, aprobación, servicio y cierre solo cambian con sus acciones' USING ERRCODE = '42501';
    END IF;
    IF (NEW.hosting_tier, NEW.hosting_tier_set_at, NEW.hosting_tier_set_by)
       IS DISTINCT FROM (OLD.hosting_tier, OLD.hosting_tier_set_at, OLD.hosting_tier_set_by)
       AND v_kind <> 'hosting_tier' THEN
        RAISE EXCEPTION 'La modalidad de hosting solo cambia con set_project_hosting_tier' USING ERRCODE = '42501';
    END IF;

    IF NEW.estado IS NOT DISTINCT FROM OLD.estado THEN
        RETURN NEW;
    END IF;

    v_ok := CASE
        -- Desarrollo: update_project_by_worker y publicación de alcance (163).
        WHEN OLD.estado = 'Pendiente' AND NEW.estado = 'Activo' THEN true
        WHEN OLD.estado = 'Activo' AND NEW.estado = 'Pausado' THEN true
        WHEN OLD.estado = 'Pausado' AND NEW.estado = 'Activo' THEN true
        -- Entrega: Activo → Entregado → Aprobación pendiente en la misma transacción.
        WHEN OLD.estado = 'Activo' AND NEW.estado = 'Entregado' THEN v_kind = 'deliver'
        WHEN OLD.estado = 'Entregado' AND NEW.estado = 'Aprobación pendiente' THEN v_kind = 'deliver'
        WHEN OLD.estado = 'Aprobación pendiente' AND NEW.estado = 'Aprobado' THEN v_kind = 'accept'
        WHEN OLD.estado = 'Aprobación pendiente' AND NEW.estado = 'Activo' THEN v_kind = 'reopen'
        WHEN OLD.estado = 'Aprobado' AND NEW.estado = 'En servicio' THEN v_kind = 'activate'
        WHEN NEW.estado = 'Completado' AND OLD.estado IN ('Pendiente', 'Activo', 'Pausado', 'Aprobado', 'En servicio', 'Entregado')
            THEN v_kind = 'complete'
        -- Proyectos anteriores al ciclo: Entregado, o Completado sin tipo de cierre.
        WHEN NEW.estado = 'Aprobado' AND (OLD.estado = 'Entregado' OR (OLD.estado = 'Completado' AND OLD.closure_type IS NULL))
            THEN v_kind = 'legacy'
        ELSE false
    END;
    IF NOT v_ok THEN
        RAISE EXCEPTION 'Transición de estado no permitida: % → %', OLD.estado, NEW.estado USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.projects_enforce_lifecycle() FROM PUBLIC, anon, authenticated;

-- El trigger de 1xx solo deja cambiar el estado a un trabajador activo. La aceptación
-- del cliente y la aceptación automática (pg_cron, sin usuario) pasan por una RPC
-- autorizada que marca la transición; projects_enforce_lifecycle sigue decidiendo.
CREATE OR REPLACE FUNCTION public.enforce_project_status_worker_only()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF COALESCE(public.current_user_is_worker(), false) THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.estado IS DISTINCT FROM 'Pendiente' THEN
            RAISE EXCEPTION 'Solo un trabajador puede crear un proyecto en un estado distinto de Pendiente.' USING ERRCODE = '42501';
        END IF;
        RETURN NEW;
    END IF;
    IF OLD.estado IS DISTINCT FROM NEW.estado
       AND COALESCE(current_setting('modira.project_transition', true), '') NOT IN ('accept') THEN
        RAISE EXCEPTION 'Solo un trabajador activo puede cambiar el estado del proyecto.' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS projects_enforce_lifecycle ON public.projects;
CREATE TRIGGER projects_enforce_lifecycle
    BEFORE INSERT OR UPDATE ON public.projects
    FOR EACH ROW EXECUTE FUNCTION public.projects_enforce_lifecycle();

CREATE OR REPLACE FUNCTION public.projects_log_status_transition()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
    VALUES (auth.uid(), NEW.company_id, 'project.status_changed', 'project', NEW.id,
            'Estado del proyecto: ' || OLD.estado || ' → ' || NEW.estado,
            jsonb_build_object(
                'from', OLD.estado, 'to', NEW.estado,
                'via', NULLIF(current_setting('modira.project_transition', true), ''),
                'reason', NULLIF(current_setting('modira.project_transition_reason', true), ''),
                'worker_id', public.current_worker_id()));
    RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.projects_log_status_transition() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS projects_log_status_transition ON public.projects;
CREATE TRIGGER projects_log_status_transition
    AFTER UPDATE OF estado ON public.projects
    FOR EACH ROW WHEN (OLD.estado IS DISTINCT FROM NEW.estado)
    EXECUTE FUNCTION public.projects_log_status_transition();

-- update_project_by_worker: misma firma; ya no acepta los estados que tienen acción
-- propia y no delega en la versión legacy_113 (que aceptaba cualquier salto).
CREATE OR REPLACE FUNCTION public.update_project_by_worker(
    p_project_id uuid,
    p_nombre text DEFAULT NULL,
    p_estado text DEFAULT NULL,
    p_descripcion text DEFAULT NULL
)
RETURNS public.projects
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old public.projects;
    v_project public.projects;
    v_estado text := NULLIF(btrim(COALESCE(p_estado, '')), '');
BEGIN
    PERFORM public.require_current_worker_permission('projects.update');
    SELECT * INTO v_old FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;

    IF v_estado IS NOT NULL AND v_estado IS DISTINCT FROM v_old.estado THEN
        IF v_estado NOT IN ('Pendiente', 'Activo', 'Pausado', 'Entregado', 'Aprobación pendiente', 'Aprobado', 'En servicio', 'Completado') THEN
            RAISE EXCEPTION 'Estado de proyecto no válido: %', v_estado;
        END IF;
        IF v_estado IN ('Entregado', 'Aprobación pendiente') THEN
            RAISE EXCEPTION 'Para entregar el proyecto usa la acción «Entregar»';
        ELSIF v_estado = 'Aprobado' THEN
            RAISE EXCEPTION 'El proyecto pasa a Aprobado cuando el cliente acepta la entrega o vence el plazo de aceptación';
        ELSIF v_estado = 'En servicio' THEN
            RAISE EXCEPTION 'Solo Dirección activa el servicio, con la acción «Activar servicio»';
        ELSIF v_estado = 'Completado' THEN
            RAISE EXCEPTION 'Solo Dirección completa un proyecto, con la acción «Marcar como completado»';
        ELSIF v_old.estado = 'Aprobación pendiente' AND v_estado = 'Activo' THEN
            RAISE EXCEPTION 'Para rehacer la entrega usa la acción «Reabrir para cambios»';
        END IF;
    ELSE
        v_estado := NULL;
    END IF;
    IF p_nombre IS NOT NULL AND btrim(p_nombre) = '' THEN
        RAISE EXCEPTION 'El nombre del proyecto no puede estar vacío';
    END IF;

    UPDATE public.projects SET
        nombre = CASE WHEN p_nombre IS NULL THEN nombre ELSE btrim(p_nombre) END,
        estado = COALESCE(v_estado, estado),
        descripcion = CASE WHEN p_descripcion IS NULL THEN descripcion ELSE NULLIF(btrim(p_descripcion), '') END,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_project_id
    RETURNING * INTO v_project;
    RETURN v_project;
END;
$$;
REVOKE ALL ON FUNCTION public.update_project_by_worker(uuid, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_project_by_worker(uuid, text, text, text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 3. Días hábiles (Europe/Madrid)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.business_holidays (
    day date PRIMARY KEY,
    description text NOT NULL CHECK (char_length(btrim(description)) BETWEEN 1 AND 200),
    created_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS business_holidays_created_by_idx ON public.business_holidays (created_by);
ALTER TABLE public.business_holidays ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS business_holidays_worker_select ON public.business_holidays;
CREATE POLICY business_holidays_worker_select ON public.business_holidays
    FOR SELECT TO authenticated USING (public.current_user_is_worker());
REVOKE ALL ON public.business_holidays FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.business_holidays TO authenticated;
GRANT ALL ON public.business_holidays TO service_role;
COMMENT ON TABLE public.business_holidays IS 'Festivos nacionales de España que no cuentan como días hábiles en los plazos de aceptación. Los mantiene Dirección (set_business_holiday / delete_business_holiday). Revisar cada año con el BOE.';

-- Festivos nacionales comunes (no sustituibles por las comunidades autónomas).
INSERT INTO public.business_holidays (day, description) VALUES
    ('2026-01-01', 'Año Nuevo'), ('2026-01-06', 'Epifanía del Señor'), ('2026-04-03', 'Viernes Santo'),
    ('2026-05-01', 'Fiesta del Trabajo'), ('2026-08-15', 'Asunción de la Virgen'), ('2026-10-12', 'Fiesta Nacional de España'),
    ('2026-11-01', 'Todos los Santos'), ('2026-12-06', 'Día de la Constitución'), ('2026-12-08', 'Inmaculada Concepción'),
    ('2026-12-25', 'Natividad del Señor'),
    ('2027-01-01', 'Año Nuevo'), ('2027-01-06', 'Epifanía del Señor'), ('2027-03-26', 'Viernes Santo'),
    ('2027-05-01', 'Fiesta del Trabajo'), ('2027-08-15', 'Asunción de la Virgen'), ('2027-10-12', 'Fiesta Nacional de España'),
    ('2027-11-01', 'Todos los Santos'), ('2027-12-06', 'Día de la Constitución'), ('2027-12-08', 'Inmaculada Concepción'),
    ('2027-12-25', 'Natividad del Señor')
ON CONFLICT (day) DO NOTHING;

CREATE OR REPLACE FUNCTION public.madrid_today()
RETURNS date LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp'
AS $$ SELECT (now() AT TIME ZONE 'Europe/Madrid')::date; $$;
GRANT EXECUTE ON FUNCTION public.madrid_today() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.is_business_day(p_day date)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT extract(isodow FROM p_day) < 6 AND NOT EXISTS (SELECT 1 FROM public.business_holidays h WHERE h.day = p_day);
$$;

-- Fecha que queda p_days días hábiles después de p_from (p_from no cuenta).
CREATE OR REPLACE FUNCTION public.add_business_days(p_from date, p_days integer)
RETURNS date LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_day date := p_from;
    v_count integer := 0;
BEGIN
    IF p_from IS NULL OR p_days IS NULL OR p_days < 0 OR p_days > 366 THEN
        RAISE EXCEPTION 'Número de días hábiles no válido';
    END IF;
    WHILE v_count < p_days LOOP
        v_day := v_day + 1;
        IF public.is_business_day(v_day) THEN v_count := v_count + 1; END IF;
    END LOOP;
    RETURN v_day;
END;
$$;

-- Días hábiles en el intervalo cerrado [p_from, p_to].
CREATE OR REPLACE FUNCTION public.business_days_between(p_from date, p_to date)
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT CASE WHEN p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN 0
                ELSE (SELECT count(*)::int FROM generate_series(p_from, p_to, interval '1 day') g(d) WHERE public.is_business_day(g.d::date)) END;
$$;
REVOKE ALL ON FUNCTION public.is_business_day(date), public.add_business_days(date, integer), public.business_days_between(date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_business_day(date), public.add_business_days(date, integer), public.business_days_between(date, date) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.set_business_holiday(p_day date, p_description text)
RETURNS public.business_holidays LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE v_row public.business_holidays;
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección mantiene los festivos' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('holidays:write:' || auth.uid()::text, 60, 3600);
    IF p_day IS NULL OR p_day < DATE '2020-01-01' OR p_day > DATE '2100-12-31' THEN RAISE EXCEPTION 'Fecha no válida'; END IF;
    INSERT INTO public.business_holidays (day, description, created_by)
    VALUES (p_day, btrim(p_description), public.current_worker_id())
    ON CONFLICT (day) DO UPDATE SET description = EXCLUDED.description
    RETURNING * INTO v_row;
    RETURN v_row;
END;
$$;
CREATE OR REPLACE FUNCTION public.delete_business_holiday(p_day date)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección mantiene los festivos' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('holidays:write:' || auth.uid()::text, 60, 3600);
    DELETE FROM public.business_holidays WHERE day = p_day;
END;
$$;
REVOKE ALL ON FUNCTION public.set_business_holiday(date, text), public.delete_business_holiday(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_business_holiday(date, text), public.delete_business_holiday(date) TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. Notificaciones al cliente con deduplicación
-- -----------------------------------------------------------------------------
CREATE UNIQUE INDEX IF NOT EXISTS notifications_dedup_key_uidx
    ON public.notifications (user_id, (metadata ->> 'dedup_key'))
    WHERE metadata ? 'dedup_key';

-- Avisa a los usuarios cliente activos de la empresa del proyecto (o a su titular si
-- no tiene empresa). La misma clave no se envía dos veces a la misma persona.
CREATE OR REPLACE FUNCTION public.notify_project_client_users(
    p_project_id uuid, p_title text, p_message text, p_metadata jsonb, p_dedup_key text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_count integer;
BEGIN
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id;
    IF NOT FOUND THEN RETURN 0; END IF;
    INSERT INTO public.notifications (user_id, project_id, tipo, titulo, mensaje, metadata)
    SELECT DISTINCT pr.id, p_project_id, 'project_update', left(p_title, 200), left(p_message, 2000),
           COALESCE(p_metadata, '{}'::jsonb) || jsonb_build_object('project_id', p_project_id, 'dedup_key', p_dedup_key)
    FROM public.profiles pr
    WHERE pr.status = 'active'
      AND NOT EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = pr.id)
      AND ((v_project.company_id IS NOT NULL AND pr.company_id = v_project.company_id)
           OR (v_project.company_id IS NULL AND pr.id = v_project.user_id))
    ON CONFLICT (user_id, (metadata ->> 'dedup_key')) WHERE metadata ? 'dedup_key' DO NOTHING;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;
REVOKE ALL ON FUNCTION public.notify_project_client_users(uuid, text, text, jsonb, text) FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 5. Ciclos de aceptación de la entrega
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.project_delivery_acceptances (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id uuid NOT NULL REFERENCES public.projects(id) ON DELETE CASCADE,
    company_id uuid REFERENCES public.companies(id) ON DELETE SET NULL,
    delivery_number integer NOT NULL CHECK (delivery_number >= 1),
    review_scope text NOT NULL DEFAULT 'full' CHECK (review_scope IN ('full', 'correction')),
    review_subject text CHECK (review_subject IS NULL OR char_length(review_subject) <= 4000),
    previous_acceptance_id uuid REFERENCES public.project_delivery_acceptances(id) ON DELETE SET NULL,
    scope_version_id uuid REFERENCES public.project_scope_versions(id) ON DELETE SET NULL,
    delivered_at timestamptz NOT NULL,
    delivered_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    delivery_note text CHECK (delivery_note IS NULL OR char_length(delivery_note) <= 2000),
    opened_at timestamptz NOT NULL DEFAULT now(),
    review_business_days integer NOT NULL CHECK (review_business_days BETWEEN 1 AND 60),
    deadline_on date NOT NULL,
    deadline_at timestamptz NOT NULL,
    status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'paused', 'accepted', 'auto_accepted', 'superseded')),
    paused_at timestamptz,
    remaining_business_days_at_pause integer CHECK (remaining_business_days_at_pause IS NULL OR remaining_business_days_at_pause >= 0),
    resumed_at timestamptz,
    decided_at timestamptz,
    accepted_by_user_id uuid,
    accepted_by_worker_id uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    acceptance_method text CHECK (acceptance_method IS NULL OR acceptance_method IN ('client', 'automatic', 'direction_real_use')),
    auto_reason text CHECK (auto_reason IS NULL OR char_length(auto_reason) <= 1000),
    decision_reason text CHECK (decision_reason IS NULL OR char_length(decision_reason) <= 2000),
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT project_delivery_acceptances_decided CHECK ((status IN ('pending', 'paused')) = (decided_at IS NULL)),
    CONSTRAINT project_delivery_acceptances_method CHECK ((status IN ('accepted', 'auto_accepted')) = (acceptance_method IS NOT NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS project_delivery_acceptances_one_open
    ON public.project_delivery_acceptances (project_id) WHERE status IN ('pending', 'paused');
CREATE INDEX IF NOT EXISTS project_delivery_acceptances_project_idx ON public.project_delivery_acceptances (project_id, created_at DESC);
CREATE INDEX IF NOT EXISTS project_delivery_acceptances_due_idx ON public.project_delivery_acceptances (deadline_at) WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS project_delivery_acceptances_company_idx ON public.project_delivery_acceptances (company_id);
CREATE INDEX IF NOT EXISTS project_delivery_acceptances_prev_idx ON public.project_delivery_acceptances (previous_acceptance_id);
CREATE INDEX IF NOT EXISTS project_delivery_acceptances_scope_idx ON public.project_delivery_acceptances (scope_version_id);
CREATE INDEX IF NOT EXISTS project_delivery_acceptances_delivered_by_idx ON public.project_delivery_acceptances (delivered_by);
CREATE INDEX IF NOT EXISTS project_delivery_acceptances_accepted_by_worker_idx ON public.project_delivery_acceptances (accepted_by_worker_id);

ALTER TABLE public.project_delivery_acceptances ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS project_delivery_acceptances_worker_select ON public.project_delivery_acceptances;
CREATE POLICY project_delivery_acceptances_worker_select ON public.project_delivery_acceptances
    FOR SELECT TO authenticated
    USING (public.current_user_is_worker() AND public.current_worker_has_permission('projects.read'));
DROP POLICY IF EXISTS project_delivery_acceptances_client_select ON public.project_delivery_acceptances;
CREATE POLICY project_delivery_acceptances_client_select ON public.project_delivery_acceptances
    FOR SELECT TO authenticated
    USING (public.current_user_is_active() AND NOT public.current_user_is_worker_account()
           AND company_id IS NOT NULL AND company_id = public.current_user_company_id());
REVOKE ALL ON public.project_delivery_acceptances FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.project_delivery_acceptances TO authenticated;
GRANT ALL ON public.project_delivery_acceptances TO service_role;
COMMENT ON TABLE public.project_delivery_acceptances IS 'Un registro por periodo de revisión de una entrega. full = entrega completa; correction = nuevo periodo limitado a lo corregido tras resolver incidencias. Escritura solo por RPC.';

-- Abre un periodo de revisión y avisa al cliente.
CREATE OR REPLACE FUNCTION public.delivery_open_review_cycle(
    p_project public.projects, p_delivery_number integer, p_scope text, p_subject text,
    p_previous uuid, p_business_days integer, p_note text, p_delivered_at timestamptz, p_delivered_by uuid)
RETURNS public.project_delivery_acceptances
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_today date := public.madrid_today();
    v_deadline date := public.add_business_days(v_today, p_business_days);
    v_row public.project_delivery_acceptances;
BEGIN
    INSERT INTO public.project_delivery_acceptances (
        project_id, company_id, delivery_number, review_scope, review_subject, previous_acceptance_id, scope_version_id,
        delivered_at, delivered_by, delivery_note, review_business_days, deadline_on, deadline_at)
    VALUES (
        p_project.id, p_project.company_id, p_delivery_number, p_scope, left(p_subject, 4000), p_previous,
        (SELECT v.id FROM public.project_scope_versions v WHERE v.project_id = p_project.id AND v.is_current LIMIT 1),
        p_delivered_at, p_delivered_by, left(p_note, 2000), p_business_days, v_deadline,
        (v_deadline + time '23:59') AT TIME ZONE 'Europe/Madrid')
    RETURNING * INTO v_row;

    PERFORM public.notify_project_client_users(p_project.id,
        CASE WHEN p_scope = 'correction' THEN 'Revisa las correcciones de «' || p_project.nombre || '»'
             ELSE 'Entrega lista para revisar: «' || p_project.nombre || '»' END,
        CASE WHEN p_scope = 'correction'
             THEN 'Hemos corregido lo que nos indicaste. Revisa solo lo corregido antes del ' || to_char(v_deadline, 'DD/MM/YYYY')
                  || '. Si no nos indicas ningún problema antes de esa fecha, daremos la entrega por aceptada.'
             ELSE 'Revisa la entrega antes del ' || to_char(v_deadline, 'DD/MM/YYYY')
                  || '. Si no nos indicas ningún problema antes de esa fecha, daremos la entrega por aceptada.' END,
        jsonb_build_object('event', 'project_delivery_review_opened', 'acceptance_id', v_row.id, 'deadline_on', v_deadline),
        'delivery_review_opened:' || v_row.id);
    RETURN v_row;
END;
$$;
REVOKE ALL ON FUNCTION public.delivery_open_review_cycle(public.projects, integer, text, text, uuid, integer, text, timestamptz, uuid) FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 6. Soporte: incidencias de entrega integradas en support_tickets
-- -----------------------------------------------------------------------------
ALTER TABLE public.support_tickets
    ADD COLUMN IF NOT EXISTS project_id uuid REFERENCES public.projects(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS category text NOT NULL DEFAULT 'general',
    ADD COLUMN IF NOT EXISTS automation_id uuid REFERENCES public.automations(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS delivery_acceptance_id uuid REFERENCES public.project_delivery_acceptances(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS resolution text,
    ADD COLUMN IF NOT EXISTS resolution_type text,
    ADD COLUMN IF NOT EXISTS resolved_at timestamptz,
    ADD COLUMN IF NOT EXISTS resolved_by uuid REFERENCES public.workers(id) ON DELETE SET NULL;
DO $$ BEGIN
    ALTER TABLE public.support_tickets ADD CONSTRAINT support_tickets_category_check
        CHECK (category IN ('general', 'delivery_incident', 'automation'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
    ALTER TABLE public.support_tickets ADD CONSTRAINT support_tickets_resolution_type_check
        CHECK (resolution_type IS NULL OR resolution_type IN ('resolved', 'withdrawn_by_client'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
    ALTER TABLE public.support_tickets ADD CONSTRAINT support_tickets_resolution_length_check
        CHECK (resolution IS NULL OR char_length(resolution) <= 2000);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
    ALTER TABLE public.support_tickets ADD CONSTRAINT support_tickets_delivery_links_check
        CHECK (category <> 'delivery_incident' OR (project_id IS NOT NULL AND delivery_acceptance_id IS NOT NULL));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE INDEX IF NOT EXISTS support_tickets_project_idx ON public.support_tickets (project_id) WHERE project_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS support_tickets_automation_idx ON public.support_tickets (automation_id) WHERE automation_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS support_tickets_acceptance_idx ON public.support_tickets (delivery_acceptance_id) WHERE delivery_acceptance_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS support_tickets_resolved_by_idx ON public.support_tickets (resolved_by) WHERE resolved_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS support_tickets_category_idx ON public.support_tickets (category, estado);

-- Incidencias de entrega abiertas de un proyecto.
CREATE OR REPLACE FUNCTION public.project_open_delivery_incidents(p_project_id uuid)
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT count(*)::int FROM public.support_tickets t
    WHERE t.project_id = p_project_id AND t.category = 'delivery_incident' AND t.estado <> 'cerrado';
$$;
REVOKE ALL ON FUNCTION public.project_open_delivery_incidents(uuid) FROM PUBLIC, anon, authenticated;


CREATE TABLE IF NOT EXISTS public.support_ticket_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ticket_id uuid NOT NULL REFERENCES public.support_tickets(id) ON DELETE CASCADE,
    author_type text NOT NULL CHECK (author_type IN ('client', 'worker', 'system')),
    author_user_id uuid,
    event_type text NOT NULL CHECK (event_type IN ('comment', 'status_change', 'resolution')),
    body text NOT NULL CHECK (char_length(btrim(body)) BETWEEN 1 AND 5000),
    visible_to_client boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS support_ticket_events_ticket_idx ON public.support_ticket_events (ticket_id, created_at);
ALTER TABLE public.support_ticket_events ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS support_ticket_events_worker_select ON public.support_ticket_events;
CREATE POLICY support_ticket_events_worker_select ON public.support_ticket_events
    FOR SELECT TO authenticated
    USING (public.current_user_is_worker() AND public.current_worker_has_permission('support.read'));
DROP POLICY IF EXISTS support_ticket_events_client_select ON public.support_ticket_events;
CREATE POLICY support_ticket_events_client_select ON public.support_ticket_events
    FOR SELECT TO authenticated
    USING (visible_to_client AND public.current_user_is_active() AND NOT public.current_user_is_worker_account()
           AND EXISTS (SELECT 1 FROM public.support_tickets t WHERE t.id = ticket_id
                       AND ((t.company_id IS NOT NULL AND t.company_id = public.current_user_company_id())
                            OR (t.company_id IS NULL AND t.user_id = auth.uid()))));
REVOKE ALL ON public.support_ticket_events FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.support_ticket_events TO authenticated;
GRANT ALL ON public.support_ticket_events TO service_role;
COMMENT ON TABLE public.support_ticket_events IS 'Seguimiento de una solicitud de soporte. visible_to_client = false para notas internas. Escritura solo por RPC.';

-- El cliente ya no inserta directamente: solo con create_support_ticket.
DROP POLICY IF EXISTS support_tickets_client_insert ON public.support_tickets;
REVOKE INSERT ON public.support_tickets FROM authenticated, anon;

CREATE OR REPLACE FUNCTION public.create_support_ticket(p_titulo text, p_descripcion text)
RETURNS public.support_tickets
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_ticket public.support_tickets;
    v_title text := btrim(COALESCE(p_titulo, ''));
    v_desc text := btrim(COALESCE(p_descripcion, ''));
BEGIN
    IF auth.uid() IS NULL OR NOT public.current_user_is_active() OR public.current_user_is_worker_account() THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('support:create:' || auth.uid()::text, 20, 3600);
    IF char_length(v_title) < 3 OR char_length(v_title) > 200 THEN
        RAISE EXCEPTION 'El asunto debe tener entre 3 y 200 caracteres';
    END IF;
    IF char_length(v_desc) < 10 OR char_length(v_desc) > 5000 THEN
        RAISE EXCEPTION 'Describe la solicitud (entre 10 y 5.000 caracteres)';
    END IF;
    INSERT INTO public.support_tickets (user_id, company_id, titulo, descripcion, prioridad, estado, category)
    VALUES (auth.uid(), public.current_user_company_id(), v_title, v_desc, 'normal', 'abierto', 'general')
    RETURNING * INTO v_ticket;
    RETURN v_ticket;
END;
$$;
REVOKE ALL ON FUNCTION public.create_support_ticket(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_support_ticket(text, text) TO authenticated;

-- Un trabajador no cierra ni reabre a mano una incidencia de entrega: la resuelve
-- con resolve_delivery_incident, que reanuda el plazo de aceptación.
CREATE OR REPLACE FUNCTION public.support_tickets_guard_reserved()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF current_user NOT IN ('authenticated', 'anon') THEN
        RETURN NEW;
    END IF;
    IF OLD.category = 'delivery_incident' AND NEW.estado IS DISTINCT FROM OLD.estado THEN
        RAISE EXCEPTION 'Las incidencias de entrega se cierran con «Resolver incidencia de entrega»' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.support_tickets_guard_reserved() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS support_tickets_guard_reserved ON public.support_tickets;
CREATE TRIGGER support_tickets_guard_reserved
    BEFORE UPDATE ON public.support_tickets
    FOR EACH ROW EXECUTE FUNCTION public.support_tickets_guard_reserved();

CREATE OR REPLACE FUNCTION public.close_support_ticket(p_ticket_id uuid)
RETURNS public.support_tickets
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('support.update');
    IF EXISTS (SELECT 1 FROM public.support_tickets WHERE id = p_ticket_id AND category = 'delivery_incident') THEN
        RAISE EXCEPTION 'Las incidencias de entrega se cierran con «Resolver incidencia de entrega»';
    END IF;
    RETURN public.close_support_ticket__legacy_113(p_ticket_id);
END;
$$;
REVOKE ALL ON FUNCTION public.close_support_ticket(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.close_support_ticket(uuid) TO authenticated;

-- ¿El usuario actual es cliente activo de la empresa del proyecto?
CREATE OR REPLACE FUNCTION public.current_client_owns_project(p_project public.projects)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT auth.uid() IS NOT NULL AND public.current_user_is_active() AND NOT public.current_user_is_worker_account()
           AND p_project.company_id IS NOT NULL AND p_project.company_id = public.current_user_company_id();
$$;
REVOKE ALL ON FUNCTION public.current_client_owns_project(public.projects) FROM PUBLIC, anon, authenticated;

-- Reanuda la revisión cuando no quedan incidencias abiertas: nuevo periodo limitado
-- a lo corregido, de max(días hábiles que quedaban, 5) desde hoy.
CREATE OR REPLACE FUNCTION public.delivery_try_resume(p_project_id uuid)
RETURNS public.project_delivery_acceptances
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_cycle public.project_delivery_acceptances;
    v_new public.project_delivery_acceptances;
    v_subject text;
    v_days integer;
BEGIN
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    SELECT * INTO v_cycle FROM public.project_delivery_acceptances
    WHERE project_id = p_project_id AND status = 'paused' FOR UPDATE;
    IF NOT FOUND OR public.project_open_delivery_incidents(p_project_id) > 0 OR v_project.estado <> 'Aprobación pendiente' THEN
        RETURN NULL;
    END IF;

    SELECT string_agg('· ' || t.titulo || ': ' || t.resolution, E'\n' ORDER BY t.resolved_at)
    INTO v_subject
    FROM public.support_tickets t
    WHERE t.delivery_acceptance_id = v_cycle.id AND t.category = 'delivery_incident' AND t.resolution_type = 'resolved';

    v_days := GREATEST(COALESCE(v_cycle.remaining_business_days_at_pause, 0), 5);
    UPDATE public.project_delivery_acceptances SET status = 'superseded', resumed_at = now(), decided_at = now()
    WHERE id = v_cycle.id;

    v_new := public.delivery_open_review_cycle(v_project, v_cycle.delivery_number,
        CASE WHEN v_subject IS NULL THEN v_cycle.review_scope ELSE 'correction' END,
        COALESCE(v_subject, v_cycle.review_subject), v_cycle.id, v_days, v_cycle.delivery_note,
        v_cycle.delivered_at, v_cycle.delivered_by);
    RETURN v_new;
END;
$$;
REVOKE ALL ON FUNCTION public.delivery_try_resume(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.open_delivery_incident(p_project_id uuid, p_title text, p_description text)
RETURNS public.support_tickets
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_cycle public.project_delivery_acceptances;
    v_ticket public.support_tickets;
    v_title text := btrim(COALESCE(p_title, ''));
    v_desc text := btrim(COALESCE(p_description, ''));
    v_today date := public.madrid_today();
BEGIN
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND OR NOT public.current_client_owns_project(v_project) THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('delivery:incident:' || auth.uid()::text, 20, 3600);
    IF v_project.estado <> 'Aprobación pendiente' THEN
        RAISE EXCEPTION 'Este proyecto no tiene una entrega pendiente de revisar';
    END IF;
    IF char_length(v_title) < 3 OR char_length(v_title) > 200 THEN
        RAISE EXCEPTION 'El título debe tener entre 3 y 200 caracteres';
    END IF;
    IF char_length(v_desc) < 10 OR char_length(v_desc) > 5000 THEN
        RAISE EXCEPTION 'Describe el problema (entre 10 y 5.000 caracteres)';
    END IF;
    SELECT * INTO v_cycle FROM public.project_delivery_acceptances
    WHERE project_id = p_project_id AND status IN ('pending', 'paused') FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'No hay un periodo de revisión abierto'; END IF;
    IF v_cycle.status = 'pending' AND now() > v_cycle.deadline_at THEN
        RAISE EXCEPTION 'El plazo de revisión de esta entrega ya ha terminado';
    END IF;

    INSERT INTO public.support_tickets (user_id, company_id, titulo, descripcion, prioridad, estado, category, project_id, delivery_acceptance_id)
    VALUES (auth.uid(), v_project.company_id, v_title, v_desc, 'alta', 'abierto', 'delivery_incident', p_project_id, v_cycle.id)
    RETURNING * INTO v_ticket;
    INSERT INTO public.support_ticket_events (ticket_id, author_type, author_user_id, event_type, body, visible_to_client)
    VALUES (v_ticket.id, 'client', auth.uid(), 'comment', v_desc, true);

    IF v_cycle.status = 'pending' THEN
        UPDATE public.project_delivery_acceptances SET
            status = 'paused', paused_at = now(),
            remaining_business_days_at_pause = public.business_days_between(v_today, v_cycle.deadline_on)
        WHERE id = v_cycle.id;
    END IF;

    PERFORM public.notify_workers(v_cycle.delivered_by, 'support.update', 'project_update',
        'Incidencia en una entrega',
        'El cliente ha abierto una incidencia en la entrega de «' || v_project.nombre || '»: ' || v_title
            || '. El plazo de aceptación queda en pausa.',
        jsonb_build_object('project_id', p_project_id, 'ticket_id', v_ticket.id, 'event', 'delivery_incident_opened'));
    RETURN v_ticket;
END;
$$;
REVOKE ALL ON FUNCTION public.open_delivery_incident(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.open_delivery_incident(uuid, text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.withdraw_delivery_incident(p_ticket_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_ticket public.support_tickets;
    v_project public.projects;
    v_new public.project_delivery_acceptances;
BEGIN
    SELECT * INTO v_ticket FROM public.support_tickets WHERE id = p_ticket_id FOR UPDATE;
    IF NOT FOUND OR v_ticket.category <> 'delivery_incident' THEN RAISE EXCEPTION 'Incidencia no encontrada'; END IF;
    SELECT * INTO v_project FROM public.projects WHERE id = v_ticket.project_id;
    IF NOT public.current_client_owns_project(v_project) THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('delivery:incident:' || auth.uid()::text, 20, 3600);
    IF v_ticket.estado = 'cerrado' THEN RAISE EXCEPTION 'La incidencia ya está cerrada'; END IF;

    UPDATE public.support_tickets SET estado = 'cerrado', fecha_cierre = now(), resolution_type = 'withdrawn_by_client',
        resolution = 'Retirada por el cliente', resolved_at = now()
    WHERE id = p_ticket_id;
    INSERT INTO public.support_ticket_events (ticket_id, author_type, author_user_id, event_type, body, visible_to_client)
    VALUES (p_ticket_id, 'client', auth.uid(), 'status_change', 'El cliente ha retirado la incidencia.', true);
    v_new := public.delivery_try_resume(v_ticket.project_id);
    RETURN jsonb_build_object('ticket_id', p_ticket_id, 'review_resumed', v_new.id IS NOT NULL,
                              'acceptance_id', v_new.id, 'deadline_on', v_new.deadline_on);
END;
$$;
REVOKE ALL ON FUNCTION public.withdraw_delivery_incident(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.withdraw_delivery_incident(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.resolve_delivery_incident(p_ticket_id uuid, p_resolution text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_ticket public.support_tickets;
    v_new public.project_delivery_acceptances;
    v_res text := btrim(COALESCE(p_resolution, ''));
BEGIN
    PERFORM public.require_current_worker_permission('support.update');
    PERFORM public.enforce_security_rate_limit('delivery:resolve:' || auth.uid()::text, 60, 3600);
    IF char_length(v_res) < 10 OR char_length(v_res) > 2000 THEN
        RAISE EXCEPTION 'Explica al cliente qué se ha corregido (entre 10 y 2000 caracteres)';
    END IF;
    SELECT * INTO v_ticket FROM public.support_tickets WHERE id = p_ticket_id FOR UPDATE;
    IF NOT FOUND OR v_ticket.category <> 'delivery_incident' THEN RAISE EXCEPTION 'Incidencia no encontrada'; END IF;
    IF v_ticket.estado = 'cerrado' THEN RAISE EXCEPTION 'La incidencia ya está cerrada'; END IF;

    UPDATE public.support_tickets SET estado = 'cerrado', fecha_cierre = now(), resolution_type = 'resolved',
        resolution = v_res, resolved_at = now(), resolved_by = public.current_worker_id()
    WHERE id = p_ticket_id;
    INSERT INTO public.support_ticket_events (ticket_id, author_type, author_user_id, event_type, body, visible_to_client)
    VALUES (p_ticket_id, 'worker', auth.uid(), 'resolution', v_res, true);
    v_new := public.delivery_try_resume(v_ticket.project_id);
    RETURN jsonb_build_object('ticket_id', p_ticket_id, 'review_resumed', v_new.id IS NOT NULL,
                              'acceptance_id', v_new.id, 'deadline_on', v_new.deadline_on,
                              'review_scope', v_new.review_scope);
END;
$$;
REVOKE ALL ON FUNCTION public.resolve_delivery_incident(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_delivery_incident(uuid, text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 7. Modalidad de hosting del proyecto
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.project_hosting_tier_changes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id uuid NOT NULL REFERENCES public.projects(id) ON DELETE CASCADE,
    from_tier text CHECK (from_tier IS NULL OR from_tier IN ('none', 'basic', 'professional', 'advanced')),
    to_tier text NOT NULL CHECK (to_tier IN ('none', 'basic', 'professional', 'advanced')),
    reason text CHECK (reason IS NULL OR char_length(reason) <= 2000),
    changed_by uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    changed_at timestamptz NOT NULL DEFAULT now(),
    changed_on_madrid date NOT NULL DEFAULT ((now() AT TIME ZONE 'Europe/Madrid')::date),
    project_status_at_change text NOT NULL,
    -- Las completa la Fase 4 (facturación).
    effective_from date,
    economic_impact jsonb,
    client_notified_at timestamptz,
    billing_applied_at timestamptz
);
CREATE INDEX IF NOT EXISTS project_hosting_tier_changes_project_idx ON public.project_hosting_tier_changes (project_id, changed_at DESC);
CREATE INDEX IF NOT EXISTS project_hosting_tier_changes_day_idx ON public.project_hosting_tier_changes (project_id, changed_on_madrid);
CREATE INDEX IF NOT EXISTS project_hosting_tier_changes_changed_by_idx ON public.project_hosting_tier_changes (changed_by);
ALTER TABLE public.project_hosting_tier_changes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS project_hosting_tier_changes_worker_select ON public.project_hosting_tier_changes;
CREATE POLICY project_hosting_tier_changes_worker_select ON public.project_hosting_tier_changes
    FOR SELECT TO authenticated
    USING (public.current_user_is_worker() AND public.current_worker_has_permission('projects.read'));
REVOKE ALL ON public.project_hosting_tier_changes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.project_hosting_tier_changes TO authenticated;
GRANT ALL ON public.project_hosting_tier_changes TO service_role;
COMMENT ON TABLE public.project_hosting_tier_changes IS 'Historial de la modalidad de hosting. from_tier NULL = primera fijación. effective_from, economic_impact, client_notified_at y billing_applied_at los rellena la Fase 4; mientras billing_applied_at sea NULL en un proyecto En servicio, el cambio está pendiente de facturación.';

CREATE OR REPLACE FUNCTION public.set_project_hosting_tier(p_project_id uuid, p_tier text, p_reason text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_reason text := NULLIF(btrim(COALESCE(p_reason, '')), '');
    v_today date := public.madrid_today();
    v_changes_today integer;
    v_change public.project_hosting_tier_changes;
BEGIN
    PERFORM public.require_current_worker_permission('projects.update');
    PERFORM public.enforce_security_rate_limit('projects:hosting_tier:' || auth.uid()::text, 60, 3600);
    IF p_tier IS NULL OR p_tier NOT IN ('none', 'basic', 'professional', 'advanced') THEN
        RAISE EXCEPTION 'Modalidad de hosting no válida';
    END IF;
    IF v_reason IS NOT NULL AND char_length(v_reason) > 2000 THEN RAISE EXCEPTION 'El motivo no puede superar 2000 caracteres'; END IF;
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;
    IF v_project.estado = 'Completado' THEN RAISE EXCEPTION 'El proyecto está completado'; END IF;

    IF v_project.hosting_tier IS NOT NULL THEN
        IF NOT public.current_worker_is_direction() THEN
            RAISE EXCEPTION 'La modalidad de hosting ya está fijada. Solo Dirección puede cambiarla.' USING ERRCODE = '42501';
        END IF;
        IF v_project.hosting_tier = p_tier THEN
            RAISE EXCEPTION 'El proyecto ya tiene esa modalidad';
        END IF;
        IF v_reason IS NULL OR char_length(v_reason) < 10 THEN
            RAISE EXCEPTION 'Explica el motivo del cambio de modalidad (mínimo 10 caracteres)';
        END IF;
        SELECT count(*) INTO v_changes_today FROM public.project_hosting_tier_changes
        WHERE project_id = p_project_id AND from_tier IS NOT NULL AND changed_on_madrid = v_today;
        IF v_changes_today >= 2 THEN
            RAISE EXCEPTION 'Este proyecto ya ha cambiado de modalidad 2 veces hoy. Podrás cambiarla de nuevo mañana.';
        END IF;
    END IF;

    INSERT INTO public.project_hosting_tier_changes (project_id, from_tier, to_tier, reason, changed_by, project_status_at_change)
    VALUES (p_project_id, v_project.hosting_tier, p_tier, v_reason, public.current_worker_id(), v_project.estado)
    RETURNING * INTO v_change;

    PERFORM public.project_set_transition('hosting_tier', v_reason);
    UPDATE public.projects SET hosting_tier = p_tier, hosting_tier_set_at = now(), hosting_tier_set_by = public.current_worker_id()
    WHERE id = p_project_id RETURNING * INTO v_project;
    PERFORM public.project_set_transition(NULL);

    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
    VALUES (auth.uid(), v_project.company_id, 'project.hosting_tier_changed', 'project', p_project_id,
            CASE WHEN v_change.from_tier IS NULL THEN 'Modalidad de hosting fijada' ELSE 'Modalidad de hosting cambiada' END,
            jsonb_build_object('from', v_change.from_tier, 'to', p_tier, 'reason', v_reason, 'change_id', v_change.id,
                               'project_status', v_change.project_status_at_change));

    RETURN jsonb_build_object(
        'project_id', p_project_id, 'hosting_tier', p_tier, 'change_id', v_change.id,
        'pending_billing', v_project.estado = 'En servicio' AND v_change.from_tier IS NOT NULL,
        'changes_left_today', CASE WHEN v_change.from_tier IS NULL THEN 2
                                   ELSE 2 - (SELECT count(*) FROM public.project_hosting_tier_changes
                                             WHERE project_id = p_project_id AND from_tier IS NOT NULL AND changed_on_madrid = v_today) END);
END;
$$;
REVOKE ALL ON FUNCTION public.set_project_hosting_tier(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_project_hosting_tier(uuid, text, text) TO authenticated;

-- La vista previa de complejidad (235) ya puede comparar con la modalidad.
CREATE OR REPLACE FUNCTION public.preview_automation_complexity_change(p_automation_id uuid, p_complexity text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_auto public.automations;
    v_tier text;
    v_exceeds boolean;
BEGIN
    PERFORM public.require_current_worker_permission('automations.read');
    IF p_complexity IS NULL OR p_complexity NOT IN ('basic', 'professional', 'advanced') THEN
        RAISE EXCEPTION 'Complejidad no válida';
    END IF;
    SELECT * INTO v_auto FROM public.automations WHERE id = p_automation_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;
    SELECT hosting_tier INTO v_tier FROM public.projects WHERE id = v_auto.project_id;
    -- «Sin hosting»: Modira no aloja, así que no hay modalidad que superar.
    v_exceeds := CASE WHEN v_tier IS NULL OR v_tier = 'none' THEN NULL
                      ELSE array_position(ARRAY['basic', 'professional', 'advanced'], p_complexity)
                           > array_position(ARRAY['basic', 'professional', 'advanced'], v_tier) END;
    RETURN jsonb_build_object(
        'automation_id', v_auto.id,
        'current_complexity', v_auto.complexity,
        'proposed_complexity', p_complexity,
        'project_id', v_auto.project_id,
        'project_hosting_tier', v_tier,
        'comparison_available', v_tier IS NOT NULL AND v_tier <> 'none',
        'exceeds_project_tier', v_exceeds,
        'message', CASE
            WHEN v_auto.project_id IS NULL THEN 'La automatización no está vinculada a ningún proyecto.'
            WHEN v_tier IS NULL THEN 'El proyecto aún no tiene modalidad de hosting.'
            WHEN v_exceeds THEN 'Esta automatización necesita una modalidad superior a la del proyecto. Pide a Dirección que revise la modalidad.'
        END
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. Entrega, reapertura, aceptación y cierres
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.deliver_project(p_project_id uuid, p_note text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_missing text;
    v_unconfirmed integer;
    v_cycle public.project_delivery_acceptances;
    v_note text := NULLIF(btrim(COALESCE(p_note, '')), '');
    v_number integer;
BEGIN
    PERFORM public.require_current_worker_permission('projects.update');
    PERFORM public.enforce_security_rate_limit('projects:deliver:' || auth.uid()::text, 30, 3600);
    IF v_note IS NOT NULL AND char_length(v_note) > 2000 THEN RAISE EXCEPTION 'La nota no puede superar 2000 caracteres'; END IF;
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;
    IF v_project.estado <> 'Activo' THEN
        RAISE EXCEPTION 'Solo se entrega un proyecto En curso (estado actual: %)', v_project.estado;
    END IF;
    IF v_project.company_id IS NULL THEN
        RAISE EXCEPTION 'El proyecto no tiene empresa cliente: asígnala antes de entregarlo';
    END IF;
    IF v_project.hosting_tier IS NULL THEN
        RAISE EXCEPTION 'Fija la modalidad de hosting del proyecto antes de entregarlo';
    END IF;
    SELECT string_agg('«' || a.nombre || '»', ', ' ORDER BY a.nombre) INTO v_missing
    FROM public.automations a
    WHERE a.project_id = p_project_id AND a.scope = 'client' AND a.client_assignment_confirmed_at IS NOT NULL
      AND a.complexity IS NULL;
    IF v_missing IS NOT NULL THEN
        RAISE EXCEPTION 'Indica la complejidad de estas automatizaciones antes de entregar: %', v_missing;
    END IF;
    SELECT count(*) INTO v_unconfirmed FROM public.automations a
    WHERE a.project_id = p_project_id AND a.scope = 'client' AND a.client_assignment_confirmed_at IS NULL;

    PERFORM public.project_set_transition('deliver', v_note);
    UPDATE public.projects SET estado = 'Entregado', delivered_at = COALESCE(delivered_at, now()),
        delivered_by = COALESCE(delivered_by, public.current_worker_id())
    WHERE id = p_project_id;
    -- Decisión 6: la ventana de solicitudes de cambio se cierra al entregar.
    UPDATE public.projects SET estado = 'Aprobación pendiente', change_requests_enabled = false
    WHERE id = p_project_id
    RETURNING * INTO v_project;
    PERFORM public.project_set_transition(NULL);

    SELECT COALESCE(max(delivery_number), 0) + 1 INTO v_number
    FROM public.project_delivery_acceptances WHERE project_id = p_project_id;
    v_cycle := public.delivery_open_review_cycle(v_project, v_number, 'full', v_note, NULL, 10, v_note,
                                                 now(), public.current_worker_id());

    RETURN jsonb_build_object('project_id', p_project_id, 'estado', v_project.estado, 'acceptance_id', v_cycle.id,
        'delivery_number', v_number, 'deadline_on', v_cycle.deadline_on, 'deadline_at', v_cycle.deadline_at,
        'unconfirmed_automations', v_unconfirmed);
END;
$$;
REVOKE ALL ON FUNCTION public.deliver_project(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.deliver_project(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.reopen_project_delivery(p_project_id uuid, p_reason text)
RETURNS public.projects
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_reason text := btrim(COALESCE(p_reason, ''));
    v_cycle_id uuid;
    t record;
BEGIN
    PERFORM public.require_current_worker_permission('projects.update');
    PERFORM public.enforce_security_rate_limit('projects:deliver:' || auth.uid()::text, 30, 3600);
    IF char_length(v_reason) < 10 OR char_length(v_reason) > 2000 THEN
        RAISE EXCEPTION 'Explica qué hay que rehacer (entre 10 y 2000 caracteres)';
    END IF;
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;
    IF v_project.estado <> 'Aprobación pendiente' THEN
        RAISE EXCEPTION 'Solo se reabre una entrega en Aprobación pendiente';
    END IF;

    UPDATE public.project_delivery_acceptances SET status = 'superseded', decided_at = now(), decision_reason = v_reason
    WHERE project_id = p_project_id AND status IN ('pending', 'paused')
    RETURNING id INTO v_cycle_id;

    -- Las incidencias abiertas quedan respondidas: la nueva entrega abrirá un ciclo completo.
    FOR t IN SELECT id FROM public.support_tickets
             WHERE project_id = p_project_id AND category = 'delivery_incident' AND estado <> 'cerrado' FOR UPDATE LOOP
        UPDATE public.support_tickets SET estado = 'cerrado', fecha_cierre = now(), resolution_type = 'resolved',
            resolution = left('Rehacemos la entrega: ' || v_reason, 2000), resolved_at = now(), resolved_by = public.current_worker_id()
        WHERE id = t.id;
        INSERT INTO public.support_ticket_events (ticket_id, author_type, author_user_id, event_type, body, visible_to_client)
        VALUES (t.id, 'worker', auth.uid(), 'resolution', left('Rehacemos la entrega: ' || v_reason, 5000), true);
    END LOOP;

    PERFORM public.project_set_transition('reopen', v_reason);
    UPDATE public.projects SET estado = 'Activo' WHERE id = p_project_id RETURNING * INTO v_project;
    PERFORM public.project_set_transition(NULL);

    PERFORM public.notify_project_client_users(p_project_id,
        'Rehacemos la entrega de «' || v_project.nombre || '»',
        'Vamos a rehacer parte de la entrega. Te avisaremos cuando la nueva esté lista para revisar; tendrás de nuevo 10 días hábiles.',
        jsonb_build_object('event', 'project_delivery_reopened', 'acceptance_id', v_cycle_id),
        'delivery_reopened:' || COALESCE(v_cycle_id::text, p_project_id::text || ':' || now()::text));
    RETURN v_project;
END;
$$;
REVOKE ALL ON FUNCTION public.reopen_project_delivery(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reopen_project_delivery(uuid, text) TO authenticated;

-- Cierra el ciclo abierto como aceptado y pasa el proyecto a Aprobado.
CREATE OR REPLACE FUNCTION public.delivery_mark_approved(
    p_project public.projects, p_cycle public.project_delivery_acceptances, p_method text,
    p_user uuid, p_worker uuid, p_reason text)
RETURNS public.projects
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
BEGIN
    IF p_cycle.id IS NOT NULL THEN
        UPDATE public.project_delivery_acceptances SET
            status = CASE WHEN p_method = 'automatic' THEN 'auto_accepted' ELSE 'accepted' END,
            decided_at = now(), acceptance_method = p_method,
            accepted_by_user_id = p_user, accepted_by_worker_id = p_worker,
            auto_reason = CASE WHEN p_method = 'automatic' THEN p_reason END,
            decision_reason = CASE WHEN p_method <> 'automatic' THEN p_reason END
        WHERE id = p_cycle.id;
    END IF;
    PERFORM public.project_set_transition(CASE WHEN p_method = 'direction_legacy' THEN 'legacy' ELSE 'accept' END, p_reason);
    UPDATE public.projects SET estado = 'Aprobado', approved_at = now(), approval_method = p_method,
        approved_by_user_id = p_user, approved_by_worker_id = p_worker
    WHERE id = p_project.id RETURNING * INTO v_project;
    PERFORM public.project_set_transition(NULL);
    -- Dirección decide la activación del servicio.
    PERFORM public.notify_direction_workers('project_update',
        'Proyecto aprobado pendiente de activar',
        '«' || v_project.nombre || '» está aprobado (' ||
            CASE p_method WHEN 'client' THEN 'por el cliente' WHEN 'automatic' THEN 'por vencimiento del plazo'
                          WHEN 'direction_real_use' THEN 'por uso real' ELSE 'por Dirección' END
            || '). Revisa la activación del servicio.',
        jsonb_build_object('project_id', v_project.id, 'event', 'project_approved', 'method', p_method));
    RETURN v_project;
END;
$$;
REVOKE ALL ON FUNCTION public.delivery_mark_approved(public.projects, public.project_delivery_acceptances, text, uuid, uuid, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.accept_project_delivery(p_project_id uuid)
RETURNS public.projects
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_cycle public.project_delivery_acceptances;
BEGIN
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND OR NOT public.current_client_owns_project(v_project) THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('delivery:accept:' || auth.uid()::text, 20, 3600);
    IF v_project.estado <> 'Aprobación pendiente' THEN
        RAISE EXCEPTION 'Este proyecto no tiene una entrega pendiente de aceptar';
    END IF;
    IF public.project_open_delivery_incidents(p_project_id) > 0 THEN
        RAISE EXCEPTION 'Tienes una incidencia abierta en esta entrega. Retírala o espera a que la resolvamos antes de aceptar.';
    END IF;
    SELECT * INTO v_cycle FROM public.project_delivery_acceptances
    WHERE project_id = p_project_id AND status = 'pending' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'No hay un periodo de revisión abierto'; END IF;

    v_project := public.delivery_mark_approved(v_project, v_cycle, 'client', auth.uid(), NULL, NULL);
    PERFORM public.notify_workers(v_cycle.delivered_by, 'projects.update', 'project_update',
        'Entrega aceptada por el cliente', 'El cliente ha aceptado la entrega de «' || v_project.nombre || '».',
        jsonb_build_object('project_id', p_project_id, 'event', 'project_delivery_accepted'));
    RETURN v_project;
END;
$$;
REVOKE ALL ON FUNCTION public.accept_project_delivery(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.accept_project_delivery(uuid) TO authenticated;

-- Decisión 7: Dirección registra la aceptación por uso real.
CREATE OR REPLACE FUNCTION public.register_project_real_use_acceptance(p_project_id uuid, p_reason text)
RETURNS public.projects
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_cycle public.project_delivery_acceptances;
    v_reason text := btrim(COALESCE(p_reason, ''));
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección registra la aceptación por uso real' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('projects:direction_transition:' || auth.uid()::text, 60, 3600);
    IF char_length(v_reason) < 10 OR char_length(v_reason) > 2000 THEN
        RAISE EXCEPTION 'Explica cómo consta que el cliente ya lo usa en su actividad real (entre 10 y 2000 caracteres)';
    END IF;
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;
    IF v_project.estado <> 'Aprobación pendiente' THEN
        RAISE EXCEPTION 'La aceptación por uso real solo se registra en Aprobación pendiente';
    END IF;
    IF public.project_open_delivery_incidents(p_project_id) > 0 THEN
        RAISE EXCEPTION 'Hay una incidencia de entrega abierta: resuélvela antes';
    END IF;
    SELECT * INTO v_cycle FROM public.project_delivery_acceptances
    WHERE project_id = p_project_id AND status = 'pending' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'No hay un periodo de revisión abierto'; END IF;

    v_project := public.delivery_mark_approved(v_project, v_cycle, 'direction_real_use', NULL, public.current_worker_id(), v_reason);
    PERFORM public.notify_project_client_users(p_project_id,
        'Entrega aceptada: «' || v_project.nombre || '»',
        'Hemos registrado la entrega como aceptada porque ya la estás usando en tu actividad. Si ves algún problema, escríbenos desde Soporte.',
        jsonb_build_object('event', 'project_delivery_accepted_real_use', 'acceptance_id', v_cycle.id),
        'delivery_accepted:' || v_cycle.id);
    RETURN v_project;
END;
$$;
REVOKE ALL ON FUNCTION public.register_project_real_use_acceptance(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_project_real_use_acceptance(uuid, text) TO authenticated;

-- Proceso horario (pg_cron): aceptación automática y recordatorios. Idempotente.
CREATE OR REPLACE FUNCTION public.process_expired_delivery_acceptances()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cycle public.project_delivery_acceptances;
    v_project public.projects;
    v_today date := public.madrid_today();
    v_reason constant text := 'Plazo de aceptación de 10 días hábiles vencido sin respuesta ni incidencias abiertas';
    v_accepted integer := 0;
    v_reminders integer := 0;
    v_left integer;
BEGIN
    -- 1. Vencidos
    FOR v_cycle IN
        SELECT * FROM public.project_delivery_acceptances
        WHERE status = 'pending' AND deadline_at < now()
        ORDER BY deadline_at
        FOR UPDATE SKIP LOCKED
    LOOP
        SELECT * INTO v_project FROM public.projects WHERE id = v_cycle.project_id FOR UPDATE;
        -- Comprobación dentro del bloqueo: otro proceso pudo cerrarlo.
        IF v_project.estado <> 'Aprobación pendiente'
           OR public.project_open_delivery_incidents(v_cycle.project_id) > 0
           OR NOT EXISTS (SELECT 1 FROM public.project_delivery_acceptances WHERE id = v_cycle.id AND status = 'pending') THEN
            CONTINUE;
        END IF;
        PERFORM public.delivery_mark_approved(v_project, v_cycle, 'automatic', NULL, NULL,
            CASE WHEN v_cycle.review_scope = 'correction'
                 THEN 'Plazo de revisión de las correcciones vencido sin respuesta ni incidencias abiertas'
                 ELSE v_reason END);
        PERFORM public.notify_project_client_users(v_cycle.project_id,
            'Entrega aceptada: «' || v_project.nombre || '»',
            'El plazo para revisar la entrega terminó el ' || to_char(v_cycle.deadline_on, 'DD/MM/YYYY')
                || ' sin incidencias, así que la hemos dado por aceptada.',
            jsonb_build_object('event', 'project_delivery_auto_accepted', 'acceptance_id', v_cycle.id),
            'delivery_accepted:' || v_cycle.id);
        PERFORM public.notify_workers(v_cycle.delivered_by, 'projects.update', 'project_update',
            'Entrega aceptada por vencimiento del plazo',
            'La entrega de «' || v_project.nombre || '» se ha aceptado automáticamente.',
            jsonb_build_object('project_id', v_cycle.project_id, 'event', 'project_delivery_auto_accepted'));
        v_accepted := v_accepted + 1;
    END LOOP;

    -- 2. Recordatorios: 3 días hábiles antes y el último día (deduplicados).
    FOR v_cycle IN
        SELECT a.* FROM public.project_delivery_acceptances a
        WHERE a.status = 'pending' AND a.deadline_at >= now() AND a.deadline_on >= v_today
    LOOP
        SELECT * INTO v_project FROM public.projects WHERE id = v_cycle.project_id;
        v_left := public.business_days_between(v_today + 1, v_cycle.deadline_on);
        IF v_today = v_cycle.deadline_on THEN
            v_reminders := v_reminders + public.notify_project_client_users(v_cycle.project_id,
                'Último día para revisar «' || v_project.nombre || '»',
                'Hoy termina el plazo para revisar la entrega. Si no nos indicas ningún problema, mañana la daremos por aceptada.',
                jsonb_build_object('event', 'project_delivery_reminder_last_day', 'acceptance_id', v_cycle.id),
                'delivery_reminder_last:' || v_cycle.id);
        ELSIF v_left = 3 THEN
            v_reminders := v_reminders + public.notify_project_client_users(v_cycle.project_id,
                'Quedan 3 días hábiles para revisar «' || v_project.nombre || '»',
                'El plazo para revisar la entrega termina el ' || to_char(v_cycle.deadline_on, 'DD/MM/YYYY')
                    || '. Si no nos indicas ningún problema antes, la daremos por aceptada.',
                jsonb_build_object('event', 'project_delivery_reminder_3d', 'acceptance_id', v_cycle.id),
                'delivery_reminder_3:' || v_cycle.id);
        END IF;
    END LOOP;
    RETURN jsonb_build_object('auto_accepted', v_accepted, 'reminders', v_reminders, 'ran_at', now());
END;
$$;
REVOKE ALL ON FUNCTION public.process_expired_delivery_acceptances() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_expired_delivery_acceptances() TO service_role;

DO $$
BEGIN
    PERFORM cron.unschedule('modira-delivery-acceptance') WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'modira-delivery-acceptance');
    PERFORM cron.schedule('modira-delivery-acceptance', '7 * * * *', 'SELECT public.process_expired_delivery_acceptances();');
END $$;

-- Decisión 3: Dirección completa un proyecto con motivo y tipo de cierre.
CREATE OR REPLACE FUNCTION public.complete_project(p_project_id uuid, p_closure_type text, p_reason text)
RETURNS public.projects
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_reason text := btrim(COALESCE(p_reason, ''));
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección completa un proyecto' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('projects:direction_transition:' || auth.uid()::text, 60, 3600);
    IF p_closure_type IS NULL OR p_closure_type NOT IN ('finished', 'cancelled') THEN
        RAISE EXCEPTION 'Indica si el proyecto ha terminado o se ha cancelado';
    END IF;
    IF char_length(v_reason) < 10 OR char_length(v_reason) > 2000 THEN
        RAISE EXCEPTION 'Explica el motivo del cierre (entre 10 y 2000 caracteres)';
    END IF;
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;
    IF v_project.estado NOT IN ('Pendiente', 'Activo', 'Pausado', 'Aprobado', 'En servicio', 'Entregado') THEN
        RAISE EXCEPTION 'Un proyecto en % no se puede completar%', v_project.estado,
            CASE WHEN v_project.estado = 'Aprobación pendiente' THEN ': reabre o espera la aceptación de la entrega' ELSE '' END;
    END IF;

    PERFORM public.project_set_transition('complete', v_reason);
    UPDATE public.projects SET estado = 'Completado', closure_type = p_closure_type, closed_at = now(),
        closed_by = public.current_worker_id()
    WHERE id = p_project_id RETURNING * INTO v_project;
    PERFORM public.project_set_transition(NULL);

    PERFORM public.notify_project_client_users(p_project_id,
        CASE p_closure_type WHEN 'cancelled' THEN 'Proyecto cancelado: «' ELSE 'Proyecto completado: «' END || v_project.nombre || '»',
        CASE p_closure_type WHEN 'cancelled' THEN 'El proyecto se ha cancelado. Si tienes dudas, escríbenos desde Soporte.'
                            ELSE 'El proyecto se ha cerrado como completado.' END,
        jsonb_build_object('event', 'project_closed', 'closure_type', p_closure_type),
        'project_closed:' || p_project_id);
    RETURN v_project;
END;
$$;
REVOKE ALL ON FUNCTION public.complete_project(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.complete_project(uuid, text, text) TO authenticated;

-- Decisión 4: proyectos anteriores al ciclo (Entregado, o Completado sin tipo de cierre).
CREATE OR REPLACE FUNCTION public.resolve_legacy_project(p_project_id uuid, p_action text, p_reason text)
RETURNS public.projects
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project public.projects;
    v_reason text := btrim(COALESCE(p_reason, ''));
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección resuelve los proyectos anteriores al nuevo ciclo' USING ERRCODE = '42501';
    END IF;
    IF p_action IS NULL OR p_action NOT IN ('approve', 'complete') THEN RAISE EXCEPTION 'Acción no válida'; END IF;
    IF char_length(v_reason) < 10 OR char_length(v_reason) > 2000 THEN
        RAISE EXCEPTION 'Explica el motivo (entre 10 y 2000 caracteres)';
    END IF;
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;
    IF NOT (v_project.estado = 'Entregado' OR (v_project.estado = 'Completado' AND v_project.closure_type IS NULL)) THEN
        RAISE EXCEPTION 'Solo se resuelven así los proyectos en Entregado o Completado anteriores al nuevo ciclo';
    END IF;
    IF EXISTS (SELECT 1 FROM public.project_delivery_acceptances WHERE project_id = p_project_id) THEN
        RAISE EXCEPTION 'Este proyecto ya usa el nuevo ciclo de entrega';
    END IF;
    IF p_action = 'complete' THEN
        IF v_project.estado = 'Completado' THEN
            RAISE EXCEPTION 'El proyecto ya está completado';
        END IF;
        RETURN public.complete_project(p_project_id, 'finished', v_reason);
    END IF;
    PERFORM public.enforce_security_rate_limit('projects:direction_transition:' || auth.uid()::text, 60, 3600);
    RETURN public.delivery_mark_approved(v_project, NULL::public.project_delivery_acceptances, 'direction_legacy',
                                         NULL, public.current_worker_id(), v_reason);
END;
$$;
REVOKE ALL ON FUNCTION public.resolve_legacy_project(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_legacy_project(uuid, text, text) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
