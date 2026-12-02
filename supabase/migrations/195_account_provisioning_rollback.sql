-- ============================================================
-- 195 — Deshacer un alta de cuenta incompleta (complemento de 194)
--
-- La Edge Function create-user-account crea primero el usuario de
-- Auth (handle_new_user crea perfil y, para clientes, empresa) y
-- después llama a provision_account. Si ese segundo paso falla, debe
-- deshacer el alta. service_role no tiene DELETE sobre companies ni
-- SELECT sobre worker_roles (endurecimiento previo, se mantiene), así
-- que la limpieza de datos públicos se hace con esta función acotada:
--
--   discard_failed_account_provisioning(p_user_id)
--     - Solo service_role.
--     - Solo actúa si la cuenta NO figura en account_provisioning_log
--       (es decir, el alta no se completó), su perfil sigue en
--       pending_legal y el usuario se creó hace menos de una hora.
--     - Borra la empresa que creó handle_new_user para esa cuenta
--       (created_by = usuario) si ningún otro perfil la usa; sus filas
--       de clients se eliminan en cascada (FK existente).
--     - Borra el origen de marketing «registration» de ese perfil y el
--       lead solo si se quedó sin ningún otro origen y nació en esa
--       misma hora (un lead previo con el mismo correo se conserva).
--   El usuario de Auth lo elimina después la Edge Function con
--   auth.admin.deleteUser (cascada: perfil, declaración de edad,
--   trabajador y roles).
--
-- La comprobación de roles previa a crear el usuario se hace con el
-- JWT de Dirección mediante get_account_provisioning_roles() (194);
-- no cambia ningún permiso de service_role.
-- ============================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.discard_failed_account_provisioning(
    p_user_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_created_at TIMESTAMPTZ;
    v_lead_ids UUID[];
BEGIN

    IF p_user_id IS NULL THEN
        RETURN;
    END IF;

    -- Un alta completada nunca se deshace por esta vía.
    IF EXISTS (
        SELECT 1
        FROM public.account_provisioning_log l
        WHERE l.created_user_id = p_user_id
    ) THEN
        RAISE EXCEPTION 'El alta de esta cuenta ya se completó'
            USING ERRCODE = '42501';
    END IF;

    SELECT u.created_at
    INTO v_created_at
    FROM auth.users u
    WHERE u.id = p_user_id;

    IF v_created_at IS NULL
       OR v_created_at < clock_timestamp() - INTERVAL '1 hour' THEN
        RAISE EXCEPTION 'Solo se puede deshacer un alta recién creada'
            USING ERRCODE = '42501';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.profiles p
        WHERE p.id = p_user_id
          AND p.status <> 'pending_legal'
    ) THEN
        RAISE EXCEPTION 'La cuenta ya está activa'
            USING ERRCODE = '42501';
    END IF;

    -- Empresa creada por handle_new_user para esta cuenta.
    DELETE FROM public.companies c
    WHERE c.created_by = p_user_id
      AND NOT EXISTS (
          SELECT 1
          FROM public.profiles p
          WHERE p.company_id = c.id
            AND p.id <> p_user_id
      );

    -- Origen de marketing creado por el perfil de esta cuenta.
    WITH removed AS (
        DELETE FROM public.marketing_lead_sources s
        WHERE s.source_type = 'registration'
          AND s.source_record_id::TEXT = p_user_id::TEXT
        RETURNING s.lead_id
    )
    SELECT COALESCE(array_agg(DISTINCT lead_id), '{}'::UUID[])
    INTO v_lead_ids
    FROM removed;

    DELETE FROM public.marketing_leads ml
    WHERE ml.id = ANY (v_lead_ids)
      AND ml.first_seen_at >= v_created_at - INTERVAL '1 minute'
      AND NOT EXISTS (
          SELECT 1
          FROM public.marketing_lead_sources s
          WHERE s.lead_id = ml.id
      );

END;
$function$;

REVOKE ALL ON FUNCTION public.discard_failed_account_provisioning(UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.discard_failed_account_provisioning(UUID)
    TO service_role;

COMMIT;
