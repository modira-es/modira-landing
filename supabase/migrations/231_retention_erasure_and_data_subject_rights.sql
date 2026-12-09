-- ============================================================================
-- 231 · Conservación por categorías, supresión por anonimización y derechos
-- ============================================================================
--  1. data_retention_policies: la política de conservación como dato, con su
--     plazo y base legal. La lee el equipo (y la refleja la información de
--     privacidad). Las categorías «automatic» las ejecuta la purga diaria.
--  2. purge_expired_personal_data amplía categorías con plazos legales:
--     registro de jornada (4 años, art. 34.9 ET), solicitudes de supresión
--     tramitadas (3 años, prescripción de infracciones, art. 78 LOPDGDD) y
--     aceptaciones legales de cuentas suprimidas o anónimas (6 años, art. 30
--     Código de Comercio / prescripción contractual).
--  3. anonymize_account_for_erasure: la supresión (art. 17 RGPD) ya no se
--     bloquea por tener facturas. Se conservan bloqueados solo los datos con
--     obligación legal (facturas con su fotografía fiscal, firmas y
--     aceptaciones contractuales); el resto se borra o se anonimiza, se
--     revocan accesos y queda constancia en data_erasure_log.
--  4. data_subject_requests: registro de solicitudes de derechos (acceso,
--     rectificación, supresión, oposición, limitación, portabilidad) con
--     plazo de respuesta de un mes (art. 12.3 RGPD).
--  5. export_my_personal_data: acceso y portabilidad en JSON para la
--     persona usuaria autenticada.
--  6. sync_invoice_company_on_profile_change solo toca borradores.
-- ============================================================================

