/**
 * Documentos legales vigentes desde Supabase (tabla legal_documents).
 *
 * Fuente única: la base de datos. Se leen dos veces con la clave pública
 * (RLS deja a anon leer solo las versiones vigentes):
 *  1. En el build, para que la página estática tenga el texto (SEO y sin JS).
 *  2. En el navegador al abrir la página (src/lib/legalLive.ts): si la huella
 *     SHA-256 vigente es distinta de la del build, se pinta la nueva versión.
 *     Así, publicar una versión desde el SQL editor actualiza la web al momento.
 *
 * Son exactamente las versiones que las RPC de aceptación (registro,
 * diagnóstico, presupuestos y mantenimiento) enlazan por hash en
 * legal_acceptances: lo que se publica es lo que se acepta.
 *
 * El texto NO se modifica: solo se decide cómo se presenta cada línea.
 * Formato recomendado (versiones 2.x): "## " sección, "### " subsección,
 * "- " elemento de lista y "| a | b |" filas de tabla (la primera es la
 * cabecera). Los textos antiguos sin ese formato usan las heurísticas.
 */
import { SUPABASE_ANON_KEY, SUPABASE_URL } from "./config";

export type LegalDoc = {
  document_type: string;
  version: string;
  title: string;
  content: string;
  content_hash: string;
  effective_from: string;
};

export type LegalBlock =
  | { t: "h2"; text: string; id: string }
  | { t: "h3"; text: string; id: string }
  | { t: "p"; text: string }
  | { t: "meta"; text: string }
  | { t: "ul"; items: string[] }
  | { t: "ol"; items: string[] }
  | { t: "label"; text: string }
  | { t: "dl"; rows: [string, string][] }
  | { t: "table"; head: string[]; rows: string[][] };

const SELECT = "document_type,version,title,content,content_hash,effective_from";

export function legalDocUrl(type: string): string {
  return `${SUPABASE_URL}/rest/v1/legal_documents?select=${SELECT}&document_type=eq.${encodeURIComponent(type)}&is_current=eq.true&order=effective_from.desc&limit=1`;
}

/** Lee la versión vigente. Lanza si no hay configuración o no hay versión vigente. */
export async function fetchLegalDoc(type: string, init?: RequestInit): Promise<LegalDoc> {
  if (!SUPABASE_URL || !SUPABASE_ANON_KEY) {
    throw new Error(`[legal] Faltan PUBLIC_SUPABASE_URL / PUBLIC_SUPABASE_ANON_KEY para leer '${type}'.`);
  }
  const res = await fetch(legalDocUrl(type), {
    ...init,
    headers: { apikey: SUPABASE_ANON_KEY, Authorization: `Bearer ${SUPABASE_ANON_KEY}`, Accept: "application/json" },
  });
  if (!res.ok) throw new Error(`[legal] '${type}': HTTP ${res.status}`);
  const rows = (await res.json()) as LegalDoc[];
  if (!rows[0]?.content) throw new Error(`[legal] No hay versión vigente de '${type}'.`);
  return rows[0];
}

const slugify = (s: string) =>
  s.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 64);

function idFactory() {
  const used = new Set<string>();
  return (text: string) => {
    const root = slugify(text) || "seccion";
    let base = root;
    let n = 2;
    while (used.has(base)) base = `${root}-${n++}`;
    used.add(base);
    return base;
  };
}

const splitRow = (line: string) =>
  line.replace(/^\|/, "").replace(/\|\s*$/, "").split("|").map((c) => c.trim());

