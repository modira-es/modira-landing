-- ============================================================
-- 206 · Cuarentena y validación de archivos subidos
--
-- Un archivo subido por un usuario a cualquiera de los buckets de
-- documentos queda en cuarentena hasta que la Edge Function
-- `scan-uploaded-file` registra un resultado "clean" para esa versión
-- exacta del objeto (id + version). Mientras tanto solo puede leerlo
-- quien lo subió, y solo durante 15 minutos (lo necesita Storage para
-- devolver el objeto tras la subida). Nadie más puede descargarlo ni
-- firmar URLs.
--
-- Excepciones:
--   * Objetos generados en servidor con service_role (owner_id NULL):
--     PDF oficiales de facturas, presupuestos, alcances y nóminas.
--   * Objetos existentes antes de esta migración (cutoff), que no
--     pasaron por el escáner; documentado como riesgo residual.
--
-- Reversión: DROP POLICY file_scan_quarantine_select ON storage.objects;
-- las funciones y la tabla pueden conservarse sin efecto.
-- ============================================================

BEGIN;

-- ------------------------------------------------------------
-- Registro de análisis (append-only)
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.file_scan_events (
    id              BIGSERIAL PRIMARY KEY,
    scanned_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    bucket_id       TEXT NOT NULL CHECK (length(bucket_id) BETWEEN 1 AND 100),
    object_name     TEXT NOT NULL CHECK (length(object_name) BETWEEN 1 AND 1024),
    object_id       UUID,
    object_version  TEXT,
    uploaded_by     UUID,
    status          TEXT NOT NULL CHECK (status IN ('clean', 'rejected')),
    reason          TEXT CHECK (reason IS NULL OR length(reason) <= 500),
    sha256          TEXT CHECK (sha256 IS NULL OR sha256 ~ '^[0-9a-f]{64}$'),
    detected_type   TEXT CHECK (detected_type IS NULL OR detected_type IN ('application/pdf', 'image/jpeg', 'image/png')),
    size_bytes      BIGINT CHECK (size_bytes IS NULL OR size_bytes >= 0),
    av_status       TEXT CHECK (av_status IS NULL OR av_status IN ('clean', 'infected', 'error', 'not_configured')),
    av_engine       TEXT CHECK (av_engine IS NULL OR length(av_engine) <= 50)
);

CREATE INDEX IF NOT EXISTS file_scan_events_object_idx
    ON public.file_scan_events (object_id, object_version)
    WHERE status = 'clean';
CREATE INDEX IF NOT EXISTS file_scan_events_uploader_idx
    ON public.file_scan_events (uploaded_by, scanned_at DESC);

ALTER TABLE public.file_scan_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.file_scan_events FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.file_scan_events FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE public.file_scan_events_id_seq FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON public.file_scan_events TO service_role;
GRANT USAGE ON SEQUENCE public.file_scan_events_id_seq TO service_role;

-- Lectura para Dirección (investigación de incidentes).
DROP POLICY IF EXISTS file_scan_events_direction_read ON public.file_scan_events;
CREATE POLICY file_scan_events_direction_read
    ON public.file_scan_events FOR SELECT TO authenticated
    USING (public.current_worker_is_direction());
GRANT SELECT ON public.file_scan_events TO authenticated;

-- Append-only incluso para service_role.
CREATE OR REPLACE FUNCTION public.file_scan_events_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RAISE EXCEPTION 'file_scan_events es de solo inserción';
END;
$$;
REVOKE ALL ON FUNCTION public.file_scan_events_immutable() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS file_scan_events_no_update ON public.file_scan_events;
CREATE TRIGGER file_scan_events_no_update
    BEFORE UPDATE OR DELETE ON public.file_scan_events
    FOR EACH ROW EXECUTE FUNCTION public.file_scan_events_immutable();

