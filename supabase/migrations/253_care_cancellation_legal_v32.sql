-- ============================================================================
-- 253 · Baja de Modira Care sin preaviso: condiciones de Care 3.2
-- ============================================================================
-- Decisión del titular (2026-12-09): la baja de Modira Care se pide en
-- cualquier momento, sin preaviso de 7 días, y tiene efecto al final del
-- periodo ya pagado, sin cobrar ninguna renovación más (igual que el hosting).
-- El cambio de comportamiento vive en la Edge Function maintenance-stripe
-- (requestCancellation y logic.ts). La base de datos no necesita cambios de
-- tablas: maintenance_contracts_cancel_dates_check (049) se cumple igual
-- (cancel_requested_at siempre se rellena), y las coberturas (216, 224, 225)
-- ya toman fecha_fin o cancel_effective_at − 1 día como último día.
-- Esta migración publica la versión 3.2 de los dos documentos de Care
-- con publish_legal_document_version (227/230). No toca versiones ni
-- aceptaciones anteriores. Cada bloque comprueba la huella SHA-256 del texto
-- frente a supabase/legal/<tipo>.md; si no coincide, aborta sin publicar.
-- La parte 03 da a service_role permiso para ejecutar notify_workers: la
-- función avisa a Contabilidad (permiso invoices.create) cuando anula una
-- renovación ya numerada por una baja, para que emita la rectificativa. Hoy
-- service_role no puede llamarla ni escribir en notifications (comprobado en
-- producción el 2026-12-09). Solo service_role: ni anon ni authenticated.
-- En producción se aplica en 3 llamadas (una por documento y la del permiso).
-- La migración de precios de Stripe live pasa a ser la 254.
-- ============================================================================

-- 01 · maintenance_contract_terms
DO $publicar$
DECLARE
  v_contenido text := $legal$# Condiciones generales del servicio de mantenimiento Modira Care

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
- El servicio se contrata solo entre empresas o profesionales (B2B). MODIRA no lo contrata con consumidores, por lo que no se aplican el derecho de desistimiento ni el resto de la normativa de protección de los consumidores.
- Se contrata desde el Área de Cliente por la persona autorizada de la empresa.
- Cada contrato se asocia a uno o varios proyectos de la empresa. Un proyecto solo puede tener un contrato de mantenimiento activo.
- Los datos fiscales de la empresa deben estar completos antes de pagar.

## 3. Cómo se contrata
- El cliente elige el plan (o recibe una propuesta Custom) y el proyecto que quiere cubrir.
- Antes de pagar, el Área de Cliente muestra el precio con impuestos, la periodicidad y los enlaces a estas condiciones y a las condiciones particulares, y avisa de la renovación automática y de cómo darse de baja.
- El cliente abre el texto completo y acepta expresamente, marcando una casilla para cada documento, las condiciones generales, las condiciones particulares y, en nombre de su empresa, el Acuerdo de encargo del tratamiento de datos.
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
- las cuentas, licencias y consumos de servicios de terceros (por ejemplo, de inteligencia artificial, SMS u OCR), que son del cliente, están a su nombre y los paga él;
- la recuperación de datos que el cliente debía respaldar;
- los daños causados por manipulaciones del cliente o de terceros no autorizados por MODIRA, cuya corrección consume horas del plan.
Estos trabajos se presupuestan aparte y no empiezan hasta que el cliente acepta el presupuesto.

## 6. Horas de trabajo
- Cada plan incluye un número máximo de horas de trabajo al mes. MODIRA registra el tiempo efectivamente dedicado a cada trabajo y el cliente ve en el Área de Cliente el tiempo registrado, las tareas visibles y el estado de sus automatizaciones.
- Las horas no usadas en un mes no se acumulan ni pasan al siguiente, en ningún plan, tampoco en Custom.
- Si una petición va a superar las horas disponibles del mes, MODIRA avisa antes y ofrece dos opciones: dejarla para el mes siguiente o presupuestar las horas adicionales. MODIRA no factura horas adicionales sin aceptación previa del cliente.
- Las incidencias críticas no se interrumpen por haber agotado las horas: MODIRA aplica las medidas urgentes para contener el problema y presupuesta lo que exceda.

## 7. Garantía y mantenimiento
La garantía de cada proyecto y el mantenimiento son independientes y pueden coexistir. La garantía dura 90 días naturales desde la puesta en servicio del proyecto, según las Condiciones generales de contratación de proyectos y hosting. Mientras un proyecto está en garantía, los errores atribuibles a la implantación de MODIRA se corrigen sin consumir horas del plan. El resto de trabajos del mantenimiento sí las consumen.

