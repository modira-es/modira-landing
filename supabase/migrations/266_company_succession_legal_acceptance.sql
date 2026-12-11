-- =============================================================================
-- 266 · La empresa nueva acepta de nuevo las condiciones tras un cambio de empresa.
--
-- Cuando una empresa sustituye a otra (262/262b: cambio de razón social o NIF
-- aprobado por Dirección), las aceptaciones legales siguen a nombre de la
-- antigua. Ahora la empresa nueva tiene que aceptar, con el mismo mecanismo de
-- aceptación con huella (legal_acceptances + guard_legal_acceptance_document),
-- los documentos que tenga en vigor:
--   * el Acuerdo de encargo del tratamiento (data_processing_agreement), si
--     tiene algún servicio o proyecto;
--   * las Condiciones generales de contratación de proyectos y hosting
--     (contract_terms), si tiene proyectos o un contrato de hosting vigente;
--   * las condiciones generales y particulares de Modira Care
--     (maintenance_contract_terms, maintenance_specific_conditions), si tiene un
--     Care activo o pausado.
-- El portal lo pide en la siguiente entrada. Hasta entonces los servicios siguen
-- igual (no cambia profiles.status ni ningún contrato). Cuenta cualquier
-- aceptación de ese documento a nombre de la empresa nueva posterior al cambio
-- (por ejemplo, al aceptar un presupuesto nuevo).
-- Reversión: docs/qa/arreglos-funcionales/reversion-266.sql (fuera del repo).
-- =============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.company_succession_legal_requirements(p_company_id uuid)
RETURNS TABLE (document_type text, satisfied boolean, accepted_at timestamptz)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_since timestamptz;
    v_care boolean;
    v_projects boolean;
BEGIN
    SELECT max(c.superseded_at) INTO v_since FROM public.companies c WHERE c.superseded_by = p_company_id;
    IF v_since IS NULL OR p_company_id IS NULL THEN
        RETURN;
    END IF;
    v_care := EXISTS (SELECT 1 FROM public.maintenance_contracts mc
                      WHERE mc.company_id = p_company_id AND mc.contract_kind = 'maintenance'
                        AND mc.estado IN ('activo', 'pausado'));
    v_projects := EXISTS (SELECT 1 FROM public.projects p WHERE p.company_id = p_company_id)
               OR EXISTS (SELECT 1 FROM public.maintenance_contracts mc
                          WHERE mc.company_id = p_company_id AND mc.contract_kind = 'hosting'
                            AND mc.estado IN ('activo', 'pausado'));
    RETURN QUERY
    WITH req(t, ord) AS (
        SELECT 'data_processing_agreement', 1 WHERE v_care OR v_projects
        UNION ALL SELECT 'contract_terms', 2 WHERE v_projects
        UNION ALL SELECT 'maintenance_contract_terms', 3 WHERE v_care
        UNION ALL SELECT 'maintenance_specific_conditions', 4 WHERE v_care
    )
    SELECT req.t,
           acc.accepted_at IS NOT NULL,
           acc.accepted_at
    FROM req
    LEFT JOIN LATERAL (
        SELECT max(la.accepted_at) AS accepted_at
        FROM public.legal_acceptances la
        JOIN public.legal_documents ld ON ld.id = la.document_id
        WHERE la.company_id = p_company_id AND ld.document_type = req.t
          AND la.action_type = 'accepted' AND la.accepted_at >= v_since
    ) acc ON true
    ORDER BY req.ord;
END;
$$;
REVOKE ALL ON FUNCTION public.company_succession_legal_requirements(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.company_succession_legal_requirements(uuid) TO service_role;

-- Estado para el portal (su empresa) y el CRM (companies.read).
CREATE OR REPLACE FUNCTION public.get_company_succession_legal_status(p_company_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_company uuid := COALESCE(p_company_id, public.current_user_company_id());
    v_pred record;
    v_docs jsonb;
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Usuario no autenticado' USING ERRCODE = '42501'; END IF;
    IF NOT (
         (public.current_user_is_active() AND NOT public.current_user_is_worker_account()
          AND v_company = public.current_user_company_id())
         OR public.current_worker_is_direction()
         OR public.current_worker_has_any_permission(ARRAY['companies.read', 'clients.read'])
       ) THEN
        RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
    END IF;
    SELECT c.id, COALESCE(NULLIF(c.legal_name, ''), c.company_name) AS name, c.superseded_at
      INTO v_pred
    FROM public.companies c WHERE c.superseded_by = v_company
    ORDER BY c.superseded_at DESC LIMIT 1;
    IF v_pred.id IS NULL THEN
        RETURN jsonb_build_object('company_id', v_company, 'pending', false, 'documents', '[]'::jsonb);
    END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'document_type', r.document_type, 'satisfied', r.satisfied, 'accepted_at', r.accepted_at,
               'title', ld.title, 'version', ld.version, 'content_hash', ld.content_hash)), '[]'::jsonb)
      INTO v_docs
    FROM public.company_succession_legal_requirements(v_company) r
    LEFT JOIN public.legal_documents ld ON ld.document_type = r.document_type AND ld.is_current;
    RETURN jsonb_build_object(
        'company_id', v_company,
        'predecessor_company_id', v_pred.id,
        'predecessor_name', v_pred.name,
        'superseded_at', v_pred.superseded_at,
        'pending', EXISTS (SELECT 1 FROM jsonb_array_elements(v_docs) d WHERE (d ->> 'satisfied')::boolean IS NOT TRUE),
        'documents', v_docs);
END;
$$;
REVOKE ALL ON FUNCTION public.get_company_succession_legal_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_company_succession_legal_status(uuid) TO authenticated;

