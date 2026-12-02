/**
 * Medición de www.modira.es.
 *
 * Dos destinos, ambos SOLO con consentimiento analítico:
 *  1. GA4 (propiedad existente, G-P3ENCKHRFL) con Consent Mode v2.
 *     - gtag.js no se descarga hasta que hay consentimiento.
 *     - Solo en hosts de producción (GA_HOSTS): localhost y previews no ensucian datos.
 *     - Tráfico interno: visitar cualquier página con ?modira_internal=1 marca
 *       el navegador y envía traffic_type=internal (filtro "Internal traffic" de GA4).
 *       ?modira_internal=0 lo desmarca.
 *  2. Supabase (Edge Function web-tracking → marketing_attribution_events),
 *     solo para eventos comerciales clave (KEY_EVENTS). No se duplica el
 *     comportamiento de navegación que ya recoge GA4.
 *
 * Nunca se envía información personal: ni emails, ni nombres, ni texto libre.
 * Los parámetros se recortan y las URLs se limpian a ruta + UTM.
 *
 * Nomenclatura: snake_case, verbos de GA4 recomendados cuando existen
 * (generate_lead, form_start...). Catálogo completo en docs/medicion.md.
 */
import { GA_HOSTS, GA_ID, SUPABASE_ANON_KEY, SUPABASE_URL } from "./config";
import { CONSENT_EVENT, hasAnalyticsConsent, type ConsentState } from "./consent";

type Params = Record<string, string | number | boolean | undefined>;

declare global {
  interface Window {
    dataLayer: unknown[];
    gtag: (...args: unknown[]) => void;
    [key: `ga-disable-${string}`]: boolean | undefined;
  }
}

/** Eventos que además se registran en Supabase (métricas comerciales propias). */
const KEY_EVENTS = new Set([
  "generate_lead",
  "form_start",
  "form_abandon",
  "ai_chat_start",
  "ai_chat_lead_cta",
  "calculator_complete",
  "contact_click",
  "client_area_click",
  "plan_select",
]);

const UTM_KEYS = ["utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content"] as const;

let gaLoaded = false;

function gaAllowedHost(): boolean {
  return GA_HOSTS.includes(location.hostname) || new URLSearchParams(location.search).has("ga_debug");
}

function isInternal(): boolean {
  try {
    const q = new URLSearchParams(location.search).get("modira_internal");
    if (q === "1") localStorage.setItem("modira_internal", "1");
    if (q === "0") localStorage.removeItem("modira_internal");
    return localStorage.getItem("modira_internal") === "1";
  } catch {
    return false;
  }
}

function loadGa() {
  if (gaLoaded || !GA_ID || !gaAllowedHost()) return;
  gaLoaded = true;
  window[`ga-disable-${GA_ID}`] = false;
  window.gtag("consent", "update", { analytics_storage: "granted" });
  const s = document.createElement("script");
  s.async = true;
  s.id = "ga4-script";
  s.src = `https://www.googletagmanager.com/gtag/js?id=${encodeURIComponent(GA_ID)}`;
  document.head.appendChild(s);
  window.gtag("js", new Date());
  window.gtag("config", GA_ID, {
    anonymize_ip: true,
    allow_google_signals: false,
    allow_ad_personalization_signals: false,
    ...(isInternal() ? { traffic_type: "internal" } : {}),
    ...(new URLSearchParams(location.search).has("ga_debug") ? { debug_mode: true } : {}),
  });
}

function disableGa() {
  if (!GA_ID) return;
  window[`ga-disable-${GA_ID}`] = true;
  window.gtag?.("consent", "update", { analytics_storage: "denied" });
}

/* --- Identificadores para métricas propias (solo con consentimiento) ---- */

function randomId(prefix: string) {
  const c = globalThis.crypto;
  const id = c?.randomUUID ? c.randomUUID() : `${Date.now().toString(36)}${Math.random().toString(36).slice(2)}`;
  return `${prefix}_${id}`;
}

function anonId(): string {
  try {
    let v = localStorage.getItem("modira_anon_id");
    if (!v) {
      v = randomId("a");
      localStorage.setItem("modira_anon_id", v);
    }
    return v;
  } catch {
    return randomId("a");
  }
}

function sessionId(): string {
  try {
    let v = sessionStorage.getItem("modira_session_id");
    if (!v) {
      v = randomId("s");
      sessionStorage.setItem("modira_session_id", v);
    }
    return v;
  } catch {
    return randomId("s");
  }
}

/** Primer UTM de la sesión (atribución last-non-direct dentro de la sesión). */
function sessionUtm(): Partial<Record<(typeof UTM_KEYS)[number], string>> {
  try {
    const stored = sessionStorage.getItem("modira_utm");
    const q = new URLSearchParams(location.search);
    if (UTM_KEYS.some((k) => q.get(k))) {
      const utm: Record<string, string> = {};
      for (const k of UTM_KEYS) {
        const v = q.get(k);
        if (v) utm[k] = v.slice(0, 200);
      }
      sessionStorage.setItem("modira_utm", JSON.stringify(utm));
      return utm;
    }
    return stored ? JSON.parse(stored) : {};
  } catch {
    return {};
  }
}

