-- =====================================================================
-- 215 · Registro centralizado de automatizaciones + sincronización n8n
-- =====================================================================
-- Amplía (no sustituye) automations / automation_runs, que existían vacías
-- y solo admitían automatizaciones de cliente. Añade:
--   * automation_providers        catálogo de proveedores (n8n integrado,
--                                 el resto preparados sin integración)
--   * automation_connections      instancias conectadas (una por n8n)
--   * automation_connection_secrets  hash del token del agente (sin acceso
--                                 desde la Data API)
--   * automation_sync_runs        registro de cada lote recibido (idempotente)
--   * automation_events           historial de actividad por automatización
--   * automation_incidents        incidencias (automáticas por fallos o manuales)
-- Ámbitos: internal (Modira, company_id NULL) · client (company_id NOT NULL)
--          · unclassified (detectada en el proveedor, pendiente de asignar).
-- Escrituras: solo RPC SECURITY DEFINER (workers con RBAC) o service_role
-- (Edge Function automation-sync). El modelo normalizado no depende de n8n:
-- la traducción del formato del proveedor vive en la Edge Function.
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- 1. Proveedores
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.automation_providers (
    code               text PRIMARY KEY CHECK (code ~ '^[a-z0-9_]{2,40}$'),
    name               text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
    description        text CHECK (description IS NULL OR char_length(description) <= 1000),
    integration_status text NOT NULL DEFAULT 'planned'
                       CHECK (integration_status IN ('integrated', 'planned', 'manual_only')),
    capabilities       jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at         timestamptz NOT NULL DEFAULT now(),
    updated_at         timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.automation_providers IS
  'Catálogo de proveedores de automatización. integration_status=integrated solo para los que tienen sincronización implementada (n8n). planned = arquitectura preparada sin integración.';

INSERT INTO public.automation_providers (code, name, description, integration_status, capabilities) VALUES
  ('n8n', 'n8n', 'Workflows y ejecuciones sincronizados mediante el agente local y la Edge Function automation-sync.', 'integrated',
   '{"workflows": true, "executions": true, "folders": true, "tags": true, "projects": "depends_on_license"}'::jsonb),
  ('make', 'Make', 'Preparado. Sin integración implementada: alta manual.', 'planned', '{}'::jsonb),
  ('zapier', 'Zapier', 'Preparado. Sin integración implementada: alta manual.', 'planned', '{}'::jsonb),
  ('power_automate', 'Power Automate', 'Preparado. Sin integración implementada: alta manual.', 'planned', '{}'::jsonb),
  ('custom', 'Desarrollo a medida', 'Scripts, funciones o servicios propios registrados manualmente.', 'manual_only', '{}'::jsonb)
ON CONFLICT (code) DO NOTHING;

-- ---------------------------------------------------------------------
-- 2. Conexiones (instancias de un proveedor)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.automation_connections (
    id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    provider_code         text NOT NULL REFERENCES public.automation_providers(code),
    name                  text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 120),
    environment           text NOT NULL DEFAULT 'production'
                          CHECK (environment IN ('production', 'staging', 'development', 'local')),
    editor_base_url       text CHECK (editor_base_url IS NULL OR (char_length(editor_base_url) <= 500 AND editor_base_url ~ '^https?://')),
    edition               text CHECK (edition IS NULL OR char_length(edition) <= 80),
    version               text CHECK (version IS NULL OR char_length(version) <= 80),
    capabilities          jsonb NOT NULL DEFAULT '{}'::jsonb,
    status                text NOT NULL DEFAULT 'pending'
                          CHECK (status IN ('pending', 'active', 'degraded', 'error', 'disabled')),
    sync_mode             text NOT NULL DEFAULT 'agent_push' CHECK (sync_mode IN ('agent_push', 'manual')),
    expected_sync_interval_seconds integer NOT NULL DEFAULT 300 CHECK (expected_sync_interval_seconds BETWEEN 60 AND 86400),
    token_hint            text CHECK (token_hint IS NULL OR char_length(token_hint) <= 12),
    token_rotated_at      timestamptz,
    last_seen_at          timestamptz,
    last_sync_at          timestamptz,
    last_sync_status      text CHECK (last_sync_status IS NULL OR last_sync_status IN ('success', 'partial', 'error')),
    last_sync_error       text CHECK (last_sync_error IS NULL OR char_length(last_sync_error) <= 2000),
    last_full_sync_at     timestamptz,
    sync_cursor           jsonb NOT NULL DEFAULT '{}'::jsonb,
    resync_requested_at   timestamptz,
    resync_requested_by   uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    stale_notified_at     timestamptz,
    agent_info            jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (pg_column_size(agent_info) <= 4096),
    created_by            uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    created_at            timestamptz NOT NULL DEFAULT now(),
    updated_at            timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.automation_connections IS
  'Instancias conectadas de un proveedor (p. ej. el n8n de Modira). Sin secretos: el hash del token del agente está en automation_connection_secrets. La API key del proveedor nunca llega a Supabase: vive solo en el agente local.';

CREATE TABLE IF NOT EXISTS public.automation_connection_secrets (
    connection_id uuid PRIMARY KEY REFERENCES public.automation_connections(id) ON DELETE CASCADE,
    token_hash    text NOT NULL CHECK (token_hash ~ '^[0-9a-f]{64}$'),
    created_at    timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.automation_connection_secrets IS
  'SHA-256 del token con el que el agente local se autentica ante la Edge Function automation-sync. Sin políticas RLS ni grants: solo service_role y funciones SECURITY DEFINER.';

-- ---------------------------------------------------------------------
-- 3. Ampliación de automations
-- ---------------------------------------------------------------------
ALTER TABLE public.automations ALTER COLUMN company_id DROP NOT NULL;
ALTER TABLE public.automations ALTER COLUMN user_id DROP NOT NULL;

ALTER TABLE public.automations
    ADD COLUMN IF NOT EXISTS scope text NOT NULL DEFAULT 'client',
    ADD COLUMN IF NOT EXISTS provider_code text NOT NULL DEFAULT 'custom' REFERENCES public.automation_providers(code),
    ADD COLUMN IF NOT EXISTS connection_id uuid REFERENCES public.automation_connections(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS external_id text,
    ADD COLUMN IF NOT EXISTS external_url text,
    ADD COLUMN IF NOT EXISTS external_project_id text,
    ADD COLUMN IF NOT EXISTS external_project_name text,
    ADD COLUMN IF NOT EXISTS external_folder_id text,
    ADD COLUMN IF NOT EXISTS external_folder_path text,
    ADD COLUMN IF NOT EXISTS external_tags text[] NOT NULL DEFAULT '{}',
    ADD COLUMN IF NOT EXISTS external_active boolean,
    ADD COLUMN IF NOT EXISTS external_archived boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS external_created_at timestamptz,
    ADD COLUMN IF NOT EXISTS external_updated_at timestamptz,
    ADD COLUMN IF NOT EXISTS external_missing_since timestamptz,
    ADD COLUMN IF NOT EXISTS trigger_types text[] NOT NULL DEFAULT '{}',
    ADD COLUMN IF NOT EXISTS integrations text[] NOT NULL DEFAULT '{}',
    ADD COLUMN IF NOT EXISTS node_count integer,
    ADD COLUMN IF NOT EXISTS error_workflow_configured boolean,
    ADD COLUMN IF NOT EXISTS project_id uuid REFERENCES public.projects(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS owner_worker_id uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS purpose text,
    ADD COLUMN IF NOT EXISTS technology text,
    ADD COLUMN IF NOT EXISTS criticality text NOT NULL DEFAULT 'normal',
    ADD COLUMN IF NOT EXISTS health_status text NOT NULL DEFAULT 'unknown',
    ADD COLUMN IF NOT EXISTS health_changed_at timestamptz,
    ADD COLUMN IF NOT EXISTS last_execution_at timestamptz,
    ADD COLUMN IF NOT EXISTS last_execution_status text,
    ADD COLUMN IF NOT EXISTS last_error_at timestamptz,
    ADD COLUMN IF NOT EXISTS last_error_message text,
    ADD COLUMN IF NOT EXISTS last_synced_at timestamptz,
    ADD COLUMN IF NOT EXISTS classification_source text NOT NULL DEFAULT 'manual',
    ADD COLUMN IF NOT EXISTS classified_at timestamptz,
    ADD COLUMN IF NOT EXISTS classified_by uuid REFERENCES public.workers(id) ON DELETE SET NULL;

ALTER TABLE public.automations
    ADD CONSTRAINT automations_scope_check CHECK (scope IN ('internal', 'client', 'unclassified')),
    ADD CONSTRAINT automations_scope_company_check CHECK (
        (scope = 'client' AND company_id IS NOT NULL)
        OR (scope IN ('internal', 'unclassified') AND company_id IS NULL)
    ),
    ADD CONSTRAINT automations_criticality_check CHECK (criticality IN ('low', 'normal', 'high', 'critical')),
    ADD CONSTRAINT automations_health_check CHECK (health_status IN ('healthy', 'warning', 'failing', 'inactive', 'unknown')),
    ADD CONSTRAINT automations_classification_source_check CHECK (classification_source IN ('manual', 'tag', 'folder', 'none')),
    ADD CONSTRAINT automations_external_requires_connection CHECK (external_id IS NULL OR connection_id IS NOT NULL),
    ADD CONSTRAINT automations_text_lengths_check CHECK (
        (external_id IS NULL OR char_length(external_id) <= 200)
        AND (external_url IS NULL OR char_length(external_url) <= 1000)
        AND (external_project_name IS NULL OR char_length(external_project_name) <= 200)
        AND (external_folder_path IS NULL OR char_length(external_folder_path) <= 500)
        AND (purpose IS NULL OR char_length(purpose) <= 2000)
        AND (technology IS NULL OR char_length(technology) <= 300)
        AND (last_error_message IS NULL OR char_length(last_error_message) <= 2000)
        AND cardinality(external_tags) <= 50
        AND cardinality(integrations) <= 100
    );

CREATE UNIQUE INDEX IF NOT EXISTS automations_connection_external_uidx
    ON public.automations (connection_id, external_id) WHERE external_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS automations_scope_idx ON public.automations (scope, health_status);
CREATE INDEX IF NOT EXISTS automations_company_idx ON public.automations (company_id) WHERE company_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS automations_project_idx ON public.automations (project_id) WHERE project_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS automations_owner_idx ON public.automations (owner_worker_id) WHERE owner_worker_id IS NOT NULL;

COMMENT ON COLUMN public.automations.scope IS 'internal = proceso propio de Modira (sin empresa) · client = automatización de un cliente (company_id obligatorio) · unclassified = detectada en el proveedor y pendiente de clasificar en el CRM.';
COMMENT ON COLUMN public.automations.estado IS 'Ciclo de vida en Modira (activo/pausado/cancelado/finalizado). El estado en el proveedor está en external_active/external_archived.';
COMMENT ON COLUMN public.automations.health_status IS 'Salud calculada a partir de las ejecuciones sincronizadas: healthy, warning (fallos recientes ya recuperados), failing (última ejecución con error), inactive (desactivada/archivada/ausente en el proveedor), unknown (sin ejecuciones).';

-- Proyecto coherente con el ámbito: solo automatizaciones de cliente y del mismo cliente.
CREATE OR REPLACE FUNCTION public.validate_automation_scope_links()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_project_company uuid;
BEGIN
    IF NEW.project_id IS NOT NULL THEN
        SELECT p.company_id INTO v_project_company FROM public.projects p WHERE p.id = NEW.project_id;
        IF NEW.scope <> 'client' THEN
            RAISE EXCEPTION 'Solo una automatización de cliente puede vincularse a un proyecto';
        END IF;
        IF v_project_company IS DISTINCT FROM NEW.company_id THEN
            RAISE EXCEPTION 'El proyecto no pertenece a la empresa de la automatización';
        END IF;
    END IF;
    IF NEW.provider_code IS DISTINCT FROM OLD.provider_code AND TG_OP = 'UPDATE' AND OLD.connection_id IS NOT NULL THEN
        RAISE EXCEPTION 'No se puede cambiar el proveedor de una automatización sincronizada';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS automations_validate_scope_links ON public.automations;
CREATE TRIGGER automations_validate_scope_links
    BEFORE INSERT OR UPDATE OF scope, company_id, project_id, provider_code ON public.automations
    FOR EACH ROW EXECUTE FUNCTION public.validate_automation_scope_links();

-- ---------------------------------------------------------------------
-- 4. Ampliación de automation_runs
-- ---------------------------------------------------------------------
ALTER TABLE public.automation_runs ALTER COLUMN company_id DROP NOT NULL;
ALTER TABLE public.automation_runs DROP CONSTRAINT IF EXISTS automation_runs_estado_check;
ALTER TABLE public.automation_runs ADD CONSTRAINT automation_runs_estado_check
    CHECK (estado IN ('pendiente', 'ejecutando', 'exito', 'error', 'cancelado', 'en_espera', 'desconocido'));

ALTER TABLE public.automation_runs
    ADD COLUMN IF NOT EXISTS connection_id uuid REFERENCES public.automation_connections(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS external_id text,
    ADD COLUMN IF NOT EXISTS external_status text,
    ADD COLUMN IF NOT EXISTS trigger_mode text,
    ADD COLUMN IF NOT EXISTS finished boolean,
    ADD COLUMN IF NOT EXISTS retry_of_external_id text,
    ADD COLUMN IF NOT EXISTS retry_success_external_id text,
    ADD COLUMN IF NOT EXISTS wait_until timestamptz,
    ADD COLUMN IF NOT EXISTS error_node text,
    ADD COLUMN IF NOT EXISTS error_type text,
    ADD COLUMN IF NOT EXISTS synced_at timestamptz;

ALTER TABLE public.automation_runs ADD CONSTRAINT automation_runs_external_lengths_check CHECK (
    (external_id IS NULL OR char_length(external_id) <= 200)
    AND (external_status IS NULL OR char_length(external_status) <= 40)
    AND (trigger_mode IS NULL OR char_length(trigger_mode) <= 40)
    AND (error_node IS NULL OR char_length(error_node) <= 300)
    AND (error_type IS NULL OR char_length(error_type) <= 200)
    AND (error IS NULL OR char_length(error) <= 4000)
);

CREATE UNIQUE INDEX IF NOT EXISTS automation_runs_connection_external_uidx
    ON public.automation_runs (connection_id, external_id) WHERE external_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS automation_runs_automation_time_idx
    ON public.automation_runs (automation_id, COALESCE(inicio, created_at) DESC);
CREATE INDEX IF NOT EXISTS automation_runs_errors_idx
    ON public.automation_runs (COALESCE(inicio, created_at) DESC) WHERE estado = 'error';

-- La empresa de la ejecución debe coincidir con la de la automatización
-- (NULL = interna o sin clasificar).
CREATE OR REPLACE FUNCTION public.validate_automation_run_company()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_company_id uuid;
BEGIN
    SELECT a.company_id INTO v_company_id FROM public.automations a WHERE a.id = NEW.automation_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'La automatización indicada no existe';
    END IF;
    IF v_company_id IS DISTINCT FROM NEW.company_id THEN
        RAISE EXCEPTION 'automation_runs.company_id no coincide con la empresa de la automatización';
    END IF;
    RETURN NEW;
END;
$$;

-- Al reclasificar una automatización se arrastra la empresa de sus ejecuciones.
CREATE OR REPLACE FUNCTION public.propagate_automation_company_to_runs()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NEW.company_id IS DISTINCT FROM OLD.company_id THEN
        UPDATE public.automation_runs SET company_id = NEW.company_id WHERE automation_id = NEW.id;
        UPDATE public.automation_incidents SET company_id = NEW.company_id, scope = NEW.scope WHERE automation_id = NEW.id;
    ELSIF NEW.scope IS DISTINCT FROM OLD.scope THEN
        UPDATE public.automation_incidents SET scope = NEW.scope WHERE automation_id = NEW.id;
    END IF;
    RETURN NEW;
END;
$$;

-- El límite de escrituras de trabajadores sobre automation_runs (migración
-- 185) debe contar solo escrituras directas: al reclasificar una
-- automatización se actualizan en cascada todas sus ejecuciones y no son
-- operaciones del trabajador. Mismo trigger y función, solo con condición.
DROP TRIGGER IF EXISTS worker_write_rate_limit_automation_runs ON public.automation_runs;
CREATE TRIGGER worker_write_rate_limit_automation_runs
    BEFORE INSERT OR DELETE OR UPDATE ON public.automation_runs
    FOR EACH ROW WHEN (pg_trigger_depth() = 0)
    EXECUTE FUNCTION public.enforce_worker_write_rate_limit();

-- ---------------------------------------------------------------------
-- 5. Historial de actividad
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.automation_events (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    automation_id   uuid REFERENCES public.automations(id) ON DELETE CASCADE,
    connection_id   uuid REFERENCES public.automation_connections(id) ON DELETE CASCADE,
    event_type      text NOT NULL CHECK (event_type ~ '^[a-z_]{3,60}$'),
    severity        text NOT NULL DEFAULT 'info' CHECK (severity IN ('info', 'warning', 'error')),
    title           text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 300),
    detail          text CHECK (detail IS NULL OR char_length(detail) <= 4000),
    data            jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (pg_column_size(data) <= 16384),
    source          text NOT NULL DEFAULT 'system' CHECK (source IN ('system', 'sync', 'worker')),
    actor_worker_id uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    occurred_at     timestamptz NOT NULL DEFAULT now(),
    created_at      timestamptz NOT NULL DEFAULT now(),
    CHECK (automation_id IS NOT NULL OR connection_id IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS automation_events_automation_idx ON public.automation_events (automation_id, occurred_at DESC);
CREATE INDEX IF NOT EXISTS automation_events_connection_idx ON public.automation_events (connection_id, occurred_at DESC);
COMMENT ON TABLE public.automation_events IS 'Historial append-only de cambios detectados por la sincronización y de acciones de trabajadores sobre automatizaciones y conexiones.';

-- ---------------------------------------------------------------------
-- 6. Incidencias
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.automation_incidents (
    id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    automation_id      uuid NOT NULL REFERENCES public.automations(id) ON DELETE CASCADE,
    company_id         uuid REFERENCES public.companies(id) ON DELETE CASCADE,
    scope              text NOT NULL CHECK (scope IN ('internal', 'client', 'unclassified')),
    title              text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 1 AND 200),
    description        text CHECK (description IS NULL OR char_length(description) <= 5000),
    severity           text NOT NULL DEFAULT 'medium' CHECK (severity IN ('low', 'medium', 'high', 'critical')),
    status             text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'investigating', 'resolved', 'dismissed')),
    source             text NOT NULL DEFAULT 'manual' CHECK (source IN ('execution_failure', 'monitoring', 'manual', 'client_report')),
    opened_at          timestamptz NOT NULL DEFAULT now(),
    first_failure_at   timestamptz,
    last_failure_at    timestamptz,
    failure_count      integer NOT NULL DEFAULT 0 CHECK (failure_count >= 0),
    first_run_id       uuid REFERENCES public.automation_runs(id) ON DELETE SET NULL,
    last_run_id        uuid REFERENCES public.automation_runs(id) ON DELETE SET NULL,
    last_error_message text CHECK (last_error_message IS NULL OR char_length(last_error_message) <= 2000),
    recovered_at       timestamptz,
    assigned_worker_id uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    opened_by          uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    resolution         text CHECK (resolution IS NULL OR char_length(resolution) <= 5000),
    resolved_at        timestamptz,
    resolved_by        uuid REFERENCES public.workers(id) ON DELETE SET NULL,
    support_ticket_id  uuid REFERENCES public.support_tickets(id) ON DELETE SET NULL,
    created_at         timestamptz NOT NULL DEFAULT now(),
    updated_at         timestamptz NOT NULL DEFAULT now(),
    CHECK ((scope = 'client') = (company_id IS NOT NULL)),
    CHECK (status NOT IN ('resolved', 'dismissed') OR resolved_at IS NOT NULL)
);
-- Una sola incidencia automática abierta por automatización: los fallos
-- posteriores se acumulan en ella (sin duplicados).
CREATE UNIQUE INDEX IF NOT EXISTS automation_incidents_one_open_failure_uidx
    ON public.automation_incidents (automation_id)
    WHERE source = 'execution_failure' AND status IN ('open', 'investigating');
CREATE INDEX IF NOT EXISTS automation_incidents_status_idx ON public.automation_incidents (status, severity, opened_at DESC);
CREATE INDEX IF NOT EXISTS automation_incidents_automation_idx ON public.automation_incidents (automation_id, opened_at DESC);
CREATE INDEX IF NOT EXISTS automation_incidents_company_idx ON public.automation_incidents (company_id) WHERE company_id IS NOT NULL;

DROP TRIGGER IF EXISTS automation_incidents_updated_at ON public.automation_incidents;
CREATE TRIGGER automation_incidents_updated_at BEFORE UPDATE ON public.automation_incidents
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();
DROP TRIGGER IF EXISTS automation_connections_updated_at ON public.automation_connections;
CREATE TRIGGER automation_connections_updated_at BEFORE UPDATE ON public.automation_connections
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();
DROP TRIGGER IF EXISTS automation_providers_updated_at ON public.automation_providers;
CREATE TRIGGER automation_providers_updated_at BEFORE UPDATE ON public.automation_providers
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

DROP TRIGGER IF EXISTS automations_propagate_company ON public.automations;
CREATE TRIGGER automations_propagate_company AFTER UPDATE OF company_id, scope ON public.automations
    FOR EACH ROW EXECUTE FUNCTION public.propagate_automation_company_to_runs();

-- ---------------------------------------------------------------------
-- 7. Registro de sincronizaciones
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.automation_sync_runs (
    id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    connection_id        uuid NOT NULL REFERENCES public.automation_connections(id) ON DELETE CASCADE,
    batch_id             uuid NOT NULL,
    kind                 text NOT NULL CHECK (kind IN ('incremental', 'full')),
    trigger              text NOT NULL DEFAULT 'agent' CHECK (trigger IN ('agent', 'manual_resync', 'retry', 'initial')),
    status               text NOT NULL DEFAULT 'running' CHECK (status IN ('running', 'success', 'partial', 'error')),
    attempt              integer NOT NULL DEFAULT 1 CHECK (attempt BETWEEN 1 AND 1000),
    started_at           timestamptz NOT NULL DEFAULT now(),
    finished_at          timestamptz,
    workflows_received   integer NOT NULL DEFAULT 0,
    workflows_created    integer NOT NULL DEFAULT 0,
    workflows_updated    integer NOT NULL DEFAULT 0,
    workflows_missing    integer NOT NULL DEFAULT 0,
    executions_received  integer NOT NULL DEFAULT 0,
    executions_created   integer NOT NULL DEFAULT 0,
    executions_updated   integer NOT NULL DEFAULT 0,
    incidents_opened     integer NOT NULL DEFAULT 0,
    item_errors          jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (pg_column_size(item_errors) <= 32768),
    error_message        text CHECK (error_message IS NULL OR char_length(error_message) <= 2000),
    agent_version        text CHECK (agent_version IS NULL OR char_length(agent_version) <= 40),
    UNIQUE (connection_id, batch_id)
);
CREATE INDEX IF NOT EXISTS automation_sync_runs_connection_idx ON public.automation_sync_runs (connection_id, started_at DESC);
COMMENT ON TABLE public.automation_sync_runs IS 'Un registro por lote recibido del agente. (connection_id, batch_id) hace idempotentes los reintentos.';

-- ---------------------------------------------------------------------
-- 8. Notificaciones: nuevo tipo para trabajadores
-- ---------------------------------------------------------------------
ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_tipo_check;
ALTER TABLE public.notifications ADD CONSTRAINT notifications_tipo_check CHECK (tipo = ANY (ARRAY[
    'milestone_completed', 'information_requested', 'project_update', 'document_available',
    'quotation', 'invoice', 'project_change_request', 'maintenance_proposal', 'system',
    'automation', 'service_coverage'
]));

-- ---------------------------------------------------------------------
-- 9. Permisos RBAC (aditivos: no se modifica ningún permiso existente)
-- ---------------------------------------------------------------------
INSERT INTO public.worker_permissions (code, resource, action, description) VALUES
  ('automations.integrations.manage', 'automations', 'integrations.manage',
   'Crear y desactivar conexiones con proveedores de automatización y rotar el token del agente de sincronización.')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM public.worker_roles r
JOIN public.worker_permissions p ON p.code = 'automations.integrations.manage'
WHERE r.code IN ('direction', 'developer')
ON CONFLICT DO NOTHING;

-- ---------------------------------------------------------------------
-- 10. RLS
-- ---------------------------------------------------------------------
ALTER TABLE public.automation_providers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.automation_connections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.automation_connection_secrets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.automation_sync_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.automation_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.automation_incidents ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.automation_connection_secrets FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON
    public.automation_providers, public.automation_connections, public.automation_sync_runs,
    public.automation_events, public.automation_incidents
FROM anon, authenticated;
REVOKE ALL ON public.automation_providers, public.automation_connections, public.automation_sync_runs,
    public.automation_events, public.automation_incidents FROM anon;
-- Este proyecto no tiene privilegios por defecto: lectura explícita para
-- authenticated (filtrada por RLS) y acceso completo para service_role.
GRANT SELECT ON public.automation_providers, public.automation_connections, public.automation_sync_runs,
    public.automation_events, public.automation_incidents TO authenticated;
GRANT ALL ON public.automation_providers, public.automation_connections, public.automation_connection_secrets,
    public.automation_sync_runs, public.automation_events, public.automation_incidents TO service_role;

DROP POLICY IF EXISTS automation_providers_worker_select ON public.automation_providers;
CREATE POLICY automation_providers_worker_select ON public.automation_providers
    FOR SELECT TO authenticated USING (public.current_user_is_worker() AND public.current_worker_has_permission('automations.read'));

DROP POLICY IF EXISTS automation_connections_worker_select ON public.automation_connections;
CREATE POLICY automation_connections_worker_select ON public.automation_connections
    FOR SELECT TO authenticated USING (public.current_user_is_worker() AND public.current_worker_has_permission('automations.read'));

DROP POLICY IF EXISTS automation_sync_runs_worker_select ON public.automation_sync_runs;
CREATE POLICY automation_sync_runs_worker_select ON public.automation_sync_runs
    FOR SELECT TO authenticated USING (public.current_user_is_worker() AND public.current_worker_has_permission('automations.read'));

DROP POLICY IF EXISTS automation_events_worker_select ON public.automation_events;
CREATE POLICY automation_events_worker_select ON public.automation_events
    FOR SELECT TO authenticated USING (public.current_user_is_worker() AND public.current_worker_has_permission('automations.read'));

DROP POLICY IF EXISTS automation_incidents_worker_select ON public.automation_incidents;
CREATE POLICY automation_incidents_worker_select ON public.automation_incidents
    FOR SELECT TO authenticated USING (public.current_user_is_worker() AND public.current_worker_has_permission('automations.read'));

-- ---------------------------------------------------------------------
-- 11. Funciones auxiliares internas
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.current_worker_id()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT w.id FROM public.workers w
    WHERE w.auth_user_id = auth.uid() AND w.is_active = TRUE AND public.current_user_is_worker()
    LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.automation_log_event(
    p_automation_id uuid, p_connection_id uuid, p_event_type text, p_title text,
    p_detail text DEFAULT NULL, p_data jsonb DEFAULT '{}'::jsonb,
    p_severity text DEFAULT 'info', p_source text DEFAULT 'system', p_actor uuid DEFAULT NULL,
    p_occurred_at timestamptz DEFAULT now()
) RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    INSERT INTO public.automation_events (automation_id, connection_id, event_type, title, detail, data, severity, source, actor_worker_id, occurred_at)
    VALUES (p_automation_id, p_connection_id, p_event_type, left(p_title, 300), left(p_detail, 4000),
            COALESCE(p_data, '{}'::jsonb), p_severity, p_source, p_actor, COALESCE(p_occurred_at, now()));
$$;

-- Notifica a un trabajador concreto o, si no hay, a todos los trabajadores
-- activos con el permiso indicado. Nunca a clientes.
CREATE OR REPLACE FUNCTION public.notify_workers(
    p_worker_id uuid, p_fallback_permission text, p_tipo text, p_title text, p_message text, p_metadata jsonb
) RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_count integer := 0;
BEGIN
    IF p_worker_id IS NOT NULL THEN
        INSERT INTO public.notifications (user_id, tipo, titulo, mensaje, metadata)
        SELECT w.auth_user_id, p_tipo, left(p_title, 200), left(p_message, 2000), p_metadata
        FROM public.workers w WHERE w.id = p_worker_id AND w.is_active;
        GET DIAGNOSTICS v_count = ROW_COUNT;
    END IF;
    IF v_count = 0 AND p_fallback_permission IS NOT NULL THEN
        INSERT INTO public.notifications (user_id, tipo, titulo, mensaje, metadata)
        SELECT DISTINCT w.auth_user_id, p_tipo, left(p_title, 200), left(p_message, 2000), p_metadata
        FROM public.workers w
        JOIN public.worker_role_assignments wra ON wra.worker_auth_user_id = w.auth_user_id
        JOIN public.worker_roles wr ON wr.id = wra.role_id AND wr.is_active
        JOIN public.worker_role_permissions wrp ON wrp.role_id = wr.id
        JOIN public.worker_permissions wp ON wp.id = wrp.permission_id AND wp.code = p_fallback_permission
        WHERE w.is_active;
        GET DIAGNOSTICS v_count = ROW_COUNT;
    END IF;
    RETURN v_count;
END;
$$;

-- Salud a partir de las últimas ejecuciones.
CREATE OR REPLACE FUNCTION public.automation_compute_health(p_automation_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_a public.automations;
    v_last text;
    v_recent_errors integer;
BEGIN
    SELECT * INTO v_a FROM public.automations WHERE id = p_automation_id;
    IF NOT FOUND THEN RETURN 'unknown'; END IF;
    IF v_a.external_missing_since IS NOT NULL OR v_a.external_archived OR v_a.estado IN ('cancelado', 'finalizado') THEN
        RETURN 'inactive';
    END IF;
    SELECT r.estado INTO v_last FROM public.automation_runs r
    WHERE r.automation_id = p_automation_id AND r.estado IN ('exito', 'error', 'cancelado')
    ORDER BY COALESCE(r.inicio, r.created_at) DESC LIMIT 1;
    IF v_last = 'error' THEN RETURN 'failing'; END IF;
    IF v_a.external_active IS FALSE AND v_a.connection_id IS NOT NULL THEN RETURN 'inactive'; END IF;
    IF v_last IS NULL THEN RETURN 'unknown'; END IF;
    SELECT count(*) INTO v_recent_errors FROM public.automation_runs r
    WHERE r.automation_id = p_automation_id AND r.estado = 'error'
      AND COALESCE(r.inicio, r.created_at) > now() - interval '24 hours';
    IF v_recent_errors > 0 THEN RETURN 'warning'; END IF;
    RETURN 'healthy';
END;
$$;

CREATE OR REPLACE FUNCTION public.automation_refresh_health(p_automation_id uuid, p_source text DEFAULT 'sync')
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old text;
    v_new text;
    v_conn uuid;
    v_labels jsonb := '{"healthy":"Correcta","warning":"Con avisos","failing":"Con fallos","inactive":"Inactiva","unknown":"Sin datos"}'::jsonb;
BEGIN
    SELECT health_status, connection_id INTO v_old, v_conn FROM public.automations WHERE id = p_automation_id;
    v_new := public.automation_compute_health(p_automation_id);
    IF v_new IS DISTINCT FROM v_old THEN
        UPDATE public.automations SET health_status = v_new, health_changed_at = now() WHERE id = p_automation_id;
        PERFORM public.automation_log_event(p_automation_id, v_conn, 'health_changed',
            'Salud: ' || COALESCE(v_labels ->> v_old, v_old) || ' → ' || COALESCE(v_labels ->> v_new, v_new),
            NULL, jsonb_build_object('from', v_old, 'to', v_new),
            CASE WHEN v_new = 'failing' THEN 'error' WHEN v_new = 'warning' THEN 'warning' ELSE 'info' END, p_source);
    END IF;
    RETURN v_new;
END;
$$;

-- ---------------------------------------------------------------------
-- 12. Autenticación del agente e ingesta (solo service_role)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.automation_agent_authenticate(p_connection_id uuid, p_token_hash text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_conn public.automation_connections;
BEGIN
    IF p_connection_id IS NULL OR p_token_hash IS NULL OR p_token_hash !~ '^[0-9a-f]{64}$' THEN
        RETURN NULL;
    END IF;
    SELECT c.* INTO v_conn FROM public.automation_connections c
    JOIN public.automation_connection_secrets s ON s.connection_id = c.id
    WHERE c.id = p_connection_id AND s.token_hash = p_token_hash;
    IF NOT FOUND OR v_conn.status = 'disabled' THEN
        RETURN NULL;
    END IF;
    UPDATE public.automation_connections SET last_seen_at = now() WHERE id = v_conn.id;
    RETURN jsonb_build_object(
        'id', v_conn.id, 'provider_code', v_conn.provider_code, 'name', v_conn.name,
        'editor_base_url', v_conn.editor_base_url, 'status', v_conn.status,
        'sync_cursor', v_conn.sync_cursor, 'last_full_sync_at', v_conn.last_full_sync_at,
        'resync_requested_at', v_conn.resync_requested_at,
        'expected_sync_interval_seconds', v_conn.expected_sync_interval_seconds
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.automation_agent_heartbeat(p_connection_id uuid, p_info jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_conn public.automation_connections;
BEGIN
    UPDATE public.automation_connections
    SET last_seen_at = now(),
        agent_info = COALESCE(p_info -> 'agent', agent_info),
        edition = COALESCE(left(p_info -> 'instance' ->> 'edition', 80), edition),
        version = COALESCE(left(p_info -> 'instance' ->> 'version', 80), version),
        capabilities = COALESCE(p_info -> 'instance' -> 'capabilities', capabilities),
        editor_base_url = COALESCE(NULLIF(p_info -> 'instance' ->> 'editor_base_url', ''), editor_base_url)
    WHERE id = p_connection_id
    RETURNING * INTO v_conn;
    RETURN jsonb_build_object(
        'sync_cursor', v_conn.sync_cursor, 'last_full_sync_at', v_conn.last_full_sync_at,
        'resync_requested_at', v_conn.resync_requested_at, 'status', v_conn.status
    );
END;
$$;

-- Ingesta de un lote normalizado (independiente del proveedor).
-- p_batch:
-- { batch_id, kind: incremental|full, trigger, attempt, agent_version, cursor,
--   resync_ack: timestamptz|null,
--   workflows: [{ external_id, name, active, archived, created_at, updated_at,
--                 project_id, project_name, folder_id, folder_path, tags[],
--                 trigger_types[], integrations[], node_count,
--                 error_workflow_configured, url }],
--   present_workflow_ids: [..] (solo full),
--   executions: [{ external_id, workflow_external_id, status, mode, started_at,
--                  stopped_at, finished, retry_of, retry_success_id, wait_till,
--                  error: { message, node, type } }] }
CREATE OR REPLACE FUNCTION public.automation_ingest(p_connection_id uuid, p_batch jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_conn       public.automation_connections;
    v_batch_id   uuid;
    v_kind       text;
    v_sync       public.automation_sync_runs;
    v_existing   public.automation_sync_runs;
    v_wf         jsonb;
    v_ex         jsonb;
    v_auto       public.automations;
    v_old        public.automations;
    v_run        public.automation_runs;
    v_old_run    public.automation_runs;
    v_new_auto   boolean;
    v_new_run    boolean;
    v_scope      text;
    v_company    uuid;
    v_class_src  text;
    v_tags       text[];
    v_estado     text;
    v_started    timestamptz;
    v_stopped    timestamptz;
    v_errmsg     text;
    v_incident   public.automation_incidents;
    v_touched    uuid[] := '{}';
    v_errors     jsonb := '[]'::jsonb;
    v_wf_created int := 0; v_wf_updated int := 0; v_wf_missing int := 0;
    v_ex_created int := 0; v_ex_updated int := 0; v_inc_opened int := 0;
    v_present    text[];
    v_aid        uuid;
    v_status     text;
    v_match_count int;
BEGIN
    SELECT * INTO v_conn FROM public.automation_connections WHERE id = p_connection_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Conexión desconocida'; END IF;
    IF v_conn.status = 'disabled' THEN RAISE EXCEPTION 'La conexión está desactivada'; END IF;

    v_batch_id := (p_batch ->> 'batch_id')::uuid;
    v_kind := COALESCE(p_batch ->> 'kind', 'incremental');
    IF v_batch_id IS NULL OR v_kind NOT IN ('incremental', 'full') THEN
        RAISE EXCEPTION 'Lote no válido';
    END IF;

    -- Idempotencia: un lote ya aplicado no se vuelve a aplicar.
    SELECT * INTO v_existing FROM public.automation_sync_runs
    WHERE connection_id = p_connection_id AND batch_id = v_batch_id;
    IF FOUND AND v_existing.status IN ('success', 'partial') THEN
        RETURN jsonb_build_object('status', 'duplicate', 'sync_run_id', v_existing.id,
            'sync_cursor', v_conn.sync_cursor);
    END IF;
    IF FOUND THEN
        UPDATE public.automation_sync_runs SET status = 'running', attempt = attempt + 1, started_at = now(),
            finished_at = NULL, error_message = NULL
        WHERE id = v_existing.id RETURNING * INTO v_sync;
    ELSE
        INSERT INTO public.automation_sync_runs (connection_id, batch_id, kind, trigger, attempt, agent_version)
        VALUES (p_connection_id, v_batch_id, v_kind,
                CASE WHEN p_batch ->> 'trigger' IN ('agent', 'manual_resync', 'retry', 'initial') THEN p_batch ->> 'trigger' ELSE 'agent' END,
                GREATEST(1, LEAST(1000, COALESCE((p_batch ->> 'attempt')::int, 1))),
                left(p_batch ->> 'agent_version', 40))
        RETURNING * INTO v_sync;
    END IF;

    -- ---------------- Workflows ----------------
    FOR v_wf IN SELECT * FROM jsonb_array_elements(COALESCE(p_batch -> 'workflows', '[]'::jsonb)) LOOP
        BEGIN
            IF COALESCE(v_wf ->> 'external_id', '') = '' OR COALESCE(btrim(v_wf ->> 'name'), '') = '' THEN
                RAISE EXCEPTION 'workflow sin id o nombre';
            END IF;
            SELECT ARRAY(SELECT left(x, 60) FROM jsonb_array_elements_text(COALESCE(v_wf -> 'tags', '[]'::jsonb)) x LIMIT 50) INTO v_tags;

            SELECT * INTO v_old FROM public.automations
            WHERE connection_id = p_connection_id AND external_id = v_wf ->> 'external_id' FOR UPDATE;
            v_new_auto := NOT FOUND;

            -- Clasificación automática solo si nunca se clasificó a mano:
            -- etiqueta "modira-interna" → interna; "cliente-<8 primeros
            -- caracteres del código de empresa>" → ese cliente (si es único);
            -- carpeta raíz "Modira · Internas" → interna.
            v_scope := 'unclassified'; v_company := NULL; v_class_src := 'none';
            IF EXISTS (SELECT 1 FROM unnest(v_tags) t WHERE lower(t) IN ('modira-interna', 'modira:interna', 'interna')) THEN
                v_scope := 'internal'; v_class_src := 'tag';
            ELSE
                SELECT count(*), min(c.id::text)::uuid INTO v_match_count, v_company
                FROM public.companies c, unnest(v_tags) t
                WHERE lower(t) ~ '^cliente[-:]' AND length(t) >= 12
                  AND lower(c.company_code) LIKE lower(regexp_replace(t, '^cliente[-:]', '', 'i')) || '%';
                IF v_match_count = 1 THEN
                    v_scope := 'client'; v_class_src := 'tag';
                ELSE
                    v_company := NULL;
                    IF lower(COALESCE(v_wf ->> 'folder_path', '')) LIKE 'modira%internas%' THEN
                        v_scope := 'internal'; v_class_src := 'folder';
                    END IF;
                END IF;
            END IF;

            IF v_new_auto THEN
                INSERT INTO public.automations (
                    nombre, descripcion, estado, scope, company_id, provider_code, connection_id, external_id,
                    external_url, external_project_id, external_project_name, external_folder_id, external_folder_path,
                    external_tags, external_active, external_archived, external_created_at, external_updated_at,
                    trigger_types, integrations, node_count, error_workflow_configured, frecuencia,
                    classification_source, classified_at, last_synced_at, health_status
                ) VALUES (
                    left(btrim(v_wf ->> 'name'), 200), NULL,
                    CASE WHEN COALESCE((v_wf ->> 'archived')::boolean, false) THEN 'finalizado' ELSE 'activo' END,
                    v_scope, v_company, v_conn.provider_code, p_connection_id, left(v_wf ->> 'external_id', 200),
                    left(v_wf ->> 'url', 1000), left(v_wf ->> 'project_id', 200), left(v_wf ->> 'project_name', 200),
                    left(v_wf ->> 'folder_id', 200), left(v_wf ->> 'folder_path', 500),
                    v_tags, (v_wf ->> 'active')::boolean, COALESCE((v_wf ->> 'archived')::boolean, false),
                    (v_wf ->> 'created_at')::timestamptz, (v_wf ->> 'updated_at')::timestamptz,
                    ARRAY(SELECT left(x, 80) FROM jsonb_array_elements_text(COALESCE(v_wf -> 'trigger_types', '[]'::jsonb)) x LIMIT 20),
                    ARRAY(SELECT left(x, 80) FROM jsonb_array_elements_text(COALESCE(v_wf -> 'integrations', '[]'::jsonb)) x LIMIT 100),
                    (v_wf ->> 'node_count')::int, (v_wf ->> 'error_workflow_configured')::boolean,
                    left(v_wf ->> 'frequency', 50),
                    v_class_src, CASE WHEN v_class_src <> 'none' THEN now() END, now(), 'unknown'
                ) RETURNING * INTO v_auto;
                v_wf_created := v_wf_created + 1;
                PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'detected',
                    'Detectada en ' || v_conn.name,
                    CASE v_scope WHEN 'internal' THEN 'Clasificada como interna por ' || CASE v_class_src WHEN 'tag' THEN 'etiqueta' ELSE 'carpeta' END || '.'
                                 WHEN 'client' THEN 'Asignada a cliente por etiqueta.'
                                 ELSE 'Pendiente de clasificar como interna o de cliente.' END,
                    jsonb_build_object('external_id', v_auto.external_id, 'scope', v_scope), 'info', 'sync');
            ELSE
                UPDATE public.automations SET
                    nombre = left(btrim(v_wf ->> 'name'), 200),
                    external_url = COALESCE(left(v_wf ->> 'url', 1000), external_url),
                    external_project_id = left(v_wf ->> 'project_id', 200),
                    external_project_name = left(v_wf ->> 'project_name', 200),
                    external_folder_id = left(v_wf ->> 'folder_id', 200),
                    external_folder_path = left(v_wf ->> 'folder_path', 500),
                    external_tags = v_tags,
                    external_active = (v_wf ->> 'active')::boolean,
                    external_archived = COALESCE((v_wf ->> 'archived')::boolean, false),
                    external_created_at = COALESCE((v_wf ->> 'created_at')::timestamptz, external_created_at),
                    external_updated_at = (v_wf ->> 'updated_at')::timestamptz,
                    external_missing_since = NULL,
                    trigger_types = ARRAY(SELECT left(x, 80) FROM jsonb_array_elements_text(COALESCE(v_wf -> 'trigger_types', '[]'::jsonb)) x LIMIT 20),
                    integrations = ARRAY(SELECT left(x, 80) FROM jsonb_array_elements_text(COALESCE(v_wf -> 'integrations', '[]'::jsonb)) x LIMIT 100),
                    node_count = (v_wf ->> 'node_count')::int,
                    error_workflow_configured = (v_wf ->> 'error_workflow_configured')::boolean,
                    frecuencia = COALESCE(left(v_wf ->> 'frequency', 50), frecuencia),
                    -- Auto-clasificación solo mientras siga sin clasificar.
                    scope = CASE WHEN v_old.scope = 'unclassified' AND v_scope <> 'unclassified' THEN v_scope ELSE scope END,
                    company_id = CASE WHEN v_old.scope = 'unclassified' AND v_scope <> 'unclassified' THEN v_company ELSE company_id END,
                    classification_source = CASE WHEN v_old.scope = 'unclassified' AND v_scope <> 'unclassified' THEN v_class_src ELSE classification_source END,
                    classified_at = CASE WHEN v_old.scope = 'unclassified' AND v_scope <> 'unclassified' THEN now() ELSE classified_at END,
                    last_synced_at = now()
                WHERE id = v_old.id
                RETURNING * INTO v_auto;
                IF v_auto.external_updated_at IS DISTINCT FROM v_old.external_updated_at
                   OR v_auto.nombre IS DISTINCT FROM v_old.nombre
                   OR v_auto.external_active IS DISTINCT FROM v_old.external_active
                   OR v_auto.external_archived IS DISTINCT FROM v_old.external_archived
                   OR v_old.external_missing_since IS NOT NULL THEN
                    v_wf_updated := v_wf_updated + 1;
                END IF;
                IF v_auto.nombre IS DISTINCT FROM v_old.nombre THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'renamed',
                        'Renombrada en el proveedor', NULL,
                        jsonb_build_object('from', v_old.nombre, 'to', v_auto.nombre), 'info', 'sync');
                END IF;
                IF v_auto.external_active IS DISTINCT FROM v_old.external_active THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id,
                        CASE WHEN v_auto.external_active THEN 'activated' ELSE 'deactivated' END,
                        CASE WHEN v_auto.external_active THEN 'Activada en el proveedor' ELSE 'Desactivada en el proveedor' END,
                        NULL, '{}'::jsonb, CASE WHEN v_auto.external_active THEN 'info' ELSE 'warning' END, 'sync');
                END IF;
                IF v_auto.external_archived AND NOT v_old.external_archived THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'archived',
                        'Archivada en el proveedor', NULL, '{}'::jsonb, 'warning', 'sync');
                END IF;
                IF v_old.external_missing_since IS NOT NULL THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'reappeared',
                        'Vuelve a estar disponible en el proveedor', NULL, '{}'::jsonb, 'info', 'sync');
                END IF;
                IF v_auto.external_folder_path IS DISTINCT FROM v_old.external_folder_path
                   OR v_auto.external_project_id IS DISTINCT FROM v_old.external_project_id THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'moved',
                        'Movida de carpeta o proyecto en el proveedor', NULL,
                        jsonb_build_object('from', COALESCE(v_old.external_folder_path, v_old.external_project_name),
                                           'to', COALESCE(v_auto.external_folder_path, v_auto.external_project_name)), 'info', 'sync');
                END IF;
                IF v_old.external_updated_at IS NOT NULL AND v_auto.external_updated_at IS DISTINCT FROM v_old.external_updated_at
                   AND v_auto.nombre IS NOT DISTINCT FROM v_old.nombre THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'modified',
                        'Workflow modificado en el proveedor', NULL,
                        jsonb_build_object('updated_at', v_auto.external_updated_at), 'info', 'sync');
                END IF;
                IF v_old.scope = 'unclassified' AND v_auto.scope <> 'unclassified' THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'classified',
                        CASE v_auto.scope WHEN 'internal' THEN 'Clasificada como interna' ELSE 'Asignada a cliente' END,
                        'Clasificación automática por ' || CASE v_class_src WHEN 'tag' THEN 'etiqueta' ELSE 'carpeta' END || '.',
                        jsonb_build_object('scope', v_auto.scope, 'company_id', v_auto.company_id), 'info', 'sync');
                END IF;
            END IF;
            v_touched := array_append(v_touched, v_auto.id);
        EXCEPTION WHEN OTHERS THEN
            v_errors := v_errors || jsonb_build_array(jsonb_build_object(
                'type', 'workflow', 'external_id', left(v_wf ->> 'external_id', 200), 'error', left(SQLERRM, 300)));
        END;
    END LOOP;

    -- ---------------- Ausentes (solo en sincronización completa) ----------------
    IF v_kind = 'full' AND jsonb_typeof(p_batch -> 'present_workflow_ids') = 'array' THEN
        SELECT ARRAY(SELECT jsonb_array_elements_text(p_batch -> 'present_workflow_ids')) INTO v_present;
        FOR v_aid IN
            SELECT a.id FROM public.automations a
            WHERE a.connection_id = p_connection_id AND a.external_id IS NOT NULL
              AND a.external_missing_since IS NULL AND NOT (a.external_id = ANY (v_present))
        LOOP
            UPDATE public.automations SET external_missing_since = now(), last_synced_at = now() WHERE id = v_aid;
            PERFORM public.automation_log_event(v_aid, p_connection_id, 'missing',
                'Ya no existe en el proveedor',
                'El workflow no aparece en la última sincronización completa (eliminado o sin acceso para la API key).',
                '{}'::jsonb, 'warning', 'sync');
            v_wf_missing := v_wf_missing + 1;
            v_touched := array_append(v_touched, v_aid);
        END LOOP;
    END IF;

    -- ---------------- Ejecuciones ----------------
    FOR v_ex IN SELECT * FROM jsonb_array_elements(COALESCE(p_batch -> 'executions', '[]'::jsonb)) LOOP
        BEGIN
            IF COALESCE(v_ex ->> 'external_id', '') = '' OR COALESCE(v_ex ->> 'workflow_external_id', '') = '' THEN
                RAISE EXCEPTION 'ejecución sin id o sin workflow';
            END IF;
            SELECT * INTO v_auto FROM public.automations
            WHERE connection_id = p_connection_id AND external_id = v_ex ->> 'workflow_external_id';
            IF NOT FOUND THEN
                RAISE EXCEPTION 'workflow % desconocido', left(v_ex ->> 'workflow_external_id', 60);
            END IF;

            v_status := lower(COALESCE(v_ex ->> 'status', 'unknown'));
            v_estado := CASE v_status
                WHEN 'success' THEN 'exito'
                WHEN 'error' THEN 'error'
                WHEN 'crashed' THEN 'error'
                WHEN 'failed' THEN 'error'
                WHEN 'canceled' THEN 'cancelado'
                WHEN 'cancelled' THEN 'cancelado'
                WHEN 'running' THEN 'ejecutando'
                WHEN 'new' THEN 'pendiente'
                WHEN 'waiting' THEN 'en_espera'
                ELSE 'desconocido' END;
            v_started := (v_ex ->> 'started_at')::timestamptz;
            v_stopped := (v_ex ->> 'stopped_at')::timestamptz;
            IF v_stopped IS NOT NULL AND v_started IS NOT NULL AND v_stopped < v_started THEN v_stopped := v_started; END IF;
            v_errmsg := NULLIF(left(btrim(v_ex -> 'error' ->> 'message'), 4000), '');
            IF v_estado = 'error' AND v_errmsg IS NULL THEN
                v_errmsg := CASE WHEN v_status = 'crashed' THEN 'La ejecución terminó de forma inesperada (crashed).' ELSE 'La ejecución terminó con error.' END;
            END IF;

            SELECT * INTO v_old_run FROM public.automation_runs
            WHERE connection_id = p_connection_id AND external_id = v_ex ->> 'external_id' FOR UPDATE;
            v_new_run := NOT FOUND;

            IF v_new_run THEN
                INSERT INTO public.automation_runs (
                    automation_id, company_id, estado, inicio, finalizacion, duracion_ms, error, resultado,
                    connection_id, external_id, external_status, trigger_mode, finished,
                    retry_of_external_id, retry_success_external_id, wait_until, error_node, error_type, synced_at
                ) VALUES (
                    v_auto.id, v_auto.company_id, v_estado, v_started, v_stopped,
                    CASE WHEN v_started IS NOT NULL AND v_stopped IS NOT NULL
                         THEN LEAST(2147483647, (extract(epoch FROM (v_stopped - v_started)) * 1000)::bigint)::int END,
                    v_errmsg, NULL,
                    p_connection_id, left(v_ex ->> 'external_id', 200), left(v_status, 40), left(v_ex ->> 'mode', 40),
                    (v_ex ->> 'finished')::boolean, left(v_ex ->> 'retry_of', 200), left(v_ex ->> 'retry_success_id', 200),
                    (v_ex ->> 'wait_till')::timestamptz, left(v_ex -> 'error' ->> 'node', 300), left(v_ex -> 'error' ->> 'type', 200), now()
                ) RETURNING * INTO v_run;
                v_ex_created := v_ex_created + 1;
            ELSE
                UPDATE public.automation_runs SET
                    estado = v_estado, inicio = COALESCE(v_started, inicio), finalizacion = COALESCE(v_stopped, finalizacion),
                    duracion_ms = CASE WHEN COALESCE(v_started, inicio) IS NOT NULL AND COALESCE(v_stopped, finalizacion) IS NOT NULL
                         THEN LEAST(2147483647, (extract(epoch FROM (COALESCE(v_stopped, finalizacion) - COALESCE(v_started, inicio))) * 1000)::bigint)::int
                         ELSE duracion_ms END,
                    error = v_errmsg, external_status = left(v_status, 40), finished = (v_ex ->> 'finished')::boolean,
                    retry_success_external_id = COALESCE(left(v_ex ->> 'retry_success_id', 200), retry_success_external_id),
                    wait_until = (v_ex ->> 'wait_till')::timestamptz,
                    error_node = left(v_ex -> 'error' ->> 'node', 300), error_type = left(v_ex -> 'error' ->> 'type', 200),
                    synced_at = now()
                WHERE id = v_old_run.id
                RETURNING * INTO v_run;
                IF v_old_run.estado IS DISTINCT FROM v_run.estado THEN
                    v_ex_updated := v_ex_updated + 1;
                END IF;
            END IF;

            -- Última ejecución conocida de la automatización.
            IF v_auto.last_execution_at IS NULL OR COALESCE(v_run.inicio, v_run.created_at) >= v_auto.last_execution_at THEN
                UPDATE public.automations SET
                    last_execution_at = COALESCE(v_run.inicio, v_run.created_at),
                    last_execution_status = v_run.estado
                WHERE id = v_auto.id;
            END IF;
            IF v_run.estado = 'exito' THEN
                UPDATE public.automations SET ultima_ejecucion_exitosa = GREATEST(COALESCE(ultima_ejecucion_exitosa, '-infinity'), COALESCE(v_run.finalizacion, v_run.inicio, v_run.created_at))
                WHERE id = v_auto.id;
            END IF;

            -- Fallo nuevo (o transición a fallo): incidencia sin duplicados.
            IF v_run.estado = 'error' AND (v_new_run OR v_old_run.estado IS DISTINCT FROM 'error') THEN
                UPDATE public.automations SET
                    last_error_at = GREATEST(COALESCE(last_error_at, '-infinity'), COALESCE(v_run.inicio, v_run.created_at)),
                    last_error_message = left(v_errmsg, 2000)
                WHERE id = v_auto.id;

                SELECT * INTO v_incident FROM public.automation_incidents
                WHERE automation_id = v_auto.id AND source = 'execution_failure' AND status IN ('open', 'investigating')
                FOR UPDATE;
                IF FOUND THEN
                    UPDATE public.automation_incidents SET
                        failure_count = failure_count + 1,
                        last_failure_at = GREATEST(COALESCE(last_failure_at, '-infinity'), COALESCE(v_run.inicio, v_run.created_at)),
                        last_run_id = v_run.id, last_error_message = left(v_errmsg, 2000), recovered_at = NULL
                    WHERE id = v_incident.id;
                ELSE
                    INSERT INTO public.automation_incidents (
                        automation_id, company_id, scope, title, description, severity, status, source,
                        first_failure_at, last_failure_at, failure_count, first_run_id, last_run_id,
                        last_error_message, assigned_worker_id
                    ) VALUES (
                        v_auto.id, v_auto.company_id, v_auto.scope,
                        left('Fallo en «' || v_auto.nombre || '»', 200),
                        'Incidencia abierta automáticamente por una ejecución fallida sincronizada desde ' || v_conn.name || '.',
                        CASE v_auto.criticality WHEN 'critical' THEN 'critical' WHEN 'high' THEN 'high' WHEN 'low' THEN 'low' ELSE 'medium' END,
                        'open', 'execution_failure',
                        COALESCE(v_run.inicio, v_run.created_at), COALESCE(v_run.inicio, v_run.created_at), 1, v_run.id, v_run.id,
                        left(v_errmsg, 2000), v_auto.owner_worker_id
                    ) RETURNING * INTO v_incident;
                    v_inc_opened := v_inc_opened + 1;
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'incident_opened',
                        'Incidencia abierta por ejecución fallida', left(v_errmsg, 4000),
                        jsonb_build_object('incident_id', v_incident.id, 'run_external_id', v_run.external_id, 'node', v_run.error_node),
                        'error', 'sync', NULL, COALESCE(v_run.inicio, now()));
                    PERFORM public.notify_workers(v_auto.owner_worker_id, 'automations.update', 'automation',
                        'Fallo en una automatización',
                        left('«' || v_auto.nombre || '» ha fallado' || COALESCE(' en el nodo «' || v_run.error_node || '»', '') || ': ' || v_errmsg, 2000),
                        jsonb_build_object('automation_id', v_auto.id, 'incident_id', v_incident.id, 'event', 'automation_failed'));
                END IF;
            ELSIF v_run.estado = 'exito' AND v_new_run THEN
                -- Recuperación: se anota en la incidencia abierta; la cierra una persona.
                UPDATE public.automation_incidents SET recovered_at = COALESCE(v_run.finalizacion, v_run.inicio, now())
                WHERE automation_id = v_auto.id AND source = 'execution_failure' AND status IN ('open', 'investigating')
                  AND recovered_at IS NULL AND last_failure_at <= COALESCE(v_run.inicio, now());
                IF FOUND THEN
                    PERFORM public.automation_log_event(v_auto.id, p_connection_id, 'recovered',
                        'Vuelve a ejecutarse correctamente', 'La incidencia sigue abierta hasta que alguien la revise y la cierre.',
                        jsonb_build_object('run_external_id', v_run.external_id), 'info', 'sync', NULL, COALESCE(v_run.inicio, now()));
                END IF;
            END IF;
            v_touched := array_append(v_touched, v_auto.id);
        EXCEPTION WHEN OTHERS THEN
            v_errors := v_errors || jsonb_build_array(jsonb_build_object(
                'type', 'execution', 'external_id', left(v_ex ->> 'external_id', 200), 'error', left(SQLERRM, 300)));
        END;
    END LOOP;

    -- Salud de todo lo tocado.
    FOR v_aid IN SELECT DISTINCT unnest(v_touched) LOOP
        PERFORM public.automation_refresh_health(v_aid, 'sync');
    END LOOP;

    UPDATE public.automation_sync_runs SET
        status = CASE WHEN jsonb_array_length(v_errors) = 0 THEN 'success' ELSE 'partial' END,
        finished_at = now(),
        workflows_received = jsonb_array_length(COALESCE(p_batch -> 'workflows', '[]'::jsonb)),
        workflows_created = v_wf_created, workflows_updated = v_wf_updated, workflows_missing = v_wf_missing,
        executions_received = jsonb_array_length(COALESCE(p_batch -> 'executions', '[]'::jsonb)),
        executions_created = v_ex_created, executions_updated = v_ex_updated, incidents_opened = v_inc_opened,
        item_errors = (SELECT COALESCE(jsonb_agg(e), '[]'::jsonb) FROM (SELECT e FROM jsonb_array_elements(v_errors) e LIMIT 100) s)
    WHERE id = v_sync.id
    RETURNING * INTO v_sync;

    UPDATE public.automation_connections SET
        last_seen_at = now(), last_sync_at = now(),
        last_sync_status = v_sync.status, last_sync_error = CASE WHEN v_sync.status = 'success' THEN NULL ELSE left(v_errors::text, 2000) END,
        last_full_sync_at = CASE WHEN v_kind = 'full' THEN now() ELSE last_full_sync_at END,
        sync_cursor = CASE WHEN jsonb_typeof(p_batch -> 'cursor') = 'object' AND pg_column_size(p_batch -> 'cursor') <= 4096
                           THEN p_batch -> 'cursor' ELSE sync_cursor END,
        resync_requested_at = CASE WHEN v_kind = 'full' AND resync_requested_at IS NOT NULL
                                        AND resync_requested_at <= COALESCE((p_batch ->> 'resync_ack')::timestamptz, '-infinity')
                                   THEN NULL ELSE resync_requested_at END,
        status = CASE WHEN status IN ('pending', 'degraded', 'error') THEN 'active' ELSE status END,
        stale_notified_at = NULL
    WHERE id = p_connection_id;

    RETURN jsonb_build_object(
        'status', v_sync.status, 'sync_run_id', v_sync.id,
        'workflows', jsonb_build_object('created', v_wf_created, 'updated', v_wf_updated, 'missing', v_wf_missing),
        'executions', jsonb_build_object('created', v_ex_created, 'updated', v_ex_updated),
        'incidents_opened', v_inc_opened, 'errors', v_sync.item_errors
    );
