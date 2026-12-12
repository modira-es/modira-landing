/**
 * Comprobación local del SEO del build (dist/). Uso: npm run build && npm run check:seo
 * - JSON-LD: parsea, un único @graph, tipos permitidos, cada referencia {"@id"} resuelve
 *   en la página o en la organización/sitio, FAQPage solo con preguntas visibles,
 *   precios de las ofertas presentes en el texto de la página, sin Review/Rating.
 * - Metadatos: título ≤ 60, descripción 140-160 (indexables), títulos y descripciones únicos
 *   entre las páginas indexables, un único h1, canonical www.
 */
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";

const ALLOWED = new Set(["Organization", "ProfessionalService", "WebSite", "WebPage", "CollectionPage", "ContactPage", "Service", "OfferCatalog", "Offer", "FAQPage", "ItemList", "ListItem", "WebApplication", "Question", "Answer", "ImageObject", "PostalAddress", "ContactPoint", "Country", "BusinessAudience", "UnitPriceSpecification", "QuantitativeValue"]);
const BANNED = ["AggregateRating", "Review", "Rating", "Person", "BreadcrumbList"];

const walk = (d) => readdirSync(d).flatMap((f) => (statSync(join(d, f)).isDirectory() ? walk(join(d, f)) : f.endsWith(".html") ? [join(d, f)] : []));
const text = (html) => html.replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>/g, " ").replace(/<[^>]+>/g, " ").replace(/&nbsp;|&#160;/g, " ").replace(/\s+/g, " ");
const decode = (s) => s.replace(/&amp;/g, "&").replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">");

const errors = [];
let pages = 0;
const seen = { title: new Map(), desc: new Map() };
for (const file of walk("dist")) {
  const html = readFileSync(file, "utf8");
  const page = file.split(String.fromCharCode(92)).join("/").replace(/^dist/, "");
  const err = (m) => errors.push(`${page}: ${m}`);
  pages++;
  const noindex = /<meta name="robots" content="noindex/.test(html);
  const title = decode(html.match(/<title>([^<]*)<\/title>/)?.[1] ?? "");
  const desc = decode(html.match(/<meta name="description" content="([^"]*)"/)?.[1] ?? "");
  if (!title.endsWith("| MODIRA") || title.length > 60) err(`título «${title}» (${title.length})`);
  if (!noindex && (desc.length < 140 || desc.length > 160)) err(`descripción de ${desc.length} caracteres`);
  if (!noindex) {
    for (const [k, v] of [["title", title], ["desc", desc]]) {
      if (seen[k].has(v)) err(`${k === "title" ? "título" : "descripción"} repetido con ${seen[k].get(v)}`);
      else seen[k].set(v, page);
    }
  }
  if ((html.match(/<h1\b/g) ?? []).length !== 1) err("no tiene exactamente un h1");
  const canonical = html.match(/<link rel="canonical" href="([^"]*)"/)?.[1];
  if (!noindex && !canonical?.startsWith("https://www.modira.es")) err(`canonical ${canonical}`);
  if (canonical && canonical !== "https://www.modira.es/" && canonical.endsWith("/")) err("canonical con barra final");

  const blocks = [...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)];
  if (noindex && !blocks.length) continue;
  if (blocks.length !== 1) { err(`${blocks.length} bloques JSON-LD`); continue; }
  let data;
  try { data = JSON.parse(blocks[0][1]); } catch (e) { err(`JSON-LD no parsea: ${e.message}`); continue; }
  const graph = data["@graph"] ?? [];
  const ids = new Set();
  const refs = [];
  const visit = (n, top) => {
    if (Array.isArray(n)) return n.forEach((x) => visit(x, false));
    if (!n || typeof n !== "object") return;
    const types = [].concat(n["@type"] ?? []);
    for (const t of types) {
      if (BANNED.includes(t)) err(`tipo prohibido ${t}`);
      else if (!ALLOWED.has(t)) err(`tipo no previsto ${t}`);
    }
    if (n["@id"] && types.length) ids.add(n["@id"]);
    else if (n["@id"] && !types.length && Object.keys(n).length === 1) refs.push(n["@id"]);
    if (types.includes("FAQPage")) {
      const body = text(html);
      for (const q of n.mainEntity ?? []) if (!body.includes(q.name)) err(`FAQ no visible: «${q.name}»`);
    }
    if (types.includes("UnitPriceSpecification")) {
      // schema.org usa punto decimal; la web muestra la coma española (24.90 → 24,90 €).
      const shown = `${n.price} €`;
      const shownEs = `${String(n.price).replace(".", ",")} €`;
      const body = text(html);
      if (!body.includes(shown) && !body.includes(shownEs)) err(`precio ${shown} no aparece en la página`);
    }
    for (const [k, v] of Object.entries(n)) if (k !== "@context") visit(v, false);
  };
  visit(graph, true);
  for (const r of refs) if (!ids.has(r)) err(`referencia @id sin nodo: ${r}`);
  for (const id of ids) if (!id.startsWith("https://www.modira.es/")) err(`@id fuera del dominio: ${id}`);
}
console.log(`${pages} páginas revisadas`);
if (errors.length) {
  console.error(errors.join("\n"));
  process.exit(1);
}
console.log("SEO y JSON-LD correctos");
