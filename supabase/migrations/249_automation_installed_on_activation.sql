-- =============================================================================
-- 249 · Fecha de instalación de las automatizaciones al activar el servicio.
--
-- Revisión de pantallas del 2026-12-08 (propuesta 16). activate_project_service
-- (237) no rellenaba automations.installed_on, así que el cliente veía
-- «Instalada: —» en automatizaciones ya en servicio. Ahora:
--   1. al registrar la activación de un proyecto, sus automatizaciones de cliente
--      confirmadas y sin fecha toman la fecha de activación;
--   2. si una automatización se confirma para un proyecto que ya está en servicio,
--      toma la fecha de activación de ese proyecto;
--   3. se rellenan las que ya están en servicio sin fecha.
-- Nunca se pisa una fecha que ya exista (puede haberla puesto un trabajador).
--
-- Reversión:
--   DROP TRIGGER project_service_activations_set_installed_on ON public.project_service_activations;
--   DROP TRIGGER zz_automations_installed_on_from_activation ON public.automations;
--   DROP FUNCTION public.project_activation_set_installed_on();
--   DROP FUNCTION public.automation_installed_on_from_activation();
--   (las fechas rellenadas se pueden dejar: son las de activación).
-- =============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.project_activation_set_installed_on()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    UPDATE public.automations
       SET installed_on = NEW.activation_date
     WHERE project_id = NEW.project_id
       AND scope = 'client'
       AND client_assignment_confirmed_at IS NOT NULL
       AND installed_on IS NULL;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.automation_installed_on_from_activation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    IF NEW.installed_on IS NULL
       AND NEW.scope = 'client'
       AND NEW.project_id IS NOT NULL
       AND NEW.client_assignment_confirmed_at IS NOT NULL THEN
        SELECT a.activation_date INTO NEW.installed_on
          FROM public.project_service_activations a
         WHERE a.project_id = NEW.project_id
         ORDER BY a.activation_date DESC
         LIMIT 1;
    END IF;
    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.project_activation_set_installed_on() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.automation_installed_on_from_activation() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS project_service_activations_set_installed_on ON public.project_service_activations;
CREATE TRIGGER project_service_activations_set_installed_on
    AFTER INSERT ON public.project_service_activations
    FOR EACH ROW EXECUTE FUNCTION public.project_activation_set_installed_on();

-- Se llama «zz_…» para ejecutarse después de automations_guard_governed_columns, que
-- compara la fila que llega con la anterior y rechaza cambios directos de installed_on.
DROP TRIGGER IF EXISTS zz_automations_installed_on_from_activation ON public.automations;
CREATE TRIGGER zz_automations_installed_on_from_activation
    BEFORE INSERT OR UPDATE OF client_assignment_confirmed_at, project_id, scope ON public.automations
    FOR EACH ROW EXECUTE FUNCTION public.automation_installed_on_from_activation();

-- Relleno de las que ya están en servicio, sin disparar el resto de triggers.
SET LOCAL session_replication_role = replica;
UPDATE public.automations au
   SET installed_on = act.activation_date
  FROM (SELECT DISTINCT ON (project_id) project_id, activation_date
          FROM public.project_service_activations
         ORDER BY project_id, activation_date DESC) act
 WHERE au.project_id = act.project_id
   AND au.scope = 'client'
   AND au.client_assignment_confirmed_at IS NOT NULL
   AND au.installed_on IS NULL;
SET LOCAL session_replication_role = origin;

COMMIT;
