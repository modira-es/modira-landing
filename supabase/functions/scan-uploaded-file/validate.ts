// Validación estructural de archivos (sin dependencias de red ni de Supabase).
// Se separa de index.ts para poder probarla con archivos de ataque controlados
// (security-audit/tests/file_validation_test.ts).
//
// Es una defensa estructural, no un antivirus: rechaza lo que no es del tipo
// declarado y los PDF con contenido activo. Un exploit de un lector de PDF que
// no use contenido activo solo lo detectaría un motor antivirus.

// ------------------------------------------------------------
// Política por bucket
// ------------------------------------------------------------
export type Kind = "pdf" | "jpeg" | "png";

export const BUCKET_POLICY: Record<string, { kinds: Kind[]; maxBytes: number }> = {
  "expense-documents": { kinds: ["pdf"], maxBytes: 20 * 1024 * 1024 },
  "hr-documents": { kinds: ["pdf", "jpeg", "png"], maxBytes: 10 * 1024 * 1024 },
  "invoices": { kinds: ["pdf"], maxBytes: 20 * 1024 * 1024 },
  "maintenance-invoices": { kinds: ["pdf"], maxBytes: 20 * 1024 * 1024 },
  "maintenance-proposals": { kinds: ["pdf"], maxBytes: 20 * 1024 * 1024 },
  "payroll-documents": { kinds: ["pdf"], maxBytes: 20 * 1024 * 1024 },
  "project-documents": { kinds: ["pdf"], maxBytes: 20 * 1024 * 1024 },
  "project-scope-documents": { kinds: ["pdf"], maxBytes: 10 * 1024 * 1024 },
  "quotations": { kinds: ["pdf"], maxBytes: 20 * 1024 * 1024 },
};

export const KIND_MIME: Record<Kind, string> = {
  pdf: "application/pdf",
  jpeg: "image/jpeg",
  png: "image/png",
};

export const KIND_EXT: Record<Kind, string[]> = {
  pdf: ["pdf"],
  jpeg: ["jpg", "jpeg"],
  png: ["png"],
};

// Extensiones que nunca deben aparecer en ningún segmento del nombre
// (doble extensión del tipo factura.pdf.exe o factura.exe.pdf).
export const DANGEROUS_EXT = new Set([
  "exe", "dll", "com", "bat", "cmd", "msi", "msp", "scr", "pif", "cpl", "jar",
  "js", "mjs", "vbs", "vbe", "jse", "wsf", "wsh", "ps1", "psm1", "sh", "bash",
  "php", "phtml", "asp", "aspx", "jsp", "py", "pl", "rb", "html", "htm", "xhtml",
  "svg", "svgz", "xml", "hta", "lnk", "iso", "img", "zip", "rar", "7z", "gz",
  "tar", "docm", "xlsm", "pptm", "apk", "app", "dmg", "reg", "inf", "chm",
]);

export const MAX_INFLATED_TOTAL = 64 * 1024 * 1024; // límite global de descompresión
export const MAX_INFLATE_RATIO = 200; // ratio máximo descomprimido / archivo
export const MAX_OBJECTS = 20000;

// ------------------------------------------------------------
// Utilidades
// ------------------------------------------------------------
export function latin1(bytes: Uint8Array): string {
  let out = "";
  const CHUNK = 0x8000;
  for (let i = 0; i < bytes.length; i += CHUNK) {
    out += String.fromCharCode(...bytes.subarray(i, i + CHUNK));
  }
  return out;
}

export function startsWith(bytes: Uint8Array, sig: number[], offset = 0): boolean {
  if (bytes.length < offset + sig.length) return false;
  return sig.every((b, i) => bytes[offset + i] === b);
}

