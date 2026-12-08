-- ============================================================================
-- 228 · MFA obligatoria para TODAS las cuentas de trabajador
-- ============================================================================
-- Hasta ahora la exigencia dependía de security_settings.require_mfa_for_workers
-- (desactivada). Desde esta migración:
--  * Toda cuenta con fila en workers (cualquier rol, incluida Dirección) necesita
--    una sesión aal2 (TOTP verificado). Sin ella current_session_security_block()
--    devuelve 'mfa_enrollment_required' o 'mfa_challenge_required', y como
--    current_user_is_worker() exige que no haya bloqueo, TODA la RLS de
--    trabajadores, las comprobaciones de permisos y las RPC quedan cerradas.
--    Las Edge Functions con service_role consultan la misma puerta
--    (_shared/session_gate.ts).
--  * El ajuste deja de poder desactivarse (CHECK + RPC que rechaza false).
--  * reset_worker_mfa: Dirección (en aal2) puede retirar los factores de otro
--    trabajador que pierda su app; se cierran sus sesiones y deberá volver a
--    configurar el MFA en su siguiente acceso. Queda auditado.
-- ============================================================================

UPDATE public.security_settings SET require_mfa_for_workers = TRUE, updated_at = now() WHERE id;
ALTER TABLE public.security_settings ALTER COLUMN require_mfa_for_workers SET DEFAULT TRUE;
ALTER TABLE public.security_settings DROP CONSTRAINT IF EXISTS security_settings_worker_mfa_mandatory;
ALTER TABLE public.security_settings
  ADD CONSTRAINT security_settings_worker_mfa_mandatory CHECK (require_mfa_for_workers);

CREATE OR REPLACE FUNCTION public.current_session_security_block()
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_uid UUID := auth.uid();
  v_aal TEXT;
  v_key TEXT;
  v_res TEXT;
BEGIN
  IF v_uid IS NULL THEN
    RETURN NULL;
  END IF;
  v_aal := coalesce(auth.jwt() ->> 'aal', 'aal1');
  v_key := v_uid::text || '|' || v_aal;
  IF current_setting('modira.ssb_key', true) = v_key THEN
    RETURN nullif(current_setting('modira.ssb_val', true), '-');
  END IF;

  v_res := CASE
    WHEN EXISTS (SELECT 1 FROM public.account_password_change_required r WHERE r.user_id = v_uid)
      THEN 'password_change_required'
    WHEN v_aal <> 'aal2' AND EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id = v_uid AND f.status = 'verified')
      THEN 'mfa_challenge_required'
    -- Obligatoria para cualquier cuenta de trabajador, activa o no.
    WHEN v_aal <> 'aal2' AND EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = v_uid)
      THEN 'mfa_enrollment_required'
    ELSE NULL
  END;

  PERFORM set_config('modira.ssb_key', v_key, true);
  PERFORM set_config('modira.ssb_val', coalesce(v_res, '-'), true);
  RETURN v_res;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_current_session_security_status()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
  SELECT jsonb_build_object(
    'block', public.current_session_security_block(),
    'aal', coalesce(auth.jwt() ->> 'aal', 'aal1'),
    'mfa_verified_factors', (SELECT count(*) FROM auth.mfa_factors f WHERE f.user_id = auth.uid() AND f.status = 'verified'),
    'mfa_required_for_workers', TRUE,
    'mfa_required_for_me', EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = auth.uid())
  )
  WHERE auth.uid() IS NOT NULL;
$function$;

-- Ya no se puede desactivar.
CREATE OR REPLACE FUNCTION public.set_require_mfa_for_workers(p_required boolean)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
  IF p_required IS DISTINCT FROM TRUE THEN
    RAISE EXCEPTION 'La verificación en dos pasos es obligatoria para todos los trabajadores y no puede desactivarse.'
      USING ERRCODE = '42501';
  END IF;
  RETURN TRUE;
END;
$function$;
REVOKE ALL ON FUNCTION public.set_require_mfa_for_workers(boolean) FROM PUBLIC, anon;

-- Recuperación: Dirección retira los factores de otro trabajador.
CREATE OR REPLACE FUNCTION public.reset_worker_mfa(p_worker_auth_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'auth', 'pg_temp'
AS $function$
DECLARE
  v_actor UUID := auth.uid();
  v_factors INTEGER;
  v_sessions INTEGER;
BEGIN
  IF v_actor IS NULL OR NOT public.current_worker_is_direction() THEN
    RAISE EXCEPTION 'Solo Dirección, con la verificación en dos pasos completada, puede restablecer el MFA de un trabajador.'
      USING ERRCODE = '42501';
  END IF;
  IF p_worker_auth_user_id IS NULL OR p_worker_auth_user_id = v_actor THEN
    RAISE EXCEPTION 'No puedes restablecer tu propio MFA desde aquí.' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = p_worker_auth_user_id) THEN
    RAISE EXCEPTION 'La cuenta indicada no es de un trabajador.';
  END IF;

  PERFORM public.enforce_security_rate_limit('reset_worker_mfa:' || v_actor::text, 10, 3600);

  DELETE FROM auth.mfa_factors WHERE user_id = p_worker_auth_user_id;
  GET DIAGNOSTICS v_factors = ROW_COUNT;
  DELETE FROM auth.sessions WHERE user_id = p_worker_auth_user_id;
  GET DIAGNOSTICS v_sessions = ROW_COUNT;

  INSERT INTO public.activity_log (user_id, action, resource_type, resource_id, description, metadata)
  VALUES (v_actor, 'worker_mfa_reset', 'worker', p_worker_auth_user_id,
          'Dirección restableció la verificación en dos pasos de un trabajador',
          jsonb_build_object('factors_removed', v_factors, 'sessions_revoked', v_sessions));

  RETURN jsonb_build_object('ok', TRUE, 'factors_removed', v_factors, 'sessions_revoked', v_sessions);
END;
$function$;
REVOKE ALL ON FUNCTION public.reset_worker_mfa(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reset_worker_mfa(uuid) TO authenticated;