END;
$$;

-- Fallo global de un lote (la Edge Function lo registra para poder reintentar).
CREATE OR REPLACE FUNCTION public.automation_record_sync_failure(p_connection_id uuid, p_batch_id uuid, p_kind text, p_message text, p_attempt integer DEFAULT 1)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    INSERT INTO public.automation_sync_runs (connection_id, batch_id, kind, status, finished_at, error_message, attempt)
    VALUES (p_connection_id, p_batch_id, CASE WHEN p_kind = 'full' THEN 'full' ELSE 'incremental' END, 'error', now(), left(p_message, 2000),
            GREATEST(1, LEAST(1000, COALESCE(p_attempt, 1))))
    ON CONFLICT (connection_id, batch_id) DO UPDATE
        SET status = 'error', finished_at = now(), error_message = left(p_message, 2000),
            attempt = GREATEST(public.automation_sync_runs.attempt, EXCLUDED.attempt)
        WHERE public.automation_sync_runs.status NOT IN ('success', 'partial');
    UPDATE public.automation_connections
    SET last_sync_status = 'error', last_sync_error = left(p_message, 2000), last_seen_at = now()
    WHERE id = p_connection_id;
END;
$$;

-- ---------------------------------------------------------------------
-- 13. Supervisión periódica (pg_cron): agente sin sincronizar
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.automation_monitor_tick()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_conn public.automation_connections;
    v_count integer := 0;
