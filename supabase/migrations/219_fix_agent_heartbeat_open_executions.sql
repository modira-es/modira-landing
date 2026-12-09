-- =====================================================================
-- 219 · Corrige 218: automation_runs usa la columna «inicio», no started_at
--
-- El agente vuelve a consultar en n8n las ejecuciones que quedaron en
-- curso o en espera. Si pierde su estado local (reinstalación, otro
-- equipo), las reconstruye con esta lista y no se quedan "ejecutando"
-- para siempre en el CRM. Sin cambios de permisos: solo service_role.
-- =====================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.automation_agent_heartbeat(p_connection_id uuid, p_info jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_conn public.automation_connections;
    v_open jsonb;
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

    SELECT COALESCE(jsonb_object_agg(o.external_id, o.external_status), '{}'::jsonb) INTO v_open
    FROM (
        SELECT r.external_id, COALESCE(r.external_status, 'unknown') AS external_status
        FROM public.automation_runs r
        WHERE r.connection_id = p_connection_id
          AND r.external_id IS NOT NULL
          AND r.estado IN ('pendiente', 'ejecutando', 'en_espera')
          AND r.inicio > now() - interval '30 days'
        ORDER BY r.inicio DESC
        LIMIT 500
    ) o;

    RETURN jsonb_build_object(
        'sync_cursor', v_conn.sync_cursor, 'last_full_sync_at', v_conn.last_full_sync_at,
        'resync_requested_at', v_conn.resync_requested_at, 'status', v_conn.status,
        'open_executions', v_open
    );
END;
$$;

REVOKE ALL ON FUNCTION public.automation_agent_heartbeat(uuid, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.automation_agent_heartbeat(uuid, jsonb) TO service_role;

COMMIT;