export function detectKind(bytes: Uint8Array): Kind | null {
  if (startsWith(bytes, [0x25, 0x50, 0x44, 0x46, 0x2d])) return "pdf"; // %PDF-
  if (startsWith(bytes, [0xff, 0xd8, 0xff])) return "jpeg";
  if (startsWith(bytes, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) return "png";
  return null;
}

export async function sha256Hex(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(d)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

// Normaliza nombres PDF ofuscados (/J#61vaScript -> /JavaScript).
export function normalizePdfNames(text: string): string {
  return text.replace(/\/[^\s/<>\[\]()%{}]+/g, (name) =>
    name.includes("#")
      ? name.replace(/#([0-9a-fA-F]{2})/g, (_, h) => String.fromCharCode(parseInt(h, 16)))
      : name
  );
}

// Nombres que activan comportamiento en el lector. Se buscan SOLO en texto de
// diccionarios (fuera de los datos de los flujos) y en object streams
// descomprimidos, nunca sobre datos binarios (evita falsos positivos).
export const ACTIVE_PDF_PATTERNS: Array<[RegExp, string]> = [
  [/\/JavaScript(?![A-Za-z0-9])/, "JavaScript embebido"],
  [/\/JS(?![A-Za-z0-9])/, "JavaScript embebido"],
  [/\/Launch(?![A-Za-z0-9])/, "una acción de ejecución (/Launch)"],
  [/\/EmbeddedFiles?(?![A-Za-z0-9])/, "archivos incrustados"],
  [/\/EF(?![A-Za-z0-9])/, "archivos incrustados"],
  [/\/FileAttachment(?![A-Za-z0-9])/, "archivos adjuntos"],
  [/\/RichMedia(?![A-Za-z0-9])/, "contenido multimedia activo"],
  [/\/Rendition(?![A-Za-z0-9])/, "contenido multimedia activo"],
  [/\/Movie(?![A-Za-z0-9])/, "contenido multimedia activo"],
  [/\/Sound(?![A-Za-z0-9])/, "contenido multimedia activo"],
  [/\/XFA(?![A-Za-z0-9])/, "un formulario XFA"],
  [/\/AA(?![A-Za-z0-9])/, "acciones automáticas (/AA)"],
  [/\/SubmitForm(?![A-Za-z0-9])/, "envío de formularios"],
  [/\/ImportData(?![A-Za-z0-9])/, "importación de datos"],
  [/\/GoToE(?![A-Za-z0-9])/, "saltos a archivos incrustados"],
  [/\/GoToR(?![A-Za-z0-9])/, "saltos a archivos externos"],
];

export function findActiveContent(text: string): string | null {
  const t = normalizePdfNames(text);
  for (const [re, label] of ACTIVE_PDF_PATTERNS) if (re.test(t)) return label;
  return null;
}

// Descomprime un flujo Flate con presupuesto máximo de bytes.
// complete = false si el flujo está truncado o dañado.
// Lanza INFLATE_BUDGET si se supera el presupuesto (bomba de descompresión).
export async function inflate(
  data: Uint8Array<ArrayBuffer>,
  budget: number,
): Promise<{ data: Uint8Array; complete: boolean } | null> {
  for (const format of ["deflate", "deflate-raw"] as const) {
    const chunks: Uint8Array[] = [];
    let total = 0;
    let complete = true;
    try {
      const ds = new DecompressionStream(format);
      const writer = ds.writable.getWriter();
      writer.write(data).catch(() => {});
      writer.close().catch(() => {});
      const reader = ds.readable.getReader();
      while (true) {
        const { value, done } = await reader.read();
        if (done) break;
        total += value.length;
        if (total > budget) {
          await reader.cancel().catch(() => {});
          throw new Error("INFLATE_BUDGET");
        }
        chunks.push(value);
      }
    } catch (e) {
      if (e instanceof Error && e.message === "INFLATE_BUDGET") throw e;
      complete = false;
    }
    if (total === 0) continue; // probar el siguiente formato
    const out = new Uint8Array(total);
    let o = 0;
    for (const c of chunks) { out.set(c, o); o += c.length; }
    return { data: out, complete };
  }
  return null;
}

// ------------------------------------------------------------
// Tokenizador mínimo de PDF
// ------------------------------------------------------------
const WS = new Set([0x00, 0x09, 0x0a, 0x0c, 0x0d, 0x20]);

function skipWsAndComments(raw: string, i: number): number {
  while (i < raw.length) {
    const c = raw.charCodeAt(i);
    if (WS.has(c)) { i++; continue; }
    if (raw[i] === "%") {
      while (i < raw.length && raw[i] !== "\n" && raw[i] !== "\r") i++;
      continue;
    }
    break;
  }
  return i;
}

// Devuelve el índice justo después del diccionario que empieza en `start`
// ("<<"), respetando diccionarios anidados, cadenas literales (con escapes y
// paréntesis anidados), cadenas hexadecimales y comentarios. -1 si no cierra.
export function endOfDictionary(raw: string, start: number): number {
  let depth = 0;
  let i = start;
  while (i < raw.length) {
    const ch = raw[i];
    if (ch === "(") {
      let p = 1;
      i++;
      while (i < raw.length && p > 0) {
        if (raw[i] === "\\") { i += 2; continue; }
        if (raw[i] === "(") p++;
        else if (raw[i] === ")") p--;
        i++;
      }
      continue;
    }
    if (ch === "%") {
      while (i < raw.length && raw[i] !== "\n" && raw[i] !== "\r") i++;
      continue;
    }
    if (ch === "<" && raw[i + 1] === "<") { depth++; i += 2; continue; }
    if (ch === ">" && raw[i + 1] === ">") {
      depth--;
      i += 2;
      if (depth === 0) return i;
      continue;
    }
    if (ch === "<") { // cadena hexadecimal
      const close = raw.indexOf(">", i + 1);
      if (close < 0) return -1;
      i = close + 1;
      continue;
    }
    i++;
  }
  return -1;
}

function filtersOf(dict: string): string[] {
  const m = dict.match(/\/Filter\s*(\[[^\]]*\]|\/[^\s/<>\[\]()]+)/);
  if (!m) return [];
  return (m[1].match(/\/[^\s/<>\[\]()]+/g) ?? []).map((f) => f.slice(1));
}

function resolveLength(raw: string, dict: string): number | null {
  const direct = dict.match(/\/Length\s+(\d+)(?!\s+\d+\s+R)/);
  if (direct) return Number(direct[1]);
  const ref = dict.match(/\/Length\s+(\d+)\s+(\d+)\s+R/);
  if (!ref) return null;
  const obj = new RegExp(`(?:^|[^0-9])${ref[1]}\\s+${ref[2]}\\s+obj\\s*(\\d+)\\s*endobj`).exec(raw);
  return obj ? Number(obj[1]) : null;
}

export async function inspectPdf(bytes: Uint8Array<ArrayBuffer>): Promise<string | null> {
  const raw = latin1(bytes);
  if (!raw.slice(-2048).includes("%%EOF")) return "PDF incompleto o dañado (sin marcador de fin).";
  if (!/\bobj\b/.test(raw) || !/(xref|\/XRef)/.test(raw)) return "PDF sin estructura válida.";

  const budget = Math.min(MAX_INFLATED_TOTAL, Math.max(bytes.length, 1) * MAX_INFLATE_RATIO);
  let used = 0;
  let objects = 0;
  const textParts: string[] = []; // todo el archivo menos los datos de los flujos
  const objStreamTexts: string[] = [];
  let cursor = 0;

  const objRe = /(\d+)\s+(\d+)\s+obj\b/g;
  let m: RegExpExecArray | null;
  while ((m = objRe.exec(raw)) !== null) {
    if (++objects > MAX_OBJECTS) return "PDF con un número anómalo de objetos.";
    let i = skipWsAndComments(raw, m.index + m[0].length);
    if (!raw.startsWith("<<", i)) continue;
    const dictEnd = endOfDictionary(raw, i);
    if (dictEnd < 0) return "PDF con un diccionario sin cerrar.";
    const dict = normalizePdfNames(raw.slice(i, dictEnd));
    i = skipWsAndComments(raw, dictEnd);
    if (!raw.startsWith("stream", i)) { objRe.lastIndex = dictEnd; continue; }

    // Datos del flujo: tras "stream" va CRLF o LF (se tolera CR suelto).
    let dataStart = i + 6;
    if (raw[dataStart] === "\r") dataStart++;
    if (raw[dataStart] === "\n") dataStart++;

    const isObjStm = /\/Type\s*\/ObjStm(?![A-Za-z0-9])/.test(dict);
    const isXRef = /\/Type\s*\/XRef(?![A-Za-z0-9])/.test(dict);
    const declared = resolveLength(raw, dict);
    let dataEnd = -1;
    if (declared !== null && dataStart + declared <= raw.length) {
      const after = skipWsAndComments(raw, dataStart + declared);
      if (raw.startsWith("endstream", after)) dataEnd = dataStart + declared;
    }
    if (dataEnd < 0) {
      // Longitud ausente o incoherente: en un object stream no se acepta
      // (podría esconder objetos); en el resto se usa el primer endstream.
      if (isObjStm) return "PDF con un flujo de objetos de longitud incoherente.";
      const end = raw.indexOf("endstream", dataStart);
      if (end < 0) return "PDF con un flujo sin cerrar.";
      dataEnd = end;
      if (raw[dataEnd - 1] === "\n") dataEnd--;
      if (raw[dataEnd - 1] === "\r") dataEnd--;
    }

    textParts.push(raw.slice(cursor, dataStart));
    cursor = dataEnd;
    objRe.lastIndex = dataEnd;

    const filters = filtersOf(dict);
    const flateOnly = filters.length === 1 && (filters[0] === "FlateDecode" || filters[0] === "Fl");
    const predictor = Number(dict.match(/\/Predictor\s+(\d+)/)?.[1] ?? "1");

    if (isObjStm) {
      // Un object stream contiene diccionarios: debe poder leerse entero.
      if (filters.length === 0) {
        objStreamTexts.push(raw.slice(dataStart, dataEnd));
        continue;
      }
      if (!flateOnly || predictor > 1) return "PDF con un flujo de objetos en un formato no admitido.";
      let r;
      try {
        r = await inflate(bytes.subarray(dataStart, dataEnd), budget - used);
      } catch {
        return "PDF con flujos comprimidos excesivos (posible bomba de descompresión).";
      }
      if (!r || !r.complete) return "PDF con un flujo de objetos dañado.";
      used += r.data.length;
      objStreamTexts.push(latin1(r.data));
      continue;
    }

    if (isXRef) continue; // tabla de referencias: no contiene diccionarios de objetos

    // Resto de flujos (contenido, fuentes, imágenes): solo se comprueba que no
    // sean bombas de descompresión; su contenido binario no se interpreta.
    if (filters.some((f) => f === "FlateDecode" || f === "Fl")) {
      try {
        const r = await inflate(bytes.subarray(dataStart, dataEnd), budget - used);
        if (r) used += r.data.length;
      } catch {
        return "PDF con flujos comprimidos excesivos (posible bomba de descompresión).";
      }
      if (used > budget) return "PDF con flujos comprimidos excesivos (posible bomba de descompresión).";
    }
  }
  textParts.push(raw.slice(cursor));

  const structure = textParts.join(" ");
  if (/\/Encrypt(?![A-Za-z0-9])/.test(normalizePdfNames(structure))) {
    return "PDF cifrado o protegido con contraseña: no se puede inspeccionar. Súbelo sin protección.";
  }

  for (const text of [structure, ...objStreamTexts]) {
    const found = findActiveContent(text);
    if (found) {
      return `El PDF contiene ${found}, que no está permitido. Si es un formulario o factura electrónica, imprímelo como PDF ("Microsoft Print to PDF" o "Guardar como PDF") y súbelo de nuevo.`;
    }
  }
  return null;
}

export function inspectImage(bytes: Uint8Array, kind: Kind): string | null {
  if (kind === "jpeg") {
    // Debe terminar en EOI (FFD9), tolerando relleno final.
    const tail = bytes.subarray(Math.max(0, bytes.length - 64));
    let ok = false;
    for (let i = tail.length - 2; i >= 0; i--) if (tail[i] === 0xff && tail[i + 1] === 0xd9) { ok = true; break; }
    if (!ok) return "Imagen JPEG incompleta o dañada.";
  }
  if (kind === "png") {
    const iend = [0x49, 0x45, 0x4e, 0x44];
    const t = bytes.subarray(Math.max(0, bytes.length - 16));
    let ok = false;
    for (let i = 0; i + 4 <= t.length; i++) if (iend.every((b, j) => t[i + j] === b)) { ok = true; break; }
    if (!ok) return "Imagen PNG incompleta o dañada.";
  }
  // Contenido de tipo HTML/script embebido en una imagen (políglota).
  const head = latin1(bytes.subarray(0, Math.min(bytes.length, 4096))).toLowerCase();
  if (/<script|<html|<svg|<\?php/.test(head)) return "La imagen contiene contenido activo no permitido.";
  return null;
}

export function inspectName(path: string, kind: Kind): string | null {
  if (path.length > 512) return "Ruta de archivo demasiado larga.";
  if (/[\x00-\x1f\x7f\\]/.test(path)) return "Nombre de archivo con caracteres no permitidos.";
  const segments = path.split("/");
  if (segments.some((s) => s === "" || s === "." || s === "..")) return "Ruta de archivo no válida.";
  const file = segments[segments.length - 1];
  const parts = file.toLowerCase().split(".");
  if (parts.length < 2) return "El archivo no tiene extensión.";
  const ext = parts[parts.length - 1];
  if (!KIND_EXT[kind].includes(ext)) return "La extensión no coincide con el contenido real del archivo.";
  if (parts.slice(1, -1).some((p) => DANGEROUS_EXT.has(p))) return "Doble extensión no permitida.";
  return null;
}
