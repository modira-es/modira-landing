-- ============================================================
-- 209 · Fechas de presupuesto y política de MFA (auditoría 2026-12-01)
--
--  * Un presupuesto no puede vencer antes de emitirse (S-40, hallado en
--    las pruebas de entradas maliciosas).
--  * Dirección puede exigir MFA a todos los trabajadores desde la BD
--    (security_settings.require_mfa_for_workers, migración 208). Para no
--    bloquearse a sí misma, solo puede activarlo con su sesión en aal2.
-- ============================================================

BEGIN;

ALTER TABLE public.quotations DROP CONSTRAINT IF EXISTS quotations_validez_after_emision;
ALTER TABLE public.quotations
    ADD CONSTRAINT quotations_validez_after_emision
    CHECK (fecha_validez IS NULL OR fecha_emision IS NULL OR fecha_validez >= fecha_emision) NOT VALID;
ALTER TABLE public.quotations VALIDATE CONSTRAINT quotations_validez_after_emision;

CREATE OR REPLACE FUNCTION public.set_require_mfa_for_workers(p_required BOOLEAN)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF p_required IS NULL THEN
        RAISE EXCEPTION 'Indica si la verificación en dos pasos es obligatoria' USING ERRCODE = '22023';
    END IF;
    IF NOT public.current_worker_is_direction() THEN
        RAISE EXCEPTION 'Solo Dirección puede cambiar esta política' USING ERRCODE = '42501';
    END IF;
    IF coalesce(auth.jwt() ->> 'aal', 'aal1') <> 'aal2' THEN
        RAISE EXCEPTION 'Activa y verifica primero tu propia verificación en dos pasos' USING ERRCODE = '42501';
    END IF;

    UPDATE public.security_settings
    SET require_mfa_for_workers = p_required, updated_at = now()
    WHERE id;

    INSERT INTO public.security_audit_log (actor_user_id, db_role, action, target_table, target_id, new_data)
    VALUES (auth.uid(), current_user, 'UPDATE', 'security_settings', 'require_mfa_for_workers',
            jsonb_build_object('require_mfa_for_workers', p_required));

    RETURN p_required;
END;
$$;
REVOKE ALL ON FUNCTION public.set_require_mfa_for_workers(BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_require_mfa_for_workers(BOOLEAN) TO authenticated;

COMMIT;
