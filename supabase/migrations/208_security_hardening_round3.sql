-- ============================================================
-- 208 · Endurecimiento de seguridad (auditoría 2026-12-01)
--
--  A. Log de seguridad solo para un permiso propio (S-02)
--  B. Puerta de seguridad de sesión: cambio de contraseña obligatorio
--     tras el alta y MFA (aal2) en la BD (S-03, S-04)
--  C. Nóminas: transiciones de estado y documentos inmutables (S-05)
--  D. RRHH: historial de fichajes, auditoría de contratos, log inmutable,
--     límites de fechas y saldo de vacaciones atómico (S-13, S-23, S-24)
--  E. Tracking web: tope global y retención (S-14)
--  F. Soporte: el texto del cliente no lo reescribe un trabajador;
--     el ticket del cliente siempre queda en su empresa (S-17, S-28)
--  G. Alta de cuentas: límite de frecuencia (S-22)
--  H. Límites de longitud e importes en BD (S-16, S-21, S-29)
--  I. IVA recomendado/efectivo solo con permiso de negocio (S-30)
--
-- Las funciones de RRHH reescritas (enmascarado de bajas, huérfanos)
-- van al final, generadas a partir de la definición vigente.
-- ============================================================

BEGIN;

-- ============================================================
-- A. Log de seguridad con permiso propio
-- ============================================================
INSERT INTO public.worker_permissions (code, resource, action, description)
VALUES ('system.security_audit.read', 'system.security_audit', 'read',
        'Consultar el registro de seguridad (roles, permisos, perfiles, archivos)')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM public.worker_roles r
JOIN public.worker_permissions p ON p.code = 'system.security_audit.read'
WHERE r.code = 'direction'
ON CONFLICT DO NOTHING;

DROP POLICY IF EXISTS security_audit_log_worker_select ON public.security_audit_log;
CREATE POLICY security_audit_log_worker_select
    ON public.security_audit_log FOR SELECT TO authenticated
    USING (
        public.current_user_is_worker()
        AND public.current_worker_has_permission('system.security_audit.read')
    );

-- ============================================================
-- B. Puerta de seguridad de sesión
-- ============================================================
CREATE TABLE IF NOT EXISTS public.account_password_change_required (
    user_id    UUID PRIMARY KEY REFERENCES auth.users (id) ON DELETE CASCADE,
    reason     TEXT NOT NULL DEFAULT 'provisioned' CHECK (reason IN ('provisioned', 'manual')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.account_password_change_required ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.account_password_change_required FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS public.security_settings (
    id                        BOOLEAN PRIMARY KEY DEFAULT true CHECK (id),
    require_mfa_for_workers   BOOLEAN NOT NULL DEFAULT false,
    updated_at                TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.security_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.security_settings FROM PUBLIC, anon, authenticated;
INSERT INTO public.security_settings (id) VALUES (true) ON CONFLICT (id) DO NOTHING;

-- Devuelve el motivo por el que la sesión actual no puede operar, o NULL.
CREATE OR REPLACE FUNCTION public.current_session_security_block()
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT CASE
        WHEN auth.uid() IS NULL THEN NULL
        WHEN EXISTS (SELECT 1 FROM public.account_password_change_required r WHERE r.user_id = auth.uid())
            THEN 'password_change_required'
        WHEN coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2'
             AND EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id = auth.uid() AND f.status = 'verified')
            THEN 'mfa_challenge_required'
        WHEN coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2'
             AND (SELECT s.require_mfa_for_workers FROM public.security_settings s WHERE s.id)
             AND EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = auth.uid() AND w.is_active)
            THEN 'mfa_enrollment_required'
        ELSE NULL
    END;
$$;
REVOKE ALL ON FUNCTION public.current_session_security_block() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_session_security_block() TO authenticated, service_role;

-- Estado para la interfaz (no revela nada de otros usuarios).
CREATE OR REPLACE FUNCTION public.get_current_session_security_status()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT jsonb_build_object(
        'block', public.current_session_security_block(),
        'aal', coalesce(auth.jwt() ->> 'aal', 'aal1'),
        'mfa_verified_factors', (SELECT count(*) FROM auth.mfa_factors f WHERE f.user_id = auth.uid() AND f.status = 'verified'),
        'mfa_required_for_workers', (SELECT s.require_mfa_for_workers FROM public.security_settings s WHERE s.id)
    )
    WHERE auth.uid() IS NOT NULL;
$$;
REVOKE ALL ON FUNCTION public.get_current_session_security_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_current_session_security_status() TO authenticated;

-- La puerta se aplica dentro de los dos helpers que usan RLS y RPC.
CREATE OR REPLACE FUNCTION public.current_user_is_worker()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.workers w
        JOIN public.profiles p ON p.id = w.auth_user_id
        WHERE w.auth_user_id = auth.uid()
          AND w.is_active = TRUE
          AND p.status = 'active'
    )
    AND public.current_session_security_block() IS NULL;
