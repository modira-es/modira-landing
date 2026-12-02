/*
 * Contenido de las páginas Automatización, Software y Plataforma.
 *
 * Fuentes (no añadir afirmaciones sin fuente):
 *  - content.ts (SERVICES), redactado el 30/11/2026 a partir de las fuentes
 *    comerciales y confirmado por el titular.
 *  - Alcance técnico de Modira Care Business (Mantenimientos.txt): aplicaciones
 *    web, áreas privadas, backend, bases de datos, APIs propias, Stripe, IA,
 *    sistemas de facturación.
 *  - El área de cliente de Modira (modira-client): proyectos, presupuestos con
 *    firma en línea, facturación y pagos, documentos, soporte y mantenimiento.
 *  - Encargo del titular (01/12/2026): desarrollo de software, CRM, gestión de
 *    clientes, proyectos, presupuestos y facturación, integración de procesos.
 * Sin cifras de resultados, clientes ni casos: no existen todavía.
 */
import { SERVICES } from "./content";
import type { PieceId } from "./components/SteelSymbol";

const auto = SERVICES.find((s) => s.slug === "automatizacion-de-procesos")!;
const ia = SERVICES.find((s) => s.slug === "automatizacion-con-ia")!;
const web = SERVICES.find((s) => s.slug === "diseno-web")!;

export const AUTOMATION = {
  pieces: ["bar", "curve"] as PieceId[],
  pieceCaption: "Barra y curva · lo disperso se canaliza",
  intro: auto.intro,
  problems: [...auto.problems, ...ia.problems.slice(0, 2)],
  examples: [...auto.examples, ...ia.examples],
  deliverables: auto.deliverables,
  iaIntro: ia.intro,
  iaDeliverables: ia.deliverables,
  tools: ["Make", "n8n", "Zapier", "CRM", "Email", "Webhooks", "APIs", "Bases de datos", "IA"],
  notIncluded: [...auto.notIncluded, ...ia.notIncluded],
  faqs: [...auto.faqs, ...ia.faqs],
};

export const SOFTWARE = {
  pieces: ["plate1", "plate2", "plate3", "plate4"] as PieceId[],
  pieceCaption: "Las cuatro láminas · lo que se construye encima",
  problems: [
    ...web.problems,
    "Trabajáis con hojas de cálculo que ya no dan más de sí para lo que hacéis.",
  ],
  webIntro: web.intro,
  webDeliverables: web.deliverables,
  customIntro:
    "Cuando una herramienta estándar no encaja con cómo trabajáis, construimos la pieza que falta y la conectamos con el resto. Se presupuesta cerrada, con pagos ligados a hitos.",
  customItems: [
    {
      title: "Áreas privadas para tus clientes",
      text: "Un acceso donde tus clientes consultan proyectos, documentos, presupuestos o facturas sin pedírtelos por email.",
    },
    {
      title: "Aplicaciones web internas",
      text: "Herramientas a la medida de un proceso concreto de tu equipo, con su base de datos y sus permisos.",
    },
    {
      title: "Integraciones y APIs",
      text: "Conectamos tu software con CRM, email, facturación y servicios externos para que el dato se escriba una sola vez.",
    },
    {
      title: "Pagos y facturación",
      text: "Cobros en línea con Stripe y facturación conectada al resto del sistema, cuando el proyecto lo necesita.",
    },
  ],
  examples: web.examples,
  tools: ["React", "TypeScript", "Supabase", "PostgreSQL", "Stripe", "APIs", "SEO técnico", "Analítica con consentimiento"],
  notIncluded: web.notIncluded,
  faqs: [
    ...web.faqs,
    {
      q: "¿Desarrolláis aplicaciones a medida además de webs?",
      a: "Sí, cuando el proceso lo necesita: áreas privadas para clientes, aplicaciones internas e integraciones. Cada desarrollo se presupuesta a medida tras la auditoría, con un plan de pagos vinculado a hitos.",
    },
  ],
};

export const PLATFORM_PIECES: { id: PieceId; title: string; text: string }[] = [
  {
    id: "bar",
    title: "Procesos dispersos",
    text: "El punto de partida: formularios, emails, hojas de cálculo y tareas que hoy dependen de que alguien se acuerde.",
  },
  {
    id: "curve",
    title: "Automatización con IA",
    text: "Los flujos que recogen esa actividad, la ordenan y la llevan a su sitio, con IA donde aporta y revisión humana donde hace falta.",
  },
  {
    id: "plate1",
    title: "Clientes",
    text: "Una sola ficha por cliente, con sus datos y su historial, en lugar de una copia distinta en cada herramienta.",
  },
  {
    id: "plate2",
    title: "Proyectos",
    text: "Cada proyecto con su estado, sus fases y sus entregables, visible para tu equipo y, si quieres, para tu cliente.",
  },
  {
    id: "plate3",
    title: "Presupuestos",
    text: "Alcance, importe e hitos en un documento que el cliente revisa y acepta, sin versiones perdidas en el correo.",
  },
  {
    id: "plate4",
    title: "Facturación",
    text: "Facturas y cobros ligados a los hitos del proyecto, para no tener que perseguir a nadie.",
  },
  {
    id: "base",
    title: "Balance y control",
    text: "La base sobre la que se apoya todo: saber qué está pasando, qué está pendiente y qué se ha cobrado.",
  },
];

/* Secciones reales del área de cliente de Modira (modira-client). */
export const CLIENT_AREA = [
  { title: "Proyectos", text: "El estado de cada proyecto y lo que viene después." },
  { title: "Presupuestos", text: "Consulta del documento en PDF y aceptación con firma en línea." },
  { title: "Facturación", text: "Facturas emitidas, su estado y el pago con tarjeta." },
  { title: "Documentos", text: "La documentación de cada proyecto, en un solo sitio." },
  { title: "Soporte", text: "Solicitudes de soporte con su seguimiento." },
  { title: "Mantenimiento", text: "El plan de Modira Care contratado y lo que cubre." },
];

export const PLATFORM_FAQS = [
  {
    q: "¿Tengo que cambiar todas mis herramientas?",
    a: "No necesariamente. En la auditoría revisamos qué usáis hoy y qué conviene conectar en lugar de sustituir. Muchas veces la mejor plataforma es la que ya tenéis, bien conectada.",
  },
  {
    q: "¿Es un software estándar con licencias?",
    a: "No. Se diseña a partir de vuestros procesos y se presupuesta cerrado, con pagos vinculados a hitos. Las licencias de herramientas de terceros que se usen, si las hay, se detallan en el presupuesto.",
  },
  {
    q: "¿Quién la mantiene cuando ya funciona?",
    a: "Puedes contratar Modira Care. El plan depende de la complejidad técnica de lo que hay que mantener y del nivel de servicio que necesites.",
  },
];
