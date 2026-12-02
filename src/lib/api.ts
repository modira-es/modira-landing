/**
 * Acceso mínimo a Supabase con fetch (sin SDK: la web pública solo necesita
 * RPC, lectura pública y Edge Functions). Usa la clave anónima/publicable;
 * la autorización real la imponen RLS y las funciones SECURITY DEFINER.
 */
import { SUPABASE_ANON_KEY, SUPABASE_URL } from "./config";

export class ApiError extends Error {
  status: number;
  body: unknown;
  constructor(message: string, status: number, body: unknown) {
    super(message);
    this.status = status;
    this.body = body;
  }
}

function headers(extra?: Record<string, string>): Record<string, string> {
  return {
    apikey: SUPABASE_ANON_KEY,
    Authorization: `Bearer ${SUPABASE_ANON_KEY}`,
    "Content-Type": "application/json",
    ...extra,
  };
}

async function request<T>(url: string, init: RequestInit, timeoutMs: number): Promise<T> {
  if (!SUPABASE_URL || !SUPABASE_ANON_KEY) throw new ApiError("Servicio no configurado.", 0, null);
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), timeoutMs);
  try {
    const res = await fetch(url, { ...init, signal: ctrl.signal });
    const text = await res.text();
    let body: unknown = null;
    try {
      body = text ? JSON.parse(text) : null;
    } catch {
      body = text;
    }
    if (!res.ok) {
      const msg =
        (body && typeof body === "object" && ("message" in body || "error" in body)
          ? String((body as Record<string, unknown>).message ?? (body as Record<string, unknown>).error)
          : "") || `Error ${res.status}`;
      throw new ApiError(msg, res.status, body);
    }
    return body as T;
  } catch (err) {
    if (err instanceof ApiError) throw err;
    if ((err as Error)?.name === "AbortError") throw new ApiError("timeout", 0, null);
    throw new ApiError("network", 0, null);
  } finally {
    clearTimeout(timer);
  }
}

/** Llama a una RPC pública (PostgREST). */
export function rpc<T>(fn: string, args: Record<string, unknown>, timeoutMs = 15000): Promise<T> {
  return request<T>(`${SUPABASE_URL}/rest/v1/rpc/${fn}`, { method: "POST", headers: headers(), body: JSON.stringify(args) }, timeoutMs);
}

/** Invoca una Edge Function. */
export function invoke<T>(name: string, body: unknown, timeoutMs = 35000): Promise<T> {
  return request<T>(`${SUPABASE_URL}/functions/v1/${name}`, { method: "POST", headers: headers(), body: JSON.stringify(body) }, timeoutMs);
}
