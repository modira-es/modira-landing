-- =============================================================================
-- 241 · Modalidad de hosting en el presupuesto (Fase 4.3, propuesta
-- docs/propuestas/hosting-en-presupuesto.md, aprobada el 2026-12-05).
--
--  - quotations.hosting_tier / hosting_monthly_price. Solo se fijan con
--    set_quotation_hosting_tier (quotations.create/update o Dirección) mientras el
--    presupuesto no está aceptado; cambiarla invalida el PDF (hay que regenerarlo).
--  - La versión oficial que se publica guarda la modalidad en su content_snapshot,
--    así el PDF firmado la muestra («Servicio recurrente») y queda como consentimiento.
--  - Al aceptar el presupuesto, la modalidad pasa al proyecto (origen 'quotation'), sin
--    contar para el límite de 2 cambios al día.
--  - project_hosting_tier_changes gana source y los vínculos al presupuesto.
--  - set_project_hosting_tier: la primera vez también con quotations.create.
--
-- Solo añade: columnas nuevas nulas; ningún presupuesto ni proyecto existente cambia.
-- Reversión: docs/propuestas/reversion-241-243.md
-- =============================================================================
BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Precio de catálogo de cada modalidad (IVA incluido). Único punto en la 241;
--    la 242 lo redefine para leerlo de maintenance_plans (plan_kind = 'hosting').
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.hosting_tier_catalog_price(p_tier text)
RETURNS numeric
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT CASE p_tier WHEN 'basic' THEN 24.90 WHEN 'professional' THEN 34.90 WHEN 'advanced' THEN 49.90
                       WHEN 'none' THEN 0 ELSE NULL END::numeric;
$$;

CREATE OR REPLACE FUNCTION public.hosting_tier_rank(p_tier text)
RETURNS integer
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT CASE p_tier WHEN 'basic' THEN 1 WHEN 'professional' THEN 2 WHEN 'advanced' THEN 3 ELSE 0 END;
$$;

-- -----------------------------------------------------------------------------
-- 2. Columnas del presupuesto
-- -----------------------------------------------------------------------------
ALTER TABLE public.quotations
    ADD COLUMN IF NOT EXISTS hosting_tier text,
    ADD COLUMN IF NOT EXISTS hosting_monthly_price numeric(10,2),
    ADD COLUMN IF NOT EXISTS hosting_tier_set_at timestamptz,
    ADD COLUMN IF NOT EXISTS hosting_tier_set_by uuid REFERENCES public.workers(id) ON DELETE SET NULL;
ALTER TABLE public.quotations DROP CONSTRAINT IF EXISTS quotations_hosting_tier_check;
ALTER TABLE public.quotations ADD CONSTRAINT quotations_hosting_tier_check
    CHECK (hosting_tier IS NULL OR hosting_tier IN ('none', 'basic', 'professional', 'advanced', 'not_applicable'));
ALTER TABLE public.quotations DROP CONSTRAINT IF EXISTS quotations_hosting_price_check;
ALTER TABLE public.quotations ADD CONSTRAINT quotations_hosting_price_check
    CHECK (hosting_monthly_price IS NULL OR hosting_monthly_price >= 0);
COMMENT ON COLUMN public.quotations.hosting_tier IS
    'Modalidad de hosting que el cliente acepta con el presupuesto (241). not_applicable = presupuesto que no toca el hosting. Solo set_quotation_hosting_tier.';
COMMENT ON COLUMN public.quotations.hosting_monthly_price IS
    'Cuota mensual de catálogo (IVA incluido) en el momento de fijar la modalidad; no se suma a precio_total.';

-- Guardia: las columnas de hosting solo cambian por la RPC y nunca tras la aceptación.
CREATE OR REPLACE FUNCTION public.guard_quotation_hosting_columns()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NEW.hosting_tier IS NOT DISTINCT FROM OLD.hosting_tier
       AND NEW.hosting_monthly_price IS NOT DISTINCT FROM OLD.hosting_monthly_price THEN
        RETURN NEW;
    END IF;
    IF COALESCE(current_setting('modira.quotation_hosting', true), '') <> 'on' THEN
        RAISE EXCEPTION 'La modalidad de hosting del presupuesto se cambia con set_quotation_hosting_tier' USING ERRCODE = '42501';
    END IF;
    IF OLD.estado = 'Aceptado' OR EXISTS (SELECT 1 FROM public.quotation_acceptances a WHERE a.quotation_id = OLD.id) THEN
        RAISE EXCEPTION 'El presupuesto ya está aceptado: su modalidad de hosting no se puede cambiar';
    END IF;
    -- El PDF vigente ya no refleja el presupuesto: hay que regenerarlo (mismo criterio
    -- que invalidate_quotation_document_on_content_change).
    NEW.document_path := NULL;
    NEW.document_sha256 := NULL;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS quotations_guard_hosting_columns ON public.quotations;