BEGIN
    FOR v_conn IN
        SELECT * FROM public.automation_connections
        WHERE status IN ('active', 'pending', 'degraded')
          AND sync_mode = 'agent_push'
          AND COALESCE(last_sync_at, created_at) < now() - make_interval(secs => GREATEST(expected_sync_interval_seconds * 3, 900))
          AND stale_notified_at IS NULL
    LOOP
        UPDATE public.automation_connections SET status = 'degraded', stale_notified_at = now() WHERE id = v_conn.id;
        PERFORM public.automation_log_event(NULL, v_conn.id, 'sync_stale',
            'Sin sincronizar desde ' || COALESCE(to_char(v_conn.last_sync_at AT TIME ZONE 'Europe/Madrid', 'DD/MM/YYYY HH24:MI'), 'su alta'),
            'El agente local no ha enviado datos en el intervalo esperado. Los datos del CRM pueden estar desactualizados.',
            '{}'::jsonb, 'warning', 'system');
        PERFORM public.notify_workers(NULL, 'automations.integrations.manage', 'automation',
            'Sincronización de automatizaciones detenida',
            'La conexión «' || v_conn.name || '» no sincroniza desde hace más de ' ||
            GREATEST(v_conn.expected_sync_interval_seconds * 3, 900) / 60 || ' minutos. Comprueba que el agente local está en marcha.',
            jsonb_build_object('connection_id', v_conn.id, 'event', 'sync_stale'));
        v_count := v_count + 1;
    END LOOP;
    -- Re-evaluar salud con ventana de 24 h (los avisos caducan solos).
    PERFORM public.automation_refresh_health(a.id, 'system')
    FROM public.automations a WHERE a.health_status = 'warning';
    RETURN v_count;
