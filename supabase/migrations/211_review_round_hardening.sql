-- ============================================================
-- 211 · Correcciones de la revisión independiente (2026-12-01)
--
--  R-A2  Los documentos solo se asocian si su archivo superó el escáner
--        (la BD es la autoridad, no el frontend).
--  R-A4  Rate limit global sin bloqueos de fila (inserción + recuento).
--  R-M1  Ventana del propietario 15 → 2 min; purga de objetos no validados.
--  R-M3  Policy de PDF de presupuesto con cuenta activa.
--  R-M4  "Es trabajador" (identidad) separado de "puede operar" (puerta):
--        NOT current_user_is_worker() → NOT current_user_is_worker_account().
--  R-M5  Nóminas pagadas/canceladas: tampoco se borran ni cambian sus PDF.
--  R-M6  Dirección puede restablecer el MFA de una cuenta (auditado).
--  R-B   Vacaciones que cruzan de año solo bloqueadas en autoservicio;
--        URL de web de empresa sin exigir esquema; retención de
--        file_scan_events (24 meses).
-- ============================================================

BEGIN;

-- ------------------------------------------------------------
-- R-M1 · Ventana del propietario: 2 minutos (basta para la respuesta de
--        Storage a la subida; reduce el margen para firmar URL sin validar).
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.storage_object_is_released(
    p_object_id  UUID,
    p_version    TEXT,
    p_owner_id   TEXT,
    p_created_at TIMESTAMPTZ,
    p_updated_at TIMESTAMPTZ
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT
        p_owner_id IS NULL
        OR greatest(p_created_at, coalesce(p_updated_at, p_created_at))
           < (SELECT s.quarantine_since FROM public.file_scan_settings s WHERE s.id)
        OR (
            p_owner_id = auth.uid()::text
            AND coalesce(p_updated_at, p_created_at) > now() - INTERVAL '2 minutes'
        )
        OR EXISTS (
            SELECT 1
            FROM public.file_scan_events e
            WHERE e.object_id = p_object_id
              AND e.object_version IS NOT DISTINCT FROM p_version
              AND e.status = 'clean'
        );
$$;

-- Objetos de usuario sin validar a los 30 minutos (los purga la Edge
-- Function file-scan-purge, que los borra por la API de Storage para que
-- cualquier URL firmada deje de funcionar).
CREATE OR REPLACE FUNCTION public.file_scan_stale_objects(p_limit INTEGER DEFAULT 100)
RETURNS TABLE(bucket_id TEXT, name TEXT, object_id UUID, owner_id TEXT)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT o.bucket_id, o.name, o.id, o.owner_id
    FROM storage.objects o
    WHERE public.file_scan_protected_bucket(o.bucket_id)
      AND o.owner_id IS NOT NULL
      AND greatest(o.created_at, coalesce(o.updated_at, o.created_at))
          >= (SELECT s.quarantine_since FROM public.file_scan_settings s WHERE s.id)
      AND coalesce(o.updated_at, o.created_at) < now() - INTERVAL '30 minutes'
      AND NOT EXISTS (
          SELECT 1 FROM public.file_scan_events e
          WHERE e.object_id = o.id
            AND e.object_version IS NOT DISTINCT FROM o.version
            AND e.status = 'clean'
      )
    ORDER BY o.created_at
    LIMIT least(greatest(coalesce(p_limit, 100), 1), 500);
$$;
REVOKE ALL ON FUNCTION public.file_scan_stale_objects(INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.file_scan_stale_objects(INTEGER) TO service_role;

-- Secreto del cron de purga (en Vault; su valor no aparece en ningún sitio).
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'file_scan_purge_secret') THEN
        PERFORM vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'file_scan_purge_secret',
                                    'Secreto del cron que purga archivos no validados (migración 211)');
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.file_scan_verify_purge_secret(p_secret TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions, pg_temp
AS $$
    SELECT p_secret IS NOT NULL
       AND length(p_secret) BETWEEN 32 AND 200
       AND EXISTS (
           SELECT 1 FROM vault.decrypted_secrets s
           WHERE s.name = 'file_scan_purge_secret'
             AND digest(s.decrypted_secret, 'sha256') = digest(p_secret, 'sha256')
       );
$$;
REVOKE ALL ON FUNCTION public.file_scan_verify_purge_secret(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.file_scan_verify_purge_secret(TEXT) TO service_role;

SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'modira-file-scan-purge';
SELECT cron.schedule('modira-file-scan-purge', '*/10 * * * *', $cron$
    SELECT net.http_post(
        url := 'https://ddjlsuceyqhhfhuiexat.supabase.co/functions/v1/file-scan-purge',
        headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'x-modira-cron-secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'file_scan_purge_secret' LIMIT 1)
        ),
        body := '{"action":"purge"}'::jsonb,
        timeout_milliseconds := 60000
    );
$cron$);

-- ------------------------------------------------------------
-- R-A2 · Asociar un documento exige que su archivo esté liberado.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.storage_path_is_released(p_bucket TEXT, p_name TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM storage.objects o
        WHERE o.bucket_id = p_bucket
          AND o.name = p_name
          AND (
              o.owner_id IS NULL
              OR greatest(o.created_at, coalesce(o.updated_at, o.created_at))
                 < (SELECT s.quarantine_since FROM public.file_scan_settings s WHERE s.id)
              OR EXISTS (
                  SELECT 1 FROM public.file_scan_events e
                  WHERE e.object_id = o.id
                    AND e.object_version IS NOT DISTINCT FROM o.version
                    AND e.status = 'clean'
              )
          )
    );
$$;
REVOKE ALL ON FUNCTION public.storage_path_is_released(TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.storage_path_is_released(TEXT, TEXT) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.require_released_document()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_bucket TEXT := TG_ARGV[0];
    v_column TEXT := TG_ARGV[1];
    v_new    TEXT := to_jsonb(NEW) ->> v_column;
    v_old    TEXT := CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) ->> v_column END;
BEGIN
    IF v_new IS NOT NULL AND v_new IS DISTINCT FROM v_old
       AND NOT public.storage_path_is_released(v_bucket, v_new) THEN
        RAISE EXCEPTION 'El documento no ha superado la validación de seguridad. Vuelve a subirlo.'
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.require_released_document() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS project_documents_require_released ON public.project_documents;
CREATE TRIGGER project_documents_require_released
    BEFORE INSERT OR UPDATE OF storage_path ON public.project_documents
    FOR EACH ROW EXECUTE FUNCTION public.require_released_document('project-documents', 'storage_path');

DROP TRIGGER IF EXISTS expense_documents_require_released ON public.expense_documents;
CREATE TRIGGER expense_documents_require_released
    BEFORE INSERT OR UPDATE OF storage_path ON public.expense_documents
    FOR EACH ROW EXECUTE FUNCTION public.require_released_document('expense-documents', 'storage_path');

DROP TRIGGER IF EXISTS hr_documents_require_released ON public.hr_documents;
CREATE TRIGGER hr_documents_require_released
    BEFORE INSERT OR UPDATE OF storage_path ON public.hr_documents
    FOR EACH ROW EXECUTE FUNCTION public.require_released_document('hr-documents', 'storage_path');

DROP TRIGGER IF EXISTS maintenance_proposal_documents_require_released ON public.maintenance_custom_proposal_documents;
CREATE TRIGGER maintenance_proposal_documents_require_released
    BEFORE INSERT OR UPDATE OF document_path ON public.maintenance_custom_proposal_documents
    FOR EACH ROW EXECUTE FUNCTION public.require_released_document('maintenance-proposals', 'document_path');

DROP TRIGGER IF EXISTS maintenance_invoices_require_released ON public.maintenance_invoices;
CREATE TRIGGER maintenance_invoices_require_released
    BEFORE INSERT OR UPDATE OF document_path ON public.maintenance_invoices
    FOR EACH ROW EXECUTE FUNCTION public.require_released_document('maintenance-invoices', 'document_path');

-- ------------------------------------------------------------
-- R-A4 · Rate limit sin bloqueos: una fila por petición y recuento por
--        índice. Las peticiones concurrentes ya no se serializan.
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.api_request_events (
    rate_key TEXT        NOT NULL CHECK (length(rate_key) BETWEEN 1 AND 200),
    at       TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS api_request_events_key_at_idx ON public.api_request_events (rate_key, at DESC);
ALTER TABLE public.api_request_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.api_request_events FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.api_request_events FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.api_request_events TO service_role;

-- Devuelve 0 si se permite; si no, los segundos para Retry-After.
CREATE OR REPLACE FUNCTION public.api_rate_limit_take(p_key TEXT, p_limit_10s INTEGER, p_limit_60s INTEGER)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_now TIMESTAMPTZ := clock_timestamp();
    v_10  INTEGER;
    v_60  INTEGER;
BEGIN
    INSERT INTO public.api_request_events (rate_key, at) VALUES (p_key, v_now);
    SELECT count(*) FILTER (WHERE at > v_now - INTERVAL '10 seconds'),
           count(*)
      INTO v_10, v_60
      FROM public.api_request_events
     WHERE rate_key = p_key AND at > v_now - INTERVAL '60 seconds';
    IF v_10 > p_limit_10s THEN RETURN 10; END IF;
    IF v_60 > p_limit_60s THEN RETURN 60; END IF;
    RETURN 0;
END;
$$;
REVOKE ALL ON FUNCTION public.api_rate_limit_take(TEXT, INTEGER, INTEGER) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION api_guard.check_api_request()
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_claims JSONB := coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb);
    v_role   TEXT := coalesce(v_claims->>'role', current_user);
    v_sub    TEXT := nullif(v_claims->>'sub', '');
    v_ip     TEXT;
    v_retry  INTEGER := 0;
BEGIN
    IF current_setting('transaction_read_only', true) = 'on' OR v_role = 'service_role' THEN
        RETURN;
    END IF;

    v_ip := public.rate_limit_ip_key(public.observed_request_ip());

    IF v_role = 'anon' OR v_sub IS NULL THEN
        v_retry := public.api_rate_limit_take('anon:ip:' || v_ip, 15, 30);
    ELSE
        v_retry := public.api_rate_limit_take('user:' || v_sub, 150, 600);
        IF v_retry = 0 THEN
            v_retry := public.api_rate_limit_take('auth:ip:' || v_ip, 300, 1200);
        END IF;
    END IF;

    IF v_retry > 0 THEN
        RAISE SQLSTATE 'PGRST' USING
            MESSAGE = json_build_object(
                'code', 'MODIRA_RATE_LIMIT',
                'message', 'Demasiadas solicitudes. Espera unos segundos y vuelve a intentarlo.',
                'details', null,
                'hint', null
            )::text,
            DETAIL = json_build_object(
                'status', 429,
                'status_text', 'Too Many Requests',
                'headers', json_build_object('Retry-After', v_retry::text)
            )::text;
    END IF;
END;
$$;
REVOKE ALL ON FUNCTION api_guard.check_api_request() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api_guard.check_api_request() TO anon, authenticated, service_role, authenticator;

CREATE OR REPLACE FUNCTION public.cleanup_api_request_rate_limits()
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    DELETE FROM public.api_request_events WHERE at < now() - INTERVAL '2 minutes';
    DELETE FROM public.api_request_rate_limits WHERE window_start < now() - INTERVAL '10 minutes';
$$;

SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'modira-cleanup-api-rate-limits';
SELECT cron.schedule('modira-cleanup-api-rate-limits', '* * * * *', 'SELECT public.cleanup_api_request_rate_limits();');

-- ------------------------------------------------------------
-- R-M4 · Identidad de trabajador separada de la puerta de sesión.
-- ------------------------------------------------------------
DO $$
DECLARE
    p RECORD;
    v_qual TEXT;
    v_check TEXT;
    v_roles TEXT;
BEGIN
    FOR p IN
        SELECT * FROM pg_policies
        WHERE schemaname IN ('public', 'storage')
          AND (coalesce(qual, '') LIKE '%NOT current_user_is_worker()%'
               OR coalesce(with_check, '') LIKE '%NOT current_user_is_worker()%')
    LOOP
        v_qual  := replace(p.qual, 'NOT current_user_is_worker()', 'NOT public.current_user_is_worker_account()');
        v_check := replace(p.with_check, 'NOT current_user_is_worker()', 'NOT public.current_user_is_worker_account()');
        SELECT string_agg(quote_ident(r), ', ') INTO v_roles FROM unnest(p.roles) r;
        EXECUTE format('DROP POLICY %I ON %I.%I', p.policyname, p.schemaname, p.tablename);
        EXECUTE format('CREATE POLICY %I ON %I.%I AS %s FOR %s TO %s%s%s',
            p.policyname, p.schemaname, p.tablename, p.permissive, p.cmd, v_roles,
            CASE WHEN v_qual IS NOT NULL THEN ' USING (' || v_qual || ')' ELSE '' END,
            CASE WHEN v_check IS NOT NULL THEN ' WITH CHECK (' || v_check || ')' ELSE '' END);
    END LOOP;
END;
$$;

-- R-M3 · PDF de presupuesto para clientes: cuenta activa y no trabajador.
DO $$
DECLARE
    v_qual TEXT;
BEGIN
    SELECT qual INTO v_qual FROM pg_policies
    WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'quotation_documents_client_select';
    IF v_qual IS NOT NULL AND v_qual NOT LIKE '%current_user_is_active()%' THEN
        EXECUTE 'DROP POLICY quotation_documents_client_select ON storage.objects';
        EXECUTE format('CREATE POLICY quotation_documents_client_select ON storage.objects AS PERMISSIVE FOR SELECT TO authenticated USING (public.current_user_is_active() AND NOT public.current_user_is_worker_account() AND (%s))', v_qual);
    END IF;
END;
$$;

-- ------------------------------------------------------------
-- R-M5 · Nóminas pagadas o canceladas: definitivas también ante DELETE y
--        sus documentos.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.payroll_status_label(p_status TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT CASE p_status WHEN 'paid' THEN 'pagada' WHEN 'cancelled' THEN 'cancelada'
                         WHEN 'approved' THEN 'aprobada' WHEN 'draft' THEN 'en borrador' ELSE p_status END;
$$;

CREATE OR REPLACE FUNCTION public.guard_payroll_record_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.status IN ('paid', 'cancelled') THEN
            RAISE EXCEPTION 'Una nómina % no se puede eliminar', public.payroll_status_label(OLD.status) USING ERRCODE = '42501';
        END IF;
        RETURN OLD;
    END IF;

    IF NEW.net_salary > NEW.gross_salary THEN
        RAISE EXCEPTION 'El neto no puede superar el bruto' USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'UPDATE' THEN
        IF OLD.status IN ('paid', 'cancelled') THEN
            RAISE EXCEPTION 'Una nómina % no se puede modificar', public.payroll_status_label(OLD.status) USING ERRCODE = '42501';
        END IF;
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
    BEFORE INSERT OR UPDATE OR DELETE ON public.payroll_records
    FOR EACH ROW EXECUTE FUNCTION public.guard_payroll_record_transition();

CREATE OR REPLACE FUNCTION public.guard_payroll_document_path()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_status TEXT;
BEGIN
    SELECT r.status INTO v_status FROM public.payroll_records r
    WHERE r.id = CASE WHEN TG_OP = 'DELETE' THEN OLD.payroll_id ELSE NEW.payroll_id END;
    IF v_status IN ('paid', 'cancelled') THEN
        RAISE EXCEPTION 'Los documentos de una nómina % no se pueden cambiar', public.payroll_status_label(v_status) USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    IF TG_OP = 'UPDATE' AND (
        NEW.storage_path IS DISTINCT FROM OLD.storage_path
        OR NEW.payroll_id IS DISTINCT FROM OLD.payroll_id
        OR (NEW.sha256 IS DISTINCT FROM OLD.sha256 AND OLD.sha256 IS NOT NULL)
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
    BEFORE INSERT OR UPDATE OR DELETE ON public.payroll_documents
    FOR EACH ROW EXECUTE FUNCTION public.guard_payroll_document_path();

-- ------------------------------------------------------------
-- R-M6 · Restablecer el MFA de una cuenta (p. ej. móvil perdido o factor
--        dado de alta por un atacante con la contraseña).
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_reset_user_mfa(p_user_id UUID, p_reason TEXT)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_count INTEGER;
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección puede restablecer la verificación en dos pasos' USING ERRCODE = '42501';
    END IF;
    IF coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2' THEN
        RAISE EXCEPTION 'Verifica primero tu propia sesión con la verificación en dos pasos' USING ERRCODE = '42501';
    END IF;
    IF p_user_id IS NULL OR p_user_id = auth.uid() THEN
        RAISE EXCEPTION 'Indica otra cuenta' USING ERRCODE = '22023';
    END IF;
    IF p_reason IS NULL OR length(btrim(p_reason)) NOT BETWEEN 10 AND 500 THEN
        RAISE EXCEPTION 'Indica el motivo (10-500 caracteres)' USING ERRCODE = '22023';
    END IF;

    DELETE FROM auth.mfa_factors WHERE user_id = p_user_id;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    -- Cierra todas sus sesiones: tendrá que volver a entrar.
    DELETE FROM auth.sessions WHERE user_id = p_user_id;

    INSERT INTO public.security_audit_log (actor_user_id, db_role, action, target_table, target_id, new_data)
    VALUES (auth.uid(), current_user, 'DELETE', 'auth.mfa_factors', p_user_id::text,
            jsonb_build_object('event', 'mfa_reset', 'factors_removed', v_count, 'reason', left(btrim(p_reason), 500)));
    RETURN v_count;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_reset_user_mfa(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_reset_user_mfa(UUID, TEXT) TO authenticated;

-- ------------------------------------------------------------
-- R-B · Ajustes menores
-- ------------------------------------------------------------
-- Vacaciones que cruzan de año: solo se bloquean en autoservicio; RRHH
-- puede registrar periodos históricos.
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
       AND extract(year FROM NEW.start_date) <> extract(year FROM NEW.end_date)
       AND NEW.created_by IS NOT DISTINCT FROM (SELECT w.auth_user_id FROM public.workers w WHERE w.id = NEW.worker_id) THEN
        RAISE EXCEPTION 'Divide las vacaciones que cruzan de año en dos solicitudes' USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$$;

-- La web de una empresa puede guardarse sin esquema (www.empresa.com);
-- React bloquea javascript: al pintarla. Se mantiene el límite de longitud.
ALTER TABLE public.companies DROP CONSTRAINT IF EXISTS companies_website_scheme;

-- Retención de file_scan_events (24 meses): única excepción al append-only.
CREATE OR REPLACE FUNCTION public.file_scan_events_immutable()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF TG_OP = 'DELETE'
       AND current_setting('modira.retention_purge', true) = 'on'
       AND OLD.scanned_at < now() - INTERVAL '24 months' THEN
        RETURN OLD;
    END IF;
    RAISE EXCEPTION 'file_scan_events es de solo inserción';
END;
$$;

CREATE OR REPLACE FUNCTION public.cleanup_file_scan_events()
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    PERFORM set_config('modira.retention_purge', 'on', true);
    DELETE FROM public.file_scan_events WHERE scanned_at < now() - INTERVAL '24 months';
END;
$$;
REVOKE ALL ON FUNCTION public.cleanup_file_scan_events() FROM PUBLIC, anon, authenticated;

SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'modira-cleanup-file-scan-events';
SELECT cron.schedule('modira-cleanup-file-scan-events', '45 4 * * 0', 'SELECT public.cleanup_file_scan_events();');

COMMIT;
