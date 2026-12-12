/**
 * Contenido central de www.modira.es.
 *
 * Fuente de verdad del texto comercial. Todo lo que aparece aquí está
 * respaldado por la documentación de Modira-Web (docs 01 a 08, Mantenimientos.txt,
 * guía de pagos) o por datos legales ya publicados. Reglas:
 *  - No se inventan clientes, testimonios, cifras de resultados ni sellos.
 *  - Los datos de ejemplo se etiquetan como tales en la interfaz.
 *  - Los precios publicados son solo los de Modira Care (IVA incluido).
 *    La implantación se presupuesta tras el diagnóstico (no se publican
 *    porcentajes internos de pago ni la tarifa por hora adicional).
 */

export const SITE = {
  name: "MODIRA",
  legalName: "Adrián Modino Merino",
  url: "https://www.modira.es",
  email: "info@modira.es",
  nif: "06641212P",
  address: {
    street: "Calle Lisboa 25",
    postalCode: "28670",
    locality: "Villaviciosa de Odón",
    region: "Madrid",
    country: "ES",
  },
  /**
   * Teléfono público. Vacío = no se publica. Al rellenarlo aparece solo en el pie,
   * en /contacto, al final del aviso legal y en el JSON-LD (telephone). Formato
   * legible, por ejemplo "+34 600 000 000".
   */
  phone: "" as string,
  /**
   * Perfiles públicos de MODIRA (schema.org sameAs). Vacío hasta que existan:
   * cada URL que se añada aparece en el pie («Síguenos») y en el JSON-LD.
   */
  sameAs: [] as readonly string[],
  claim: "Automatización que se nota. Y que se mantiene.",
  description:
    "MODIRA implanta y mantiene automatizaciones, con o sin IA, que conectan las herramientas de una pyme y quitan el trabajo repetitivo administrativo y comercial. Usa IA solo donde aporta (leer documentos, entender mensajes, asistentes); el resto son automatizaciones clásicas entre herramientas. Diagnóstico gratuito por escrito en menos de 24 horas, precio cerrado y mantenimiento con Modira Care.",
} as const;

/** "+34 600 000 000" → "tel:+34600000000". */
export const telHref = (phone: string) => `tel:${phone.replace(/[^+\d]/g, "")}`;

/** Nombre visible de un perfil de sameAs a partir de su dominio. */
export const profileLabel = (url: string) => {
  const host = new URL(url).hostname.replace(/^www\./, "");
  const known: Record<string, string> = { "linkedin.com": "LinkedIn", "instagram.com": "Instagram", "x.com": "X", "youtube.com": "YouTube", "github.com": "GitHub" };
  return known[host] ?? host;
};

export const CLIENT_PORTAL_URL: string =
  (import.meta.env.PUBLIC_CLIENT_PORTAL_URL as string | undefined) || "https://app.modira.es";

/* ------------------------------------------------------------------ */
/* Navegación                                                          */
/* ------------------------------------------------------------------ */

/**
 * `menu` indica que el elemento abre un panel con sus páginas hijas, leídas de
 * AUTOMATION_SERVICES (+ CARE_NAV aparte) o SECTORS (nunca escritas a mano). Sin JS, el elemento es un enlace
 * a la página índice.
 */
export type NavItem = { href: string; label: string; menu?: "services" | "sectors" };

export const NAV: readonly NavItem[] = [
  { href: "/servicios", label: "Servicios", menu: "services" },
  { href: "/sectores", label: "Sectores", menu: "sectors" },
  { href: "/como-trabajamos", label: "Cómo trabajamos" },
  { href: "/precios", label: "Precios" },
];

/** Recursos sueltos que se ofrecen dentro del panel de Servicios. */
export const RESOURCES = [{ href: "/recursos/calculadora-de-ahorro", label: "Calculadora de ahorro", line: "Calcula cuántas horas y euros te puede ahorrar una tarea." }] as const;

/* ------------------------------------------------------------------ */
/* Servicios                                                           */
/* ------------------------------------------------------------------ */

export type Service = {
  slug: string;
  area: string; // eyebrow corto
  name: string; // nombre en lenguaje del cliente
  h1: string;
  title: string; // <title> ≤ 60
  description: string; // meta ≤ 155
  promise: string; // mensaje clave
  /** Primer párrafo bajo el h1: qué es, para quién y qué resultado da (40-60 palabras). */
  lead: string;
  /** Versión corta para las tarjetas de /servicios. */
  summary: string;
  problems: string[];
  examples: { title: string; text: string }[];
  flow: { layer: "regla" | "ia" | "persona"; text: string }[];
  flowName: string;
  benefits: { title: string; how: string }[];
  faqs: { q: string; a: string }[];
  sectors: string[]; // slugs
  tier: 1 | 2;
  /** Se ejecuta de forma continua: la página explica dónde se ejecuta y enlaza al hosting. */
  runs?: boolean;
  /** Último cambio de contenido (sitemap y «Actualizado»). */
  updated: string;
};

