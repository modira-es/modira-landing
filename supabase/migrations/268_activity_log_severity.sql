-- =============================================================================
-- 268 · Gravedad en el registro de actividad (funciones por rol, 13).
--
-- activity_log no tenía nivel: el CRM detectaba los errores por el texto
-- (Logs, filtro «Con error»: /error|fail|fall/ en la acción o la descripción).
-- 1. Columna severity (info | warning | error), NOT NULL con valor por defecto
--    'info': ningún INSERT existente cambia ni puede fallar por ella.
-- 2. Trigger BEFORE INSERT: si la fila llega como 'info', la clasifica por la
--    acción con el mismo criterio que Logs. No lanza excepciones.
-- 3. Backfill de las filas existentes con la misma clasificación.
-- 4. get_activity_log_alerts: avisos y errores recientes para el inicio de
--    Desarrollo (system.error_logs.read, el mismo permiso que la RLS).
-- Reversión: docs/qa/funciones-por-rol/reversion-268.sql (fuera del repo).
-- =============================================================================
BEGIN;

ALTER TABLE public.activity_log
    ADD COLUMN IF NOT EXISTS severity text NOT NULL DEFAULT 'info';

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'activity_log_severity_check') THEN
        ALTER TABLE public.activity_log
            ADD CONSTRAINT activity_log_severity_check CHECK (severity IN ('info', 'warning', 'error'));
    END IF;
END $$;

COMMENT ON COLUMN public.activity_log.severity IS
    '268: gravedad del registro (info, warning, error). Si quien escribe no la indica, la clasifica el trigger activity_log_set_severity por la acción.';

-- Clasificación: misma regla que el filtro «Con error» de Logs para los errores;
-- avisos para bajas, impagos, bloqueos y cambios de seguridad de una cuenta.
CREATE OR REPLACE FUNCTION public.activity_log_classify_severity(p_action text, p_description text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
    SELECT CASE
        WHEN coalesce(p_action, '') || ' ' || coalesce(p_description, '') ~* '(error|fail|fall)' THEN 'error'
        WHEN coalesce(p_action, '') ~* '(cancel|unpaid|impag|block|bloque|mfa_reset|revoke|revoc|suspend|superseded)' THEN 'warning'
        ELSE 'info'
    END;
$$;
REVOKE ALL ON FUNCTION public.activity_log_classify_severity(text, text) FROM PUBLIC, anon;

CREATE OR REPLACE FUNCTION public.activity_log_set_severity()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.severity IS NULL OR NEW.severity = 'info' THEN
        NEW.severity := public.activity_log_classify_severity(NEW.action, NEW.description);
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.activity_log_set_severity() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS activity_log_set_severity ON public.activity_log;
CREATE TRIGGER activity_log_set_severity
    BEFORE INSERT ON public.activity_log
    FOR EACH ROW EXECUTE FUNCTION public.activity_log_set_severity();

-- Backfill (solo lo que hoy es 'info' por defecto).
UPDATE public.activity_log
SET severity = public.activity_log_classify_severity(action, description)
WHERE severity = 'info'
  AND public.activity_log_classify_severity(action, description) <> 'info';

CREATE INDEX IF NOT EXISTS activity_log_severity_recent_idx
    ON public.activity_log (created_at DESC) WHERE severity <> 'info';

-- Avisos y errores desde una fecha (por defecto, 24 horas).
CREATE OR REPLACE FUNCTION public.get_activity_log_alerts(p_since timestamptz DEFAULT NULL, p_limit integer DEFAULT 50)
RETURNS TABLE (
    id uuid, created_at timestamptz, severity text, action text, resource_type text,
    resource_id uuid, description text, company_id uuid
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('system.error_logs.read');
    IF p_limit IS NULL OR p_limit < 1 OR p_limit > 200 THEN
        RAISE EXCEPTION 'El límite debe estar entre 1 y 200';
    END IF;
    RETURN QUERY
    SELECT a.id, a.created_at, a.severity, a.action, a.resource_type, a.resource_id, a.description, a.company_id
    FROM public.activity_log a
    WHERE a.severity <> 'info'
      AND a.created_at >= coalesce(p_since, now() - interval '24 hours')
    ORDER BY a.created_at DESC
    LIMIT p_limit;
END;
$$;
REVOKE ALL ON FUNCTION public.get_activity_log_alerts(timestamptz, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_activity_log_alerts(timestamptz, integer) TO authenticated;

COMMIT;
