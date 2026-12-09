-- =====================================================================
-- 220 · Índices de claves foráneas de 215/216 usadas en uniones y borrados
--
-- Solo las que participan en consultas del CRM o en ON DELETE (borrar una
-- ejecución, una incidencia o un proyecto). Las columnas de auditoría
-- (*_by → workers, tabla de pocas filas) no se indexan a propósito.
-- =====================================================================
BEGIN;

CREATE INDEX IF NOT EXISTS automation_incidents_first_run_idx ON public.automation_incidents (first_run_id) WHERE first_run_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS automation_incidents_last_run_idx ON public.automation_incidents (last_run_id) WHERE last_run_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS automation_incidents_assigned_idx ON public.automation_incidents (assigned_worker_id) WHERE assigned_worker_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS automation_incidents_ticket_idx ON public.automation_incidents (support_ticket_id) WHERE support_ticket_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS project_tasks_automation_incident_idx ON public.project_tasks (automation_incident_id) WHERE automation_incident_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS work_time_entries_automation_idx ON public.work_time_entries (automation_id) WHERE automation_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS work_time_entries_incident_idx ON public.work_time_entries (automation_incident_id) WHERE automation_incident_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS service_coverage_items_project_idx ON public.service_coverage_items (project_id) WHERE project_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS service_coverages_quotation_idx ON public.service_coverages (source_quotation_id) WHERE source_quotation_id IS NOT NULL;

COMMIT;