$$;

CREATE OR REPLACE FUNCTION public.current_user_is_active()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.profiles p
        WHERE p.id = auth.uid()
          AND p.status = 'active'
    )
    AND public.current_session_security_block() IS NULL;
$$;

-- Las cuentas creadas por otra persona deben cambiar la contraseña asignada.
CREATE OR REPLACE FUNCTION public.require_password_change_on_provisioning()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    INSERT INTO public.account_password_change_required (user_id, reason)
    VALUES (NEW.created_user_id, 'provisioned')
    ON CONFLICT (user_id) DO NOTHING;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.require_password_change_on_provisioning() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS account_provisioning_require_password_change ON public.account_provisioning_log;
CREATE TRIGGER account_provisioning_require_password_change
    AFTER INSERT ON public.account_provisioning_log
    FOR EACH ROW EXECUTE FUNCTION public.require_password_change_on_provisioning();

-- Al cambiar la contraseña (o recuperarla por email) se levanta el bloqueo.
CREATE OR REPLACE FUNCTION public.clear_password_change_requirement()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF NEW.encrypted_password IS DISTINCT FROM OLD.encrypted_password THEN
        DELETE FROM public.account_password_change_required WHERE user_id = NEW.id;
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.clear_password_change_requirement() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS modira_clear_password_change_requirement ON auth.users;
CREATE TRIGGER modira_clear_password_change_requirement
    AFTER UPDATE OF encrypted_password ON auth.users
    FOR EACH ROW EXECUTE FUNCTION public.clear_password_change_requirement();

-- Alta de cuentas: 20 por hora por quien da de alta (S-22).
CREATE OR REPLACE FUNCTION public.rate_limit_account_provisioning()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    PERFORM public.enforce_security_rate_limit('account_provisioning:' || NEW.created_by::text, 20, 3600);
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.rate_limit_account_provisioning() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS account_provisioning_rate_limit ON public.account_provisioning_log;
CREATE TRIGGER account_provisioning_rate_limit
    BEFORE INSERT ON public.account_provisioning_log
    FOR EACH ROW EXECUTE FUNCTION public.rate_limit_account_provisioning();

-- ============================================================
-- C. Nóminas
-- ============================================================
CREATE OR REPLACE FUNCTION public.guard_payroll_record_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF NEW.net_salary > NEW.gross_salary THEN
        RAISE EXCEPTION 'El neto no puede superar el bruto' USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'UPDATE' THEN
        -- Una nómina pagada o cancelada es definitiva.
        IF OLD.status IN ('paid', 'cancelled') THEN
            RAISE EXCEPTION 'Una nómina % no se puede modificar', OLD.status USING ERRCODE = '42501';
        END IF;
        -- Trabajador y periodo no cambian una vez creada.
        IF NEW.worker_id IS DISTINCT FROM OLD.worker_id
           OR NEW.period_year IS DISTINCT FROM OLD.period_year
           OR NEW.period_month IS DISTINCT FROM OLD.period_month THEN
            RAISE EXCEPTION 'El trabajador y el periodo de una nómina no se pueden cambiar' USING ERRCODE = '42501';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS payroll_records_guard_transition ON public.payroll_records;
