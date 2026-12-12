-- =============================================================================
-- 277 · Apertura de presupuestos por el cliente (funciones por rol, 6).
--
-- - quotation_views: una fila por presupuesto, versión y usuario del CLIENTE,
--   con la primera y la última apertura, el número de aperturas y si fue la
--   ficha o el PDF. No se registra al personal. Sin acceso directo.
-- - record_quotation_view(p_quotation_id, p_version_id, p_source): la llama el
--   portal al abrir la ficha o el PDF. Solo clientes activos de la empresa del
--   presupuesto (la misma regla que su RLS). La primera apertura de cada versión
--   y usuario avisa a quien tiene quotations.update (los presupuestos no tienen
--   comercial asignado); las siguientes solo suman.
-- - get_quotation_view_status(p_quotation_id) y get_quotation_views(p_ids) para
--   la ficha y la lista del CRM (quotations.read).
-- - Conservación: 12 meses desde la última apertura (cron diario) y borrado al
--   suprimir la cuenta (trigger sobre profiles.erased_at).
-- - Solo se registra con la información de privacidad 3.3 o posterior en vigor
--   (privacy_information_at_least): el tratamiento no empieza antes de informar.
-- - Oposición: una solicitud de derechos de tipo «objection» del usuario borra
--   sus aperturas y deja de registrarlas.
-- - register_data_subject_request_by_worker: Dirección registra a nombre del
--   cliente una solicitud de derechos recibida por correo (la oposición incluida).
-- Privacidad: ver la información de privacidad 3.3 (migración 281).
-- Reversión: docs/qa/funciones-por-rol/reversion-277.sql (fuera del repo).
-- =============================================================================
BEGIN;

CREATE TABLE IF NOT EXISTS public.quotation_views (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    quotation_id uuid NOT NULL REFERENCES public.quotations(id) ON DELETE CASCADE,
    version_id uuid REFERENCES public.quotation_official_versions(id) ON DELETE SET NULL,
    version_label text NOT NULL CHECK (length(version_label) BETWEEN 1 AND 40),
    user_id uuid NOT NULL,
    company_id uuid REFERENCES public.companies(id) ON DELETE SET NULL,
    first_source text NOT NULL CHECK (first_source IN ('detail', 'pdf')),
    first_viewed_at timestamptz NOT NULL DEFAULT now(),
    last_viewed_at timestamptz NOT NULL DEFAULT now(),
    view_count integer NOT NULL DEFAULT 1 CHECK (view_count >= 1),
    pdf_opened boolean NOT NULL DEFAULT false,
    UNIQUE (quotation_id, version_label, user_id)
);
CREATE INDEX IF NOT EXISTS quotation_views_quotation_idx ON public.quotation_views (quotation_id, last_viewed_at DESC);
CREATE INDEX IF NOT EXISTS quotation_views_last_idx ON public.quotation_views (last_viewed_at);
ALTER TABLE public.quotation_views ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.quotation_views FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.quotation_views IS
    '277: aperturas de presupuestos por el cliente en el portal (ficha o PDF), para el seguimiento comercial. 12 meses. Solo por RPC.';

-- ¿Está en vigor la información de privacidad en la versión indicada o posterior?
CREATE OR REPLACE FUNCTION public.privacy_information_at_least(p_version text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.legal_documents d
        WHERE d.document_type = 'privacy_information' AND d.is_current AND d.effective_from <= now()
          AND d.version ~ '^[0-9]+(\.[0-9]+)*$'
          AND string_to_array(d.version, '.')::int[] >= string_to_array(p_version, '.')::int[]);
