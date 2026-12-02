/*
 * Contenido comercial de la web pública de Modira.
 *
 * Fuentes únicas (no añadir afirmaciones sin fuente):
 *  - Mantenimientos.txt  → Modira Care, alcance, horas, incluido / no incluido.
 *  - Guía explicativa del sistema de pagos → presupuesto cerrado y pagos por hitos.
 *  - Condiciones de la Auditoría Gratuita (legal_documents.audit_terms).
 *  - Decisiones confirmadas por el titular el 30/11/2026 (precios IVA incluido,
 *    sin precios de implantación publicados, tres líneas de servicio).
 */

export const SITE = {
  name: "Modira",
  legalName: "Adrián Modino Merino",
  url: "https://www.modira.es",
  email: "info@modira.es",
  locale: "es_ES",
  instagram: "https://www.instagram.com/modira.es/",
  linkedin: "https://www.linkedin.com/company/modira/",
  clientAccess: "/auth",
} as const;

/* Navegación (03-PAGE/COPY.md § Cabecera). «Casos» no aparece: no hay casos
 * reales publicables todavía (marcador [CASO 1..3]); un enlace que no lleva a
 * ninguna parte es peor que no tenerlo. Su hueco lo ocupa Mantenimiento, que
 * sí es catálogo vigente. */
/* Peso real de la portada transferida (HTML + CSS + JS + fuente + three.js),
 * medido con Playwright sobre el build de producción. Si cambia el build, se
 * vuelve a medir y se actualiza: se cambia el texto, no la medición. */
export const PAGE_WEIGHT_KB = 350;

export const MAIN_NAV = [
  { href: "/automatizacion", label: "Automatización" },
  { href: "/software", label: "Software" },
  { href: "/plataforma", label: "Plataforma" },
  { href: "/mantenimiento", label: "Mantenimiento" },
] as const;

export const SECONDARY_NAV = [
  { href: "/como-trabajamos", label: "Cómo trabajamos" },
  { href: "/quienes-somos", label: "Quiénes somos" },
  { href: "/contacto", label: "Contacto" },
] as const;

export type ServiceSlug =
  | "automatizacion-de-procesos"
  | "automatizacion-con-ia"
  | "diseno-web";

export interface ServiceStep {
  title: string;
  text: string;
}

export interface ServiceExample {
  label: string;
  flow: string[];
}

export interface Service {
  slug: ServiceSlug;
  path: string;
  name: string;
  /** Nombre en minúscula para mitad de frase (respeta siglas como IA). */
  lower: string;
  short: string;
  /** H1 de la página de servicio */
  headline: string;
  intro: string;
  problems: string[];
  deliverables: { title: string; text: string }[];
  examples: ServiceExample[];
  tools: string[];
  notIncluded: string[];
  faqs: { q: string; a: string }[];
}

