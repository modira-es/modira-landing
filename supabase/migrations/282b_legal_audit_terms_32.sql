-- ============================================================================
-- 282b · Condiciones del diagnóstico gratuito 3.2 (diagnóstico por escrito)
-- ============================================================================
-- El diagnóstico deja de incluir una conversación de unos 30 minutos: MODIRA
-- analiza la solicitud y envía la respuesta por escrito al correo indicado en
-- menos de 24 horas naturales (apartados 1, 3 y 5). Decisión del titular,
-- 2026-12-12. Se aplica a las solicitudes enviadas desde su publicación; las
-- anteriores conservan la aceptación de la 3.1. Numerada 282b para no ocupar la
-- 283, reservada a los precios live de Stripe.
-- El bloque comprueba la huella SHA-256 del texto frente a
-- supabase/legal/audit_terms.md; si no coincide, aborta sin publicar.
-- Reversión: docs/qa/diagnostico-24h/reversion-282b.sql (fuera del repo).
-- ============================================================================

DO $publicar$
DECLARE
  v_contenido text := $legal$# Condiciones del diagnóstico gratuito

## 1. Qué es el diagnóstico
El diagnóstico gratuito (también llamado auditoría inicial) es un análisis inicial que MODIRA (Adrián Modino Merino, NIF 06641212P, info@modira.es) ofrece a empresas y profesionales para identificar qué procesos podrían automatizarse. Consiste en:
- el análisis por una persona de MODIRA de la información que envías en el formulario;
- una respuesta por escrito, preparada por una persona de MODIRA, que te envía desde info@modira.es al correo indicado en menos de 24 horas desde que recibe la solicitud, también en fin de semana o festivo, con una valoración honesta de los procesos con más potencial, cómo podrían automatizarse, una estimación orientativa del ahorro y, si procede, la solución posible.
El diagnóstico se hace por escrito y no requiere fijar ninguna cita. Si después quieres comentar la respuesta, puedes pedirlo contestando a ese correo.

## 2. Quién puede solicitarlo
Está dirigido a empresas, profesionales y autónomos para su actividad. Quien lo solicita en nombre de una empresa declara estar autorizado para facilitar la información que envía. MODIRA puede no atender solicitudes que no correspondan a una actividad empresarial, que estén incompletas, que sean duplicadas o que tengan un fin distinto (por ejemplo, venta de servicios a MODIRA).

## 3. Cómo se solicita
Rellenas el formulario con tu nombre, correo, empresa, tamaño de la plantilla y una descripción del proceso. El sector es opcional y no se guarda con la solicitud. Para enviarlo debes confirmar que has leído la Información de privacidad y aceptar estas condiciones. MODIRA guarda como evidencia la versión y la huella SHA-256 de ambos documentos, la fecha, la dirección IP y el navegador.
Una persona de MODIRA analiza la solicitud y te envía la respuesta al correo indicado en el plazo del apartado 1. Si falta información para valorarla, o si MODIRA no puede atenderla por disponibilidad (apartado 4), te lo dirá en ese mismo plazo. Si no ves la respuesta, revisa la carpeta de correo no deseado o escribe a info@modira.es. El formulario tiene límites de uso para evitar abusos.

## 4. Gratuidad y ausencia de compromiso
- El diagnóstico es gratuito y no te obliga a contratar nada.
- Tampoco obliga a MODIRA a presentar una propuesta ni a aceptar un proyecto.
- MODIRA puede ofrecer un número limitado de diagnósticos según su disponibilidad.

## 5. Alcance y resultado
El diagnóstico se basa solo en la información que facilitas en el formulario y, si la amplías, por correo. Por eso:
- sus conclusiones y estimaciones de ahorro de tiempo o de costes son orientativas;
- no garantiza que un proceso pueda automatizarse, ni un resultado, ahorro o número de automatizaciones;
- no es un presupuesto ni una oferta vinculante: si quieres seguir, MODIRA preparará el alcance y el presupuesto por el procedimiento de las Condiciones generales de contratación de proyectos y hosting;
- no es asesoramiento jurídico, fiscal ni laboral.

## 6. Información que compartes
Comparte solo lo necesario para entender el proceso. No incluyas contraseñas, datos personales de clientes o empleados, ni categorías especiales de datos. Si necesitamos ejemplos, te pediremos que los anonimices.
MODIRA trata como confidencial la información de tu empresa que conozca en el diagnóstico y solo la usa para valorarlo y, si contratas, para el proyecto.

## 7. Propiedad
Las ideas, metodologías y materiales que MODIRA comparte en el diagnóstico siguen siendo de MODIRA. Puedes usarlos internamente para tomar decisiones sobre tu empresa.

## 8. Datos personales
Tus datos se tratan para gestionar la solicitud, contactarte y, si procede, preparar una propuesta, sobre la base de medidas precontractuales que tú solicitas. La solicitud se elimina a los 12 meses de la última actuación. La ficha de contacto profesional que se crea con ella se elimina a los 24 meses del último contacto si no contratas, y la evidencia de aceptación (versión, huella, fecha, IP y navegador) se conserva 6 años para poder acreditarla. Puedes ejercer tus derechos en info@modira.es. Más detalle en la Información de privacidad.
Solicitar el diagnóstico no te suscribe a comunicaciones comerciales.

## 9. Responsabilidad
MODIRA hace el diagnóstico con diligencia profesional. Al ser gratuito y orientativo, MODIRA no responde de las decisiones que tomes basándote solo en él, salvo dolo o culpa grave.

## 10. Legislación
Estas condiciones se rigen por la legislación española. Las controversias se someterán a los juzgados y tribunales de Madrid capital, salvo que una norma imperativa establezca otro fuero.

## 11. Versión
Versión 3.2. En vigor desde el 12 de diciembre de 2026 y aplicable a las solicitudes enviadas desde esa fecha. Sustituye a la versión 3.1 de 9 de diciembre de 2026: el diagnóstico pasa a hacerse por escrito, con la respuesta por correo en menos de 24 horas y sin cita (apartados 1, 3 y 5). El resto no cambia.
La versión 3.1, de 9 de diciembre de 2026, había sustituido a la 3.0 para precisar que el sector no se guarda (apartado 3) y los plazos de conservación de la ficha de contacto y de la evidencia de aceptación (apartado 8).
La versión 3.0, de 9 de diciembre de 2026, había sustituido a la 2.0 de 4 de diciembre de 2026 para actualizar el nombre de las Condiciones generales de contratación de proyectos y hosting.
$legal$;
BEGIN
  IF encode(extensions.digest(convert_to(v_contenido, 'UTF8'), 'sha256'), 'hex') <> 'ce052355bb72345fb5cbc8db5091db59ecc7a1a1a759bcf9db2c3421121273ff' THEN
    RAISE EXCEPTION '282b: el texto de audit_terms no coincide con supabase/legal/audit_terms.md';
  END IF;
  PERFORM public.publish_legal_document_version('audit_terms', '3.2', 'Condiciones del diagnóstico gratuito', v_contenido);
END
$publicar$;
