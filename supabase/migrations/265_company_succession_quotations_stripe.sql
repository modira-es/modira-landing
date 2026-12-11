-- =============================================================================
-- 265 · Cambio de empresa: presupuestos pendientes listos para aceptar y empresa
--       vigente para Stripe (seguimiento de 262b).
--
-- 1. Presupuesto pendiente. 262b lo pasa a la empresa nueva con los datos del
--    cliente nuevos, pero su versión oficial vigente (inmutable) sigue con la
--    foto y el PDF de la empresa antigua, y el cliente no podía aceptarlo hasta
--    que alguien lo regenerara. Ahora el traspaso publica una versión menor
--    nueva (V1.1 -> V1.2) con el presupuesto tal como queda, igual que 263 al
--    cambiar el hosting, y deja un aviso en quotation_document_alerts.
--    El PDF lo genera la Edge Function set-quotation-document-hash (no se puede
--    generar en SQL): el CRM lo pide en cuanto Dirección aprueba el cambio. Si
--    no se puede en ese momento, el CRM avisa (report_quotation_document_pending)
--    y, si nadie lo hizo, notify_pending_quotation_documents (cron cada 10
--    minutos) notifica a quien puede editar presupuestos. El aviso se ve en el
--    CRM mientras la versión vigente no tenga PDF (get_pending_quotation_documents).
-- 2. Stripe. Las suscripciones y el cliente de Stripe guardan modira_company_id.
--    company_current_successor() da la empresa vigente que sustituye a otra, para
--    que maintenance-stripe acepte y actualice ese dato tras un cambio de empresa.
-- Reversión: docs/qa/arreglos-funcionales/reversion-265.sql (fuera del repo).
-- =============================================================================
BEGIN;

-- 1. Avisos de PDF pendiente tras un cambio de empresa.
CREATE TABLE IF NOT EXISTS public.quotation_document_alerts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    quotation_id uuid NOT NULL REFERENCES public.quotations(id) ON DELETE CASCADE,
    version_id uuid NOT NULL REFERENCES public.quotation_official_versions(id) ON DELETE CASCADE,
    company_id uuid REFERENCES public.companies(id) ON DELETE SET NULL,
    request_id uuid REFERENCES public.company_change_requests(id) ON DELETE SET NULL,
    reason text NOT NULL DEFAULT 'company_succession' CHECK (reason IN ('company_succession')),
    created_at timestamptz NOT NULL DEFAULT now(),
    notified_at timestamptz,
    last_error text,
    UNIQUE (version_id)
);
ALTER TABLE public.quotation_document_alerts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.quotation_document_alerts FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.quotation_document_alerts IS
    '265: versiones publicadas por un cambio de empresa cuyo PDF hay que generar. Abierto mientras la versión siga vigente, sin PDF y el presupuesto Pendiente.';

