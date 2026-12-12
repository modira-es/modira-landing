-- =============================================================================
-- 283a · Formulario del diagnóstico: herramientas que usa el cliente y
--        «Marcar como respondida» en el CRM (decisión del titular, 2026-12-12).
--
-- 1. audit_requests gana:
--    · herramientas text[] NOT NULL DEFAULT '{}': claves de una lista cerrada
--      (hojas de cálculo, correo, WhatsApp, Holded, Sage/A3, Odoo, HubSpot/
--      Pipedrive, Shopify/WooCommerce, Drive/Dropbox y «otras»);
--    · herramientas_otras text (≤ 200), el texto libre de «Otras»;
--    · responded_at, responded_by, responded_by_name y responded_on_time: quién
--      marcó la solicitud como respondida, cuándo y si fue dentro de las 24 h.
--    Todas son nulas o tienen valor por defecto: ningún INSERT existente cambia.
-- 2. submit_audit_request acepta p_herramientas y p_herramientas_otras,
--    OPCIONALES con valor NULL por defecto: una versión anterior de la web que
--    llame con los siete parámetros de siempre sigue funcionando. Se sustituye la
--    firma de 7 parámetros (DROP + CREATE en la misma transacción) porque dos
--    sobrecargas harían ambigua la llamada con 7 argumentos con nombre. El cuerpo
--    es el de producción (2026-12-12) más la validación e inserción de las
--    herramientas: validación, casillas, documentos legales, límite de envíos,
--    evidencias de aceptación y el trigger del lead no cambian. Mismos permisos
--    (anon y authenticated). La sobrecarga antigua de 5 parámetros no se toca.
-- 3. set_audit_request_responded(id, responded): marca o deshace la marca, con el
--    mismo permiso que update_audit_request (system.audit.update), y lo anota en
--    activity_log. Independiente del estado comercial.
-- 4. get_audit_response_compliance(desde, hasta): cumplimiento del plazo de 24 h
--    para los inicios de Comercial y Dirección (system.audit.read).
-- No depende de la migración 205 (sin aplicar). Reversión:
-- docs/qa/formulario-diagnostico/reversion-283a.sql (fuera del repo).
-- =============================================================================
BEGIN;

-- 1. Columnas --------------------------------------------------------------------
ALTER TABLE public.audit_requests
    ADD COLUMN IF NOT EXISTS herramientas text[] NOT NULL DEFAULT '{}'::text[],
    ADD COLUMN IF NOT EXISTS herramientas_otras text,
    ADD COLUMN IF NOT EXISTS responded_at timestamptz,
    ADD COLUMN IF NOT EXISTS responded_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS responded_by_name text,
    ADD COLUMN IF NOT EXISTS responded_on_time boolean;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'audit_requests_herramientas_check') THEN
        ALTER TABLE public.audit_requests ADD CONSTRAINT audit_requests_herramientas_check CHECK (
            herramientas <@ ARRAY['excel_sheets', 'gmail_outlook', 'whatsapp', 'holded', 'sage_a3', 'odoo',
                                  'hubspot_pipedrive', 'shopify_woocommerce', 'drive_dropbox', 'otras']::text[]
            AND cardinality(herramientas) <= 10);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'audit_requests_herramientas_otras_check') THEN
        ALTER TABLE public.audit_requests ADD CONSTRAINT audit_requests_herramientas_otras_check CHECK (
            herramientas_otras IS NULL OR char_length(herramientas_otras) BETWEEN 1 AND 200);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'audit_requests_responded_check') THEN
        ALTER TABLE public.audit_requests ADD CONSTRAINT audit_requests_responded_check CHECK (
            (responded_at IS NULL) = (responded_on_time IS NULL)
            AND (responded_at IS NOT NULL OR (responded_by IS NULL AND responded_by_name IS NULL)));
    END IF;
END $$;

COMMENT ON COLUMN public.audit_requests.herramientas IS
    '283a: herramientas que marca el cliente en el formulario (claves de una lista cerrada; «otras» si escribe herramientas_otras).';
COMMENT ON COLUMN public.audit_requests.herramientas_otras IS '283a: texto libre de «Otras» (máx. 200).';
COMMENT ON COLUMN public.audit_requests.responded_at IS
    '283a: cuándo se marcó como respondida en el CRM (la propuesta se envía a mano desde info@modira.es). Detiene el plazo de 24 h.';
