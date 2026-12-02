/**
 * Documentos legales vigentes desde Supabase (tabla legal_documents), leídos
 * en el build con la clave pública (RLS permite a anon leer los vigentes).
 * Son exactamente las versiones que el RPC submit_audit_request enlaza por hash
 * en legal_acceptances, así que lo que se publica es lo que se acepta.
 *
 * El texto NO se modifica: solo se decide cómo se presenta cada línea
 * (encabezado, párrafo o elemento de lista).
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
  | { t: "dl"; rows: [string, string][] };

export async function fetchLegalDoc(type: string): Promise<LegalDoc> {
  if (!SUPABASE_URL || !SUPABASE_ANON_KEY) {
    throw new Error(`[legal] Faltan PUBLIC_SUPABASE_URL / PUBLIC_SUPABASE_ANON_KEY para leer '${type}'.`);
  }
  const url = `${SUPABASE_URL}/rest/v1/legal_documents?select=document_type,version,title,content,content_hash,effective_from&document_type=eq.${encodeURIComponent(type)}&is_current=eq.true&order=effective_from.desc&limit=1`;
  const res = await fetch(url, { headers: { apikey: SUPABASE_ANON_KEY, Authorization: `Bearer ${SUPABASE_ANON_KEY}` } });
  if (!res.ok) throw new Error(`[legal] '${type}': HTTP ${res.status}`);
  const rows = (await res.json()) as LegalDoc[];
  if (!rows[0]?.content) throw new Error(`[legal] No hay versión vigente de '${type}'.`);
  return rows[0];
}

const slugify = (s: string) =>
  s.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 64);

const isUpperHeading = (l: string) => l.length < 140 && /[A-ZÁÉÍÓÚÜÑ]/.test(l) && l === l.toLocaleUpperCase("es-ES") && !/[;:]$/.test(l);
const numbered = /^(\d+)(\.\d+)*\.?\s+\S/;

export function parseLegal(content: string, title: string): LegalBlock[] {
  const lines = content.replace(/\r\n?/g, "\n").split("\n").map((l) => l.trim()).filter(Boolean);
  const out: LegalBlock[] = [];
  const used = new Set<string>();
  const id = (text: string) => {
    let base = slugify(text) || "seccion";
    let n = 2;
    while (used.has(base)) base = `${slugify(text)}-${n++}`;
    used.add(base);
    return base;
  };
  let list: string[] | null = null;
  let prevEndsColon = false;
  const flush = () => {
    if (list?.length) out.push({ t: "ul", items: list });
    list = null;
  };

  lines.forEach((line, i) => {
    // El título del documento ya es el <h1> de la página.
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

export const fmtDate = (iso: string) =>
  new Date(iso).toLocaleDateString("es-ES", { day: "numeric", month: "long", year: "numeric", timeZone: "Europe/Madrid" });
