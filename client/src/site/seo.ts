import { CARE_FAQS, CARE_PLANS, HOME_FAQS, SITE } from "./content";
import { AUTOMATION, PLATFORM_FAQS, SOFTWARE } from "./pagesContent";

export interface RouteMeta {
  path: string;
  title: string;
  description: string;
  /** false → noindex y fuera del sitemap */
  indexable: boolean;
  /** Prerenderizar a HTML estático en el build */
  prerender: boolean;
  breadcrumb?: { name: string; path: string }[];
  changefreq?: "weekly" | "monthly" | "yearly";
  priority?: number;
  schema?: () => Record<string, unknown>[];
}

const ORG_ID = `${SITE.url}/#organization`;
const SITE_ID = `${SITE.url}/#website`;
export const OG_IMAGE = `${SITE.url}/og/modira-og.png`;

function abs(path: string) {
  return path === "/" ? `${SITE.url}/` : `${SITE.url}${path}`;
}

function organization() {
  return {
    "@type": "ProfessionalService",
    "@id": ORG_ID,
    name: SITE.name,
    url: `${SITE.url}/`,
    logo: `${SITE.url}/brand/modira-symbol-512.png`,
    image: OG_IMAGE,
    email: SITE.email,
    description:
      "Modira diseña, implementa y mantiene automatizaciones de procesos con IA, software a medida, webs orientadas a captar clientes y plataformas de gestión para empresas.",
    founder: { "@type": "Person", name: SITE.legalName },
    address: {
      "@type": "PostalAddress",
      addressLocality: "Villaviciosa de Odón",
      addressRegion: "Madrid",
      addressCountry: "ES",
    },
    areaServed: { "@type": "Country", name: "España" },
    knowsLanguage: "es",
    sameAs: [SITE.instagram, SITE.linkedin],
    knowsAbout: [
      "Automatización de procesos",
      "Inteligencia artificial aplicada",
      "Make",
      "Zapier",
      "n8n",
      "Integraciones de CRM",
      "Diseño web",
      "Desarrollo de software a medida",
      "Plataformas de gestión de clientes, proyectos y facturación",
      "Mantenimiento de automatizaciones",
    ],
  };
}

function website() {
  return {
    "@type": "WebSite",
    "@id": SITE_ID,
    url: `${SITE.url}/`,
    name: SITE.name,
    inLanguage: "es-ES",
    publisher: { "@id": ORG_ID },
  };
}

function faqPage(faqs: { q: string; a: string }[], path: string) {
  return {
    "@type": "FAQPage",
    "@id": `${abs(path)}#faq`,
    mainEntity: faqs.map((f) => ({
      "@type": "Question",
      name: f.q,
      acceptedAnswer: { "@type": "Answer", text: f.a },
    })),
  };
}

function serviceNode(s: { path: string; name: string; description: string }) {
  return {
    "@type": "Service",
    "@id": `${abs(s.path)}#service`,
    name: s.name,
    serviceType: s.name,
    description: s.description,
    url: abs(s.path),
    provider: { "@id": ORG_ID },
    areaServed: { "@type": "Country", name: "España" },
  };
}

function careNode() {
  return {
    "@type": "Service",
    "@id": `${abs("/mantenimiento")}#service`,
    name: "Modira Care · Mantenimiento y soporte de automatizaciones",
    serviceType: "Mantenimiento de automatizaciones y ecosistemas digitales",
    provider: { "@id": ORG_ID },
    areaServed: { "@type": "Country", name: "España" },
    hasOfferCatalog: {
      "@type": "OfferCatalog",
      name: "Planes Modira Care",
      itemListElement: CARE_PLANS.map((p) => ({
        "@type": "Offer",
        name: `Modira Care ${p.name}`,
        description: `${p.tagline} Hasta ${p.hours} h de trabajo al mes. Alcance técnico ${p.scope.toLowerCase()}.`,
        priceCurrency: "EUR",
        price: p.price,
        priceSpecification: {
          "@type": "UnitPriceSpecification",
          price: p.price,
          priceCurrency: "EUR",
          valueAddedTaxIncluded: true,
          unitText: "MONTH",
          billingDuration: "P1M",
        },
        url: abs("/mantenimiento"),
      })),
    },
  };
}

function breadcrumbNode(items: { name: string; path: string }[], path: string) {
  return {
    "@type": "BreadcrumbList",
    "@id": `${abs(path)}#breadcrumb`,
    itemListElement: items.map((it, i) => ({
      "@type": "ListItem",
      position: i + 1,
      name: it.name,
      item: abs(it.path),
    })),
  };
}