CREATE TRIGGER payroll_records_guard_transition
    BEFORE INSERT OR UPDATE ON public.payroll_records
    FOR EACH ROW EXECUTE FUNCTION public.guard_payroll_record_transition();

CREATE OR REPLACE FUNCTION public.guard_payroll_document_path()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND (
        NEW.storage_path IS DISTINCT FROM OLD.storage_path
        OR NEW.payroll_id IS DISTINCT FROM OLD.payroll_id
        OR NEW.sha256 IS DISTINCT FROM OLD.sha256 AND OLD.sha256 IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'La ruta, la nómina y el hash de un documento no se pueden cambiar' USING ERRCODE = '42501';
    END IF;
    IF split_part(NEW.storage_path, '/', 1) <> NEW.payroll_id::text THEN
        RAISE EXCEPTION 'La ruta del documento no corresponde a la nómina' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS payroll_documents_guard_path ON public.payroll_documents;
CREATE TRIGGER payroll_documents_guard_path
    BEFORE INSERT OR UPDATE ON public.payroll_documents
    FOR EACH ROW EXECUTE FUNCTION public.guard_payroll_document_path();

-- ============================================================
-- D. RRHH
-- ============================================================
-- D.1 Log de RRHH inmutable.
CREATE OR REPLACE FUNCTION public.hr_audit_log_immutable()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    RAISE EXCEPTION 'hr_audit_log es de solo inserción';
END;
$$;
DROP TRIGGER IF EXISTS hr_audit_log_no_update ON public.hr_audit_log;
CREATE TRIGGER hr_audit_log_no_update
    BEFORE UPDATE OR DELETE ON public.hr_audit_log
    FOR EACH ROW EXECUTE FUNCTION public.hr_audit_log_immutable();

-- D.2 Historial completo de correcciones de fichajes (registro de jornada).
CREATE TABLE IF NOT EXISTS public.hr_time_entry_revisions (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    entry_id         UUID NOT NULL,
    worker_id        UUID NOT NULL,
    clock_in         TIMESTAMPTZ,
    clock_out        TIMESTAMPTZ,
    break_minutes    INTEGER,
    correction_reason TEXT,
    changed_by       UUID,
    operation        TEXT NOT NULL CHECK (operation IN ('UPDATE', 'DELETE')),
    changed_at       TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS hr_time_entry_revisions_entry_idx ON public.hr_time_entry_revisions (entry_id, changed_at);
ALTER TABLE public.hr_time_entry_revisions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hr_time_entry_revisions FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.record_hr_time_entry_revision()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF TG_OP = 'DELETE'
       OR OLD.clock_in IS DISTINCT FROM NEW.clock_in
       OR OLD.clock_out IS DISTINCT FROM NEW.clock_out
       OR OLD.break_minutes IS DISTINCT FROM NEW.break_minutes THEN
        INSERT INTO public.hr_time_entry_revisions (
            entry_id, worker_id, clock_in, clock_out, break_minutes, correction_reason, changed_by, operation
        ) VALUES (
            OLD.id, OLD.worker_id, OLD.clock_in, OLD.clock_out, OLD.break_minutes,
            CASE WHEN TG_OP = 'UPDATE' THEN NEW.correction_reason END, auth.uid(), TG_OP
        );
    END IF;
    RETURN COALESCE(NEW, OLD);
END;
$$;
REVOKE ALL ON FUNCTION public.record_hr_time_entry_revision() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS hr_time_entries_revision ON public.hr_time_entries;
CREATE TRIGGER hr_time_entries_revision
    BEFORE UPDATE OR DELETE ON public.hr_time_entries
    FOR EACH ROW EXECUTE FUNCTION public.record_hr_time_entry_revision();

CREATE OR REPLACE FUNCTION public.hr_time_entry_revisions_immutable()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    RAISE EXCEPTION 'El historial de fichajes es de solo inserción';
END;
$$;
DROP TRIGGER IF EXISTS hr_time_entry_revisions_no_update ON public.hr_time_entry_revisions;
CREATE TRIGGER hr_time_entry_revisions_no_update
    BEFORE UPDATE OR DELETE ON public.hr_time_entry_revisions
    FOR EACH ROW EXECUTE FUNCTION public.hr_time_entry_revisions_immutable();

-- D.3 Límites de fechas de fichaje: no a futuro, no más de 4 años atrás.
CREATE OR REPLACE FUNCTION public.guard_hr_time_entry_dates()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    IF NEW.clock_in < clock_timestamp() - INTERVAL '4 years'
       OR NEW.clock_in > clock_timestamp() + INTERVAL '5 minutes'
       OR NEW.clock_out > clock_timestamp() + INTERVAL '5 minutes' THEN
        RAISE EXCEPTION 'Las horas del fichaje están fuera del rango permitido' USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS hr_time_entries_guard_dates ON public.hr_time_entries;
CREATE TRIGGER hr_time_entries_guard_dates
    BEFORE INSERT OR UPDATE OF clock_in, clock_out ON public.hr_time_entries
    FOR EACH ROW EXECUTE FUNCTION public.guard_hr_time_entry_dates();

-- D.4 Cambios de contrato (incluido salario) al log de seguridad.
--     record_security_audit_event minimiza las tablas payroll_*; para
--     contratos se registra solo qué columnas cambiaron y el salario
--     anterior/nuevo, que es justo lo que exige la trazabilidad.
CREATE OR REPLACE FUNCTION public.record_hr_contract_audit()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_changed TEXT[];
BEGIN
    IF TG_OP = 'UPDATE' THEN
        SELECT array_agg(k ORDER BY k) INTO v_changed
        FROM jsonb_object_keys(to_jsonb(NEW)) k
        WHERE to_jsonb(NEW) -> k IS DISTINCT FROM to_jsonb(OLD) -> k
          AND k NOT IN ('updated_at', 'updated_by');
        IF v_changed IS NULL THEN
            RETURN NULL;
        END IF;
    END IF;

    INSERT INTO public.security_audit_log (actor_user_id, db_role, action, target_table, target_id, changed_columns, old_data, new_data)
    VALUES (
        auth.uid(), current_user, TG_OP, 'hr_contracts', COALESCE(NEW.id, OLD.id)::text, v_changed,
        CASE WHEN TG_OP <> 'INSERT' THEN jsonb_build_object('worker_id', OLD.worker_id, 'status', OLD.status,
             'gross_annual_salary', OLD.gross_annual_salary, 'weekly_hours', OLD.weekly_hours,
             'contract_type', OLD.contract_type, 'start_date', OLD.start_date, 'end_date', OLD.end_date) END,
        CASE WHEN TG_OP <> 'DELETE' THEN jsonb_build_object('worker_id', NEW.worker_id, 'status', NEW.status,
             'gross_annual_salary', NEW.gross_annual_salary, 'weekly_hours', NEW.weekly_hours,
             'contract_type', NEW.contract_type, 'start_date', NEW.start_date, 'end_date', NEW.end_date) END
    );
    RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.record_hr_contract_audit() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS hr_contracts_security_audit ON public.hr_contracts;
CREATE TRIGGER hr_contracts_security_audit
    AFTER INSERT OR UPDATE OR DELETE ON public.hr_contracts
    FOR EACH ROW EXECUTE FUNCTION public.record_hr_contract_audit();

-- D.5 Vacaciones: saldo atómico, sin cruzar de año y sin fechas lejanas.
CREATE OR REPLACE FUNCTION public.guard_hr_leave_request()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF NEW.start_date > CURRENT_DATE + 548 THEN
        RAISE EXCEPTION 'Solo se pueden registrar ausencias hasta 18 meses vista' USING ERRCODE = '22023';
    END IF;
    IF NEW.leave_type = 'vacation'
       AND extract(year FROM NEW.start_date) <> extract(year FROM NEW.end_date) THEN
        RAISE EXCEPTION 'Divide las vacaciones que cruzan de año en dos solicitudes' USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_hr_leave_request() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS hr_leave_requests_guard ON public.hr_leave_requests;
CREATE TRIGGER hr_leave_requests_guard
    BEFORE INSERT ON public.hr_leave_requests
    FOR EACH ROW EXECUTE FUNCTION public.guard_hr_leave_request();

-- Tras insertar o aprobar, se serializa por trabajador y se vuelve a
-- calcular el saldo con todas las solicitudes visibles: dos peticiones
-- simultáneas ya no pueden pasar ambas la comprobación.
CREATE OR REPLACE FUNCTION public.recheck_hr_vacation_balance()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF NEW.leave_type <> 'vacation' OR NEW.status NOT IN ('pending', 'approved') THEN
        RETURN NULL;
    END IF;
    -- Solo las solicitudes del propio trabajador; RRHH puede registrar
    -- excepciones de forma consciente (hr_record_leave / ajustes).
    IF NEW.created_by IS DISTINCT FROM (SELECT w.auth_user_id FROM public.workers w WHERE w.id = NEW.worker_id) THEN
        RETURN NULL;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('hr_vacation:' || NEW.worker_id::text, 0));
    IF (public.hr_vacation_balance(NEW.worker_id, extract(year FROM NEW.start_date)::int) ->> 'available')::numeric < 0 THEN
        RAISE EXCEPTION 'No tienes días de vacaciones suficientes para esta solicitud' USING ERRCODE = '22023';
    END IF;
    RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.recheck_hr_vacation_balance() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS hr_leave_requests_recheck_balance ON public.hr_leave_requests;
CREATE TRIGGER hr_leave_requests_recheck_balance
    AFTER INSERT ON public.hr_leave_requests
    FOR EACH ROW EXECUTE FUNCTION public.recheck_hr_vacation_balance();

-- D.6 Documentos de RRHH: tamaño y tipo los fija Storage, no el navegador.
CREATE OR REPLACE FUNCTION public.hr_documents_metadata_from_storage()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_meta JSONB;
BEGIN
    SELECT o.metadata INTO v_meta
    FROM storage.objects o
    WHERE o.bucket_id = 'hr-documents' AND o.name = NEW.storage_path;
    IF v_meta IS NULL THEN
        RAISE EXCEPTION 'El archivo no existe en el almacenamiento' USING ERRCODE = '22023';
    END IF;
    NEW.file_size := (v_meta ->> 'size')::BIGINT;
    NEW.mime_type := lower(v_meta ->> 'mimetype');
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.hr_documents_metadata_from_storage() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS hr_documents_metadata ON public.hr_documents;
CREATE TRIGGER hr_documents_metadata
    BEFORE INSERT ON public.hr_documents
    FOR EACH ROW EXECUTE FUNCTION public.hr_documents_metadata_from_storage();

-- ============================================================
-- E. Tracking web: tope global y retención
-- ============================================================
CREATE OR REPLACE FUNCTION public.marketing_web_event_global_cap()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    -- 1000 eventos anónimos cada 5 minutos en total (12.000/h), muy por
    -- encima del tráfico real; frena el relleno masivo con IP rotatorias.
    IF NEW.lead_id IS NULL THEN
        PERFORM public.enforce_security_rate_limit('web_tracking:global', 1000, 300);
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.marketing_web_event_global_cap() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS marketing_attribution_events_global_cap ON public.marketing_attribution_events;
CREATE TRIGGER marketing_attribution_events_global_cap
    BEFORE INSERT ON public.marketing_attribution_events
    FOR EACH ROW EXECUTE FUNCTION public.marketing_web_event_global_cap();

CREATE OR REPLACE FUNCTION public.cleanup_marketing_attribution_events()
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    -- 13 meses para eventos anónimos (los vinculados a un lead se conservan
    -- con el lead, que tiene su propia política).
    DELETE FROM public.marketing_attribution_events
    WHERE lead_id IS NULL AND event_at < now() - INTERVAL '13 months';
$$;
REVOKE ALL ON FUNCTION public.cleanup_marketing_attribution_events() FROM PUBLIC, anon, authenticated;

SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'modira-cleanup-marketing-attribution-events';
SELECT cron.schedule('modira-cleanup-marketing-attribution-events', '35 4 * * *',
                     'SELECT public.cleanup_marketing_attribution_events();');

-- ============================================================
-- F. Soporte
-- ============================================================
CREATE OR REPLACE FUNCTION public.guard_support_ticket_client_text()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        -- Ticket de cliente: siempre en su empresa actual.
        IF NOT public.current_user_is_worker() AND auth.uid() IS NOT NULL THEN
            NEW.company_id := public.current_user_company_id();
        END IF;
        RETURN NEW;
    END IF;

    -- Un trabajador no reescribe lo que escribió el cliente.
    IF public.current_user_is_worker()
       AND NOT EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = OLD.user_id)
       AND (btrim(NEW.titulo) IS DISTINCT FROM btrim(OLD.titulo)
            OR btrim(NEW.descripcion) IS DISTINCT FROM btrim(OLD.descripcion)) THEN
        RAISE EXCEPTION 'El título y la descripción los escribe el cliente y no se pueden modificar' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_support_ticket_client_text() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS support_tickets_guard_client_text ON public.support_tickets;