## 8. Hosting incluido
Mientras el contrato está activo, el plan incluye el hosting de las automatizaciones de los proyectos que cubre (su ejecución, supervisión y mantenimiento técnico en servidores de MODIRA en la Unión Europea), sin cuota de hosting aparte, hasta esta modalidad:
| Plan | Hosting incluido |
| Essential | Básico |
| Growth | Profesional |
| Business | Avanzado |
| Custom | Según la propuesta aceptada |
Si la modalidad de hosting de un proyecto cubierto es superior a la incluida en el plan, MODIRA no cobra suplemento sin acuerdo previo: le propondrá al cliente el plan adecuado. Cuando el mantenimiento termina, el hosting de esos proyectos pasa a cobrarse según las Condiciones generales de contratación de proyectos y hosting desde la siguiente renovación de la cuota de hosting de la empresa, sin cobrar el tiempo intermedio.
Si las automatizaciones de un proyecto cubierto se ejecutan en la infraestructura del cliente (modalidad «Sin hosting»), MODIRA presta el mantenimiento con el acceso que el cliente le da a esa infraestructura. Su disponibilidad, su actualización y su seguridad siguen correspondiendo al cliente.

## 9. Cómo se piden los trabajos
Las incidencias y peticiones se comunican desde el soporte del Área de Cliente, indicando el proyecto o la automatización afectada. MODIRA puede detectar incidencias también por la monitorización de las automatizaciones cubiertas. La prioridad de cada petición depende de su gravedad y del plan contratado.
Para poder prestar el servicio, el cliente debe mantener activas, pagadas y con los accesos necesarios las cuentas en servicios de terceros que usa la solución, que son del cliente y están a su nombre.

## 10. Precio, facturación y renovación
- El precio del plan es mensual y se cobra por adelantado al inicio de cada periodo.
- Los precios publicados incluyen el IVA al tipo general. Si a la empresa le corresponde otro tratamiento del IVA, el importe se ajusta y se muestra antes de pagar.
- La suscripción se renueva automáticamente cada mes, el mismo día de alta, hasta que el cliente la cancela.
- Stripe cobra la renovación con el medio de pago guardado y MODIRA emite la factura, disponible en el Área de Cliente.
- Las facturas de mantenimiento se numeran de forma correlativa en series anuales propias (M para las ordinarias y MR para las rectificativas) y recogen los datos fiscales de MODIRA y del cliente vigentes al emitirlas, que quedan fijados en la factura. Una factura emitida no se modifica: las correcciones y devoluciones se documentan con factura rectificativa.
- No se prorratean ni se devuelven los periodos iniciados.

## 11. Cambio de precio
MODIRA puede actualizar el precio de los planes. El cambio se comunica por escrito con al menos 30 días naturales de antelación a la renovación en la que se aplica. Si el cliente no está de acuerdo, puede cancelar antes de esa renovación sin coste.

## 12. Impago
Si el cobro de una renovación falla, Stripe lo reintenta y el Área de Cliente muestra el aviso para que el cliente actualice el medio de pago. Tras 3 intentos fallidos consecutivos, la suscripción se pausa y el servicio de mantenimiento se suspende hasta que se pague lo pendiente. Durante la suspensión no se prestan trabajos de mantenimiento ni se acumulan horas. La suspensión no detiene las automatizaciones alojadas por MODIRA. Si el impago dura más de 60 días, MODIRA puede resolver el contrato. Se aplican los intereses de demora y la indemnización por costes de cobro de la Ley 3/2004.

## 13. Cambio de plan
El cliente puede pedir un cambio de plan desde el Área de Cliente. El cambio se aplica al inicio del siguiente periodo de facturación, sin prorrateo, y desde entonces se cobra el nuevo precio. Se admite una petición de cambio por empresa cada 7 días. El plan debe ser adecuado al nivel técnico de la solución, como se explica en las condiciones particulares.

