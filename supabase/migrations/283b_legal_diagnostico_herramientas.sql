-- ============================================================================
-- 283b · Condiciones del diagnóstico 3.3 e Información de privacidad 3.4
-- ============================================================================
-- El formulario del diagnóstico pregunta, de forma opcional, por las herramientas
-- que usa la empresa (283a). Los dos textos enumeraban los datos del formulario,
-- así que las añaden (condiciones, apartado 3; privacidad, apartado 4.4).
-- También corrigen que el sector «no se guarda»: el formulario lo añade a la
-- descripción desde la web de 2026-12-02, así que sí se guarda con la solicitud.
-- Decisión del titular, 2026-12-12. Se aplican desde su publicación.
-- Cada bloque comprueba la huella SHA-256 frente a supabase/legal/*.md; si no
-- coincide, aborta sin publicar. Aplicar después de 283a, en la misma ventana.
-- Reversión: docs/qa/formulario-diagnostico/reversion-283b.sql (fuera del repo).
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
Rellenas el formulario con tu nombre, correo, empresa, tamaño de la plantilla y una descripción de los procesos o tareas que te gustaría automatizar. El sector y las herramientas que usáis (por ejemplo, hojas de cálculo, correo, WhatsApp o tu programa de facturación) son opcionales; si los indicas, se guardan con la solicitud para preparar la respuesta. Para enviarlo debes confirmar que has leído la Información de privacidad y aceptar estas condiciones. MODIRA guarda como evidencia la versión y la huella SHA-256 de ambos documentos, la fecha, la dirección IP y el navegador.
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
Versión 3.3. En vigor desde su publicación en esta página y aplicable a las solicitudes enviadas desde entonces. Sustituye a la versión 3.2 de 12 de diciembre de 2026: el formulario pregunta, de forma opcional, por las herramientas que usáis, y el sector y las herramientas, si los indicas, se guardan con la solicitud (apartado 3). El resto no cambia.
La versión 3.2, de 12 de diciembre de 2026, había sustituido a la 3.1: el diagnóstico pasó a hacerse por escrito, con la respuesta por correo en menos de 24 horas y sin cita (apartados 1, 3 y 5).
La versión 3.1, de 9 de diciembre de 2026, había sustituido a la 3.0 para precisar que el sector no se guarda (apartado 3) y los plazos de conservación de la ficha de contacto y de la evidencia de aceptación (apartado 8).
La versión 3.0, de 9 de diciembre de 2026, había sustituido a la 2.0 de 4 de diciembre de 2026 para actualizar el nombre de las Condiciones generales de contratación de proyectos y hosting.
$legal$;
BEGIN
  IF encode(extensions.digest(convert_to(v_contenido, 'UTF8'), 'sha256'), 'hex') <> '3baeea23f5c6b80a368fe9de67f2911b37b419e9f6668e5e5c41ababa4f03b96' THEN
    RAISE EXCEPTION '283b: el texto de audit_terms no coincide con supabase/legal/audit_terms.md';
  END IF;
  PERFORM public.publish_legal_document_version('audit_terms', '3.3', 'Condiciones del diagnóstico gratuito', v_contenido);
END
$publicar$;

DO $publicar$
DECLARE
  v_contenido text := $legal$# Información de privacidad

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
Cuando MODIRA trata datos personales por cuenta de una empresa cliente (por ejemplo, los datos que circulan por las automatizaciones que implanta, aloja o mantiene), MODIRA actúa como encargado del tratamiento. En ese caso el responsable es la empresa cliente y se aplica el Acuerdo de encargo del tratamiento publicado en este sitio web. Si eres una persona cuyos datos trata una empresa cliente de MODIRA, dirígete a esa empresa para ejercer tus derechos.

## 3. Resumen de los tratamientos
| Tratamiento | Para qué | Base jurídica | Cuánto tiempo |
| Navegación y seguridad del sitio web | Servir las páginas, evitar ataques y abusos | Interés legítimo en la seguridad (art. 6.1.f RGPD) | Registros técnicos del proveedor de alojamiento: plazo breve fijado por el proveedor |
| Preferencias de cookies | Guardar y acreditar tu elección | Obligación legal (art. 6.1.c RGPD, art. 22.2 LSSI-CE) | 24 meses en tu navegador; el registro sin identificadores se conserva mientras sea necesario para acreditar el consentimiento |
| Analítica web | Saber qué páginas ayudan más y medir campañas | Consentimiento (art. 6.1.a RGPD) | Google Analytics: como máximo 14 meses. Métricas propias: 13 meses |
| Diagnóstico gratuito | Atender tu solicitud y preparar, en su caso, una propuesta | Medidas precontractuales a petición tuya (art. 6.1.b RGPD) | 12 meses desde la última actuación, se contrate o no; si se contrata, los datos necesarios pasan al expediente del cliente |
| Modira AI | Responder a tus preguntas y mejorar el servicio | Interés legítimo (art. 6.1.f RGPD) en atender consultas y mejorar los servicios | 90 días |
| Cuenta del Área de Cliente | Darte acceso seguro y gestionar tu cuenta | Ejecución del contrato (art. 6.1.b RGPD) | Mientras la cuenta esté activa. Al cerrarla se suprime o se anonimiza (apartado 11) |
| Proyectos, presupuestos y firma | Preparar, aceptar y ejecutar los proyectos contratados | Ejecución del contrato y medidas precontractuales (art. 6.1.b RGPD) | Durante la relación y 6 años después (art. 30 Código de Comercio) |
| Apertura de presupuestos | Saber si has abierto el presupuesto que pediste, para hacer el seguimiento de la oferta | Interés legítimo en el seguimiento de una oferta solicitada por una empresa (art. 6.1.f RGPD) | 12 meses desde la última apertura. Al cerrar la cuenta se borra |
| Mantenimiento Modira Care | Prestar el servicio, registrar horas e incidencias | Ejecución del contrato (art. 6.1.b RGPD) | Durante el contrato y 6 años después |
| Facturación y pagos | Cobrar, emitir facturas y cumplir obligaciones fiscales | Contrato y obligación legal (art. 6.1.b y 6.1.c RGPD) | 6 años desde el cierre del ejercicio (art. 30 Código de Comercio; art. 66 Ley General Tributaria) |
| Soporte | Resolver incidencias y consultas | Ejecución del contrato (art. 6.1.b RGPD) | Durante la relación. Al cerrar la cuenta se suprime el contenido de las solicitudes |
| Valoración del soporte | Conocer tu opinión sobre la atención recibida y mejorar el servicio (voluntaria) | Interés legítimo en mejorar el servicio (art. 6.1.f RGPD) | Durante la relación. Al cerrar la cuenta se borra el comentario y la nota deja de estar vinculada a ti |
| Evidencias de aceptación | Acreditar qué documento aceptaste, cuándo y desde dónde | Obligación legal (arts. 7.1 RGPD y 27-28 LSSI-CE) e interés legítimo en la defensa de reclamaciones | Mientras exista la cuenta y, después, hasta 6 años desde cada aceptación; las del diagnóstico, 6 años desde la solicitud. Después se eliminan de forma automática |
| Seguridad y registros de actividad | Proteger cuentas, evitar fraudes y abusos, trazabilidad | Interés legítimo y obligación de seguridad (arts. 6.1.f y 32 RGPD) | Límites de uso: horas o días. Registros de actividad y de cambios de seguridad: 12 meses |
| Gestión comercial (CRM) | Seguimiento de contactos profesionales interesados en los servicios | Interés legítimo en la relación comercial con empresas (art. 6.1.f RGPD) | 24 meses desde el último contacto si no se contrata |
| Comunicaciones comerciales | No se envían. Si se envían, novedades sobre servicios | Consentimiento, o interés legítimo para clientes sobre servicios similares (art. 21.2 LSSI-CE) | Hasta que te des de baja o retires el consentimiento |
| Ejercicio de derechos y cierre de cuenta | Atender tus solicitudes y acreditar cómo se atendieron | Obligación legal (art. 6.1.c RGPD) | 3 años desde la respuesta (plazo de prescripción de infracciones, art. 78 LOPDGDD) |
| Copias de seguridad | Recuperar el servicio ante incidentes | Obligación de seguridad (art. 32 RGPD) | Ciclo de 7 copias; cada copia se sustituye por una más reciente |
Cuando un plazo termina, los datos se eliminan o se anonimizan. Si deben conservarse por una obligación legal o para la defensa de posibles reclamaciones, se bloquean: se apartan del uso ordinario y solo se ponen a disposición de jueces, tribunales y autoridades competentes durante el plazo de prescripción (artículo 32 LOPDGDD).

## 4. Detalle de cada tratamiento

### 4.1 Navegación y seguridad del sitio web
Al visitar el sitio web, la infraestructura de alojamiento (Vercel) recibe datos técnicos de la conexión: dirección IP, navegador, sistema operativo, página solicitada, fecha y hora. Se usan para servir las páginas y proteger el sitio frente a ataques. MODIRA no los usa para identificarte.
Las funciones del servidor que reciben métricas o consultas a Modira AI no guardan tu dirección IP: la transforman con una función criptográfica (hash con clave secreta) y usan el resultado solo para aplicar límites de uso. El registro de tu decisión sobre cookies y el formulario de diagnóstico limitan el uso con un resumen criptográfico de la IP, que se borra en horas; el diagnóstico guarda además la IP como evidencia de aceptación (apartado 4.10). Ese identificador técnico es un dato seudonimizado, no anónimo.

### 4.2 Preferencias de cookies
Tu decisión sobre cookies se guarda en tu navegador durante 24 meses. Además, MODIRA registra cada decisión con tres datos: si aceptaste la analítica, la versión de la política y la fecha. Ese registro no contiene IP, correo, nombre ni identificadores de navegador. Más detalle en la Política de cookies.

### 4.3 Analítica web
Solo si aceptas las cookies analíticas:
- Google Analytics 4 mide visitas y uso del sitio web con cookies propias de Google (_ga). MODIRA no activa funciones publicitarias, de remarketing ni de señales de Google; las señales de publicidad del modo de consentimiento quedan siempre denegadas. Los datos de usuario y eventos se conservan en Google Analytics como máximo 14 meses.
- Las métricas propias de MODIRA registran solo algunos eventos de uso (por ejemplo, empezar el formulario de diagnóstico, iniciar el chat o pulsar un enlace de contacto), con la página en que ocurren, la página de origen y los parámetros de campaña (UTM). No registran cada página vista. Se asocian a un identificador aleatorio guardado en tu navegador (modira_anon_id) y a un identificador de sesión. Es un dato seudonimizado: no contiene tu nombre ni tu correo, pero distingue a tu navegador de otros. Los eventos se eliminan a los 13 meses.
MODIRA no relaciona tu navegación con tu solicitud de diagnóstico. Si rechazas o retiras el consentimiento, se borran del navegador las cookies de Google Analytics y el identificador propio, y dejan de enviarse métricas.
Puedes consultar el detalle de cada cookie y su duración en la Política de cookies.

### 4.4 Diagnóstico gratuito
Cuando lo solicitas tratamos tu nombre, correo electrónico, empresa, tamaño de la plantilla y la descripción de los procesos o tareas que quieres automatizar. El sector y las herramientas que usáis en la empresa son opcionales: si los indicas, se guardan con la solicitud para preparar la respuesta. Si aceptaste la analítica, el sector se usa además como dato de medición; las herramientas, no. También registramos que leíste esta información y que aceptaste las Condiciones del diagnóstico gratuito: la versión y huella de cada documento, la fecha, la dirección IP y el navegador.
Los usamos para estudiar tu caso, contactarte y, si procede, preparar una propuesta. Una persona de MODIRA revisa cada solicitud. Solicitar el diagnóstico no te suscribe a comunicaciones comerciales.
Los campos marcados como obligatorios son necesarios para atender la solicitud: sin ellos no podemos hacer el diagnóstico.

### 4.5 Modira AI
Cuando usas el asistente tratamos el contenido de tus mensajes y las respuestas, el historial de la conversación, un identificador técnico de sesión y el identificador seudonimizado de conexión usado para limitar el uso. Si en la conversación mencionas el nombre de tu empresa o su sector, MODIRA puede extraerlos de forma automática, con una petición adicional al mismo proveedor, para contextualizar la consulta.
Los mensajes y el historial necesario para responder se envían a OpenAI, que genera la respuesta. MODIRA le pide que no conserve la conversación para mejorar sus modelos. MODIRA no incluye en esa petición tu nombre, correo, identificadores internos ni el identificador de conexión. Si escribes datos personales en un mensaje, esos datos sí forman parte de lo que se envía. No escribas datos sensibles ni datos de otras personas.
Personal autorizado de MODIRA puede revisar las conversaciones para entender qué necesidades plantean los usuarios y mejorar sus servicios y contenidos. MODIRA ha ponderado este interés legítimo frente a tus derechos: las conversaciones se borran a los 90 días, el acceso está limitado y puedes oponerte escribiendo a info@modira.es.
Modira AI se identifica siempre como inteligencia artificial y no toma decisiones automatizadas con efectos jurídicos sobre ti. Más detalle en el documento «Uso de inteligencia artificial».

### 4.6 Cuenta del Área de Cliente
Para registrarte tratamos tu nombre, correo electrónico, teléfono (opcional), empresa, la confirmación de que eres mayor de edad y la contraseña. La contraseña la gestiona el servicio de autenticación (Supabase Auth) de forma cifrada: MODIRA no la conoce ni la guarda en sus tablas.
También tratamos la fecha de alta, el estado de la cuenta, las sesiones activas y los datos fiscales de tu empresa necesarios para presupuestar y facturar (razón social, NIF, domicilio fiscal y régimen de IVA). La verificación anti-bots del registro e inicio de sesión usa Cloudflare Turnstile.
Las notificaciones del Área de Cliente se eliminan a los 90 días.
Si actúas en nombre de una empresa, otras personas autorizadas de esa misma empresa pueden ver la información compartida de la empresa (proyectos, presupuestos, facturas y documentos) según su función.

### 4.7 Proyectos, presupuestos y firma
Para preparar y ejecutar proyectos tratamos la información que compartes sobre tus procesos, los documentos que subes, el alcance aprobado, los presupuestos, los mensajes y el estado de las tareas. MODIRA valida cada archivo subido (tipo real, tamaño y contenido activo en los PDF) y, cuando el análisis antivirus está activo, lo analiza antes de ponerlo a disposición. Los archivos rechazados se eliminan.
Cuando aceptas un presupuesto, registramos la lectura del documento oficial, tu firma manuscrita digital (la imagen de la firma que dibujas), el PDF firmado y sus huellas SHA-256, la fecha, la dirección IP y el navegador. Así queda constancia de qué versión exacta aceptaste.
Cuando abres en el Área de Cliente un presupuesto o su PDF, registramos qué usuario lo abrió, qué versión, la fecha de la primera y de la última apertura y cuántas veces. Solo lo ve el personal de MODIRA que gestiona presupuestos, para saber si la oferta te ha llegado y hacer el seguimiento. No registramos la IP ni el navegador para este fin. Se conserva 12 meses desde la última apertura y se borra al cerrar la cuenta. Puedes oponerte escribiendo a info@modira.es: desde que recibimos tu oposición borramos ese registro y dejamos de hacerlo.

### 4.8 Mantenimiento Modira Care
Tratamos el plan contratado, los proyectos y automatizaciones cubiertos, las incidencias, las tareas y el tiempo dedicado. En el Área de Cliente ves el resumen de horas, tareas visibles y estado de tus automatizaciones. Las notas internas y los nombres de las personas que trabajan en cada tarea no se muestran.
Para vigilar las automatizaciones que aloja o mantiene, MODIRA sincroniza desde la plataforma de automatización (n8n) metadatos técnicos: nombre del flujo, estado de cada ejecución, fecha y, si falla, el paso y el mensaje de error (como máximo 2.000 caracteres). Si ese mensaje contiene datos personales de tus clientes o empleados, MODIRA los trata como encargado del tratamiento, según el Acuerdo de encargo del tratamiento.

### 4.9 Facturación y pagos
Tratamos los datos de facturación de tu empresa, importes, impuestos, estado de pago y los identificadores de las operaciones. Los pagos con tarjeta se hacen en la pasarela de Stripe: MODIRA no recibe ni guarda el número completo de la tarjeta. Stripe trata los datos del pago como encargado de MODIRA y, para sus propias obligaciones (prevención del fraude, normativa de pagos y blanqueo de capitales), como responsable independiente.

### 4.10 Evidencias de aceptación
Cada vez que aceptas o declaras haber leído un documento legal (registro, diagnóstico, presupuesto, mantenimiento) guardamos: usuario y empresa, documento, versión y huella SHA-256, tipo de acción, fecha y hora, dirección IP y navegador. Esto permite acreditar la contratación electrónica y tu consentimiento.

### 4.11 Seguridad y registros de actividad
Registramos acciones relevantes en la plataforma (por ejemplo, inicio de sesión, cambios de datos, descargas de documentos) con el usuario, la empresa, la acción, el recurso afectado y la fecha. Se usan para seguridad, trazabilidad e investigación de incidencias y se eliminan a los 12 meses, salvo que deban conservarse por un incidente o reclamación concretos. El registro de cambios de seguridad (cambios de rol, estado o empresa de una cuenta y de permisos) sigue la misma regla.

### 4.12 Gestión comercial (CRM)
Si contactas con MODIRA, solicitas el diagnóstico o te registras en el Área de Cliente, se crea una ficha de contacto profesional con tu nombre, correo, teléfono, empresa, el origen del contacto, el estado de la relación y notas de seguimiento. Se usa para gestionar la relación comercial con tu empresa. La ficha se elimina a los 24 meses del último contacto si no llegas a contratar. Puedes oponerte en cualquier momento.

### 4.13 Comunicaciones comerciales
MODIRA no envía boletines ni campañas comerciales por correo. Si empieza a hacerlo, solo los enviará si lo has consentido o si ya eres cliente y se refieren a servicios similares a los contratados. Cada comunicación incluye una forma sencilla y gratuita de darte de baja. Las comunicaciones necesarias para el servicio (seguridad de la cuenta, avisos de facturación, cambios en las condiciones) no son comerciales y no requieren consentimiento.

### 4.14 Copias de seguridad
MODIRA hace copias de seguridad cifradas de la base de datos, que se guardan en un almacenamiento en la nube de Google (Google Drive) con acceso restringido. Se conservan las 7 copias más recientes y cada copia nueva sustituye a la más antigua. Un dato eliminado puede permanecer en las copias hasta que se sobrescriben, sin usarse para ningún otro fin.

### 4.15 Soporte y valoración de la atención
Para resolver tus solicitudes de soporte tratamos su contenido, los mensajes y los archivos que adjuntas, y qué persona de MODIRA la atiende y el tiempo dedicado. El personal de MODIRA también puede abrir una solicitud en nombre de tu empresa, por ejemplo cuando lo pides por teléfono; la verás en el Área de Cliente.
Al cerrarse una solicitud puedes valorar la atención de 1 a 5 y dejar un comentario. Es voluntario y se hace una sola vez por solicitud. Lo ven las personas de MODIRA que gestionan el soporte y la dirección. Al cerrar la cuenta se borra el comentario y la nota se conserva sin vincularla a ti.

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
| Supabase, Inc. | Base de datos, autenticación, almacenamiento de archivos y funciones del servidor | Datos alojados en la Unión Europea (Fráncfort, Alemania). Soporte desde EE. UU.: cláusulas contractuales tipo (CCT) |
| Hetzner Online GmbH | Servidores en los que MODIRA ejecuta las automatizaciones de sus clientes (hosting) y el proceso que sincroniza su estado con el Área de Cliente | Alemania; centros de datos en la Unión Europea |
| Vercel, Inc. | Alojamiento y distribución del sitio web y del Área de Cliente | Red global con servidores en la UE. EE. UU.: Marco de Privacidad de Datos UE-EE. UU. (DPF) y CCT |
| Stripe Payments Europe, Ltd. | Pagos con tarjeta y suscripciones | Irlanda (UE). Transferencias a Stripe, Inc. (EE. UU.): DPF y CCT |
| OpenAI | Generación de respuestas de Modira AI | EE. UU.: CCT incluidas en su acuerdo de tratamiento de datos y, en su caso, DPF |
| Google Ireland Ltd. / Google LLC | Google Analytics (solo con consentimiento) y almacenamiento de copias de seguridad (Google Drive) | UE y EE. UU.: DPF y CCT |
| Cloudflare, Inc. | Verificación anti-bots (Turnstile) | EE. UU.: DPF y CCT |
| Hostinger International Ltd. | Dominio, DNS y correo electrónico de MODIRA | Unión Europea (Chipre) |
| Cloudmersive (opcional) | Análisis antivirus de archivos subidos, solo si se activa el servicio externo; si no, los archivos pasan una validación en la infraestructura de MODIRA | EE. UU.: CCT |
Las cuentas en servicios de terceros que usan las automatizaciones de cada cliente (por ejemplo, WhatsApp Business, su correo o una API de inteligencia artificial) son del cliente, están a su nombre y se rigen por sus contratos con esos proveedores: no son proveedores de MODIRA.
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
Escribe a info@modira.es con el asunto «Protección de datos», indicando qué derecho ejerces. Si no podemos comprobar tu identidad por el correo desde el que escribes, te pediremos lo mínimo necesario para verificarla. Respondemos en un mes, ampliable dos meses más en casos complejos, avisándote dentro del primer mes. MODIRA registra cada solicitud con su fecha de recepción, su plazo y la respuesta dada.
La copia de tus datos (acceso y portabilidad) se entrega en un archivo estructurado en formato JSON con tu perfil, los datos de tu empresa, proyectos, presupuestos, facturas emitidas, solicitudes de soporte y evidencias de aceptación.
Para retirar el consentimiento de cookies usa «Configurar cookies», al pie de cualquier página. Para darte de baja de comunicaciones comerciales usa el enlace del propio mensaje.
Si consideras que no hemos atendido bien tu solicitud, puedes reclamar ante la Agencia Española de Protección de Datos (AEPD), C/ Jorge Juan 6, 28001 Madrid, www.aepd.es.

## 11. Cierre de la cuenta
Puedes solicitar el cierre de tu cuenta desde el Área de Cliente o escribiendo a info@modira.es. MODIRA revisa la solicitud y la ejecuta. Mientras haya un proyecto en curso, un contrato de mantenimiento activo o una factura pendiente de pago, el cierre se completa cuando esa situación termina; tener facturas ya pagadas no impide cerrar la cuenta.
Si tu cuenta no tiene facturas emitidas, se elimina por completo junto con sus datos.
Si tiene facturas emitidas, la ley obliga a conservarlas y la cuenta se suprime por anonimización:
- se borran tus conversaciones con Modira AI, tus notificaciones, tus solicitudes de diagnóstico y tu ficha de contacto comercial;
- tu nombre, correo y teléfono se sustituyen por valores anónimos en tu cuenta y en la ficha de cliente, y se retiran del registro de cambios de seguridad;
- se borra el contenido de tus solicitudes de soporte y el comentario de tus valoraciones, y los registros de actividad dejan de estar vinculados a ti;
- se borra el registro de los presupuestos que abriste;
- se revocan tus sesiones, tu contraseña y tu verificación en dos pasos, y el acceso queda bloqueado de forma permanente.
Se conservan bloqueadas, sin uso ordinario, las facturas con los datos fiscales que figuran en ellas y las evidencias de aceptación y firma de los contratos, hasta que terminen los plazos del apartado 3. MODIRA guarda constancia de la supresión sin conservar tus datos identificativos.

## 12. Seguridad
MODIRA aplica medidas técnicas y organizativas adecuadas al riesgo (artículo 32 RGPD), entre ellas:
- autenticación con contraseña robusta y verificación anti-bots;
- verificación en dos pasos (código de una aplicación de autenticación) obligatoria para todo el personal de MODIRA con acceso a la plataforma, comprobada en la base de datos antes de mostrar cualquier dato;
- separación estricta de los datos de cada empresa mediante políticas de seguridad en la base de datos;
- control de acceso por funciones para el personal de MODIRA y obligación de confidencialidad;
- cifrado de las comunicaciones (HTTPS) y almacenamiento privado de documentos con enlaces temporales;
- validación de archivos y, cuando está activo, análisis antivirus, con cuarentena de archivos sospechosos;
- límites de uso frente a abusos y registros de seguridad;
- copias de seguridad cifradas.
Si se produce una violación de seguridad que afecte a tus datos, MODIRA la notificará a la AEPD en 72 horas cuando sea probable un riesgo para tus derechos y te la comunicará sin demora si el riesgo es alto (artículos 33 y 34 RGPD).

## 13. Menores
Los servicios de MODIRA se dirigen a empresas y profesionales. Para crear una cuenta debes declarar que eres mayor de edad. MODIRA no trata conscientemente datos de menores de 14 años.

## 14. Cambios en esta información
MODIRA actualizará esta información cuando cambien los tratamientos, los proveedores o la normativa. La versión vigente está siempre publicada en esta página con su número de versión, fecha de entrada en vigor y huella SHA-256, y las anteriores se conservan. Si el cambio es relevante, te avisaremos por correo o en el Área de Cliente. Si un nuevo tratamiento necesita tu consentimiento, te lo pediremos antes de empezarlo; mientras no lo des, no se aplica.

## 15. Versión
Versión 3.4. En vigor desde su publicación en esta página. Sustituye a la versión 3.3 de 12 de diciembre de 2026. En el diagnóstico gratuito, el formulario pregunta, de forma opcional, por las herramientas que usáis, y el sector y las herramientas, si los indicas, se guardan con la solicitud (apartado 4.4). El resto no cambia.
La versión 3.3, de 12 de diciembre de 2026, había sustituido a la 3.2 de 9 de diciembre de 2026. Añadía dos tratamientos nuevos, que empezaban solo cuando esa versión estaba en vigor:
- el registro de la apertura de presupuestos en el Área de Cliente, para el seguimiento de la oferta (apartados 3, 4.7 y 11);
- la valoración voluntaria de la atención al cerrar una solicitud de soporte, y la posibilidad de que el personal abra una solicitud en nombre de tu empresa (apartados 3, 4.15 y 11).
La versión 3.2, de 9 de diciembre de 2026, había sustituido a la 3.1. Ajustaba el texto a lo que hacen los sistemas, sin tratamientos nuevos:
- métricas propias: solo eventos de uso, no páginas vistas, y MODIRA no relaciona la navegación con el diagnóstico (apartado 4.3);
- cómo se limitan los abusos con la IP en cada formulario (apartado 4.1) y que el sector del diagnóstico no se guarda (apartado 4.4);
- la ficha de contacto profesional también se crea al registrarse en el Área de Cliente (apartado 4.12);
- plazos: diagnóstico, evidencias de aceptación, registro de cambios de seguridad y notificaciones (apartados 3, 4.6 y 4.11); al suprimir la cuenta, sus datos se retiran también del registro de cambios de seguridad (apartado 11);
- validación de archivos y antivirus cuando está activo (apartados 4.7, 8 y 12).
La versión 3.1, de 9 de diciembre de 2026, había sustituido a la 3.0 con estos cambios:
- las automatizaciones de los clientes se ejecutan en servidores de MODIRA alojados por Hetzner Online GmbH en la Unión Europea (apartado 8);
- aclara que las cuentas en servicios de terceros que usan las automatizaciones son de cada cliente (apartado 8).
$legal$;
BEGIN
  IF encode(extensions.digest(convert_to(v_contenido, 'UTF8'), 'sha256'), 'hex') <> '2d741d5c3241d0af177a083d014a2a92c0aa51640cf5bc1bb6852e4b853c3c13' THEN
    RAISE EXCEPTION '283b: el texto de privacy_information no coincide con supabase/legal/privacy_information.md';
  END IF;
  PERFORM public.publish_legal_document_version('privacy_information', '3.4', 'Información de privacidad', v_contenido);
END
$publicar$;