-- ------------------------------------------------------------
-- Momento de corte: instante en que se aplica esta migración.
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.file_scan_settings (
    id                 BOOLEAN PRIMARY KEY DEFAULT true CHECK (id),
    quarantine_since   TIMESTAMPTZ NOT NULL
);
ALTER TABLE public.file_scan_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.file_scan_settings FROM PUBLIC, anon, authenticated;
INSERT INTO public.file_scan_settings (id, quarantine_since)
VALUES (true, clock_timestamp())
ON CONFLICT (id) DO NOTHING;

-- ------------------------------------------------------------
-- Buckets protegidos
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.file_scan_protected_bucket(p_bucket TEXT)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT p_bucket IN (
        'expense-documents', 'hr-documents', 'invoices', 'maintenance-invoices',
        'maintenance-proposals', 'payroll-documents', 'project-documents',
        'project-scope-documents', 'quotations'
    );
$$;

-- ------------------------------------------------------------
-- ¿Se puede servir esta versión del objeto?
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
        -- Generado en servidor (service_role no deja owner).
        p_owner_id IS NULL
        -- Anterior a la cuarentena (objetos heredados).
        OR greatest(p_created_at, coalesce(p_updated_at, p_created_at))
           < (SELECT s.quarantine_since FROM public.file_scan_settings s WHERE s.id)
        -- Quien lo acaba de subir puede leerlo durante 15 minutos.
        OR (
            p_owner_id = auth.uid()::text
            AND coalesce(p_updated_at, p_created_at) > now() - INTERVAL '15 minutes'
        )
        -- Validado por el escáner para esta versión exacta.
        OR EXISTS (
            SELECT 1
            FROM public.file_scan_events e
            WHERE e.object_id = p_object_id
              AND e.object_version IS NOT DISTINCT FROM p_version
              AND e.status = 'clean'
        );