## 14. Duración y cancelación
- El contrato es mensual, sin permanencia mínima, y dura hasta que una de las partes lo cancela.
- El cliente puede darse de baja desde el Área de Cliente en cualquier momento, sin preaviso, también el día anterior a la renovación.
- La baja tiene efecto al final del periodo ya pagado y no se cobra ninguna renovación más. Hasta ese día el servicio sigue igual: las horas del periodo, el soporte y el hosting incluido.
- Si, al pedir la baja, la renovación ya se ha facturado pero todavía no se ha pagado y no han pasado 24 horas desde que se generó, MODIRA la anula y el servicio termina al final del periodo que el cliente ya tenía pagado. Si esa factura ya tenía número, MODIRA emite la factura rectificativa. Una renovación ya pagada abre un periodo pagado: la baja tiene efecto al final de ese periodo.
- El Área de Cliente muestra, antes de confirmar la baja, el último día en que el plan sigue activo.
- MODIRA puede cancelar el contrato con un preaviso de 30 días naturales, o de inmediato si el cliente incumple de forma grave y no lo corrige en 15 días desde el requerimiento.
- Al terminar, el cliente conserva sus soluciones y la documentación. Si MODIRA aloja sus automatizaciones, siguen funcionando con el hosting según las Condiciones generales de contratación de proyectos y hosting, salvo que el cliente pida también su baja. MODIRA retira sus accesos a los sistemas del cliente que ya no necesite y le recomienda cambiar las credenciales compartidas.

## 15. Obligaciones de MODIRA
MODIRA presta el servicio con la diligencia de un profesional del sector, con personal cualificado y sujeto a confidencialidad, informa al cliente de las incidencias relevantes y registra los trabajos realizados.

## 16. Responsabilidad
MODIRA no garantiza que las soluciones funcionen sin interrupción, porque dependen de servicios de terceros que no controla. En esta relación entre empresas, la responsabilidad total de MODIRA derivada del mantenimiento se limita al importe de las cuotas pagadas por el cliente en los 12 meses anteriores al hecho que la cause, y excluye el lucro cesante y los daños indirectos. Estas limitaciones no se aplican en caso de dolo o culpa grave, ni a los daños que la ley impide limitar, ni a la infracción de la confidencialidad o de la protección de datos imputable a MODIRA.

## 17. Protección de datos y confidencialidad
Al mantener las soluciones del cliente, MODIRA puede acceder a datos personales de los que el cliente es responsable. En ese caso actúa como encargado del tratamiento conforme al Acuerdo de encargo del tratamiento de datos, que forma parte de este contrato y que el cliente acepta de forma expresa y separada al contratar. Las obligaciones de confidencialidad son las de las Condiciones generales de contratación de proyectos y hosting, que se aplican también a este servicio.

## 18. Cambios en estas condiciones
MODIRA puede modificar estas condiciones avisando con al menos 30 días naturales de antelación a la renovación en la que se aplican. Si el cliente no está de acuerdo, puede cancelar antes de esa renovación. Las versiones aceptadas quedan registradas en el Área de Cliente.

## 19. Legislación y jurisdicción
El contrato se rige por la legislación española. Las partes se someten a los juzgados y tribunales de Madrid capital, salvo que una norma imperativa establezca otro fuero, después de intentar durante 30 días una solución amistosa.

## 20. Versión
Versión 3.2. En vigor desde el 9 de diciembre de 2026. Sustituye a la versión 3.1 de 9 de diciembre de 2026. Cambio principal:
- la baja ya no exige un preaviso de 7 días: se pide en cualquier momento y tiene efecto al final del periodo ya pagado, sin cobrar ninguna renovación más, igual que la baja del hosting; se explica qué pasa si la renovación ya se ha facturado (apartados 3 y 14).
El resto del texto no cambia respecto de la 3.1, que el 9 de diciembre de 2026 había sustituido a la 3.0 con estos cambios: qué es el hosting incluido y cómo se presta el mantenimiento cuando las automatizaciones se ejecutan en la infraestructura del cliente (apartado 8); las cuentas y los consumos de servicios de terceros son del cliente (apartados 5 y 9); las horas no usadas no se acumulan en ningún plan, tampoco en Custom (apartado 6); el carácter B2B (apartado 2).
La nueva regla de baja solo favorece al cliente, por eso MODIRA la aplica desde el 9 de diciembre de 2026 a todos los contratos, también a los celebrados con versiones anteriores. En lo demás, esos contratos siguen rigiéndose por la versión que aceptaron hasta su siguiente renovación posterior al 8 de enero de 2027, como ya se comunicó con la versión 3.1.
$legal$;
BEGIN
  IF encode(extensions.digest(convert_to(v_contenido, 'UTF8'), 'sha256'), 'hex') <> 'f34e7e2f088ea408f0783b58031ac2a26ccb60d0300ea63b0b0de6712acd5497' THEN
    RAISE EXCEPTION '253: el texto de maintenance_contract_terms no coincide con supabase/legal/maintenance_contract_terms.md';
  END IF;
  PERFORM public.publish_legal_document_version('maintenance_contract_terms', '3.2', 'Condiciones generales del servicio de mantenimiento Modira Care', v_contenido);