END;
$$;

-- ---------------------------------------------------------------------
-- 14. RPC para el CRM (workers con RBAC)
-- ---------------------------------------------------------------------

-- Registro completo con nombres resueltos (developer no tiene companies.read
-- pero necesita saber de qué cliente es cada automatización).
CREATE OR REPLACE FUNCTION public.get_automations_registry()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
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
$$;

CREATE OR REPLACE FUNCTION public.get_automation_detail(p_automation_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_result jsonb;
BEGIN
    PERFORM public.require_current_worker_permission('automations.read');
    SELECT jsonb_build_object(
        'automation', row_to_json(x),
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
$$;

CREATE OR REPLACE FUNCTION public.get_automation_runs(
    p_automation_id uuid, p_status text DEFAULT NULL, p_limit integer DEFAULT 50, p_before timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('automations.read');
    RETURN COALESCE((
        SELECT jsonb_agg(row_to_json(r) ORDER BY r.started_at DESC)
        FROM (
            SELECT r.id, r.estado, COALESCE(r.inicio, r.created_at) AS started_at, r.finalizacion AS stopped_at,
                   r.duracion_ms, r.error, r.error_node, r.error_type, r.trigger_mode, r.external_id,
                   r.external_status, r.retry_of_external_id, r.retry_success_external_id, r.wait_until
            FROM public.automation_runs r
            WHERE r.automation_id = p_automation_id
              AND (p_status IS NULL OR r.estado = p_status)
              AND (p_before IS NULL OR COALESCE(r.inicio, r.created_at) < p_before)
            ORDER BY COALESCE(r.inicio, r.created_at) DESC
            LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 50), 200))
        ) r
    ), '[]'::jsonb);
