-- ============================================================================
-- 267 · Textos legales: cambio de razón social o de NIF del cliente (266)
-- ============================================================================
-- Contratación de proyectos y hosting 3.3 (apartado 23) y condiciones
-- generales de Modira Care 3.4 (apartado 2) explican qué pasa cuando MODIRA
-- aprueba un cambio de empresa: los servicios en vigor pasan a la empresa
-- nueva sin interrumpirse, las facturas siguientes salen a su nombre, los
-- presupuestos pendientes se vuelven a emitir y la empresa nueva acepta a su
-- nombre, en su siguiente acceso al Área de Cliente, las condiciones y el
-- Acuerdo de encargo vigentes; mientras tanto, todo sigue igual. Sin precios
-- ni derechos nuevos. No cambian los demás documentos.
-- Cada bloque comprueba la huella SHA-256 del texto frente a
-- supabase/legal/<tipo>.md; si no coincide, aborta sin publicar. No toca
-- versiones ni aceptaciones anteriores. La migración de precios live de
-- Stripe pasa a ser la 268.
-- ============================================================================

-- 01 · contract_terms 3.3
DO $publicar$
DECLARE
  v_contenido text := $legal$# Condiciones generales de contratación de proyectos y hosting

## 1. Partes y objeto
Estas condiciones regulan los proyectos que MODIRA (Adrián Modino Merino, NIF 06641212P, Calle Lisboa 25, 28670 Villaviciosa de Odón, Madrid, info@modira.es) realiza para sus clientes: análisis, diseño, implantación e integración de automatizaciones, desarrollo de software a medida, documentación y formación asociada. También regulan el servicio de hosting: la ejecución, supervisión y mantenimiento técnico de las automatizaciones de esos proyectos en servidores de MODIRA situados en la Unión Europea.
El cliente es la empresa o profesional que acepta el presupuesto. Estas condiciones solo se aplican a relaciones entre empresas o profesionales (B2B). MODIRA no contrata estos servicios con consumidores, por lo que no se aplican el derecho de desistimiento ni el resto de la normativa de protección de los consumidores. Al aceptar el presupuesto, el cliente declara que contrata para su actividad empresarial o profesional.
Forman el contrato, por este orden de prevalencia:
- el presupuesto aceptado y el alcance aprobado del proyecto, incluida la modalidad de hosting que figure en él;
- estas condiciones generales;
- el Acuerdo de encargo del tratamiento de datos;
- los Términos de uso del sitio web y del Área de Cliente.
El mantenimiento Modira Care es un servicio distinto, que se contrata aparte con sus propias condiciones.

## 2. Cómo se contrata
El proceso de contratación electrónica tiene estos pasos (artículo 27 LSSI-CE):
- Diagnóstico o solicitud de proyecto: el cliente describe su necesidad, desde el sitio web o desde el Área de Cliente. No genera ninguna obligación.
- Alcance: MODIRA prepara la descripción del alcance y el cliente la revisa y aprueba en el Área de Cliente.
- Presupuesto: MODIRA emite el presupuesto oficial en PDF, con su huella SHA-256. Si el proyecto incluye hosting, el presupuesto indica la modalidad y su cuota mensual como servicio recurrente, separada del precio del proyecto.
- Revisión: el cliente puede consultar el PDF, pedir cambios o rechazarlo. Si detecta un error en sus datos, puede corregir los datos de su empresa o pedir una nueva versión del presupuesto antes de aceptarlo.
- Aceptación: la persona responsable del proyecto abre el PDF y declara haberlo leído; después abre el texto completo de estas condiciones y del Acuerdo de encargo del tratamiento, acepta cada uno por separado y firma con su firma manuscrita digital. El sistema solo admite la aceptación de la versión vigente de cada documento y registra su número de versión, su huella SHA-256, la fecha, la dirección IP y el navegador. Si un texto cambia mientras el cliente contrata, le pide revisar la versión nueva.
- Confirmación: el contrato queda celebrado en ese momento. MODIRA genera el PDF firmado, lo archiva y lo pone a disposición del cliente en el Área de Cliente, junto con la confirmación de la aceptación.
MODIRA archiva el contrato (presupuesto, PDF firmado, versión de estas condiciones y evidencias de aceptación) y el cliente puede consultarlo en el Área de Cliente durante la relación o pedir una copia en info@modira.es. La contratación se realiza en español.