export const SERVICES: Service[] = [
  {
    slug: "automatizacion-administrativa",
    area: "Administración",
    name: "Automatización administrativa",
    h1: "Automatización administrativa para pymes",
    title: "Automatización administrativa para pymes | MODIRA",
    description:
      "Facturas, cobros, documentos e informes que se registran solos. Implantación con precio cerrado y mantenimiento. Pide tu diagnóstico gratuito.",
    promise: "La administración deja de teclear y pasa a revisar.",
    lead: "Automatizamos el trabajo administrativo de pymes que hoy pasan datos a mano: facturas de proveedores que se leen y registran solas, recordatorios de cobro escalonados, documentos clasificados e informes semanales que llegan al correo. Lo que no cuadra no se registra sin que una persona lo apruebe. Tu programa de contabilidad se queda.",
    summary: "Quitamos de tu equipo el trabajo de pasar datos: facturas de proveedores, recordatorios de cobro, documentación e informes. Lo que necesita criterio sigue pasando por una persona.",
    problems: [
      "Facturas de proveedores que alguien copia a mano en la contabilidad.",
      "Cobros vencidos que se reclaman tarde o no se reclaman.",
      "Documentos que hay que pedir, perseguir y archivar uno a uno.",
      "El informe semanal que se monta en Excel cada lunes.",
    ],
    examples: [
      { title: "Leer facturas de proveedores", text: "La IA extrae proveedor, importe, fecha e impuestos del PDF y los registra." },
      { title: "Cuadrar con el pedido", text: "Se comprueba cada factura con su pedido o albarán; si no cuadra, se avisa." },
      { title: "Recordar cobros vencidos", text: "Avisos escalonados y registro de cada respuesta, sin que nadie tenga que acordarse." },
      { title: "Del parte a la factura", text: "Un trabajo terminado genera su factura con los datos ya validados." },
      { title: "Documentación ordenada", text: "Los documentos que llegan por correo se clasifican y archivan donde toca." },
      { title: "Informes que se hacen solos", text: "El resumen semanal llega a tu correo con los datos de tus herramientas." },
      { title: "Preparación para la factura electrónica", text: "Ordenamos el circuito de facturación para que el cambio normativo no te pille a mano." },
    ],
    flowName: "Facturas de proveedores",
    flow: [
      { layer: "regla", text: "Llega un correo con una factura en PDF" },
      { layer: "ia", text: "La IA lee proveedor, importe y fecha" },
      { layer: "regla", text: "Se comprueba con el pedido" },
      { layer: "regla", text: "Se registra en la contabilidad" },
      { layer: "persona", text: "Si no cuadra, la aprueba una persona" },
    ],
    benefits: [
      { title: "Tiempo", how: "Medimos cuánto tarda hoy la tarea (línea base) y lo comparamos después de implantarla." },
      { title: "Menos errores", how: "Las comprobaciones automáticas marcan lo que no cuadra antes de que llegue a la contabilidad." },
      { title: "Control", how: "Cada documento procesado queda registrado: qué llegó, qué se hizo y quién aprobó." },
    ],
    faqs: [
      { q: "¿Tengo que cambiar de programa de contabilidad?", a: "No. Trabajamos con el que ya usas, siempre que tenga alguna forma de conectarse (API, importación o correo). Si no la tiene, te lo decimos en el diagnóstico." },
      { q: "¿Qué pasa si la IA lee mal una factura?", a: "Por eso hay comprobaciones automáticas y un paso de revisión: lo que no cuadra no se registra sin que una persona lo apruebe." },
      { q: "¿Me prepara para la factura electrónica obligatoria?", a: "Te ayudamos a ordenar el circuito de facturación. La adaptación normativa concreta depende de tu programa de facturación y de los plazos oficiales, que conviene confirmar con tu asesoría." },
    ],
    sectors: ["asesorias-y-despachos", "mantenimiento-e-instalaciones"],
    tier: 1,
    runs: true,
    updated: "2026-12-12",
  },
  {
    slug: "automatizacion-comercial-y-atencion",
    area: "Ventas y atención",
    name: "Automatización comercial y atención al cliente",
    h1: "Automatización comercial y atención al cliente",
    title: "Automatización comercial y de WhatsApp | MODIRA",
    description:
      "Leads respondidos en minutos, citas agendadas y seguimiento sin olvidos en tu CRM. Automatización comercial y de WhatsApp, con IA solo donde aporta.",
    promise: "Ningún cliente sin respuesta, ningún seguimiento olvidado.",
    lead: "Automatizamos la parte comercial y la atención de pymes que reciben contactos por la web, el correo o WhatsApp. Cada contacto recibe respuesta en minutos, queda registrado en tu CRM y tiene un siguiente paso programado: cita, seguimiento o aviso. Las respuestas delicadas siguen pasando por una persona.",
    summary: "Cada contacto que llega por la web, el correo o WhatsApp recibe respuesta, queda registrado en tu CRM y tiene un siguiente paso programado.",
    problems: [
      "Leads que escriben por la web y reciben respuesta al día siguiente.",
      "El mismo WhatsApp contestado veinte veces.",
      "Citas que se cuadran a base de mensajes de ida y vuelta.",
      "Un CRM desactualizado porque rellenarlo es otra tarea más.",
    ],
    examples: [
      { title: "Respuesta inmediata", text: "Cada formulario recibe una respuesta útil en minutos, no un acuse genérico." },
      { title: "Cualificación", text: "Se recogen sector, tamaño y necesidad para priorizar a quién llamar primero." },
      { title: "Agenda automática", text: "Propuesta de huecos reales y confirmación sin intercambiar diez mensajes." },
      { title: "Recordatorios", text: "Avisos antes de la cita y seguimiento de presupuestos enviados." },
      { title: "CRM que se rellena solo", text: "Contactos, conversaciones y próximos pasos se registran sin teclear." },
      { title: "Resumen de llamadas", text: "Las notas de una llamada se resumen y se guardan en la ficha del cliente." },
    ],
    flowName: "Nuevo lead desde la web",
    flow: [
      { layer: "regla", text: "Entra un formulario de la web" },
      { layer: "ia", text: "La IA entiende qué necesita y lo clasifica" },
      { layer: "regla", text: "Se crea el contacto en el CRM" },
      { layer: "regla", text: "Se envía respuesta con huecos para hablar" },
      { layer: "persona", text: "Un comercial atiende los casos prioritarios" },
    ],
    benefits: [
      { title: "Velocidad de respuesta", how: "Medimos el tiempo entre que llega un contacto y recibe la primera respuesta, antes y después." },
      { title: "Sin olvidos", how: "Cada lead tiene un estado y un siguiente paso; lo que se queda parado genera un aviso." },
      { title: "Datos fiables", how: "El CRM refleja lo que de verdad ha pasado porque se alimenta de las propias conversaciones." },
    ],
    faqs: [
      { q: "¿Un cliente puede hablar con una persona?", a: "Siempre. Las automatizaciones responden lo repetitivo y derivan a tu equipo lo que necesita criterio o es delicado." },
      { q: "¿Funciona con WhatsApp Business?", a: "Sí, con la API oficial de WhatsApp Business. La cuenta va a tu nombre y su consumo lo pagas tú directamente; nosotros la configuramos con el acceso que nos des, sin sobrecoste por nuestra parte." },
      { q: "¿Necesito un CRM concreto?", a: "No. Trabajamos con el que ya usas. Si no tienes ninguno, te ayudamos a elegir e implantar uno que tu equipo use de verdad." },
    ],
    sectors: ["mantenimiento-e-instalaciones", "asesorias-y-despachos"],
    tier: 1,
    runs: true,
    updated: "2026-12-12",
  },
  {
    slug: "integracion-de-herramientas",
    area: "Herramientas conectadas",
    name: "Integración de herramientas",
    h1: "Integración de herramientas empresariales",
    title: "Integración de CRM, ERP y facturación | MODIRA",
    description:
      "Conectamos tu web, CRM, ERP, facturación y hojas de cálculo para que un dato se escriba una sola vez. Implantación con precio cerrado y mantenimiento mensual.",
    promise: "Un dato se escribe una vez.",
    lead: "Conectamos la web, el CRM, el ERP, la facturación y las hojas de cálculo de pymes cuyo equipo hace de puente copiando datos entre programas. Así un dato se escribe una sola vez y llega completo a donde hace falta. Trabajamos con tus herramientas actuales, sin sustituirlas, con precio cerrado.",
    summary: "Cuando tus programas no se hablan, tu equipo hace de puente copiando datos. Los conectamos para que la información viaje sola y llegue completa.",
    problems: [
      "El mismo cliente escrito en tres programas distintos.",
      "Un Excel que hace de sistema central porque nada más lo hace.",
      "Pedidos de la web que hay que pasar a mano al ERP.",
      "Datos que no coinciden entre facturación y CRM.",
    ],
    examples: [
      { title: "Web → CRM → facturación", text: "Un alta en la web crea el cliente en el CRM y en el programa de facturación." },
      { title: "Tienda online ↔ ERP", text: "Pedidos, stock y clientes sincronizados sin exportar e importar." },
      { title: "Sincronizar contactos", text: "Una sola ficha de cliente, actualizada en todas las herramientas." },
      { title: "Hojas de cálculo conectadas", text: "Si tu equipo trabaja en hojas de cálculo, las alimentamos solas desde el resto de sistemas." },
      { title: "Avisos entre sistemas", text: "Cuando algo cambia en un programa, quien tiene que saberlo se entera." },
    ],
    flowName: "Alta de cliente",
    flow: [
      { layer: "regla", text: "Se firma un presupuesto" },
      { layer: "regla", text: "Se crea el cliente en el CRM" },
      { layer: "regla", text: "Se da de alta en facturación" },
      { layer: "ia", text: "La IA revisa que los datos fiscales estén completos" },
      { layer: "persona", text: "Si falta algo, administración lo confirma" },
    ],
    benefits: [
      { title: "Un solo dato", how: "Contamos cuántas veces se escribe hoy el mismo dato y en cuántos sitios." },
      { title: "Menos errores", how: "Al no copiar a mano desaparecen las erratas entre programas." },
      { title: "Escalabilidad", how: "El volumen puede crecer sin que crezca el trabajo de pasar datos." },
    ],
    faqs: [
      { q: "¿Qué herramientas usáis para conectar?", a: "Construimos con n8n, que ejecutamos en nuestros servidores de la UE, y con APIs directas cuando hace falta. Si ya usas Make o Zapier, podemos trabajar con tu cuenta: es tuya y la pagas tú, como el resto de servicios de terceros. Todo queda documentado." },
      { q: "¿Y si un programa no tiene API?", a: "Buscamos otra vía (exportaciones, correo, conectores). Si no hay ninguna fiable, te lo decimos antes de presupuestar." },
      { q: "¿De quién son las integraciones?", a: "Tuyas, una vez pagado el proyecto: flujos, código y documentación. Las cuentas en las herramientas que conectan (tu CRM, tu correo o tu ERP) también son tuyas: van a tu nombre y las pagas tú." },
    ],
    sectors: ["mantenimiento-e-instalaciones", "asesorias-y-despachos"],
    tier: 1,
    runs: true,
    updated: "2026-12-12",
  },
  {
    slug: "modira-care",
    area: "Modira Care",
    name: "Mantenimiento y mejora continua · Modira Care",
    h1: "Mantenimiento de automatizaciones: Modira Care",
    title: "Mantenimiento de automatizaciones: Modira Care | MODIRA",
    description:
      "Soporte, mantenimiento y evolución de tus automatizaciones desde 149 €/mes con IVA incluido. Planes Essential, Growth, Business y Custom de renovación mensual.",
    promise: "Tu automatización no termina cuando se pone en producción.",
    lead: "Modira Care es el mantenimiento mensual de las automatizaciones que implantamos. Las herramientas cambian y las APIs se actualizan: supervisamos, corregimos y mejoramos los flujos incluidos en tu contrato para que sigan funcionando. Hay cuatro planes con IVA incluido: Essential 149 €, Growth 299 €, Business 499 € al mes y Custom.",
    summary: "Las herramientas cambian, las APIs se actualizan y los procesos evolucionan. Modira Care mantiene, supervisa y mejora las soluciones incluidas en tu contrato para que sigan funcionando.",
    problems: [
      "Automatizaciones que dejan de funcionar cuando cambia una herramienta.",
      "Nadie revisa si los flujos siguen haciendo lo que deben.",
      "Pequeños cambios que se quedan sin hacer porque no hay a quién pedirlos.",
    ],
    examples: [
      { title: "Resolución de incidencias", text: "Si algo falla en una solución cubierta, lo diagnosticamos y lo corregimos." },
      { title: "Revisión periódica", text: "Mensual, quincenal o continua según el plan." },
      { title: "Adaptación a cambios", text: "Cuando una herramienta externa cambia, adaptamos la integración." },
      { title: "Ajustes y optimización", text: "Cambiar una condición, un destinatario o un texto, o mejorar un flujo existente." },
      { title: "Monitorización avanzada", text: "En el plan Business, seguimiento de dependencias y del ecosistema completo." },
    ],
    flowName: "Incidencia en una integración",
    flow: [
      { layer: "regla", text: "Una herramienta externa cambia su API" },
      { layer: "regla", text: "El flujo afectado genera una alerta" },
      { layer: "ia", text: "Se agrupan los errores y se resume la causa" },
      { layer: "persona", text: "Un técnico de MODIRA adapta la integración" },
      { layer: "regla", text: "Queda registrado en tu historial" },
    ],
    benefits: [
      { title: "Continuidad", how: "Las soluciones cubiertas tienen un responsable con horas reservadas cada mes." },
      { title: "Previsibilidad", how: "Cuota mensual cerrada; si un trabajo supera las horas, se presupuesta antes de hacerlo." },
      { title: "Evolución", how: "Las horas se usan también para optimizar y hacer pequeñas mejoras dentro del alcance." },
    ],
    faqs: [
      { q: "¿Qué plan me corresponde?", a: "Lo marcan dos cosas: la complejidad técnica de lo que mantenemos fija el plan mínimo, y el nivel de servicio que quieras puede subirlo." },
      { q: "¿Las horas que no uso se acumulan?", a: "No. Las horas incluidas no se acumulan ni pasan al mes siguiente." },
      { q: "¿Una funcionalidad nueva entra en el mantenimiento?", a: "No. Nuevas automatizaciones, integraciones o módulos se presupuestan aparte, aunque queden horas disponibles." },
      { q: "¿Qué diferencia hay entre garantía y mantenimiento?", a: "Un error atribuible a nuestra implantación original se corrige sin consumir horas del plan durante la garantía de 90 días, que empieza cuando el proyecto entra en servicio. Lo demás se cubre con Modira Care." },
      { q: "¿El hosting va incluido?", a: "Sí. Si ejecutamos tus automatizaciones en nuestros servidores de la Unión Europea, el plan incluye el hosting sin cuota aparte: Essential hasta la modalidad Básico, Growth hasta Profesional y Business hasta Avanzado." },
    ],
    sectors: ["mantenimiento-e-instalaciones", "asesorias-y-despachos"],
    tier: 1,
    updated: "2026-12-12",
  },
  {
    slug: "agentes-de-ia",
    area: "Agentes de IA",
    name: "Agentes de IA para empresas",
    h1: "Agentes de IA para empresas, con supervisión",
    title: "Agentes de IA para empresas con supervisión | MODIRA",
    description:
      "Asistentes de IA con tareas concretas: leer documentos, atender consultas frecuentes y resumir llamadas. Siempre con supervisión humana y registro de todo.",
    promise: "Asistentes con tareas concretas, no robots que lo hacen todo.",
    lead: "Un agente de IA es un asistente que hace una tarea concreta: leer un documento, responder una consulta frecuente o resumir una conversación. Lo integramos en un proceso de tu empresa, con límites claros, registro de lo que hace y una persona al mando de lo importante, para quitar trabajo repetitivo a personas cualificadas.",
    summary: "Un agente de IA es un asistente que hace una tarea concreta: leer un documento, responder una consulta frecuente o resumir una conversación. Lo integramos dentro de un proceso, con límites claros y una persona al mando de lo importante.",
    problems: [
      "Tareas que exigen leer y entender: contratos, correos, formularios.",
      "Consultas repetidas que ocupan a personas cualificadas.",
      "Conocimiento de la empresa repartido entre correos y carpetas.",
    ],
    examples: [
      { title: "Asistente documental", text: "Lee documentos recibidos, extrae los datos y los deja listos para revisar." },
      { title: "Asistente de atención", text: "Responde preguntas frecuentes con la información de tu empresa y deriva lo demás." },
      { title: "Asistente interno", text: "Tu equipo consulta procedimientos y documentación propia sin buscar en carpetas." },
      { title: "Clasificación de correo", text: "Cada correo entrante se etiqueta y se envía a quien corresponde." },
    ],
    flowName: "Consulta de un cliente",
    flow: [
      { layer: "regla", text: "Llega una consulta por la web" },
      { layer: "ia", text: "El asistente busca la respuesta en tu información" },
      { layer: "regla", text: "Si es frecuente, responde y lo registra" },
      { layer: "persona", text: "Si es delicada, la deriva a una persona" },
      { layer: "regla", text: "Todo queda en el historial" },
    ],
    benefits: [
      { title: "Tareas concretas", how: "Cada agente tiene una función definida y medible, no un propósito general." },
      { title: "Supervisión", how: "Las decisiones importantes las aprueba una persona y todo queda registrado." },
      { title: "Transparencia", how: "El asistente se identifica como IA ante tus clientes." },
    ],
    faqs: [
      { q: "¿La IA puede equivocarse?", a: "Sí. Por eso cada agente tiene límites, las decisiones importantes las aprueba una persona y todo queda registrado." },
      { q: "¿Qué datos se envían al modelo de IA?", a: "Solo los necesarios para la tarea. Lo concretamos por escrito en el proyecto, junto con el proveedor de IA y dónde se tratan los datos." },
      { q: "¿Puedo probar uno?", a: "El asistente Modira AI de esta web es un ejemplo: responde dudas sobre nuestros servicios y te ayuda a preparar el diagnóstico." },
    ],
    sectors: ["asesorias-y-despachos", "mantenimiento-e-instalaciones"],
    tier: 2,
    runs: true,
    updated: "2026-12-12",
  },
  {
    slug: "desarrollo-a-medida",
    area: "Desarrollo a medida",
    name: "CRM, plataformas y desarrollo a medida",
    h1: "Desarrollo a medida: CRM, portales y webs conectadas",
    title: "CRM, portales y desarrollo a medida | MODIRA",
    description:
      "Cuando conectar herramientas no basta: CRM, áreas de cliente, aplicaciones internas y webs conectadas a tu sistema comercial. Con precio cerrado por hitos.",
    promise: "Cuando no existe la herramienta, la construimos.",
    lead: "Cuando el proceso no cabe en ningún programa estándar, construimos la pieza que falta: un CRM a la medida de tu forma de trabajar, un área privada para tus clientes, un panel interno o una web que registra cada contacto. Es para cuando conectar herramientas no basta, con precio cerrado por hitos.",
    summary: "A veces el proceso no cabe en ningún programa estándar. Construimos la pieza que falta: un CRM a la medida de tu forma de trabajar, un área privada para tus clientes, un panel interno o una web que registra cada contacto.",
    problems: [
      "Un CRM que nadie usa porque no encaja con cómo trabajáis.",
      "Clientes que piden por correo lo que podrían consultar solos.",
      "Una web que no genera contactos o no los registra en ningún sitio.",
    ],
    examples: [
      { title: "CRM y gestión", text: "Clientes, proyectos, presupuestos y facturación conectados, con las automatizaciones dentro." },
      { title: "Áreas de cliente", text: "Un portal donde tus clientes consultan su información, documentos y estado." },
      { title: "Aplicaciones internas", text: "Paneles y herramientas para procesos propios de tu empresa." },
      { title: "Web conectada", text: "Web comercial con formularios que entran en el CRM y disparan el seguimiento." },
      { title: "Pagos integrados", text: "Cobros online con Stripe conectados a tu facturación." },
    ],
    flowName: "Solicitud desde tu web",
    flow: [
      { layer: "regla", text: "Un cliente rellena un formulario" },
      { layer: "regla", text: "Se crea la ficha en el CRM" },
      { layer: "ia", text: "Se resume la necesidad para el equipo" },
      { layer: "persona", text: "Comercial prepara la propuesta" },
      { layer: "regla", text: "El cliente la acepta desde su área" },
    ],
    benefits: [
      { title: "Encaja con tu forma de trabajar", how: "Partimos de tu proceso real, no de un programa que obliga a cambiarlo." },
      { title: "Todo conectado", how: "La pieza nueva habla con tus herramientas desde el primer día." },
      { title: "Sin ataduras", how: "El código y la documentación son tuyos." },
    ],
    faqs: [
      { q: "¿Cómo se paga un desarrollo a medida?", a: "Con presupuesto cerrado y pagos vinculados a hitos del proyecto (inicio, desarrollo, pruebas, entrega). El plan de pagos concreto va en la propuesta y no cambia durante el proyecto." },
      { q: "¿Y si durante el proyecto quiero añadir algo?", a: "Una ampliación relevante se trata como un nuevo alcance con su propio presupuesto, sin cambiar en silencio las condiciones del proyecto original." },
      { q: "¿Quién lo mantiene después?", a: "Puedes contratar Modira Care, con planes según la complejidad del sistema, o encargárselo a quien quieras: el código y la documentación son tuyos." },
    ],
    sectors: ["mantenimiento-e-instalaciones", "asesorias-y-despachos"],
    tier: 2,
    updated: "2026-12-12",
  },
];

