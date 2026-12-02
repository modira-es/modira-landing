-- ============================================================
-- 193 — Ajuste del trigger de visibilidad de tareas (migración 191)
--
-- B-1 (tercera revisión): al borrar un hito, la FK
-- project_tasks.milestone_id ON DELETE SET NULL actualiza las tareas
-- del hito. Si alguna era una tarea privada que el actor no puede ver,
-- el trigger enforce_project_task_visibility abortaba el borrado del
-- hito y el mensaje revelaba que existía una tarea oculta.
-- La acción referencial no es una modificación hecha por el usuario
-- sobre la tarea: se admite cuando se ejecuta desde otro trigger
-- (pg_trigger_depth() > 1) y el único cambio es milestone_id -> NULL.
-- Cualquier otra modificación sigue exigiendo poder ver la tarea.
-- ============================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.enforce_project_task_visibility()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_task_id UUID;
BEGIN
    -- service_role / procesos internos.
    IF auth.uid() IS NULL THEN
        RETURN COALESCE(NEW, OLD);
    END IF;

    IF TG_TABLE_NAME = 'project_tasks' THEN
        IF TG_OP = 'INSERT' THEN
            RETURN NEW;
        END IF;

        -- Acción referencial ON DELETE SET NULL del hito.
        IF TG_OP = 'UPDATE'
           AND pg_trigger_depth() > 1
           AND OLD.milestone_id IS NOT NULL
           AND NEW.milestone_id IS NULL
           AND (to_jsonb(NEW) - 'milestone_id' - 'updated_at')
               = (to_jsonb(OLD) - 'milestone_id' - 'updated_at')
        THEN
            RETURN NEW;
        END IF;

        v_task_id := OLD.id;
    ELSE
        v_task_id := NEW.task_id;
    END IF;

    IF NOT public.current_worker_can_view_project_task(v_task_id) THEN
        RAISE EXCEPTION 'Tarea no encontrada o no tienes acceso a ella'
            USING ERRCODE = '42501';
    END IF;

    RETURN COALESCE(NEW, OLD);
END;
$function$;

REVOKE ALL ON FUNCTION public.enforce_project_task_visibility() FROM PUBLIC, anon, authenticated;

COMMIT;
