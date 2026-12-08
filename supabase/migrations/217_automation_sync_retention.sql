-- =====================================================================
-- 217 · Retención del historial de sincronización de automatizaciones
--
-- El agente local envía un lote vacío de mantenimiento cuando no hay
-- cambios (para que automation_monitor_tick no marque la conexión como
-- obsoleta). Esos lotes no aportan historial: se conservan 7 días.
-- Los lotes con datos se conservan 180 días; los fallidos y parciales,
-- 365 días. El historial de negocio (automation_runs, automation_events,
-- automation_incidents) NO se toca.
-- =====================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.automation_prune_sync_runs()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_empty integer;
    v_old integer;
BEGIN
    DELETE FROM public.automation_sync_runs
    WHERE status = 'success'
      AND workflows_received = 0 AND executions_received = 0
      AND jsonb_array_length(item_errors) = 0
      AND started_at < now() - interval '7 days';
    GET DIAGNOSTICS v_empty = ROW_COUNT;

    DELETE FROM public.automation_sync_runs
    WHERE (status = 'success' AND started_at < now() - interval '180 days')
       OR (status IN ('partial', 'error') AND started_at < now() - interval '365 days')
       OR (status = 'running' AND started_at < now() - interval '30 days');
    GET DIAGNOSTICS v_old = ROW_COUNT;

    RETURN jsonb_build_object('empty_deleted', v_empty, 'old_deleted', v_old);
END;
$$;

REVOKE ALL ON FUNCTION public.automation_prune_sync_runs() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.automation_prune_sync_runs() TO service_role;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'modira-automation-sync-retention') THEN
        PERFORM cron.unschedule('modira-automation-sync-retention');
    END IF;
    PERFORM cron.schedule('modira-automation-sync-retention', '40 3 * * *', 'SELECT public.automation_prune_sync_runs();');
END;
$$;

COMMIT;