export const SERVICES: Service[] = [
  {
    slug: "automatizacion-de-procesos",
    path: "/servicios/automatizacion-de-procesos",
    name: "Automatización de procesos",
    lower: "automatización de procesos",
    short:
      "Conectamos tus herramientas para que los datos viajen solos: formularios, CRM, email, facturación y bases de datos.",
    headline: "Automatización de procesos empresariales con Make, n8n y Zapier",
    intro:
      "Copiar datos de un formulario al CRM, reenviar emails, preparar el mismo documento cada semana o perseguir a un cliente para que pague. Diseñamos flujos que hacen ese trabajo por tu equipo, con reglas claras y sin perder el control.",
    problems: [
      "Cada cliente nuevo se da de alta a mano en varias herramientas.",
      "Preparáis cada semana el mismo informe o el mismo documento.",
      "Los recordatorios de pago y seguimiento dependen de una hoja de cálculo.",
      "Los errores al copiar datos se descubren cuando ya han causado un problema.",
    ],
    deliverables: [
      {
        title: "Análisis del proceso",
        text: "Entendemos cómo se trabaja hoy, qué herramientas intervienen y dónde se pierde el tiempo antes de proponer nada.",
      },
      {
        title: "Diseño del flujo",
        text: "Definimos disparadores, condiciones, datos y destinatarios. Sabes qué hará la automatización antes de construirla.",
      },
      {
        title: "Integración e implementación",
        text: "Conectamos formularios, CRM, email, webhooks, APIs y bases de datos con la plataforma que mejor encaja en cada caso.",
      },
      {
        title: "Pruebas y entrega",
        text: "Probamos el flujo con casos reales antes de ponerlo en producción y te explicamos cómo funciona.",
      },
    ],
    examples: [
      { label: "Captación", flow: ["Formulario web", "CRM", "Email automático"] },
      { label: "Bienvenida", flow: ["Nuevo cliente", "Email de bienvenida"] },
      {
        label: "Facturación",
        flow: ["CRM", "Facturación", "Email", "Registro en base de datos"],
      },
    ],
    tools: ["Make", "Zapier", "n8n", "CRM", "Email", "Webhooks", "APIs", "Bases de datos"],
    notIncluded: [
      "El mantenimiento posterior no está incluido en el proyecto: se contrata aparte con Modira Care si lo necesitas.",
      "Las licencias de herramientas de terceros (por ejemplo Make, Zapier o tu CRM) corren a cargo de tu empresa.",
    ],
    faqs: [
      {
        q: "¿Qué procesos se pueden automatizar?",
        a: "Normalmente, los que se repiten, siguen reglas y mueven datos entre herramientas: captación y seguimiento de leads, avisos, altas de clientes, facturación o registros en bases de datos. En la auditoría gratuita valoramos si tu caso concreto tiene sentido automatizarlo.",
      },
      {
        q: "¿Con qué herramientas trabajáis?",
        a: "Trabajamos con plataformas como Make, Zapier y n8n, además de CRM, email, webhooks, APIs y bases de datos. Elegimos la herramienta según tu proceso y lo que ya utiliza tu empresa.",
      },
      {
        q: "¿Cuánto cuesta automatizar un proceso?",
        a: "Depende de la complejidad, la duración y las integraciones. Tras la auditoría preparamos un presupuesto cerrado con el alcance, el importe y los pagos vinculados a hitos del proyecto.",
      },
    ],
  },
  {
    slug: "automatizacion-con-ia",
    path: "/servicios/automatizacion-con-ia",
    name: "IA aplicada a procesos",
    lower: "IA aplicada a procesos",
    short:
      "Incorporamos inteligencia artificial donde aporta: clasificar, extraer datos, redactar respuestas y asistir a tu equipo.",
    headline: "Inteligencia artificial aplicada a los procesos de tu pyme",
    intro:
      "La IA es útil cuando forma parte de un proceso con un objetivo claro: entender una solicitud, clasificarla, extraer los datos importantes o preparar una respuesta. La integramos dentro de tus automatizaciones, con revisión humana donde hace falta.",
    problems: [
      "Tu equipo lee y clasifica a mano emails, formularios o documentos.",
      "Extraer datos de documentos para pasarlos a otra herramienta lleva horas.",
      "Las respuestas a preguntas frecuentes se redactan una y otra vez.",
      "Has probado herramientas de IA sueltas, pero no están conectadas a tu forma de trabajar.",
    ],
    deliverables: [
      {
        title: "Casos de uso con sentido",
        text: "Identificamos en qué paso del proceso la IA aporta valor y en cuál es mejor una regla sencilla.",
      },
      {
        title: "Clasificación y extracción",
        text: "Automatizaciones que interpretan solicitudes, clasifican leads o extraen datos para enviarlos a tu CRM o base de datos.",
      },
      {
        title: "Asistentes y borradores",
        text: "Asistentes que preparan respuestas o resúmenes para que tu equipo revise y decida.",
      },
      {
        title: "Integración en tus flujos",
        text: "La IA no queda aislada: se conecta con formularios, CRM, email y el resto de tus automatizaciones.",
      },
    ],
    examples: [
      {
        label: "Comercial",
        flow: ["Web", "Formulario", "CRM", "IA", "Email", "Seguimiento comercial"],
      },
      { label: "Clasificación", flow: ["Email entrante", "IA clasifica", "Tarea en CRM"] },
    ],
    tools: ["IA", "CRM", "Email", "APIs", "Webhooks", "Bases de datos"],
    notIncluded: [
      "No prometemos que la IA sustituya decisiones que deben tomar personas: diseñamos los puntos de revisión.",
      "Los costes de uso de los proveedores de IA, cuando existan, se detallan en el presupuesto.",
    ],
    faqs: [
      {
        q: "¿Mis datos se usan para entrenar modelos de IA?",
        a: "Lo valoramos en cada proyecto según el proveedor y el tipo de datos. Definimos qué información se envía, a quién y con qué condiciones antes de implementar nada, y evitamos enviar datos personales innecesarios.",
      },
      {
        q: "¿Necesito tener ya automatizaciones para usar IA?",
        a: "No. Muchas veces la IA se incorpora dentro de una automatización nueva. En la auditoría revisamos tu proceso y te decimos si la IA tiene sentido o si basta con una regla.",
      },
      {
        q: "¿La IA puede equivocarse?",
        a: "Sí. Por eso diseñamos validaciones y puntos de revisión humana en los pasos donde un error tendría consecuencias.",
      },
    ],
  },
  {
    slug: "diseno-web",
    path: "/servicios/diseno-web",
    name: "Diseño web",
    lower: "diseño web",
    short:
      "Webs corporativas pensadas para captar clientes, conectadas desde el primer día con tu CRM y tus automatizaciones.",
    headline: "Diseño web para pymes orientado a captar clientes",
    intro:
      "Una web corporativa debe explicar bien lo que haces y convertir visitas en contactos. Diseñamos y desarrollamos webs rápidas, accesibles y preparadas para SEO, con formularios que llegan directamente a tu CRM y activan el seguimiento.",
    problems: [
      "Tu web está anticuada y no transmite lo que hoy es tu empresa.",
      "Los formularios llegan a un email que nadie revisa a tiempo.",
      "No sabes qué páginas o campañas te traen contactos.",
      "Cada cambio en la web depende de alguien que ya no está disponible.",
    ],
    deliverables: [
      {
        title: "Estructura y contenidos",
        text: "Arquitectura de páginas pensada para tus servicios, tus clientes y la búsqueda en Google.",
      },
      {
        title: "Diseño y desarrollo",
        text: "Diseño a medida, adaptado a móvil, accesible y optimizado para cargar rápido.",
      },
      {
        title: "Captación conectada",
        text: "Formularios que envían cada solicitud a tu CRM y disparan el email o la tarea de seguimiento.",
      },
      {
        title: "Medición y legalidad",
        text: "Analítica con consentimiento de cookies, políticas legales enlazadas y SEO técnico de base.",
      },
    ],
    examples: [
      { label: "Lead", flow: ["Web", "Formulario", "CRM", "Email automático"] },
      { label: "Seguimiento", flow: ["Formulario", "CRM", "Tarea comercial"] },
    ],
    tools: ["React", "SEO técnico", "Analítica", "CRM", "Formularios", "Supabase"],
    notIncluded: [
      "Los textos, fotografías y datos de tu empresa los aportas tú o se presupuestan aparte.",
      "Dominio y alojamiento se contratan a nombre de tu empresa.",
    ],
    faqs: [
      {
        q: "¿La web incluye SEO?",
        a: "Incluye SEO técnico de base: estructura de páginas, metadatos, sitemap, datos estructurados y rendimiento. El posicionamiento depende además del contenido y de la competencia, por lo que no garantizamos posiciones concretas.",
      },
      {
        q: "¿Podré conectar la web con mi CRM?",
        a: "Sí, es parte del enfoque: los formularios pueden enviar cada solicitud a tu CRM y activar automatizaciones de seguimiento.",
      },
      {
        q: "¿Quién mantiene la web después?",
        a: "Puedes contratar el mantenimiento con Modira Care. El plan depende de la complejidad de lo que haya que mantener y del nivel de servicio que necesites.",
      },
    ],
  },
];

