-- ============================================================================
-- 233 · El cliente ve solo el estado de sus automatizaciones
-- ============================================================================
-- automations_client_select y automation_runs_client_select daban al cliente
-- todas las columnas: mensaje de error en bruto de n8n, nodo del fallo, URL
-- del editor interno, trabajador asignado, integraciones… El portal no lee
-- estas tablas: usa la RPC get_client_service_overview (SECURITY DEFINER),
-- que devuelve solo nombre, finalidad, salud, actividad y recuentos de la
-- empresa de la persona usuaria. Se retiran las dos políticas; el acceso de
-- la plantilla (políticas *_rbac_select con automations.read) no cambia.
-- ============================================================================
DROP POLICY IF EXISTS automations_client_select ON public.automations;
DROP POLICY IF EXISTS automation_runs_client_select ON public.automation_runs;
