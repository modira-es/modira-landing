CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_empresa TEXT;
    v_company_id UUID;
    v_company_code TEXT;
BEGIN
    -- =====================================================
    -- 1. VALIDAR LA DECLARACION DE MAYORIA DE EDAD
    -- =====================================================

    IF COALESCE(
        NEW.raw_user_meta_data->>'age_confirmed',
        'false'
    ) <> 'true' THEN
        RAISE EXCEPTION
            'Debes declarar que eres mayor de edad para crear una cuenta.';
    END IF;

    -- =====================================================
    -- 2. REGISTRAR LA DECLARACION EN LA BASE DE DATOS
    -- =====================================================

    INSERT INTO public.age_declarations (
        user_id
    )
    VALUES (
        NEW.id
    );

    -- =====================================================
    -- 3. CONSERVAR LA LOGICA ACTUAL DE EMPRESAS
    -- =====================================================

    v_empresa :=
        NULLIF(
            TRIM(
                COALESCE(
                    NEW.raw_user_meta_data->>'empresa',
                    ''
                )
            ),
            ''
        );

    IF v_empresa IS NOT NULL THEN
        v_company_code :=
            'CLI-' ||
            UPPER(
                REPLACE(
                    gen_random_uuid()::TEXT,
                    '-',
                    ''
                )
            );

        INSERT INTO public.companies (
            company_code,
            company_name,
            legal_name,
            created_by
        )
        VALUES (
            v_company_code,
            LEFT(v_empresa, 200),
            LEFT(v_empresa, 200),
            NEW.id
        )
        RETURNING id
        INTO v_company_id;
    END IF;

    -- =====================================================
    -- 4. CONSERVAR LA CREACION ACTUAL DEL PERFIL
    -- =====================================================

    INSERT INTO public.profiles (
        id,
        nombre,
        empresa,
        company_id,
        rol,
        email,
        status
    )
    VALUES (
        NEW.id,
        COALESCE(
            NULLIF(
                TRIM(
                    NEW.raw_user_meta_data->>'nombre'
                ),
                ''
            ),
            NULLIF(
                TRIM(
                    NEW.raw_user_meta_data->>'name'
                ),
                ''
            ),
            NEW.email,
            'Usuario'
        ),
        v_empresa,
        v_company_id,
        'user',
        NEW.email,
        'pending_legal'
    )
    ON CONFLICT (id)
    DO UPDATE
    SET
        nombre = EXCLUDED.nombre,
        empresa = EXCLUDED.empresa,
        company_id = EXCLUDED.company_id,
        email = EXCLUDED.email;

    RETURN NEW;
END;
$$;

ALTER FUNCTION public.handle_new_user()
OWNER TO postgres;