/* ---------------------------------------------------------------------------
 * MODIRA CARE — Mantenimientos.txt §8–§17 y tabla §12
 * ------------------------------------------------------------------------- */

export type PlanCode = "essential" | "growth" | "business";

export interface CarePlan {
  code: PlanCode;
  name: string;
  price: number;
  hours: number;
  scope: "Básico" | "Estándar" | "Avanzado";
  tagline: string;
  forWho: string;
  includes: string[];
  scopeExamples: string[];
}

export const CARE_PLANS: CarePlan[] = [
  {
    code: "essential",
    name: "Essential",
    price: 149,
    hours: 3,
    scope: "Básico",
    tagline: "Soporte y mantenimiento esencial para soluciones sencillas.",
    forWho:
      "Para empresas con pocas automatizaciones que necesitan que sigan funcionando y tener a quién recurrir.",
    includes: [
      "Soporte técnico sobre las soluciones cubiertas",
      "Resolución de incidencias y corrección de errores",
      "Consultas técnicas y ajustes menores",
      "Adaptaciones menores por cambios de herramientas",
      "Revisión mensual y mantenimiento preventivo básico",
    ],
    scopeExamples: [
      "Automatizaciones sencillas de email, formularios y notificaciones",
      "Hasta unas 3 integraciones estándar",
      "Sin backend personalizado ni procesos críticos",
    ],
  },
  {
    code: "growth",
    name: "Growth",
    price: 299,
    hours: 6,
    scope: "Estándar",
    tagline: "Soporte, mantenimiento y evolución de soluciones empresariales.",
    forWho:
      "Para empresas que dependen de varias automatizaciones conectadas y quieren optimizarlas y adaptarlas a sus procesos.",
    includes: [
      "Todo lo de Essential",
      "Soporte prioritario y revisión quincenal",
      "Optimización de automatizaciones y ajustes de lógica",
      "Mejoras de rendimiento y pequeñas mejoras funcionales",
      "Adaptación a cambios de procesos e integraciones",
      "Revisión de dependencias y asesoramiento técnico",
    ],
    scopeExamples: [
      "Varias automatizaciones relacionadas entre sí",
      "APIs, CRM, bases de datos, webhooks e IA",
      "Integraciones múltiples entre herramientas",
    ],
  },
  {
    code: "business",
    name: "Business",
    price: 499,
    hours: 12,
    scope: "Avanzado",
    tagline: "Mantenimiento continuo de ecosistemas digitales avanzados.",
    forWho:
      "Para empresas cuya actividad depende de varios sistemas, automatizaciones e integraciones críticas.",
    includes: [
      "Todo lo de Growth",
      "Atención prioritaria e incidencias críticas prioritarias",
      "Monitorización avanzada y revisión continua del ecosistema",
      "Seguimiento de dependencias y optimización continua",
      "Evolución de las soluciones existentes",
      "Reunión periódica de seguimiento",
    ],
    scopeExamples: [
      "Aplicaciones web, áreas privadas y backend",
      "Bases de datos, APIs propias, Stripe e IA",
      "Sistemas de facturación e integraciones críticas",
    ],
  },
];