-- Aceptación desde el portal, con la huella de cada texto leído.
CREATE OR REPLACE FUNCTION public.accept_company_succession_legal(p_expected_hashes jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions, pg_temp
AS $$
DECLARE
    v_user uuid := auth.uid();
    v_company public.companies%ROWTYPE;
    v_pred uuid;
    v_request uuid;
    v_now timestamptz;
    v_ip text;
    v_ua text;
    v_req record;
    v_doc public.legal_documents;
    v_result jsonb := '[]'::jsonb;
BEGIN
    IF v_user IS NULL THEN RAISE EXCEPTION 'Usuario no autenticado' USING ERRCODE = '42501'; END IF;
    IF NOT public.current_user_is_active() OR public.current_user_is_worker_account() THEN
        RAISE EXCEPTION 'La cuenta no está activa' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_company FROM public.companies WHERE id = public.current_user_company_id();
    IF NOT FOUND THEN RAISE EXCEPTION 'La cuenta no está asociada a una empresa' USING ERRCODE = '42501'; END IF;
    SELECT c.id, c.superseded_request_id INTO v_pred, v_request
    FROM public.companies c WHERE c.superseded_by = v_company.id ORDER BY c.superseded_at DESC LIMIT 1;
    IF v_pred IS NULL THEN
        RAISE EXCEPTION 'Tu empresa no tiene condiciones pendientes de aceptar';
    END IF;
    PERFORM public.enforce_security_rate_limit('legal:company_succession:' || v_user::text, 20, 3600);

    PERFORM pg_advisory_xact_lock(hashtextextended('legal-document-publish:' || t, 0))
    FROM unnest(ARRAY['contract_terms', 'data_processing_agreement', 'maintenance_contract_terms', 'maintenance_specific_conditions']) t
    ORDER BY t;
    v_now := clock_timestamp();
    v_ip := left(nullif(btrim(public.observed_request_ip()), ''), 200);
    v_ua := left(nullif(btrim(public.observed_request_user_agent()), ''), 2000);

    FOR v_req IN SELECT * FROM public.company_succession_legal_requirements(v_company.id) WHERE NOT satisfied LOOP
        SELECT * INTO v_doc FROM public.legal_documents
        WHERE document_type = v_req.document_type AND is_current
          AND effective_from <= v_now AND (effective_until IS NULL OR effective_until > v_now);
        IF NOT FOUND THEN
            RAISE EXCEPTION 'No hay una versión vigente de %', v_req.document_type;
        END IF;
        IF nullif(p_expected_hashes ->> v_req.document_type, '') IS NULL THEN
            RAISE EXCEPTION 'Falta la aceptación de «%». Márcala para continuar.', v_doc.title;
        END IF;
        IF v_doc.content_hash IS DISTINCT FROM p_expected_hashes ->> v_req.document_type THEN
            RAISE EXCEPTION 'El documento «%» ha cambiado mientras lo leías. Actualiza la página y revisa la versión vigente.',
                v_doc.title;  -- Sin 40001: PostgREST reintenta ese código y la llamada no termina.
        END IF;
        INSERT INTO public.legal_acceptances (user_id, company_id, document_id, action_type, accepted_at, ip, user_agent,
                                              context, source, document_hash, metadata)
        VALUES (v_user, v_company.id, v_doc.id, 'accepted', v_now, v_ip, v_ua,
                'company_succession', 'client_portal', v_doc.content_hash,
                jsonb_build_object('predecessor_company_id', v_pred, 'company_change_request_id', v_request,
                                   'company_legal_name', COALESCE(NULLIF(v_company.legal_name, ''), v_company.company_name),
                                   'company_tax_id', v_company.cif_vat));
        v_result := v_result || jsonb_build_object('document_type', v_doc.document_type, 'version', v_doc.version,
                                                   'content_hash', v_doc.content_hash);
    END LOOP;

    IF jsonb_array_length(v_result) > 0 THEN
        PERFORM public.log_activity('company_succession_legal_accepted', 'company', v_company.id,
            'La empresa nueva acepta las condiciones en vigor tras el cambio de empresa',
            jsonb_build_object('predecessor_company_id', v_pred, 'documents', v_result));
    END IF;
    RETURN jsonb_build_object('ok', true, 'documents', v_result);
END;
$$;
REVOKE ALL ON FUNCTION public.accept_company_succession_legal(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.accept_company_succession_legal(jsonb) TO authenticated;

-- Una huella que ya no es la vigente tiene que devolver su mensaje («Actualiza la página y revisa la
-- versión vigente»), no quedarse sin respuesta: con SQLSTATE 40001 PostgREST reintenta la llamada
-- hasta agotar el tiempo («The upstream server is timing out»). Se quita ese código (queda P0001)
-- en las tres funciones de la 230 que lo usaban, sin tocar nada más de su definición.
DO $$
DECLARE
    v_name text;
    v_def text;
BEGIN
    FOREACH v_name IN ARRAY ARRAY['guard_legal_acceptance_document', 'record_company_dpa_acceptance', 'record_contract_legal_acceptance'] LOOP
        SELECT pg_get_functiondef(p.oid) INTO v_def FROM pg_proc p
        WHERE p.pronamespace = 'public'::regnamespace AND p.proname = v_name;
        IF v_def IS NULL THEN
            RAISE EXCEPTION '266: falta la función %', v_name;
        END IF;
        IF strpos(v_def, ' USING ERRCODE = ''40001''') > 0 THEN
            EXECUTE replace(v_def, ' USING ERRCODE = ''40001''', '');
        END IF;
    END LOOP;
END $$;

COMMIT;