CREATE TRIGGER support_tickets_guard_client_text
    BEFORE INSERT OR UPDATE OF titulo, descripcion ON public.support_tickets
    FOR EACH ROW EXECUTE FUNCTION public.guard_support_ticket_client_text();

-- ============================================================
-- H. Límites en BD (NOT VALID + VALIDATE: no bloquea y comprueba lo existente)
-- ============================================================
DO $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN
        SELECT * FROM (VALUES
            ('maintenance_custom_proposals', 'mcp_informacion_adicional_len', 'informacion_adicional IS NULL OR char_length(informacion_adicional) <= 5000'),
            ('maintenance_custom_proposals', 'mcp_request_data_size', 'request_data IS NULL OR pg_column_size(request_data) <= 20000'),
            ('maintenance_custom_proposals', 'mcp_titulo_len', 'titulo IS NULL OR char_length(titulo) <= 300'),
            ('maintenance_custom_proposals', 'mcp_descripcion_necesidad_len', 'descripcion_necesidad IS NULL OR char_length(descripcion_necesidad) <= 10000'),
            ('maintenance_custom_proposals', 'mcp_objetivos_len', 'objetivos IS NULL OR char_length(objetivos) <= 5000'),
            ('maintenance_custom_proposals', 'mcp_requisitos_seguridad_len', 'requisitos_seguridad IS NULL OR char_length(requisitos_seguridad) <= 5000'),
            ('maintenance_custom_proposals', 'mcp_quoted_terms_len', 'quoted_terms IS NULL OR char_length(quoted_terms) <= 10000'),
            ('companies', 'companies_company_name_len', 'company_name IS NULL OR char_length(company_name) <= 200'),
            ('companies', 'companies_legal_name_len', 'legal_name IS NULL OR char_length(legal_name) <= 300'),
            ('companies', 'companies_address_len', 'address IS NULL OR char_length(address) <= 500'),
            ('companies', 'companies_city_len', 'city IS NULL OR char_length(city) <= 120'),
            ('companies', 'companies_province_len', 'province IS NULL OR char_length(province) <= 120'),
            ('companies', 'companies_postal_code_len', 'postal_code IS NULL OR char_length(postal_code) <= 20'),
            ('companies', 'companies_cif_vat_len', 'cif_vat IS NULL OR char_length(cif_vat) <= 30'),
            ('companies', 'companies_phone_len', 'phone IS NULL OR char_length(phone) <= 40'),
            ('companies', 'companies_website_len', 'website IS NULL OR char_length(website) <= 500'),
            ('companies', 'companies_website_scheme', 'website IS NULL OR website = '''' OR website ~* ''^https?://'''),
            ('profiles', 'profiles_empresa_len', 'empresa IS NULL OR char_length(empresa) <= 200'),
            ('internal_tasks', 'internal_tasks_title_len', 'title IS NULL OR char_length(title) <= 300'),
            ('internal_tasks', 'internal_tasks_description_len', 'description IS NULL OR char_length(description) <= 10000'),
            ('marketing_campaigns', 'marketing_campaigns_landing_url_scheme', 'landing_page_url IS NULL OR landing_page_url = '''' OR landing_page_url ~* ''^https?://'''),
            ('quotations', 'quotations_precio_total_max', 'precio_total IS NULL OR precio_total <= 99999999.99'),
            ('quotations', 'quotations_iva_porcentaje_max', 'iva_porcentaje IS NULL OR iva_porcentaje <= 100'),
            ('invoices', 'invoices_importe_a_pagar_max', 'importe_a_pagar IS NULL OR importe_a_pagar <= 99999999.99'),
            ('maintenance_invoices', 'maintenance_invoices_subtotal_max', 'subtotal IS NULL OR subtotal <= 99999999.99'),
            ('maintenance_invoices', 'maintenance_invoices_importe_max', 'importe_a_pagar IS NULL OR importe_a_pagar <= 99999999.99'),
            ('maintenance_contracts', 'maintenance_contracts_precio_max', 'precio IS NULL OR precio <= 9999999.99'),
            ('maintenance_contracts', 'maintenance_contracts_agreed_max', 'agreed_monthly_price IS NULL OR agreed_monthly_price <= 9999999.99'),
            ('expenses', 'expenses_total_amount_max', 'total_amount IS NULL OR total_amount <= 99999999.99'),
            ('hr_contracts', 'hr_contracts_salary_max', 'gross_annual_salary IS NULL OR gross_annual_salary <= 1000000'),
            ('hr_trainings', 'hr_trainings_hours_max', 'hours IS NULL OR hours <= 2000')
        ) AS t(tbl, con, expr)
    LOOP
        EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT IF EXISTS %I', r.tbl, r.con);
        EXECUTE format('ALTER TABLE public.%I ADD CONSTRAINT %I CHECK (%s) NOT VALID', r.tbl, r.con, r.expr);
        EXECUTE format('ALTER TABLE public.%I VALIDATE CONSTRAINT %I', r.tbl, r.con);
    END LOOP;