-- 2. Versión nueva de los presupuestos pendientes traspasados.
CREATE OR REPLACE FUNCTION public.republish_transferred_quotations(p_target uuid, p_request_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_q public.quotations;
    v_current public.quotation_official_versions;
    v_version public.quotation_official_versions;
    v_minor integer;
    v_n integer := 0;
BEGIN
    FOR v_q IN
        SELECT q.* FROM public.quotations q
        WHERE q.company_id = p_target AND q.estado = 'Pendiente'
          AND NOT EXISTS (SELECT 1 FROM public.quotation_acceptances a WHERE a.quotation_id = q.id)
          AND EXISTS (SELECT 1 FROM public.quotation_official_versions v
                      WHERE v.quotation_id = q.id AND v.is_current AND v.client_response IS NULL
                        AND (v.content_snapshot ->> 'company_id') IS DISTINCT FROM p_target::text)
        FOR UPDATE
    LOOP
        SELECT v.* INTO v_current FROM public.quotation_official_versions v
        WHERE v.quotation_id = v_q.id AND v.is_current FOR UPDATE;
        SELECT COALESCE(max(v.version_minor), 0) + 1 INTO v_minor
        FROM public.quotation_official_versions v
        WHERE v.quotation_id = v_q.id AND v.version_major = v_current.version_major;

        UPDATE public.quotation_official_versions SET is_current = false WHERE id = v_current.id;
        -- quotation_official_versions_hosting_snapshot (241) añade la modalidad de hosting.
        INSERT INTO public.quotation_official_versions (
            quotation_id, version_major, version_minor, version_label,
            content_snapshot, is_current, published_by, published_at
        )
        VALUES (
            v_q.id, v_current.version_major, v_minor,
            'V' || v_current.version_major::text || '.' || v_minor::text,
            to_jsonb(v_q), true, COALESCE(auth.uid(), v_current.published_by), now()
        )
        RETURNING * INTO v_version;

        UPDATE public.quotation_workflow_state
           SET current_version_id = v_version.id, updated_at = now(), updated_by = COALESCE(auth.uid(), updated_by)
         WHERE quotation_id = v_q.id;

        INSERT INTO public.quotation_document_alerts (quotation_id, version_id, company_id, request_id)
        VALUES (v_q.id, v_version.id, p_target, p_request_id)
        ON CONFLICT (version_id) DO NOTHING;

        INSERT INTO public.activity_log (user_id, company_id, action, resource_type, resource_id, description, metadata)
        VALUES (auth.uid(), p_target, 'quotation.version_published', 'quotation', v_q.id,
                'Nueva versión oficial con los datos de la empresa nueva (cambio de empresa)',
                jsonb_build_object('version_id', v_version.id, 'version_label', v_version.version_label,
                                   'replaces', v_current.version_label, 'request_id', p_request_id,
                                   'reason', 'company_succession'));
        v_n := v_n + 1;
    END LOOP;
    RETURN v_n;
END;
$$;
REVOKE ALL ON FUNCTION public.republish_transferred_quotations(uuid, uuid) FROM PUBLIC, anon, authenticated;

-- El disparador de 262b: traspaso y, después, versión nueva de los presupuestos.
CREATE OR REPLACE FUNCTION public.company_change_transfer_services()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_origin public.companies%ROWTYPE;
BEGIN
    SELECT * INTO v_origin FROM public.companies
    WHERE id = NEW.current_company_id AND superseded_request_id = NEW.id;
    IF FOUND THEN
        PERFORM public.transfer_company_services(v_origin.id, v_origin.superseded_by, NEW.id);
        PERFORM public.republish_transferred_quotations(v_origin.superseded_by, NEW.id);
    END IF;
    RETURN NEW;
END;
$$;

-- 3. Avisos abiertos (CRM).
CREATE OR REPLACE FUNCTION public.get_pending_quotation_documents(p_company_id uuid DEFAULT NULL)
RETURNS TABLE (
    alert_id uuid, quotation_id uuid, numero_presupuesto text, titulo text,
    company_id uuid, company_name text, version_id uuid, version_label text,
    request_id uuid, reason text, created_at timestamptz, notified_at timestamptz, last_error text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT (public.current_worker_is_direction()
            OR public.current_worker_has_any_permission(ARRAY['quotations.read', 'quotations.update', 'quotations.create'])) THEN
        RAISE EXCEPTION 'No tienes permiso para ver presupuestos' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT a.id, q.id, q.numero_presupuesto::text, q.titulo::text, q.company_id,
           COALESCE(NULLIF(c.legal_name, ''), c.company_name)::text, v.id, v.version_label, a.request_id, a.reason,
           a.created_at, a.notified_at, a.last_error
    FROM public.quotation_document_alerts a
    JOIN public.quotation_official_versions v ON v.id = a.version_id
    JOIN public.quotations q ON q.id = a.quotation_id
    LEFT JOIN public.companies c ON c.id = q.company_id
    WHERE v.is_current AND v.document_path IS NULL AND q.estado = 'Pendiente'
      AND (p_company_id IS NULL OR q.company_id = p_company_id)
    ORDER BY a.created_at;
END;
$$;
REVOKE ALL ON FUNCTION public.get_pending_quotation_documents(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_pending_quotation_documents(uuid) TO authenticated;

-- Aviso a quien puede editar presupuestos (una vez por versión).
CREATE OR REPLACE FUNCTION public.notify_quotation_document_alert(p_alert_id uuid, p_error text DEFAULT NULL)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_row record;
BEGIN
    SELECT a.id, a.notified_at, q.id AS quotation_id, q.numero_presupuesto, v.id AS version_id, v.version_label,
           COALESCE(NULLIF(c.legal_name, ''), c.company_name) AS company_name
      INTO v_row
    FROM public.quotation_document_alerts a
    JOIN public.quotation_official_versions v ON v.id = a.version_id
    JOIN public.quotations q ON q.id = a.quotation_id
    LEFT JOIN public.companies c ON c.id = q.company_id
    WHERE a.id = p_alert_id AND v.is_current AND v.document_path IS NULL AND q.estado = 'Pendiente'
    FOR UPDATE OF a;
    IF NOT FOUND THEN RETURN false; END IF;
    UPDATE public.quotation_document_alerts
       SET last_error = COALESCE(left(NULLIF(btrim(p_error), ''), 500), last_error),
           notified_at = COALESCE(notified_at, now())
     WHERE id = p_alert_id;
    IF v_row.notified_at IS NOT NULL THEN RETURN false; END IF;
    PERFORM public.notify_workers(NULL, 'quotations.update', 'quotation',
        'Presupuesto sin PDF tras un cambio de empresa',
        format('El presupuesto %s pasó a %s y su versión %s necesita el PDF. Ábrelo en Presupuestos y pulsa «Generar PDF»: hasta entonces el cliente no puede aceptarlo.',
               COALESCE(v_row.numero_presupuesto, ''), COALESCE(v_row.company_name, 'la empresa nueva'), v_row.version_label),
        jsonb_build_object('kind', 'quotation_document_pending', 'quotation_id', v_row.quotation_id,
                           'version_id', v_row.version_id, 'alert_id', p_alert_id));
    RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.notify_quotation_document_alert(uuid, text) FROM PUBLIC, anon, authenticated;

-- El CRM no pudo generar el PDF al aprobar: aviso inmediato.
CREATE OR REPLACE FUNCTION public.report_quotation_document_pending(p_alert_id uuid, p_error text DEFAULT NULL)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT (public.current_worker_is_direction()
            OR public.current_worker_has_any_permission(ARRAY['quotations.read', 'quotations.update', 'companies.update'])) THEN
        RAISE EXCEPTION 'No tienes permiso para gestionar presupuestos' USING ERRCODE = '42501';
    END IF;
    RETURN public.notify_quotation_document_alert(p_alert_id, p_error);
END;
$$;
REVOKE ALL ON FUNCTION public.report_quotation_document_pending(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.report_quotation_document_pending(uuid, text) TO authenticated;

-- Red de seguridad: si 10 minutos después sigue sin PDF y nadie avisó, se avisa.
CREATE OR REPLACE FUNCTION public.notify_pending_quotation_documents(p_min_age interval DEFAULT interval '10 minutes')
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_id uuid;
    v_n integer := 0;
BEGIN
    FOR v_id IN
        SELECT a.id FROM public.quotation_document_alerts a
        JOIN public.quotation_official_versions v ON v.id = a.version_id
        JOIN public.quotations q ON q.id = a.quotation_id
        WHERE a.notified_at IS NULL AND a.created_at <= now() - p_min_age
          AND v.is_current AND v.document_path IS NULL AND q.estado = 'Pendiente'
    LOOP
        IF public.notify_quotation_document_alert(v_id, NULL) THEN v_n := v_n + 1; END IF;
    END LOOP;
    RETURN v_n;
END;
$$;
REVOKE ALL ON FUNCTION public.notify_pending_quotation_documents(interval) FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
    IF to_regnamespace('cron') IS NULL THEN
        RAISE NOTICE '265: sin pg_cron; el aviso diferido no se programa.';
        RETURN;
    END IF;
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'modira-quotation-document-alerts') THEN
        PERFORM cron.unschedule('modira-quotation-document-alerts');
    END IF;
    PERFORM cron.schedule('modira-quotation-document-alerts', '*/10 * * * *',
                          'SELECT public.notify_pending_quotation_documents()');
END $$;

-- 4. Empresa vigente que sustituye a otra (Stripe: modira_company_id).
CREATE OR REPLACE FUNCTION public.company_current_successor(p_company_id uuid)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_id uuid := p_company_id;
    v_next uuid;
    v_i integer := 0;
BEGIN
    IF p_company_id IS NULL THEN RETURN NULL; END IF;
    LOOP
        SELECT superseded_by INTO v_next FROM public.companies WHERE id = v_id;
        EXIT WHEN v_next IS NULL OR v_i >= 20;
        v_id := v_next;
        v_i := v_i + 1;
    END LOOP;
    RETURN v_id;
END;
$$;
REVOKE ALL ON FUNCTION public.company_current_successor(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.company_current_successor(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.company_lineage(uuid) TO service_role;

COMMIT;