type Cell = true | false | string;

export const CARE_MATRIX: { label: string; values: [Cell, Cell, Cell] }[] = [
  { label: "Soporte técnico", values: [true, true, true] },
  { label: "Resolución de incidencias", values: [true, true, true] },
  { label: "Corrección de errores", values: [true, true, true] },
  { label: "Consultas técnicas", values: [true, true, true] },
  { label: "Ajustes menores", values: [true, true, true] },
  { label: "Adaptación a cambios de herramientas", values: [true, true, true] },
  { label: "Revisión", values: ["Mensual", "Quincenal", "Continua"] },
  { label: "Soporte prioritario", values: [false, true, true] },
  { label: "Optimización", values: [false, true, true] },
  { label: "Ajustes de lógica", values: [false, true, true] },
  { label: "Mejoras funcionales", values: [false, true, true] },
  { label: "Asesoramiento técnico", values: [false, true, true] },
  { label: "Monitorización avanzada", values: [false, false, true] },
  { label: "Incidencias críticas prioritarias", values: [false, false, true] },
  { label: "Reunión periódica", values: [false, false, true] },
  { label: "Horas incluidas al mes", values: ["3 h", "6 h", "12 h"] },
  { label: "Alcance técnico", values: ["Básico", "Estándar", "Avanzado"] },
];

export const CARE_INCLUDED_EXAMPLES = [
  "Corregir un error existente",
  "Cambiar una condición o un parámetro",
  "Cambiar un destinatario o un texto automático",
  "Adaptar una integración existente",
  "Optimizar un flujo existente",
  "Adaptar una solución a cambios de una herramienta externa",
  "Pequeñas mejoras funcionales",
  "Consultas técnicas sobre las soluciones cubiertas",
];

export const CARE_NOT_INCLUDED = [
  "Nuevas automatizaciones, integraciones o aplicaciones",
  "Nuevos módulos o nuevas funcionalidades",
  "Rediseños completos y migraciones",
  "Cambios sustanciales de arquitectura",
  "Desarrollo de APIs nuevas",
  "Creación de nuevos procesos empresariales",
];

export const CARE_CUSTOM_NEEDS = [
  "Más horas de trabajo",
  "Ecosistemas de gran tamaño o sistemas críticos",
  "SLA y tiempos de respuesta específicos",
  "Soporte fuera del horario estándar",
  "Varias aplicaciones o varias empresas",
  "Requisitos específicos de seguridad",
];