END;
$$;

-- ============================================================
-- I. IVA: solo con un permiso de negocio relacionado
-- ============================================================
CREATE OR REPLACE FUNCTION public.current_worker_can_read_company_tax()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT public.current_user_is_worker()
       AND public.current_worker_has_any_permission(ARRAY[
           'companies.read', 'quotations.read', 'quotations.create', 'quotations.update',
           'invoices.read', 'invoices.create', 'invoices.update',
           'maintenance.read', 'maintenance.update'
       ]);
$$;
REVOKE ALL ON FUNCTION public.current_worker_can_read_company_tax() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_worker_can_read_company_tax() TO authenticated;

CREATE OR REPLACE FUNCTION public.get_company_recommended_iva(p_company_id uuid)
RETURNS TABLE(iva_aplicado boolean, iva_porcentaje numeric, configured_by uuid, configured_at timestamp with time zone)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT
        COALESCE(c.iva_recomendado_aplicado, TRUE),
        COALESCE(c.iva_recomendado_porcentaje, 21),
        c.iva_recomendado_updated_by,
        c.iva_recomendado_updated_at
    FROM public.companies c
    WHERE c.id = p_company_id
      AND public.current_user_is_active()
      AND (
          public.current_worker_can_read_company_tax()
          OR (NOT public.current_user_is_worker() AND c.id = public.current_user_company_id())
      );
