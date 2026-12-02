/**
 * Datos estructurados (JSON-LD, schema.org). Un único @graph por página con
 * entidades enlazadas por @id, para que buscadores y motores de IA entiendan
 * quién es MODIRA, qué ofrece y cómo se relacionan sus páginas.
 * Solo datos verificables: sin valoraciones, reseñas ni cifras inventadas.
 */
import { CARE_PLANS, SITE } from "../data/site";

export const ORG_ID = `${SITE.url}/#organization`;
export const SITE_ID = `${SITE.url}/#website`;

export type Crumb = { name: string; path: string };
export type Faq = { q: string; a: string };

export const abs = (path: string) => (path === "/" ? `${SITE.url}/` : `${SITE.url}${path}`);

export function organization() {
  return {
    "@type": ["Organization", "ProfessionalService"],
    "@id": ORG_ID,
    name: SITE.name,
    alternateName: "Modira",
    url: `${SITE.url}/`,
    logo: { "@type": "ImageObject", url: `${SITE.url}/brand/icon-512.png`, width: 512, height: 512 },
    image: `${SITE.url}/og/modira-og.png`,
    description: SITE.description,
    slogan: SITE.claim,
    email: SITE.email,
    founder: { "@type": "Person", name: SITE.legalName },
    address: {
      "@type": "PostalAddress",
      streetAddress: SITE.address.street,
      postalCode: SITE.address.postalCode,
      addressLocality: SITE.address.locality,
      addressRegion: SITE.address.region,
      addressCountry: SITE.address.country,
    },
    areaServed: { "@type": "Country", name: "España" },
    knowsLanguage: "es",
    knowsAbout: [
      "Automatización de procesos empresariales",
      "Automatización administrativa",
      "Automatización comercial",
      "Integración de herramientas empresariales",
      "Agentes de inteligencia artificial",
      "Mantenimiento de automatizaciones",
      "n8n",
      "Make",
      "Zapier",
    ],
    sameAs: [SITE.social.linkedin, SITE.social.instagram],
    contactPoint: {
      "@type": "ContactPoint",
      contactType: "sales",
      email: SITE.email,
      availableLanguage: "es",
      areaServed: "ES",
    },
  };
}

export function website() {
  return {
    "@type": "WebSite",
    "@id": SITE_ID,
    url: `${SITE.url}/`,
    name: SITE.name,
    inLanguage: "es-ES",
    publisher: { "@id": ORG_ID },
  };
}

export function webPage(opts: { path: string; title: string; description: string; type?: string; crumbs?: Crumb[] }) {
  return {
    "@type": opts.type ?? "WebPage",
    "@id": `${abs(opts.path)}#webpage`,
    url: abs(opts.path),
    name: opts.title,
    description: opts.description,
    inLanguage: "es-ES",
    isPartOf: { "@id": SITE_ID },
    about: { "@id": ORG_ID },
    ...(opts.crumbs ? { breadcrumb: { "@id": `${abs(opts.path)}#breadcrumb` } } : {}),
  };
}

export function breadcrumb(path: string, crumbs: Crumb[]) {
  return {
    "@type": "BreadcrumbList",
    "@id": `${abs(path)}#breadcrumb`,
    itemListElement: crumbs.map((c, i) => ({ "@type": "ListItem", position: i + 1, name: c.name, item: abs(c.path) })),
  };
}

export function faqPage(path: string, faqs: Faq[]) {
  return {
    "@type": "FAQPage",
    "@id": `${abs(path)}#faq`,
    mainEntity: faqs.map((f) => ({ "@type": "Question", name: f.q, acceptedAnswer: { "@type": "Answer", text: f.a } })),
  };
}

export function service(opts: { path: string; name: string; description: string; serviceType: string; audience?: string }) {
  return {
    "@type": "Service",
    "@id": `${abs(opts.path)}#service`,
    name: opts.name,
    serviceType: opts.serviceType,
    description: opts.description,
    url: abs(opts.path),
    provider: { "@id": ORG_ID },
    areaServed: { "@type": "Country", name: "España" },
    audience: { "@type": "BusinessAudience", audienceType: opts.audience ?? "Pymes" },
  };
}

/** Catálogo de Modira Care con precios reales (IVA incluido). */
export function careCatalog() {
  return {
    "@type": "OfferCatalog",
    "@id": `${SITE.url}/precios#modira-care`,
    name: "Modira Care · planes de mantenimiento",
    itemListElement: CARE_PLANS.map((p) => ({
      "@type": "Offer",
      name: `Modira Care ${p.name}`,
      description: `${p.pitch} Hasta ${p.hours} h de trabajo al mes. Alcance técnico ${p.scope.toLowerCase()}.`,
      seller: { "@id": ORG_ID },
      priceSpecification: {
        "@type": "UnitPriceSpecification",
        price: p.price,
        priceCurrency: "EUR",
        valueAddedTaxIncluded: true,
        unitText: "MONTH",
        referenceQuantity: { "@type": "QuantitativeValue", value: 1, unitCode: "MON" },
      },
      url: `${SITE.url}/precios`,
    })),
  };
}

export function graph(...nodes: unknown[]) {
  return JSON.stringify({ "@context": "https://schema.org", "@graph": [organization(), website(), ...nodes] }).replace(/</g, "\\u003c");
}
