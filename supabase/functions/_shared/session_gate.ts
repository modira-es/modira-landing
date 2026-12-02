// Puerta de seguridad de sesión para Edge Functions (auditoría 2026-12-01, A3).
//
// Las funciones que operan con service_role deben respetar la misma puerta que
// RLS (migración 208): contraseña asignada sin cambiar, MFA verificado con
// sesión aal1 o MFA obligatorio. Se consulta a la BD con el JWT del usuario
// para que haya una única fuente de verdad. Falla cerrado.
import { createClient } from "npm:@supabase/supabase-js@2";

export const SESSION_BLOCK_MESSAGE =
  "Completa la verificación de seguridad de tu cuenta (cambio de contraseña o verificación en dos pasos) e inténtalo de nuevo.";

export async function sessionSecurityBlock(authorizationOrToken: string | null | undefined): Promise<string | null> {
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const token = String(authorizationOrToken ?? "").replace(/^Bearer\s+/i, "").trim();
  if (!url || !anon || !token) return "unverifiable";
  const client = createClient(url, anon, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await client.rpc("current_session_security_block");
  if (error) {
    console.error("[session_gate] no se pudo comprobar la sesión", error.code);
    return "unverifiable";
  }
  return typeof data === "string" && data.length > 0 ? data : null;
}