$$;

-- ============================================================
-- Funciones de RRHH regeneradas a partir de la definición vigente
-- ============================================================
-- hr_get_employee: motivo y tipo médico de bajas solo para RRHH y el propio trabajador (art. 9 RGPD).
CREATE OR REPLACE FUNCTION public.hr_get_employee(p_worker_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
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
                'leave_type', CASE WHEN v_is_hr OR v_is_self OR l.leave_type = 'vacation' THEN l.leave_type ELSE 'absence' END,
                'start_date', l.start_date,
                'end_date', l.end_date,
                'half_day', l.half_day,
                'working_days', l.working_days,
                'reason', CASE WHEN v_is_hr OR v_is_self THEN l.reason END,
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

    IF v_is_hr THEN
        v_result := v_result || jsonb_build_object(
            'lifecycle_tasks', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', t.id, 'process', t.process, 'title', t.title, 'due_date', t.due_date,
                    'position', t.position, 'is_done', t.is_done, 'done_at', t.done_at
                ) ORDER BY t.process, t.position, t.created_at)
                FROM public.hr_lifecycle_tasks t
                WHERE t.worker_id = v_target
            ), '[]'::JSONB),
            'events', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', e.id, 'event_type', e.event_type, 'effective_date', e.effective_date,
                    'title', e.title, 'description', e.description,
                    'visible_to_employee', e.visible_to_employee, 'created_at', e.created_at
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
                    'id', e.id, 'event_type', e.event_type, 'effective_date', e.effective_date,
                    'title', e.title, 'description', e.description
                ) ORDER BY e.effective_date DESC)
                FROM public.hr_events e
                WHERE e.worker_id = v_target AND e.visible_to_employee
            ), '[]'::JSONB)
        );
    END IF;

    RETURN v_result;