## 3. Presupuestos
Cada presupuesto indica, como mínimo, el alcance y los entregables, el precio, los impuestos, la estructura de pagos y los hitos, el plazo estimado cuando proceda y, si lo hay, el hosting.
Salvo que el presupuesto indique otra cosa, es válido durante 15 días naturales desde su emisión. Pasado ese plazo, MODIRA puede revisarlo antes de aceptarlo.
La información publicada en el sitio web, el diagnóstico y las respuestas de Modira AI son orientativos y no constituyen una oferta vinculante.

## 4. Precio e impuestos
El precio del proyecto es el del presupuesto aceptado. Los presupuestos detallan la base imponible, el IVA y, cuando corresponda, la retención de IRPF. El precio cubre el trabajo de MODIRA descrito en el alcance.
La cuota de hosting no forma parte del precio del proyecto: es un servicio mensual que se rige por el apartado 14.
Las cuentas en servicios de terceros que use la solución (por ejemplo, WhatsApp Business, correo electrónico, CRM o ERP, Google o Microsoft y APIs de inteligencia artificial) son del cliente: están a su nombre y las paga él directamente al proveedor, incluidos los consumos de inteligencia artificial, SMS o reconocimiento de documentos (OCR). MODIRA las configura con el acceso que el cliente le da. MODIRA no revende ni repercute licencias ni consumos de terceros, y ni el precio del proyecto ni la cuota de hosting los incluyen. La propuesta indica qué cuentas de terceros necesita la solución.

## 5. Pagos por hitos
El precio del proyecto se paga en partes vinculadas a hitos. MODIRA fija la estructura antes de la aceptación, teniendo en cuenta la complejidad, la duración y el riesgo del proyecto. Las estructuras habituales son:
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
MODIRA emite una factura por cada pago, conforme al Reglamento de facturación (Real Decreto 1619/2012), y la pone a disposición del cliente en el Área de Cliente.
Las facturas se numeran de forma correlativa dentro de series anuales: F para las facturas de proyectos y FR para sus rectificativas; H para las del hosting y HR para sus rectificativas. Cada factura recoge los datos fiscales de MODIRA y del cliente vigentes en el momento de su emisión; esos datos quedan fijados en la factura y no cambian aunque el cliente modifique después los datos de su empresa. Una factura emitida no se modifica ni se elimina: cualquier corrección o devolución se documenta con una factura rectificativa que identifica la factura rectificada y el motivo.
Las facturas se pagan con tarjeta mediante la pasarela de Stripe o por transferencia bancaria, según se indique en la factura. Salvo que el presupuesto o el apartado 14 indiquen otra cosa, cada factura debe pagarse en 30 días naturales desde su emisión, dentro del límite de la Ley 3/2004 de lucha contra la morosidad.

## 7. Retrasos e impago del proyecto
Si una factura del proyecto no se paga en plazo:
- se devengan automáticamente los intereses de demora de la Ley 3/2004 y la indemnización de 40 euros por costes de cobro, además de los costes de cobro acreditados que la superen;
- MODIRA puede suspender los trabajos pendientes, previo aviso con 7 días naturales, hasta que se regularice el pago. Los plazos del proyecto se amplían en el tiempo de la suspensión;
- si el impago supera los 60 días, MODIRA puede resolver el contrato y facturar el trabajo realizado hasta ese momento.
El impago de un hito no hace exigibles por adelantado los pagos futuros. El impago del hosting se rige por el apartado 14.

## 8. Ejecución del proyecto
MODIRA ejecuta el proyecto con la diligencia de un profesional del sector, según el alcance aprobado. Puede apoyarse en colaboradores sujetos a confidencialidad, manteniendo su responsabilidad frente al cliente.
El cliente ve en el Área de Cliente el estado del proyecto (en desarrollo, entregado, aprobación pendiente, aprobado, en servicio, completado o cancelado), los hitos, las tareas visibles y los documentos. Los plazos del presupuesto son estimaciones de buena fe; dependen de que el cliente aporte a tiempo lo que le corresponde.

