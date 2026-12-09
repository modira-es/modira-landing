/**
 * Datos estructurados (JSON-LD, schema.org). Un único @graph por página con
 * entidades enlazadas por @id, para que buscadores y motores de IA entiendan
 * quién es MODIRA, qué ofrece y cómo se relacionan sus páginas.
 * Solo datos verificables: sin valoraciones, reseñas ni cifras inventadas.
 */
import { CARE_PLANS, HOSTING_TIERS, SITE } from "../data/site";

export const ORG_ID = `${SITE.url}/#organization`;
export const SITE_ID = `${SITE.url}/#website`;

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

export function webPage(opts: { path: string; title: string; description: string; type?: string }) {
  return {
    "@type": opts.type ?? "WebPage",
    "@id": `${abs(opts.path)}#webpage`,
    url: abs(opts.path),
    name: opts.title,
    description: opts.description,
    inLanguage: "es-ES",
    isPartOf: { "@id": SITE_ID },
    about: { "@id": ORG_ID },
  };
}

export function faqPage(path: string, faqs: Faq[]) {
  return {
    "@type": "FAQPage",
    "@id": `${abs(path)}#faq`,
    mainEntity: faqs.map((f) => ({ "@type": "Question", name: f.q, acceptedAnswer: { "@type": "Answer", text: f.a } })),
  };
}

export function service(opts: { path: string; name: string; description: string; serviceType: string; audience?: string; catalogId?: string }) {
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
    // Solo si la página muestra precios: enlaza al catálogo con las mismas cifras.
    ...(opts.catalogId ? { hasOfferCatalog: { "@id": opts.catalogId } } : {}),
  };
}

/** Catálogo de Modira Care con precios reales (IVA incluido). */
export const CARE_CATALOG_ID = `${SITE.url}/precios#modira-care`;

export function careCatalog() {
  return {
    "@type": "OfferCatalog",
    "@id": CARE_CATALOG_ID,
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

/** Catálogo del hosting con los precios de hosting_tier_catalog_price (IVA incluido). */
export const HOSTING_CATALOG_ID = `${SITE.url}/precios#hosting`;

export function hostingCatalog() {
  return {
    "@type": "OfferCatalog",
    "@id": HOSTING_CATALOG_ID,
    name: "Hosting de automatizaciones",
    itemListElement: HOSTING_TIERS.filter((t) => t.price > 0).map((t) => ({
      "@type": "Offer",
      name: `Hosting ${t.name}`,
      description: `${t.text} Una sola cuota por empresa, desde la puesta en servicio, sin permanencia. Incluido en Modira Care ${t.includedIn}.`,
      seller: { "@id": ORG_ID },
      priceSpecification: {
        "@type": "UnitPriceSpecification",
        price: t.price.toFixed(2),
        priceCurrency: "EUR",
        valueAddedTaxIncluded: true,
        unitText: "MONTH",
        referenceQuantity: { "@type": "QuantitativeValue", value: 1, unitCode: "MON" },
      },
      url: `${SITE.url}/precios#hosting`,
    })),
  };
}

export function graph(...nodes: unknown[]) {
  return JSON.stringify({ "@context": "https://schema.org", "@graph": [organization(), website(), ...nodes] }).replace(/</g, "\\u003c");
}