const HOME_CRUMB = { name: "Inicio", path: "/" };
const SERVICES_CRUMB = { name: "Servicios", path: "/servicios" };

export const ROUTES: RouteMeta[] = [
  {
    path: "/",
    title: "Automatización de procesos con IA y software | Modira",
    description:
      "Automatizamos procesos con IA, creamos software y webs a medida y lo dejamos funcionando con tus clientes, proyectos y facturas. Auditoría gratuita.",
    indexable: true,
    prerender: true,
    changefreq: "weekly",
    priority: 1,
    schema: () => [faqPage(HOME_FAQS, "/")],
  },
  {
    path: "/servicios",
    title: "Servicios: automatización, software y mantenimiento | Modira",
    description:
      "Automatización de procesos con IA, software y diseño web a medida, plataforma de gestión y mantenimiento Modira Care desde 149 €/mes para pymes.",
    indexable: true,
    prerender: true,
    priority: 0.9,
    breadcrumb: [HOME_CRUMB, SERVICES_CRUMB],
    schema: () => [
      {
        "@type": "ItemList",
        "@id": `${abs("/servicios")}#list`,
        itemListElement: ["/automatizacion", "/software", "/plataforma", "/mantenimiento"].map(
          (p, i) => ({ "@type": "ListItem", position: i + 1, url: abs(p) })
        ),
      },
    ],
  },
  {
    path: "/automatizacion",
    title: "Automatización de procesos con IA para pymes | Modira",
    description:
      "Automatizamos procesos con Make, n8n, Zapier e IA aplicada: CRM, email, formularios y facturación conectados. Auditoría inicial gratuita y sin compromiso.",
    indexable: true,
    prerender: true,
    priority: 0.9,
    breadcrumb: [HOME_CRUMB, SERVICES_CRUMB, { name: "Automatización", path: "/automatizacion" }],
    schema: () => [
      serviceNode({ path: "/automatizacion", name: "Automatización", description: "Flujos que conectan formularios, CRM, email, facturación y bases de datos con Make, n8n o Zapier, e IA aplicada para clasificar, extraer datos y redactar." }),
      faqPage(AUTOMATION.faqs, "/automatizacion"),
    ],
  },
  {
    path: "/software",
    title: "Desarrollo de software a medida y diseño web | Modira",
    description:
      "Webs que captan clientes y software a medida para pymes: áreas privadas, aplicaciones internas, integraciones, pagos con Stripe y formularios conectados al CRM.",
    indexable: true,
    prerender: true,
    priority: 0.9,
    breadcrumb: [HOME_CRUMB, SERVICES_CRUMB, { name: "Software", path: "/software" }],
    schema: () => [
      serviceNode({ path: "/software", name: "Software", description: "Diseño y desarrollo de webs orientadas a captar clientes y de software a medida conectado a CRM, email, facturación y servicios externos." }),
      faqPage(SOFTWARE.faqs, "/software"),
    ],
  },
  {
    path: "/plataforma",
    title: "Plataforma de gestión de clientes y facturación | Modira",
    description:
      "Clientes, proyectos, presupuestos y facturación conectados en una plataforma a medida, con las automatizaciones trabajando dentro. Auditoría gratuita.",
    indexable: true,
    prerender: true,
    priority: 0.8,
    breadcrumb: [HOME_CRUMB, SERVICES_CRUMB, { name: "Plataforma", path: "/plataforma" }],
    schema: () => [
      serviceNode({ path: "/plataforma", name: "Plataforma", description: "Plataforma de gestión a medida que reúne clientes, proyectos, presupuestos y facturación, conectada con automatizaciones." }),
      faqPage(PLATFORM_FAQS, "/plataforma"),
    ],
  },
  {
    path: "/mantenimiento",
    title: "Mantenimiento de automatizaciones y software | Modira Care",
    description:
      "Modira Care: soporte, corrección de errores y evolución de tus automatizaciones, webs y software. Planes desde 149 €/mes IVA incluido.",
    indexable: true,
    prerender: true,
    priority: 0.9,
    breadcrumb: [HOME_CRUMB, SERVICES_CRUMB, { name: "Mantenimiento", path: "/mantenimiento" }],
    schema: () => [careNode(), faqPage(CARE_FAQS, "/mantenimiento")],
  },
  {
    path: "/como-trabajamos",
    title: "Cómo trabajamos: método para automatizar tu pyme | Modira",
    description:
      "Auditoría gratuita, presupuesto cerrado, desarrollo por hitos, pruebas, entrega con garantía y mantenimiento. Así trabajamos con tu empresa.",
    indexable: true,
    prerender: true,
    priority: 0.7,
    breadcrumb: [HOME_CRUMB, { name: "Cómo trabajamos", path: "/como-trabajamos" }],
  },
  {
    path: "/quienes-somos",
    title: "Quiénes somos: automatización, IA y web | Modira",
    description:
      "Modira diseña, implementa y mantiene automatizaciones, IA aplicada, software y webs para empresas, desde Villaviciosa de Odón (Madrid).",
    indexable: true,
    prerender: true,
    priority: 0.6,
    breadcrumb: [HOME_CRUMB, { name: "Quiénes somos", path: "/quienes-somos" }],
    schema: () => [
      {
        "@type": "AboutPage",
        "@id": `${abs("/quienes-somos")}#about`,
        url: abs("/quienes-somos"),
        about: { "@id": ORG_ID },
      },
    ],
  },
  {
    path: "/auditoria-gratuita",
    title: "Auditoría gratuita de procesos para pymes | Modira",
    description:
      "Cuéntanos qué proceso te quita tiempo. Lo analizamos sin coste y te explicamos qué tiene sentido automatizar. Sin compromiso de contratación.",
    indexable: true,
    prerender: true,
    priority: 0.9,
    breadcrumb: [HOME_CRUMB, { name: "Auditoría gratuita", path: "/auditoria-gratuita" }],
  },
  {
    path: "/auditoria-gratuita/gracias",
    title: "Solicitud recibida | Modira",
    description: "Hemos recibido tu solicitud de auditoría gratuita.",
    indexable: false,
    prerender: true,
  },
  {
    path: "/contacto",
    title: "Contacto: solicita presupuesto de automatización | Modira",
    description:
      "Escríbenos a info@modira.es o solicita la auditoría gratuita. Cuéntanos qué proceso quieres automatizar o qué web necesitas.",
    indexable: true,
    prerender: true,
    priority: 0.6,
    breadcrumb: [HOME_CRUMB, { name: "Contacto", path: "/contacto" }],
    schema: () => [
      {
        "@type": "ContactPage",
        "@id": `${abs("/contacto")}#contact`,
        url: abs("/contacto"),
        about: { "@id": ORG_ID },
      },
    ],
  },
  {
    path: "/condiciones-auditoria-gratuita",
    title: "Condiciones de la auditoría gratuita | Modira",
    description:
      "Condiciones que regulan la solicitud y realización de la auditoría gratuita de Modira: qué incluye, qué no promete y cómo se tratan tus datos.",
    indexable: true,
    prerender: true,
    changefreq: "yearly",
    priority: 0.3,
    breadcrumb: [
      HOME_CRUMB,
      { name: "Condiciones de la auditoría gratuita", path: "/condiciones-auditoria-gratuita" },
    ],
  },
  {
    path: "/politica-privacidad",
    title: "Política de privacidad | Modira",
    description: "Cómo trata Modira los datos personales, con qué finalidad y cómo ejercer tus derechos.",
    indexable: true,
    prerender: true,
    changefreq: "yearly",
    priority: 0.2,
  },
  {
    path: "/politica-cookies",
    title: "Política de cookies | Modira",
    description: "Qué cookies utiliza la web de Modira, para qué y cómo configurar o retirar tu consentimiento.",
    indexable: true,
    prerender: true,
    changefreq: "yearly",
    priority: 0.2,
  },
  {
    path: "/terminos",
    title: "Términos y condiciones | Modira",
    description: "Términos y condiciones de uso de Modira y de la contratación de sus servicios.",
    indexable: true,
    prerender: true,
    changefreq: "yearly",
    priority: 0.2,
  },
  {
    path: "/aviso-legal",
    title: "Aviso legal | Modira",
    description: "Identificación del titular de modira.es y condiciones generales de uso del sitio web.",
    indexable: true,
    prerender: true,
    changefreq: "yearly",
    priority: 0.2,
  },
  {
    path: "/auth",
    title: "Acceso clientes | Modira",
    description: "Acceso al área privada de clientes de Modira.",
    indexable: false,
    prerender: false,
  },
  {
    path: "/guia-usuario",
    title: "Guía del área de clientes | Modira",
    description: "Cómo usar el área privada de clientes de Modira.",
    indexable: false,
    prerender: false,
  },
];