## 9. Obligaciones del cliente
El cliente debe:
- facilitar a tiempo la información, documentación, accesos y credenciales necesarios, y nombrar a una persona de contacto con capacidad de decisión;
- mantener a su nombre, activas, pagadas y con los accesos necesarios las cuentas en servicios de terceros que usa la solución (apartado 4);
- si el proyecto tiene la modalidad «Sin hosting», mantener disponible, actualizada y segura la infraestructura en la que se ejecutan las automatizaciones (apartado 14.1);
- revisar y validar los entregables en los plazos de estas condiciones;
- tener base legal para los datos personales que la solución vaya a tratar y cumplir sus propias obligaciones como responsable del tratamiento;
- usar las automatizaciones alojadas por MODIRA solo para fines lícitos y dentro del uso previsto en el alcance;
- pagar las facturas en plazo.
Si el cliente no aporta lo necesario durante más de 30 días naturales después de que MODIRA se lo pida por escrito, MODIRA puede pausar el proyecto. Si la pausa dura más de 90 días, cualquiera de las partes puede resolver el contrato y MODIRA facturará el trabajo realizado.

## 10. Cambios de alcance
Lo que no figura en el alcance aprobado no está incluido en el precio. Una petición de cambio o de nueva funcionalidad se valora y, si cambia el precio, el plazo o el riesgo, se tramita como un nuevo presupuesto o una modificación del presupuesto, con su propia estructura de pagos. El trabajo adicional no empieza hasta que el cliente la acepta.

## 11. Entrega y aceptación
Cuando la solución está lista, MODIRA la entrega (demostración, entorno de pruebas o puesta en producción) y lo comunica en el Área de Cliente. Con la entrega se cierra el plazo para pedir cambios dentro del alcance.
- Plazo de revisión: el cliente dispone de 10 días hábiles para revisar la entrega y aceptarla o comunicar, desde el Área de Cliente, una incidencia que describa un defecto concreto respecto del alcance aprobado. Se cuentan los días de lunes a viernes, excepto los festivos nacionales, y el plazo termina a las 23:59 (hora de Madrid) del último día. El Área de Cliente muestra siempre la fecha límite.
- Pausas por incidencia: cada incidencia que el cliente abre pausa el plazo mientras MODIRA la revisa. Cada entrega admite como máximo 3 pausas. Desde la cuarta incidencia, MODIRA la revisa igual, pero el plazo sigue corriendo.
- Después de una incidencia: si MODIRA corrige el defecto, el cliente dispone para revisar lo corregido de los días hábiles que le quedaban o de 5 días hábiles si le quedaban menos. Si el cliente retira la incidencia, sigue con los días hábiles que le quedaban. Si hay que rehacer el entregable, la nueva entrega abre un plazo completo de 10 días hábiles.
- Aceptación: la entrega se considera aceptada cuando el cliente la acepta expresamente en el Área de Cliente o cuando termina el plazo sin que haya ninguna incidencia abierta. Mientras haya una incidencia abierta, la entrega no se da por aceptada. También se considera aceptada cuando el cliente ya usa la solución en su actividad real: en ese caso MODIRA registra la aceptación con el motivo, solo si no hay incidencias abiertas, y se lo comunica al cliente.
- Los defectos menores que no impiden el uso no impiden la aceptación y se corrigen dentro de la garantía.

## 12. Puesta en servicio
Una vez aceptada la entrega, MODIRA pone el proyecto en servicio y lo registra en el Área de Cliente, donde el proyecto pasa a «En servicio». Esa fecha es la de inicio de la garantía, la de instalación de las automatizaciones y la de inicio del hosting. Con la modalidad «Sin hosting», la instalación se hace en la infraestructura del cliente (apartado 14.1). MODIRA puede poner el proyecto en servicio aunque haya facturas del proyecto pendientes de pago, sin que eso suponga renunciar a cobrarlas.

## 13. Garantía
Cada proyecto tiene una garantía de 90 días naturales desde su puesta en servicio, contando como primer día el de la puesta en servicio, salvo que el presupuesto establezca un plazo mayor. El cliente ve la fecha de fin de la garantía de cada proyecto y de cada automatización en el Área de Cliente.
La garantía cubre, sin coste y sin consumir horas de mantenimiento, la corrección de errores atribuibles a la implantación de MODIRA en las automatizaciones entregadas y confirmadas del proyecto, es decir, cuando la solución no funciona como se describió en el alcance aprobado. Los fallos se comunican con la opción de reportar un fallo del Área de Cliente.
La garantía no cubre:
- cambios hechos por el cliente o por terceros en la solución;
- cambios, caídas o limitaciones de herramientas, APIs o servicios de terceros, incluidas las cuentas del cliente, o la caducidad de credenciales;
- fallos, caídas, falta de actualización o problemas de seguridad de la infraestructura del cliente, cuando el proyecto tiene la modalidad «Sin hosting»;
- errores causados por datos incorrectos o por un uso distinto del previsto;
- nuevas funcionalidades, mejoras o adaptaciones a procesos nuevos.
Terminada la garantía, si el proyecto no tiene un mantenimiento Modira Care, la corrección de un fallo se presupuesta antes de hacerla y no empieza hasta que el cliente acepta el presupuesto. El hosting no incluye correcciones.

