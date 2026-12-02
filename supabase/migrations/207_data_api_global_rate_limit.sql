-- ============================================================
-- 207 · Rate limit global y persistente de la Data API (PostgREST)
--
-- Complementa los límites por dominio existentes (triggers por tabla,
-- límites de IA, formularios públicos, gastos, mantenimiento...).
-- Se ejecuta en CADA petición a la Data API mediante
-- pgrst.db_pre_request y aplica un techo por usuario y por IP a todas
-- las peticiones que escriben (INSERT/UPDATE/DELETE y RPC volátiles).
--
-- Las peticiones en transacción de solo lectura (GET, HEAD y RPC STABLE)
-- no pueden escribir el contador; se dejan pasar y quedan protegidas por
-- RLS, statement_timeout (anon 3 s, authenticated 8 s) y paginación.
--
-- Respuesta al superar el límite: HTTP 429 con cabecera Retry-After.
--
-- Límites (ventana fija de 60 s, más ráfaga de 10 s):
--   anon            : 30/min por IP (/64 en IPv6), ráfaga 15/10 s
--   authenticated   : 600/min por usuario, ráfaga 150/10 s
--                     1200/min por IP (oficina con NAT), ráfaga 300/10 s
--
-- Reversión:
--   ALTER ROLE authenticator RESET pgrst.db_pre_request;
--   NOTIFY pgrst, 'reload config';
-- ============================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.api_request_rate_limits (
    rate_key      TEXT        NOT NULL CHECK (length(rate_key) BETWEEN 1 AND 200),
    window_start  TIMESTAMPTZ NOT NULL,
    request_count INTEGER     NOT NULL DEFAULT 1 CHECK (request_count >= 0),
    PRIMARY KEY (rate_key, window_start)
);

ALTER TABLE public.api_request_rate_limits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.api_request_rate_limits FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.api_request_rate_limits FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.api_request_rate_limits TO service_role;

-- IPv6 se agrupa por /64 (rotar dentro del mismo /64 no evita el límite).
CREATE OR REPLACE FUNCTION public.rate_limit_ip_key(p_ip TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    v_inet INET;
BEGIN
    IF p_ip IS NULL OR p_ip = '' THEN
        RETURN 'unknown';
    END IF;
    BEGIN
        v_inet := p_ip::INET;
    EXCEPTION WHEN OTHERS THEN
        RETURN 'invalid';
    END;
    IF family(v_inet) = 6 THEN
        RETURN host(network(set_masklen(v_inet, 64))) || '/64';
    END IF;
    RETURN host(v_inet);
END;
$$;

CREATE OR REPLACE FUNCTION public.api_rate_limit_hit(
    p_key    TEXT,
    p_window INTEGER,
    p_limit  INTEGER
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_start TIMESTAMPTZ := to_timestamp(floor(extract(epoch FROM clock_timestamp()) / p_window) * p_window);
    v_count INTEGER;
BEGIN
    INSERT INTO public.api_request_rate_limits AS r (rate_key, window_start, request_count)
    VALUES (p_key, v_start, 1)
    ON CONFLICT (rate_key, window_start)
    DO UPDATE SET request_count = r.request_count + 1
    RETURNING r.request_count INTO v_count;

    RETURN v_count <= p_limit;
END;
$$;
REVOKE ALL ON FUNCTION public.api_rate_limit_hit(TEXT, INTEGER, INTEGER) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.check_api_request()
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
    v_path   TEXT := left(coalesce(current_setting('request.path', true), ''), 200);
    v_ok     BOOLEAN := true;
    v_retry  INTEGER := 60;
    v_key    TEXT;
BEGIN
    -- Sin contador en transacciones de solo lectura (GET/HEAD/RPC STABLE).
    IF current_setting('transaction_read_only', true) = 'on' THEN
        RETURN;
    END IF;

    -- service_role (Edge Functions, cron) no se limita aquí.
    IF v_role = 'service_role' THEN
        RETURN;
    END IF;

    v_ip := public.rate_limit_ip_key(public.observed_request_ip());

    IF v_role = 'anon' OR v_sub IS NULL THEN
        v_key := 'anon:ip:' || v_ip;
        IF NOT public.api_rate_limit_hit(v_key || ':10s', 10, 15) THEN v_ok := false; v_retry := 10; END IF;
        IF v_ok AND NOT public.api_rate_limit_hit(v_key || ':60s', 60, 30) THEN v_ok := false; END IF;
    ELSE
        v_key := 'user:' || v_sub;
        IF NOT public.api_rate_limit_hit(v_key || ':10s', 10, 150) THEN v_ok := false; v_retry := 10; END IF;
        IF v_ok AND NOT public.api_rate_limit_hit(v_key || ':60s', 60, 600) THEN v_ok := false; END IF;
        IF v_ok THEN
            v_key := 'auth:ip:' || v_ip;
            IF NOT public.api_rate_limit_hit(v_key || ':10s', 10, 300) THEN v_ok := false; v_retry := 10; END IF;
            IF v_ok AND NOT public.api_rate_limit_hit(v_key || ':60s', 60, 1200) THEN v_ok := false; END IF;
        END IF;
    END IF;

    IF NOT v_ok THEN
        -- El RAISE revierte la transacción: el bloqueo queda registrado en
        -- los logs de la API (status 429), no en una tabla.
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
REVOKE ALL ON FUNCTION public.check_api_request() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.check_api_request() TO anon, authenticated, service_role, authenticator;

-- Limpieza: ventanas de más de 10 minutos.
CREATE OR REPLACE FUNCTION public.cleanup_api_request_rate_limits()
RETURNS VOID
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    DELETE FROM public.api_request_rate_limits WHERE window_start < now() - INTERVAL '10 minutes';
$$;
REVOKE ALL ON FUNCTION public.cleanup_api_request_rate_limits() FROM PUBLIC, anon, authenticated;

SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'modira-cleanup-api-rate-limits';
SELECT cron.schedule('modira-cleanup-api-rate-limits', '*/5 * * * *', 'SELECT public.cleanup_api_request_rate_limits();');

ALTER ROLE authenticator SET pgrst.db_pre_request = 'public.check_api_request';
NOTIFY pgrst, 'reload config';

COMMIT;
