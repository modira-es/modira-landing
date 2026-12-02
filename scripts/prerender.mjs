/*
 * Prerender de la web pública de Modira.
 *
 * Se ejecuta en `npm run build`, después de:
 *   vite build                                   → dist/public (cliente)
 *   vite build --ssr client/src/entry-server.tsx → dist/prerender
 *
 * Genera:
 *   - dist/public/<ruta>/index.html para cada ruta con prerender: true (site/seo.ts)
 *   - dist/public/404.html
 *   - dist/public/auth/index.html y guia-usuario/index.html (solo cliente, noindex)
 *   - dist/public/sitemap.xml (solo rutas indexables y canónicas)
 *   - dist/public/robots.txt
 *
 * Los documentos legales vigentes se leen de Supabase (anon, solo lectura de
 * legal_documents, como hace el navegador) y se incrustan en sus páginas.
 */
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import dotenv from "dotenv";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
dotenv.config({ path: path.join(root, ".env"), quiet: true });

const outDir = path.join(root, "dist", "public");
const ssrEntry = path.join(root, "dist", "prerender", "entry-server.js");

const { render, ROUTES, NOT_FOUND_META, headTags, SITE } = await import(pathToFileURL(ssrEntry).href);

let template = fs.readFileSync(path.join(outDir, "index.html"), "utf8");

/* Precarga de la fuente de interfaz (subconjunto latino) para evitar el
 * cambio de líneas al sustituir la fuente de reserva (CLS). */
const fontFile = fs
  .readdirSync(path.join(outDir, "assets"))
  .find((f) => /^archivo-latin-wght-normal-.*\.woff2$/.test(f));
if (fontFile) {
  template = template.replace(
    "<!--app-head-->",
    `<link rel="preload" href="/assets/${fontFile}" as="font" type="font/woff2" crossorigin />
    <!--app-head-->`
  );
}
if (!template.includes("<!--app-head-->") || !template.includes('<div id="root"></div>')) {
  throw new Error("[prerender] La plantilla dist/public/index.html no tiene los marcadores esperados.");
}

const LEGAL_BY_PATH = {
  "/politica-privacidad": "privacy_information",
  "/politica-cookies": "cookie_policy",
  "/terminos": "terms_of_use",
  "/condiciones-auditoria-gratuita": "audit_terms",
};

async function fetchLegalDocuments() {
  const url = process.env.VITE_SUPABASE_URL;
  const key = process.env.VITE_SUPABASE_ANON_KEY;
  if (!url || !key) {
    console.warn("[prerender] Sin credenciales públicas de Supabase: los textos legales se cargarán en el navegador.");
    return {};
  }
  const now = new Date().toISOString();
  const params = new URLSearchParams({
    select: "id,document_type,version,title,content,content_hash,effective_from",
    is_current: "eq.true",
    effective_from: `lte.${now}`,
    or: `(effective_until.is.null,effective_until.gt.${now})`,
    document_type: `in.(${Object.values(LEGAL_BY_PATH).join(",")})`,
    order: "effective_from.desc",
  });
  try {
    const res = await fetch(`${url}/rest/v1/legal_documents?${params}`, {
      headers: { apikey: key, Authorization: `Bearer ${key}` },
    });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const rows = await res.json();
    const byType = {};
    for (const row of rows) if (!byType[row.document_type]) byType[row.document_type] = row;
    console.log(`[prerender] Documentos legales vigentes: ${Object.keys(byType).join(", ")}`);
    return byType;
  } catch (err) {
    console.warn(`[prerender] No se pudieron leer los documentos legales (${err.message}). Se cargarán en el navegador.`);
    return {};
  }
}

/* Formato directorio: /servicios → servicios/index.html. Evita choques entre
 * "servicios.html" y la carpeta "servicios/" de sus subpáginas. */
function fileFor(routePath) {
  if (routePath === "/") return path.join(outDir, "index.html");
  return path.join(outDir, routePath.replace(/^\//, ""), "index.html");
}

function write(file, html) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, html);
}

function page(meta, appHtml, data) {
  let html = template.replace("<!--app-head-->", headTags(meta));
  html = html.replace('<div id="root"></div>', `<div id="root">${appHtml}</div>`);
  const dataTag = data
    ? `<script type="application/json" id="modira-legal-data">${JSON.stringify(data).replace(/</g, "\\u003c")}</script>`
    : "";
  return html.replace("<!--app-data-->", dataTag);
}

const legalDocs = await fetchLegalDocuments();
let count = 0;

for (const meta of ROUTES) {
  if (!meta.prerender) {
    // Rutas solo cliente: plantilla con su <head> (noindex) y sin HTML de aplicación.
    write(fileFor(meta.path), page(meta, "", null));
    continue;
  }
  const legalType = LEGAL_BY_PATH[meta.path];
  const data = legalType && legalDocs[legalType] ? { [legalType]: legalDocs[legalType] } : null;
  globalThis.__MODIRA_LEGAL__ = data ?? undefined;
  const appHtml = render(meta.path);
  globalThis.__MODIRA_LEGAL__ = undefined;
  write(fileFor(meta.path), page(meta, appHtml, data));
  count++;
}

write(path.join(outDir, "404.html"), page(NOT_FOUND_META, render("/__no-existe__"), null));

/* ---------------------------------- sitemap --------------------------------- */
const today = new Date().toISOString().slice(0, 10);
const urls = ROUTES.filter((r) => r.indexable)
  .map((r) => {
    const loc = r.path === "/" ? `${SITE.url}/` : `${SITE.url}${r.path}`;
    return [
      "  <url>",
      `    <loc>${loc}</loc>`,
      `    <lastmod>${today}</lastmod>`,
      `    <changefreq>${r.changefreq ?? "monthly"}</changefreq>`,
      `    <priority>${(r.priority ?? 0.5).toFixed(1)}</priority>`,
      "  </url>",
    ].join("\n");
  })
  .join("\n");
write(
  path.join(outDir, "sitemap.xml"),
  `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls}\n</urlset>\n`
);

/* ---------------------------------- robots ---------------------------------- */
write(
  path.join(outDir, "robots.txt"),
  [
    "# robots.txt de www.modira.es",
    "User-agent: *",
    "Allow: /",
    "Disallow: /auth",
    "Disallow: /auditoria-gratuita/gracias",
    "",
    `Sitemap: ${SITE.url}/sitemap.xml`,
    "",
  ].join("\n")
);

console.log(`[prerender] ${count} páginas prerenderizadas, 404.html, sitemap.xml y robots.txt generados.`);