export const serviceBySlug = (slug: string) => SERVICES.find((s) => s.slug === slug);

/**
 * Modira Care no es un servicio de automatización más: es el mantenimiento que acompaña a los
 * proyectos (con hosting y horas). Decisión del titular, 2026-12-12: en el menú, /servicios, el pie,
 * llms.txt y el JSON-LD va aparte de los cinco servicios. Su página sigue en /servicios/modira-care.
 */
export const CARE_SLUG = "modira-care";
export const AUTOMATION_SERVICES = SERVICES.filter((s) => s.slug !== CARE_SLUG);
export const CARE_SERVICE = SERVICES.find((s) => s.slug === CARE_SLUG)!;
/** Bloque de Modira Care en el menú «Servicios» (escritorio y móvil). */
export const CARE_NAV = {
  href: `/servicios/${CARE_SLUG}`,
  label: "Modira Care",
  eyebrow: "Mantenimiento",
  line: "Tu automatización no termina cuando se pone en producción. Hosting incluido, desde 149 €/mes.",
} as const;

/* ------------------------------------------------------------------ */
/* Sectores (lanzamiento: 2)                                            */
/* ------------------------------------------------------------------ */

export type Sector = {
  slug: string;
  name: string;
  h1: string;
  title: string;
  description: string;
  pain: string;
  /** Primer párrafo bajo el h1: qué es, para quién y qué resultado da (40-60 palabras). */
  lead: string;
  /** Versión corta para las tarjetas de /sectores. */
  summary: string;
  day: string[];
  flow: string[];
  automations: { title: string; text: string }[];
  packageName: string;
  packageText: string;
  services: string[];
  faqs: { q: string; a: string }[];
  /** Último cambio de contenido (sitemap y «Actualizado»). */
  updated: string;
};

