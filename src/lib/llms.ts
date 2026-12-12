/**
 * llms.txt y llms-full.txt (formato https://llmstxt.org): resumen de MODIRA para
 * modelos de lenguaje, generado en el build desde src/data/site.ts para que no
 * se desincronice de la web. Solo datos que la web ya publica.
 */
import { AUTOMATION_SERVICES, CARE_PLANS, CARE_SERVICE, HOME_FAQS, HOSTING_CARE, HOSTING_EXCLUDES, HOSTING_FACTS, HOSTING_INCLUDES, HOSTING_NONE, HOSTING_TIERS, LEGAL_DOCS, SECTORS, SITE, THIRD_PARTY, WARRANTY_FACTS, eur as eurEs } from "../data/site";

const url = (path: string) => `${SITE.url}${path}`;
const eur = (n: number) => `${n} €`;
const hosting = HOSTING_TIERS.map((t) => `${t.name} ${eurEs(t.price)}/mes`).join(", ");
const plans = CARE_PLANS.map((p) => `${p.name} ${eur(p.price)}/mes (hasta ${p.hours} h/mes, alcance ${p.scope.toLowerCase()})`).join(", ");

function head(): string[] {
  return [
    "# MODIRA",
    "",
    `> ${SITE.description}`,
    "",
    "Datos clave:",
    `- Sede: ${SITE.address.locality} (${SITE.address.region}), España. Contacto: ${SITE.email}${SITE.phone ? `, ${SITE.phone}` : ""}`,
    "- Clientes: solo empresas y profesionales (B2B). MODIRA no contrata con consumidores.",
    "- Público: empresas y autónomos, sobre todo pymes de servicios de unas pocas personas a un centenar, con administración o equipo comercial saturados.",
    "- Método: diagnóstico gratuito por escrito (el cliente describe su empresa y los procesos o tareas que quiere automatizar en un formulario, con las herramientas que usa como dato opcional, y recibe por correo, en menos de 24 horas, la solución propuesta, escrita por una persona del equipo y enviada desde info@modira.es: qué automatizar, cómo y una orientación; no hay correo automático de confirmación) → propuesta de una página con precio cerrado → implantación por hitos → mantenimiento Modira Care.",
    "- Principio: reglas automáticas para lo que siempre es igual, IA para lo que hay que entender y una persona para lo que hay que decidir.",
    "- Propiedad: los flujos, el código y la documentación que construimos son del cliente una vez pagado el proyecto. Las cuentas en servicios de terceros (WhatsApp Business, correo, CRM, APIs de IA) también son del cliente: van a su nombre y las paga él; MODIRA no revende consumos.",
    "- Garantía: 90 días naturales desde la puesta en servicio, que se hace después de que el cliente acepte la entrega (10 días hábiles para revisarla).",
    "- MODIRA no publica todavía casos de clientes ni testimonios.",
    "",
  ];
}

const pricing = () => [
  "## Precios (IVA incluido)",
  "",
  `- [Precios](${url("/precios")}): diagnóstico gratuito; implantación con presupuesto cerrado tras el diagnóstico y pagos por hitos; mantenimiento Modira Care ${plans} y Custom a medida, mensual y sin permanencia: la baja se pide en cualquier momento y tiene efecto al final del periodo pagado, sin cobrar otra renovación. Las horas no consumidas no se acumulan. El plan se puede subir o bajar desde el Área de Cliente: entra en el siguiente periodo, sin prorrateo, con un cambio por empresa cada 7 días. Nuevas automatizaciones o cambios de alcance se presupuestan aparte.`,
  `- [Hosting](${url("/precios#hosting")}): ejecución, supervisión y mantenimiento técnico de las automatizaciones en servidores de MODIRA en la Unión Europea; el cliente no accede a la plataforma de automatización. Una sola cuota por empresa, la de la modalidad más alta de sus proyectos en servicio (cada proyecto, según su automatización más exigente): ${hosting}, IVA incluido. Empieza con la puesta en servicio, sin permanencia; incluido en Modira Care. «Sin hosting»: se instala en la infraestructura del cliente, sin cuota. No incluye cuentas ni consumos de terceros.`,
  "",
];

