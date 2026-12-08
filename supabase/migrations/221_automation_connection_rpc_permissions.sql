-- =====================================================================
-- 221 · Permisos coherentes en las RPC de conexión del agente
--
-- * request_automation_resync: la pestaña Integraciones del CRM la ofrece a
--   quien gestiona integraciones; en 215 exigía automations.update. Ahora
--   basta con cualquiera de los dos (Dirección y Desarrollo tienen ambos;
--   ningún rol pierde acceso).
-- * set_automation_connection_status: mismo límite de frecuencia que el
--   resto de RPC de escritura de conexiones.
-- =====================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.request_automation_resync(p_connection_id uuid)
RETURNS timestamptz
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_at timestamptz := now();
BEGIN
    IF public.current_worker_has_permission('automations.integrations.manage') THEN
        PERFORM public.require_current_worker_permission('automations.integrations.manage');
    ELSE
        PERFORM public.require_current_worker_permission('automations.update');
    END IF;
    PERFORM public.enforce_security_rate_limit('automations:resync:' || auth.uid()::text, 20, 3600);
    UPDATE public.automation_connections SET resync_requested_at = v_at, resync_requested_by = public.current_worker_id()
    WHERE id = p_connection_id AND status <> 'disabled';
    IF NOT FOUND THEN RAISE EXCEPTION 'Conexión no encontrada o desactivada'; END IF;
    PERFORM public.automation_log_event(NULL, p_connection_id, 'resync_requested', 'Sincronización completa solicitada',
        'El agente la ejecutará en su próximo ciclo.', '{}'::jsonb, 'info', 'worker', public.current_worker_id());
    RETURN v_at;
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
    PERFORM public.enforce_security_rate_limit('automations:connection:' || auth.uid()::text, 10, 3600);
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

REVOKE ALL ON FUNCTION public.request_automation_resync(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_automation_connection_status(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_automation_resync(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_automation_connection_status(uuid, boolean) TO authenticated;

COMMIT;