## 14. Hosting de las automatizaciones
### 14.1 Qué es
El hosting es el servicio de ejecución, supervisión y mantenimiento técnico de las automatizaciones del cliente. Con el hosting, MODIRA:
- ejecuta las automatizaciones del proyecto en sus servidores, situados en la Unión Europea;
- supervisa su funcionamiento: cada ejecución y cada error quedan registrados, MODIRA revisa las incidencias y el cliente ve en el Área de Cliente el estado de cada automatización y sus incidencias;
- mantiene actualizados y protegidos los servidores y el software con los que se ejecutan.
El hosting no da acceso a la plataforma de automatización con la que MODIRA ejecuta los flujos: el cliente no entra en ella ni crea o edita flujos. Los cambios en las automatizaciones los hace MODIRA.
El hosting no incluye correcciones de errores, cambios ni mejoras de las automatizaciones: los errores atribuibles a MODIRA se corrigen dentro de la garantía y el resto, con Modira Care o con un presupuesto. Tampoco incluye las cuentas ni los consumos de servicios de terceros, que son del cliente (apartado 4).
Con la modalidad «Sin hosting», MODIRA entrega e instala las automatizaciones en la infraestructura del cliente (su propio servidor o su cuenta de n8n Cloud), con el acceso que el cliente le da, y no hay cuota. MODIRA no las ejecuta ni las supervisa. La disponibilidad, la actualización, la seguridad y el coste de esa infraestructura corresponden al cliente. La garantía cubre los errores de la implantación de MODIRA, no los fallos de esa infraestructura (apartado 13).

### 14.2 Modalidades y precios
| Modalidad | Cuota mensual (IVA incluido) |
| Sin hosting | 0 € |
| Básico | 24,90 € |
| Profesional | 34,90 € |
| Avanzado | 49,90 € |
Los precios incluyen el IVA al tipo general. Si a la empresa le corresponde otro tratamiento del IVA, el importe se ajusta y figura en la factura. MODIRA fija en el presupuesto la modalidad de cada proyecto según su automatización más exigente:
- Básico: automatizaciones sencillas, con pocos pasos y pocas integraciones.
- Profesional: automatizaciones que conectan varias herramientas o usan inteligencia artificial.
- Avanzado: automatizaciones críticas para la actividad del cliente, de gran volumen o con lógica compleja.
La modalidad de cada proyecto figura en el presupuesto aceptado y en el Área de Cliente.

### 14.3 Una cuota por empresa
Cada empresa paga una sola cuota de hosting, la de la modalidad más alta entre sus proyectos en servicio. Los proyectos cubiertos por un mantenimiento Modira Care activo no suman a esa cuota, porque el plan incluye el hosting en los términos de sus condiciones. Si la modalidad de un proyecto cubierto supera la que incluye su plan de Care, MODIRA no cobra suplemento sin acuerdo previo y propone al cliente el plan adecuado.
La cuota se recalcula cuando un proyecto entra en servicio, cambia de modalidad o se da de baja, y cuando empieza o termina un mantenimiento Modira Care: el cambio de importe se aplica en la siguiente renovación, sin prorrateo (apartados 14.5 y 14.8). Si la empresa no tenía cuota de hosting, la cuota empieza con el alta del apartado 14.4.

### 14.4 Inicio, renovación y cobro
- El hosting empieza con la puesta en servicio del proyecto, que MODIRA registra después de que el cliente acepte la entrega (apartado 12). La cuota se cobra por meses, por adelantado, desde el día en que MODIRA la da de alta, que nunca es anterior a la puesta en servicio. MODIRA no cobra el tiempo anterior al alta.
- Se renueva cada mes de forma automática hasta la baja.
- Si el cliente guarda un método de pago en el Área de Cliente (mediante la pasarela de Stripe), cada cuota se carga en él. Si no lo guarda, MODIRA le envía la factura de cada periodo, que debe pagarse en 15 días naturales.
- MODIRA emite una factura por cada cuota, en las series H y HR.