CREATE TRIGGER quotations_guard_hosting_columns
    BEFORE UPDATE OF hosting_tier, hosting_monthly_price ON public.quotations
    FOR EACH ROW EXECUTE FUNCTION public.guard_quotation_hosting_columns();

CREATE OR REPLACE FUNCTION public.guard_quotation_hosting_insert()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    -- Un presupuesto nace sin modalidad: se fija después con la RPC.
    IF (NEW.hosting_tier IS NOT NULL OR NEW.hosting_monthly_price IS NOT NULL)
       AND COALESCE(current_setting('modira.quotation_hosting', true), '') <> 'on' THEN
        NEW.hosting_tier := NULL;
        NEW.hosting_monthly_price := NULL;
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS quotations_guard_hosting_insert ON public.quotations;
CREATE TRIGGER quotations_guard_hosting_insert
    BEFORE INSERT ON public.quotations
    FOR EACH ROW EXECUTE FUNCTION public.guard_quotation_hosting_insert();

-- -----------------------------------------------------------------------------
-- 3. RPC: fijar la modalidad en el presupuesto
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_quotation_hosting_tier(p_quotation_id uuid, p_tier text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_q public.quotations;
    v_tier text := NULLIF(btrim(COALESCE(p_tier, '')), '');
    v_price numeric;
    v_project_tier text;
BEGIN
    IF NOT (public.current_worker_is_direction()
            OR public.current_worker_has_any_permission(ARRAY['quotations.create', 'quotations.update'])) THEN
        RAISE EXCEPTION 'No tienes permiso para preparar presupuestos' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('quotations:hosting_tier:' || auth.uid()::text, 60, 3600);
    IF v_tier IS NOT NULL AND v_tier NOT IN ('none', 'basic', 'professional', 'advanced', 'not_applicable') THEN
        RAISE EXCEPTION 'Modalidad de hosting no válida';
    END IF;
    SELECT * INTO v_q FROM public.quotations WHERE id = p_quotation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Presupuesto no encontrado'; END IF;
    IF v_q.estado = 'Aceptado' OR EXISTS (SELECT 1 FROM public.quotation_acceptances a WHERE a.quotation_id = v_q.id) THEN
        RAISE EXCEPTION 'El presupuesto ya está aceptado: su modalidad de hosting no se puede cambiar';
    END IF;
    IF v_q.hosting_tier IS NOT DISTINCT FROM v_tier THEN
        RETURN jsonb_build_object('quotation_id', v_q.id, 'hosting_tier', v_tier, 'hosting_monthly_price', v_q.hosting_monthly_price,
                                  'changed', false);
    END IF;
    v_price := CASE WHEN v_tier IN ('basic', 'professional', 'advanced', 'none') THEN public.hosting_tier_catalog_price(v_tier) END;
    PERFORM set_config('modira.quotation_hosting', 'on', true);
    UPDATE public.quotations
       SET hosting_tier = v_tier, hosting_monthly_price = v_price,
           hosting_tier_set_at = now(), hosting_tier_set_by = public.current_worker_id()
     WHERE id = v_q.id;
    PERFORM set_config('modira.quotation_hosting', '', true);
    SELECT hosting_tier INTO v_project_tier FROM public.projects WHERE id = v_q.project_id;
    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
    VALUES (auth.uid(), v_q.company_id, 'quotation.hosting_tier_set', 'quotation', v_q.id,
            'Modalidad de hosting del presupuesto', jsonb_build_object('from', v_q.hosting_tier, 'to', v_tier, 'price', v_price));
    RETURN jsonb_build_object(
        'quotation_id', v_q.id, 'hosting_tier', v_tier, 'hosting_monthly_price', v_price, 'changed', true,
        'document_invalidated', v_q.document_path IS NOT NULL,
        'project_hosting_tier', v_project_tier,
        'differs_from_project', v_project_tier IS NOT NULL AND v_tier IN ('none', 'basic', 'professional', 'advanced')
                                AND v_project_tier <> v_tier);
END;
$$;
REVOKE ALL ON FUNCTION public.set_quotation_hosting_tier(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_quotation_hosting_tier(uuid, text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. La versión oficial publicada guarda la modalidad (la usa el PDF del presupuesto)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.snapshot_quotation_hosting_on_version()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_q public.quotations;
BEGIN
    SELECT * INTO v_q FROM public.quotations WHERE id = NEW.quotation_id;
    IF FOUND AND v_q.hosting_tier IS NOT NULL THEN
        NEW.content_snapshot := COALESCE(NEW.content_snapshot, '{}'::jsonb)
            || jsonb_build_object('hosting_tier', v_q.hosting_tier, 'hosting_monthly_price', v_q.hosting_monthly_price);
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS quotation_official_versions_hosting_snapshot ON public.quotation_official_versions;
CREATE TRIGGER quotation_official_versions_hosting_snapshot
    BEFORE INSERT ON public.quotation_official_versions
    FOR EACH ROW EXECUTE FUNCTION public.snapshot_quotation_hosting_on_version();

-- -----------------------------------------------------------------------------
-- 5. Historial de cambios de modalidad: origen y vínculo con el presupuesto
-- -----------------------------------------------------------------------------
ALTER TABLE public.project_hosting_tier_changes
    ADD COLUMN IF NOT EXISTS source text NOT NULL DEFAULT 'worker',
    ADD COLUMN IF NOT EXISTS quotation_id uuid REFERENCES public.quotations(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS quotation_acceptance_id uuid REFERENCES public.quotation_acceptances(id) ON DELETE SET NULL;
ALTER TABLE public.project_hosting_tier_changes DROP CONSTRAINT IF EXISTS project_hosting_tier_changes_source_check;
ALTER TABLE public.project_hosting_tier_changes ADD CONSTRAINT project_hosting_tier_changes_source_check
    CHECK (source IN ('worker', 'direction', 'quotation'));
CREATE UNIQUE INDEX IF NOT EXISTS project_hosting_tier_changes_acceptance_uidx
    ON public.project_hosting_tier_changes (quotation_acceptance_id) WHERE quotation_acceptance_id IS NOT NULL;

-- set_project_hosting_tier (236) con dos cambios: la primera vez también lo permite
-- quotations.create, y el límite diario solo cuenta cambios de trabajadores/Dirección.
CREATE OR REPLACE FUNCTION public.set_project_hosting_tier(p_project_id uuid, p_tier text, p_reason text DEFAULT NULL::text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_project public.projects;
    v_reason text := NULLIF(btrim(COALESCE(p_reason, '')), '');
    v_today date := public.madrid_today();
    v_changes_today integer;
    v_change public.project_hosting_tier_changes;
BEGIN
    IF NOT public.current_worker_has_any_permission(ARRAY['projects.update', 'quotations.create']) THEN
        RAISE EXCEPTION 'No tienes permiso para fijar la modalidad de hosting' USING ERRCODE = '42501';
    END IF;
    PERFORM public.enforce_security_rate_limit('projects:hosting_tier:' || auth.uid()::text, 60, 3600);
    IF p_tier IS NULL OR p_tier NOT IN ('none', 'basic', 'professional', 'advanced') THEN
        RAISE EXCEPTION 'Modalidad de hosting no válida';
    END IF;
    IF v_reason IS NOT NULL AND char_length(v_reason) > 2000 THEN RAISE EXCEPTION 'El motivo no puede superar 2000 caracteres'; END IF;
    SELECT * INTO v_project FROM public.projects WHERE id = p_project_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Proyecto no encontrado'; END IF;
    IF v_project.estado = 'Completado' THEN RAISE EXCEPTION 'El proyecto está completado'; END IF;
    IF v_project.hosting_tier IS NOT NULL THEN
        IF NOT public.current_worker_is_direction() THEN
            RAISE EXCEPTION 'La modalidad de hosting ya está fijada. Solo Dirección puede cambiarla.' USING ERRCODE = '42501';
        END IF;
        IF v_project.hosting_tier = p_tier THEN
            RAISE EXCEPTION 'El proyecto ya tiene esa modalidad';
        END IF;
        IF v_reason IS NULL OR char_length(v_reason) < 10 THEN
            RAISE EXCEPTION 'Explica el motivo del cambio de modalidad (mínimo 10 caracteres)';
        END IF;
        SELECT count(*) INTO v_changes_today FROM public.project_hosting_tier_changes
        WHERE project_id = p_project_id AND from_tier IS NOT NULL AND changed_on_madrid = v_today AND source <> 'quotation';
        IF v_changes_today >= 2 THEN
            RAISE EXCEPTION 'Este proyecto ya ha cambiado de modalidad 2 veces hoy. Podrás cambiarla de nuevo mañana.';
        END IF;
    END IF;
    INSERT INTO public.project_hosting_tier_changes (project_id, from_tier, to_tier, reason, changed_by, project_status_at_change, source)
    VALUES (p_project_id, v_project.hosting_tier, p_tier, v_reason, public.current_worker_id(), v_project.estado,
            CASE WHEN v_project.hosting_tier IS NULL THEN 'worker' ELSE 'direction' END)
    RETURNING * INTO v_change;
    PERFORM public.project_set_transition('hosting_tier', v_reason);
    UPDATE public.projects SET hosting_tier = p_tier, hosting_tier_set_at = now(), hosting_tier_set_by = public.current_worker_id()
    WHERE id = p_project_id RETURNING * INTO v_project;
    PERFORM public.project_set_transition(NULL);
    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
    VALUES (auth.uid(), v_project.company_id, 'project.hosting_tier_changed', 'project', p_project_id,
            CASE WHEN v_change.from_tier IS NULL THEN 'Modalidad de hosting fijada' ELSE 'Modalidad de hosting cambiada' END,
            jsonb_build_object('from', v_change.from_tier, 'to', p_tier, 'reason', v_reason, 'change_id', v_change.id,
                               'project_status', v_change.project_status_at_change));
    RETURN jsonb_build_object(
        'project_id', p_project_id, 'hosting_tier', p_tier, 'change_id', v_change.id,
        'pending_billing', v_project.estado = 'En servicio' AND v_change.from_tier IS NOT NULL,
        'changes_left_today', CASE WHEN v_change.from_tier IS NULL THEN 2
                                   ELSE 2 - (SELECT count(*) FROM public.project_hosting_tier_changes
                                             WHERE project_id = p_project_id AND from_tier IS NOT NULL
                                               AND changed_on_madrid = v_today AND source <> 'quotation') END);
END;
$function$;
REVOKE ALL ON FUNCTION public.set_project_hosting_tier(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_project_hosting_tier(uuid, text, text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 6. Al aceptar el presupuesto, su modalidad pasa al proyecto
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.apply_quotation_hosting_on_acceptance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_q public.quotations;
    v_tier text;
    v_project public.projects;
    v_reason text;
BEGIN
    SELECT * INTO v_q FROM public.quotations WHERE id = NEW.quotation_id;
    IF NOT FOUND OR v_q.project_id IS NULL THEN RETURN NEW; END IF;
    -- Manda lo que el cliente firmó: la versión oficial vigente; si no hay, el presupuesto.
    SELECT v.content_snapshot ->> 'hosting_tier' INTO v_tier
    FROM public.quotation_official_versions v
    WHERE v.quotation_id = v_q.id AND v.is_current
    ORDER BY v.published_at DESC NULLS LAST LIMIT 1;
    v_tier := COALESCE(v_tier, v_q.hosting_tier);
    IF v_tier IS NULL OR v_tier NOT IN ('none', 'basic', 'professional', 'advanced') THEN RETURN NEW; END IF;

    SELECT * INTO v_project FROM public.projects WHERE id = v_q.project_id FOR UPDATE;
    IF NOT FOUND OR v_project.estado = 'Completado' OR v_project.hosting_tier IS NOT DISTINCT FROM v_tier THEN
        RETURN NEW;
    END IF;
    v_reason := 'Presupuesto ' || COALESCE(v_q.numero_presupuesto, v_q.id::text) || ' aceptado por el cliente';
    INSERT INTO public.project_hosting_tier_changes (project_id, from_tier, to_tier, reason, changed_by,
                                                     project_status_at_change, source, quotation_id, quotation_acceptance_id)
    VALUES (v_project.id, v_project.hosting_tier, v_tier, v_reason, NULL, v_project.estado, 'quotation', v_q.id, NEW.id);
    PERFORM public.project_set_transition('hosting_tier', v_reason);
    UPDATE public.projects SET hosting_tier = v_tier, hosting_tier_set_at = now(), hosting_tier_set_by = NULL
    WHERE id = v_project.id;
    PERFORM public.project_set_transition(NULL);
    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
    VALUES (NEW.user_id, v_project.company_id, 'project.hosting_tier_changed', 'project', v_project.id,
            'Modalidad de hosting fijada al aceptar el presupuesto',
            jsonb_build_object('from', v_project.hosting_tier, 'to', v_tier, 'quotation_id', v_q.id,
                               'quotation_acceptance_id', NEW.id, 'project_status', v_project.estado));
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS quotation_acceptances_apply_hosting ON public.quotation_acceptances;
CREATE TRIGGER quotation_acceptances_apply_hosting
    AFTER INSERT ON public.quotation_acceptances
    FOR EACH ROW EXECUTE FUNCTION public.apply_quotation_hosting_on_acceptance();

REVOKE ALL ON FUNCTION public.guard_quotation_hosting_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_quotation_hosting_insert() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.snapshot_quotation_hosting_on_version() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.apply_quotation_hosting_on_acceptance() FROM PUBLIC, anon, authenticated;

COMMIT;
