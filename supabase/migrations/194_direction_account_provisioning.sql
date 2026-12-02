-- ============================================================
-- 194 — Alta de cuentas (clientes y trabajadores) desde Dirección
--
-- Contexto
--   El área de empleados (modira-employee, /employee/accounts) permite
--   a un trabajador con el rol `direction` crear cuentas nuevas de
--   cliente o de trabajador. La creación del usuario de Auth exige
--   service_role, así que la hace la Edge Function
--   `create-user-account`; esta migración aporta la parte de base de
--   datos:
--
--   1. account_provisioning_log: trazabilidad de quién dio de alta a
--      quién, cuándo y con qué tipo de cuenta y roles. Sin datos
--      personales (correo/nombre se leen de profiles mientras la cuenta
--      exista), para no conservarlos tras una baja de cuenta.
--   2. account_provisioning_actor_is_direction(uuid): comprobación
--      interna de Dirección para un usuario concreto (la Edge Function
--      llama con service_role, donde auth.uid() es NULL).
--   3. provision_account(...): solo service_role. Revalida al actor,
--      crea el trabajador y sus roles (si es una cuenta de trabajador)
--      y registra el alta, todo en una transacción.
--   4. get_account_provisioning_log(int) y
--      get_account_provisioning_roles(): lectura para Dirección
--      (current_worker_is_direction()).
--   5. get_current_worker_onboarding_status(): permite al login de
--      empleados detectar a un trabajador recién dado de alta que aún
--      debe aceptar las Condiciones de Uso y la Información de
--      Privacidad (perfil pending_legal). Solo informa sobre la propia
--      cuenta.
--
-- Qué NO cambia
--   - handle_new_user (migración 180) sigue igual: la Edge Function
--     envía age_confirmed = 'true' porque quien da de alta declara,
--     con una casilla obligatoria, que la persona es mayor de edad.
--   - La cuenta nace en pending_legal como cualquier registro. La
--     activación sigue exigiendo que la propia persona acepte los
--     documentos legales (complete_registration_legal_requirements y
--     el trigger guard_profile_activation_requires_terms). No se crean
--     aceptaciones legales en nombre de nadie.
--   - assign_worker_role, guard_worker_role_assignment_grant, RLS de
--     workers/profiles: sin cambios.
-- ============================================================

BEGIN;

-- ------------------------------------------------------------
-- 1. REGISTRO DE ALTAS
-- ------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.account_provisioning_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    created_user_id UUID
        REFERENCES auth.users(id) ON DELETE SET NULL,
    created_by UUID
        REFERENCES auth.users(id) ON DELETE SET NULL,
    account_type TEXT NOT NULL
        CHECK (account_type IN ('client', 'worker')),
    role_codes TEXT[] NOT NULL DEFAULT '{}'::TEXT[],
    company_id UUID
        REFERENCES public.companies(id) ON DELETE SET NULL,
    age_declared_by_creator BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

COMMENT ON TABLE public.account_provisioning_log IS
    'Altas de cuentas hechas por Dirección desde el área de empleados (migración 194). Sin datos personales.';

CREATE INDEX IF NOT EXISTS idx_account_provisioning_log_created_at
    ON public.account_provisioning_log (created_at DESC);

CREATE INDEX IF NOT EXISTS idx_account_provisioning_log_created_user
    ON public.account_provisioning_log (created_user_id);

-- Solo se accede mediante las funciones SECURITY DEFINER de abajo.
ALTER TABLE public.account_provisioning_log ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.account_provisioning_log FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.account_provisioning_log TO service_role;


-- ------------------------------------------------------------
-- 2. ¿EL ACTOR ES DIRECCIÓN? (uso interno)
-- ------------------------------------------------------------
-- Mismo criterio que current_worker_is_direction() (trabajador activo,
-- perfil activo y rol `direction` activo asignado), pero para un
-- usuario dado en lugar de auth.uid().