END;
$$;

-- Clasificación (la del CRM manda sobre las etiquetas del proveedor).
CREATE OR REPLACE FUNCTION public.classify_automation(
    p_automation_id uuid, p_scope text, p_company_id uuid DEFAULT NULL, p_project_id uuid DEFAULT NULL
) RETURNS public.automations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old public.automations;
    v_new public.automations;
    v_company_name text;
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:classify:' || auth.uid()::text, 120, 3600);
    IF p_scope NOT IN ('internal', 'client', 'unclassified') THEN
        RAISE EXCEPTION 'Ámbito no válido';
    END IF;
    IF p_scope = 'client' AND p_company_id IS NULL THEN
        RAISE EXCEPTION 'Selecciona el cliente de la automatización';
    END IF;
    IF p_scope = 'client' AND NOT EXISTS (SELECT 1 FROM public.companies WHERE id = p_company_id) THEN
        RAISE EXCEPTION 'La empresa no existe';
    END IF;
    IF p_scope <> 'client' AND p_project_id IS NOT NULL THEN
        RAISE EXCEPTION 'Solo las automatizaciones de cliente se vinculan a un proyecto';
    END IF;
    SELECT * INTO v_old FROM public.automations WHERE id = p_automation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;
    -- Al sacar una automatización de un cliente no puede seguir cubierta por coberturas de ese cliente.
    IF v_old.company_id IS NOT NULL AND v_old.company_id IS DISTINCT FROM (CASE WHEN p_scope = 'client' THEN p_company_id END)
       AND to_regclass('public.service_coverage_items') IS NOT NULL
       AND EXISTS (SELECT 1 FROM public.service_coverage_items i WHERE i.automation_id = p_automation_id) THEN
        RAISE EXCEPTION 'La automatización está incluida en una cobertura de mantenimiento o garantía del cliente actual. Quítala de la cobertura antes de reasignarla.';
    END IF;

    UPDATE public.automations SET
        scope = p_scope,
        company_id = CASE WHEN p_scope = 'client' THEN p_company_id END,
        project_id = CASE WHEN p_scope = 'client' THEN p_project_id END,
        classification_source = 'manual', classified_at = now(), classified_by = public.current_worker_id()
    WHERE id = p_automation_id
    RETURNING * INTO v_new;

    SELECT company_name INTO v_company_name FROM public.companies WHERE id = v_new.company_id;
    PERFORM public.automation_log_event(p_automation_id, v_new.connection_id, 'classified',
        CASE p_scope WHEN 'internal' THEN 'Clasificada como interna de Modira'
                     WHEN 'client' THEN 'Asignada a ' || COALESCE(v_company_name, 'cliente')
                     ELSE 'Marcada como pendiente de clasificar' END,
        NULL,
        jsonb_build_object('from_scope', v_old.scope, 'to_scope', p_scope, 'from_company', v_old.company_id,
                           'to_company', v_new.company_id, 'project_id', v_new.project_id),
        'info', 'worker', public.current_worker_id());
    RETURN v_new;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_automation_profile(
    p_automation_id uuid,
    p_nombre text DEFAULT NULL,
    p_descripcion text DEFAULT NULL,
    p_purpose text DEFAULT NULL,
    p_technology text DEFAULT NULL,
    p_owner_worker_id uuid DEFAULT NULL,
    p_criticality text DEFAULT NULL,
    p_estado text DEFAULT NULL,
    p_clear_owner boolean DEFAULT false
) RETURNS public.automations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old public.automations;
    v_new public.automations;
    v_changes jsonb := '{}'::jsonb;
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:profile:' || auth.uid()::text, 120, 3600);
    SELECT * INTO v_old FROM public.automations WHERE id = p_automation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;
    IF p_criticality IS NOT NULL AND p_criticality NOT IN ('low', 'normal', 'high', 'critical') THEN
        RAISE EXCEPTION 'Criticidad no válida';
    END IF;
    IF p_estado IS NOT NULL AND p_estado NOT IN ('activo', 'pausado', 'cancelado', 'finalizado') THEN
        RAISE EXCEPTION 'Estado no válido';
    END IF;
    IF p_owner_worker_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.workers WHERE id = p_owner_worker_id AND is_active) THEN
        RAISE EXCEPTION 'El responsable debe ser un trabajador activo';
    END IF;
    -- En automatizaciones sincronizadas el nombre lo marca el proveedor.
    IF p_nombre IS NOT NULL AND v_old.connection_id IS NOT NULL AND btrim(p_nombre) <> v_old.nombre THEN
        RAISE EXCEPTION 'El nombre de una automatización sincronizada se cambia en el proveedor';
    END IF;
    IF p_nombre IS NOT NULL AND (char_length(btrim(p_nombre)) = 0 OR char_length(p_nombre) > 200) THEN
        RAISE EXCEPTION 'El nombre debe tener entre 1 y 200 caracteres';
    END IF;

    UPDATE public.automations SET
        nombre = COALESCE(NULLIF(btrim(p_nombre), ''), nombre),
        descripcion = CASE WHEN p_descripcion IS NULL THEN descripcion ELSE NULLIF(btrim(p_descripcion), '') END,
        purpose = CASE WHEN p_purpose IS NULL THEN purpose ELSE NULLIF(btrim(p_purpose), '') END,
        technology = CASE WHEN p_technology IS NULL THEN technology ELSE NULLIF(btrim(p_technology), '') END,
        owner_worker_id = CASE WHEN p_clear_owner THEN NULL ELSE COALESCE(p_owner_worker_id, owner_worker_id) END,
        criticality = COALESCE(p_criticality, criticality),
        estado = COALESCE(p_estado, estado)
    WHERE id = p_automation_id
    RETURNING * INTO v_new;

    IF v_new.owner_worker_id IS DISTINCT FROM v_old.owner_worker_id THEN v_changes := v_changes || jsonb_build_object('owner_worker_id', jsonb_build_array(v_old.owner_worker_id, v_new.owner_worker_id)); END IF;
    IF v_new.criticality IS DISTINCT FROM v_old.criticality THEN v_changes := v_changes || jsonb_build_object('criticality', jsonb_build_array(v_old.criticality, v_new.criticality)); END IF;
    IF v_new.estado IS DISTINCT FROM v_old.estado THEN v_changes := v_changes || jsonb_build_object('estado', jsonb_build_array(v_old.estado, v_new.estado)); END IF;
    IF v_new.purpose IS DISTINCT FROM v_old.purpose THEN v_changes := v_changes || jsonb_build_object('purpose', true); END IF;
    IF v_new.descripcion IS DISTINCT FROM v_old.descripcion THEN v_changes := v_changes || jsonb_build_object('descripcion', true); END IF;
    IF v_new.technology IS DISTINCT FROM v_old.technology THEN v_changes := v_changes || jsonb_build_object('technology', true); END IF;
    IF v_new.nombre IS DISTINCT FROM v_old.nombre THEN v_changes := v_changes || jsonb_build_object('nombre', jsonb_build_array(v_old.nombre, v_new.nombre)); END IF;

    IF v_changes <> '{}'::jsonb THEN
        PERFORM public.automation_log_event(p_automation_id, v_new.connection_id, 'profile_updated',
            'Ficha actualizada', NULL, v_changes, 'info', 'worker', public.current_worker_id());
        IF v_new.estado IS DISTINCT FROM v_old.estado THEN
            PERFORM public.automation_refresh_health(p_automation_id, 'worker');
        END IF;
        IF v_new.owner_worker_id IS DISTINCT FROM v_old.owner_worker_id AND v_new.owner_worker_id IS NOT NULL
           AND v_new.owner_worker_id IS DISTINCT FROM public.current_worker_id() THEN
            PERFORM public.notify_workers(v_new.owner_worker_id, NULL, 'automation',
                'Eres responsable de una automatización',
                'Se te ha asignado «' || v_new.nombre || '».',
                jsonb_build_object('automation_id', v_new.id, 'event', 'automation_owner_assigned'));
        END IF;
    END IF;
    RETURN v_new;
