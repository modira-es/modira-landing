-- =============================================================================
-- 263 · La versión oficial del presupuesto dice el hosting que se cobra (D3).
--
-- El presupuesto no existe hasta que se publica su primera versión, y la modalidad
-- de hosting se fija después (set_quotation_hosting_tier), así que la foto de la
-- versión V1 se guardaba con hosting_tier vacío. Las versiones oficiales son
-- inmutables (protect_quotation_official_version_immutability) y no se reescriben.
--
-- Ahora, al fijar o cambiar la modalidad mientras la versión vigente espera la
-- respuesta del cliente, se publica una versión menor nueva (V1 -> V1.1) con el
-- presupuesto tal como queda, modalidad y cuota incluidas («Sin hosting» = 0 €).
-- La anterior queda en el historial. Una versión respondida (aceptada o
-- rechazada) no se toca, y con el presupuesto aceptado la modalidad ya no se
-- cambia aquí (241): se cambia en el proyecto con set_project_hosting_tier, que
-- deja registro en project_hosting_tier_changes.
--
-- Devuelve version_id / version_label para que el CRM genere el PDF de la versión
-- nueva (la aceptación exige el PDF de la versión vigente).
-- Reversión: docs/qa/arreglos-funcionales/reversion-263.sql (fuera del repo).
-- =============================================================================
BEGIN;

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
    v_current public.quotation_official_versions;
    v_version public.quotation_official_versions;
    v_minor integer;
    v_had_document boolean;
    v_from text;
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
    v_from := v_q.hosting_tier;
    -- Antes del UPDATE: guard_quotation_hosting_columns vacía document_path al cambiar la modalidad.
    v_had_document := v_q.document_path IS NOT NULL;
    v_price := CASE WHEN v_tier IN ('basic', 'professional', 'advanced', 'none') THEN public.hosting_tier_catalog_price(v_tier) END;
    PERFORM set_config('modira.quotation_hosting', 'on', true);
    UPDATE public.quotations
       SET hosting_tier = v_tier, hosting_monthly_price = v_price,
           hosting_tier_set_at = now(), hosting_tier_set_by = public.current_worker_id()
     WHERE id = v_q.id
    RETURNING * INTO v_q;
    PERFORM set_config('modira.quotation_hosting', '', true);

    -- 263: versión menor nueva si la vigente espera respuesta del cliente.
    SELECT v.* INTO v_current
    FROM public.quotation_official_versions v
    WHERE v.quotation_id = v_q.id AND v.is_current
    FOR UPDATE;
    IF FOUND AND v_current.client_response IS NULL AND v_q.estado = 'Pendiente' THEN
        SELECT COALESCE(max(v.version_minor), 0) + 1 INTO v_minor
        FROM public.quotation_official_versions v
        WHERE v.quotation_id = v_q.id AND v.version_major = v_current.version_major;

        UPDATE public.quotation_official_versions SET is_current = false WHERE id = v_current.id;
        -- El trigger quotation_official_versions_hosting_snapshot (241) añade la modalidad.
        INSERT INTO public.quotation_official_versions (
            quotation_id, version_major, version_minor, version_label,
            content_snapshot, is_current, published_by, published_at
        )
        VALUES (
            v_q.id, v_current.version_major, v_minor,
            'V' || v_current.version_major::text || '.' || v_minor::text,
            to_jsonb(v_q), true, auth.uid(), now()
        )
        RETURNING * INTO v_version;

        UPDATE public.quotation_workflow_state
           SET current_version_id = v_version.id, updated_at = now(), updated_by = auth.uid()
         WHERE quotation_id = v_q.id;

        INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
        VALUES (auth.uid(), v_q.company_id, 'quotation.version_published', 'quotation', v_q.id,
                'Nueva versión oficial con la modalidad de hosting',
                jsonb_build_object('version_id', v_version.id, 'version_label', v_version.version_label,
                                   'replaces', v_current.version_label, 'hosting_tier', v_tier, 'price', v_price));
    END IF;

    SELECT hosting_tier INTO v_project_tier FROM public.projects WHERE id = v_q.project_id;
    INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
    VALUES (auth.uid(), v_q.company_id, 'quotation.hosting_tier_set', 'quotation', v_q.id,
            'Modalidad de hosting del presupuesto',
            jsonb_build_object('from', v_from, 'to', v_tier, 'price', v_price, 'version_id', v_version.id));
    RETURN jsonb_build_object(
        'quotation_id', v_q.id, 'hosting_tier', v_tier, 'hosting_monthly_price', v_price, 'changed', true,
        'document_invalidated', v_had_document OR v_version.id IS NOT NULL,
        'version_id', v_version.id,
        'version_label', v_version.version_label,
        'project_hosting_tier', v_project_tier,
        'differs_from_project', v_project_tier IS NOT NULL AND v_tier IN ('none', 'basic', 'professional', 'advanced')
                                AND v_project_tier <> v_tier);
END;
$$;
REVOKE ALL ON FUNCTION public.set_quotation_hosting_tier(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_quotation_hosting_tier(uuid, text) TO authenticated;

COMMIT;