### 14.5 Cambios de modalidad
- La modalidad de cada proyecto la fija el presupuesto aceptado o, si el presupuesto no la fija, MODIRA una sola vez antes de la entrega. Después solo puede cambiarla la Dirección de MODIRA, con un motivo que queda registrado y como máximo 2 cambios por proyecto y día, cuando cambian las automatizaciones alojadas o su uso. MODIRA comunica cada cambio al cliente en el Área de Cliente, con la nueva cuota y la fecha en que se aplica. El cliente puede pedir un cambio desde el soporte.
- Un cambio de modalidad, al alza o a la baja, se aplica en la siguiente renovación, sin prorrateo. Las facturas ya emitidas no cambian.
- MODIRA puede actualizar los precios de las modalidades avisando con al menos 30 días naturales de antelación a la renovación en la que se aplican. Si el cliente no está de acuerdo, puede pedir la baja antes de esa renovación.

### 14.6 Impago
Si el cobro de una cuota falla o la factura no se paga en plazo, MODIRA avisa al cliente para que actualice el método de pago o pague la factura, y el Área de Cliente muestra el cobro pendiente. Un impago no detiene las automatizaciones. Se aplican los intereses de demora y la indemnización por costes de cobro de la Ley 3/2004. Si el impago dura más de 60 días, MODIRA puede dar por terminado el hosting avisando por escrito con 15 días naturales de antelación; en ese caso se aplica el apartado 14.8.

### 14.7 Disponibilidad
MODIRA mantiene los servidores de hosting con la diligencia de un profesional del sector, pero no garantiza un funcionamiento ininterrumpido ni un porcentaje de disponibilidad concreto. Puede haber interrupciones por mantenimiento, actualizaciones, fallos de proveedores o causas ajenas a su control razonable. MODIRA avisará con antelación de las interrupciones programadas cuando sea posible. Las automatizaciones dependen también de servicios de terceros, incluidas las cuentas del cliente, que MODIRA no controla.

### 14.8 Baja y fin del hosting
- Sin permanencia: el cliente puede pedir la baja del hosting de un proyecto en cualquier momento desde el Área de Cliente («Solicitar baja del servicio»).
- MODIRA revisa la solicitud y la confirma en el Área de Cliente. Solo puede rechazarla si no corresponde a un proyecto de la empresa del cliente, y en ese caso explica el motivo.
- La baja surte efecto al final del periodo ya pagado. Desde entonces no se cobra nada más por ese proyecto. Si la empresa tiene otros proyectos con hosting, la cuota pasa a la modalidad más alta de los que quedan en la siguiente renovación. No se devuelven los periodos ya iniciados.
- Al terminar el hosting, MODIRA deja de ejecutar las automatizaciones del proyecto. Si el cliente lo pide en los 30 días naturales siguientes, MODIRA le entrega la exportación de los flujos de las automatizaciones y su documentación para que pueda ejecutarlos en otra infraestructura. Los datos personales tratados por cuenta del cliente se devuelven o suprimen según el Acuerdo de encargo del tratamiento.

## 15. Resultados
MODIRA se compromete a entregar la solución descrita en el alcance, no un resultado de negocio concreto. Las estimaciones de ahorro de tiempo o de costes son orientativas y dependen de los procesos, los datos y las decisiones del cliente. Las partes de la solución que usan inteligencia artificial pueden cometer errores; por eso MODIRA diseña revisiones humanas en los pasos que lo requieren y el cliente debe mantenerlas.

