-- ============================================================================
-- 230 · Aceptaciones legales íntegras, DPA explícito y privacidad de plantilla
-- ============================================================================
--  1. Nuevo tipo worker_privacy_information (art. 13 RGPD para la plantilla):
--     lo reconoce el trabajador al activar su cuenta en lugar de la
--     información de privacidad de clientes.
--  2. publish_legal_document_version rechaza textos vacíos, demasiado cortos
--     o con marcas de prueba/plantilla (PRUEBA, «A DETERMINAR», lorem…).
--  3. Trigger universal en legal_acceptances: solo se puede aceptar la versión
--     VIGENTE de un documento válido y con su hash exacto. Ningún flujo
--     (registro, diagnóstico, presupuestos, mantenimiento, DPA) puede
--     registrar la aceptación de un texto caducado o de prueba.
--  4. DPA con aceptación explícita y trazable por empresa:
--     record_company_dpa_acceptance (service_role, la usa maintenance-stripe),
--     record_contract_legal_acceptance (presupuestos) y
--     get_company_dpa_status / company_has_current_dpa.
--  5. record_contract_legal_acceptance comprueba el hash que vio el cliente.
--  6. Un presupuesto no puede pasar a «aceptado» por una persona usuaria sin
--     haber aceptado las condiciones de contratación y el DPA vigentes.
--  7. Los miembros de una empresa pueden consultar las aceptaciones
--     contractuales (contrato, mantenimiento, DPA) de su empresa.
-- ============================================================================

-- 1. Tipo nuevo ------------------------------------------------------------------
ALTER TABLE public.legal_documents DROP CONSTRAINT IF EXISTS legal_documents_type_check;
ALTER TABLE public.legal_documents ADD CONSTRAINT legal_documents_type_check CHECK (document_type = ANY (ARRAY[
  'legal_notice','privacy_information','worker_privacy_information','cookie_policy','terms_of_use',
  'contract_terms','audit_terms','maintenance_contract_terms','maintenance_specific_conditions',
  'data_processing_agreement','ai_usage']));

-- 2. Calidad del texto -------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.legal_document_quality_issues(p_document_type text, p_content text)
RETURNS text[]
LANGUAGE sql
IMMUTABLE
SET search_path TO 'pg_catalog', 'pg_temp'
AS $$
  SELECT array_remove(ARRAY[
    CASE WHEN p_content IS NULL OR length(btrim(p_content)) = 0 THEN 'vacío' END,
    CASE WHEN length(coalesce(p_content, '')) < CASE
           WHEN p_document_type IN ('contract_terms','maintenance_contract_terms','maintenance_specific_conditions','data_processing_agreement') THEN 4000
           ELSE 1000 END
         THEN 'demasiado corto para un texto completo' END,
    CASE WHEN p_content ~* '(\[\s*prueba\s*\]|documento de prueba|texto de prueba|versi[oó]n de prueba|condiciones de prueba|lorem ipsum|placeholder|a determinar|pendiente de redactar)'
           OR p_content ~ '(\mTODO\M|\mTBD\M|XXXX|999999)'
         THEN 'contiene marcas de prueba o de plantilla' END
  ], NULL);
$$;

CREATE OR REPLACE FUNCTION public.publish_legal_document_version(
  p_document_type text, p_version text, p_title text, p_content text,
  p_effective_from timestamp with time zone DEFAULT now())
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_document_id UUID;
  v_now TIMESTAMPTZ := clock_timestamp();
  v_content_hash TEXT;
  v_issues TEXT[];
