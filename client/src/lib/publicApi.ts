/*
 * Acceso mínimo a la API pública de Supabase (PostgREST) para la web pública.
 *
 * La web solo necesita llamar a RPC públicas (submit_audit_request,
 * record_cookie_consent) y leer legal_documents. Hacerlo con fetch evita
 * cargar @supabase/supabase-js completo (auth, realtime, storage) en cada
 * página; el cliente completo se mantiene solo en /auth (lib/supabase.ts).
 *
 * Mismas credenciales públicas que lib/supabase.ts (clave anon/publicable).
 * La autorización sigue en el servidor: RLS y funciones SECURITY DEFINER.
 */

const URL_BASE = import.meta.env.VITE_SUPABASE_URL as string | undefined;
const ANON_KEY = import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined;

export interface ApiError {
  message: string;
  code?: string;
}

function config() {
  if (!URL_BASE || !ANON_KEY || URL_BASE.startsWith("%") || ANON_KEY.startsWith("%")) {
    throw new Error("Configuración pública de Supabase no disponible.");
  }
  return { base: URL_BASE.replace(/\/+$/, ""), key: ANON_KEY };
}

function headers(key: string): HeadersInit {
  return {
    apikey: key,
    Authorization: `Bearer ${key}`,
    "Content-Type": "application/json",
    Accept: "application/json",
  };
}

export async function rpc<T = unknown>(
  fn: string,
  args: Record<string, unknown>,
  { timeoutMs = 15000 }: { timeoutMs?: number } = {}
): Promise<{ data: T | null; error: ApiError | null }> {
  let cfg: ReturnType<typeof config>;
  try {
    cfg = config();
  } catch (e) {
    return { data: null, error: { message: (e as Error).message } };
  }
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(`${cfg.base}/rest/v1/rpc/${encodeURIComponent(fn)}`, {
      method: "POST",
      headers: headers(cfg.key),
      body: JSON.stringify(args),
      signal: controller.signal,
    });
    const text = await res.text();
    const body = text ? JSON.parse(text) : null;
    if (!res.ok) {
      return {
        data: null,
        error: { message: body?.message ?? `HTTP ${res.status}`, code: body?.code },
      };
    }
    return { data: body as T, error: null };
  } catch (e) {
    const aborted = (e as Error).name === "AbortError";
    return { data: null, error: { message: aborted ? "timeout" : (e as Error).message } };
  } finally {
    clearTimeout(timer);
  }
}

export async function select<T = unknown>(
  table: string,
  query: Record<string, string>
): Promise<T[]> {
  const cfg = config();
  const params = new URLSearchParams(query);
  const res = await fetch(`${cfg.base}/rest/v1/${encodeURIComponent(table)}?${params}`, {
    headers: headers(cfg.key),
  });
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return (await res.json()) as T[];
}