export const SECTORS: Sector[] = [
  {
    slug: "mantenimiento-e-instalaciones",
    name: "Mantenimiento e instalaciones",
    h1: "Automatización para empresas de mantenimiento e instalaciones",
    title: "Automatización para empresas de mantenimiento | MODIRA",
    description:
      "Del aviso a la factura sin papeles: recepción de avisos, órdenes de trabajo, partes digitales y facturación conectados. Diagnóstico gratuito.",
    pain: "Avisos que se pierden, partes en papel, facturas que llegan tarde.",
    lead: "Para empresas de climatización, fontanería, electricidad, ascensores, limpieza o PCI con técnicos en la calle y la administración esperando papeles. Conectamos el circuito completo: aviso, orden de trabajo, parte digital desde el móvil, factura y revisión programada. Así cada aviso termina en factura sin teclear dos veces y sin cambiar tu programa.",
    summary: "Climatización, fontanería, electricidad, ascensores, limpieza, PCI: el trabajo está en la calle, pero la administración se queda en la oficina esperando papeles. Conectamos el circuito completo para que cada aviso termine en factura sin teclear dos veces.",
    day: [
      "Avisos que llegan por teléfono y WhatsApp y se apuntan donde se puede.",
      "Partes de trabajo en papel que vuelven a la oficina días después.",
      "Facturas que se emiten tarde porque faltan datos del parte.",
      "Revisiones periódicas de contratos que dependen de la memoria de alguien.",
    ],
    flow: ["Aviso", "Orden de trabajo", "Parte digital", "Factura", "Revisión programada"],
    automations: [
      { title: "Recepción de avisos", text: "Cada aviso de WhatsApp, correo o web se registra con sus datos y prioridad." },
      { title: "Órdenes de trabajo", text: "El aviso se convierte en orden asignada al técnico, con dirección y contexto." },
      { title: "Parte digital", text: "El técnico cierra el trabajo desde el móvil, con fotos y firma." },
      { title: "Factura al cerrar", text: "El parte validado genera la factura sin volver a escribir nada." },
      { title: "Revisiones programadas", text: "Los contratos de mantenimiento avisan solos de la próxima revisión." },
      { title: "Aviso al cliente", text: "El cliente recibe confirmación de la cita y del trabajo realizado." },
    ],
    packageName: "Del aviso a la factura",
    packageText: "Recepción de avisos, orden de trabajo, parte digital, factura y recordatorio de revisión, conectados con las herramientas que ya usas.",
    services: ["automatizacion-comercial-y-atencion", "automatizacion-administrativa", "integracion-de-herramientas", "desarrollo-a-medida"],
    faqs: [
      { q: "¿Mis técnicos tienen que aprender un programa nuevo?", a: "Lo mínimo. Siempre que podemos, el técnico sigue usando el móvil como hasta ahora (WhatsApp, formulario sencillo) y lo demás ocurre detrás." },
      { q: "¿Sirve si ya tengo un programa de gestión?", a: "Sí. Conectamos con él en lugar de sustituirlo, si tiene forma de integrarse." },
    ],
    updated: "2026-12-12",
  },
  {
    slug: "asesorias-y-despachos",
    name: "Asesorías y despachos",
    h1: "Automatización para asesorías, despachos e ingenierías",
    title: "Automatización para asesorías y despachos | MODIRA",
    description:
      "Documentación sin perseguir a nadie: recordatorios, recepción y clasificación de documentos con IA y portal de cliente. Diagnóstico gratuito.",
    pain: "Documentación sin perseguir a nadie.",
    lead: "Para asesorías, gestorías, despachos, ingenierías y consultoras que dedican horas a pedir documentos, clasificarlos y responder lo mismo a cada cliente. Automatizamos los recordatorios, la recepción y la clasificación de documentos con IA y un portal de cliente, para que el equipo dedique su tiempo al trabajo técnico.",
    summary: "Asesorías, gestorías, despachos, ingenierías y consultoras dedican horas a pedir documentos, clasificarlos y responder lo mismo a cada cliente. Automatizamos esa parte para que el equipo dedique su tiempo al trabajo técnico.",
    day: [
      "Correos para pedir el mismo documento tres veces.",
      "Documentos que llegan por cinco canales distintos y hay que ordenar.",
      "Clientes que preguntan por el estado de su expediente.",
      "Plazos que se controlan en una hoja de cálculo.",
    ],
    flow: ["Recordatorio", "Recepción", "Clasificación con IA", "Expediente", "Aviso al cliente"],
    automations: [
      { title: "Recordatorios de documentación", text: "Cada cliente recibe lo que falta y cuándo, sin que nadie lo escriba." },
      { title: "Recepción y clasificación", text: "Los documentos recibidos se identifican y archivan en su expediente." },
      { title: "Portal de cliente", text: "Tus clientes suben documentos y consultan el estado sin llamar." },
      { title: "Control de plazos", text: "Avisos antes de cada vencimiento, por cliente y por obligación." },
      { title: "Respuestas frecuentes", text: "Las consultas repetidas se responden con la información de tu despacho." },
    ],
    packageName: "Documentación sin perseguir a nadie",
    packageText: "Recordatorios automáticos, recepción y clasificación documental con IA, portal de cliente y control de plazos.",
    services: ["automatizacion-administrativa", "agentes-de-ia", "integracion-de-herramientas", "desarrollo-a-medida"],
    faqs: [
      { q: "¿Qué pasa con la confidencialidad de los documentos?", a: "Definimos por escrito qué datos se tratan, dónde y con qué proveedor. La IA solo procesa lo necesario y una persona revisa lo importante." },
      { q: "¿Funciona con mi programa de gestión de despacho?", a: "Lo revisamos en el diagnóstico. Si tiene forma de conectarse, trabajamos sobre él." },
    ],
    updated: "2026-12-12",
  },
];

