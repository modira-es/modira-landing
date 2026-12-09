-- =============================================================================
-- 254 · Aviso a Dirección cuando un proyecto cubierto por Modira Care necesita una
--       modalidad de hosting superior a la que incluye su plan (verificación final).
-- =============================================================================
-- Decisión vigente (condiciones generales de Care §8): «Si la modalidad de hosting de
-- un proyecto cubierto es superior a la incluida en el plan, MODIRA no cobra
-- suplemento sin acuerdo previo: le propondrá al cliente el plan adecuado».
-- Hasta ahora el caso solo aparecía como alerta pasiva en el panel de hosting de
-- Dirección (get_hosting_overview, código above_plan). Esta migración no cambia nada
-- de lo que se cobra: añade un aviso activo a Dirección (una notificación por
-- proyecto, modalidad y plan; no se repite mientras la situación no cambie) cuando:
--   - un proyecto cubierto entra en servicio o cambia de modalidad;
--   - el contrato de Care cambia de estado o de plan (p. ej. baja de Growth a
--     Essential al aplicarse un cambio de plan);
--   - cambia la lista de proyectos que cubre el contrato.
-- Además el cambio de plan de un Care activo ya encola una resincronización del
-- hosting (antes solo el cambio de estado), para que la cuota de la empresa se
-- recalcule si hiciera falta.
-- Reversión: restaurar las dos funciones de la 242 y el trigger sin plan_id, y
-- borrar notify_hosting_above_care_plan (guion en la documentación interna).
-- =============================================================================

CREATE OR REPLACE FUNCTION public.notify_hosting_above_care_plan(p_company_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_need jsonb;
    v_project jsonb;
    v_company text;
    v_count integer := 0;
    v_meta jsonb;
BEGIN
    IF p_company_id IS NULL THEN RETURN 0; END IF;
    v_need := public.company_hosting_requirement(p_company_id);
    SELECT COALESCE(NULLIF(c.company_name, ''), c.legal_name, 'Empresa') INTO v_company
    FROM public.companies c WHERE c.id = p_company_id;

    FOR v_project IN
        SELECT e FROM jsonb_array_elements(COALESCE(v_need -> 'projects', '[]'::jsonb)) e
        WHERE (e ->> 'above_plan')::boolean
    LOOP
        v_meta := jsonb_build_object(
            'kind', 'hosting_above_care_plan',
            'company_id', p_company_id,
            'project_id', v_project ->> 'project_id',
            'tier', v_project ->> 'tier',
            'included_tier', v_project ->> 'included_tier',
            'maintenance_contract_id', v_project ->> 'maintenance_contract_id');
        -- Una sola vez por proyecto, modalidad, modalidad incluida y contrato.
        IF EXISTS (
            SELECT 1 FROM public.notifications n
            WHERE n.tipo = 'system'
              AND n.metadata ->> 'kind' = 'hosting_above_care_plan'
              AND n.metadata ->> 'project_id' = v_meta ->> 'project_id'
              AND n.metadata ->> 'tier' = v_meta ->> 'tier'
              AND n.metadata ->> 'included_tier' IS NOT DISTINCT FROM v_meta ->> 'included_tier'
              AND n.metadata ->> 'maintenance_contract_id' IS NOT DISTINCT FROM v_meta ->> 'maintenance_contract_id'
        ) THEN
            CONTINUE;
        END IF;
        v_count := v_count + public.notify_direction_workers('system',
            'Hosting por encima del plan de Care',
            format('%s · %s: el proyecto necesita Hosting %s y su plan %s incluye hasta %s. No se cobra suplemento sin acuerdo previo: propón al cliente el plan adecuado.',
                v_company, COALESCE(v_project ->> 'nombre', 'Proyecto'),
                public.hosting_tier_label(v_project ->> 'tier'),
                COALESCE(v_project ->> 'maintenance_plan', 'de Modira Care'),
                public.hosting_tier_label(v_project ->> 'included_tier')),
            v_meta);
    END LOOP;
    RETURN v_count;
END;
$$;
REVOKE ALL ON FUNCTION public.notify_hosting_above_care_plan(uuid) FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.notify_hosting_above_care_plan(uuid) IS
    'Avisa a Dirección (una vez) de cada proyecto cubierto por Care cuya modalidad de hosting supera la incluida en el plan (254). No cobra nada.';

-- Proyecto: además de la resincronización de 242, el aviso.
CREATE OR REPLACE FUNCTION public.enqueue_hosting_on_project_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF (OLD.estado = 'En servicio' OR NEW.estado = 'En servicio')
       AND (NEW.estado IS DISTINCT FROM OLD.estado OR NEW.hosting_tier IS DISTINCT FROM OLD.hosting_tier) THEN
        PERFORM public.enqueue_hosting_resync(NEW.company_id,
            CASE WHEN NEW.estado IS DISTINCT FROM OLD.estado THEN 'Proyecto ' || COALESCE(OLD.estado, '—') || ' → ' || NEW.estado
                 ELSE 'Cambio de modalidad de un proyecto en servicio' END);
        PERFORM public.notify_hosting_above_care_plan(NEW.company_id);
    END IF;
    RETURN NULL;
END;
$$;

-- Mantenimiento: también el cambio de plan de un contrato de Care, y el aviso.
CREATE OR REPLACE FUNCTION public.enqueue_hosting_on_maintenance_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_company uuid;
BEGIN
    IF TG_TABLE_NAME = 'maintenance_contracts' THEN
        IF NEW.contract_kind <> 'maintenance' THEN RETURN NULL; END IF;
        IF TG_OP = 'UPDATE' AND NEW.estado IS NOT DISTINCT FROM OLD.estado
           AND NEW.plan_id IS NOT DISTINCT FROM OLD.plan_id THEN
            RETURN NULL;
        END IF;
        v_company := NEW.company_id;
    ELSE
        SELECT mc.company_id INTO v_company FROM public.maintenance_contracts mc
        WHERE mc.id = COALESCE(NEW.maintenance_contract_id, OLD.maintenance_contract_id) AND mc.contract_kind = 'maintenance';
    END IF;
    PERFORM public.enqueue_hosting_resync(v_company, 'Cambio en el mantenimiento de la empresa');
    PERFORM public.notify_hosting_above_care_plan(v_company);
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS maintenance_contracts_enqueue_hosting ON public.maintenance_contracts;
CREATE TRIGGER maintenance_contracts_enqueue_hosting
    AFTER INSERT OR UPDATE OF estado, plan_id ON public.maintenance_contracts
    FOR EACH ROW EXECUTE FUNCTION public.enqueue_hosting_on_maintenance_change();
