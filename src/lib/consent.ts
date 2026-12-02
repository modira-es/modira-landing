/**
 * Consentimiento de cookies.
 *
 * - Misma clave y forma que la web anterior (continuidad para quien ya decidió):
 *   localStorage["cookiePreferences"] = { essential:true, analytics, policyVersion, decidedAt }
 * - Categorías: necesarias (siempre) y analíticas (GA4 + métricas propias).
 *   No hay publicidad: las señales ad_* de Consent Mode siempre quedan denegadas.
 * - Cada decisión se registra de forma anónima con la RPC record_cookie_consent
 *   (tabla cookie_consents: analytics + policy_version, sin IP ni identificador).
 * - Caducidad: 24 meses. Una versión de política distinta vuelve a preguntar.
 */
import { rpc } from "./api";
import { COOKIE_POLICY_VERSION } from "./config";

const KEY = "cookiePreferences";
const MAX_AGE_MS = 730 * 24 * 60 * 60 * 1000;
export const CONSENT_EVENT = "modira:consent";
export const OPEN_SETTINGS_EVENT = "modira:open-cookie-settings";

export type ConsentState = {
  essential: true;
  analytics: boolean;
  policyVersion: string;
  decidedAt: string;
};

export function readConsent(): ConsentState | null {
  try {
    const raw = localStorage.getItem(KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as Partial<ConsentState>;
    if (parsed.policyVersion !== COOKIE_POLICY_VERSION || typeof parsed.analytics !== "boolean") return null;
    const decided = Date.parse(parsed.decidedAt ?? "");
    if (!Number.isFinite(decided) || Date.now() - decided > MAX_AGE_MS) return null;
    return { essential: true, analytics: parsed.analytics, policyVersion: COOKIE_POLICY_VERSION, decidedAt: parsed.decidedAt! };
  } catch {
    return null;
  }
}

export function hasAnalyticsConsent(): boolean {
  return readConsent()?.analytics === true;
}

/** Borra las cookies de GA en todas las variantes de dominio. */
function clearGaCookies() {
  const host = location.hostname;
  const parts = host.split(".");
  const domains = new Set<string>(["", host, `.${host}`]);
  for (let i = 1; i < parts.length - 1; i++) domains.add(`.${parts.slice(i).join(".")}`);
  for (const c of document.cookie.split(";")) {
    const name = c.split("=")[0]?.trim();
    if (!name || !/^(_ga|_ga_.+|_gid|_gat.*)$/.test(name)) continue;
    for (const d of domains) {
      document.cookie = `${name}=; Max-Age=0; path=/${d ? `; domain=${d}` : ""}; SameSite=Lax`;
    }
  }
}

export function saveConsent(analytics: boolean): ConsentState {
  const state: ConsentState = { essential: true, analytics, policyVersion: COOKIE_POLICY_VERSION, decidedAt: new Date().toISOString() };
  try {
    localStorage.setItem(KEY, JSON.stringify(state));
  } catch {
    /* modo privado: la decisión vale para esta página */
  }
  if (!analytics) {
    clearGaCookies();
    try {
      localStorage.removeItem("modira_anon_id");
    } catch {
      /* noop */
    }
  }
  // Registro anónimo de la decisión (no bloquea).
  rpc("record_cookie_consent", { p_analytics: analytics }).catch(() => undefined);
  window.dispatchEvent(new CustomEvent(CONSENT_EVENT, { detail: state }));
  return state;
}

export function openCookieSettings() {
  window.dispatchEvent(new Event(OPEN_SETTINGS_EVENT));
}