export const sectorBySlug = (slug: string) => SECTORS.find((s) => s.slug === slug);

/* ------------------------------------------------------------------ */
/* Modira Care (Mantenimientos.txt · precios oficiales, IVA incluido)   */
/* ------------------------------------------------------------------ */

export const CARE_PLANS = [
  {
    id: "essential",
    name: "Essential",
    price: 149,
    hours: 3,
    scope: "Básico",
    review: "Mensual",
    pitch: "Para soluciones sencillas que necesitan soporte y mantenimiento.",
    bullets: ["Hasta 3 h de trabajo al mes", "Incidencias, errores y consultas", "Revisión mensual", "Soporte estándar"],
  },
  {
    id: "growth",
    name: "Growth",
    price: 299,
    hours: 6,
    scope: "Estándar",
    review: "Quincenal",
    pitch: "Para ecosistemas conectados que necesitan soporte, optimización y evolución.",
    bullets: ["Hasta 6 h de trabajo al mes", "Todo Essential + soporte prioritario", "Revisión quincenal y optimización", "Pequeñas mejoras funcionales"],
  },
  {
    id: "business",
    name: "Business",
    price: 499,
    hours: 12,
    scope: "Avanzado",
    review: "Continua",
    pitch: "Para sistemas avanzados donde la continuidad y la evolución son críticas.",
    bullets: ["Hasta 12 h de trabajo al mes", "Todo Growth + monitorización avanzada", "Incidencias críticas prioritarias", "Reunión periódica de seguimiento"],
  },
] as const;

