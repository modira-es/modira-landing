-- =========================================================
-- 1. TABLA DE DECLARACIONES DE MAYORIA DE EDAD
-- =========================================================

CREATE TABLE IF NOT EXISTS public.age_declarations (
    user_id UUID PRIMARY KEY
        REFERENCES auth.users(id)
        ON DELETE CASCADE,

    declared_at TIMESTAMPTZ NOT NULL
        DEFAULT clock_timestamp(),

    declaration_text TEXT NOT NULL
        DEFAULT 'Declaro que soy mayor de edad.',

    declaration_version TEXT NOT NULL
        DEFAULT '1.0',

    CONSTRAINT age_declarations_text_not_empty
        CHECK (length(btrim(declaration_text)) > 0),

    CONSTRAINT age_declarations_version_not_empty
        CHECK (length(btrim(declaration_version)) > 0)
);

COMMENT ON TABLE public.age_declarations IS
    'Registro de declaraciones de mayoria de edad realizadas durante el registro de usuarios.';

COMMENT ON COLUMN public.age_declarations.declared_at IS
    'Fecha y hora de la declaracion, generada por PostgreSQL.';

-- =========================================================
-- 2. SEGURIDAD DE LA TABLA
-- =========================================================

ALTER TABLE public.age_declarations ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.age_declarations
FROM PUBLIC, anon, authenticated;

-- =========================================================
-- 3. IMPEDIR MODIFICACIONES Y ELIMINACIONES
-- =========================================================

CREATE OR REPLACE FUNCTION public.prevent_age_declaration_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
    RAISE EXCEPTION
        'Las declaraciones de mayoria de edad no pueden modificarse ni eliminarse mediante la aplicacion.';
END;
$$;

DROP TRIGGER IF EXISTS age_declarations_immutable
ON public.age_declarations;

CREATE TRIGGER age_declarations_immutable
BEFORE UPDATE OR DELETE
ON public.age_declarations
FOR EACH ROW
EXECUTE FUNCTION public.prevent_age_declaration_mutation();