END;
$$;

-- Alta manual (proveedores sin integración o desarrollos a medida).
CREATE OR REPLACE FUNCTION public.create_manual_automation(
    p_nombre text, p_provider_code text, p_scope text, p_company_id uuid DEFAULT NULL,
    p_project_id uuid DEFAULT NULL, p_descripcion text DEFAULT NULL, p_purpose text DEFAULT NULL,
    p_technology text DEFAULT NULL, p_owner_worker_id uuid DEFAULT NULL, p_criticality text DEFAULT 'normal',
    p_external_url text DEFAULT NULL, p_frecuencia text DEFAULT NULL
) RETURNS public.automations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_new public.automations;
    v_provider public.automation_providers;
BEGIN
    PERFORM public.require_current_worker_permission('automations.create');
    PERFORM public.enforce_security_rate_limit('automations:create:' || auth.uid()::text, 30, 3600);
    SELECT * INTO v_provider FROM public.automation_providers WHERE code = p_provider_code;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proveedor no válido'; END IF;
    IF v_provider.integration_status = 'integrated' THEN
        RAISE EXCEPTION 'Las automatizaciones de % se registran solas al sincronizar. Crea el workflow en % y aparecerá aquí.', v_provider.name, v_provider.name;
    END IF;
    IF p_scope NOT IN ('internal', 'client') THEN RAISE EXCEPTION 'Indica si es interna o de un cliente'; END IF;
    IF p_scope = 'client' AND p_company_id IS NULL THEN RAISE EXCEPTION 'Selecciona el cliente'; END IF;
    IF char_length(COALESCE(btrim(p_nombre), '')) NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION 'El nombre debe tener entre 1 y 200 caracteres'; END IF;
    IF p_external_url IS NOT NULL AND p_external_url !~ '^https?://' THEN RAISE EXCEPTION 'El enlace debe empezar por http:// o https://'; END IF;
    IF p_owner_worker_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.workers WHERE id = p_owner_worker_id AND is_active) THEN
        RAISE EXCEPTION 'El responsable debe ser un trabajador activo';
    END IF;

    INSERT INTO public.automations (
        nombre, descripcion, estado, scope, company_id, project_id, provider_code, purpose, technology,
        owner_worker_id, criticality, external_url, frecuencia, classification_source, classified_at, classified_by, health_status
    ) VALUES (
        btrim(p_nombre), NULLIF(btrim(p_descripcion), ''), 'activo', p_scope,
        CASE WHEN p_scope = 'client' THEN p_company_id END, CASE WHEN p_scope = 'client' THEN p_project_id END,
        p_provider_code, NULLIF(btrim(p_purpose), ''), NULLIF(btrim(p_technology), ''),
        p_owner_worker_id, COALESCE(p_criticality, 'normal'), NULLIF(btrim(p_external_url), ''), left(NULLIF(btrim(p_frecuencia), ''), 50),
        'manual', now(), public.current_worker_id(), 'unknown'
    ) RETURNING * INTO v_new;

    PERFORM public.automation_log_event(v_new.id, NULL, 'created', 'Registrada manualmente',
        'Proveedor ' || v_provider.name || ' sin sincronización automática: las ejecuciones y el estado se mantienen a mano.',
        jsonb_build_object('provider', p_provider_code, 'scope', p_scope), 'info', 'worker', public.current_worker_id());
    RETURN v_new;