END
$publicar$;

-- 02 · maintenance_specific_conditions
DO $publicar$
DECLARE
  v_contenido text := $legal$# Condiciones particulares de los planes Modira Care

## 1. Objeto
Estas condiciones particulares detallan lo que incluye cada plan de Modira Care. Completan las Condiciones generales del servicio de mantenimiento Modira Care y prevalecen sobre ellas en lo que regulan expresamente. El plan contratado, su precio y el proyecto cubierto figuran en el contrato de mantenimiento del Área de Cliente.

## 2. Planes y precios
| Plan | Precio mensual (IVA incluido) | Horas de trabajo al mes | Nivel técnico | Revisión | Hosting incluido |
| Essential | 149 € | Hasta 3 h | Básico | Mensual | Básico |
| Growth | 299 € | Hasta 6 h | Estándar | Quincenal | Profesional |
| Business | 499 € | Hasta 12 h | Avanzado | Continua | Avanzado |
| Custom | Según propuesta aceptada | Según propuesta | A medida | Según propuesta | Según propuesta |
Los precios incluyen el IVA al tipo general del 21 %. Si a la empresa le corresponde otro tratamiento del IVA, el importe final se muestra antes de pagar. La facturación es mensual, por adelantado y con renovación automática. El hosting incluido es la ejecución, supervisión y mantenimiento técnico de las automatizaciones de los proyectos del contrato en servidores de MODIRA en la Unión Europea, sin cuota aparte, como explican las condiciones generales del servicio. No incluye las cuentas ni los consumos de servicios de terceros, que son del cliente.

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
- Las horas no usadas no se acumulan ni pasan al mes siguiente, en ningún plan, tampoco en Custom.
- El periodo de horas coincide con el periodo de facturación mensual del contrato.
- Si una petición va a superar las horas disponibles, MODIRA avisa antes de hacerla y la presupuesta aparte si el cliente quiere hacerla en ese mes.
- Una funcionalidad nueva nunca entra en el mantenimiento, aunque queden horas disponibles: se presupuesta aparte.

## 8. Cancelación y cambios de plan
- Baja: desde el Área de Cliente, sin permanencia y sin preaviso, en cualquier momento. Tiene efecto al final del periodo ya pagado y no se cobra ninguna renovación más; hasta ese día se mantienen las horas, el soporte y el hosting incluido. El caso de una renovación ya facturada se explica en el apartado 14 de las condiciones generales.
- Cambio de plan: se aplica al inicio del siguiente periodo de facturación, sin prorrateo. Una petición por empresa cada 7 días.

## 9. Versión
Versión 3.2. En vigor desde el 9 de diciembre de 2026. Sustituye a la versión 3.1 de 9 de diciembre de 2026: la baja ya no exige un preaviso de 7 días y tiene efecto al final del periodo ya pagado, sin cobrar ninguna renovación más (apartado 8). La 3.1 había precisado qué es el hosting incluido, que las cuentas y los consumos de servicios de terceros son del cliente y que las horas no se acumulan en ningún plan, tampoco en Custom. Cada contrato queda vinculado a la versión vigente al contratar; los cambios posteriores se comunican con 30 días de antelación. La nueva regla de baja solo favorece al cliente y MODIRA la aplica desde el 9 de diciembre de 2026 a todos los contratos, también a los anteriores.
$legal$;
BEGIN
  IF encode(extensions.digest(convert_to(v_contenido, 'UTF8'), 'sha256'), 'hex') <> 'b53448cdee415d86cfddf708d0673ea46cd7d31e2a65c49453e5937e45df2c06' THEN
    RAISE EXCEPTION '253: el texto de maintenance_specific_conditions no coincide con supabase/legal/maintenance_specific_conditions.md';
  END IF;
  PERFORM public.publish_legal_document_version('maintenance_specific_conditions', '3.2', 'Condiciones particulares de los planes Modira Care', v_contenido);
END
$publicar$;

-- 03 · permiso de service_role sobre notify_workers (aviso de rectificativa)
GRANT EXECUTE ON FUNCTION public.notify_workers(uuid, text, text, text, text, jsonb) TO service_role;