## 16. Propiedad intelectual
- Entregables: una vez pagado el precio completo del proyecto, el cliente es titular de los flujos de automatización, el código desarrollado específicamente para él y la documentación del proyecto. MODIRA le cede en exclusiva los derechos de explotación (reproducción, transformación, distribución y comunicación pública) para todo el mundo y por el plazo máximo legal. Hasta ese pago, el cliente puede usarlos solo para las pruebas del proyecto. Que MODIRA aloje las automatizaciones no cambia su titularidad.
- Componentes previos de MODIRA: las plantillas, librerías, metodologías, piezas reutilizables y conocimientos que MODIRA tenía antes del proyecto o desarrolla de forma general siguen siendo de MODIRA. Si forman parte de un entregable, el cliente recibe una licencia no exclusiva, perpetua, gratuita y transferible junto con la solución para usarlos y modificarlos dentro de ella.
- Servicios de terceros: se rigen por las licencias y condiciones de sus titulares. Las cuentas del cliente en esos servicios son suyas.
- Plataforma de hosting: la plataforma y los servidores con los que MODIRA ejecuta las automatizaciones son herramientas de trabajo de MODIRA y el hosting no concede al cliente ningún derecho sobre ellos. Los flujos de las automatizaciones del cliente son suyos y se le entregan exportados al terminar el hosting (apartado 14.8).
- MODIRA puede reutilizar su conocimiento general y técnicas, sin usar información confidencial del cliente.
- MODIRA solo mencionará al cliente como referencia comercial con su autorización expresa.

## 17. Confidencialidad
Cada parte mantendrá en secreto la información de la otra que conozca por el proyecto y no sea pública, y solo la usará para el contrato. La obligación dura mientras exista el contrato y 3 años después, y de forma indefinida para las credenciales, secretos técnicos y datos personales. No se aplica a la información que la ley o una autoridad obligue a revelar.
MODIRA guarda las credenciales del cliente con medidas de seguridad, solo las usa para el proyecto y el hosting, y le recomienda cambiarlas cuando terminen.

## 18. Protección de datos
Cuando la solución trata datos personales de los que el cliente es responsable, incluidos los que pasan por las automatizaciones alojadas por MODIRA, MODIRA actúa como encargado del tratamiento. El Acuerdo de encargo del tratamiento de datos publicado en el sitio web forma parte de este contrato y el cliente lo acepta de forma expresa y separada, en nombre de su empresa, al aceptar el presupuesto (artículo 28.3 RGPD). La aceptación queda registrada para la empresa con la versión aceptada. Los datos de contacto de las personas del cliente se tratan según la Información de privacidad de MODIRA.

## 19. Responsabilidad
Cada parte responde de los daños que cause por incumplir el contrato. En todo caso, en esta relación entre empresas:
- MODIRA no responde del lucro cesante, la pérdida de datos que el cliente debía respaldar, ni de daños indirectos;
- la responsabilidad total de MODIRA por cada proyecto se limita al precio de ese proyecto efectivamente pagado y, en el hosting, a las cuotas pagadas por el cliente en los 12 meses anteriores al hecho que la cause;
- estas limitaciones no se aplican en caso de dolo o culpa grave, ni a los daños que la ley impide limitar, ni a la infracción de la confidencialidad o de la protección de datos imputable a MODIRA.

## 20. Cancelación del proyecto
El cliente puede cancelar el proyecto en cualquier momento, comunicándolo por escrito.
- Antes de empezar los trabajos: no se factura nada; si ya pagó el pago inicial, MODIRA lo devuelve íntegro.
- Una vez empezados: MODIRA factura el trabajo realizado hasta la cancelación, con el detalle de lo hecho. Los pagos ya realizados se aplican a ese importe; si superan lo realizado, se devuelve la diferencia.
- Al cancelar, el cliente recibe los entregables correspondientes al trabajo pagado.
Cuando MODIRA cierra un proyecto como cancelado en uno de los casos que le permiten estas condiciones (apartados 7, 9 y 21), lo registra con el motivo, el cliente lo ve en el Área de Cliente como «Cancelado» y se liquida el trabajo realizado como en el párrafo anterior.

## 21. Resolución y fuerza mayor
Cualquiera de las partes puede resolver el contrato si la otra incumple de forma grave y no lo corrige en 15 días naturales desde el requerimiento escrito.
Ninguna parte responde de los retrasos causados por hechos imprevisibles o inevitables fuera de su control razonable (por ejemplo, caídas generalizadas de proveedores, catástrofes o decisiones de las autoridades). Si la situación dura más de 60 días, cualquiera de las partes puede resolver el contrato y se liquidará el trabajo realizado.

## 22. Notificaciones
Las comunicaciones del contrato se hacen por escrito a través del Área de Cliente o por correo electrónico (info@modira.es y el correo de la cuenta del cliente).