END;
$$;

CREATE OR REPLACE FUNCTION public.add_automation_note(p_automation_id uuid, p_note text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_conn uuid;
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:note:' || auth.uid()::text, 120, 3600);
    IF char_length(COALESCE(btrim(p_note), '')) NOT BETWEEN 1 AND 4000 THEN
        RAISE EXCEPTION 'La nota debe tener entre 1 y 4000 caracteres';
    END IF;
    SELECT connection_id INTO v_conn FROM public.automations WHERE id = p_automation_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;
    PERFORM public.automation_log_event(p_automation_id, v_conn, 'note', 'Nota', btrim(p_note), '{}'::jsonb,
        'info', 'worker', public.current_worker_id());
END;
$$;

-- Incidencias
CREATE OR REPLACE FUNCTION public.open_automation_incident(
    p_automation_id uuid, p_title text, p_description text DEFAULT NULL, p_severity text DEFAULT 'medium',
    p_assigned_worker_id uuid DEFAULT NULL, p_source text DEFAULT 'manual'
) RETURNS public.automation_incidents
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_a public.automations;
    v_i public.automation_incidents;
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:incident:' || auth.uid()::text, 60, 3600);
    SELECT * INTO v_a FROM public.automations WHERE id = p_automation_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Automatización no encontrada'; END IF;
    IF p_severity NOT IN ('low', 'medium', 'high', 'critical') THEN RAISE EXCEPTION 'Gravedad no válida'; END IF;
    IF p_source NOT IN ('manual', 'client_report', 'monitoring') THEN RAISE EXCEPTION 'Origen no válido'; END IF;
    IF char_length(COALESCE(btrim(p_title), '')) NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION 'El título debe tener entre 1 y 200 caracteres'; END IF;
    IF p_assigned_worker_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.workers WHERE id = p_assigned_worker_id AND is_active) THEN
        RAISE EXCEPTION 'El trabajador asignado no está activo';
    END IF;
    INSERT INTO public.automation_incidents (automation_id, company_id, scope, title, description, severity, status, source,
        assigned_worker_id, opened_by)
    VALUES (p_automation_id, v_a.company_id, v_a.scope, btrim(p_title), NULLIF(btrim(p_description), ''), p_severity, 'open', p_source,
        COALESCE(p_assigned_worker_id, v_a.owner_worker_id), public.current_worker_id())
    RETURNING * INTO v_i;
    PERFORM public.automation_log_event(p_automation_id, v_a.connection_id, 'incident_opened',
        'Incidencia abierta: ' || v_i.title, v_i.description, jsonb_build_object('incident_id', v_i.id, 'severity', v_i.severity),
        'warning', 'worker', public.current_worker_id());
    IF v_i.assigned_worker_id IS NOT NULL AND v_i.assigned_worker_id IS DISTINCT FROM public.current_worker_id() THEN
        PERFORM public.notify_workers(v_i.assigned_worker_id, NULL, 'automation', 'Incidencia asignada',
            '«' || v_i.title || '» en «' || v_a.nombre || '».',
            jsonb_build_object('automation_id', v_a.id, 'incident_id', v_i.id, 'event', 'incident_assigned'));
    END IF;
    RETURN v_i;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_automation_incident(
    p_incident_id uuid, p_status text DEFAULT NULL, p_assigned_worker_id uuid DEFAULT NULL,
    p_severity text DEFAULT NULL, p_resolution text DEFAULT NULL, p_clear_assignee boolean DEFAULT false
) RETURNS public.automation_incidents
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old public.automation_incidents;
    v_new public.automation_incidents;
    v_a public.automations;
    v_me uuid := public.current_worker_id();
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:incident:' || auth.uid()::text, 120, 3600);
    SELECT * INTO v_old FROM public.automation_incidents WHERE id = p_incident_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Incidencia no encontrada'; END IF;
    IF p_status IS NOT NULL AND p_status NOT IN ('open', 'investigating', 'resolved', 'dismissed') THEN RAISE EXCEPTION 'Estado no válido'; END IF;
    IF p_severity IS NOT NULL AND p_severity NOT IN ('low', 'medium', 'high', 'critical') THEN RAISE EXCEPTION 'Gravedad no válida'; END IF;
    IF p_status IN ('resolved', 'dismissed') AND char_length(COALESCE(btrim(COALESCE(p_resolution, v_old.resolution)), '')) < 3 THEN
        RAISE EXCEPTION 'Describe la resolución antes de cerrar la incidencia';
    END IF;
    IF p_resolution IS NOT NULL AND char_length(p_resolution) > 5000 THEN RAISE EXCEPTION 'La resolución no puede superar 5000 caracteres'; END IF;
    IF p_assigned_worker_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.workers WHERE id = p_assigned_worker_id AND is_active) THEN
        RAISE EXCEPTION 'El trabajador asignado no está activo';
    END IF;
    -- Reabrir una incidencia automática no puede duplicar la abierta actual.
    IF p_status IN ('open', 'investigating') AND v_old.status IN ('resolved', 'dismissed') AND v_old.source = 'execution_failure'
       AND EXISTS (SELECT 1 FROM public.automation_incidents i WHERE i.automation_id = v_old.automation_id
                   AND i.source = 'execution_failure' AND i.status IN ('open', 'investigating') AND i.id <> v_old.id) THEN
        RAISE EXCEPTION 'Ya hay otra incidencia abierta por fallos de esta automatización';
    END IF;

    UPDATE public.automation_incidents SET
        status = COALESCE(p_status, status),
        severity = COALESCE(p_severity, severity),
        assigned_worker_id = CASE WHEN p_clear_assignee THEN NULL ELSE COALESCE(p_assigned_worker_id, assigned_worker_id) END,
        resolution = COALESCE(NULLIF(btrim(p_resolution), ''), resolution),
        resolved_at = CASE WHEN COALESCE(p_status, status) IN ('resolved', 'dismissed') THEN COALESCE(resolved_at, now()) ELSE NULL END,
        resolved_by = CASE WHEN COALESCE(p_status, status) IN ('resolved', 'dismissed') THEN COALESCE(resolved_by, v_me) ELSE NULL END
    WHERE id = p_incident_id
    RETURNING * INTO v_new;

    SELECT * INTO v_a FROM public.automations WHERE id = v_new.automation_id;
    PERFORM public.automation_log_event(v_new.automation_id, v_a.connection_id,
        CASE WHEN v_new.status IN ('resolved', 'dismissed') AND v_old.status NOT IN ('resolved', 'dismissed') THEN 'incident_closed'
             WHEN v_new.status IN ('open', 'investigating') AND v_old.status IN ('resolved', 'dismissed') THEN 'incident_reopened'
             ELSE 'incident_updated' END,
        'Incidencia «' || v_new.title || '»: ' || CASE v_new.status WHEN 'open' THEN 'abierta' WHEN 'investigating' THEN 'en investigación'
             WHEN 'resolved' THEN 'resuelta' ELSE 'descartada' END,
        v_new.resolution,
        jsonb_build_object('incident_id', v_new.id, 'from', v_old.status, 'to', v_new.status,
                           'assigned_from', v_old.assigned_worker_id, 'assigned_to', v_new.assigned_worker_id),
        'info', 'worker', v_me);
    IF v_new.assigned_worker_id IS DISTINCT FROM v_old.assigned_worker_id AND v_new.assigned_worker_id IS NOT NULL
       AND v_new.assigned_worker_id IS DISTINCT FROM v_me THEN
        PERFORM public.notify_workers(v_new.assigned_worker_id, NULL, 'automation', 'Incidencia asignada',
            '«' || v_new.title || '» en «' || v_a.nombre || '».',
            jsonb_build_object('automation_id', v_a.id, 'incident_id', v_new.id, 'event', 'incident_assigned'));
    END IF;
    RETURN v_new;