export const CARE_FAQS = [
  {
    q: "¿Cómo sé qué plan necesito?",
    a: "El plan lo determinan dos cosas: el nivel de servicio que quieres y la complejidad técnica de lo que hay que mantener. La complejidad marca el mínimo; el nivel de servicio puede hacer que subas de plan. Un ecosistema avanzado no puede cubrirse con Essential aunque solo se necesiten pocas horas.",
  },
  {
    q: "¿Las horas que no uso se acumulan?",
    a: "No. Las horas incluidas corresponden a cada periodo de facturación y no se trasladan al siguiente.",
  },
  {
    q: "¿Qué pasa si necesito más horas en un mes?",
    a: "Si una actuación incluida en el alcance necesita superar las horas disponibles, te presupuestamos las horas adicionales antes de hacer el trabajo.",
  },
  {
    q: "¿Puedo pedir una automatización nueva con mis horas de mantenimiento?",
    a: "No. Que queden horas disponibles no convierte una funcionalidad o un proyecto nuevo en parte del mantenimiento. Lo nuevo se presupuesta aparte.",
  },
  {
    q: "¿Qué cubre exactamente mi contrato?",
    a: "Las soluciones, proyectos y automatizaciones que aparecen expresamente en tu contrato. Si añades una solución nueva, evaluamos si cabe en tu alcance, si requiere cambiar de plan o si es un proyecto nuevo.",
  },
  {
    q: "¿El mantenimiento es lo mismo que la garantía?",
    a: "No. Si aparece un error atribuible a la implementación original durante el periodo de garantía, lo corregimos sin consumir horas de tu contrato. Fuera de la garantía, o cuando no se trata de un defecto de implementación, se aplica el mantenimiento.",
  },
];

/* ---------------------------------------------------------------------------
 * MÉTODO — Guía de pagos y Condiciones de la auditoría
 * ------------------------------------------------------------------------- */

export const METHOD_STEPS = [
  {
    title: "Auditoría gratuita",
    text: "Nos cuentas el proceso que quieres mejorar. Lo analizamos y te explicamos qué tiene sentido hacer. Sin coste y sin obligación de contratar.",
  },
  {
    title: "Presupuesto cerrado",
    text: "Si quieres continuar, recibes un presupuesto con alcance, importe total, hitos y plan de pagos. Al aceptarlo, esas condiciones quedan fijadas.",
  },
  {
    title: "Desarrollo por hitos",
    text: "Construimos la solución por fases. Cada pago va ligado a un momento concreto del proyecto, no a fechas arbitrarias.",
  },
  {
    title: "Pruebas y entrega",
    text: "Probamos antes de poner en producción y te entregamos la solución funcionando, con la garantía de implementación.",
  },
  {
    title: "Mantenimiento",
    text: "Si lo necesitas, Modira Care mantiene, supervisa y evoluciona las soluciones incluidas en tu contrato.",
  },
];

export const HOME_FAQS = [
  {
    q: "¿La auditoría es gratis de verdad?",
    a: "Sí. Solicitarla y recibirla no tiene coste, no genera cuotas ni permanencias y no te obliga a aceptar ningún presupuesto posterior.",
  },
  {
    q: "¿Qué tengo que enviar para la auditoría?",
    a: "Basta con explicar qué proceso quieres mejorar, qué herramientas usáis y qué resultado buscas. No envíes contraseñas, datos bancarios ni datos personales de terceros.",
  },
  {
    q: "¿Cómo se calcula el precio de un proyecto?",
    a: "Cada proyecto se presupuesta a medida según su complejidad, su duración y su riesgo. El presupuesto incluye el importe total y un plan de pagos vinculado a hitos.",
  },
  {
    q: "¿Y si a mitad del proyecto quiero añadir algo?",
    a: "Las ampliaciones relevantes se tratan como un nuevo alcance con su propio presupuesto, sin cambiar en silencio las condiciones del proyecto original.",
  },
  {
    q: "¿Qué pasa cuando el proyecto está entregado?",
    a: "Los defectos de la implementación original se corrigen dentro del periodo de garantía. Para el soporte y la evolución continuos existe Modira Care, desde 149 €/mes IVA incluido.",
  },
];

export const EMPLOYEE_RANGES = [
  "Solo yo",
  "2 a 10",
  "11 a 50",
  "51 a 250",
  "Más de 250",
] as const;