## 23. Cesión
El cliente no puede ceder el contrato sin el consentimiento de MODIRA. MODIRA puede cederlo a una sociedad que continúe su actividad, avisando al cliente.
Un cambio de razón social o de NIF del cliente también necesita ese consentimiento: el cliente lo pide desde el Área de Cliente y MODIRA lo aprueba o lo rechaza. Si lo aprueba, los proyectos, el hosting y los demás servicios en vigor pasan a la empresa nueva sin interrumpirse, y las facturas siguientes se emiten a su nombre. Los presupuestos pendientes se vuelven a emitir con sus datos. Las facturas ya emitidas y los presupuestos ya aceptados no cambian.
La empresa nueva acepta a su nombre, en su siguiente acceso al Área de Cliente, estas condiciones y el Acuerdo de encargo del tratamiento vigentes. Hasta entonces los servicios continúan con normalidad, con las condiciones aceptadas antes del cambio.

## 24. Nulidad parcial y no renuncia
Si una cláusula se declara nula, el resto sigue vigente y la cláusula se sustituirá por otra válida lo más parecida posible. No ejercer un derecho en un momento dado no supone renunciar a él.

## 25. Cambios en estas condiciones
Cada presupuesto aceptado queda vinculado a la versión de estas condiciones vigente al aceptarlo. Los cambios posteriores solo se aplican a nuevos presupuestos, salvo en el hosting: MODIRA puede actualizar sus condiciones avisando por escrito con al menos 30 días naturales de antelación a la renovación en la que se aplican, y el cliente que no esté de acuerdo puede pedir la baja antes de esa renovación.

## 26. Legislación y jurisdicción
El contrato se rige por la legislación española. Las partes se someten a los juzgados y tribunales de Madrid capital, salvo que una norma imperativa establezca otro fuero. Antes, intentarán resolver la discrepancia de forma amistosa durante 30 días.

## 27. Versión
Versión 3.3. En vigor desde el 11 de diciembre de 2026. Sustituye a la versión 3.2 de 9 de diciembre de 2026. Explica, sin cambiar precios ni derechos, qué pasa cuando MODIRA aprueba un cambio de razón social o de NIF del cliente (apartado 23). Se aplica ya a todos los presupuestos y al hosting en vigor, porque describe un trámite que solo empieza a petición del cliente.
La versión 3.2, de 9 de diciembre de 2026, había sustituido a la 3.1 precisando, sin cambiar precios ni derechos, cómo funciona el hosting:
- quién fija y quién puede cambiar la modalidad de un proyecto y con qué límite (apartado 14.5);
- cuándo se recalcula la cuota única de la empresa y que el nuevo importe se aplica en la siguiente renovación, sin prorrateo; qué pasa si la modalidad de un proyecto supera el hosting incluido en su plan de Care (apartado 14.3).
Los presupuestos aceptados con versiones anteriores a la 3.2 siguen rigiéndose por ellas; el hosting de esos proyectos se rige por la versión vigente a partir del 8 de enero de 2027, 30 días después de la publicación de la 3.2, como ya se comunicó con la versión 3.1.
La versión 3.1, de 9 de diciembre de 2026, había sustituido a la 3.0 con estos cambios:
- describe el hosting como servicio de ejecución, supervisión y mantenimiento técnico de las automatizaciones en servidores de MODIRA en la Unión Europea, sin acceso del cliente a la plataforma de automatización (apartados 1, 14.1 y 16);
- explica la modalidad «Sin hosting»: instalación en la infraestructura del cliente, que MODIRA no ejecuta ni supervisa (apartados 9, 12, 13 y 14.1);
- fija el criterio de cada modalidad: la automatización más exigente del proyecto (apartado 14.2);
- las cuentas en servicios de terceros son del cliente, están a su nombre y las paga él; MODIRA no revende consumos (apartados 4, 9 y 16);
- precisa el carácter B2B (apartado 1) y que, si se cancela antes de empezar, se devuelve íntegro el pago inicial (apartado 20).
$legal$;
BEGIN
  IF encode(extensions.digest(convert_to(v_contenido, 'UTF8'), 'sha256'), 'hex') <> '8ba1ad8e473d2b59a6b2b3af0507381bdd90ee289c9481a00e5fdf43e0df0e7d' THEN
    RAISE EXCEPTION '267: el texto de contract_terms no coincide con supabase/legal/contract_terms.md';
  END IF;
  PERFORM public.publish_legal_document_version('contract_terms', '3.3', 'Condiciones generales de contratación de proyectos y hosting', v_contenido);