END;
$$;

-- Conexiones
CREATE OR REPLACE FUNCTION public.get_automation_connections()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('automations.read');
    RETURN jsonb_build_object(
        'providers', COALESCE((SELECT jsonb_agg(row_to_json(p) ORDER BY p.integration_status, p.name) FROM public.automation_providers p), '[]'::jsonb),
        'connections', COALESCE((
            SELECT jsonb_agg(row_to_json(x) ORDER BY x.name)
            FROM (
                SELECT c.id, c.provider_code, c.name, c.environment, c.editor_base_url, c.edition, c.version, c.capabilities,
                       c.status, c.sync_mode, c.expected_sync_interval_seconds, c.token_hint, c.token_rotated_at,
                       c.last_seen_at, c.last_sync_at, c.last_sync_status, c.last_sync_error, c.last_full_sync_at,
                       c.resync_requested_at, rw.display_name AS resync_requested_by_name, c.agent_info, c.created_at,
                       (SELECT count(*) FROM public.automations a WHERE a.connection_id = c.id) AS automations_total,
                       (SELECT count(*) FROM public.automations a WHERE a.connection_id = c.id AND a.scope = 'unclassified') AS automations_unclassified,
                       (SELECT count(*) FROM public.automations a WHERE a.connection_id = c.id AND a.scope = 'internal') AS automations_internal,
                       (SELECT count(*) FROM public.automations a WHERE a.connection_id = c.id AND a.scope = 'client') AS automations_client,
                       (SELECT count(*) FROM public.automations a WHERE a.connection_id = c.id AND a.error_workflow_configured IS FALSE AND a.external_active) AS without_error_workflow,
                       EXISTS (SELECT 1 FROM public.automation_connection_secrets s WHERE s.connection_id = c.id) AS has_token,
                       COALESCE((
                           SELECT jsonb_agg(row_to_json(s) ORDER BY s.started_at DESC)
                           FROM (SELECT sr.id, sr.batch_id, sr.kind, sr.trigger, sr.status, sr.attempt, sr.started_at, sr.finished_at,
                                        sr.workflows_received, sr.workflows_created, sr.workflows_updated, sr.workflows_missing,
                                        sr.executions_received, sr.executions_created, sr.executions_updated, sr.incidents_opened,
                                        sr.item_errors, sr.error_message, sr.agent_version
                                 FROM public.automation_sync_runs sr WHERE sr.connection_id = c.id
                                 ORDER BY sr.started_at DESC LIMIT 30) s
                       ), '[]'::jsonb) AS sync_runs,
                       COALESCE((
                           SELECT jsonb_agg(row_to_json(e) ORDER BY e.occurred_at DESC)
                           FROM (SELECT ev.id, ev.event_type, ev.severity, ev.title, ev.detail, ev.occurred_at
                                 FROM public.automation_events ev WHERE ev.connection_id = c.id AND ev.automation_id IS NULL
                                 ORDER BY ev.occurred_at DESC LIMIT 30) e
                       ), '[]'::jsonb) AS events
                FROM public.automation_connections c
                LEFT JOIN public.workers rw ON rw.id = c.resync_requested_by
            ) x
        ), '[]'::jsonb)
    );
END;
$$;

-- Devuelve el token en claro UNA sola vez; solo se guarda su hash.
CREATE OR REPLACE FUNCTION public.create_automation_connection(
    p_provider_code text, p_name text, p_environment text DEFAULT 'production',
    p_editor_base_url text DEFAULT NULL, p_expected_sync_interval_seconds integer DEFAULT 300
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_conn public.automation_connections;
    v_secret text;
BEGIN
    PERFORM public.require_current_worker_permission('automations.integrations.manage');
    PERFORM public.enforce_security_rate_limit('automations:connection:' || auth.uid()::text, 10, 3600);
    IF NOT EXISTS (SELECT 1 FROM public.automation_providers WHERE code = p_provider_code AND integration_status = 'integrated') THEN
        RAISE EXCEPTION 'Solo se pueden conectar proveedores con integración implementada';
    END IF;
    IF p_editor_base_url IS NOT NULL AND p_editor_base_url !~ '^https?://[^\s]+$' THEN
        RAISE EXCEPTION 'La URL del editor debe empezar por http:// o https://';
    END IF;
    INSERT INTO public.automation_connections (provider_code, name, environment, editor_base_url, expected_sync_interval_seconds, created_by)
    VALUES (p_provider_code, btrim(p_name), COALESCE(p_environment, 'production'), NULLIF(rtrim(p_editor_base_url, '/'), ''),
            COALESCE(p_expected_sync_interval_seconds, 300), public.current_worker_id())
    RETURNING * INTO v_conn;
    v_secret := encode(extensions.gen_random_bytes(32), 'hex');
    INSERT INTO public.automation_connection_secrets (connection_id, token_hash)
    VALUES (v_conn.id, encode(extensions.digest(v_secret, 'sha256'), 'hex'));
    UPDATE public.automation_connections SET token_hint = right(v_secret, 4), token_rotated_at = now() WHERE id = v_conn.id;
    PERFORM public.automation_log_event(NULL, v_conn.id, 'connection_created', 'Conexión creada', NULL,
        jsonb_build_object('provider', p_provider_code), 'info', 'worker', public.current_worker_id());
    RETURN jsonb_build_object('connection_id', v_conn.id, 'token', v_conn.id::text || '.' || v_secret);
END;
$$;

CREATE OR REPLACE FUNCTION public.rotate_automation_connection_token(p_connection_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_secret text;
BEGIN
    PERFORM public.require_current_worker_permission('automations.integrations.manage');
    PERFORM public.enforce_security_rate_limit('automations:connection:' || auth.uid()::text, 10, 3600);
    IF NOT EXISTS (SELECT 1 FROM public.automation_connections WHERE id = p_connection_id) THEN
        RAISE EXCEPTION 'Conexión no encontrada';
    END IF;
    v_secret := encode(extensions.gen_random_bytes(32), 'hex');
    INSERT INTO public.automation_connection_secrets (connection_id, token_hash)
    VALUES (p_connection_id, encode(extensions.digest(v_secret, 'sha256'), 'hex'))
    ON CONFLICT (connection_id) DO UPDATE SET token_hash = EXCLUDED.token_hash, created_at = now();
    UPDATE public.automation_connections SET token_hint = right(v_secret, 4), token_rotated_at = now() WHERE id = p_connection_id;
    PERFORM public.automation_log_event(NULL, p_connection_id, 'token_rotated', 'Token del agente renovado',
        'El token anterior deja de funcionar inmediatamente.', '{}'::jsonb, 'warning', 'worker', public.current_worker_id());
    RETURN jsonb_build_object('connection_id', p_connection_id, 'token', p_connection_id::text || '.' || v_secret);
END;
$$;

CREATE OR REPLACE FUNCTION public.set_automation_connection_status(p_connection_id uuid, p_enabled boolean)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('automations.integrations.manage');
    UPDATE public.automation_connections
    SET status = CASE WHEN p_enabled THEN 'pending' ELSE 'disabled' END, stale_notified_at = NULL
    WHERE id = p_connection_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Conexión no encontrada'; END IF;
    PERFORM public.automation_log_event(NULL, p_connection_id,
        CASE WHEN p_enabled THEN 'connection_enabled' ELSE 'connection_disabled' END,
        CASE WHEN p_enabled THEN 'Conexión reactivada' ELSE 'Conexión desactivada: el agente queda bloqueado' END,
        NULL, '{}'::jsonb, CASE WHEN p_enabled THEN 'info' ELSE 'warning' END, 'worker', public.current_worker_id());
END;
$$;

-- Solicita al agente una sincronización completa en su próximo ciclo
-- (reintento desde el CRM sin acceso directo a n8n).
CREATE OR REPLACE FUNCTION public.request_automation_resync(p_connection_id uuid)
RETURNS timestamptz
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_at timestamptz := now();
BEGIN
    PERFORM public.require_current_worker_permission('automations.update');
    PERFORM public.enforce_security_rate_limit('automations:resync:' || auth.uid()::text, 20, 3600);
    UPDATE public.automation_connections SET resync_requested_at = v_at, resync_requested_by = public.current_worker_id()
    WHERE id = p_connection_id AND status <> 'disabled';
    IF NOT FOUND THEN RAISE EXCEPTION 'Conexión no encontrada o desactivada'; END IF;
    PERFORM public.automation_log_event(NULL, p_connection_id, 'resync_requested', 'Sincronización completa solicitada',
        'El agente la ejecutará en su próximo ciclo.', '{}'::jsonb, 'info', 'worker', public.current_worker_id());
    RETURN v_at;
END;
$$;

-- Opciones de clasificación: empresas y proyectos mínimos (id + nombre).
CREATE OR REPLACE FUNCTION public.get_automation_classification_options()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('automations.read');
    RETURN jsonb_build_object(
        'companies', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'name', c.company_name, 'code', c.company_code) ORDER BY c.company_name)
                               FROM public.companies c WHERE c.is_active), '[]'::jsonb),
        'projects', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', p.id, 'name', p.nombre, 'company_id', p.company_id, 'estado', p.estado) ORDER BY p.nombre)
                              FROM public.projects p WHERE p.company_id IS NOT NULL), '[]'::jsonb),
        'workers', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', w.id, 'name', w.display_name) ORDER BY w.display_name)
                             FROM public.workers w WHERE w.is_active), '[]'::jsonb)
    );
END;
$$;

-- ---------------------------------------------------------------------
-- 15. Grants de ejecución
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.automation_agent_authenticate(uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.automation_agent_heartbeat(uuid, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.automation_ingest(uuid, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.automation_record_sync_failure(uuid, uuid, text, text, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.automation_monitor_tick() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.automation_log_event(uuid, uuid, text, text, text, jsonb, text, text, uuid, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notify_workers(uuid, text, text, text, text, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.automation_refresh_health(uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.automation_compute_health(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_automation_scope_links() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.propagate_automation_company_to_runs() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.automation_agent_authenticate(uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.automation_agent_heartbeat(uuid, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.automation_ingest(uuid, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.automation_record_sync_failure(uuid, uuid, text, text, integer) TO service_role;

REVOKE ALL ON FUNCTION public.current_worker_id() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_worker_id() TO authenticated;

DO $$
DECLARE
    f text;
BEGIN
    FOREACH f IN ARRAY ARRAY[
        'public.get_automations_registry()',
        'public.get_automation_detail(uuid)',
        'public.get_automation_runs(uuid, text, integer, timestamptz)',
        'public.classify_automation(uuid, text, uuid, uuid)',
        'public.update_automation_profile(uuid, text, text, text, text, uuid, text, text, boolean)',
        'public.create_manual_automation(text, text, text, uuid, uuid, text, text, text, uuid, text, text, text)',
        'public.add_automation_note(uuid, text)',
        'public.open_automation_incident(uuid, text, text, text, uuid, text)',
        'public.update_automation_incident(uuid, text, uuid, text, text, boolean)',
        'public.get_automation_connections()',
        'public.create_automation_connection(text, text, text, text, integer)',
        'public.rotate_automation_connection_token(uuid)',
        'public.set_automation_connection_status(uuid, boolean)',
        'public.request_automation_resync(uuid)',
        'public.get_automation_classification_options()'
    ] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
    END LOOP;
END;
$$;

-- ---------------------------------------------------------------------
-- 16. pg_cron: supervisión cada 15 minutos
-- ---------------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'modira-automation-monitor') THEN
        PERFORM cron.unschedule('modira-automation-monitor');
    END IF;
    PERFORM cron.schedule('modira-automation-monitor', '*/15 * * * *', 'SELECT public.automation_monitor_tick();');
END;
$$;

COMMIT;