/* ------------------------------------------------------------------ */
/* Hosting y garantía (condiciones generales de contratación 3.1, §11-14) */
/* ------------------------------------------------------------------ */

/**
 * Precios con IVA incluido, iguales a hosting_tier_catalog_price (M/241-242).
 * `text` es el criterio de §14.2: la modalidad del proyecto la fija su automatización
 * más exigente (automations.complexity frente a projects.hosting_tier, M/235-236).
 * `includedIn`: included_hosting_tier de cada plan de Modira Care (M/242).
 */
export const HOSTING_TIERS = [
  { id: "none", name: "Sin hosting", price: 0, includedIn: null, text: "Instalamos las automatizaciones en tu infraestructura: tu propio servidor o tu cuenta de n8n Cloud." },
  { id: "basic", name: "Básico", price: 24.9, includedIn: "Essential", text: "Automatizaciones sencillas, con pocos pasos y pocas integraciones." },
  { id: "professional", name: "Profesional", price: 34.9, includedIn: "Growth", text: "Automatizaciones que conectan varias herramientas o usan inteligencia artificial." },
  { id: "advanced", name: "Avanzado", price: 49.9, includedIn: "Business", text: "Automatizaciones críticas para tu actividad, de gran volumen o con lógica compleja." },
] as const;

/** Qué es el hosting (§14.1): ejecución, supervisión y mantenimiento técnico. */
export const HOSTING_INCLUDES = [
  "Ejecución de tus automatizaciones en nuestros servidores, en la Unión Europea.",
  "Supervisión: cada ejecución y cada error quedan registrados y revisamos las incidencias.",
  "El estado de cada automatización y sus incidencias, a la vista en tu Área de Cliente.",
  "Actualizaciones y seguridad de los servidores y del software con el que se ejecutan.",
] as const;

export const HOSTING_EXCLUDES = [
  "Tus cuentas en servicios de terceros y sus consumos: WhatsApp Business, la API de IA o los SMS van a tu nombre y los pagas tú.",
  "Acceso a la plataforma de automatización: no entras en ella ni creas o editas flujos. Los cambios los hacemos nosotros.",
  "Corrección de errores, cambios y mejoras: van con la garantía, con Modira Care o con un presupuesto.",
] as const;

/** Lo esencial de «Sin hosting» para su tarjeta en /precios (el texto completo es HOSTING_NONE). */
export const HOSTING_NONE_CARD =
  "No las ejecutamos ni las supervisamos: su disponibilidad, actualización y seguridad dependen de ti.";

