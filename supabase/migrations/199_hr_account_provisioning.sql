-- ============================================================
-- 199 — Recursos Humanos también da de alta trabajadores
--
-- Contexto
--   Las migraciones 194/195 limitaban el alta de cuentas
--   (/employee/accounts, Edge Function create-user-account) a
--   Dirección. Ahora Recursos Humanos también puede dar de alta
--   trabajadores, con estos límites, comprobados en la base de datos:
--
--   - Permiso nuevo hr.accounts.create (rol human_resources y
--     Dirección). El alcance se calcula con
--     account_provisioning_actor_scope(): 'direction', 'hr' o NULL.
--   - Con alcance 'hr' solo se crean cuentas de TRABAJADOR (nunca de
--     cliente: RRHH no tiene acceso a datos de clientes).
--   - Con alcance 'hr' solo se asignan roles activos que:
--       * no sean `direction`;
--       * no contengan permisos hr.* ni system.* (RRHH no puede crear
--         otra cuenta de RRHH ni de administración: separación de
--         funciones, p. ej. para no gestionar su propia ficha);
--       * solo contengan permisos que quien da de alta ya posee (misma
--         regla que guard_worker_role_assignment_grant).
--     Hoy eso equivale al rol `employee`; Dirección añade después los
--     roles operativos que correspondan.
--   - El registro de altas que ve RRHH se limita a cuentas de
--     trabajador.
--
-- Qué NO cambia
--   - Dirección conserva exactamente el alcance anterior (clientes y
--     trabajadores con cualquier rol activo).
--   - La cuenta sigue naciendo en pending_legal; la propia persona
--     acepta los documentos legales.
--   - Firmas de provision_account, get_account_provisioning_roles y
--     get_account_provisioning_log: sin cambios (la Edge Function y la
--     app siguen llamándolas igual).
-- ============================================================

BEGIN;

-- ------------------------------------------------------------
-- 1. PERMISO
-- ------------------------------------------------------------

INSERT INTO public.worker_permissions (code, resource, action, description)
SELECT 'hr.accounts.create', 'hr.accounts', 'create',
       'Dar de alta cuentas de trabajador (sin roles de Dirección, RRHH ni sistema)'
WHERE NOT EXISTS (
    SELECT 1 FROM public.worker_permissions p WHERE p.code = 'hr.accounts.create'
);

INSERT INTO public.worker_role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM public.worker_roles r
JOIN public.worker_permissions p
    ON p.code = 'hr.accounts.create'
WHERE r.code IN ('human_resources', 'direction')
  AND NOT EXISTS (
      SELECT 1 FROM public.worker_role_permissions rp
      WHERE rp.role_id = r.id AND rp.permission_id = p.id
  );


-- ------------------------------------------------------------
-- 2. HELPERS INTERNOS (solo service_role / otras funciones)
-- ------------------------------------------------------------

