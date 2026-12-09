/**
 * Genera vercel.json (redirecciones 301 desde la web anterior, cabeceras de
 * seguridad y CSP). La CSP incluye el hash SHA-256 del único script en línea
 * (src/lib/boot.ts). Ejecuta: node scripts/write-vercel.mjs
 */
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";

const src = readFileSync(new URL("../src/lib/boot.ts", import.meta.url), "utf8");
// El script no contiene comillas dobles ni escapes: basta con capturar el literal.
const m = src.match(/export const BOOT_SCRIPT =\s*"([^"]*)";/);
if (!m) throw new Error("No se encuentra BOOT_SCRIPT");
const boot = m[1];
const hash = createHash("sha256").update(boot, "utf8").digest("base64");

const PORTAL = process.env.PUBLIC_CLIENT_PORTAL_URL || "https://app.modira.es";

const r = (source, destination, permanent = true) => ({ source, destination, permanent });
const redirects = [
  // Web anterior → nueva arquitectura
  r("/automatizacion", "/servicios/automatizacion-administrativa"),
  r("/software", "/servicios/desarrollo-a-medida"),
  r("/plataforma", "/servicios/desarrollo-a-medida"),
  r("/mantenimiento", "/servicios/modira-care"),
  r("/quienes-somos", "/como-trabajamos"),
  // Ya no hay página «Sobre MODIRA» (2026-12): su contenido útil está en Cómo trabajamos.
  r("/sobre-modira", "/como-trabajamos"),
  r("/sobre-modira/", "/como-trabajamos"),
  r("/auditoria-gratuita", "/diagnostico"),
  r("/auditoria-gratuita/gracias", "/diagnostico/gracias"),
  r("/politica-privacidad", "/legal/privacidad"),
  r("/politica-cookies", "/legal/cookies"),
  r("/terminos", "/legal/terminos"),
  r("/condiciones-auditoria-gratuita", "/legal/condiciones-auditoria"),
  r("/aviso-legal", "/legal/aviso-legal"),
  r("/guia-usuario", "/como-trabajamos"),
  r("/servicios/automatizacion-de-procesos", "/servicios/automatizacion-administrativa"),
  r("/servicios/automatizacion-con-ia", "/servicios/agentes-de-ia"),
  r("/servicios/inteligencia-artificial", "/servicios/agentes-de-ia"),
  r("/servicios/diseno-web", "/servicios/desarrollo-a-medida"),
  r("/servicios/desarrollo-web", "/servicios/desarrollo-a-medida"),
  r("/servicios/mantenimiento-y-soporte", "/servicios/modira-care"),
  r("/index", "/"),
  r("/legal", "/legal/aviso-legal", false),
  r("/recursos", "/recursos/calculadora-de-ahorro", false),
  // El acceso de clientes vive en el portal (modira-client). Temporal hasta confirmar dominio.
  r("/auth", PORTAL, false),
  r("/auth/:path*", PORTAL, false),
  r("/area-cliente", PORTAL, false),
  r("/area-cliente/:path*", PORTAL, false),
];

const csp = [
  "default-src 'self'",
  `script-src 'self' 'sha256-${hash}' https://www.googletagmanager.com`,
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: https://*.google-analytics.com https://*.googletagmanager.com",
  "font-src 'self'",
  "connect-src 'self' https://*.supabase.co https://*.google-analytics.com https://*.analytics.google.com https://*.googletagmanager.com",
  "frame-src 'none'",
  "object-src 'none'",
  "base-uri 'self'",
  "form-action 'self'",
  "frame-ancestors 'none'",
  "manifest-src 'self'",
  "upgrade-insecure-requests",
].join("; ");

const config = {
  $schema: "https://openapi.vercel.sh/vercel.json",
  framework: "astro",
  buildCommand: "npm run build",
  outputDirectory: "dist",
  cleanUrls: true,
  trailingSlash: false,
  redirects,
  headers: [
    {
      source: "/(.*)",
      headers: [
        { key: "Strict-Transport-Security", value: "max-age=63072000; includeSubDomains; preload" },
        { key: "X-Content-Type-Options", value: "nosniff" },
        { key: "X-Frame-Options", value: "DENY" },
        { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
        { key: "Permissions-Policy", value: "camera=(), microphone=(), geolocation=(), payment=(), usb=(), interest-cohort=()" },
        { key: "Cross-Origin-Opener-Policy", value: "same-origin" },
        { key: "Content-Security-Policy", value: csp },
      ],
    },
    { source: "/_astro/(.*)", headers: [{ key: "Cache-Control", value: "public, max-age=31536000, immutable" }] },
    { source: "/fonts/(.*)", headers: [{ key: "Cache-Control", value: "public, max-age=31536000, immutable" }] },
    { source: "/diagnostico/gracias", headers: [{ key: "X-Robots-Tag", value: "noindex" }] },
  ],
};

writeFileSync(new URL("../vercel.json", import.meta.url), JSON.stringify(config, null, 2) + "\n");
console.log(`vercel.json escrito · boot sha256-${hash}`);