$$;
REVOKE ALL ON FUNCTION public.privacy_information_at_least(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.privacy_information_at_least(text) TO authenticated;

-- ¿Se ha opuesto este usuario a tratamientos basados en interés legítimo?
CREATE OR REPLACE FUNCTION public.user_has_objection(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (SELECT 1 FROM public.data_subject_requests r
                   WHERE r.user_id = p_user_id AND r.request_type = 'objection' AND r.status <> 'rejected');
$$;
REVOKE ALL ON FUNCTION public.user_has_objection(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.record_quotation_view(p_quotation_id uuid, p_version_id uuid DEFAULT NULL, p_source text DEFAULT 'detail')
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_q public.quotations;
    v_label text;
    v_version uuid;
    v_inserted boolean;
    v_who text;
BEGIN
    -- El personal no se registra: no es un error, simplemente no cuenta.
    IF auth.uid() IS NULL OR NOT public.current_user_is_active() OR public.current_user_is_worker_account() THEN
        RETURN false;
    END IF;
    IF p_source NOT IN ('detail', 'pdf') THEN RAISE EXCEPTION 'Origen no válido'; END IF;
    -- Sin información de privacidad 3.3 en vigor, o con oposición del usuario: no se registra.
    IF NOT public.privacy_information_at_least('3.3') OR public.user_has_objection(auth.uid()) THEN
        RETURN false;
    END IF;
    PERFORM public.enforce_security_rate_limit('quotation:view:' || auth.uid()::text, 240, 3600);
    SELECT * INTO v_q FROM public.quotations WHERE id = p_quotation_id;
    IF NOT FOUND OR NOT (v_q.company_id = ANY (public.current_user_company_lineage())) THEN
        RAISE EXCEPTION 'Presupuesto no encontrado';
    END IF;
    IF p_version_id IS NOT NULL THEN
        SELECT v.id, v.version_label INTO v_version, v_label
        FROM public.quotation_official_versions v WHERE v.id = p_version_id AND v.quotation_id = p_quotation_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Versión no encontrada'; END IF;
    ELSE
        SELECT v.id, v.version_label INTO v_version, v_label
        FROM public.quotation_official_versions v
        WHERE v.quotation_id = p_quotation_id AND v.client_notified_at IS NOT NULL
        ORDER BY v.published_at DESC LIMIT 1;
        IF NOT FOUND THEN v_version := NULL; v_label := 'V' || v_q.quotation_version; END IF;
    END IF;

    INSERT INTO public.quotation_views (quotation_id, version_id, version_label, user_id, company_id, first_source, pdf_opened)
    VALUES (p_quotation_id, v_version, v_label, auth.uid(), v_q.company_id, p_source, p_source = 'pdf')
    ON CONFLICT (quotation_id, version_label, user_id) DO UPDATE
        SET last_viewed_at = now(), view_count = public.quotation_views.view_count + 1,
            pdf_opened = public.quotation_views.pdf_opened OR EXCLUDED.pdf_opened
    RETURNING (xmax = 0) INTO v_inserted;

    IF v_inserted THEN
        SELECT COALESCE(NULLIF(c.company_name, ''), c.legal_name) INTO v_who FROM public.companies c WHERE c.id = v_q.company_id;
        PERFORM public.notify_workers(NULL, 'quotations.update', 'quotation',
            COALESCE(v_who, 'El cliente') || ' ha abierto un presupuesto',
            'Primera apertura de ' || v_q.numero_presupuesto || ' ' || v_label || ' («' || left(v_q.titulo, 120) || '»)'
                || CASE WHEN p_source = 'pdf' THEN ', en PDF.' ELSE '.' END,
            jsonb_build_object('event', 'quotation_opened', 'quotation_id', p_quotation_id, 'version_label', v_label));
    END IF;
    RETURN v_inserted;
END;
$$;
REVOKE ALL ON FUNCTION public.record_quotation_view(uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_quotation_view(uuid, uuid, text) TO authenticated;

-- Resumen de aperturas de varios presupuestos (lista del CRM) o de uno (ficha).
CREATE OR REPLACE FUNCTION public.get_quotation_views(p_quotation_ids uuid[])
RETURNS TABLE (quotation_id uuid, opened boolean, first_viewed_at timestamptz, last_viewed_at timestamptz,
               view_count bigint, viewers bigint, pdf_opened boolean, current_version_label text, current_version_opened boolean)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('quotations.read');
    IF p_quotation_ids IS NULL OR cardinality(p_quotation_ids) > 500 THEN
        RAISE EXCEPTION 'Indica entre 1 y 500 presupuestos';
    END IF;
    RETURN QUERY
    SELECT q.id,
           EXISTS (SELECT 1 FROM public.quotation_views v WHERE v.quotation_id = q.id),
           (SELECT min(v.first_viewed_at) FROM public.quotation_views v WHERE v.quotation_id = q.id),
           (SELECT max(v.last_viewed_at) FROM public.quotation_views v WHERE v.quotation_id = q.id),
           (SELECT COALESCE(sum(v.view_count), 0) FROM public.quotation_views v WHERE v.quotation_id = q.id)::bigint,
           (SELECT count(DISTINCT v.user_id) FROM public.quotation_views v WHERE v.quotation_id = q.id),
           COALESCE((SELECT bool_or(v.pdf_opened) FROM public.quotation_views v WHERE v.quotation_id = q.id), false),
           cur.version_label,
           cur.version_label IS NOT NULL AND EXISTS (SELECT 1 FROM public.quotation_views v
                                                    WHERE v.quotation_id = q.id AND v.version_label = cur.version_label)
    FROM public.quotations q
    LEFT JOIN LATERAL (SELECT ov.version_label FROM public.quotation_official_versions ov
                       WHERE ov.quotation_id = q.id AND ov.client_notified_at IS NOT NULL
                       ORDER BY ov.published_at DESC LIMIT 1) cur ON true
    WHERE q.id = ANY (p_quotation_ids);
END;
$$;
REVOKE ALL ON FUNCTION public.get_quotation_views(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_quotation_views(uuid[]) TO authenticated;

-- Detalle por versión para la ficha (sin datos del usuario más allá del nombre).
CREATE OR REPLACE FUNCTION public.get_quotation_view_status(p_quotation_id uuid)
RETURNS TABLE (version_label text, viewer_name text, first_viewed_at timestamptz, last_viewed_at timestamptz,
               view_count integer, pdf_opened boolean)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM public.require_current_worker_permission('quotations.read');
    RETURN QUERY
    SELECT v.version_label, COALESCE(NULLIF(p.nombre, ''), 'Usuario del cliente'), v.first_viewed_at, v.last_viewed_at,
           v.view_count, v.pdf_opened
    FROM public.quotation_views v
    LEFT JOIN public.profiles p ON p.id = v.user_id
    WHERE v.quotation_id = p_quotation_id
    ORDER BY v.last_viewed_at DESC;
END;
$$;
REVOKE ALL ON FUNCTION public.get_quotation_view_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_quotation_view_status(uuid) TO authenticated;

-- Conservación: 12 meses desde la última apertura.
CREATE OR REPLACE FUNCTION public.purge_expired_quotation_views()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_n integer;
BEGIN
    DELETE FROM public.quotation_views WHERE last_viewed_at < now() - interval '12 months';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END;
$$;
REVOKE ALL ON FUNCTION public.purge_expired_quotation_views() FROM PUBLIC, anon, authenticated;

-- Supresión de la cuenta: sus aperturas se borran.
CREATE OR REPLACE FUNCTION public.quotation_views_on_profile_erased()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    DELETE FROM public.quotation_views WHERE user_id = NEW.id;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.quotation_views_on_profile_erased() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS profiles_erased_quotation_views ON public.profiles;
CREATE TRIGGER profiles_erased_quotation_views
    AFTER UPDATE OF erased_at ON public.profiles
    FOR EACH ROW WHEN (OLD.erased_at IS NULL AND NEW.erased_at IS NOT NULL)
    EXECUTE FUNCTION public.quotation_views_on_profile_erased();

DO $$
BEGIN
    IF to_regnamespace('cron') IS NULL THEN
        RAISE NOTICE '277: sin pg_cron; la purga de aperturas no se programa.';
        RETURN;
    END IF;
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'modira-purge-quotation-views') THEN
        PERFORM cron.unschedule('modira-purge-quotation-views');
    END IF;
    PERFORM cron.schedule('modira-purge-quotation-views', '25 4 * * *', 'SELECT public.purge_expired_quotation_views()');
END $$;

-- Oposición: al registrar una solicitud de oposición se borran las aperturas del usuario.
CREATE OR REPLACE FUNCTION public.quotation_views_on_objection()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.user_id IS NOT NULL THEN
        DELETE FROM public.quotation_views WHERE user_id = NEW.user_id;
    END IF;
    RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.quotation_views_on_objection() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS data_subject_requests_quotation_views_objection ON public.data_subject_requests;
CREATE TRIGGER data_subject_requests_quotation_views_objection
    AFTER INSERT ON public.data_subject_requests
    FOR EACH ROW WHEN (NEW.request_type = 'objection')
    EXECUTE FUNCTION public.quotation_views_on_objection();

-- Solicitudes de derechos recibidas por correo (p. ej. la oposición de la información de
-- privacidad 3.3 §4.7): Dirección las registra a nombre del usuario y las consulta.
CREATE OR REPLACE FUNCTION public.register_data_subject_request_by_worker(p_email text, p_request_type text, p_details text)
RETURNS public.data_subject_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user uuid;
    v public.data_subject_requests;
BEGIN
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Acceso denegado: solo Dirección registra solicitudes de derechos' USING ERRCODE = '42501';
    END IF;
    IF p_request_type NOT IN ('access', 'rectification', 'erasure', 'restriction', 'portability', 'objection') THEN
        RAISE EXCEPTION 'Tipo de solicitud no válido';
    END IF;
    IF char_length(COALESCE(btrim(p_details), '')) > 4000 THEN RAISE EXCEPTION 'El detalle no puede superar 4.000 caracteres'; END IF;
    SELECT u.id INTO v_user FROM auth.users u WHERE lower(u.email) = lower(btrim(p_email));
    IF v_user IS NULL OR NOT EXISTS (SELECT 1 FROM public.profiles pr WHERE pr.id = v_user)
       OR EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = v_user) THEN
        RAISE EXCEPTION 'No hay ningún cliente con ese correo';
    END IF;
    INSERT INTO public.data_subject_requests (user_id, company_id, request_type, details, handled_by)
    VALUES (v_user, (SELECT company_id FROM public.profiles WHERE id = v_user), p_request_type,
            nullif(btrim(p_details), ''), auth.uid())
    RETURNING * INTO v;
    PERFORM public.log_activity('data_subject_request_registered', 'data_subject_request', v.id,
        'Solicitud de derechos registrada por Dirección', jsonb_build_object('request_type', p_request_type));
    RETURN v;
END;
$$;
REVOKE ALL ON FUNCTION public.register_data_subject_request_by_worker(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_data_subject_request_by_worker(text, text, text) TO authenticated;

COMMIT;