/**
 * Hosting incluido en Modira Care: maintenance_plans.included_hosting_tier (M/242). El plan
 * Custom no lleva una modalidad fija: va en la propuesta (plan_snapshot del contrato) y las
 * condiciones particulares de Care, §8, dicen «según la propuesta aceptada».
 */
export const HOSTING_CARE =
  "Con Modira Care no pagas hosting aparte. Essential lo incluye hasta la modalidad Básico, Growth hasta Profesional y Business hasta Avanzado; en Custom, la modalidad incluida se fija en la propuesta.";

export const HOSTING_NONE =
  "Instalamos las automatizaciones en tu propio servidor o en tu cuenta de n8n Cloud, con el acceso que nos des. No las ejecutamos ni las supervisamos, y no hay cuota. Su disponibilidad, actualización y seguridad dependen de ti: la garantía cubre los errores de nuestra implantación, no los de esa infraestructura.";

/** Decisión del titular (contratación §4, DPA §7): las cuentas de terceros son del cliente. */
export const THIRD_PARTY =
  "Las cuentas en servicios de terceros que use tu solución (WhatsApp Business, tu correo, tu CRM o ERP, Google o Microsoft, una API de IA) son tuyas: van a tu nombre y las pagas tú, también los consumos de IA, SMS u OCR. Nosotros las configuramos con el acceso que nos des y no revendemos consumos.";

export const WARRANTY_DAYS = 90;
export const REVIEW_BUSINESS_DAYS = 10;
export const MAX_REVIEW_PAUSES = 3;

/** 24.9 → "24,90 €"; 149 → "149 €". */
export const eur = (n: number) => (Number.isInteger(n) ? `${n} €` : `${n.toFixed(2).replace(".", ",")} €`);

export const HOSTING_FACTS = [
  "Una sola cuota por empresa: la de la modalidad más alta de tus proyectos en servicio. Cada proyecto tiene la modalidad de su automatización más exigente, fijada en el presupuesto.",
  "Empieza cuando ponemos el proyecto en servicio, después de que aceptes la entrega.",
  "Cuota mensual, por adelantado y sin permanencia. La baja se pide desde el Área de Cliente y se aplica al final del periodo pagado.",
  "Un cambio de modalidad, al alza o a la baja, se aplica en la siguiente renovación, sin prorrateo, y te avisamos antes de la nueva cuota.",
  "Un impago nunca detiene tus automatizaciones.",
] as const;

export const WARRANTY_FACTS = [
  `Tienes ${REVIEW_BUSINESS_DAYS} días hábiles para revisar la entrega. Cada incidencia que abres pausa el plazo, hasta ${MAX_REVIEW_PAUSES} veces por entrega.`,
  `Cuando aceptas la entrega, ponemos el proyecto en servicio y empieza la garantía de ${WARRANTY_DAYS} días naturales.`,
  "La garantía corrige sin coste, y sin gastar horas de mantenimiento, los errores atribuibles a nuestra implantación.",
] as const;

/** Tabla comparativa de Mantenimientos.txt §12. */
/** "yes" / "no" se pintan como icono con texto para lectores de pantalla; otro texto se muestra tal cual. */
export type CareCell = "yes" | "no" | (string & {});
export const CARE_MATRIX: { label: string; values: [CareCell, CareCell, CareCell] }[] = [
  { label: "Soporte técnico, incidencias y errores", values: ["yes", "yes", "yes"] },
  { label: "Consultas técnicas y ajustes menores", values: ["yes", "yes", "yes"] },
  { label: "Adaptación a cambios de herramientas", values: ["yes", "yes", "yes"] },
  { label: "Revisión", values: ["Mensual", "Quincenal", "Continua"] },
  { label: "Soporte prioritario", values: ["no", "yes", "yes"] },
  { label: "Optimización y ajustes de lógica", values: ["no", "yes", "yes"] },
  { label: "Mejoras funcionales", values: ["no", "yes", "yes"] },
  { label: "Asesoramiento técnico", values: ["no", "yes", "yes"] },
  { label: "Monitorización avanzada", values: ["no", "no", "yes"] },
  { label: "Incidencias críticas prioritarias", values: ["no", "no", "yes"] },
  { label: "Reunión periódica", values: ["no", "no", "yes"] },
  { label: "Hosting incluido", values: ["Básico", "Profesional", "Avanzado"] },
];

export const SCOPES = [
  { id: "basico", label: "Básico", text: "Pocas automatizaciones sencillas, integraciones estándar, sin backend propio." },
  { id: "estandar", label: "Estándar", text: "Varias automatizaciones conectadas, CRM, APIs, IA, webhooks o bases de datos." },
  { id: "avanzado", label: "Avanzado", text: "Aplicaciones web, áreas privadas, backend propio, Stripe, procesos críticos." },
] as const;

/* ------------------------------------------------------------------ */
/* FAQ general (home)                                                  */
/* ------------------------------------------------------------------ */

export const HOME_FAQS = [
  {
    q: "¿Cuánto cuesta automatizar un proceso?",
    a: "Depende de lo que automaticemos. Tras el diagnóstico gratuito te damos un presupuesto cerrado para la implantación, con pagos vinculados a hitos del proyecto. Si ejecutamos tus automatizaciones, el hosting va desde 24,90 €/mes; Modira Care, que lo incluye, desde 149 €/mes. Todo con IVA incluido.",
  },
  {
    q: "¿Qué pasa si una automatización falla?",
    a: "Si el fallo viene de nuestra implantación, lo corregimos sin coste dentro de la garantía de 90 días, que empieza cuando el proyecto entra en servicio. Con Modira Care, además, resolvemos incidencias, adaptamos integraciones cuando cambia una herramienta y revisamos periódicamente que todo funcione.",
  },
  {
    q: "¿Necesito cambiar mis programas?",
    a: "No. Trabajamos con los que ya usas, salvo que no tengan ninguna forma de conectarse. En ese caso te lo decimos en el diagnóstico.",
  },
  {
    q: "¿La IA puede equivocarse?",
    a: "Sí. Por eso usamos IA solo donde aporta, las decisiones importantes las aprueba una persona y todo queda registrado.",
  },
  {
    q: "¿De quién es lo que construís?",
    a: "Tuyo, una vez pagado el proyecto: flujos, código y documentación. Las cuentas de terceros que use (una API de IA o WhatsApp Business, por ejemplo) también son tuyas: van a tu nombre y las pagas tú.",
  },
  {
    q: "¿Trabajáis con empresas pequeñas?",
    a: "Sí. Trabajamos sobre todo con pymes de servicios, de unas pocas personas a un centenar, con administración o equipo comercial saturados.",
  },
  {
    q: "¿Y si no merece la pena automatizar?",
    a: "Te lo decimos en el diagnóstico. Es gratuito y sin compromiso precisamente para eso.",
  },
];

