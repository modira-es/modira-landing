-- =====================================================================
-- 222 · Validación de vínculos del registro de tiempo
--
-- log_work_time comprobaba la automatización pero no la incidencia, y la
-- tabla no tenía trigger: un registro podía apuntar a una incidencia de
-- otro cliente. Ahora, para cada fila nueva o modificada en sus vínculos:
--   * la tarea, si la hay, pertenece a la misma cobertura (o no tiene);
--   * la automatización está cubierta por la cobertura;
--   * la incidencia es de una automatización cubierta por la cobertura,
--     o (sin cobertura) del mismo cliente que el proyecto de la tarea.
-- Los registros existentes se comprueban abajo; la migración falla si
-- alguno no cumple (no se corrige nada en silencio).
-- =====================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.validate_work_time_entry_links()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_task_cov uuid;
    v_task_company uuid;
BEGIN
    IF TG_OP = 'UPDATE'
       AND NEW.coverage_id IS NOT DISTINCT FROM OLD.coverage_id
       AND NEW.project_task_id IS NOT DISTINCT FROM OLD.project_task_id
       AND NEW.automation_id IS NOT DISTINCT FROM OLD.automation_id
       AND NEW.automation_incident_id IS NOT DISTINCT FROM OLD.automation_incident_id THEN
        RETURN NEW;  -- p. ej. anulación: no cambia vínculos
    END IF;

    IF NEW.project_task_id IS NOT NULL THEN
        SELECT t.service_coverage_id, p.company_id INTO v_task_cov, v_task_company
        FROM public.project_tasks t LEFT JOIN public.projects p ON p.id = t.project_id
        WHERE t.id = NEW.project_task_id;
        IF NEW.coverage_id IS NOT NULL AND v_task_cov IS NOT NULL AND v_task_cov <> NEW.coverage_id THEN
            RAISE EXCEPTION 'La tarea pertenece a otra cobertura';
        END IF;
    END IF;

    IF NEW.coverage_id IS NOT NULL THEN
        IF NEW.automation_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM public.service_coverage_items
            WHERE coverage_id = NEW.coverage_id AND automation_id = NEW.automation_id) THEN
            RAISE EXCEPTION 'La automatización no está cubierta por esta cobertura';
        END IF;
        IF NEW.automation_incident_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM public.automation_incidents i
            JOIN public.service_coverage_items it ON it.automation_id = i.automation_id AND it.coverage_id = NEW.coverage_id
            WHERE i.id = NEW.automation_incident_id) THEN
            RAISE EXCEPTION 'La incidencia no es de una automatización cubierta por esta cobertura';
        END IF;
    ELSE
        IF NEW.automation_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM public.automations WHERE id = NEW.automation_id AND company_id = v_task_company) THEN
            RAISE EXCEPTION 'La automatización no pertenece al cliente del proyecto de la tarea';
        END IF;
        IF NEW.automation_incident_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM public.automation_incidents WHERE id = NEW.automation_incident_id AND company_id = v_task_company) THEN
            RAISE EXCEPTION 'La incidencia no pertenece al cliente del proyecto de la tarea';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.validate_work_time_entry_links() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS work_time_entries_validate_links ON public.work_time_entries;
CREATE TRIGGER work_time_entries_validate_links
    BEFORE INSERT OR UPDATE ON public.work_time_entries
    FOR EACH ROW EXECUTE FUNCTION public.validate_work_time_entry_links();

-- Comprobación de los registros ya existentes.
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM public.work_time_entries w
        WHERE w.coverage_id IS NOT NULL AND w.automation_incident_id IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM public.automation_incidents i
                          JOIN public.service_coverage_items it ON it.automation_id = i.automation_id AND it.coverage_id = w.coverage_id
                          WHERE i.id = w.automation_incident_id)) THEN
        RAISE EXCEPTION 'Hay registros de tiempo con incidencias ajenas a su cobertura: revisar antes de aplicar';
    END IF;
END;
$$;

COMMIT;
