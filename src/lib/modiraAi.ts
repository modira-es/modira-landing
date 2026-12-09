/**
 * Cliente de Modira AI.
 *
 * Contrato del backend existente (Edge Function `modira-ai`, sin cambios):
 *   POST /functions/v1/modira-ai
 *   body: { messages: {role:"user"|"assistant", content}[], sessionId: uuid }
 *   200 → { response: string }
 *   429 → { error, retryAfterSeconds, remaining }
 *   4xx/5xx → { error: string }
 * La función reconstruye el historial autoritativo desde ai_messages
 * (vinculado a sessionId) y aplica límites por sesión, IP y globales.
 *
 * - sessionId: localStorage["modira_ai_session_id"] (misma clave que la web anterior).
 * - Historial visible: sessionStorage, para que la conversación siga al cambiar de página.
 */
import { ApiError, invoke } from "./api";

export type Role = "user" | "assistant";
export type ChatMessage = { role: Role; content: string };

const SESSION_KEY = "modira_ai_session_id";
const HISTORY_KEY = "modira_ai_history";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
export const MAX_INPUT = 2000; // MAX_MESSAGE_LENGTH del backend
const MAX_SENT = 20; // MAX_CLIENT_MESSAGES del backend

function uuid(): string {
  if (crypto?.randomUUID) return crypto.randomUUID();
  const b = crypto.getRandomValues(new Uint8Array(16));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  const h = Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

let volatileSession: string | null = null;
export function sessionId(): string {
  try {
    const v = localStorage.getItem(SESSION_KEY);
    if (v && UUID.test(v)) return v;
    const n = uuid();
    localStorage.setItem(SESSION_KEY, n);
    return n;
  } catch {
    return (volatileSession ??= uuid());
  }
}

/** Empieza una conversación nueva (nuevo sessionId: el backend no mezcla historiales). */
export function resetSession() {
  try {
    localStorage.setItem(SESSION_KEY, uuid());
    sessionStorage.removeItem(HISTORY_KEY);
  } catch {
    volatileSession = uuid();
  }
}

export function loadHistory(): ChatMessage[] {
  try {
    const raw = sessionStorage.getItem(HISTORY_KEY);
    const parsed = raw ? (JSON.parse(raw) as ChatMessage[]) : [];
    return Array.isArray(parsed) ? parsed.filter((m) => (m.role === "user" || m.role === "assistant") && typeof m.content === "string") : [];
  } catch {
    return [];
  }
}

export function saveHistory(messages: ChatMessage[]) {
  try {
    sessionStorage.setItem(HISTORY_KEY, JSON.stringify(messages.slice(-40)));
  } catch {
    /* noop */
  }
}

export type AskResult = { ok: true; text: string } | { ok: false; status: number; message: string };

function waitText(seconds: number): string {
  if (seconds < 90) return "un minuto";
  const min = Math.ceil(seconds / 60);
  if (min < 60) return `unos ${min} minutos`;
  const h = Math.ceil(min / 60);
  return h === 1 ? "una hora" : `unas ${h} horas`;
}

export async function ask(history: ChatMessage[]): Promise<AskResult> {
  const messages = history.slice(-MAX_SENT).map((m) => ({ role: m.role, content: m.content.slice(0, MAX_INPUT) }));
  try {
    const data = await invoke<{ response?: unknown }>("modira-ai", { messages, sessionId: sessionId() });
    if (data && typeof data.response === "string" && data.response.trim()) return { ok: true, text: data.response.trim() };
    return { ok: false, status: 502, message: "No he podido generar una respuesta. Inténtalo de nuevo." };
  } catch (err) {
    const e = err as ApiError;
    const body = (e.body ?? {}) as { error?: unknown; retryAfterSeconds?: unknown };
    const unavailable = "Modira AI no está disponible ahora mismo. Una persona del equipo puede ayudarte: pide tu [diagnóstico gratuito](/diagnostico) o escríbenos a info@modira.es.";
    // Cuota económica global agotada (o saldo del proveedor): no es un límite del visitante.
    if (e.status === 429 && typeof body.error === "string" && /cuota económica/i.test(body.error)) {
      return { ok: false, status: 503, message: unavailable };
    }
    if (e.status === 429) {
      const s = typeof body.retryAfterSeconds === "number" ? body.retryAfterSeconds : 3600;
      return {
        ok: false,
        status: 429,
        message: `Has alcanzado el límite temporal de mensajes. Podrás seguir en ${waitText(s)}. Mientras tanto, puedes pedir tu diagnóstico gratuito o escribirnos.`,
      };
    }
    if (e.status === 0) {
      return { ok: false, status: 0, message: e.message === "timeout" ? "La respuesta está tardando demasiado. Inténtalo de nuevo en un momento." : "No hemos podido conectar con Modira AI. Inténtalo de nuevo en un momento. Si sigue fallando, [reserva el diagnóstico](/diagnostico) o escríbenos a info@modira.es." };
    }
    // 503/403: configuración u origen no permitido; 5xx: fallo del proveedor de IA (p. ej.
    // OpenAI sin saldo). Mensaje digno con una salida humana, nunca el error técnico.
    if (e.status === 503 || e.status === 403 || e.status >= 500) {
      return { ok: false, status: e.status, message: unavailable };
    }
    if (typeof body.error === "string" && body.error.length < 300) return { ok: false, status: e.status, message: body.error };
    return { ok: false, status: e.status, message: "Ha ocurrido un error. Inténtalo de nuevo en unos segundos." };
  }
}

/* --- Markdown mínimo y seguro para las respuestas ----------------------- */

const esc = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;");

function inline(s: string): string {
  let out = esc(s);
  out = out.replace(/\*\*(.+?)\*\*/g, "<strong>$1</strong>");
  out = out.replace(/\[([^\]]{1,120})\]\((https:\/\/[^\s)]+|\/[^\s)]*)\)/g, (_m, text: string, href: string) => {
    const ext = href.startsWith("http") && !href.startsWith("https://www.modira.es");
    return `<a href="${href}"${ext ? ' target="_blank" rel="noopener noreferrer"' : ""}>${text}</a>`;
  });
  out = out.replace(/(^|[\s(])(info@modira\.es)/g, '$1<a href="mailto:$2">$2</a>');
  return out;
}

/** Convierte texto con **negrita**, listas y enlaces a HTML escapado. */
export function renderText(text: string): string {
  const lines = text.replace(/\r/g, "").split("\n");
  const html: string[] = [];
  let list: "ul" | "ol" | null = null;
  const closeList = () => {
    if (list) html.push(`</${list}>`);
    list = null;
  };
  for (const raw of lines) {
    const line = raw.trimEnd();
    const ul = /^\s*[-*•]\s+(.*)$/.exec(line);
    const ol = /^\s*\d+[.)]\s+(.*)$/.exec(line);
    if (ul || ol) {
      const want = ul ? "ul" : "ol";
      if (list !== want) {
        closeList();
        html.push(`<${want}>`);
        list = want;
      }
      html.push(`<li>${inline((ul ?? ol)![1])}</li>`);
      continue;
    }
    closeList();
    if (!line.trim()) continue;
    const h = /^#{1,4}\s+(.*)$/.exec(line);
    html.push(h ? `<p><strong>${inline(h[1])}</strong></p>` : `<p>${inline(line)}</p>`);
  }
  closeList();
  return html.join("");
}