/* ------------------------------------------------------------------ */
/* Formulario                                                          */
/* ------------------------------------------------------------------ */

/** Mismos valores que el formulario anterior (continuidad de datos en el CRM). */
export const EMPLOYEE_RANGES = ["Solo yo", "2 a 10", "11 a 50", "51 a 250", "Más de 250"] as const;

export const SECTOR_OPTIONS = [
  "Mantenimiento e instalaciones",
  "Asesoría, gestoría o despacho",
  "Ingeniería o consultoría",
  "Clínica o centro de salud privado",
  "Comercio o distribución B2B",
  "Construcción o reformas",
  "Industria",
  "Otro",
] as const;

/**
 * Herramientas del formulario de diagnóstico (opcional, migración 283a). Las claves son una lista
 * cerrada que valida submit_audit_request; el CRM las muestra con las mismas etiquetas. «Otras»
 * abre un campo de texto (herramientas_otras, máx. 200).
 */
export const TOOL_OPTIONS = [
  { key: "excel_sheets", label: "Excel / Google Sheets" },
  { key: "gmail_outlook", label: "Gmail / Outlook" },
  { key: "whatsapp", label: "WhatsApp" },
  { key: "holded", label: "Holded" },
  { key: "sage_a3", label: "Sage / A3" },
  { key: "odoo", label: "Odoo" },
  { key: "hubspot_pipedrive", label: "HubSpot / Pipedrive" },
  { key: "shopify_woocommerce", label: "Shopify / WooCommerce" },
  { key: "drive_dropbox", label: "Google Drive / Dropbox" },
] as const;

/**
 * Documentos legales. TODOS los textos viven en Supabase (legal_documents):
 * la página /legal/<slug> pinta la versión vigente de `type` en el build y la
 * vuelve a leer en el navegador, así que publicar una versión nueva desde el
 * SQL editor (publish_legal_document_version) actualiza la web al momento.
 */
export type LegalDocEntry = {
  key: string;
  slug: string;
  type: string;
  label: string;
  description: string;
};

export const LEGAL_DOCS: readonly LegalDocEntry[] = [
  { key: "aviso", slug: "aviso-legal", type: "legal_notice", label: "Aviso legal", description: "Datos identificativos del titular de www.modira.es (nombre, NIF, domicilio y correo de contacto) y condiciones de acceso y de uso del sitio web de MODIRA." },
  { key: "privacidad", slug: "privacidad", type: "privacy_information", label: "Información de privacidad", description: "Qué datos personales trata MODIRA, para qué, con qué base jurídica, durante cuánto tiempo, con qué proveedores y cómo puedes ejercer tus derechos." },
  { key: "cookies", slug: "cookies", type: "cookie_policy", label: "Política de cookies", description: "Cookies y almacenamiento que usa www.modira.es, para qué sirven, cuánto duran y cómo aceptarlas, rechazarlas o retirar el consentimiento en cualquier momento." },
  { key: "terminos", slug: "terminos", type: "terms_of_use", label: "Términos de uso", description: "Condiciones de uso del sitio web y del Área de Cliente de MODIRA: registro, cuenta de usuario, uso permitido de la plataforma y responsabilidades de cada parte." },
  { key: "contratacion", slug: "condiciones-contratacion", type: "contract_terms", label: "Condiciones de contratación de proyectos y hosting", description: "Cómo se contratan los proyectos y el hosting de MODIRA: presupuesto y firma, pagos por hitos, entrega, garantía de 90 días, cuotas de hosting y propiedad." },
  { key: "mantenimiento", slug: "mantenimiento", type: "maintenance_contract_terms", label: "Condiciones de mantenimiento Modira Care", description: "Condiciones generales de Modira Care: qué incluye el mantenimiento, horas mensuales, renovación mensual, baja sin preaviso, cambios de plan e impagos." },
  { key: "mantenimientoPlanes", slug: "mantenimiento-planes", type: "maintenance_specific_conditions", label: "Condiciones particulares de los planes Modira Care", description: "Precios con IVA incluido, horas mensuales, nivel técnico y prestaciones de cada plan Modira Care: Essential, Growth, Business y Custom, con sus diferencias." },
  { key: "encargo", slug: "encargo-tratamiento", type: "data_processing_agreement", label: "Encargo del tratamiento de datos", description: "Acuerdo de encargo del tratamiento (artículo 28 del RGPD) entre MODIRA y sus clientes: objeto del encargo, subencargados y medidas de seguridad aplicadas." },
  { key: "auditoria", slug: "condiciones-auditoria", type: "audit_terms", label: "Condiciones del diagnóstico gratuito", description: "Qué incluye el diagnóstico gratuito de MODIRA, qué no garantiza, cuándo recibes la respuesta y cómo se tratan los datos que envías en el formulario." },
  { key: "ia", slug: "uso-de-ia", type: "ai_usage", label: "Uso de inteligencia artificial", description: "Qué es Modira AI, el asistente de la web: qué datos trata, qué proveedor de IA usa, cuánto se conservan las conversaciones y qué no hace ni decide el asistente." },
  { key: "privacidadPersonal", slug: "privacidad-personal", type: "worker_privacy_information", label: "Privacidad del personal de MODIRA", description: "Qué datos trata MODIRA de las personas que trabajan para ella, con qué base jurídica, durante cuánto tiempo, con qué proveedores y cómo ejercer los derechos." },
] as const;

/** Rutas legales por clave (para enlaces). */
export const LEGAL = {
  aviso: "/legal/aviso-legal",
  privacidad: "/legal/privacidad",
  cookies: "/legal/cookies",
  terminos: "/legal/terminos",
  contratacion: "/legal/condiciones-contratacion",
  mantenimiento: "/legal/mantenimiento",
  mantenimientoPlanes: "/legal/mantenimiento-planes",
  encargo: "/legal/encargo-tratamiento",
  auditoria: "/legal/condiciones-auditoria",
  ia: "/legal/uso-de-ia",
  privacidadPersonal: "/legal/privacidad-personal",
} as const;