COMMENT ON COLUMN public.audit_requests.responded_on_time IS '283a: si responded_at quedó dentro de las 24 h desde created_at.';

-- 2. submit_audit_request con herramientas opcionales ---------------------------
DROP FUNCTION public.submit_audit_request(text, text, text, text, text, boolean, boolean);

CREATE FUNCTION public.submit_audit_request(
    p_nombre text,
    p_email text,
    p_empresa text,
    p_empleados text,
    p_proceso text,
    p_privacy_acknowledged boolean,
    p_audit_terms_accepted boolean,
    p_herramientas text[] DEFAULT NULL,
    p_herramientas_otras text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_nombre TEXT;
    v_email TEXT;
    v_empresa TEXT;
    v_empleados TEXT;
    v_proceso TEXT;
    v_herramientas TEXT[];
    v_herramientas_otras TEXT;

    v_headers JSONB := '{}'::JSONB;
    v_ip TEXT;
    v_identity_key TEXT;
    v_window_started_at TIMESTAMPTZ;
    v_request_count INTEGER;
    v_now TIMESTAMPTZ := clock_timestamp();
    v_request_id UUID;
    v_privacy_id UUID;
    v_privacy_hash TEXT;
    v_audit_terms_id UUID;
    v_audit_terms_hash TEXT;
BEGIN
    -- 1. VALIDACIÓN DE ENTRADA
    v_nombre := NULLIF(TRIM(p_nombre), '');
    v_email := NULLIF(TRIM(p_email), '');
    v_empresa := NULLIF(TRIM(p_empresa), '');
    v_empleados := NULLIF(TRIM(p_empleados), '');
    v_proceso := NULLIF(TRIM(p_proceso), '');

    IF v_nombre IS NULL OR LENGTH(v_nombre) > 200 THEN
        RAISE EXCEPTION 'Datos de la solicitud no válidos.';
    END IF;
    IF v_email IS NULL OR LENGTH(v_email) > 320
       OR v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' THEN
        RAISE EXCEPTION 'Datos de la solicitud no válidos.';
    END IF;
    IF v_empresa IS NULL OR LENGTH(v_empresa) > 200 THEN
        RAISE EXCEPTION 'Datos de la solicitud no válidos.';
    END IF;
    IF v_empleados IS NULL OR LENGTH(v_empleados) > 50 THEN
        RAISE EXCEPTION 'Datos de la solicitud no válidos.';
    END IF;
    IF v_proceso IS NULL OR LENGTH(v_proceso) > 4000 THEN
        RAISE EXCEPTION 'Datos de la solicitud no válidos.';
    END IF;

    -- 1b. HERRAMIENTAS (opcionales, 283a): claves conocidas, sin repetir; el texto
    -- de «Otras» añade la clave «otras», y «otras» sin texto se ignora.
    IF p_herramientas IS NOT NULL AND cardinality(p_herramientas) > 20 THEN
        RAISE EXCEPTION 'Datos de la solicitud no válidos.';
    END IF;
    v_herramientas_otras := NULLIF(regexp_replace(TRIM(COALESCE(p_herramientas_otras, '')), '\s+', ' ', 'g'), '');
    IF v_herramientas_otras IS NOT NULL AND char_length(v_herramientas_otras) > 200 THEN
        RAISE EXCEPTION 'Datos de la solicitud no válidos.';
    END IF;
    SELECT COALESCE(array_agg(DISTINCT k ORDER BY k), '{}'::text[])
      INTO v_herramientas
      FROM (SELECT lower(TRIM(x)) AS k FROM unnest(COALESCE(p_herramientas, '{}'::text[])) x) s
     WHERE k IS NOT NULL AND k <> '' AND k <> 'otras';
    IF NOT v_herramientas <@ ARRAY['excel_sheets', 'gmail_outlook', 'whatsapp', 'holded', 'sage_a3', 'odoo',
                                   'hubspot_pipedrive', 'shopify_woocommerce', 'drive_dropbox']::text[] THEN
        RAISE EXCEPTION 'Datos de la solicitud no válidos.';
    END IF;
    IF v_herramientas_otras IS NOT NULL THEN
        v_herramientas := v_herramientas || 'otras'::text;
    END IF;

    -- 2. LAS CASILLAS SON OBLIGATORIAS
    IF COALESCE(p_privacy_acknowledged, FALSE) <> TRUE THEN
        RAISE EXCEPTION 'Debes confirmar que has sido informado/a sobre el tratamiento de tus datos';
    END IF;
    IF COALESCE(p_audit_terms_accepted, FALSE) <> TRUE THEN
        RAISE EXCEPTION 'Debes aceptar las condiciones de la auditoría gratuita';
    END IF;

    -- 3. DOCUMENTO DE PRIVACIDAD VIGENTE
    SELECT id, content_hash INTO v_privacy_id, v_privacy_hash
    FROM public.legal_documents
    WHERE document_type = 'privacy_information'
      AND is_current = TRUE
      AND effective_from <= clock_timestamp()
      AND (effective_until IS NULL OR effective_until > clock_timestamp())
    ORDER BY effective_from DESC, created_at DESC
    LIMIT 1;
    IF v_privacy_id IS NULL THEN
        RAISE EXCEPTION 'No existe Información de Privacidad vigente';
    END IF;

    -- 4. DOCUMENTO DE CONDICIONES DE AUDITORÍA VIGENTE
    SELECT id, content_hash INTO v_audit_terms_id, v_audit_terms_hash
    FROM public.legal_documents
    WHERE document_type = 'audit_terms'
      AND is_current = TRUE
      AND effective_from <= clock_timestamp()
      AND (effective_until IS NULL OR effective_until > clock_timestamp())
    ORDER BY effective_from DESC, created_at DESC
    LIMIT 1;
    IF v_audit_terms_id IS NULL THEN
        RAISE EXCEPTION 'No existen Condiciones de la Auditoría Gratuita vigentes';
    END IF;

    -- 5. CABECERAS OBSERVADAS POR EL BACKEND
    BEGIN
        v_headers := COALESCE(NULLIF(current_setting('request.headers', TRUE), '')::JSONB, '{}'::JSONB);
    EXCEPTION WHEN OTHERS THEN
        v_headers := '{}'::JSONB;
    END;

    v_ip := COALESCE(
        NULLIF(TRIM(v_headers->>'cf-connecting-ip'), ''),
        NULLIF(TRIM(v_headers->>'x-real-ip'), ''),
        NULLIF(TRIM(SPLIT_PART(COALESCE(v_headers->>'x-forwarded-for', ''), ',', 1)), ''),
        'unknown');

    -- 6. IDENTIDAD DERIVADA DE LA IP OBSERVADA
    v_identity_key := 'audit:' || encode(extensions.digest(convert_to(v_ip, 'UTF8'), 'sha256'), 'hex');

    -- 7. RATE LIMIT: 3 SOLICITUDES / HORA / IDENTIDAD
    PERFORM pg_advisory_xact_lock(hashtextextended(v_identity_key, 28));

    SELECT window_started_at, request_count INTO v_window_started_at, v_request_count
    FROM public.public_form_rate_limits
    WHERE identity_key = v_identity_key AND form_key = 'audit_request'
    FOR UPDATE;

    IF NOT FOUND THEN
        INSERT INTO public.public_form_rate_limits (identity_key, form_key, window_started_at, request_count)
        VALUES (v_identity_key, 'audit_request', v_now, 1);
    ELSE
        IF EXTRACT(EPOCH FROM (v_now - v_window_started_at)) >= 3600 THEN
            UPDATE public.public_form_rate_limits
            SET window_started_at = v_now, request_count = 1, updated_at = v_now
            WHERE identity_key = v_identity_key AND form_key = 'audit_request';
        ELSIF v_request_count >= 3 THEN
            RAISE EXCEPTION 'Demasiadas solicitudes. Por favor, inténtalo de nuevo más tarde.';
        ELSE
            UPDATE public.public_form_rate_limits
            SET request_count = request_count + 1, updated_at = v_now
            WHERE identity_key = v_identity_key AND form_key = 'audit_request';
        END IF;
    END IF;

    -- 8. INSERTAR SOLICITUD
    INSERT INTO public.audit_requests (nombre, email, empresa, empleados, proceso, estado, herramientas, herramientas_otras)
    VALUES (v_nombre, v_email, v_empresa, v_empleados, v_proceso, 'nuevo', v_herramientas, v_herramientas_otras)
    RETURNING id INTO v_request_id;

    -- 9. REGISTRAR PRIVACIDAD
    INSERT INTO public.legal_acceptances (
        user_id, company_id, document_id, action_type, accepted_at, ip, user_agent,
        context, source, document_hash, identity_key, metadata)
    VALUES (
        auth.uid(), NULL, v_privacy_id, 'acknowledged', v_now, NULLIF(v_ip, 'unknown'),
        NULLIF(LEFT(TRIM(COALESCE(v_headers->>'user-agent', '')), 2000), ''),
        'audit_request', 'public_form', v_privacy_hash, v_identity_key,
        jsonb_build_object('audit_request_id', v_request_id));

    -- 10. REGISTRAR CONDICIONES DE AUDITORÍA
    INSERT INTO public.legal_acceptances (
        user_id, company_id, document_id, action_type, accepted_at, ip, user_agent,
        context, source, document_hash, identity_key, metadata)
    VALUES (
        auth.uid(), NULL, v_audit_terms_id, 'accepted', v_now, NULLIF(v_ip, 'unknown'),
        NULLIF(LEFT(TRIM(COALESCE(v_headers->>'user-agent', '')), 2000), ''),
        'audit_request', 'public_form', v_audit_terms_hash, v_identity_key,
        jsonb_build_object('audit_request_id', v_request_id));

    RETURN v_request_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.submit_audit_request(text, text, text, text, text, boolean, boolean, text[], text)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.submit_audit_request(text, text, text, text, text, boolean, boolean, text[], text)
    TO anon, authenticated;

-- 3. Marcar / desmarcar como respondida --------------------------------------
CREATE OR REPLACE FUNCTION public.set_audit_request_responded(p_request_id uuid, p_responded boolean DEFAULT true)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_req public.audit_requests%ROWTYPE;
    v_now timestamptz := clock_timestamp();
    v_name text;
    v_hours numeric;
    v_on_time boolean;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
    END IF;
    IF NOT public.current_user_is_worker() THEN
        RAISE EXCEPTION 'Worker access required' USING ERRCODE = '42501';
    END IF;
    IF NOT public.current_worker_has_permission('system.audit.update') THEN
        RAISE EXCEPTION 'Missing permission: system.audit.update' USING ERRCODE = '42501';
    END IF;
    IF p_request_id IS NULL OR p_responded IS NULL THEN
        RAISE EXCEPTION 'Request ID is required' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_req FROM public.audit_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Audit request not found' USING ERRCODE = 'P0002';
    END IF;

    IF p_responded THEN
        IF v_req.responded_at IS NOT NULL THEN
            RAISE EXCEPTION 'La solicitud ya está marcada como respondida.' USING ERRCODE = '22023';
        END IF;
        SELECT NULLIF(btrim(w.display_name), '') INTO v_name
          FROM public.workers w WHERE w.auth_user_id = auth.uid() LIMIT 1;
        v_on_time := v_now <= v_req.created_at + interval '24 hours';
        v_hours := round(EXTRACT(EPOCH FROM (v_now - v_req.created_at)) / 3600.0, 2);

        UPDATE public.audit_requests
           SET responded_at = v_now, responded_by = auth.uid(), responded_by_name = v_name,
               responded_on_time = v_on_time
         WHERE id = p_request_id
        RETURNING * INTO v_req;

        INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
        VALUES (auth.uid(), NULL, 'audit_request.responded', 'audit_request', p_request_id,
                CASE WHEN v_on_time THEN 'Diagnóstico marcado como respondido dentro de plazo'
                     ELSE 'Diagnóstico marcado como respondido fuera de plazo' END,
                jsonb_build_object('responded_at', v_now, 'response_hours', v_hours, 'on_time', v_on_time));
    ELSE
        IF v_req.responded_at IS NULL THEN
            RAISE EXCEPTION 'La solicitud no está marcada como respondida.' USING ERRCODE = '22023';
        END IF;

        INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
        VALUES (auth.uid(), NULL, 'audit_request.response_unmarked', 'audit_request', p_request_id,
                'Se deshace la marca de diagnóstico respondido',
                jsonb_build_object('previous_responded_at', v_req.responded_at,
                                   'previous_responded_by', v_req.responded_by,
                                   'previous_on_time', v_req.responded_on_time));

        UPDATE public.audit_requests
           SET responded_at = NULL, responded_by = NULL, responded_by_name = NULL, responded_on_time = NULL
         WHERE id = p_request_id
        RETURNING * INTO v_req;
    END IF;

    RETURN to_jsonb(v_req);
END;
$function$;

REVOKE ALL ON FUNCTION public.set_audit_request_responded(uuid, boolean) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.set_audit_request_responded(uuid, boolean) TO authenticated;

-- 4. Cumplimiento del plazo de 24 h --------------------------------------------
-- Periodo por fecha de llegada, de desde a hasta (ambos incluidos). Las descartadas sin respuesta no
-- cuentan (spam, duplicadas). La tasa se calcula sobre las solicitudes «exigibles»:
-- respondidas o con el plazo ya vencido; las que aún están en plazo no la bajan.
CREATE OR REPLACE FUNCTION public.get_audit_response_compliance(
    p_from timestamptz DEFAULT NULL,
    p_to timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_to timestamptz := COALESCE(p_to, now());
    v_from timestamptz := COALESCE(p_from, COALESCE(p_to, now()) - interval '30 days');
    v jsonb;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
    END IF;
    IF NOT public.current_worker_has_permission('system.audit.read') THEN
        RAISE EXCEPTION 'Missing permission: system.audit.read' USING ERRCODE = '42501';
    END IF;
    IF v_from >= v_to OR v_to - v_from > interval '366 days' THEN
        RAISE EXCEPTION 'Periodo no válido (máximo 366 días)' USING ERRCODE = '22023';
    END IF;

    WITH s AS (
        SELECT a.*,
               a.responded_at IS NULL AND a.estado = 'descartado' AS descartada_sin_respuesta,
               EXTRACT(EPOCH FROM (a.responded_at - a.created_at)) / 3600.0 AS horas
          FROM public.audit_requests a
         WHERE a.created_at >= v_from AND a.created_at <= v_to
    ), c AS (
        SELECT count(*) AS total,
               count(*) FILTER (WHERE responded_at IS NOT NULL) AS respondidas,
               count(*) FILTER (WHERE responded_on_time) AS a_tiempo,
               count(*) FILTER (WHERE responded_on_time = false) AS fuera_de_plazo,
               count(*) FILTER (WHERE responded_at IS NULL AND NOT descartada_sin_respuesta
                                  AND created_at + interval '24 hours' > now()) AS pendientes_en_plazo,
               count(*) FILTER (WHERE responded_at IS NULL AND NOT descartada_sin_respuesta
                                  AND created_at + interval '24 hours' <= now()) AS pendientes_vencidas,
               count(*) FILTER (WHERE descartada_sin_respuesta) AS descartadas_sin_respuesta,
               avg(horas) AS media,
               percentile_cont(0.5) WITHIN GROUP (ORDER BY horas) FILTER (WHERE horas IS NOT NULL) AS mediana
          FROM s
    )
    SELECT jsonb_build_object(
        'from', v_from,
        'to', v_to,
        'total', total,
        'responded', respondidas,
        'responded_on_time', a_tiempo,
        'responded_late', fuera_de_plazo,
        'pending_in_time', pendientes_en_plazo,
        'pending_overdue', pendientes_vencidas,
        'discarded_without_response', descartadas_sin_respuesta,
        'due', respondidas + pendientes_vencidas,
        'on_time_rate', CASE WHEN respondidas + pendientes_vencidas > 0
                             THEN round(a_tiempo::numeric / (respondidas + pendientes_vencidas), 4) END,
        'avg_response_hours', round(media::numeric, 1),
        'median_response_hours', round(mediana::numeric, 1)
    ) INTO v FROM c;
    RETURN v;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_audit_response_compliance(timestamptz, timestamptz) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.get_audit_response_compliance(timestamptz, timestamptz) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
