-- =====================================================================
-- 223 · Solo URLs http(s) en los enlaces externos de automatizaciones
--
-- El CRM pinta automations.external_url como enlace. La Edge Function ya
-- solo genera http(s), pero la tabla no lo exigía (editor_base_url sí, por
-- automation_connections_editor_base_url_check de la 215). Este CHECK lo
-- garantiza para cualquier vía de escritura (javascript:, data:, etc.).
-- =====================================================================
BEGIN;

ALTER TABLE public.automations DROP CONSTRAINT IF EXISTS automations_external_url_scheme;
ALTER TABLE public.automations ADD CONSTRAINT automations_external_url_scheme
    CHECK (external_url IS NULL OR external_url ~* '^https?://[^\s]+$');

COMMIT;