function cleanPageUrl(): string {
  const u = new URL(location.href);
  const kept = new URLSearchParams();
  for (const [k, v] of u.searchParams) if ((UTM_KEYS as readonly string[]).includes(k) || k === "gclid") kept.set(k, v);
  const q = kept.toString();
  return `${u.origin}${u.pathname}${q ? `?${q}` : ""}`;
}

function sanitize(params: Params): Record<string, string | number | boolean> {
  const out: Record<string, string | number | boolean> = {};
  for (const [k, v] of Object.entries(params)) {
    if (v === undefined || v === null || v === "") continue;
    if (/mail|name|nombre|phone|telefono|message|mensaje/i.test(k)) continue; // defensa contra PII
    out[k] = typeof v === "string" ? v.slice(0, 100) : v;
  }
  return out;
}

function sendFirstParty(name: string, params: Record<string, string | number | boolean>) {
  if (!SUPABASE_URL || !SUPABASE_ANON_KEY) return;
  const body = JSON.stringify({
    type: "event",
    event_name: name,
    anonymous_id: anonId(),
    session_id: sessionId(),
    event_id: randomId("e").slice(0, 120),
    page_url: cleanPageUrl(),
    referrer_url: document.referrer || undefined,
    ...sessionUtm(),
    metadata: params,
    consent: { analytics: true, marketing: false },
  });
  fetch(`${SUPABASE_URL}/functions/v1/web-tracking`, {
    method: "POST",
    keepalive: true,
    headers: { "Content-Type": "application/json", apikey: SUPABASE_ANON_KEY, Authorization: `Bearer ${SUPABASE_ANON_KEY}` },
    body,
  }).catch(() => undefined);
}

/** Envía un evento. Sin consentimiento analítico no hace nada (ni se encola). */
export function track(name: string, params: Params = {}) {
  if (!hasAnalyticsConsent()) return;
  const clean = sanitize({ ...params, page_path: location.pathname });
  if (gaLoaded && GA_ID) window.gtag("event", name, clean);
  if (KEY_EVENTS.has(name)) sendFirstParty(name, clean);
  if (import.meta.env.DEV) console.debug("[track]", name, clean);
}

/** Delegación de clics: data-track="evento" + data-track-*="valor". */
function bindClickTracking() {
  document.addEventListener(
    "click",
    (e) => {
      const el = (e.target as Element | null)?.closest<HTMLElement>("a, button, [data-track]");
      if (!el) return;
      const explicit = el.closest<HTMLElement>("[data-track]");
      if (explicit) {
        const params: Params = {};
        for (const [k, v] of Object.entries(explicit.dataset)) {
          if (k.startsWith("track") && k !== "track") {
            const key = k.slice(5).replace(/^[A-Z]/, (m) => m.toLowerCase()).replace(/[A-Z]/g, (m) => `_${m.toLowerCase()}`);
            params[key] = v;
          }
        }
        track(explicit.dataset.track!, params);
        return;
      }
      if (el instanceof HTMLAnchorElement) {
        const href = el.getAttribute("href") ?? "";
        if (href.startsWith("mailto:")) track("contact_click", { method: "email" });
        else if (href.startsWith("tel:")) track("contact_click", { method: "phone" });
        else if (/wa\.me|whatsapp/.test(href)) track("contact_click", { method: "whatsapp" });
        else if (/linkedin\.com/.test(href)) track("contact_click", { method: "linkedin" });
        else if (/instagram\.com/.test(href)) track("contact_click", { method: "instagram" });
      }
    },
    { capture: true },
  );
}

/** Abandono de formulario: si se empezó y no se envió al salir de la página. Solo nombres de campo, nunca valores. */
export function watchFormAbandon(form: HTMLFormElement, formId: string, isDone: () => boolean) {
  let started = false;
  let lastField = "";
  const touched = new Set<string>();
  form.addEventListener("focusin", (e) => {
    const t = e.target as HTMLInputElement;
    if (!t?.name || t.name === "website") return;
    if (!started) {
      started = true;
      track("form_start", { form_id: formId });
    }
    lastField = t.name;
  });
  form.addEventListener("change", (e) => {
    const t = e.target as HTMLInputElement;
    if (t?.name) touched.add(t.name);
  });
  const onLeave = () => {
    if (started && !isDone()) {
      track("form_abandon", { form_id: formId, last_field: lastField, fields_completed: touched.size });
      started = false;
    }
  };
  window.addEventListener("pagehide", onLeave);
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "hidden") onLeave();
  });
}

/** Arranque: aplica el consentimiento actual y escucha cambios. */
export function initAnalytics() {
  if (hasAnalyticsConsent()) loadGa();
  window.addEventListener(CONSENT_EVENT, (e) => {
    const state = (e as CustomEvent<ConsentState>).detail;
    if (state.analytics) loadGa();
    else disableGa();
  });
  bindClickTracking();
}
