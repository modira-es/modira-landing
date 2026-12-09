/**
 * Actualización en vivo de los documentos legales.
 *
 * La página estática lleva el texto vigente en el momento del build. Al abrirla,
 * este módulo pide a Supabase la versión vigente del mismo tipo y, si su huella
 * SHA-256 es distinta, repinta título, metadatos, índice y cuerpo. Así un cambio
 * publicado desde el SQL editor se ve sin volver a desplegar la web.
 *
 * Seguridad: el texto se inserta solo con textContent (nunca innerHTML) y la
 * petición va a *.supabase.co, ya permitido en connect-src de la CSP.
 * Si la petición falla, se queda el texto del build.
 */
import { fetchLegalDoc, fmtDate, parseLegal, type LegalBlock } from "./legalDocs";

const root = document.querySelector<HTMLElement>(".legal[data-legal-type]");
const type = root?.dataset.legalType;

function el<K extends keyof HTMLElementTagNameMap>(tag: K, text?: string, attrs?: Record<string, string>): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  if (attrs) for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v);
  return node;
}

function renderBlock(b: LegalBlock): HTMLElement {
  switch (b.t) {
    case "h2":
      return el("h2", b.text, { id: b.id });
    case "h3":
      return el("h3", b.text, { id: b.id });
    case "meta":
      return el("p", b.text, { class: "doc-meta" });
    case "ul":
    case "ol": {
      const list = el(b.t);
      for (const it of b.items) list.append(el("li", it));
      return list;
    }
    case "label": {
      const p = el("p");
      p.append(el("strong", b.text));
      return p;
    }
    case "dl": {
      const dl = el("dl");
      for (const [k, v] of b.rows) dl.append(el("dt", k), el("dd", v));
      return dl;
    }
    case "table": {
      const wrap = el("div", undefined, {
        class: "table-wrap",
        role: "region",
        tabindex: "0",
        "aria-label": `Tabla: ${b.head.join(", ") || "detalle"}. Desplázala en horizontal si no cabe.`,
      });
      const table = el("table");
      if (b.head.length) {
        const tr = el("tr");
        for (const c of b.head) tr.append(el("th", c, { scope: "col" }));
        const thead = el("thead");
        thead.append(tr);
        table.append(thead);
      }
      const tbody = el("tbody");
      for (const r of b.rows) {
        const tr = el("tr");
        for (const c of r) tr.append(el("td", c));
        tbody.append(tr);
      }
      table.append(tbody);
      wrap.append(table);
      return wrap;
    }
    default:
      return el("p", b.text);
  }
}

async function refresh(rootEl: HTMLElement, docType: string) {
  const doc = await fetchLegalDoc(docType, { cache: "no-store" });
  if (!doc.content_hash || doc.content_hash === rootEl.dataset.legalHash) return;

  const blocks = parseLegal(doc.content, doc.title);

  const body = rootEl.querySelector<HTMLElement>("[data-legal-body]");
  if (body) body.replaceChildren(...blocks.map(renderBlock));

  const tocList = rootEl.querySelector<HTMLElement>("[data-legal-toc]");
  const tocNav = tocList?.closest<HTMLElement>(".legal-toc");
  const headings = blocks.filter((b): b is Extract<LegalBlock, { t: "h2" }> => b.t === "h2");
  if (tocList) {
    tocList.replaceChildren(
      ...headings.map((h) => {
        const li = el("li");
        li.append(el("a", h.text, { href: `#${h.id}` }));
        return li;
      }),
    );
  }
  if (tocNav) tocNav.hidden = headings.length <= 2;

  for (const sel of ["[data-legal-h1]"]) {
    const node = rootEl.querySelector<HTMLElement>(sel);
    if (node) node.textContent = doc.title;
  }
  // Solo si el título cabe en 60 caracteres; si no, se queda el corto del build.
  if (`${doc.title} | MODIRA`.length <= 60) document.title = `${doc.title} | MODIRA`;

  const set = (sel: string, value: string) => {
    const node = rootEl.querySelector<HTMLElement>(sel);
    if (!node) return;
    node.textContent = value;
    const box = node.closest<HTMLElement>("div");
    if (box) box.hidden = !value;
  };
  set("[data-legal-version]", doc.version);
  set("[data-legal-effective]", fmtDate(doc.effective_from));
  set("[data-legal-hash-text]", doc.content_hash);
  rootEl.dataset.legalHash = doc.content_hash;

  // Si se llegó con un ancla (#seccion), vuelve a situarla tras repintar.
  if (location.hash) document.getElementById(decodeURIComponent(location.hash.slice(1)))?.scrollIntoView();
}

if (root && type) {
  refresh(root, type).catch(() => {
    /* Sin red o sin Supabase: se queda la versión del build. */
  });
}