const more = () => [
  "## Más información",
  "",
  `- [Cómo trabajamos](${url("/como-trabajamos")})`,
  `- [Diagnóstico gratuito](${url("/diagnostico")})`,
  `- [Calculadora de ahorro](${url("/recursos/calculadora-de-ahorro")})`,
  `- [Contacto](${url("/contacto")})`,
  "",
  "## Legal",
  "",
  ...LEGAL_DOCS.map((d) => `- [${d.label}](${url(`/legal/${d.slug}`)})`),
  "",
];

export function llmsTxt(): string {
  return [
    ...head(),
    "## Servicios",
    "",
    ...AUTOMATION_SERVICES.map((s) => `- [${s.name}](${url(`/servicios/${s.slug}`)}): ${s.promise}`),
    "",
    "## Mantenimiento",
    "",
    `- [${CARE_SERVICE.name}](${url(`/servicios/${CARE_SERVICE.slug}`)}): ${CARE_SERVICE.promise} No es un servicio de automatización más: es el mantenimiento mensual que acompaña a los proyectos, con horas y hosting incluidos.`,
    "",
    "## Sectores",
    "",
    ...SECTORS.map((s) => `- [${s.name}](${url(`/sectores/${s.slug}`)}): ${s.pain}`),
    "",
    ...pricing(),
    ...more(),
    "## Opcional",
    "",
    `- [Versión completa para modelos de lenguaje](${url("/llms-full.txt")}): servicios, sectores, precios y preguntas frecuentes con todo el texto.`,
    "",
  ].join("\n");
}

export function llmsFullTxt(): string {
  const out = [...head(), "## Servicios", ""];
  const detail = (s: (typeof AUTOMATION_SERVICES)[number]) => {
    out.push(`### ${s.name}`, "", `URL: ${url(`/servicios/${s.slug}`)}`, "", s.lead, "", "Problemas que resuelve:");
    out.push(...s.problems.map((p) => `- ${p}`), "", "Ejemplos:");
    out.push(...s.examples.map((e) => `- ${e.title}: ${e.text}`), "", "Preguntas frecuentes:");
    out.push(...s.faqs.map((f) => `- ${f.q} ${f.a}`), "");
  };
  AUTOMATION_SERVICES.forEach(detail);
  out.push("## Mantenimiento", "", "Modira Care no es un servicio de automatización más: es el mantenimiento mensual que acompaña a los proyectos, con horas y hosting incluidos.", "");
  detail(CARE_SERVICE);
  out.push("## Sectores", "");
  for (const s of SECTORS) {
    out.push(`### ${s.name}`, "", `URL: ${url(`/sectores/${s.slug}`)}`, "", s.lead, "", `Paquete «${s.packageName}»: ${s.packageText}`, "", "Qué automatizamos:");
    out.push(...s.automations.map((a) => `- ${a.title}: ${a.text}`), "", "Preguntas frecuentes:");
    out.push(...s.faqs.map((f) => `- ${f.q} ${f.a}`), "");
  }
  out.push(...pricing(), "### Planes Modira Care", "");
  for (const p of CARE_PLANS) out.push(`- ${p.name}: ${eur(p.price)}/mes, IVA incluido. ${p.pitch} Hasta ${p.hours} h de trabajo al mes. Alcance técnico ${p.scope.toLowerCase()}.`);
  out.push("", "### Hosting", "", "Modalidades (IVA incluido):", ...HOSTING_TIERS.map((t) => `- ${t.name}: ${eurEs(t.price)}/mes. ${t.text}${t.includedIn ? ` Incluido en Modira Care ${t.includedIn}.` : ""}`));
  out.push("", "Qué incluye:", ...HOSTING_INCLUDES.map((f) => `- ${f}`), "", "Qué no incluye:", ...HOSTING_EXCLUDES.map((f) => `- ${f}`));
  out.push("", "Cómo se paga:", ...HOSTING_FACTS.map((f) => `- ${f}`), "", HOSTING_CARE, "", `Sin hosting: ${HOSTING_NONE}`, "", `Herramientas de terceros: ${THIRD_PARTY}`);
  out.push("", "### Entrega y garantía", "", ...WARRANTY_FACTS.map((f) => `- ${f}`));
  out.push("", "## Preguntas frecuentes", "", ...HOME_FAQS.map((f) => `- ${f.q} ${f.a}`), "", ...more());
  return out.join("\n");
}