CREATE OR REPLACE FUNCTION public.account_provisioning_actor_is_direction(
    p_user_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.workers w
        JOIN public.profiles p
            ON p.id = w.auth_user_id
        JOIN public.worker_role_assignments wra
            ON wra.worker_auth_user_id = w.auth_user_id
        JOIN public.worker_roles r
            ON r.id = wra.role_id
        WHERE w.auth_user_id = p_user_id
          AND w.is_active = TRUE
          AND p.status = 'active'
          AND r.code = 'direction'
          AND r.is_active = TRUE
    );
$function$;

REVOKE ALL ON FUNCTION public.account_provisioning_actor_is_direction(UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.account_provisioning_actor_is_direction(UUID)
    TO service_role;


-- ------------------------------------------------------------
-- 3. COMPLETAR EL ALTA (solo service_role)
-- ------------------------------------------------------------
-- La Edge Function create-user-account la llama justo después de
-- crear el usuario de Auth (handle_new_user ya ha creado el perfil y,
-- para clientes, la empresa). Si falla, la Edge Function elimina el
-- usuario recién creado.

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
BEGIN

    IF p_actor_user_id IS NULL OR p_user_id IS NULL THEN
        RAISE EXCEPTION 'Faltan el usuario que da de alta o la cuenta nueva'
            USING ERRCODE = '22023';
    END IF;

    IF p_actor_user_id = p_user_id THEN
        RAISE EXCEPTION 'No puedes darte de alta a ti mismo'
            USING ERRCODE = '42501';
    END IF;

    -- Autorización: solo Dirección.
    IF NOT public.account_provisioning_actor_is_direction(p_actor_user_id) THEN
        RAISE EXCEPTION 'Solo Dirección puede dar de alta cuentas'
            USING ERRCODE = '42501';
    END IF;

    IF v_type NOT IN ('client', 'worker') THEN
        RAISE EXCEPTION 'Tipo de cuenta no válido'
            USING ERRCODE = '22023';
    END IF;

    -- El perfil lo crea handle_new_user al insertar el usuario de Auth.
    SELECT *
    INTO v_profile
    FROM public.profiles
    WHERE id = p_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No se ha encontrado el perfil de la cuenta nueva'
            USING ERRCODE = '22023';
    END IF;

    -- Solo cuentas recién creadas (aún sin aceptar los documentos legales).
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
          AND r.is_active = TRUE;

        IF v_found <> cardinality(v_codes) THEN
            RAISE EXCEPTION 'Algún rol no existe o está desactivado'
                USING ERRCODE = '22023';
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
-- 4. LECTURA PARA DIRECCIÓN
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
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Authentication required'
            USING ERRCODE = '42501';
    END IF;

    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección puede consultar las altas de cuentas'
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
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Authentication required'
            USING ERRCODE = '42501';
    END IF;

    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección puede dar de alta cuentas'
            USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT
        r.code,
        r.name,
        r.description,
        r.is_system_role
    FROM public.worker_roles r
    WHERE r.is_active = TRUE
    ORDER BY r.is_system_role DESC, r.name;

END;
$function$;

REVOKE ALL ON FUNCTION public.get_account_provisioning_roles()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_account_provisioning_roles()
    TO authenticated;


-- ------------------------------------------------------------
-- 5. ESTADO DE ACTIVACIÓN DEL PROPIO TRABAJADOR
-- ------------------------------------------------------------
-- Devuelve 'pending_legal' solo si la cuenta autenticada es un
-- trabajador activo cuyo perfil aún no ha aceptado los documentos
-- legales; en cualquier otro caso, NULL. No revela nada de terceros.

CREATE OR REPLACE FUNCTION public.get_current_worker_onboarding_status()
RETURNS TEXT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
    SELECT CASE
        WHEN EXISTS (
            SELECT 1
            FROM public.workers w
            JOIN public.profiles p
                ON p.id = w.auth_user_id
            WHERE w.auth_user_id = auth.uid()
              AND w.is_active = TRUE
              AND p.status = 'pending_legal'
        )
        THEN 'pending_legal'
        ELSE NULL
    END;
$function$;

REVOKE ALL ON FUNCTION public.get_current_worker_onboarding_status()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_current_worker_onboarding_status()
    TO authenticated;

COMMIT;
