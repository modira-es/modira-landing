-- ============================================================================
-- 205 · Consentimiento opcional de comunicaciones comerciales en la auditoría
--
-- Motivo: el nuevo formulario de auditoría gratuita separa
--   (1) haber leído la información de privacidad  → obligatorio (acknowledged)
--   (2) aceptar las condiciones de la auditoría   → obligatorio (accepted)
--   (3) recibir comunicaciones comerciales         → OPCIONAL, desmarcado
-- (art. 21 LSSI-CE, art. 7 RGPD). Hasta ahora (3) no existía.
--
-- Cambio 100 % aditivo:
--   * No modifica submit_audit_request(7 args): la web anterior sigue
--     funcionando igual.
--   * Añade la sobrecarga submit_audit_request(..., p_marketing_consent)
--     que reutiliza la función existente y después:
--       - marca el lead del CRM (marketing_leads, creado por el trigger
--         marketing_capture_audit_request_lead) con el estado del
--         consentimiento comercial;
--       - deja evidencia en legal_acceptances (action_type 'consented',
--         context 'commercial_communications') solo cuando se concede.
--   * Una casilla sin marcar no revoca un consentimiento concedido antes:
--     solo pasa de 'not_requested' a 'denied'. La retirada se gestiona
--     por los canales de la Política de Privacidad.
-- ============================================================================

-- Estado intermedio hasta la confirmación por email (doble opt-in).
ALTER TABLE public.marketing_leads DROP CONSTRAINT IF EXISTS marketing_leads_consent_status_check;
ALTER TABLE public.marketing_leads ADD CONSTRAINT marketing_leads_consent_status_check
    CHECK (marketing_consent_status = ANY (ARRAY['not_requested', 'pending_confirmation', 'granted', 'denied', 'withdrawn']));

CREATE OR REPLACE FUNCTION public.submit_audit_request(
    p_nombre text,
    p_email text,
    p_empresa text,
    p_empleados text,
    p_proceso text,
    p_privacy_acknowledged boolean,
    p_audit_terms_accepted boolean,
    p_marketing_consent boolean
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_request_id uuid;
    v_lead_id uuid;
    v_now timestamptz := clock_timestamp();
    v_privacy_id uuid;
    v_privacy_hash text;
    v_privacy_version text;
    v_identity_key text;
BEGIN
    -- 1. Flujo existente (validación, rate limit, inserción, aceptaciones).
    v_request_id := public.submit_audit_request(
        p_nombre,
        p_email,
        p_empresa,
        p_empleados,
        p_proceso,
        p_privacy_acknowledged,
        p_audit_terms_accepted
    );

    -- 2. Lead del CRM creado por el trigger para esta solicitud.
    SELECT s.lead_id
      INTO v_lead_id
      FROM public.marketing_lead_sources s
     WHERE s.source_type = 'audit_request'
       AND s.source_record_id = v_request_id
     LIMIT 1;

    IF v_lead_id IS NULL THEN
        RETURN v_request_id;
    END IF;

    SELECT id, content_hash, version
      INTO v_privacy_id, v_privacy_hash, v_privacy_version
      FROM public.legal_documents
     WHERE document_type = 'privacy_information'
       AND is_current = TRUE
       AND effective_from <= v_now
       AND (effective_until IS NULL OR effective_until > v_now)
     ORDER BY effective_from DESC, created_at DESC
     LIMIT 1;

    IF COALESCE(p_marketing_consent, FALSE) THEN
        -- Auditoría de seguridad 2026-12-01 (S-12): el formulario es anónimo y
        -- cualquiera puede escribir un email ajeno. Por eso NUNCA marca
        -- 'granted': deja la solicitud en 'pending_confirmation' hasta que el
        -- titular confirme por email (doble opt-in). Solo se cambia un lead
        -- sin decisión previa: 'granted', 'denied' y 'withdrawn' no los
        -- puede alterar un formulario anónimo (revisión M8).
        UPDATE public.marketing_leads
           SET marketing_consent_status = 'pending_confirmation',
               marketing_consent_source = 'audit_request_form',
               privacy_notice_version = COALESCE(v_privacy_version, privacy_notice_version),
               updated_at = now()
         WHERE id = v_lead_id
           AND COALESCE(marketing_consent_status, 'not_requested') = 'not_requested';

        -- Evidencia del consentimiento: reutiliza la identidad técnica que
        -- la función base ya calculó para esta solicitud.
        SELECT identity_key
          INTO v_identity_key
          FROM public.legal_acceptances
         WHERE context = 'audit_request'
           AND metadata->>'audit_request_id' = v_request_id::text
         LIMIT 1;

        IF v_privacy_id IS NOT NULL THEN
            INSERT INTO public.legal_acceptances (
                user_id, company_id, document_id, action_type, accepted_at,
                ip, user_agent, context, source, document_hash, identity_key, metadata
            ) VALUES (
                auth.uid(), NULL, v_privacy_id, 'consented', v_now,
                NULL, NULL, 'commercial_communications_unconfirmed', 'public_form',
                v_privacy_hash, v_identity_key,
                jsonb_build_object(
                    'audit_request_id', v_request_id,
                    'marketing_lead_id', v_lead_id,
                    'channel', 'email'
                )
            );
        END IF;
    ELSE
        UPDATE public.marketing_leads
           SET marketing_consent_status = 'denied',
               updated_at = now()
         WHERE id = v_lead_id
           AND COALESCE(marketing_consent_status, 'not_requested') = 'not_requested';
    END IF;

    RETURN v_request_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.submit_audit_request(text, text, text, text, text, boolean, boolean, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_audit_request(text, text, text, text, text, boolean, boolean, boolean) TO anon, authenticated;

COMMENT ON FUNCTION public.submit_audit_request(text, text, text, text, text, boolean, boolean, boolean) IS
  'Solicitud de auditoría gratuita con consentimiento comercial opcional (migración 205). Reutiliza la versión de 7 argumentos.';