$$;
REVOKE ALL ON FUNCTION public.storage_object_is_released(UUID, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.storage_object_is_released(UUID, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ) TO authenticated, service_role;

DROP POLICY IF EXISTS file_scan_quarantine_select ON storage.objects;
CREATE POLICY file_scan_quarantine_select
    ON storage.objects
    AS RESTRICTIVE
    FOR SELECT
    TO authenticated
    USING (
        NOT public.file_scan_protected_bucket(bucket_id)
        OR public.storage_object_is_released(id, version, owner_id, created_at, updated_at)
    );

-- ------------------------------------------------------------
-- Autorización previa al análisis (solo service_role)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.file_scan_authorize(
    p_user_id UUID,
    p_bucket  TEXT,
    p_path    TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_obj        storage.objects%ROWTYPE;
    v_day_bytes  BIGINT;
    v_user_bytes BIGINT;
    v_all_bytes  BIGINT;
BEGIN
    IF p_user_id IS NULL OR NOT public.file_scan_protected_bucket(p_bucket)
       OR p_path IS NULL OR length(p_path) NOT BETWEEN 1 AND 512 THEN
        RETURN jsonb_build_object('allowed', false, 'reason', 'invalid');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.profiles p WHERE p.id = p_user_id AND p.status = 'active'
    ) THEN
        RETURN jsonb_build_object('allowed', false, 'reason', 'inactive');
    END IF;

    -- 60 análisis cada 10 minutos por usuario (subidas por lotes incluidas).
    BEGIN
        PERFORM public.enforce_security_rate_limit('file_scan:' || p_user_id::text, 60, 600);
    EXCEPTION WHEN OTHERS THEN
        RETURN jsonb_build_object('allowed', false, 'reason', 'rate_limited', 'retry_after', 600);
    END;

    SELECT * INTO v_obj
    FROM storage.objects o
    WHERE o.bucket_id = p_bucket AND o.name = p_path;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('allowed', false, 'reason', 'not_found');
    END IF;

    IF v_obj.owner_id IS DISTINCT FROM p_user_id::text THEN
        RETURN jsonb_build_object('allowed', false, 'reason', 'not_owner');
    END IF;

    -- Cuotas: 500 MB/día y 5 GB en total por usuario; 50 GB global.
    SELECT coalesce(sum((o.metadata->>'size')::BIGINT), 0) INTO v_day_bytes
    FROM storage.objects o
    WHERE o.owner_id = p_user_id::text AND o.created_at > now() - INTERVAL '1 day';

    SELECT coalesce(sum((o.metadata->>'size')::BIGINT), 0) INTO v_user_bytes
    FROM storage.objects o
    WHERE o.owner_id = p_user_id::text;

    SELECT coalesce(sum((o.metadata->>'size')::BIGINT), 0) INTO v_all_bytes
    FROM storage.objects o;

    IF v_day_bytes > 500::BIGINT * 1024 * 1024
       OR v_user_bytes > 5::BIGINT * 1024 * 1024 * 1024
       OR v_all_bytes > 50::BIGINT * 1024 * 1024 * 1024 THEN
        RETURN jsonb_build_object('allowed', true, 'quota_exceeded', true,
            'object_id', v_obj.id, 'size', 0, 'mimetype', v_obj.metadata->>'mimetype');
    END IF;

    RETURN jsonb_build_object(
        'allowed',   true,
        'object_id', v_obj.id,
        'version',   v_obj.version,
        'size',      (v_obj.metadata->>'size')::BIGINT,
        'mimetype',  v_obj.metadata->>'mimetype'
    );
END;
$$;
REVOKE ALL ON FUNCTION public.file_scan_authorize(UUID, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.file_scan_authorize(UUID, TEXT, TEXT) TO service_role;

-- ------------------------------------------------------------
-- Registro del resultado (solo service_role)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.file_scan_record(
    p_bucket        TEXT,
    p_path          TEXT,
    p_object_id     UUID,
    p_user_id       UUID,
    p_status        TEXT,
    p_reason        TEXT,
    p_sha256        TEXT,
    p_detected_type TEXT,
    p_size          BIGINT,
    p_av_status     TEXT,
    p_av_engine     TEXT,
    p_expected_version TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_version TEXT;
BEGIN
    SELECT o.version INTO v_version
    FROM storage.objects o
    WHERE o.id = p_object_id AND o.bucket_id = p_bucket AND o.name = p_path;

    -- Un "clean" solo vale si el objeto sigue existiendo con esa ruta y
    -- con la misma versión que se autorizó y descargó (evita TOCTOU: que se
    -- sustituya el archivo entre el análisis y el registro).
    IF p_status = 'clean' AND (NOT FOUND OR v_version IS DISTINCT FROM p_expected_version) THEN
        RAISE EXCEPTION 'El objeto ha cambiado durante el análisis';
    END IF;

    INSERT INTO public.file_scan_events (
        bucket_id, object_name, object_id, object_version, uploaded_by,
        status, reason, sha256, detected_type, size_bytes, av_status, av_engine
    ) VALUES (
        p_bucket, p_path, p_object_id, v_version, p_user_id,
        p_status, left(p_reason, 500), p_sha256, p_detected_type, p_size, p_av_status, left(p_av_engine, 50)
    );

    IF p_status = 'rejected' THEN
        INSERT INTO public.security_audit_log (
            actor_user_id, db_role, action, target_table, target_id, new_data
        ) VALUES (
            p_user_id, 'service_role', 'DELETE', 'storage.objects',
            p_bucket || '/' || left(p_path, 400),
            jsonb_build_object('event', 'file_upload_rejected', 'reason', left(p_reason, 200), 'sha256', p_sha256,
                               'detected_type', p_detected_type, 'av_status', p_av_status)
        );
    END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.file_scan_record(TEXT, TEXT, UUID, UUID, TEXT, TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.file_scan_record(TEXT, TEXT, UUID, UUID, TEXT, TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, TEXT) TO service_role;

COMMIT;