export const NOT_FOUND_META: RouteMeta = {
  path: "/404",
  title: "Página no encontrada | Modira",
  description: "La página que buscas no existe o ha cambiado de dirección.",
  indexable: false,
  prerender: true,
};

export function metaFor(path: string): RouteMeta {
  const clean = path.length > 1 ? path.replace(/\/+$/, "") : path;
  return ROUTES.find((r) => r.path === clean) ?? NOT_FOUND_META;
}

export function jsonLdFor(meta: RouteMeta) {
  const graph: Record<string, unknown>[] = [organization(), website()];
  if (meta.indexable) {
    graph.push({
      "@type": "WebPage",
      "@id": `${abs(meta.path)}#webpage`,
      url: abs(meta.path),
      name: meta.title,
      description: meta.description,
      inLanguage: "es-ES",
      isPartOf: { "@id": SITE_ID },
      about: { "@id": ORG_ID },
    });
  }
  if (meta.breadcrumb) graph.push(breadcrumbNode(meta.breadcrumb, meta.path));
  if (meta.schema) graph.push(...meta.schema());
  return { "@context": "https://schema.org", "@graph": graph };
}

function esc(value: string) {
  return value
    .replace(/&/g, "&amp;")
    .replace(/"/g, "&quot;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;");
}

/** Etiquetas <head> específicas de la ruta (usado en el prerender). */
export function headTags(meta: RouteMeta): string {
  const url = abs(meta.path);
  const robots = meta.indexable
    ? "index, follow, max-image-preview:large"
    : "noindex, follow";
  const json = JSON.stringify(jsonLdFor(meta)).replace(/</g, "\\u003c");
  return [
    `<title>${esc(meta.title)}</title>`,
    `<meta name="description" content="${esc(meta.description)}" />`,
    `<meta name="robots" content="${robots}" />`,
    meta.indexable ? `<link rel="canonical" href="${url}" />` : "",
    `<meta property="og:type" content="website" />`,
    `<meta property="og:site_name" content="Modira" />`,
    `<meta property="og:locale" content="es_ES" />`,
    `<meta property="og:url" content="${url}" />`,
    `<meta property="og:title" content="${esc(meta.title)}" />`,
    `<meta property="og:description" content="${esc(meta.description)}" />`,
    `<meta property="og:image" content="${OG_IMAGE}" />`,
    `<meta property="og:image:width" content="1200" />`,
    `<meta property="og:image:height" content="630" />`,
    `<meta property="og:image:alt" content="Modira: automatización de procesos con IA, software y mantenimiento para empresas" />`,
    `<meta name="twitter:card" content="summary_large_image" />`,
    `<meta name="twitter:title" content="${esc(meta.title)}" />`,
    `<meta name="twitter:description" content="${esc(meta.description)}" />`,
    `<meta name="twitter:image" content="${OG_IMAGE}" />`,
    `<script type="application/ld+json" id="ld-json">${json}</script>`,
  ]
    .filter(Boolean)
    .join("\n    ");
}

/** Actualiza el <head> en navegación cliente (SPA). */
export function applyHead(meta: RouteMeta) {
  if (typeof document === "undefined") return;
  document.title = meta.title;

  const set = (selector: string, attr: string, value: string, create: () => HTMLElement) => {
    let el = document.head.querySelector(selector) as HTMLElement | null;
    if (!el) {
      el = create();
      document.head.appendChild(el);
    }
    el.setAttribute(attr, value);
  };
  const metaTag = (key: "name" | "property", name: string) => () => {
    const m = document.createElement("meta");
    m.setAttribute(key, name);
    return m;
  };

  const url = abs(meta.path);
  set('meta[name="description"]', "content", meta.description, metaTag("name", "description"));
  set(
    'meta[name="robots"]',
    "content",
    meta.indexable ? "index, follow, max-image-preview:large" : "noindex, follow",
    metaTag("name", "robots")
  );
  set('meta[property="og:url"]', "content", url, metaTag("property", "og:url"));
  set('meta[property="og:title"]', "content", meta.title, metaTag("property", "og:title"));
  set(
    'meta[property="og:description"]',
    "content",
    meta.description,
    metaTag("property", "og:description")
  );
  set('meta[name="twitter:title"]', "content", meta.title, metaTag("name", "twitter:title"));
  set(
    'meta[name="twitter:description"]',
    "content",
    meta.description,
    metaTag("name", "twitter:description")
  );

  const canonical = document.head.querySelector('link[rel="canonical"]');
  if (meta.indexable) {
    if (canonical) canonical.setAttribute("href", url);
    else {
      const l = document.createElement("link");
      l.rel = "canonical";
      l.href = url;
      document.head.appendChild(l);
    }
  } else canonical?.remove();

  let ld = document.getElementById("ld-json");
  if (!ld) {
    ld = document.createElement("script");
    ld.id = "ld-json";
    ld.setAttribute("type", "application/ld+json");
    document.head.appendChild(ld);
  }
  ld.textContent = JSON.stringify(jsonLdFor(meta));
}