-- 1. Política de conservación ------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.data_retention_policies (
  category      text PRIMARY KEY,
  description   text NOT NULL,
  retention     text NOT NULL,
  legal_basis   text NOT NULL,
  action        text NOT NULL CHECK (action IN ('delete', 'anonymize', 'keep_blocked', 'review')),
  automated     boolean NOT NULL DEFAULT false,
  updated_at    timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.data_retention_policies ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.data_retention_policies FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.data_retention_policies TO authenticated;
DROP POLICY IF EXISTS data_retention_policies_worker_select ON public.data_retention_policies;
CREATE POLICY data_retention_policies_worker_select ON public.data_retention_policies
  FOR SELECT TO authenticated USING (public.current_user_is_worker());

INSERT INTO public.data_retention_policies (category, description, retention, legal_basis, action, automated) VALUES
  ('audit_requests', 'Solicitudes de diagnóstico desde la web', '12 meses desde la última actuación', 'Medidas precontractuales; sin obligación de conservar después', 'delete', true),
  ('marketing_leads', 'Contactos comerciales que no llegaron a contratar', '24 meses desde el último contacto', 'Interés legítimo; plazo razonable de seguimiento comercial', 'delete', true),
  ('activity_log', 'Registros de actividad y seguridad de la plataforma', '12 meses', 'Seguridad del tratamiento (art. 32 RGPD)', 'delete', true),
  ('ai_conversations', 'Conversaciones con el asistente Modira AI', '90 días', 'Prestación del servicio; minimización', 'delete', true),
  ('notifications', 'Notificaciones de la plataforma', '90 días', 'Prestación del servicio; minimización', 'delete', true),
  ('marketing_attribution_events', 'Eventos de medición web anónimos', '13 meses', 'Consentimiento (cookies analíticas)', 'delete', true),
  ('hr_time_entries', 'Registro de jornada de la plantilla', '4 años desde la jornada', 'Art. 34.9 del Estatuto de los Trabajadores', 'delete', true),
  ('account_deletion_requests', 'Solicitudes de supresión ya tramitadas', '3 años desde su resolución', 'Acreditar el cumplimiento; prescripción de infracciones (art. 78 LOPDGDD)', 'delete', true),
  ('data_subject_requests', 'Solicitudes de ejercicio de derechos ya resueltas', '3 años desde su resolución', 'Acreditar el cumplimiento; prescripción de infracciones (art. 78 LOPDGDD)', 'delete', true),
  ('legal_acceptances_erased', 'Aceptaciones legales de cuentas suprimidas o de personas no registradas', '6 años desde la aceptación', 'Defensa de reclamaciones contractuales; art. 30 Código de Comercio', 'delete', true),
  ('invoices', 'Facturas emitidas con su fotografía fiscal', '6 años desde el devengo (mínimo 4 años fiscales)', 'Art. 30 Código de Comercio; arts. 66-70 Ley General Tributaria', 'keep_blocked', false),
  ('contracts_and_signatures', 'Presupuestos firmados, aceptaciones contractuales y DPA', 'Mientras dure la relación y 6 años más', 'Defensa de reclamaciones; art. 1964 Código Civil', 'keep_blocked', false),
  ('payroll_and_hr_contracts', 'Nóminas, contratos laborales y documentación de RRHH', 'Duración de la relación y 4-6 años según el documento', 'LGSS, LGT, Código de Comercio; plazos por documento a validar', 'review', false),
  ('support_tickets', 'Solicitudes de soporte del cliente', 'Mientras dure la relación contractual', 'Ejecución del contrato; se anonimizan al suprimir la cuenta', 'review', false)
ON CONFLICT (category) DO UPDATE SET
  description = EXCLUDED.description, retention = EXCLUDED.retention, legal_basis = EXCLUDED.legal_basis,
  action = EXCLUDED.action, automated = EXCLUDED.automated, updated_at = now();

-- 2. Las aceptaciones legales son inmutables salvo para la purga legal ------------
CREATE OR REPLACE FUNCTION public.protect_legal_acceptance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' AND coalesce(current_setting('modira.retention_purge', true), '') = 'on' THEN
    RETURN OLD;
  END IF;
  RAISE EXCEPTION 'El histórico de acciones legales es inmutable';
END;
$function$;

-- 3. Registro de supresiones ---------------------------------------------------------
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS erased_at timestamptz;

CREATE TABLE IF NOT EXISTS public.data_erasure_log (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id     uuid,
  subject_ref    text NOT NULL,      -- sha256 del id: permite responder sin guardar el dato
  mode           text NOT NULL CHECK (mode IN ('anonymized', 'deleted')),
  retained       jsonb NOT NULL DEFAULT '{}'::jsonb,
  removed        jsonb NOT NULL DEFAULT '{}'::jsonb,
  performed_at   timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.data_erasure_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.data_erasure_log FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.data_erasure_log TO authenticated;
DROP POLICY IF EXISTS data_erasure_log_direction_select ON public.data_erasure_log;
CREATE POLICY data_erasure_log_direction_select ON public.data_erasure_log
  FOR SELECT TO authenticated USING (public.current_worker_is_direction());

CREATE OR REPLACE FUNCTION public.anonymize_account_for_erasure(p_user_id uuid, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'auth', 'extensions', 'pg_temp'
AS $$
DECLARE
  v_profile public.profiles;
  v_email text;
  v_anon_email text := 'suprimido+' || replace(p_user_id::text, '-', '') || '@anonimo.invalid';
  v_removed jsonb := '{}'::jsonb;
  v_retained jsonb;
  v_n integer;
BEGIN
  IF p_user_id IS NULL THEN RAISE EXCEPTION 'Falta la persona usuaria'; END IF;
  IF EXISTS (SELECT 1 FROM public.workers w WHERE w.auth_user_id = p_user_id) THEN
    RAISE EXCEPTION 'Las cuentas de trabajador se gestionan por el procedimiento de RRHH';
  END IF;
  SELECT * INTO v_profile FROM public.profiles WHERE id = p_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Perfil no encontrado'; END IF;
  IF v_profile.erased_at IS NOT NULL THEN
    RETURN jsonb_build_object('ok', true, 'already_erased', true);
  END IF;
  v_email := lower(btrim(coalesce(v_profile.email, (SELECT u.email FROM auth.users u WHERE u.id = p_user_id))));

  -- Lo que se conserva bloqueado por obligación legal.
  v_retained := jsonb_build_object(
    'invoices', (SELECT count(*) FROM public.invoices WHERE user_id = p_user_id AND estado <> 'borrador'),
    'maintenance_invoices', (SELECT count(*) FROM public.maintenance_invoices WHERE user_id = p_user_id),
    'legal_acceptances', (SELECT count(*) FROM public.legal_acceptances WHERE user_id = p_user_id),
    'signed_quotations', (SELECT count(*) FROM public.quotation_signed_documents WHERE signer_user_id = p_user_id));

  -- Datos sin obligación de conservar.
  DELETE FROM public.ai_conversations WHERE user_id = p_user_id;             GET DIAGNOSTICS v_n = ROW_COUNT; v_removed := v_removed || jsonb_build_object('ai_conversations', v_n);
  DELETE FROM public.notifications WHERE user_id = p_user_id;                GET DIAGNOSTICS v_n = ROW_COUNT; v_removed := v_removed || jsonb_build_object('notifications', v_n);
  DELETE FROM public.ai_usage_reservations WHERE user_id = p_user_id;
  DELETE FROM public.ai_usage_periods WHERE user_id = p_user_id;
  DELETE FROM public.maintenance_checkout_locks WHERE user_id = p_user_id;
  DELETE FROM public.account_password_change_required WHERE user_id = p_user_id;
  IF v_email IS NOT NULL AND v_email <> '' THEN
    DELETE FROM public.audit_requests WHERE lower(btrim(email)) = v_email;   GET DIAGNOSTICS v_n = ROW_COUNT; v_removed := v_removed || jsonb_build_object('audit_requests', v_n);
    DELETE FROM public.marketing_leads l
     WHERE l.normalized_email = v_email
       AND NOT EXISTS (SELECT 1 FROM public.marketing_lead_quotations q WHERE q.lead_id = l.id)
       AND NOT EXISTS (SELECT 1 FROM public.marketing_lead_invoices i WHERE i.lead_id = l.id);
    GET DIAGNOSTICS v_n = ROW_COUNT; v_removed := v_removed || jsonb_build_object('marketing_leads', v_n);
    -- Los vinculados a presupuestos o facturas se conservan sin identificar.
    UPDATE public.marketing_leads
       SET name = NULL, email = 'lead+' || replace(id::text, '-', '') || '@anonimo.invalid', phone = NULL,
           qualification_notes = NULL, updated_at = now()
     WHERE normalized_email = v_email;
  END IF;
  UPDATE public.activity_log SET user_id = NULL, metadata = metadata - 'email' - 'ip' - 'user_agent'
   WHERE user_id = p_user_id;
  GET DIAGNOSTICS v_n = ROW_COUNT; v_removed := v_removed || jsonb_build_object('activity_log_unlinked', v_n);
  UPDATE public.support_tickets SET descripcion = '[Contenido suprimido a petición de la persona usuaria]', updated_at = now()
   WHERE user_id = p_user_id;
  GET DIAGNOSTICS v_n = ROW_COUNT; v_removed := v_removed || jsonb_build_object('support_tickets_anonymized', v_n);

  -- Perfil (la ficha de cliente se sincroniza con estos valores).
  UPDATE public.profiles
     SET nombre = 'Persona usuaria suprimida', email = v_anon_email, telefono = NULL, empresa = NULL,
         status = 'blocked', erased_at = now(), updated_at = now()
   WHERE id = p_user_id;
  -- El trigger de captación comercial reacciona al cambio de perfil: se
  -- elimina el contacto que haya podido crear con la dirección anónima.
  DELETE FROM public.marketing_leads WHERE normalized_email = v_anon_email;
  UPDATE public.clients SET nombre = 'Persona usuaria suprimida', email = NULL, telefono = NULL, updated_at = now()
   WHERE profile_id = p_user_id;

  -- Identidad y accesos.
  DELETE FROM auth.mfa_factors WHERE user_id = p_user_id;
  DELETE FROM auth.sessions WHERE user_id = p_user_id;
  DELETE FROM auth.identities WHERE user_id = p_user_id;
  UPDATE auth.users
     SET email = v_anon_email, phone = NULL,
         raw_user_meta_data = '{}'::jsonb,
         encrypted_password = extensions.crypt(gen_random_uuid()::text || clock_timestamp()::text, extensions.gen_salt('bf')),
         banned_until = 'infinity', updated_at = now()
   WHERE id = p_user_id;

  INSERT INTO public.data_erasure_log (request_id, subject_ref, mode, retained, removed)
  VALUES (p_request_id, encode(extensions.digest(convert_to(p_user_id::text, 'UTF8'), 'sha256'), 'hex'),
          'anonymized', v_retained, v_removed);

  RETURN jsonb_build_object('ok', true, 'retained', v_retained, 'removed', v_removed);
END;
$$;
REVOKE ALL ON FUNCTION public.anonymize_account_for_erasure(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.anonymize_account_for_erasure(uuid, uuid) TO service_role;

-- 4. Solicitudes de derechos -----------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.data_subject_requests (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  company_id    uuid,
  request_type  text NOT NULL CHECK (request_type IN ('access','rectification','erasure','restriction','portability','objection')),
  details       text CHECK (details IS NULL OR length(details) <= 4000),
  status        text NOT NULL DEFAULT 'received' CHECK (status IN ('received','in_progress','resolved','rejected')),
  received_at   timestamptz NOT NULL DEFAULT now(),
  due_at        timestamptz NOT NULL DEFAULT (now() + interval '1 month'),
  resolved_at   timestamptz,
  resolution    text CHECK (resolution IS NULL OR length(resolution) <= 4000),
  handled_by    uuid
);
ALTER TABLE public.data_subject_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.data_subject_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.data_subject_requests TO authenticated;
DROP POLICY IF EXISTS dsr_own_select ON public.data_subject_requests;
CREATE POLICY dsr_own_select ON public.data_subject_requests
  FOR SELECT TO authenticated USING (user_id = auth.uid() AND NOT public.current_user_is_worker_account());
DROP POLICY IF EXISTS dsr_direction_select ON public.data_subject_requests;
CREATE POLICY dsr_direction_select ON public.data_subject_requests
  FOR SELECT TO authenticated USING (public.current_worker_is_direction());

CREATE OR REPLACE FUNCTION public.submit_data_subject_request(p_request_type text, p_details text DEFAULT NULL)
RETURNS public.data_subject_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE v public.data_subject_requests;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Usuario no autenticado' USING ERRCODE = '42501'; END IF;
  PERFORM public.enforce_security_rate_limit('dsr:' || auth.uid()::text, 5, 86400);
  INSERT INTO public.data_subject_requests (user_id, company_id, request_type, details)
  VALUES (auth.uid(), (SELECT company_id FROM public.profiles WHERE id = auth.uid()), p_request_type, nullif(btrim(p_details), ''))
  RETURNING * INTO v;
  RETURN v;
END;
$$;
REVOKE ALL ON FUNCTION public.submit_data_subject_request(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_data_subject_request(text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.resolve_data_subject_request(p_request_id uuid, p_status text, p_resolution text)
RETURNS public.data_subject_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE v public.data_subject_requests;
BEGIN
  IF NOT public.current_worker_is_direction() THEN
    RAISE EXCEPTION 'Solo Dirección gestiona las solicitudes de derechos' USING ERRCODE = '42501';
  END IF;
  IF p_status NOT IN ('in_progress','resolved','rejected') THEN RAISE EXCEPTION 'Estado no válido'; END IF;
  IF p_status IN ('resolved','rejected') AND nullif(btrim(p_resolution), '') IS NULL THEN
    RAISE EXCEPTION 'Indica la respuesta dada a la persona interesada';
  END IF;
  UPDATE public.data_subject_requests
     SET status = p_status, resolution = nullif(btrim(p_resolution), ''), handled_by = auth.uid(),
         resolved_at = CASE WHEN p_status IN ('resolved','rejected') THEN now() ELSE NULL END
   WHERE id = p_request_id
  RETURNING * INTO v;
  IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud no encontrada'; END IF;
  RETURN v;
END;
$$;
REVOKE ALL ON FUNCTION public.resolve_data_subject_request(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_data_subject_request(uuid, text, text) TO authenticated;

-- 5. Acceso y portabilidad --------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.export_my_personal_data()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL OR NOT public.current_user_is_active() THEN
    RAISE EXCEPTION 'Usuario no autenticado o cuenta no activa' USING ERRCODE = '42501';
  END IF;
  RETURN jsonb_build_object(
    'generated_at', now(),
    'format', 'modira-personal-data-export/1',
    'profile', (SELECT to_jsonb(p) - 'id' FROM public.profiles p WHERE p.id = v_uid),
    'company', (SELECT jsonb_build_object('name', coalesce(c.legal_name, c.company_name), 'tax_id', c.cif_vat,
                        'address', c.address, 'postal_code', c.postal_code, 'city', c.city, 'country', c.country)
                  FROM public.companies c JOIN public.profiles p ON p.company_id = c.id WHERE p.id = v_uid),
    'projects', (SELECT coalesce(jsonb_agg(jsonb_build_object('name', nombre, 'status', estado, 'created_at', created_at)), '[]')
                   FROM public.projects WHERE user_id = v_uid),
    'quotations', (SELECT coalesce(jsonb_agg(jsonb_build_object('number', numero_presupuesto, 'status', estado, 'created_at', created_at)), '[]')
                     FROM public.quotations WHERE user_id = v_uid),
    'invoices', (SELECT coalesce(jsonb_agg(jsonb_build_object('number', numero_factura, 'status', estado, 'issued_at', fecha_emision, 'total', monto)), '[]')
                   FROM public.invoices WHERE user_id = v_uid AND estado <> 'borrador'),
    'support_tickets', (SELECT coalesce(jsonb_agg(jsonb_build_object('title', titulo, 'description', descripcion, 'status', estado, 'created_at', created_at)), '[]')
                          FROM public.support_tickets WHERE user_id = v_uid),
    'legal_acceptances', (SELECT coalesce(jsonb_agg(jsonb_build_object('document', ld.document_type, 'version', ld.version,
                                   'action', la.action_type, 'at', la.accepted_at, 'context', la.context)), '[]')
                            FROM public.legal_acceptances la JOIN public.legal_documents ld ON ld.id = la.document_id
                           WHERE la.user_id = v_uid),
    'data_subject_requests', (SELECT coalesce(jsonb_agg(jsonb_build_object('type', request_type, 'status', status, 'received_at', received_at)), '[]')
                                FROM public.data_subject_requests WHERE user_id = v_uid)
  );
END;
$$;
REVOKE ALL ON FUNCTION public.export_my_personal_data() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.export_my_personal_data() TO authenticated;

-- 6. Purga diaria ampliada ---------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.purge_expired_personal_data()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v jsonb := '{}'::jsonb;
  v_n integer;
BEGIN
  DELETE FROM public.audit_requests
   WHERE coalesce(updated_at, created_at) < now() - interval '12 months';
  GET DIAGNOSTICS v_n = ROW_COUNT; v := v || jsonb_build_object('audit_requests', v_n);

  WITH old AS (SELECT id FROM public.activity_log WHERE created_at < now() - interval '12 months' ORDER BY created_at LIMIT 20000)
  DELETE FROM public.activity_log a USING old WHERE a.id = old.id;
  GET DIAGNOSTICS v_n = ROW_COUNT; v := v || jsonb_build_object('activity_log', v_n);

  DELETE FROM public.marketing_leads l
   WHERE l.status <> 'customer' AND l.client_id IS NULL AND l.company_id IS NULL AND l.converted_at IS NULL
     AND greatest(coalesce(l.last_seen_at, l.created_at), coalesce(l.updated_at, l.created_at)) < now() - interval '24 months'
     AND NOT EXISTS (SELECT 1 FROM public.marketing_lead_quotations q WHERE q.lead_id = l.id)
     AND NOT EXISTS (SELECT 1 FROM public.marketing_lead_invoices i WHERE i.lead_id = l.id);
  GET DIAGNOSTICS v_n = ROW_COUNT; v := v || jsonb_build_object('marketing_leads', v_n);

  DELETE FROM public.hr_time_entry_revisions r
   USING public.hr_time_entries e
   WHERE r.entry_id = e.id AND e.work_date < (current_date - interval '4 years');
  DELETE FROM public.hr_time_entries WHERE work_date < (current_date - interval '4 years');
  GET DIAGNOSTICS v_n = ROW_COUNT; v := v || jsonb_build_object('hr_time_entries', v_n);

  DELETE FROM public.account_deletion_requests
   WHERE status IN ('completed', 'rejected') AND coalesce(reviewed_at, requested_at) < now() - interval '3 years';
  GET DIAGNOSTICS v_n = ROW_COUNT; v := v || jsonb_build_object('account_deletion_requests', v_n);

  DELETE FROM public.data_subject_requests
   WHERE status IN ('resolved', 'rejected') AND resolved_at < now() - interval '3 years';
  GET DIAGNOSTICS v_n = ROW_COUNT; v := v || jsonb_build_object('data_subject_requests', v_n);

  PERFORM set_config('modira.retention_purge', 'on', true);
  DELETE FROM public.legal_acceptances la
   WHERE la.accepted_at < now() - interval '6 years'
     AND (la.user_id IS NULL OR EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = la.user_id AND p.erased_at IS NOT NULL));
  GET DIAGNOSTICS v_n = ROW_COUNT; v := v || jsonb_build_object('legal_acceptances_erased', v_n);
  PERFORM set_config('modira.retention_purge', 'off', true);

  RETURN v;
END;
$function$;
REVOKE ALL ON FUNCTION public.purge_expired_personal_data() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.purge_expired_personal_data() TO service_role;

-- 7. Sincronización de empresa solo en borradores ------------------------------------------
CREATE OR REPLACE FUNCTION public.sync_invoice_company_on_profile_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF NEW.company_id IS NOT NULL THEN
    UPDATE public.invoices
       SET company_id = NEW.company_id, updated_at = CURRENT_TIMESTAMP
     WHERE user_id = NEW.id AND company_id IS NULL AND estado = 'borrador';
  END IF;
  RETURN NEW;
END;
$function$;