-- Mismo criterio que current_worker_has_permission(), para un usuario
-- dado (la Edge Function llama con service_role: auth.uid() es NULL).
CREATE OR REPLACE FUNCTION public.account_provisioning_user_has_permission(
    p_user_id UUID,
    p_permission_code TEXT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT p_user_id IS NOT NULL
       AND p_permission_code IS NOT NULL
       AND EXISTS (
           SELECT 1
           FROM public.workers w
           JOIN public.profiles pr
               ON pr.id = w.auth_user_id
           JOIN public.worker_role_assignments wra
               ON wra.worker_auth_user_id = w.auth_user_id
           JOIN public.worker_roles wr
               ON wr.id = wra.role_id
           JOIN public.worker_role_permissions wrp
               ON wrp.role_id = wr.id
           JOIN public.worker_permissions wp
               ON wp.id = wrp.permission_id
           WHERE w.auth_user_id = p_user_id
             AND w.is_active = TRUE
             AND pr.status = 'active'
             AND wr.is_active = TRUE
             AND wp.code = LOWER(BTRIM(p_permission_code))
       );
$function$;

REVOKE ALL ON FUNCTION public.account_provisioning_user_has_permission(UUID, TEXT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.account_provisioning_user_has_permission(UUID, TEXT)
    TO service_role;


-- 'direction' | 'hr' | NULL
CREATE OR REPLACE FUNCTION public.account_provisioning_actor_scope(
    p_user_id UUID
)
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT CASE
        WHEN p_user_id IS NULL THEN NULL
        WHEN public.account_provisioning_actor_is_direction(p_user_id) THEN 'direction'
        WHEN public.account_provisioning_user_has_permission(p_user_id, 'hr.accounts.create') THEN 'hr'
        ELSE NULL
    END;
$function$;

REVOKE ALL ON FUNCTION public.account_provisioning_actor_scope(UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.account_provisioning_actor_scope(UUID)
    TO service_role;


-- ¿Puede este actor, con este alcance, asignar este rol?
CREATE OR REPLACE FUNCTION public.account_provisioning_role_allowed(
    p_actor_user_id UUID,
    p_scope TEXT,
    p_role_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.worker_roles r
        WHERE r.id = p_role_id
          AND r.is_active = TRUE
          AND (
              p_scope = 'direction'
              OR (
                  p_scope = 'hr'
                  AND r.code <> 'direction'
                  AND NOT EXISTS (
                      SELECT 1
                      FROM public.worker_role_permissions rp
                      JOIN public.worker_permissions p
                          ON p.id = rp.permission_id
                      WHERE rp.role_id = r.id
                        AND (
                            p.code LIKE 'hr.%'
                            OR p.code LIKE 'system.%'
                            OR NOT public.account_provisioning_user_has_permission(p_actor_user_id, p.code)
                        )
                  )
              )
          )
    );
$function$;

REVOKE ALL ON FUNCTION public.account_provisioning_role_allowed(UUID, TEXT, UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.account_provisioning_role_allowed(UUID, TEXT, UUID)
    TO service_role;


-- ------------------------------------------------------------
-- 3. ALCANCE DEL USUARIO ACTUAL (app y Edge Function con su JWT)
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_account_provisioning_scope()
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT CASE
        WHEN auth.uid() IS NULL THEN NULL
        WHEN NOT public.current_user_is_worker() THEN NULL
        ELSE public.account_provisioning_actor_scope(auth.uid())
    END;
$function$;

REVOKE ALL ON FUNCTION public.get_account_provisioning_scope()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_account_provisioning_scope()
    TO authenticated;


-- ------------------------------------------------------------
-- 4. COMPLETAR EL ALTA (solo service_role) — sustituye a 194
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.provision_account(
    p_actor_user_id UUID,
    p_user_id UUID,
    p_account_type TEXT,
    p_display_name TEXT,
    p_role_codes TEXT[] DEFAULT '{}'::TEXT[]
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_profile public.profiles;
    v_type TEXT := LOWER(BTRIM(COALESCE(p_account_type, '')));
    v_display_name TEXT := NULLIF(BTRIM(COALESCE(p_display_name, '')), '');
    v_codes TEXT[];
    v_found INTEGER;
    v_log_id UUID;
    v_scope TEXT;
BEGIN

    IF p_actor_user_id IS NULL OR p_user_id IS NULL THEN
        RAISE EXCEPTION 'Faltan el usuario que da de alta o la cuenta nueva'
            USING ERRCODE = '22023';
    END IF;

    IF p_actor_user_id = p_user_id THEN
        RAISE EXCEPTION 'No puedes darte de alta a ti mismo'
            USING ERRCODE = '42501';
    END IF;

    -- Autorización: Dirección, o RRHH con hr.accounts.create.
    v_scope := public.account_provisioning_actor_scope(p_actor_user_id);

    IF v_scope IS NULL THEN
        RAISE EXCEPTION 'No tienes permiso para dar de alta cuentas'
            USING ERRCODE = '42501';
    END IF;

    IF v_type NOT IN ('client', 'worker') THEN
        RAISE EXCEPTION 'Tipo de cuenta no válido'
            USING ERRCODE = '22023';
    END IF;

    IF v_scope = 'hr' AND v_type <> 'worker' THEN
        RAISE EXCEPTION 'Recursos Humanos solo puede dar de alta trabajadores'
            USING ERRCODE = '42501';
    END IF;

    SELECT *
    INTO v_profile
    FROM public.profiles
    WHERE id = p_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No se ha encontrado el perfil de la cuenta nueva'
            USING ERRCODE = '22023';
    END IF;

    IF v_profile.status <> 'pending_legal' THEN
        RAISE EXCEPTION 'La cuenta no está pendiente de activación'
            USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.account_provisioning_log l
        WHERE l.created_user_id = p_user_id
    ) THEN
        RAISE EXCEPTION 'Esta cuenta ya se dio de alta'
            USING ERRCODE = '22023';
    END IF;

    IF v_type = 'client' THEN

        IF v_profile.company_id IS NULL THEN
            RAISE EXCEPTION 'La cuenta de cliente no tiene empresa asociada'
                USING ERRCODE = '22023';
        END IF;

        v_codes := '{}'::TEXT[];

    ELSE

        IF EXISTS (
            SELECT 1
            FROM public.workers w
            WHERE w.auth_user_id = p_user_id
        ) THEN
            RAISE EXCEPTION 'La cuenta ya es un trabajador'
                USING ERRCODE = '22023';
        END IF;

        SELECT COALESCE(array_agg(DISTINCT c ORDER BY c), '{}'::TEXT[])
        INTO v_codes
        FROM (
            SELECT LOWER(BTRIM(code)) AS c
            FROM unnest(COALESCE(p_role_codes, '{}'::TEXT[])) AS code
        ) s
        WHERE c <> '';

        IF cardinality(v_codes) = 0 THEN
            RAISE EXCEPTION 'Asigna al menos un rol al trabajador'
                USING ERRCODE = '22023';
        END IF;

        IF cardinality(v_codes) > 20 THEN
            RAISE EXCEPTION 'Demasiados roles'
                USING ERRCODE = '22023';
        END IF;

        SELECT COUNT(*)
        INTO v_found
        FROM public.worker_roles r
        WHERE r.code = ANY (v_codes)
          AND public.account_provisioning_role_allowed(p_actor_user_id, v_scope, r.id);

        IF v_found <> cardinality(v_codes) THEN
            RAISE EXCEPTION 'Algún rol no existe, está desactivado o no puedes asignarlo'
                USING ERRCODE = '42501';
        END IF;

        INSERT INTO public.workers (
            auth_user_id,
            display_name,
            is_active
        )
        VALUES (
            p_user_id,
            LEFT(COALESCE(v_display_name, v_profile.nombre), 120),
            TRUE
        );

        INSERT INTO public.worker_role_assignments (
            worker_auth_user_id,
            role_id
        )
        SELECT
            p_user_id,
            r.id
        FROM public.worker_roles r
        WHERE r.code = ANY (v_codes)
          AND r.is_active = TRUE
        ON CONFLICT (worker_auth_user_id, role_id) DO NOTHING;

    END IF;

    INSERT INTO public.account_provisioning_log (
        created_user_id,
        created_by,
        account_type,
        role_codes,
        company_id,
        age_declared_by_creator
    )
    VALUES (
        p_user_id,
        p_actor_user_id,
        v_type,
        v_codes,
        CASE WHEN v_type = 'client' THEN v_profile.company_id END,
        TRUE
    )
    RETURNING id
    INTO v_log_id;

    RETURN v_log_id;

END;
$function$;

REVOKE ALL ON FUNCTION public.provision_account(UUID, UUID, TEXT, TEXT, TEXT[])
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.provision_account(UUID, UUID, TEXT, TEXT, TEXT[])
    TO service_role;


-- ------------------------------------------------------------
-- 5. LECTURAS (misma firma que 194)
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_account_provisioning_log(
    p_limit INTEGER DEFAULT 25
)
RETURNS TABLE (
    id UUID,
    created_at TIMESTAMPTZ,
    account_type TEXT,
    created_user_id UUID,
    account_name TEXT,
    account_email TEXT,
    account_status TEXT,
    company_name TEXT,
    role_codes TEXT[],
    role_names TEXT[],
    created_by_name TEXT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_scope TEXT;
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Authentication required'
            USING ERRCODE = '42501';
    END IF;

    v_scope := public.get_account_provisioning_scope();

    IF v_scope IS NULL THEN
        RAISE EXCEPTION 'No tienes permiso para consultar las altas de cuentas'
            USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT
        l.id,
        l.created_at,
        l.account_type,
        l.created_user_id,
        p.nombre::TEXT,
        p.email::TEXT,
        p.status::TEXT,
        c.company_name::TEXT,
        l.role_codes,
        ARRAY(
            SELECT r.name
            FROM public.worker_roles r
            WHERE r.code = ANY (l.role_codes)
            ORDER BY r.name
        )::TEXT[],
        COALESCE(NULLIF(BTRIM(cw.display_name), ''), cp.nombre)::TEXT
    FROM public.account_provisioning_log l
    LEFT JOIN public.profiles p
        ON p.id = l.created_user_id
    LEFT JOIN public.companies c
        ON c.id = l.company_id
    LEFT JOIN public.profiles cp
        ON cp.id = l.created_by
    LEFT JOIN public.workers cw
        ON cw.auth_user_id = l.created_by
    WHERE v_scope = 'direction'
       OR l.account_type = 'worker'
    ORDER BY l.created_at DESC
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 25), 1), 100);

END;
$function$;

REVOKE ALL ON FUNCTION public.get_account_provisioning_log(INTEGER)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_account_provisioning_log(INTEGER)
    TO authenticated;


CREATE OR REPLACE FUNCTION public.get_account_provisioning_roles()
RETURNS TABLE (
    role_code TEXT,
    role_name TEXT,
    role_description TEXT,
    is_system_role BOOLEAN
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_scope TEXT;
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Authentication required'
            USING ERRCODE = '42501';
    END IF;

    v_scope := public.get_account_provisioning_scope();

    IF v_scope IS NULL THEN
        RAISE EXCEPTION 'No tienes permiso para dar de alta cuentas'
            USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT
        r.code,
        r.name,
        r.description,
        r.is_system_role
    FROM public.worker_roles r
    WHERE public.account_provisioning_role_allowed(auth.uid(), v_scope, r.id)
    ORDER BY r.is_system_role DESC, r.name;

END;
$function$;

REVOKE ALL ON FUNCTION public.get_account_provisioning_roles()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_account_provisioning_roles()
    TO authenticated;

COMMIT;