/** Formato explícito: "## ", "### ", "- ", "| … |". */
function parseMarked(lines: string[], title: string): LegalBlock[] {
  const out: LegalBlock[] = [];
  const id = idFactory();
  let list: string[] | null = null;
  let table: string[][] | null = null;
  const flush = () => {
    if (list?.length) out.push({ t: "ul", items: list });
    if (table?.length) {
      const [head, ...rows] = table;
      out.push(rows.length ? { t: "table", head, rows } : { t: "table", head: [], rows: [head] });
    }
    list = null;
    table = null;
  };
  for (const raw of lines) {
    const line = raw.trim();
    if (!line) { flush(); continue; }
    if (/^#\s+/.test(line)) {
      // El título del documento ya es el <h1> de la página.
      const text = line.replace(/^#\s+/, "");
      if (text.toLocaleUpperCase("es-ES") !== title.toLocaleUpperCase("es-ES")) { flush(); out.push({ t: "h2", text, id: id(text) }); }
      continue;
    }
    if (/^###\s+/.test(line)) { flush(); const text = line.replace(/^###\s+/, ""); out.push({ t: "h3", text, id: id(text) }); continue; }
    if (/^##\s+/.test(line)) { flush(); const text = line.replace(/^##\s+/, ""); out.push({ t: "h2", text, id: id(text) }); continue; }
    if (/^\|.*\|$/.test(line)) {
      if (list) { out.push({ t: "ul", items: list }); list = null; }
      (table ??= []).push(splitRow(line));
      continue;
    }
    if (/^[-*•]\s+/.test(line)) {
      if (table) flush();
      (list ??= []).push(line.replace(/^[-*•]\s+/, ""));
      continue;
    }
    if (/^>\s+/.test(line)) { flush(); out.push({ t: "meta", text: line.replace(/^>\s+/, "") }); continue; }
    flush();
    out.push({ t: "p", text: line });
  }
  flush();
  return out;
}

const isUpperHeading = (l: string) => l.length < 140 && /[A-ZÁÉÍÓÚÜÑ]/.test(l) && l === l.toLocaleUpperCase("es-ES") && !/[;:]$/.test(l);
const numbered = /^(\d+)(\.\d+)*\.?\s+\S/;

/** Heurísticas para textos antiguos en texto plano (versiones 1.x). */
function parseLegacy(lines: string[], title: string): LegalBlock[] {
  const out: LegalBlock[] = [];
  const id = idFactory();
  let list: string[] | null = null;
  let prevEndsColon = false;
  const flush = () => {
    if (list?.length) out.push({ t: "ul", items: list });
    list = null;
  };

  lines.forEach((line, i) => {
    if (i === 0 && line.toLocaleUpperCase("es-ES") === title.toLocaleUpperCase("es-ES")) return;
    if (i < 3 && isUpperHeading(line) && /MODIRA/.test(line)) return;

    if (/^última actualización/i.test(line)) { flush(); out.push({ t: "meta", text: line }); prevEndsColon = false; return; }

    const isNum = numbered.test(line) && line.length < 140 && !/[;.,]$/.test(line.replace(/\?$/, ""));
    if (isNum || isUpperHeading(line)) {
      flush();
      const sub = /^\d+\.\d+/.test(line);
      out.push({ t: sub ? "h3" : "h2", text: line, id: id(line) });
      prevEndsColon = false;
      return;
    }

    const bullet = line.replace(/^[*•·-]\s+/, "");
    const looksItem =
      /^[*•·-]\s+/.test(line) ||
      /;$/.test(line) ||
      (list !== null && line.length < 220 && /^[a-záéíóúñ(«"]/.test(line));
    if ((prevEndsColon || list !== null) && looksItem) {
      (list ??= []).push(bullet);
      prevEndsColon = false;
      return;
    }
    if (/^[*•·]\s+/.test(line)) {
      (list ??= []).push(bullet);
      return;
    }
    flush();
    out.push({ t: "p", text: line });
    prevEndsColon = /:$/.test(line);
  });
  flush();
  return out;
}

export function parseLegal(content: string, title: string): LegalBlock[] {
  const lines = content.replace(/\r\n?/g, "\n").split("\n");
  if (lines.some((l) => /^##\s+\S/.test(l.trim()))) return parseMarked(lines, title);
  return parseLegacy(lines.map((l) => l.trim()).filter(Boolean), title);
}

export const fmtDate = (iso: string) =>
  new Date(iso).toLocaleDateString("es-ES", { day: "numeric", month: "long", year: "numeric", timeZone: "Europe/Madrid" });
