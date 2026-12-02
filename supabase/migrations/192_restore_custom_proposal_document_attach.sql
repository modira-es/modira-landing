-- ============================================================
-- 192 — Restaurar attach_maintenance_custom_proposal_document
--
-- R2-2 (segunda revisión): la migración 108 sustituyó el cuerpo de
-- esta RPC por un esqueleto que
--   * empezaba con require_current_worker_permission(), que depende de
--     auth.uid(); la RPC solo la ejecuta service_role (Edge Function
--     maintenance-stripe), donde auth.uid() es NULL => fallaba siempre;
--   * insertaba en columnas inexistentes (uploaded_by) y omitía
--     version (NOT NULL), y había perdido la validación de ruta,
--     objeto de Storage, tamaño, estado de la propuesta, versionado,
--     publicación y evento de auditoría de la migración 086.
-- Se restaura la lógica de la 086 y la autorización se hace sobre el
-- trabajador indicado (p_worker_id), que la Edge Function obtiene del
-- JWT verificado: debe estar activo, con perfil activo, y tener el
-- permiso maintenance_proposals.update mediante un rol activo.
-- La RPC sigue siendo exclusiva de service_role.
-- ============================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.attach_maintenance_custom_proposal_document(
    p_proposal_id uuid,
    p_document_path text,
    p_document_sha256 text,
    p_worker_id uuid
)
RETURNS public.maintenance_custom_proposal_documents
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $function$
DECLARE
    v_proposal public.maintenance_custom_proposals;
    v_object storage.objects;
    v_document public.maintenance_custom_proposal_documents;
    v_hash TEXT;
    v_version INTEGER;
    v_worker_auth_user_id UUID;
BEGIN

    IF p_worker_id IS NULL THEN
        RAISE EXCEPTION 'worker_id es obligatorio';
    END IF;

    -- p_worker_id = workers.id. document_uploaded_by y actor_id usan
    -- el usuario de Auth.
    SELECT w.auth_user_id
    INTO v_worker_auth_user_id
    FROM public.workers w
    JOIN public.profiles pr ON pr.id = w.auth_user_id
    WHERE w.id = p_worker_id
      AND w.is_active = TRUE
      AND pr.status = 'active';

    IF v_worker_auth_user_id IS NULL THEN
        RAISE EXCEPTION 'El trabajador indicado no está activo';
    END IF;

    -- Mismo permiso que exige la Edge Function antes de llamar a la RPC.
    IF NOT EXISTS (
        SELECT 1
        FROM public.worker_role_assignments wra
        JOIN public.worker_roles r ON r.id = wra.role_id AND r.is_active = TRUE
        JOIN public.worker_role_permissions rp ON rp.role_id = r.id
        JOIN public.worker_permissions p ON p.id = rp.permission_id
        WHERE wra.worker_auth_user_id = v_worker_auth_user_id
          AND p.code = 'maintenance_proposals.update'
    ) THEN
        RAISE EXCEPTION 'Acceso denegado: falta el permiso maintenance_proposals.update'
            USING ERRCODE = '42501';
    END IF;

    v_hash := LOWER(BTRIM(COALESCE(p_document_sha256, '')));

    IF v_hash !~ '^[0-9a-f]{64}$' THEN
        RAISE EXCEPTION 'El SHA-256 del documento no es válido';
    END IF;

    SELECT *
    INTO v_proposal
    FROM public.maintenance_custom_proposals
    WHERE id = p_proposal_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La propuesta personalizada no existe';
    END IF;

    IF v_proposal.status NOT IN ('submitted', 'in_review', 'clarification_requested') THEN
        RAISE EXCEPTION 'No se puede asociar un nuevo PDF en el estado actual de la propuesta';
    END IF;

    IF p_document_path IS NULL OR BTRIM(p_document_path) = '' THEN
        RAISE EXCEPTION 'La ruta del documento es obligatoria';
    END IF;

    -- Ruta: <proposal_id>/<nombre>.pdf
    IF p_document_path !~ ('^' || p_proposal_id::TEXT || '/[^/]+\.pdf$') THEN
        RAISE EXCEPTION 'La ruta del PDF no corresponde a la propuesta';
    END IF;

    SELECT *
    INTO v_object
    FROM storage.objects
    WHERE bucket_id = 'maintenance-proposals'
      AND name = p_document_path;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'El PDF no existe en el bucket maintenance-proposals';
    END IF;

    IF LOWER(COALESCE(v_object.metadata->>'mimetype', '')) <> 'application/pdf' THEN
        RAISE EXCEPTION 'El documento de respuesta debe ser un PDF';
    END IF;

    IF COALESCE((v_object.metadata->>'size')::BIGINT, 0) > 20971520 THEN
        RAISE EXCEPTION 'El PDF supera el límite de 20 MiB';
    END IF;

    PERFORM public.enforce_security_rate_limit(
        'maintenance_proposal_document_attach:' || p_worker_id::TEXT,
        40,
        3600
    );

    SELECT COALESCE(MAX(version), 0) + 1
    INTO v_version
    FROM public.maintenance_custom_proposal_documents
    WHERE proposal_id = v_proposal.id;

    -- Solo un documento publicado a la vez.
    UPDATE public.maintenance_custom_proposal_documents
    SET published_at = NULL
    WHERE proposal_id = v_proposal.id
      AND published_at IS NOT NULL;

    INSERT INTO public.maintenance_custom_proposal_documents (
        proposal_id,
        version,
        document_path,
        document_mime_type,
        document_file_size,
        document_sha256,
        document_uploaded_at,
        document_uploaded_by,
        published_at
    )
    VALUES (
        v_proposal.id,
        v_version,
        BTRIM(p_document_path),
        'application/pdf',
        NULLIF((v_object.metadata->>'size')::BIGINT, 0),
        v_hash,
        CURRENT_TIMESTAMP,
        v_worker_auth_user_id,
        CURRENT_TIMESTAMP
    )
    RETURNING * INTO v_document;

    UPDATE public.maintenance_custom_proposals
    SET
        current_document_id = v_document.id,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = v_proposal.id;

    INSERT INTO public.maintenance_custom_proposal_events (
        proposal_id,
        actor_id,
        actor_type,
        event_type,
        notes,
        metadata
    )
    VALUES (
        v_proposal.id,
        v_worker_auth_user_id,
        'worker',
        'document_uploaded',
        'Modira ha asociado un nuevo PDF de respuesta a la propuesta.',
        jsonb_build_object(
            'document_id', v_document.id,
            'document_version', v_document.version,
            'document_sha256', v_document.document_sha256
        )
    );

    RETURN v_document;

END;
$function$;

REVOKE ALL ON FUNCTION public.attach_maintenance_custom_proposal_document(uuid, text, text, uuid)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.attach_maintenance_custom_proposal_document(uuid, text, text, uuid)
    TO service_role;

COMMIT;