END;
$function$
;

-- hr_list_leave_requests: mismo enmascarado en el listado de solicitudes.
CREATE OR REPLACE FUNCTION public.hr_list_leave_requests(p_status text DEFAULT 'pending'::text, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_me UUID := public.hr_require_worker();
    v_all BOOLEAN := public.current_worker_has_permission('hr.leave.approve') OR public.current_worker_has_permission('hr.read');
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
            'leave_type', CASE WHEN v_all OR l.worker_id = v_me OR l.leave_type = 'vacation' THEN l.leave_type ELSE 'absence' END,
            'start_date', l.start_date,
            'end_date', l.end_date,
            'half_day', l.half_day,
            'working_days', l.working_days,
            'reason', CASE WHEN v_all OR l.worker_id = v_me THEN l.reason END,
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
$function$
;

-- hr_can_upload_document_path: tope de subidas huérfanas por carpeta.
CREATE OR REPLACE FUNCTION public.hr_can_upload_document_path(p_name text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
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
    -- Evita llenar el almacenamiento con subidas que nunca se registran.
    IF (SELECT count(*) FROM storage.objects o
        WHERE o.bucket_id = 'hr-documents'
          AND lower(split_part(o.name, '/', 1)) = v_folder
          AND NOT EXISTS (SELECT 1 FROM public.hr_documents d WHERE d.storage_path = o.name)) >= 10 THEN
        RETURN FALSE;
    END IF;
    IF v_folder = v_me::TEXT THEN
        RETURN TRUE;
    END IF;
    RETURN public.current_worker_has_permission('hr.documents.manage')
       AND EXISTS (SELECT 1 FROM public.workers w WHERE w.id::TEXT = v_folder);
END;
$function$
;

COMMIT;