END
$publicar$;

-- 02 · maintenance_contract_terms 3.4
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
- Si la empresa cambia de razón social o de NIF y MODIRA aprueba el cambio, el contrato pasa a la empresa nueva sin interrumpirse: se mantienen el plan, el periodo en curso y sus horas, y las renovaciones siguientes se facturan a su nombre. La empresa nueva acepta a su nombre, en su siguiente acceso al Área de Cliente, estas condiciones, las condiciones particulares y el Acuerdo de encargo del tratamiento vigentes. Hasta entonces el servicio sigue igual, con las condiciones aceptadas antes del cambio.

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
El cliente puede pedir un cambio a un plan superior o inferior desde el Área de Cliente. El cambio se aplica al inicio del siguiente periodo de facturación, sin prorrateo, y desde entonces se cobra el nuevo precio; hasta ese día siguen el plan, las horas y el hosting incluido actuales. El Área de Cliente muestra la fecha en que se aplica. Se admite una petición de cambio por empresa cada 7 días; una petición que no se ha podido tramitar no cuenta. Si el cliente pide la baja con un cambio de plan pendiente, el cambio se anula y no llega a aplicarse. El plan debe ser adecuado al nivel técnico de la solución, como se explica en las condiciones particulares; si tras un cambio la modalidad de hosting de un proyecto supera la incluida en el nuevo plan, se aplica el apartado 8.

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
Versión 3.4. En vigor desde el 11 de diciembre de 2026. Sustituye a la versión 3.3 de 9 de diciembre de 2026. Explica, sin cambiar precios ni derechos, qué pasa con el contrato cuando MODIRA aprueba un cambio de razón social o de NIF de la empresa (apartado 2). Se aplica ya a todos los contratos, porque describe un trámite que solo empieza a petición del cliente.
La versión 3.3, de 9 de diciembre de 2026, había sustituido a la 3.2 precisando, sin cambiar precios ni derechos, cómo funciona el cambio de plan (apartado 13): vale para subir y para bajar, el plan actual sigue hasta la renovación, una petición que no se ha podido tramitar no cuenta para el límite de 7 días y la baja anula un cambio pendiente. Para los contratos anteriores rige desde su siguiente renovación posterior al 8 de enero de 2027, salvo en lo que favorece al cliente, que se aplica ya.
La versión 3.2, de 9 de diciembre de 2026, había sustituido a la 3.1 con este cambio:
- la baja ya no exige un preaviso de 7 días: se pide en cualquier momento y tiene efecto al final del periodo ya pagado, sin cobrar ninguna renovación más, igual que la baja del hosting; se explica qué pasa si la renovación ya se ha facturado (apartados 3 y 14).
El resto del texto no cambia respecto de la 3.1, que el 9 de diciembre de 2026 había sustituido a la 3.0 con estos cambios: qué es el hosting incluido y cómo se presta el mantenimiento cuando las automatizaciones se ejecutan en la infraestructura del cliente (apartado 8); las cuentas y los consumos de servicios de terceros son del cliente (apartados 5 y 9); las horas no usadas no se acumulan en ningún plan, tampoco en Custom (apartado 6); el carácter B2B (apartado 2).
La nueva regla de baja solo favorece al cliente, por eso MODIRA la aplica desde el 9 de diciembre de 2026 a todos los contratos, también a los celebrados con versiones anteriores. En lo demás, esos contratos siguen rigiéndose por la versión que aceptaron hasta su siguiente renovación posterior al 8 de enero de 2027, como ya se comunicó con la versión 3.1.
$legal$;
BEGIN
  IF encode(extensions.digest(convert_to(v_contenido, 'UTF8'), 'sha256'), 'hex') <> 'f1ccf6cbb83b37e479706eb6d8e5ab5af233bfc66bb46dab49085221ac02b4e3' THEN
    RAISE EXCEPTION '267: el texto de maintenance_contract_terms no coincide con supabase/legal/maintenance_contract_terms.md';
  END IF;
  PERFORM public.publish_legal_document_version('maintenance_contract_terms', '3.4', 'Condiciones generales del servicio de mantenimiento Modira Care', v_contenido);
END
$publicar$;