BEGIN
  IF p_document_type IS NULL OR p_document_type NOT IN (
    'legal_notice', 'privacy_information', 'worker_privacy_information', 'cookie_policy', 'terms_of_use',
    'contract_terms', 'audit_terms', 'maintenance_contract_terms',
    'maintenance_specific_conditions', 'data_processing_agreement', 'ai_usage'
  ) THEN
    RAISE EXCEPTION 'Tipo de documento no permitido: %', p_document_type;
  END IF;
  IF p_version IS NULL OR BTRIM(p_version) = '' THEN
    RAISE EXCEPTION 'La versión del documento es obligatoria';
  END IF;
  IF p_title IS NULL OR BTRIM(p_title) = '' THEN
    RAISE EXCEPTION 'El título del documento es obligatorio';
  END IF;
  v_issues := public.legal_document_quality_issues(p_document_type, p_content);
  IF cardinality(v_issues) > 0 THEN
    RAISE EXCEPTION 'No se publica el documento %: %', p_document_type, array_to_string(v_issues, '; ');
  END IF;
  IF p_effective_from IS NULL THEN
    RAISE EXCEPTION 'La fecha de entrada en vigor es obligatoria';
  END IF;
  -- Publica de inmediato: una fecha futura dejaría el tipo sin versión vigente.
  IF p_effective_from > v_now THEN
    RAISE EXCEPTION 'La publicación debe entrar en vigor ahora o en una fecha pasada.';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('legal-document-publish:' || p_document_type, 0));

  IF EXISTS (SELECT 1 FROM public.legal_documents ld
             WHERE ld.document_type = p_document_type AND ld.version = BTRIM(p_version)) THEN
    RAISE EXCEPTION 'La versión % ya existe para el documento %', p_version, p_document_type;
  END IF;

  v_content_hash := encode(extensions.digest(convert_to(p_content, 'UTF8'), 'sha256'), 'hex');

  UPDATE public.legal_documents
     SET is_current = FALSE,
         effective_until = CASE WHEN effective_until IS NULL OR effective_until > p_effective_from
                                THEN p_effective_from ELSE effective_until END
   WHERE document_type = p_document_type AND is_current = TRUE;

  INSERT INTO public.legal_documents (document_type, version, title, content, content_hash, effective_from, effective_until, is_current)
  VALUES (p_document_type, BTRIM(p_version), BTRIM(p_title), p_content, v_content_hash, p_effective_from, NULL, TRUE)
  RETURNING id INTO v_document_id;

  RETURN v_document_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.publish_legal_document_version(text, text, text, text, timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.publish_legal_document_version(text, text, text, text, timestamptz) TO service_role;

-- 3. Solo se acepta la versión vigente, válida y con su hash exacto ---------------
CREATE OR REPLACE FUNCTION public.guard_legal_acceptance_document()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE
  v_doc public.legal_documents;
  v_issues text[];
BEGIN
  SELECT * INTO v_doc FROM public.legal_documents WHERE id = NEW.document_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El documento legal aceptado no existe.';
  END IF;
  IF NEW.document_hash IS DISTINCT FROM v_doc.content_hash THEN
    RAISE EXCEPTION 'La huella del documento aceptado no coincide con el texto publicado.';
  END IF;
  -- Retirar un consentimiento puede referirse a una versión anterior.
  IF NEW.action_type = 'withdrawn' THEN
    RETURN NEW;
  END IF;
  IF NOT v_doc.is_current OR v_doc.effective_from > clock_timestamp()
     OR (v_doc.effective_until IS NOT NULL AND v_doc.effective_until <= clock_timestamp()) THEN
    RAISE EXCEPTION 'El documento % (versión %) ya no está vigente. Actualiza la página y revisa la versión actual.',
      v_doc.document_type, v_doc.version USING ERRCODE = '40001';
  END IF;
  v_issues := public.legal_document_quality_issues(v_doc.document_type, v_doc.content);
  IF cardinality(v_issues) > 0 THEN
    RAISE EXCEPTION 'No se puede aceptar el documento % (versión %): %. Modira debe publicar una versión completa.',
      v_doc.document_type, v_doc.version, array_to_string(v_issues, '; ');
  END IF;
  NEW.metadata := coalesce(NEW.metadata, '{}'::jsonb)
    || jsonb_build_object('document_type', v_doc.document_type, 'document_version', v_doc.version);
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS legal_acceptances_aa_guard_document ON public.legal_acceptances;
CREATE TRIGGER legal_acceptances_aa_guard_document
  BEFORE INSERT ON public.legal_acceptances
  FOR EACH ROW EXECUTE FUNCTION public.guard_legal_acceptance_document();

-- 4. DPA por empresa -----------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.company_current_dpa_acceptance(p_company_id uuid)
RETURNS TABLE (accepted_at timestamptz, version text, document_hash text, context text, accepted_by uuid)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
  SELECT la.accepted_at, ld.version, la.document_hash, la.context, la.user_id
  FROM public.legal_acceptances la
  JOIN public.legal_documents ld ON ld.id = la.document_id
  WHERE la.company_id = p_company_id
    AND ld.document_type = 'data_processing_agreement'
    AND ld.is_current
    AND la.action_type = 'accepted'
  ORDER BY la.accepted_at DESC
  LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.company_current_dpa_acceptance(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.company_current_dpa_acceptance(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.company_has_current_dpa(p_company_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$ SELECT EXISTS (SELECT 1 FROM public.company_current_dpa_acceptance(p_company_id)); $$;
REVOKE ALL ON FUNCTION public.company_has_current_dpa(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.company_has_current_dpa(uuid) TO service_role;

-- Estado del DPA: la propia empresa o un trabajador con acceso a empresas.
CREATE OR REPLACE FUNCTION public.get_company_dpa_status(p_company_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE
  v_company uuid := coalesce(p_company_id, public.current_user_company_id());
  v_row record;
  v_current record;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Usuario no autenticado' USING ERRCODE = '42501'; END IF;
  IF NOT (
       (public.current_user_is_active() AND NOT public.current_user_is_worker_account() AND v_company = public.current_user_company_id())
       OR public.current_worker_has_any_permission(ARRAY['companies.read','clients.read'])
     ) THEN
    RAISE EXCEPTION 'Acceso denegado' USING ERRCODE = '42501';
  END IF;
  SELECT version, content_hash INTO v_current FROM public.legal_documents
   WHERE document_type = 'data_processing_agreement' AND is_current LIMIT 1;
  SELECT * INTO v_row FROM public.company_current_dpa_acceptance(v_company);
  RETURN jsonb_build_object(
    'company_id', v_company,
    'current_version', v_current.version,
    'accepted', v_row.accepted_at IS NOT NULL,
    'accepted_at', v_row.accepted_at,
    'accepted_version', v_row.version,
    'context', v_row.context);
END;
$$;
REVOKE ALL ON FUNCTION public.get_company_dpa_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_company_dpa_status(uuid) TO authenticated;

-- Registro explícito del DPA en la contratación de mantenimiento (y otros
-- flujos de servidor). Exige el hash que se mostró al cliente.
CREATE OR REPLACE FUNCTION public.record_company_dpa_acceptance(
  p_user_id uuid, p_company_id uuid, p_context text, p_expected_hash text,
  p_reference jsonb DEFAULT '{}'::jsonb, p_ip text DEFAULT NULL, p_user_agent text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE
  v_doc public.legal_documents;
  v_id uuid;
BEGIN
  IF p_user_id IS NULL OR p_company_id IS NULL OR nullif(btrim(p_context), '') IS NULL THEN
    RAISE EXCEPTION 'Faltan datos para registrar el acuerdo de encargo';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = p_user_id AND p.company_id = p_company_id AND p.status = 'active') THEN
    RAISE EXCEPTION 'La persona usuaria no pertenece a la empresa o no está activa' USING ERRCODE = '42501';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('legal-document-publish:data_processing_agreement', 0));
  SELECT * INTO v_doc FROM public.legal_documents
   WHERE document_type = 'data_processing_agreement' AND is_current LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'No existe un acuerdo de encargo vigente'; END IF;
  IF p_expected_hash IS DISTINCT FROM v_doc.content_hash THEN
    RAISE EXCEPTION 'El acuerdo de encargo ha cambiado. Actualiza la página y revisa la versión vigente.' USING ERRCODE = '40001';
  END IF;
  INSERT INTO public.legal_acceptances (user_id, company_id, document_id, action_type, accepted_at, ip, user_agent,
                                        context, source, document_hash, metadata)
  VALUES (p_user_id, p_company_id, v_doc.id, 'accepted', clock_timestamp(),
          left(nullif(btrim(p_ip), ''), 200), left(nullif(btrim(p_user_agent), ''), 2000),
          left(p_context, 100), 'client_portal', v_doc.content_hash, coalesce(p_reference, '{}'::jsonb))
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('id', v_id, 'version', v_doc.version, 'content_hash', v_doc.content_hash);
END;
$$;
REVOKE ALL ON FUNCTION public.record_company_dpa_acceptance(uuid, uuid, text, text, jsonb, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_company_dpa_acceptance(uuid, uuid, text, text, jsonb, text, text) TO service_role;

-- 5. Presupuestos: comprobación del hash mostrado --------------------------------
DROP FUNCTION IF EXISTS public.record_contract_legal_acceptance(uuid, boolean, boolean);
CREATE OR REPLACE FUNCTION public.record_contract_legal_acceptance(
  p_quotation_id uuid, p_contract_terms_accepted boolean, p_dpa_accepted boolean,
  p_expected_hashes jsonb DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_user_id UUID := auth.uid();
  v_quotation public.quotations;
  v_owner UUID;
  v_company_id UUID;
  v_now TIMESTAMPTZ;
  v_ip TEXT;
  v_user_agent TEXT;
  v_doc RECORD;
  v_result JSONB := '[]'::jsonb;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Usuario no autenticado' USING ERRCODE = '42501';
  END IF;
  IF NOT public.current_user_is_active() OR public.current_user_is_worker_account() THEN
    RAISE EXCEPTION 'La cuenta no está activa' USING ERRCODE = '42501';
  END IF;
  IF p_contract_terms_accepted IS NOT TRUE THEN
    RAISE EXCEPTION 'Debes aceptar las condiciones generales de contratación';
  END IF;
  IF p_dpa_accepted IS NOT TRUE THEN
    RAISE EXCEPTION 'Debes aceptar expresamente el acuerdo de encargo del tratamiento de datos';
  END IF;
  IF p_expected_hashes IS NULL
     OR nullif(p_expected_hashes ->> 'contract_terms', '') IS NULL
     OR nullif(p_expected_hashes ->> 'data_processing_agreement', '') IS NULL THEN
    RAISE EXCEPTION 'Falta la versión de los documentos que has leído. Actualiza la página.';
  END IF;

  SELECT * INTO v_quotation FROM public.quotations WHERE id = p_quotation_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Presupuesto no encontrado'; END IF;

  SELECT p.user_id, p.company_id INTO v_owner, v_company_id FROM public.projects p WHERE p.id = v_quotation.project_id;
  IF v_owner IS DISTINCT FROM v_user_id THEN
    RAISE EXCEPTION 'Solo el responsable del proyecto puede aceptar este presupuesto' USING ERRCODE = '42501';
  END IF;
  IF lower(btrim(coalesce(v_quotation.estado, ''))) IN ('aceptado', 'rechazado', 'cancelado', 'anulado') THEN
    RAISE EXCEPTION 'Este presupuesto ya no admite aceptación';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('legal-document-publish:contract_terms', 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('legal-document-publish:data_processing_agreement', 0));
  v_now := clock_timestamp();
  v_ip := left(nullif(btrim(public.observed_request_ip()), ''), 200);
  v_user_agent := left(nullif(btrim(public.observed_request_user_agent()), ''), 2000);

  FOR v_doc IN
    SELECT ld.id, ld.document_type, ld.version, ld.content_hash
      FROM public.legal_documents ld
     WHERE ld.document_type IN ('contract_terms', 'data_processing_agreement')
       AND ld.is_current
       AND ld.effective_from <= v_now
       AND (ld.effective_until IS NULL OR ld.effective_until > v_now)
  LOOP
    IF v_doc.content_hash IS DISTINCT FROM p_expected_hashes ->> v_doc.document_type THEN
      RAISE EXCEPTION 'El documento % ha cambiado mientras lo leías. Actualiza la página y revisa la versión vigente.',
        v_doc.document_type USING ERRCODE = '40001';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.legal_acceptances la
       WHERE la.user_id = v_user_id AND la.document_id = v_doc.id
         AND la.context = 'quotation_acceptance'
         AND la.metadata ->> 'quotation_id' = p_quotation_id::text
    ) THEN
      INSERT INTO public.legal_acceptances (user_id, company_id, document_id, action_type, accepted_at, ip, user_agent,
                                            context, source, document_hash, metadata)
      VALUES (v_user_id, coalesce(v_company_id, v_quotation.company_id), v_doc.id, 'accepted', v_now, v_ip, v_user_agent,
              'quotation_acceptance', 'client_portal', v_doc.content_hash,
              jsonb_build_object('quotation_id', p_quotation_id, 'quotation_version', v_quotation.quotation_version,
                                 'document_type', v_doc.document_type, 'document_version', v_doc.version));
    END IF;
    v_result := v_result || jsonb_build_object('document_type', v_doc.document_type, 'version', v_doc.version,
                                               'content_hash', v_doc.content_hash);
  END LOOP;

  IF jsonb_array_length(v_result) <> 2 THEN
    RAISE EXCEPTION 'No existen condiciones de contratación o acuerdo de encargo vigentes';
  END IF;
  RETURN jsonb_build_object('ok', TRUE, 'documents', v_result);
END;
$function$;
REVOKE ALL ON FUNCTION public.record_contract_legal_acceptance(uuid, boolean, boolean, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_contract_legal_acceptance(uuid, boolean, boolean, jsonb) TO authenticated;

-- 6. Un presupuesto no se acepta sin condiciones ni DPA --------------------------------
CREATE OR REPLACE FUNCTION public.require_quotation_contract_acceptance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
BEGIN
  IF lower(btrim(coalesce(NEW.estado, ''))) = 'aceptado'
     AND lower(btrim(coalesce(OLD.estado, ''))) <> 'aceptado'
     AND auth.uid() IS NOT NULL THEN
    IF (SELECT count(DISTINCT ld.document_type)
          FROM public.legal_acceptances la
          JOIN public.legal_documents ld ON ld.id = la.document_id
         WHERE la.context = 'quotation_acceptance'
           AND la.metadata ->> 'quotation_id' = NEW.id::text
           AND la.action_type = 'accepted'
           AND ld.document_type IN ('contract_terms', 'data_processing_agreement')) < 2 THEN
      RAISE EXCEPTION 'Para aceptar el presupuesto debes aceptar antes las condiciones de contratación y el acuerdo de encargo del tratamiento.'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS quotations_aa_require_contract_acceptance ON public.quotations;
CREATE TRIGGER quotations_aa_require_contract_acceptance
  BEFORE UPDATE OF estado ON public.quotations
  FOR EACH ROW EXECUTE FUNCTION public.require_quotation_contract_acceptance();

-- 7. Aceptaciones contractuales visibles para la empresa ----------------------------
DROP POLICY IF EXISTS legal_acceptances_company_contract_select ON public.legal_acceptances;
CREATE POLICY legal_acceptances_company_contract_select ON public.legal_acceptances
  FOR SELECT TO authenticated
  USING (
    public.current_user_is_active()
    AND NOT public.current_user_is_worker_account()
    AND company_id IS NOT NULL
    AND company_id = public.current_user_company_id()
    AND context IN ('quotation_acceptance', 'maintenance_checkout', 'maintenance_checkout_dpa')
  );

-- 8. Alta de trabajadores: información de privacidad específica --------------------
DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.complete_registration_legal_requirements(boolean, boolean)'::regprocedure);
  v_new text;
BEGIN
  v_new := replace(v_def,
    'WHERE document_type = ''privacy_information''',
    'WHERE document_type = CASE WHEN EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = v_user_id) THEN ''worker_privacy_information'' ELSE ''privacy_information'' END');
  IF v_new = v_def THEN
    RAISE EXCEPTION 'No se encontró la selección de privacy_information en complete_registration_legal_requirements';
  END IF;
  EXECUTE v_new;
END
$patch$;
