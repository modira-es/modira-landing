-- ============================================================================
-- 227 · Documentos legales v2 (corpus completo) y publicación desde el SQL editor
-- ============================================================================
-- 1. Nuevos tipos: legal_notice, ai_usage, data_processing_agreement.
-- 2. publish_legal_document_version admite TODOS los tipos. Es la forma de
--    cambiar un texto legal: la tabla es inmutable (trigger
--    legal_documents_identity_immutable), así que cada cambio es una versión
--    nueva con su hash, y la anterior queda cerrada como evidencia. La web
--    (www.modira.es/legal/*) lee la versión vigente en cada visita.
--      SELECT public.publish_legal_document_version(
--        'privacy_information', '2.1', 'Información de privacidad', $t$...$t$);
-- 3. Cada usuario puede leer las versiones que él mismo aceptó (art. 27-28
--    LSSI-CE: acceso al contrato archivado), aunque ya no estén vigentes.
-- 4. record_contract_legal_acceptance: evidencia de aceptación de las
--    Condiciones de contratación y del Acuerdo de encargo al firmar un
--    presupuesto (antes la firma no registraba las condiciones generales).
-- 5. Plazos de conservación prometidos en la Información de privacidad 2.0:
--    diagnósticos 12 meses, registros de actividad 12 meses y contactos
--    comerciales sin contratación 24 meses (purga diaria con pg_cron).
-- 6. Versión del consentimiento de cookies 2026-12 (la política cambia la
--    información de las métricas propias: se vuelve a preguntar).
-- 7. Publicación de las versiones 2.0 (DPA 1.0) de los 10 documentos.
-- ============================================================================

-- 1. Tipos admitidos ---------------------------------------------------------
ALTER TABLE public.legal_documents DROP CONSTRAINT IF EXISTS legal_documents_type_check;
ALTER TABLE public.legal_documents ADD CONSTRAINT legal_documents_type_check CHECK (
  document_type = ANY (ARRAY[
    'legal_notice', 'privacy_information', 'cookie_policy', 'terms_of_use',
    'contract_terms', 'audit_terms', 'maintenance_contract_terms',
    'maintenance_specific_conditions', 'data_processing_agreement', 'ai_usage'
  ]::text[])
);

-- 2. Publicación para todos los tipos ----------------------------------------
CREATE OR REPLACE FUNCTION public.publish_legal_document_version(
  p_document_type text,
  p_version text,
  p_title text,
  p_content text,
  p_effective_from timestamp with time zone DEFAULT now()
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_document_id UUID;
  v_now TIMESTAMPTZ := clock_timestamp();
  v_content_hash TEXT;
BEGIN
  IF p_document_type IS NULL OR p_document_type NOT IN (
    'legal_notice', 'privacy_information', 'cookie_policy', 'terms_of_use',
    'contract_terms', 'audit_terms', 'maintenance_contract_terms',
    'maintenance_specific_conditions', 'data_processing_agreement', 'ai_usage'
  ) THEN
    RAISE EXCEPTION 'Tipo de documento no permitido: %', p_document_type;
  END IF;
  IF p_version IS NULL OR BTRIM(p_version) = '' THEN
    RAISE EXCEPTION 'La versión del documento es obligatoria';
  END IF;
  IF p_title IS NULL OR BTRIM(p_title) = '' THEN
    RAISE EXCEPTION 'El título del documento es obligatorio';
  END IF;
  IF p_content IS NULL OR BTRIM(p_content) = '' THEN
    RAISE EXCEPTION 'El contenido del documento es obligatorio';
  END IF;
  IF p_effective_from IS NULL THEN
    RAISE EXCEPTION 'La fecha de entrada en vigor es obligatoria';
  END IF;
  -- Publica de inmediato: una fecha futura dejaría el tipo sin versión vigente
  -- (registro, diagnóstico y mantenimiento exigen una) hasta esa fecha.
  IF p_effective_from > v_now THEN
    RAISE EXCEPTION 'La publicación debe entrar en vigor ahora o en una fecha pasada.';
  END IF;

  -- Mismo bloqueo que record_maintenance_legal_acceptances.
  PERFORM pg_advisory_xact_lock(hashtextextended('legal-document-publish:' || p_document_type, 0));

  IF EXISTS (
    SELECT 1 FROM public.legal_documents ld
    WHERE ld.document_type = p_document_type AND ld.version = BTRIM(p_version)
  ) THEN
    RAISE EXCEPTION 'La versión % ya existe para el documento %', p_version, p_document_type;
  END IF;

  v_content_hash := encode(extensions.digest(convert_to(p_content, 'UTF8'), 'sha256'), 'hex');

  UPDATE public.legal_documents
  SET is_current = FALSE,
      effective_until = CASE
        WHEN effective_until IS NULL OR effective_until > p_effective_from THEN p_effective_from
        ELSE effective_until
      END
  WHERE document_type = p_document_type AND is_current = TRUE;

  INSERT INTO public.legal_documents (
    document_type, version, title, content, content_hash, effective_from, effective_until, is_current
  ) VALUES (
    p_document_type, BTRIM(p_version), BTRIM(p_title), p_content, v_content_hash, p_effective_from, NULL, TRUE
  ) RETURNING id INTO v_document_id;

  RETURN v_document_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.publish_legal_document_version(text, text, text, text, timestamp with time zone) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.publish_legal_document_version(text, text, text, text, timestamp with time zone) TO service_role;

-- 3. Lectura de las versiones aceptadas por el propio usuario -----------------
DROP POLICY IF EXISTS legal_documents_accepted_select ON public.legal_documents;
CREATE POLICY legal_documents_accepted_select ON public.legal_documents
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.legal_acceptances la
      WHERE la.document_id = legal_documents.id
        AND la.user_id = (SELECT auth.uid())
    )
  );

-- 4. Aceptación de condiciones al firmar un presupuesto -----------------------
CREATE OR REPLACE FUNCTION public.record_contract_legal_acceptance(
  p_quotation_id uuid,
  p_contract_terms_accepted boolean,
  p_dpa_accepted boolean
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_user_id UUID := auth.uid();
  v_quotation public.quotations;
  v_owner UUID;
  v_company_id UUID;
  v_now TIMESTAMPTZ;
  v_ip TEXT;
  v_user_agent TEXT;
  v_doc RECORD;
  v_result JSONB := '[]'::jsonb;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Usuario no autenticado' USING ERRCODE = '42501';
  END IF;
  IF NOT public.current_user_is_active() THEN
    RAISE EXCEPTION 'La cuenta no está activa' USING ERRCODE = '42501';
  END IF;
  IF p_contract_terms_accepted IS NOT TRUE THEN
    RAISE EXCEPTION 'Debes aceptar las condiciones generales de contratación';
  END IF;
  IF p_dpa_accepted IS NOT TRUE THEN
    RAISE EXCEPTION 'Debes aceptar el acuerdo de encargo del tratamiento de datos';
  END IF;

  SELECT * INTO v_quotation FROM public.quotations WHERE id = p_quotation_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Presupuesto no encontrado';
  END IF;

  -- Solo la persona responsable del proyecto puede aceptar el presupuesto.
  SELECT p.user_id, p.company_id INTO v_owner, v_company_id
  FROM public.projects p WHERE p.id = v_quotation.project_id;
  IF v_owner IS DISTINCT FROM v_user_id THEN
    RAISE EXCEPTION 'Solo el responsable del proyecto puede aceptar este presupuesto' USING ERRCODE = '42501';
  END IF;
  IF LOWER(TRIM(COALESCE(v_quotation.estado, ''))) IN ('aceptado', 'rechazado', 'cancelado', 'anulado') THEN
    RAISE EXCEPTION 'Este presupuesto ya no admite aceptación';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('legal-document-publish:contract_terms', 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('legal-document-publish:data_processing_agreement', 0));
  v_now := clock_timestamp();
  v_ip := LEFT(NULLIF(BTRIM(public.observed_request_ip()), ''), 200);
  v_user_agent := LEFT(NULLIF(BTRIM(public.observed_request_user_agent()), ''), 2000);

  FOR v_doc IN
    SELECT ld.id, ld.document_type, ld.version, ld.content_hash
    FROM public.legal_documents ld
    WHERE ld.document_type IN ('contract_terms', 'data_processing_agreement')
      AND ld.is_current = TRUE
      AND ld.effective_from <= v_now
      AND (ld.effective_until IS NULL OR ld.effective_until > v_now)
  LOOP
    -- Idempotente: un reintento del mismo presupuesto con la misma versión no duplica.
    IF NOT EXISTS (
      SELECT 1 FROM public.legal_acceptances la
      WHERE la.user_id = v_user_id
        AND la.document_id = v_doc.id
        AND la.context = 'quotation_acceptance'
        AND la.metadata ->> 'quotation_id' = p_quotation_id::text
    ) THEN
      INSERT INTO public.legal_acceptances (
        user_id, company_id, document_id, action_type, accepted_at, ip, user_agent,
        context, source, document_hash, metadata
      ) VALUES (
        v_user_id, COALESCE(v_company_id, v_quotation.company_id), v_doc.id, 'accepted', v_now, v_ip, v_user_agent,
        'quotation_acceptance', 'client_portal', v_doc.content_hash,
        jsonb_build_object(
          'quotation_id', p_quotation_id,
          'quotation_version', v_quotation.quotation_version,
          'document_type', v_doc.document_type,
          'document_version', v_doc.version
        )
      );
    END IF;
    v_result := v_result || jsonb_build_object('document_type', v_doc.document_type, 'version', v_doc.version, 'content_hash', v_doc.content_hash);
  END LOOP;

  IF jsonb_array_length(v_result) <> 2 THEN
    RAISE EXCEPTION 'No existen condiciones de contratación o acuerdo de encargo vigentes';
  END IF;

  RETURN jsonb_build_object('ok', TRUE, 'documents', v_result);
END;
$function$;

REVOKE ALL ON FUNCTION public.record_contract_legal_acceptance(uuid, boolean, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_contract_legal_acceptance(uuid, boolean, boolean) TO authenticated, service_role;

-- 5. Plazos de conservación ---------------------------------------------------
CREATE OR REPLACE FUNCTION public.purge_expired_personal_data()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_audits INTEGER;
  v_activity INTEGER;
  v_leads INTEGER;
BEGIN
  -- Diagnósticos: 12 meses desde la última actuación.
  DELETE FROM public.audit_requests
  WHERE COALESCE(updated_at, created_at) < now() - INTERVAL '12 months';
  GET DIAGNOSTICS v_audits = ROW_COUNT;

  -- Registros de actividad: 12 meses (por lotes para no bloquear).
  WITH old AS (
    SELECT id FROM public.activity_log
    WHERE created_at < now() - INTERVAL '12 months'
    ORDER BY created_at
    LIMIT 20000
  )
  DELETE FROM public.activity_log a USING old WHERE a.id = old.id;
  GET DIAGNOSTICS v_activity = ROW_COUNT;

  -- Contactos comerciales que no llegaron a contratar: 24 meses desde el último contacto.
  DELETE FROM public.marketing_leads l
  WHERE l.status <> 'customer'
    AND l.client_id IS NULL
    AND l.company_id IS NULL
    AND l.converted_at IS NULL
    AND GREATEST(COALESCE(l.last_seen_at, l.created_at), COALESCE(l.updated_at, l.created_at)) < now() - INTERVAL '24 months'
    AND NOT EXISTS (SELECT 1 FROM public.marketing_lead_quotations q WHERE q.lead_id = l.id)
    AND NOT EXISTS (SELECT 1 FROM public.marketing_lead_invoices i WHERE i.lead_id = l.id);
  GET DIAGNOSTICS v_leads = ROW_COUNT;

  RETURN jsonb_build_object('audit_requests', v_audits, 'activity_log', v_activity, 'marketing_leads', v_leads);
END;
$function$;

REVOKE ALL ON FUNCTION public.purge_expired_personal_data() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.purge_expired_personal_data() TO service_role;

DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'modira-purge-expired-personal-data') THEN
    PERFORM cron.unschedule('modira-purge-expired-personal-data');
  END IF;
  PERFORM cron.schedule('modira-purge-expired-personal-data', '50 3 * * *', 'SELECT public.purge_expired_personal_data();');
END;
$cron$;

-- 6. Versión del consentimiento de cookies -----------------------------------
CREATE OR REPLACE FUNCTION public.record_cookie_consent(p_analytics boolean)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  -- Debe coincidir con COOKIE_POLICY_VERSION de la web (src/lib/config.ts).
  v_policy_version CONSTANT TEXT := '2026-12';
  v_consent_id UUID;
  v_ip TEXT;
BEGIN
  IF p_analytics IS NULL THEN
    RAISE EXCEPTION 'Decisión de cookies no válida.';
  END IF;
  -- Límite por IP observada (solo su hash en la clave) y techo global.
  v_ip := public.observed_request_ip();
  IF v_ip IS NOT NULL THEN
    PERFORM public.enforce_security_rate_limit(
      'cookie_consent:ip:' || encode(extensions.digest(convert_to(v_ip, 'UTF8'), 'sha256'), 'hex'),
      30, 3600
    );
  END IF;
  PERFORM public.enforce_security_rate_limit('cookie_consent:global', 1000, 3600);
  INSERT INTO public.cookie_consents (analytics, policy_version)
  VALUES (p_analytics, v_policy_version)
  RETURNING id INTO v_consent_id;
  RETURN v_consent_id;
END;
$function$;

-- 7. Publicación del corpus ----------------------------------------------------
SELECT public.publish_legal_document_version(
  'legal_notice',
  '2.0',
  'Aviso legal',
  $legal$# Aviso legal

## 1. Titular del sitio web
En cumplimiento del artículo 10 de la Ley 34/2002, de 11 de julio, de Servicios de la Sociedad de la Información y de Comercio Electrónico (LSSI-CE), se informa de los datos identificativos del titular de este sitio web:
| Dato | Información |
| Titular | Adrián Modino Merino, empresario individual (trabajador autónomo) |
| Nombre comercial | MODIRA |
| NIF | 06641212P |
| Domicilio | Calle Lisboa 25, 28670 Villaviciosa de Odón (Madrid), España |
| Correo electrónico | info@modira.es |
| Sitio web | https://www.modira.es |
| Actividad | Servicios de consultoría, implantación y mantenimiento de automatizaciones y software para empresas |
El titular ejerce su actividad como persona física, por lo que no está inscrito en el Registro Mercantil. La actividad no requiere autorización administrativa previa ni colegiación profesional.
En este documento, «MODIRA» se refiere al titular identificado en este apartado.

## 2. Objeto
Este aviso legal regula el acceso y la navegación por el sitio web www.modira.es (el «sitio web»). El sitio web informa sobre los servicios de MODIRA, permite solicitar un diagnóstico gratuito, conversar con el asistente de inteligencia artificial Modira AI y acceder al Área de Cliente.
La contratación de servicios, el uso del Área de Cliente y el tratamiento de datos personales se rigen además por los documentos específicos publicados en el apartado «Legal» del sitio web:
- Términos de uso del sitio web y del Área de Cliente.
- Condiciones generales de contratación de proyectos.
- Condiciones generales del servicio de mantenimiento Modira Care y condiciones particulares de sus planes.
- Condiciones del diagnóstico gratuito.
- Información de privacidad, política de cookies y uso de inteligencia artificial.
- Acuerdo de encargo del tratamiento de datos.

## 3. Destinatarios
Los servicios de MODIRA se dirigen a empresas, profesionales y autónomos que actúan en el marco de su actividad empresarial o profesional. El contenido informativo del sitio web puede consultarlo cualquier persona.

## 4. Condiciones de acceso y uso
El acceso al sitio web es gratuito y no requiere registro, salvo el Área de Cliente. Quien navega por el sitio web se compromete a:
- usarlo de forma lícita, diligente y conforme a este aviso legal;
- no introducir virus, código malicioso ni realizar acciones que dañen, sobrecarguen o impidan su funcionamiento normal;
- no intentar acceder a áreas restringidas, sistemas o datos de MODIRA o de terceros sin autorización;
- no usar formularios, el asistente Modira AI ni otros canales para enviar contenido ilícito, ofensivo, publicidad no solicitada o datos de terceros sin legitimación;
- no extraer de forma automatizada y masiva el contenido del sitio web con fines distintos de la indexación por buscadores.
MODIRA aplica medidas técnicas de protección (límites de uso, verificación anti-bots y bloqueo de peticiones abusivas) y puede impedir el acceso a quien incumpla estas condiciones.

## 5. Información publicada y precios
La información del sitio web sobre servicios, casos de uso, plazos y ejemplos es orientativa. Los ejemplos de automatizaciones y datos de demostración se identifican como tales y no describen resultados de clientes concretos.
Los precios de los planes de mantenimiento Modira Care se publican con el IVA incluido. Los proyectos de implantación se presupuestan de forma individual después del diagnóstico. El precio, el alcance y las condiciones vinculantes son los que figuran en el presupuesto o en el proceso de contratación que el cliente acepta.

## 6. Propiedad intelectual e industrial
Los textos, diseños, logotipos, la marca MODIRA, las imágenes, el código del sitio web y el resto de contenidos propios son titularidad de MODIRA o se usan con licencia. Se permite su visualización y la impresión o descarga puntual para uso personal o interno de la empresa. Queda prohibida su reproducción, distribución, comunicación pública o transformación con fines comerciales sin autorización escrita.
Las marcas y nombres de terceros que aparecen en el sitio web (por ejemplo, herramientas con las que MODIRA trabaja) pertenecen a sus titulares y se citan solo con fines descriptivos. Su mención no implica relación comercial ni patrocinio.
Los derechos sobre los trabajos desarrollados para cada cliente se regulan en las Condiciones generales de contratación de proyectos.

## 7. Enlaces
El sitio web puede contener enlaces a sitios de terceros (por ejemplo, redes sociales). MODIRA no controla esos sitios y no responde de sus contenidos, de su disponibilidad ni de sus políticas de privacidad. Si MODIRA tiene conocimiento efectivo de que un enlace remite a contenido ilícito, lo retirará con diligencia, conforme al artículo 17 de la LSSI-CE.
Quien desee enlazar al sitio web puede hacerlo a la página de inicio o a páginas concretas, siempre que no reproduzca su contenido, no sugiera una relación inexistente con MODIRA y no lo haga desde sitios con contenido ilícito.

## 8. Responsabilidad
MODIRA procura que el sitio web esté disponible y que su información sea exacta y actual, pero no garantiza la ausencia de interrupciones, errores o desactualizaciones puntuales. MODIRA no responde de los daños derivados de:
- interrupciones por mantenimiento, fallos técnicos o causas ajenas a su control razonable;
- el uso de la información orientativa del sitio web para tomar decisiones sin contratar un servicio;
- las respuestas del asistente Modira AI, que tienen carácter informativo (ver el documento «Uso de inteligencia artificial»);
- el uso indebido del sitio web por terceros.
Nada de lo anterior limita la responsabilidad que no pueda limitarse conforme a la ley.

## 9. Protección de datos y cookies
Los datos personales que se recogen a través del sitio web se tratan según la Información de privacidad. El uso de cookies y tecnologías similares se explica en la Política de cookies. Las cookies analíticas solo se activan si las aceptas y puedes cambiar tu elección en cualquier momento desde «Configurar cookies», al pie de cualquier página.

## 10. Accesibilidad
MODIRA diseña el sitio web siguiendo las pautas WCAG 2.2 de nivel AA como referencia. Si encuentras una barrera de accesibilidad, escríbenos a info@modira.es indicando la página y el problema, y te ofreceremos la información por otra vía mientras lo corregimos.

## 11. Comunicaciones
Puedes contactar con MODIRA en info@modira.es. Las comunicaciones comerciales por medios electrónicos solo se envían con tu consentimiento o cuando la ley lo permite (artículo 21 de la LSSI-CE), y siempre incluyen una forma sencilla de darse de baja.

## 12. Modificaciones
MODIRA puede actualizar este aviso legal para adaptarlo a cambios legales, técnicos o de sus servicios. La versión vigente es la publicada en esta página, con su número de versión, fecha de entrada en vigor y huella digital (SHA-256), que permite comprobar que el texto no se ha alterado.

## 13. Legislación aplicable y jurisdicción
Este aviso legal se rige por la legislación española. Para cualquier controversia sobre el uso del sitio web, las partes se someten a los juzgados y tribunales que resulten competentes conforme a la ley. Cuando el usuario sea consumidor, será competente el juzgado de su domicilio.
Los consumidores residentes en la Unión Europea pueden usar también los mecanismos de resolución extrajudicial de conflictos en materia de consumo disponibles en su Estado.

## 14. Versión
Versión 2.0. En vigor desde el 4 de diciembre de 2026. Sustituye al aviso legal versión 1.0 de 14 de septiembre de 2026.
$legal$
);

SELECT public.publish_legal_document_version(
  'privacy_information',
  '2.0',
  'Información de privacidad',
  $legal$# Información de privacidad

## 1. Quién trata tus datos
| Dato | Información |
| Responsable del tratamiento | Adrián Modino Merino (nombre comercial MODIRA) |
| NIF | 06641212P |
| Domicilio | Calle Lisboa 25, 28670 Villaviciosa de Odón (Madrid), España |
| Contacto para protección de datos | info@modira.es (asunto «Protección de datos») |
| Delegado de protección de datos | No designado: no es obligatorio para la actividad de MODIRA (artículo 37 RGPD y artículo 34 LOPDGDD). Las consultas se atienden en el correo anterior |
MODIRA trata los datos personales conforme al Reglamento (UE) 2016/679 (RGPD), la Ley Orgánica 3/2018 de Protección de Datos Personales y garantía de los derechos digitales (LOPDGDD), la Ley 34/2002 (LSSI-CE) y el Reglamento (UE) 2024/1689 de inteligencia artificial en lo que corresponda.

## 2. A quién se aplica
Esta información se aplica a las personas que:
- visitan www.modira.es;
- solicitan el diagnóstico gratuito;
- conversan con el asistente Modira AI;
- se registran y usan el Área de Cliente, en nombre propio o de su empresa;
- contratan, aceptan presupuestos, firman documentos o pagan servicios de MODIRA;
- reciben soporte o mantenimiento;
- contactan con MODIRA por correo electrónico o redes sociales.
El tratamiento de datos de las personas que trabajan en MODIRA se explica en una información separada que reciben al incorporarse.
Cuando MODIRA trata datos personales por cuenta de una empresa cliente (por ejemplo, los datos que circulan por las automatizaciones que implanta o mantiene), MODIRA actúa como encargado del tratamiento. En ese caso el responsable es la empresa cliente y se aplica el Acuerdo de encargo del tratamiento publicado en este sitio web. Si eres una persona cuyos datos trata una empresa cliente de MODIRA, dirígete a esa empresa para ejercer tus derechos.

## 3. Resumen de los tratamientos
| Tratamiento | Para qué | Base jurídica | Cuánto tiempo |
| Navegación y seguridad del sitio web | Servir las páginas, evitar ataques y abusos | Interés legítimo en la seguridad (art. 6.1.f RGPD) | Registros técnicos del proveedor de alojamiento: plazo breve fijado por el proveedor |
| Preferencias de cookies | Guardar y acreditar tu elección | Obligación legal (art. 6.1.c RGPD, art. 22.2 LSSI-CE) | 24 meses en tu navegador; el registro sin identificadores se conserva mientras sea necesario para acreditar el consentimiento |
| Analítica web | Saber qué páginas ayudan más y medir campañas | Consentimiento (art. 6.1.a RGPD) | Google Analytics: como máximo 14 meses. Métricas propias: 13 meses |
| Diagnóstico gratuito | Atender tu solicitud y preparar, en su caso, una propuesta | Medidas precontractuales a petición tuya (art. 6.1.b RGPD) | 12 meses desde la última actuación si no se contrata; si se contrata, pasa al expediente del cliente |
| Modira AI | Responder a tus preguntas y mejorar el servicio | Interés legítimo (art. 6.1.f RGPD) en atender consultas y mejorar los servicios | 90 días |
| Cuenta del Área de Cliente | Darte acceso seguro y gestionar tu cuenta | Ejecución del contrato (art. 6.1.b RGPD) | Mientras la cuenta esté activa y hasta 30 días después de su cierre |
| Proyectos, presupuestos y firma | Preparar, aceptar y ejecutar los proyectos contratados | Ejecución del contrato y medidas precontractuales (art. 6.1.b RGPD) | Durante la relación y 6 años después (art. 30 Código de Comercio) |
| Mantenimiento Modira Care | Prestar el servicio, registrar horas e incidencias | Ejecución del contrato (art. 6.1.b RGPD) | Durante el contrato y 6 años después |
| Facturación y pagos | Cobrar, emitir facturas y cumplir obligaciones fiscales | Contrato y obligación legal (art. 6.1.b y 6.1.c RGPD) | 6 años desde el cierre del ejercicio (art. 30 Código de Comercio; art. 66 Ley General Tributaria) |
| Soporte | Resolver incidencias y consultas | Ejecución del contrato (art. 6.1.b RGPD) | Durante la relación y 6 años después, bloqueados |
| Evidencias de aceptación | Acreditar qué documento aceptaste, cuándo y desde dónde | Obligación legal (arts. 7.1 RGPD y 27-28 LSSI-CE) e interés legítimo en la defensa de reclamaciones | Durante la relación y 6 años después |
| Seguridad y registros de actividad | Proteger cuentas, evitar fraudes y abusos, trazabilidad | Interés legítimo y obligación de seguridad (arts. 6.1.f y 32 RGPD) | Límites de uso: horas o días. Registros de actividad: 12 meses |
| Gestión comercial (CRM) | Seguimiento de contactos profesionales interesados en los servicios | Interés legítimo en la relación comercial con empresas (art. 6.1.f RGPD) | 24 meses desde el último contacto si no se contrata |
| Comunicaciones comerciales | Enviarte novedades sobre servicios | Consentimiento, o interés legítimo para clientes sobre servicios similares (art. 21.2 LSSI-CE) | Hasta que te des de baja o retires el consentimiento |
| Ejercicio de derechos | Atender tus solicitudes | Obligación legal (art. 6.1.c RGPD) | 3 años desde la respuesta |
| Copias de seguridad | Recuperar el servicio ante incidentes | Obligación de seguridad (art. 32 RGPD) | Ciclo de hasta 30 días |
Cuando un plazo termina, los datos se eliminan o se anonimizan. Si deben conservarse por una obligación legal o para la defensa de posibles reclamaciones, se bloquean: se apartan del uso ordinario y solo se ponen a disposición de jueces, tribunales y autoridades competentes durante el plazo de prescripción (artículo 32 LOPDGDD).

## 4. Detalle de cada tratamiento

### 4.1 Navegación y seguridad del sitio web
Al visitar el sitio web, la infraestructura de alojamiento (Vercel) recibe datos técnicos de la conexión: dirección IP, navegador, sistema operativo, página solicitada, fecha y hora. Se usan para servir las páginas y proteger el sitio frente a ataques. MODIRA no los usa para identificarte.
Las funciones del servidor que reciben formularios, métricas o consultas a Modira AI no guardan tu dirección IP: la transforman con una función criptográfica (hash con clave secreta) y usan el resultado solo para aplicar límites de uso. Ese identificador técnico es un dato seudonimizado, no anónimo.

### 4.2 Preferencias de cookies
Tu decisión sobre cookies se guarda en tu navegador durante 24 meses. Además, MODIRA registra cada decisión con tres datos: si aceptaste la analítica, la versión de la política y la fecha. Ese registro no contiene IP, correo, nombre ni identificadores de navegador. Más detalle en la Política de cookies.

### 4.3 Analítica web
Solo si aceptas las cookies analíticas:
- Google Analytics 4 mide visitas y uso del sitio web con cookies propias de Google (_ga). MODIRA no activa funciones publicitarias, de remarketing ni de señales de Google; las señales de publicidad del modo de consentimiento quedan siempre denegadas. Los datos de usuario y eventos se conservan en Google Analytics como máximo 14 meses.
- Las métricas propias de MODIRA registran páginas vistas, la página de origen, los parámetros de campaña (UTM) y eventos de uso (por ejemplo, abrir el formulario de diagnóstico). Se asocian a un identificador aleatorio guardado en tu navegador (modira_anon_id) y a un identificador de sesión. Es un dato seudonimizado: no contiene tu nombre ni tu correo, pero distingue a tu navegador de otros. Los eventos se eliminan a los 13 meses.
Si después solicitas el diagnóstico, MODIRA puede relacionar tu navegación previa, solo si la aceptaste, con tu solicitud para saber por qué canal llegaste. Si rechazas o retiras el consentimiento, se borran del navegador las cookies de Google Analytics y el identificador propio, y dejan de enviarse métricas.
Puedes consultar el detalle de cada cookie y su duración en la Política de cookies.

### 4.4 Diagnóstico gratuito
Cuando lo solicitas tratamos tu nombre, correo electrónico, empresa, tamaño de la plantilla y la descripción del proceso que quieres mejorar. También registramos que leíste esta información y que aceptaste las Condiciones del diagnóstico gratuito: la versión y huella de cada documento, la fecha, la dirección IP y el navegador.
Los usamos para estudiar tu caso, contactarte y, si procede, preparar una propuesta. Una persona de MODIRA revisa cada solicitud. Solicitar el diagnóstico no te suscribe a comunicaciones comerciales.
Los campos marcados como obligatorios son necesarios para atender la solicitud: sin ellos no podemos hacer el diagnóstico.

### 4.5 Modira AI
Cuando usas el asistente tratamos el contenido de tus mensajes y las respuestas, el historial de la conversación, un identificador técnico de sesión y el identificador seudonimizado de conexión usado para limitar el uso. Si en la conversación mencionas el nombre de tu empresa o su sector, MODIRA puede extraerlos de forma automática para contextualizar la consulta.
Los mensajes y el historial necesario para responder se envían a OpenAI, que genera la respuesta. MODIRA no incluye en esa petición tu nombre, correo, identificadores internos ni el identificador de conexión. Si escribes datos personales en un mensaje, esos datos sí forman parte de lo que se envía. No escribas datos sensibles ni datos de otras personas.
Personal autorizado de MODIRA puede revisar las conversaciones para entender qué necesidades plantean los usuarios y mejorar sus servicios y contenidos. MODIRA ha ponderado este interés legítimo frente a tus derechos: las conversaciones se borran a los 90 días, el acceso está limitado y puedes oponerte escribiendo a info@modira.es.
Modira AI se identifica siempre como inteligencia artificial y no toma decisiones automatizadas con efectos jurídicos sobre ti. Más detalle en el documento «Uso de inteligencia artificial».

### 4.6 Cuenta del Área de Cliente
Para registrarte tratamos tu nombre, correo electrónico, teléfono (opcional), empresa, la confirmación de que eres mayor de edad y la contraseña. La contraseña la gestiona el servicio de autenticación (Supabase Auth) de forma cifrada: MODIRA no la conoce ni la guarda en sus tablas.
También tratamos la fecha de alta, el estado de la cuenta, las sesiones activas y los datos fiscales de tu empresa necesarios para presupuestar y facturar (razón social, NIF, domicilio fiscal y régimen de IVA). La verificación anti-bots del registro e inicio de sesión usa Cloudflare Turnstile.
Si actúas en nombre de una empresa, otras personas autorizadas de esa misma empresa pueden ver la información compartida de la empresa (proyectos, presupuestos, facturas y documentos) según su función.

### 4.7 Proyectos, presupuestos y firma
Para preparar y ejecutar proyectos tratamos la información que compartes sobre tus procesos, los documentos que subes, el alcance aprobado, los presupuestos, los mensajes y el estado de las tareas. MODIRA analiza los archivos subidos con un antivirus antes de ponerlos a disposición.
Cuando aceptas un presupuesto, registramos la lectura del documento oficial, tu firma manuscrita digital (la imagen de la firma que dibujas), el PDF firmado y sus huellas SHA-256, la fecha, la dirección IP y el navegador. Así queda constancia de qué versión exacta aceptaste.

### 4.8 Mantenimiento Modira Care
Tratamos el plan contratado, los proyectos y automatizaciones cubiertos, las incidencias, las tareas y el tiempo dedicado. En el Área de Cliente ves el resumen de horas, tareas visibles y estado de tus automatizaciones. Las notas internas y los nombres de las personas que trabajan en cada tarea no se muestran.
Para vigilar las automatizaciones cubiertas, MODIRA sincroniza desde la plataforma de automatización (n8n) metadatos técnicos: nombre del flujo, estado de cada ejecución, fecha y, si falla, el paso y el mensaje de error. Si ese mensaje contiene datos personales de tus clientes o empleados, MODIRA los trata como encargado del tratamiento.

### 4.9 Facturación y pagos
Tratamos los datos de facturación de tu empresa, importes, impuestos, estado de pago y los identificadores de las operaciones. Los pagos con tarjeta se hacen en la pasarela de Stripe: MODIRA no recibe ni guarda el número completo de la tarjeta. Stripe trata los datos del pago como encargado de MODIRA y, para sus propias obligaciones (prevención del fraude, normativa de pagos y blanqueo de capitales), como responsable independiente.

### 4.10 Evidencias de aceptación
Cada vez que aceptas o declaras haber leído un documento legal (registro, diagnóstico, presupuesto, mantenimiento) guardamos: usuario y empresa, documento, versión y huella SHA-256, tipo de acción, fecha y hora, dirección IP y navegador. Esto permite acreditar la contratación electrónica y tu consentimiento.

### 4.11 Seguridad y registros de actividad
Registramos acciones relevantes en la plataforma (por ejemplo, inicio de sesión, cambios de datos, descargas de documentos) con el usuario, la empresa, la acción, el recurso afectado y la fecha. Se usan para seguridad, trazabilidad e investigación de incidencias y se eliminan a los 12 meses, salvo que deban conservarse por un incidente o reclamación concretos.

### 4.12 Gestión comercial (CRM)
Si contactas con MODIRA o solicitas el diagnóstico, podemos crear una ficha de contacto profesional con tu nombre, correo, teléfono, empresa, el origen del contacto, el estado de la relación y notas de seguimiento. Se usa para gestionar la relación comercial con tu empresa. La ficha se elimina a los 24 meses del último contacto si no llegas a contratar. Puedes oponerte en cualquier momento.

### 4.13 Comunicaciones comerciales
MODIRA solo envía comunicaciones comerciales por correo electrónico si lo has consentido o si ya eres cliente y se refieren a servicios similares a los contratados. Cada comunicación incluye una forma sencilla y gratuita de darte de baja. Las comunicaciones necesarias para el servicio (seguridad de la cuenta, avisos de facturación, cambios en las condiciones) no son comerciales y no requieren consentimiento.

### 4.14 Copias de seguridad
MODIRA hace copias de seguridad diarias de la base de datos, cifradas, que se guardan en un almacenamiento en la nube de Google con acceso restringido. Se conservan en un ciclo de hasta 30 días. Un dato eliminado puede permanecer en las copias hasta que se sobrescriben, sin usarse para ningún otro fin.

## 5. Datos que no necesitamos
MODIRA no necesita categorías especiales de datos (salud, origen étnico, opiniones políticas, religión, afiliación sindical, datos genéticos o biométricos, vida u orientación sexual) ni datos de menores. Evita incluirlos en los campos de texto libre, en Modira AI, en los tickets o en los documentos que subas, salvo que formen parte de un servicio pactado y regulado en el Acuerdo de encargo del tratamiento.

## 6. Obligación de facilitar los datos
- Los datos marcados como obligatorios en los formularios son necesarios para atender la solicitud o prestar el servicio. Si no los facilitas, no podremos hacerlo.
- Los datos fiscales y de facturación son obligatorios por ley para emitir facturas.
- Aceptar cookies analíticas, usar Modira AI y recibir comunicaciones comerciales es voluntario. Rechazarlo no afecta al resto de servicios.

## 7. De dónde obtenemos los datos
Normalmente de ti. Si actúas en nombre de una empresa, algunos datos pueden venir de otra persona autorizada de esa empresa (por ejemplo, cuando te invita al Área de Cliente o te designa como contacto). En ese caso los datos tratados son identificativos y de contacto profesionales, y quien los facilita debe haberte informado.

## 8. Destinatarios y proveedores
MODIRA no vende datos personales. Los comparte solo con:
- proveedores que prestan servicios a MODIRA y actúan como encargados del tratamiento, con contrato conforme al artículo 28 RGPD;
- la Agencia Tributaria, bancos, juzgados y otras autoridades, cuando una ley lo exige;
- asesores profesionales sujetos a secreto (asesoría fiscal y jurídica), cuando es necesario.
| Proveedor | Servicio | Ubicación y garantía para transferencias |
| Supabase, Inc. | Base de datos, autenticación, almacenamiento de archivos y funciones del servidor | Datos alojados en la Unión Europea. Soporte desde EE. UU.: cláusulas contractuales tipo (CCT) |
| Vercel, Inc. | Alojamiento y distribución del sitio web y del Área de Cliente | Red global con servidores en la UE. EE. UU.: Marco de Privacidad de Datos UE-EE. UU. (DPF) y CCT |
| Stripe Payments Europe, Ltd. | Pagos con tarjeta y suscripciones | Irlanda (UE). Transferencias a Stripe, Inc. (EE. UU.): DPF y CCT |
| OpenAI | Generación de respuestas de Modira AI | EE. UU.: CCT incluidas en su acuerdo de tratamiento de datos y, en su caso, DPF |
| Google Ireland Ltd. / Google LLC | Google Analytics (solo con consentimiento) y almacenamiento de copias de seguridad | UE y EE. UU.: DPF y CCT |
| Cloudflare, Inc. | Verificación anti-bots (Turnstile) | EE. UU.: DPF y CCT |
| Hostinger International Ltd. | Dominio y DNS | Unión Europea |
| Proveedor de análisis antivirus (opcional) | Análisis de archivos subidos, si se activa el servicio externo | EE. UU.: CCT |
MODIRA aloja en equipos propios la plataforma de automatización n8n y el proceso que sincroniza su estado con el Área de Cliente. Las herramientas que forman parte de las automatizaciones de cada cliente (por ejemplo, la plataforma de automatización, la API de IA o la mensajería) se contratan a nombre del cliente, que es quien decide sobre ellas.
Puedes pedir copia de las garantías de transferencia escribiendo a info@modira.es.

## 9. Decisiones automatizadas
MODIRA no toma decisiones basadas únicamente en el tratamiento automatizado, incluida la elaboración de perfiles, que produzcan efectos jurídicos sobre ti o te afecten de forma significativa. Los límites técnicos de uso (por ejemplo, bloquear temporalmente un número excesivo de peticiones) son medidas de seguridad y puedes pedir que una persona los revise.

## 10. Tus derechos
Puedes ejercer en cualquier momento, sin coste, los derechos de:
- acceso: saber qué datos tuyos tratamos y obtener copia;
- rectificación: corregir datos inexactos o incompletos;
- supresión: pedir que se borren cuando ya no sean necesarios;
- oposición: oponerte a los tratamientos basados en interés legítimo y, siempre, a las comunicaciones comerciales;
- limitación: pedir que suspendamos el tratamiento mientras se resuelve una reclamación;
- portabilidad: recibir los datos que nos diste, en formato estructurado, cuando el tratamiento se basa en contrato o consentimiento;
- retirada del consentimiento, sin que afecte a la licitud del tratamiento anterior.
Escribe a info@modira.es con el asunto «Protección de datos», indicando qué derecho ejerces. Si no podemos comprobar tu identidad por el correo desde el que escribes, te pediremos lo mínimo necesario para verificarla. Respondemos en un mes, ampliable dos meses más en casos complejos, avisándote dentro del primer mes.
Para retirar el consentimiento de cookies usa «Configurar cookies», al pie de cualquier página. Para darte de baja de comunicaciones comerciales usa el enlace del propio mensaje.
Si consideras que no hemos atendido bien tu solicitud, puedes reclamar ante la Agencia Española de Protección de Datos (AEPD), C/ Jorge Juan 6, 28001 Madrid, www.aepd.es.

## 11. Cierre de la cuenta
Puedes solicitar el cierre de tu cuenta desde el Área de Cliente o escribiendo a info@modira.es. Al cerrarla, MODIRA revoca tus sesiones y elimina los datos que no deba conservar.
Si tu cuenta tiene facturas, contratos o evidencias de aceptación que la ley obliga a conservar, el cierre no puede completarse de forma automática. En ese caso MODIRA desactiva el acceso, suprime los datos que no son necesarios y bloquea el resto hasta que terminen los plazos legales del apartado 3.

## 12. Seguridad
MODIRA aplica medidas técnicas y organizativas adecuadas al riesgo (artículo 32 RGPD), entre ellas:
- autenticación con contraseña robusta y verificación anti-bots;
- separación estricta de los datos de cada empresa mediante políticas de seguridad en la base de datos;
- control de acceso por funciones para el personal de MODIRA y obligación de confidencialidad;
- cifrado de las comunicaciones (HTTPS) y almacenamiento privado de documentos con enlaces temporales;
- análisis antivirus de archivos y cuarentena de archivos sospechosos;
- límites de uso frente a abusos y registros de seguridad;
- copias de seguridad cifradas.
Si se produce una violación de seguridad que afecte a tus datos, MODIRA la notificará a la AEPD en 72 horas cuando sea probable un riesgo para tus derechos y te la comunicará sin demora si el riesgo es alto (artículos 33 y 34 RGPD).

## 13. Menores
Los servicios de MODIRA se dirigen a empresas y profesionales. Para crear una cuenta debes declarar que eres mayor de edad. MODIRA no trata conscientemente datos de menores de 14 años.

## 14. Cambios en esta información
MODIRA actualizará esta información cuando cambien los tratamientos, los proveedores o la normativa. La versión vigente está siempre publicada en esta página con su número de versión, fecha de entrada en vigor y huella SHA-256. Si un cambio requiere tu consentimiento o una nueva aceptación, te lo pediremos antes de aplicarlo.

## 15. Versión
Versión 2.0. En vigor desde el 4 de diciembre de 2026. Sustituye a la versión 1.0 de 14 de septiembre de 2026.
$legal$
);

SELECT public.publish_legal_document_version(
  'cookie_policy',
  '2.0',
  'Política de cookies',
  $legal$# Política de cookies

## 1. Qué son las cookies y tecnologías similares
Las cookies son pequeños archivos que un sitio web guarda en tu navegador. Esta política también cubre tecnologías similares que MODIRA usa, como el almacenamiento local (localStorage) y el almacenamiento de sesión (sessionStorage) del navegador. En este documento llamamos «cookies» a todas ellas.
Esta política se aplica a www.modira.es y al Área de Cliente de MODIRA. El responsable es Adrián Modino Merino (MODIRA), NIF 06641212P, info@modira.es.

## 2. Cómo decides
Al entrar por primera vez verás un aviso con dos botones del mismo nivel: «Aceptar» y «Rechazar», además de «Configurar». Hasta que decidas, solo funcionan las cookies necesarias.
- Puedes cambiar o retirar tu decisión en cualquier momento desde «Configurar cookies», al pie de cualquier página. Retirar el consentimiento es tan fácil como darlo.
- Tu decisión se guarda 24 meses. Pasado ese tiempo, o si cambia esta política de forma relevante, volveremos a preguntarte.
- Si rechazas o retiras el consentimiento, MODIRA borra de tu navegador las cookies de Google Analytics y el identificador de métricas propias.
- Rechazar las cookies analíticas no limita el uso del sitio web.

## 3. Cookies necesarias
Son imprescindibles para que el sitio web funcione o para prestar un servicio que pides. Están exentas de consentimiento (artículo 22.2 de la LSSI-CE).
| Nombre | Tipo | Titular | Finalidad | Duración |
| cookiePreferences | Almacenamiento local | MODIRA | Guardar tu decisión sobre cookies y la versión de la política | 24 meses |
| modira-theme | Almacenamiento local | MODIRA | Recordar si prefieres el tema claro u oscuro | Hasta que lo borres |
| modira_ai_session_id | Almacenamiento local | MODIRA | Identificar la sesión técnica de Modira AI para aplicar sus límites de uso | Hasta que pulses «Nueva conversación» o lo borres |
| modira_ai_history | Almacenamiento de sesión | MODIRA | Mantener el historial de la conversación con Modira AI mientras la pestaña está abierta | Hasta cerrar la pestaña |
| modira_audit_submitted | Almacenamiento de sesión | MODIRA | Evitar que la solicitud de diagnóstico se envíe dos veces | Hasta cerrar la pestaña |
| sb-…-auth-token | Almacenamiento local (Área de Cliente) | MODIRA (servicio Supabase Auth) | Mantener tu sesión iniciada de forma segura | Hasta cerrar sesión o caducar la sesión |
| Cloudflare Turnstile | Almacenamiento técnico (Área de Cliente) | Cloudflare | Comprobar que quien se registra o inicia sesión no es un robot | Durante la verificación |
| Preferencias del Área de Cliente | Almacenamiento local | MODIRA | Recordar ajustes de la interfaz (tema, color de acento, avisos ya vistos) | Hasta que las borres |

## 4. Cookies analíticas (solo con tu consentimiento)
Sirven para saber cuántas personas visitan el sitio web, qué páginas ayudan más y desde qué campañas llegan. No se usan para publicidad ni para crear perfiles comerciales.
| Nombre | Tipo | Titular | Finalidad | Duración |
| _ga | Cookie | Google (Google Analytics 4) | Distinguir navegadores para contar usuarios | 2 años |
| _ga_<ID> | Cookie | Google (Google Analytics 4) | Mantener el estado de la sesión de medición | 2 años |
| modira_anon_id | Almacenamiento local | MODIRA | Identificador aleatorio del navegador para las métricas propias de uso | Hasta que retires el consentimiento o lo borres; los eventos asociados se eliminan a los 13 meses |
| modira_session_id | Almacenamiento de sesión | MODIRA | Agrupar las páginas vistas en una misma visita | Hasta cerrar la pestaña |
| modira_utm | Almacenamiento de sesión | MODIRA | Recordar la campaña de origen (parámetros UTM) durante la visita | Hasta cerrar la pestaña |
| modira_internal | Almacenamiento local | MODIRA | Marcar los navegadores del equipo de MODIRA para excluir sus visitas de las estadísticas | Hasta que se desmarque |
Google Analytics se carga con el modo de consentimiento de Google: sin tu aceptación no se descarga el código de Google ni se guardan sus cookies. Las señales de publicidad (ad_storage, ad_user_data, ad_personalization) quedan siempre denegadas.
El identificador modira_anon_id no contiene tu nombre ni tu correo, pero distingue a tu navegador, por lo que se trata como dato seudonimizado. Si más adelante solicitas el diagnóstico, MODIRA puede relacionar con tu solicitud la navegación previa que aceptaste medir.
Google puede tratar los datos en Estados Unidos con las garantías del Marco de Privacidad de Datos UE-EE. UU. y cláusulas contractuales tipo. Más información en la política de privacidad de Google (policies.google.com/privacy).

## 5. Cookies que no usamos
MODIRA no usa cookies publicitarias, de remarketing ni de redes sociales. Los enlaces a LinkedIn o Instagram son enlaces normales: esas redes solo instalan sus cookies si visitas su sitio web.

## 6. Registro de tu decisión
Cada vez que decides, MODIRA guarda un registro con tres datos: si aceptaste la analítica, la versión de esta política y la fecha. No incluye IP, correo, nombre ni identificadores del navegador. Sirve para acreditar el consentimiento ante una autoridad.

## 7. Cómo borrar las cookies desde el navegador
Además de «Configurar cookies», puedes borrar o bloquear las cookies y el almacenamiento desde la configuración de tu navegador (Chrome, Firefox, Safari, Edge). Si bloqueas las cookies necesarias, algunas funciones (por ejemplo, iniciar sesión en el Área de Cliente) pueden dejar de funcionar.

## 8. Más información
El tratamiento de los datos obtenidos mediante cookies se explica en la Información de privacidad, donde también figuran tus derechos y cómo ejercerlos.

## 9. Versión
Versión 2.0 (versión de consentimiento 2026-12). En vigor desde el 4 de diciembre de 2026. Sustituye a la versión 1.0 de 14 de septiembre de 2026. Los cambios afectan a la información sobre las métricas propias, por lo que se vuelve a pedir la decisión a quien ya la había tomado.
$legal$
);

SELECT public.publish_legal_document_version(
  'terms_of_use',
  '2.0',
  'Términos de uso del sitio web y del Área de Cliente',
  $legal$# Términos de uso del sitio web y del Área de Cliente

## 1. Quién presta el servicio
Estos términos regulan el uso de www.modira.es y del Área de Cliente de MODIRA. El prestador es Adrián Modino Merino, empresario individual con nombre comercial MODIRA, NIF 06641212P, con domicilio en Calle Lisboa 25, 28670 Villaviciosa de Odón (Madrid), España, y correo info@modira.es.

## 2. Qué regulan y qué documentos los completan
Estos términos regulan el acceso, el registro y el uso de la plataforma: el Área de Cliente, sus funciones (proyectos, presupuestos, documentos, facturación, soporte y mantenimiento) y el asistente Modira AI.
La contratación de servicios se rige por documentos específicos que se aceptan en el momento de contratar:
- Condiciones generales de contratación de proyectos, al aceptar un presupuesto.
- Condiciones generales del servicio de mantenimiento Modira Care y condiciones particulares del plan, al contratar mantenimiento.
- Acuerdo de encargo del tratamiento de datos, que forma parte de ambos contratos.
- Condiciones del diagnóstico gratuito, al solicitarlo.
Si hay contradicción, prevalece el documento más específico respecto de lo que regula expresamente: primero el presupuesto o las condiciones particulares aceptadas, después las condiciones generales correspondientes y, por último, estos términos.

## 3. Destinatarios: solo empresas y profesionales
La plataforma y los servicios de MODIRA se dirigen exclusivamente a empresas, profesionales y autónomos que actúan dentro de su actividad empresarial o profesional. Al registrarte declaras que:
- eres mayor de edad y tienes capacidad para contratar;
- usas la plataforma en nombre de una empresa o de tu actividad profesional, no como consumidor;
- si actúas en nombre de una empresa, tienes facultades suficientes para obligarla en las operaciones que realices.
Al tratarse de relaciones entre empresas, no se aplica el derecho de desistimiento previsto para consumidores. Si MODIRA detecta que un usuario actúa como consumidor, podrá no aceptar su contratación o adaptar las condiciones a la normativa de consumo.

## 4. Registro y aceptación
Para crear una cuenta debes facilitar datos veraces, declarar que eres mayor de edad, aceptar estos términos y confirmar que has leído la Información de privacidad. La cuenta se activa cuando ambas acciones quedan registradas.
MODIRA guarda como evidencia de cada aceptación la versión exacta del documento y su huella SHA-256, la fecha y hora, la dirección IP y el navegador. Puedes consultar los documentos que has aceptado desde el Área de Cliente.
La aceptación de estos términos no supone consentimiento para cookies analíticas ni para comunicaciones comerciales, que se piden por separado.

## 5. Tu cuenta
Debes:
- mantener tus datos actualizados, incluidos los datos fiscales de tu empresa;
- guardar en secreto tu contraseña y no compartir tu cuenta: cada persona debe usar su propia cuenta;
- avisar a MODIRA en cuanto detectes un acceso no autorizado;
- cerrar la sesión en dispositivos compartidos.
Eres responsable de lo que se haga desde tu cuenta mientras no avises de un uso indebido.
Varias personas de una misma empresa pueden tener cuenta. La información de la empresa (proyectos, presupuestos, facturas y documentos) es visible para sus usuarios autorizados. Ciertas acciones, como aceptar y firmar un presupuesto, solo puede realizarlas la persona responsable del proyecto.

## 6. Uso permitido
No puedes usar la plataforma para:
- actividades ilícitas o contrarias a estos términos;
- intentar acceder a datos de otras empresas, eludir las medidas de seguridad o probar vulnerabilidades sin autorización escrita de MODIRA;
- subir archivos con virus o código malicioso, o contenido que infrinja derechos de terceros;
- subir datos personales de terceros sin base legal para hacerlo;
- sobrecargar el servicio con peticiones automatizadas.
Los archivos que subas se analizan con un antivirus. Los archivos sospechosos se retienen en cuarentena y se eliminan.

## 7. Modira AI
Modira AI es un asistente de inteligencia artificial con finalidad informativa. Se identifica siempre como IA, sus respuestas pueden contener errores y no constituyen una oferta, un presupuesto ni asesoramiento profesional. Revisa las respuestas antes de tomar decisiones. MODIRA aplica límites de uso y puede bloquear usos abusivos. Su funcionamiento se explica en el documento «Uso de inteligencia artificial».

## 8. Disponibilidad
MODIRA procura que la plataforma esté disponible de forma continuada, pero no garantiza un funcionamiento ininterrumpido. Puede haber interrupciones por mantenimiento, actualizaciones, fallos de proveedores o causas ajenas a su control razonable. Cuando sea posible, MODIRA avisará de las interrupciones programadas. Los compromisos de servicio de los contratos de mantenimiento se rigen por sus condiciones particulares.

## 9. Suspensión y cierre de la cuenta
MODIRA puede suspender una cuenta, de forma proporcionada y, salvo urgencia, previo aviso, cuando haya:
- riesgo para la seguridad de la plataforma, de otros clientes o de terceros;
- indicios de fraude o uso ilícito;
- incumplimiento grave de estos términos;
- impago de facturas vencidas, en los términos de las condiciones de contratación.
Puedes cerrar tu cuenta desde el Área de Cliente o escribiendo a info@modira.es. Cerrar la cuenta no extingue los contratos en vigor ni las obligaciones de pago pendientes, y MODIRA conservará bloqueados los datos que la ley obliga a guardar, como se explica en la Información de privacidad.

## 10. Propiedad intelectual de la plataforma
La plataforma, su código, diseño, textos y la marca MODIRA son de MODIRA o se usan con licencia. Te concedemos un derecho de uso personal, no exclusivo e intransferible, limitado a la duración de tu cuenta y a los fines previstos. No puedes copiarla, modificarla, descompilarla ni explotarla comercialmente.
La titularidad de los trabajos desarrollados para tu empresa se regula en las Condiciones generales de contratación de proyectos.

## 11. Tus contenidos
Conservas todos los derechos sobre la información y los archivos que subes. Autorizas a MODIRA a usarlos solo en la medida necesaria para prestarte los servicios. Garantizas que tienes derecho a compartirlos y que hacerlo no infringe derechos de terceros.

## 12. Responsabilidad
MODIRA responde del correcto funcionamiento de la plataforma con la diligencia de un profesional del sector. MODIRA no responde de:
- daños causados por un uso de la plataforma contrario a estos términos;
- fallos de servicios de terceros que no controla, como redes de telecomunicaciones o servicios integrados por el cliente;
- decisiones que tomes basándote solo en respuestas de Modira AI o en información orientativa.
En la relación entre empresas, la responsabilidad total de MODIRA derivada del uso de la plataforma, excluidos los contratos de servicios, se limita al daño directo y, como máximo, al importe pagado por el cliente a MODIRA en los 12 meses anteriores al hecho que lo cause. Esta limitación no se aplica en caso de dolo o culpa grave ni a los daños que la ley impide limitar.

## 13. Comunicaciones
Las comunicaciones del servicio (avisos de seguridad, de facturación, de cambios en las condiciones o del estado de tus proyectos) se envían al correo de tu cuenta y como notificaciones en el Área de Cliente. Debes mantener actualizado tu correo.

## 14. Cambios en estos términos
MODIRA puede modificar estos términos por cambios legales, técnicos o de sus servicios. La versión vigente se publica con su número de versión, fecha y huella SHA-256. Si el cambio es relevante, te avisaremos con al menos 15 días de antelación y, cuando corresponda, te pediremos una nueva aceptación antes de seguir usando las funciones afectadas. Los cambios no alteran los contratos ya aceptados, que se rigen por la versión que aceptaste.

## 15. Idioma y archivo
La plataforma y la contratación se ofrecen en español. MODIRA archiva electrónicamente las versiones de estos términos y las evidencias de aceptación, y las pone a tu disposición desde el Área de Cliente o a petición en info@modira.es.

## 16. Legislación y jurisdicción
Estos términos se rigen por la legislación española. Al ser una relación entre empresas, las partes se someten, para cualquier controversia, a los juzgados y tribunales de Madrid capital, salvo que una norma imperativa establezca otro fuero. Antes de acudir a los tribunales, las partes intentarán resolver la discrepancia de forma amistosa escribiendo a info@modira.es.

## 17. Versión
Versión 2.0. En vigor desde el 4 de diciembre de 2026. Sustituye a los «Términos y Condiciones de MODIRA» versión 1.0 de 14 de septiembre de 2026, cuyo contenido contractual pasa a las condiciones de contratación de proyectos y de mantenimiento.
$legal$
);

SELECT public.publish_legal_document_version(
  'contract_terms',
  '2.0',
  'Condiciones generales de contratación de proyectos',
  $legal$# Condiciones generales de contratación de proyectos

## 1. Partes y objeto
Estas condiciones regulan los proyectos que MODIRA (Adrián Modino Merino, NIF 06641212P, Calle Lisboa 25, 28670 Villaviciosa de Odón, Madrid, info@modira.es) realiza para sus clientes: análisis, diseño, implantación e integración de automatizaciones, desarrollo de software a medida, documentación y formación asociada.
El cliente es la empresa o profesional que acepta el presupuesto. Estas condiciones solo se aplican a relaciones entre empresas o profesionales (B2B).
Forman el contrato, por este orden de prevalencia:
- el presupuesto aceptado y el alcance aprobado del proyecto;
- estas condiciones generales;
- el Acuerdo de encargo del tratamiento de datos;
- los Términos de uso del sitio web y del Área de Cliente.
El mantenimiento posterior es un servicio distinto, que se contrata aparte con sus propias condiciones.

## 2. Cómo se contrata
El proceso de contratación electrónica tiene estos pasos (artículo 27 LSSI-CE):
- Diagnóstico o solicitud de proyecto: el cliente describe su necesidad, desde el sitio web o desde el Área de Cliente. No genera ninguna obligación.
- Alcance: MODIRA prepara la descripción del alcance y el cliente la revisa y aprueba en el Área de Cliente.
- Presupuesto: MODIRA emite el presupuesto oficial en PDF, con su huella SHA-256.
- Revisión: el cliente puede consultar el PDF, pedir cambios o rechazarlo. Si detecta un error en sus datos, puede corregir los datos de su empresa o pedir una nueva versión del presupuesto antes de aceptarlo.
- Aceptación: la persona responsable del proyecto abre el PDF, declara haberlo leído, acepta estas condiciones y el Acuerdo de encargo del tratamiento y firma con su firma manuscrita digital.
- Confirmación: el contrato queda celebrado en ese momento. MODIRA genera el PDF firmado, lo archiva y lo pone a disposición del cliente en el Área de Cliente, junto con la confirmación de la aceptación.
MODIRA archiva el contrato (presupuesto, PDF firmado, versión de estas condiciones y evidencias de aceptación) y el cliente puede consultarlo en el Área de Cliente durante la relación o pedir una copia en info@modira.es. La contratación se realiza en español.

## 3. Presupuestos
Cada presupuesto indica, como mínimo, el alcance y los entregables, el precio, los impuestos, la estructura de pagos y los hitos, y el plazo estimado cuando proceda.
Salvo que el presupuesto indique otra cosa, es válido durante 15 días naturales desde su emisión. Pasado ese plazo, MODIRA puede revisarlo antes de aceptarlo.
La información publicada en el sitio web, el diagnóstico y las respuestas de Modira AI son orientativos y no constituyen una oferta vinculante.

## 4. Precio e impuestos
El precio es el del presupuesto aceptado. Los presupuestos de proyectos detallan la base imponible, el IVA y, cuando corresponda, la retención de IRPF. El precio cubre el trabajo de MODIRA descrito en el alcance.
No incluye, salvo que el presupuesto diga lo contrario, los costes de herramientas y servicios de terceros necesarios para la solución (por ejemplo, licencias de la plataforma de automatización, consumo de APIs de inteligencia artificial, mensajería o almacenamiento). Esas herramientas se contratan a nombre del cliente y las paga el cliente directamente a cada proveedor, sin sobrecoste de MODIRA.

## 5. Pagos por hitos
El precio se paga en partes vinculadas a hitos del proyecto. MODIRA fija la estructura antes de la aceptación, teniendo en cuenta la complejidad, la duración y el riesgo del proyecto. Las estructuras habituales son:
| Tipo de proyecto | Estructura de pagos |
| Complejidad baja | 50 % al inicio y 50 % a la entrega |
| Complejidad media | 40 % al inicio, 30 % durante el desarrollo y 30 % a la entrega |
| Complejidad alta | 30 % al inicio, 30 % durante el desarrollo, 25 % en la fase de pruebas y 15 % a la entrega |
| Complejidad muy alta o estratégica | 4 pagos del 25 %, el primero al inicio y los demás vinculados a hitos |
| Proyectos excepcionales | Estructura específica por hitos, detallada en el presupuesto |
La estructura aplicable es siempre la que figura en el presupuesto aceptado, con el porcentaje, el importe y el hito de cada pago. Una vez aceptado, ni los porcentajes ni los importes ni los hitos pueden cambiarse unilateralmente.
- El pago inicial confirma la reserva de recursos y es necesario para empezar los trabajos.
- Cada pago siguiente es exigible cuando se alcanza el hito descrito en el presupuesto. MODIRA lo comunica en el Área de Cliente y emite la factura.
- Repartir el precio en hitos no cambia el precio total.

## 6. Facturas y forma de pago
MODIRA emite una factura por cada pago, conforme al Reglamento de facturación (Real Decreto 1619/2012), y la pone a disposición del cliente en el Área de Cliente. Las facturas se pagan con tarjeta mediante la pasarela de Stripe o por transferencia bancaria, según se indique en la factura.
Salvo que el presupuesto indique otra cosa, cada factura debe pagarse en 30 días naturales desde su emisión, dentro del límite de la Ley 3/2004 de lucha contra la morosidad.

## 7. Retrasos e impago
Si una factura no se paga en plazo:
- se devengan automáticamente los intereses de demora de la Ley 3/2004 y la indemnización de 40 euros por costes de cobro, además de los costes de cobro acreditados que la superen;
- MODIRA puede suspender los trabajos pendientes, previo aviso con 7 días naturales, hasta que se regularice el pago. Los plazos del proyecto se amplían en el tiempo de la suspensión;
- si el impago supera los 60 días, MODIRA puede resolver el contrato y facturar el trabajo realizado hasta ese momento.
El impago de un hito no hace exigibles por adelantado los pagos futuros.

## 8. Ejecución del proyecto
MODIRA ejecuta el proyecto con la diligencia de un profesional del sector, según el alcance aprobado. Puede apoyarse en colaboradores sujetos a confidencialidad, manteniendo su responsabilidad frente al cliente.
El cliente ve en el Área de Cliente el estado del proyecto, los hitos, las tareas visibles y los documentos. Los plazos del presupuesto son estimaciones de buena fe; dependen de que el cliente aporte a tiempo lo que le corresponde.

## 9. Obligaciones del cliente
El cliente debe:
- facilitar a tiempo la información, documentación, accesos y credenciales necesarios, y nombrar a una persona de contacto con capacidad de decisión;
- contratar a su nombre las herramientas de terceros necesarias y mantenerlas activas y pagadas;
- revisar y validar los entregables en los plazos de estas condiciones;
- tener base legal para los datos personales que la solución vaya a tratar y cumplir sus propias obligaciones como responsable del tratamiento;
- pagar las facturas en plazo.
Si el cliente no aporta lo necesario durante más de 30 días naturales después de que MODIRA se lo pida por escrito, MODIRA puede pausar el proyecto. Si la pausa dura más de 90 días, cualquiera de las partes puede resolver el contrato y MODIRA facturará el trabajo realizado.

## 10. Cambios de alcance
Lo que no figura en el alcance aprobado no está incluido en el precio. Una petición de cambio o de nueva funcionalidad se valora y, si cambia el precio, el plazo o el riesgo, se tramita como un nuevo presupuesto o una modificación del presupuesto, con su propia estructura de pagos. El trabajo adicional no empieza hasta que el cliente la acepta.

## 11. Entrega y validación
Cuando un entregable o la solución completa está lista, MODIRA la pone a disposición del cliente (demostración, entorno de pruebas o puesta en producción) y lo comunica en el Área de Cliente.
El cliente dispone de 10 días hábiles para revisarla y comunicar por escrito los defectos concretos respecto del alcance aprobado. MODIRA corregirá los defectos justificados y abrirá un nuevo periodo de revisión limitado a lo corregido.
El entregable se considera aceptado cuando el cliente lo valida expresamente, cuando pasan los 10 días hábiles sin comunicar defectos o cuando el cliente empieza a usarlo en su actividad real. Los defectos menores que no impiden el uso no impiden la aceptación y se corrigen dentro de la garantía.

## 12. Garantía
Cada proyecto tiene una garantía de 90 días naturales desde la aceptación final, salvo que el presupuesto establezca un plazo mayor.
La garantía cubre, sin coste y sin consumir horas de mantenimiento, la corrección de errores atribuibles a la implantación de MODIRA dentro del alcance contratado, es decir, cuando la solución no funciona como se describió en el alcance aprobado.
La garantía no cubre:
- cambios hechos por el cliente o por terceros en la solución;
- cambios, caídas o limitaciones de herramientas, APIs o servicios de terceros, o la caducidad de credenciales;
- errores causados por datos incorrectos o por un uso distinto del previsto;
- nuevas funcionalidades, mejoras o adaptaciones a procesos nuevos.
Lo que no cubre la garantía puede atenderse con un plan de mantenimiento Modira Care o mediante un nuevo presupuesto. El cliente puede consultar el periodo de garantía de cada proyecto en el Área de Cliente.

## 13. Resultados
MODIRA se compromete a entregar la solución descrita en el alcance, no un resultado de negocio concreto. Las estimaciones de ahorro de tiempo o de costes son orientativas y dependen de los procesos, los datos y las decisiones del cliente. Las partes de la solución que usan inteligencia artificial pueden cometer errores; por eso MODIRA diseña revisiones humanas en los pasos que lo requieren y el cliente debe mantenerlas.

## 14. Propiedad intelectual
- Entregables: una vez pagado el precio completo del proyecto, el cliente es titular de los flujos de automatización, el código desarrollado específicamente para él y la documentación del proyecto. MODIRA le cede en exclusiva los derechos de explotación (reproducción, transformación, distribución y comunicación pública) para todo el mundo y por el plazo máximo legal. Hasta ese pago, el cliente puede usarlos solo para las pruebas del proyecto.
- Componentes previos de MODIRA: las plantillas, librerías, metodologías, piezas reutilizables y conocimientos que MODIRA tenía antes del proyecto o desarrolla de forma general siguen siendo de MODIRA. Si forman parte de un entregable, el cliente recibe una licencia no exclusiva, perpetua, gratuita y transferible junto con la solución para usarlos y modificarlos dentro de ella.
- Herramientas de terceros: se rigen por las licencias de sus titulares. Las cuentas están a nombre del cliente.
- MODIRA puede reutilizar su conocimiento general y técnicas, sin usar información confidencial del cliente.
- MODIRA solo mencionará al cliente como referencia comercial con su autorización expresa.

## 15. Confidencialidad
Cada parte mantendrá en secreto la información de la otra que conozca por el proyecto y no sea pública, y solo la usará para el contrato. La obligación dura mientras exista el contrato y 3 años después, y de forma indefinida para las credenciales, secretos técnicos y datos personales. No se aplica a la información que la ley o una autoridad obligue a revelar.
MODIRA guarda las credenciales del cliente con medidas de seguridad, solo las usa para el proyecto y le recomienda cambiarlas cuando termine.

## 16. Protección de datos
Cuando la solución trata datos personales de los que el cliente es responsable, MODIRA actúa como encargado del tratamiento. El Acuerdo de encargo del tratamiento de datos publicado en el sitio web forma parte de este contrato y el cliente lo acepta junto con el presupuesto (artículo 28.3 RGPD). Los datos de contacto de las personas del cliente se tratan según la Información de privacidad de MODIRA.

## 17. Responsabilidad
Cada parte responde de los daños que cause por incumplir el contrato. En todo caso, en esta relación entre empresas:
- MODIRA no responde del lucro cesante, la pérdida de datos que el cliente debía respaldar, ni de daños indirectos;
- la responsabilidad total de MODIRA por cada proyecto se limita al precio de ese proyecto efectivamente pagado;
- estas limitaciones no se aplican en caso de dolo o culpa grave, ni a los daños que la ley impide limitar, ni a la infracción de la confidencialidad o de la protección de datos imputable a MODIRA.

## 18. Cancelación por el cliente
El cliente puede cancelar el proyecto en cualquier momento, comunicándolo por escrito.
- Antes de empezar los trabajos: no se factura nada; si ya pagó el pago inicial, MODIRA lo devuelve, descontando solo los costes de terceros que hubiera asumido para el proyecto con su autorización.
- Una vez empezados: MODIRA factura el trabajo realizado hasta la cancelación, con el detalle de lo hecho, y los costes de terceros asumidos con autorización. Los pagos ya realizados se aplican a ese importe; si superan lo realizado, se devuelve la diferencia.
- Al cancelar, el cliente recibe los entregables correspondientes al trabajo pagado.

## 19. Resolución y fuerza mayor
Cualquiera de las partes puede resolver el contrato si la otra incumple de forma grave y no lo corrige en 15 días naturales desde el requerimiento escrito.
Ninguna parte responde de los retrasos causados por hechos imprevisibles o inevitables fuera de su control razonable (por ejemplo, caídas generalizadas de proveedores, catástrofes o decisiones de las autoridades). Si la situación dura más de 60 días, cualquiera de las partes puede resolver el contrato y se liquidará el trabajo realizado.

## 20. Notificaciones
Las comunicaciones del contrato se hacen por escrito a través del Área de Cliente o por correo electrónico (info@modira.es y el correo de la cuenta del cliente).

## 21. Cesión
El cliente no puede ceder el contrato sin el consentimiento de MODIRA. MODIRA puede cederlo a una sociedad que continúe su actividad, avisando al cliente.

## 22. Nulidad parcial y no renuncia
Si una cláusula se declara nula, el resto sigue vigente y la cláusula se sustituirá por otra válida lo más parecida posible. No ejercer un derecho en un momento dado no supone renunciar a él.

## 23. Legislación y jurisdicción
El contrato se rige por la legislación española. Las partes se someten a los juzgados y tribunales de Madrid capital, salvo que una norma imperativa establezca otro fuero. Antes, intentarán resolver la discrepancia de forma amistosa durante 30 días.

## 24. Versión
Versión 2.0. En vigor desde el 4 de diciembre de 2026. Sustituye a la versión 1.0. Cada presupuesto aceptado queda vinculado a la versión vigente en el momento de su aceptación; los cambios posteriores solo se aplican a nuevos presupuestos.
$legal$
);

SELECT public.publish_legal_document_version(
  'maintenance_contract_terms',
  '2.0',
  'Condiciones generales del servicio de mantenimiento Modira Care',
  $legal$# Condiciones generales del servicio de mantenimiento Modira Care

## 1. Partes y objeto
Estas condiciones regulan el servicio de mantenimiento Modira Care que MODIRA (Adrián Modino Merino, NIF 06641212P, Calle Lisboa 25, 28670 Villaviciosa de Odón, Madrid, info@modira.es) presta a empresas y profesionales sobre las automatizaciones y soluciones que tiene en funcionamiento.
Modira Care sirve para que esas soluciones sigan funcionando, se adapten cuando cambian las herramientas de las que dependen y mejoren dentro de su alcance. No sirve para desarrollar soluciones nuevas.
Forman el contrato, por este orden de prevalencia:
- la propuesta personalizada aceptada, si el plan es Custom;
- las Condiciones particulares de los planes Modira Care vigentes al contratar;
- estas condiciones generales;
- el Acuerdo de encargo del tratamiento de datos;
- los Términos de uso del sitio web y del Área de Cliente.

## 2. Requisitos para contratar
- El servicio se dirige solo a empresas y profesionales (B2B). Al tratarse de una relación entre empresas, no se aplica el derecho de desistimiento de los consumidores.
- Se contrata desde el Área de Cliente por la persona autorizada de la empresa.
- Cada contrato se asocia a uno o varios proyectos de la empresa. Un proyecto solo puede tener un contrato de mantenimiento activo.
- Los datos fiscales de la empresa deben estar completos antes de pagar.

## 3. Cómo se contrata
- El cliente elige el plan (o recibe una propuesta Custom) y el proyecto que quiere cubrir.
- Antes de pagar, el Área de Cliente muestra el precio con impuestos, la periodicidad y los enlaces a estas condiciones y a las condiciones particulares, y avisa de la renovación automática y del preaviso de cancelación.
- El cliente acepta expresamente las condiciones generales y las particulares, marcando cada casilla.
- El pago se hace en la pasarela segura de Stripe.
- El contrato se celebra cuando Stripe confirma el primer pago. MODIRA registra como evidencia las versiones aceptadas, su huella SHA-256, la fecha, la dirección IP y el navegador, y el contrato aparece en el Área de Cliente.
Si las condiciones cambian mientras el cliente está contratando, el sistema le pide recargar y aceptar la versión vigente.

## 4. Qué incluye el servicio
Dentro de las horas y el nivel técnico del plan contratado, Modira Care puede incluir, según el plan:
- soporte técnico y resolución de incidencias;
- corrección de errores;
- consultas técnicas y ajustes menores de configuración;
- adaptación a cambios en herramientas, APIs o servicios externos de los que depende la solución;
- revisión periódica del funcionamiento;
- optimización y pequeñas mejoras funcionales dentro del alcance existente;
- monitorización y seguimiento.
El detalle de cada plan está en las Condiciones particulares de los planes Modira Care.

## 5. Qué no incluye
No forman parte del mantenimiento, aunque queden horas disponibles:
- nuevas automatizaciones, integraciones, aplicaciones o módulos;
- rediseños completos, migraciones de plataforma o cambios de arquitectura;
- nuevas funcionalidades que cambian el alcance de la solución;
- el coste de herramientas, licencias o consumos de servicios de terceros, que paga el cliente directamente;
- la recuperación de datos que el cliente debía respaldar;
- los daños causados por manipulaciones del cliente o de terceros no autorizados por MODIRA, cuya corrección consume horas del plan.
Estos trabajos se presupuestan aparte y no empiezan hasta que el cliente acepta el presupuesto.

## 6. Horas de trabajo
- Cada plan incluye un número máximo de horas de trabajo al mes. MODIRA registra el tiempo efectivamente dedicado y el cliente ve en el Área de Cliente las horas consumidas, las tareas visibles y el estado de sus automatizaciones.
- Las horas no usadas en un mes no se acumulan ni pasan al siguiente, salvo que una propuesta Custom diga otra cosa.
- Si una petición va a superar las horas disponibles del mes, MODIRA avisa antes y ofrece dos opciones: dejarla para el mes siguiente o presupuestar las horas adicionales. MODIRA no factura horas adicionales sin aceptación previa del cliente.
- Las incidencias críticas no se interrumpen por haber agotado las horas: MODIRA aplica las medidas urgentes para contener el problema y presupuesta lo que exceda.

## 7. Garantía y mantenimiento
La garantía de cada proyecto y el mantenimiento son independientes y pueden coexistir. Mientras un proyecto está en garantía, los errores atribuibles a la implantación de MODIRA se corrigen sin consumir horas del plan. El resto de trabajos del mantenimiento sí las consumen.

## 8. Cómo se piden los trabajos
Las incidencias y peticiones se comunican desde el soporte del Área de Cliente, indicando el proyecto o la automatización afectada. MODIRA puede detectar incidencias también por la monitorización de las automatizaciones cubiertas. La prioridad de cada petición depende de su gravedad y del plan contratado.
Para poder prestar el servicio, el cliente debe mantener activas, pagadas y con los accesos necesarios las herramientas de terceros de las que depende la solución.

## 9. Precio, facturación y renovación
- El precio del plan es mensual y se cobra por adelantado al inicio de cada periodo.
- Los precios publicados incluyen el IVA al tipo general. Si a la empresa le corresponde otro tratamiento del IVA, el importe se ajusta y se muestra antes de pagar.
- La suscripción se renueva automáticamente cada mes, el mismo día de alta, hasta que el cliente la cancela.
- Stripe cobra la renovación con el medio de pago guardado y MODIRA emite la factura, disponible en el Área de Cliente.
- No se prorratean ni se devuelven los periodos iniciados.

## 10. Cambio de precio
MODIRA puede actualizar el precio de los planes. El cambio se comunica por escrito con al menos 30 días naturales de antelación a la renovación en la que se aplica. Si el cliente no está de acuerdo, puede cancelar antes de esa renovación sin coste.

## 11. Impago
Si el cobro de una renovación falla, Stripe lo reintenta y el Área de Cliente muestra el aviso para que el cliente actualice el medio de pago. Tras 3 intentos fallidos consecutivos, la suscripción se pausa y el servicio se suspende hasta que se pague lo pendiente. Durante la suspensión no se prestan trabajos de mantenimiento ni se acumulan horas. Si el impago dura más de 60 días, MODIRA puede resolver el contrato. Se aplican los intereses de demora y la indemnización por costes de cobro de la Ley 3/2004.

## 12. Cambio de plan
El cliente puede pedir un cambio de plan desde el Área de Cliente. El cambio se aplica al inicio del siguiente periodo de facturación, sin prorrateo, y desde entonces se cobra el nuevo precio. Se admite una petición de cambio por empresa cada 7 días. El plan debe ser adecuado al nivel técnico de la solución, como se explica en las condiciones particulares.

## 13. Duración y cancelación
- El contrato es mensual, sin permanencia mínima, y dura hasta que una de las partes lo cancela.
- El cliente puede cancelar desde el Área de Cliente en cualquier momento.
- Preaviso de 7 días: si cancela al menos 7 días naturales antes de la próxima renovación, no se cobra ningún periodo más y el servicio termina al final del periodo en curso.
- Si cancela con menos de 7 días naturales de antelación, la próxima renovación se cobra y el servicio termina al final de ese nuevo periodo.
- El Área de Cliente muestra, antes de confirmar la cancelación, la fecha exacta en la que terminará el servicio.
- MODIRA puede cancelar el contrato con un preaviso de 30 días naturales, o de inmediato si el cliente incumple de forma grave y no lo corrige en 15 días desde el requerimiento.
- Al terminar, el cliente conserva sus soluciones, la documentación y el acceso a las herramientas a su nombre. MODIRA retira sus accesos a los sistemas del cliente y le recomienda cambiar las credenciales compartidas.

## 14. Obligaciones de MODIRA
MODIRA presta el servicio con la diligencia de un profesional del sector, con personal cualificado y sujeto a confidencialidad, informa al cliente de las incidencias relevantes y registra los trabajos realizados.

## 15. Responsabilidad
MODIRA no garantiza que las soluciones funcionen sin interrupción, porque dependen de servicios de terceros que no controla. En esta relación entre empresas, la responsabilidad total de MODIRA derivada del mantenimiento se limita al importe de las cuotas pagadas por el cliente en los 12 meses anteriores al hecho que la cause, y excluye el lucro cesante y los daños indirectos. Estas limitaciones no se aplican en caso de dolo o culpa grave, ni a los daños que la ley impide limitar, ni a la infracción de la confidencialidad o de la protección de datos imputable a MODIRA.

## 16. Protección de datos y confidencialidad
Al mantener las soluciones del cliente, MODIRA puede acceder a datos personales de los que el cliente es responsable. En ese caso actúa como encargado del tratamiento conforme al Acuerdo de encargo del tratamiento de datos, que forma parte de este contrato. Las obligaciones de confidencialidad son las de las Condiciones generales de contratación de proyectos, que se aplican también a este servicio.

## 17. Cambios en estas condiciones
MODIRA puede modificar estas condiciones avisando con al menos 30 días naturales de antelación a la renovación en la que se aplican. Si el cliente no está de acuerdo, puede cancelar antes de esa renovación. Las versiones aceptadas quedan registradas en el Área de Cliente.

## 18. Legislación y jurisdicción
El contrato se rige por la legislación española. Las partes se someten a los juzgados y tribunales de Madrid capital, salvo que una norma imperativa establezca otro fuero, después de intentar durante 30 días una solución amistosa.

## 19. Versión
Versión 2.0. En vigor desde el 4 de diciembre de 2026. Sustituye a la versión 1.1 y a los textos de prueba anteriores.
$legal$
);

SELECT public.publish_legal_document_version(
  'maintenance_specific_conditions',
  '2.0',
  'Condiciones particulares de los planes Modira Care',
  $legal$# Condiciones particulares de los planes Modira Care

## 1. Objeto
Estas condiciones particulares detallan lo que incluye cada plan de Modira Care. Completan las Condiciones generales del servicio de mantenimiento Modira Care y prevalecen sobre ellas en lo que regulan expresamente. El plan contratado, su precio y el proyecto cubierto figuran en el contrato de mantenimiento del Área de Cliente.

## 2. Planes y precios
| Plan | Precio mensual (IVA incluido) | Horas de trabajo al mes | Nivel técnico | Revisión |
| Essential | 149 € | Hasta 3 h | Básico | Mensual |
| Growth | 299 € | Hasta 6 h | Estándar | Quincenal |
| Business | 499 € | Hasta 12 h | Avanzado | Continua |
| Custom | Según propuesta aceptada | Según propuesta | A medida | Según propuesta |
Los precios incluyen el IVA al tipo general del 21 %. Si a la empresa le corresponde otro tratamiento del IVA, el importe final se muestra antes de pagar. La facturación es mensual, por adelantado y con renovación automática.

## 3. Qué incluye cada plan
| Prestación | Essential | Growth | Business |
| Soporte técnico, incidencias y corrección de errores | Sí | Sí | Sí |
| Consultas técnicas y ajustes menores | Sí | Sí | Sí |
| Adaptación a cambios de herramientas y APIs | Sí | Sí | Sí |
| Revisión del funcionamiento | Mensual | Quincenal | Continua |
| Prioridad del soporte | Estándar | Prioritaria | Prioritaria; incidencias críticas antes que el resto |
| Optimización y ajustes de lógica | No | Sí | Sí |
| Pequeñas mejoras funcionales dentro del alcance | No | Sí | Sí |
| Asesoramiento técnico | No | Sí | Sí |
| Monitorización avanzada de las automatizaciones | No | No | Sí |
| Reunión periódica de seguimiento | No | No | Sí |
Todas las prestaciones se realizan dentro de las horas mensuales del plan.

## 4. Cómo se elige el plan
El plan adecuado lo determina el valor más alto entre dos criterios:
- Nivel técnico de la solución: básico (pocas automatizaciones sencillas y pocas integraciones), estándar (varias automatizaciones conectadas, integraciones múltiples o uso de inteligencia artificial) o avanzado (sistemas críticos para el negocio, gran volumen o lógica compleja).
- Nivel de servicio que necesita el cliente: frecuencia de revisión, prioridad y acompañamiento.
Si la solución supera el nivel técnico del plan elegido, MODIRA lo indicará antes de contratar o propondrá el cambio al plan adecuado. Un plan inferior no se aplica a una solución de nivel superior.

## 5. Plan Custom
El plan Custom se ofrece cuando ningún plan estándar encaja. MODIRA envía una propuesta personalizada al Área de Cliente con el precio mensual, el alcance, las horas o intervenciones incluidas y, en su caso, los compromisos de servicio. La propuesta aceptada prevalece sobre este documento en todo lo que regule.

## 6. Prioridad y atención
- Las peticiones se atienden en días laborables, de lunes a viernes, excepto festivos nacionales y de la Comunidad de Madrid.
- Una incidencia es crítica cuando una automatización cubierta deja de funcionar y paraliza un proceso esencial del cliente sin alternativa razonable.
- La prioridad indica el orden de atención. MODIRA no garantiza tiempos de respuesta ni de resolución concretos, salvo que se pacten de forma expresa en una propuesta Custom.

## 7. Horas
- Las horas no usadas no se acumulan ni pasan al mes siguiente.
- El periodo de horas coincide con el periodo de facturación mensual del contrato.
- Si una petición va a superar las horas disponibles, MODIRA avisa antes de hacerla y la presupuesta aparte si el cliente quiere hacerla en ese mes.
- Una funcionalidad nueva nunca entra en el mantenimiento, aunque queden horas disponibles: se presupuesta aparte.

## 8. Cancelación y cambios de plan
- Cancelación: desde el Área de Cliente, sin permanencia. Con al menos 7 días naturales antes de la renovación, el servicio termina al final del periodo en curso sin más cargos; con menos de 7 días, se cobra un periodo más y termina al final de ese periodo.
- Cambio de plan: se aplica al inicio del siguiente periodo de facturación, sin prorrateo. Una petición por empresa cada 7 días.

## 9. Versión
Versión 2.0. En vigor desde el 4 de diciembre de 2026. Sustituye a las condiciones de prueba TEST-2026-10-13. Cada contrato queda vinculado a la versión vigente al contratar; los cambios posteriores se comunican con 30 días de antelación.
$legal$
);

SELECT public.publish_legal_document_version(
  'data_processing_agreement',
  '1.0',
  'Acuerdo de encargo del tratamiento de datos',
  $legal$# Acuerdo de encargo del tratamiento de datos

## 1. Partes y naturaleza del acuerdo
Este acuerdo regula el tratamiento de datos personales que MODIRA (Adrián Modino Merino, NIF 06641212P, Calle Lisboa 25, 28670 Villaviciosa de Odón, Madrid, info@modira.es), como encargado del tratamiento, realiza por cuenta del cliente, como responsable del tratamiento, al prestar sus servicios.
Cumple el artículo 28.3 del Reglamento (UE) 2016/679 (RGPD) y el artículo 33 de la LOPDGDD. Forma parte de cada contrato de proyecto y de mantenimiento: el cliente lo acepta al aceptar un presupuesto o contratar Modira Care, y queda registrado con su versión y huella SHA-256.
Si el cliente es a su vez encargado de un tercero, garantiza que sus instrucciones están autorizadas por ese responsable y MODIRA actúa como subencargado.

## 2. Objeto, naturaleza y finalidad
MODIRA trata los datos personales solo para prestar los servicios contratados:
- analizar, diseñar, implantar, probar e integrar automatizaciones y software (proyectos);
- mantener, supervisar, corregir y adaptar esas soluciones (Modira Care);
- dar soporte técnico.
Las operaciones pueden incluir acceso, consulta, estructuración, modificación, conservación temporal para pruebas, comunicación entre sistemas del cliente y supresión. MODIRA no usa los datos para fines propios.

## 3. Duración
Dura lo mismo que el contrato de proyecto o de mantenimiento del que forma parte, incluida la garantía. Las obligaciones de confidencialidad, seguridad y devolución o supresión se mantienen hasta que se cumplen.

## 4. Datos y personas afectadas
Dependen de los procesos del cliente que cubre cada servicio y se concretan en el alcance del proyecto cuando procede. Normalmente:
- Categorías de interesados: clientes y potenciales clientes del responsable, sus personas de contacto, proveedores, empleados y otros usuarios de sus sistemas.
- Categorías de datos: identificativos y de contacto; datos profesionales; datos de transacciones, facturas y pedidos; contenido de correos, documentos y mensajes que procesan las automatizaciones; datos técnicos y registros de ejecución.
- Las categorías especiales de datos (artículo 9 RGPD) y los datos de infracciones penales solo se tratarán si se pactan expresamente en el alcance, con las medidas adicionales que correspondan.

## 5. Obligaciones del cliente (responsable)
El cliente:
- tiene base jurídica para los tratamientos que encarga y ha informado a los interesados;
- da instrucciones lícitas y documentadas; el alcance aprobado, el presupuesto y las peticiones en el Área de Cliente constituyen sus instrucciones;
- decide sobre las herramientas de terceros que se contratan a su nombre y es responsable de sus contratos con esos proveedores;
- realiza, si procede, la evaluación de impacto y mantiene su registro de actividades de tratamiento;
- supervisa el tratamiento, incluidas inspecciones razonables.

## 6. Obligaciones de MODIRA (encargado)
MODIRA:
- trata los datos solo siguiendo instrucciones documentadas del cliente, también respecto de las transferencias internacionales, salvo que una ley le obligue a otra cosa, en cuyo caso se lo comunicará antes si la ley lo permite;
- avisa de inmediato al cliente si considera que una instrucción infringe la normativa de protección de datos;
- garantiza que las personas autorizadas a tratar los datos se han comprometido por escrito a guardar confidencialidad y reciben formación adecuada;
- aplica las medidas de seguridad del artículo 32 RGPD descritas en el anexo II;
- no usa los datos para entrenar modelos de inteligencia artificial ni para ningún fin propio;
- usa datos ficticios o minimizados en las pruebas siempre que es posible, y solo copia datos reales cuando el proyecto lo exige;
- lleva un registro de las categorías de tratamientos que realiza por cuenta de sus clientes (artículo 30.2 RGPD).

## 7. Subencargados
El cliente autoriza de forma general a MODIRA a recurrir a los subencargados del anexo I. MODIRA:
- avisará al cliente con al menos 15 días naturales de antelación de cualquier incorporación o sustitución de subencargados, publicando la nueva versión de este acuerdo y comunicándolo en el Área de Cliente;
- permitirá al cliente oponerse por motivos razonables relacionados con la protección de datos; si no se encuentra una alternativa, el cliente podrá terminar el servicio afectado sin penalización;
- impondrá a cada subencargado, por contrato, las mismas obligaciones de protección de datos de este acuerdo, y seguirá respondiendo de su cumplimiento frente al cliente.
Las herramientas y servicios de terceros contratados a nombre del cliente (por ejemplo, su plataforma de automatización, su API de inteligencia artificial, su CRM o su servicio de mensajería) no son subencargados de MODIRA: el cliente los contrata directamente y son encargados del cliente.

## 8. Transferencias internacionales
MODIRA solo transfiere datos fuera del Espacio Económico Europeo con las garantías del capítulo V del RGPD: decisión de adecuación (incluido el Marco de Privacidad de Datos UE-EE. UU. para proveedores certificados) o cláusulas contractuales tipo de la Comisión Europea. El anexo I indica la garantía de cada subencargado.

## 9. Derechos de los interesados
Si un interesado ejerce ante MODIRA un derecho sobre datos de los que el cliente es responsable, MODIRA lo remitirá al cliente en un plazo máximo de 5 días hábiles, sin responder por su cuenta. MODIRA ayudará al cliente, con medidas técnicas y organizativas apropiadas, a atender esas solicitudes.

## 10. Violaciones de seguridad
MODIRA notificará al cliente, sin dilación indebida y en todo caso en un plazo máximo de 48 horas desde que tenga conocimiento, cualquier violación de la seguridad que afecte a los datos tratados por su cuenta. La notificación incluirá, en la medida en que se conozca:
- la naturaleza de la violación, las categorías y el número aproximado de interesados y registros afectados;
- un punto de contacto;
- las consecuencias probables;
- las medidas adoptadas o propuestas para remediarla y mitigar sus efectos.
Corresponde al cliente notificar a la autoridad de control y a los interesados cuando proceda. MODIRA le ayudará con la información de que disponga.

## 11. Asistencia al cliente
MODIRA ayudará al cliente, teniendo en cuenta la naturaleza del tratamiento y la información disponible, a cumplir sus obligaciones de seguridad, notificación de violaciones, evaluaciones de impacto y consulta previa (artículos 32 a 36 RGPD). Las asistencias que excedan de lo razonable o requieran trabajo significativo se podrán presupuestar.

## 12. Fin del servicio: devolución y supresión
Al terminar el servicio, MODIRA, a elección del cliente comunicada por escrito en los 30 días siguientes, devolverá los datos personales en un formato estructurado y de uso común o los suprimirá, incluidas las copias, salvo que una ley exija conservarlos. Si el cliente no elige, MODIRA los suprimirá pasado ese plazo. Las copias de seguridad se eliminan con su ciclo de conservación de hasta 30 días.
MODIRA retirará sus accesos a los sistemas del cliente y recomendará cambiar las credenciales compartidas. A petición del cliente, certificará la supresión.

## 13. Información y auditorías
MODIRA pondrá a disposición del cliente la información necesaria para demostrar el cumplimiento de este acuerdo y permitirá auditorías, incluidas inspecciones, por el cliente o un auditor autorizado sujeto a confidencialidad. Las auditorías se avisarán con al menos 30 días de antelación, se harán en horario laboral, como máximo una vez al año salvo violación de seguridad o requerimiento de una autoridad, y sin acceso a datos de otros clientes. Cada parte asume sus costes.

## 14. Responsabilidad
Cada parte responde de los daños causados por incumplir sus obligaciones conforme al artículo 82 RGPD. MODIRA responderá como responsable del tratamiento si usa los datos para fines propios o infringe este acuerdo.

## 15. Prevalencia y cambios
En materia de protección de datos, este acuerdo prevalece sobre cualquier otra condición del contrato. MODIRA puede actualizarlo para adaptarlo a cambios normativos o de subencargados, con el aviso del apartado 7. La versión vigente se publica en el sitio web con su número de versión, fecha y huella SHA-256.

## 16. Anexo I. Subencargados autorizados
| Subencargado | Servicio | Ubicación y garantía |
| Supabase, Inc. | Base de datos, almacenamiento de archivos, autenticación y funciones del servidor del Área de Cliente, donde se guardan los documentos y la información de los proyectos | Datos alojados en la Unión Europea. Soporte desde EE. UU.: cláusulas contractuales tipo |
| Google Ireland Ltd. / Google LLC | Almacenamiento cifrado de copias de seguridad y herramientas de trabajo | UE y EE. UU.: DPF y cláusulas contractuales tipo |
| Vercel, Inc. | Alojamiento de la aplicación del Área de Cliente | EE. UU. y red global: DPF y cláusulas contractuales tipo |
| OpenAI | Solo si el alcance del proyecto prevé que MODIRA procese información del cliente con su cuenta de IA | EE. UU.: cláusulas contractuales tipo y, en su caso, DPF |
| Proveedor de análisis antivirus (opcional) | Análisis de archivos subidos, si se activa el servicio externo | EE. UU.: cláusulas contractuales tipo |
La plataforma de automatización n8n que MODIRA usa para desarrollar, probar y supervisar se aloja en equipos propios de MODIRA, sin intervención de terceros.

## 17. Anexo II. Medidas de seguridad
- Control de acceso: cuentas individuales, permisos por función con el mínimo privilegio necesario y retirada de accesos cuando una persona deja de necesitarlos.
- Aislamiento: los datos de cada cliente están separados por políticas de seguridad en la base de datos; ningún cliente puede ver datos de otro.
- Cifrado: comunicaciones cifradas (HTTPS/TLS) y copias de seguridad cifradas.
- Almacenamiento de archivos privado, con enlaces temporales y análisis antivirus con cuarentena.
- Gestión de credenciales del cliente: almacenamiento seguro, uso limitado al servicio y recomendación de rotación al terminar.
- Registro de actividad y de acciones sensibles para trazabilidad.
- Copias de seguridad diarias con ciclo de hasta 30 días y procedimiento de restauración.
- Protección frente a abusos: límites de uso y verificación anti-bots.
- Procedimiento de gestión de incidentes y violaciones de seguridad.
- Confidencialidad y formación del personal.
- Pruebas con datos ficticios o minimizados siempre que es posible.

## 18. Versión
Versión 1.0. En vigor desde el 4 de diciembre de 2026.
$legal$
);

SELECT public.publish_legal_document_version(
  'audit_terms',
  '2.0',
  'Condiciones del diagnóstico gratuito',
  $legal$# Condiciones del diagnóstico gratuito

## 1. Qué es el diagnóstico
El diagnóstico gratuito (también llamado auditoría inicial) es un análisis inicial que MODIRA (Adrián Modino Merino, NIF 06641212P, info@modira.es) ofrece a empresas y profesionales para identificar qué procesos podrían automatizarse. Consiste en:
- la revisión por una persona de MODIRA de la información que envías en el formulario;
- una llamada o videollamada de unos 30 minutos para entender tu caso;
- una valoración honesta de los procesos con más potencial, con una estimación orientativa del ahorro y, si procede, de la solución posible.

## 2. Quién puede solicitarlo
Está dirigido a empresas, profesionales y autónomos para su actividad. Quien lo solicita en nombre de una empresa declara estar autorizado para facilitar la información que envía. MODIRA puede no atender solicitudes que no correspondan a una actividad empresarial, que estén incompletas, que sean duplicadas o que tengan un fin distinto (por ejemplo, venta de servicios a MODIRA).

## 3. Cómo se solicita
Rellenas el formulario con tu nombre, correo, empresa, tamaño de la plantilla y una descripción del proceso. Para enviarlo debes confirmar que has leído la Información de privacidad y aceptar estas condiciones. MODIRA guarda como evidencia la versión y la huella SHA-256 de ambos documentos, la fecha, la dirección IP y el navegador.
Una persona de MODIRA revisa la solicitud y te escribe al correo indicado para acordar la llamada. El formulario tiene límites de uso para evitar abusos.

## 4. Gratuidad y ausencia de compromiso
- El diagnóstico es gratuito y no te obliga a contratar nada.
- Tampoco obliga a MODIRA a presentar una propuesta ni a aceptar un proyecto.
- MODIRA puede ofrecer un número limitado de diagnósticos según su disponibilidad.

## 5. Alcance y resultado
El diagnóstico se basa en la información que facilitas y en una conversación breve. Por eso:
- sus conclusiones y estimaciones de ahorro de tiempo o de costes son orientativas;
- no garantiza que un proceso pueda automatizarse, ni un resultado, ahorro o número de automatizaciones;
- no es un presupuesto ni una oferta vinculante: si quieres seguir, MODIRA preparará el alcance y el presupuesto por el procedimiento de las Condiciones generales de contratación de proyectos;
- no es asesoramiento jurídico, fiscal ni laboral.

## 6. Información que compartes
Comparte solo lo necesario para entender el proceso. No incluyas contraseñas, datos personales de clientes o empleados, ni categorías especiales de datos. Si necesitamos ejemplos, te pediremos que los anonimices.
MODIRA trata como confidencial la información de tu empresa que conozca en el diagnóstico y solo la usa para valorarlo y, si contratas, para el proyecto.

## 7. Propiedad
Las ideas, metodologías y materiales que MODIRA comparte en el diagnóstico siguen siendo de MODIRA. Puedes usarlos internamente para tomar decisiones sobre tu empresa.

## 8. Datos personales
Tus datos se tratan para gestionar la solicitud, contactarte y, si procede, preparar una propuesta, sobre la base de medidas precontractuales que tú solicitas. Si no llegas a contratar, la solicitud se elimina a los 12 meses de la última actuación. Puedes ejercer tus derechos en info@modira.es. Más detalle en la Información de privacidad.
Solicitar el diagnóstico no te suscribe a comunicaciones comerciales.

## 9. Responsabilidad
MODIRA hace el diagnóstico con diligencia profesional. Al ser gratuito y orientativo, MODIRA no responde de las decisiones que tomes basándote solo en él, salvo dolo o culpa grave.

## 10. Legislación
Estas condiciones se rigen por la legislación española. Las controversias se someterán a los juzgados y tribunales de Madrid capital, salvo que una norma imperativa establezca otro fuero.

## 11. Versión
Versión 2.0. En vigor desde el 4 de diciembre de 2026. Sustituye a la versión 1.0 de 14 de septiembre de 2026.
$legal$
);

SELECT public.publish_legal_document_version(
  'ai_usage',
  '2.0',
  'Uso de inteligencia artificial: Modira AI',
  $legal$# Uso de inteligencia artificial: Modira AI

## 1. Qué es Modira AI
Modira AI es un asistente conversacional basado en inteligencia artificial, disponible en www.modira.es. Responde preguntas sobre los servicios de MODIRA, su forma de trabajar y posibles ideas de automatización para empresas.
Cumpliendo el artículo 50 del Reglamento (UE) 2024/1689 de inteligencia artificial, Modira AI se identifica siempre como un sistema de IA: no es una persona. Los textos que genera son respuestas automáticas.

## 2. Para qué sirve y para qué no
Tiene carácter informativo. Sus respuestas pueden contener errores, estar incompletas o no ajustarse a tu caso. No constituyen una oferta, un presupuesto, un compromiso de MODIRA ni asesoramiento profesional (jurídico, fiscal, laboral o técnico). Para analizar tu caso, solicita el diagnóstico gratuito, que hace una persona.
Modira AI no toma decisiones automatizadas con efectos jurídicos o significativos sobre las personas. En particular, no está diseñado para:
- decidir contrataciones o cuestiones de empleo;
- conceder o denegar crédito ni valorar la solvencia;
- evaluar empleados ni clientes;
- fijar precios individualizados para personas;
- adoptar decisiones jurídicas sobre personas.
Es un sistema de riesgo limitado: no entra en ninguna de las categorías de alto riesgo del Reglamento de IA.

## 3. Cómo funciona
Tus mensajes y el historial necesario de la conversación se envían al modelo de lenguaje de OpenAI, que genera la respuesta a partir de las instrucciones de MODIRA sobre sus servicios. MODIRA solicita a OpenAI que no almacene las respuestas generadas y OpenAI no usa los datos enviados por su API para entrenar sus modelos. OpenAI puede conservarlos un plazo limitado, normalmente hasta 30 días, para vigilar abusos, según sus condiciones.
MODIRA no incluye en esas peticiones tu nombre, tu correo ni identificadores internos. Si escribes datos personales dentro de un mensaje, sí forman parte de lo enviado.

## 4. Qué datos se tratan
- El contenido de tus mensajes y de las respuestas.
- El historial necesario para mantener la conversación.
- Un identificador técnico de sesión.
- Un identificador seudonimizado derivado de tu conexión, que solo se usa para aplicar límites de uso.
- El nombre de tu empresa y su sector, si los mencionas: MODIRA puede extraerlos automáticamente para entender mejor la consulta.
No necesitas una cuenta para usar Modira AI. No escribas datos sensibles, contraseñas ni datos de otras personas.

## 5. Conservación
Las conversaciones se guardan en los sistemas de MODIRA durante 90 días desde su creación y después se eliminan automáticamente.
En tu navegador, el historial se guarda solo mientras la pestaña está abierta y un identificador técnico de sesión permanece para aplicar los límites de uso. Puedes borrar ambos con el botón «Nueva conversación».

## 6. Revisión por personas
Personal autorizado de MODIRA, sujeto a confidencialidad, puede revisar las conversaciones para entender qué necesidades plantean los usuarios, detectar errores del asistente y mejorar sus servicios y contenidos. MODIRA no usa las conversaciones para entrenar modelos de IA. Puedes oponerte a esta revisión escribiendo a info@modira.es.

## 7. Límites de uso
Para evitar abusos, el servicio limita el número de mensajes por sesión y por periodo, y la longitud de cada mensaje (por ejemplo, un máximo de 2.000 caracteres). Si alcanzas un límite, el asistente te lo indicará y te ofrecerá otras vías de contacto. MODIRA puede bloquear usos abusivos, intentos de manipular el asistente o de obtener contenido ilícito.

## 8. IA en los servicios de MODIRA
Algunas soluciones que MODIRA implanta para sus clientes usan IA (por ejemplo, para leer documentos o clasificar correos). En esos casos, la solución incluye revisiones humanas en los pasos que lo requieren y el cliente, como responsable de su uso, decide cómo informa a las personas afectadas. Estas soluciones se rigen por el contrato de cada proyecto.

## 9. Más información y derechos
Este documento resume y completa la Información de privacidad, que es el texto que rige el tratamiento de tus datos. Puedes ejercer tus derechos o hacer preguntas sobre Modira AI escribiendo a info@modira.es.

## 10. Versión
Versión 2.0. En vigor desde el 4 de diciembre de 2026. Sustituye a la página informativa anterior sobre Modira AI.
$legal$
);
