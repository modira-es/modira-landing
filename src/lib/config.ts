/** Configuración pública (variables PUBLIC_* incrustadas en el cliente). */

export const SUPABASE_URL = (import.meta.env.PUBLIC_SUPABASE_URL as string | undefined)?.replace(/\/$/, "") ?? "";
export const SUPABASE_ANON_KEY = (import.meta.env.PUBLIC_SUPABASE_ANON_KEY as string | undefined) ?? "";
export const GA_ID = (import.meta.env.PUBLIC_GA_MEASUREMENT_ID as string | undefined) ?? "";

/** Hosts donde GA4 puede cargarse. Fuera de ellos (localhost, previews) no se mide: evita ensuciar la propiedad. */
export const GA_HOSTS = ["www.modira.es", "modira.es"];

/**
 * Versión de la política de cookies. DEBE coincidir con la constante
 * v_policy_version de la RPC public.record_cookie_consent ('2026-09').
 * Si se publica una política nueva, cambia ambas: los visitantes vuelven
 * a decidir.
 */
export const COOKIE_POLICY_VERSION = "2026-09";
