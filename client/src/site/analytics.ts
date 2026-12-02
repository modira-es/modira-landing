/*
 * Medición de la web pública (GA4).
 *
 * Reglas:
 *  - Ningún evento sale del navegador sin consentimiento analítico.
 *    No se encola nada antes del consentimiento (evita enviar eventos
 *    previos si el usuario acepta más tarde).
 *  - GA4 se carga desde CookieBanner.tsx; aquí solo se emiten eventos.
 *  - Las páginas vistas las registra GA4 (send_page_view + medición
 *    mejorada de cambios de historial). No se envía page_view manual para
 *    no duplicar.
 *
 * Nomenclatura (snake_case, eventos recomendados de GA4 cuando existen):
 *   generate_lead       Solicitud de auditoría registrada (conversión).
 *   audit_form_start    Primera interacción con el formulario de auditoría.
 *   audit_form_error    Error de validación o de envío (param: error_type).
 *   cta_click           Clic en una llamada a la acción (cta_id, cta_location).
 *   contact_click       Clic en email de contacto (method).
 *   social_click        Clic en red social (network).
 *   client_access_click Clic en «Acceso clientes».
 *   plan_interest       Interés en un plan de Modira Care (plan_name).
 *   faq_open            Apertura de una pregunta frecuente (faq_question).
 */

export type AnalyticsEvent =
  | "generate_lead"
  | "audit_form_start"
  | "audit_form_error"
  | "cta_click"
  | "contact_click"
  | "social_click"
  | "client_access_click"
  | "plan_interest"
  | "faq_open";

type Params = Record<string, string | number | boolean | undefined>;

export function hasAnalyticsConsent(): boolean {
  try {
    const raw = localStorage.getItem("cookiePreferences");
    if (!raw) return false;
    const parsed = JSON.parse(raw) as { analytics?: boolean };
    return parsed.analytics === true;
  } catch {
    return false;
  }
}

export function track(event: AnalyticsEvent, params: Params = {}) {
  if (typeof window === "undefined") return;
  if (!hasAnalyticsConsent()) return;
  if (typeof window.gtag !== "function") return;

  const clean: Params = {};
  for (const [k, v] of Object.entries(params)) {
    if (v === undefined) continue;
    clean[k] = typeof v === "string" ? v.slice(0, 100) : v;
  }
  window.gtag("event", event, clean);
}

/*
 * Delegación de clics: cualquier elemento con data-track="<evento>"
 * emite ese evento con sus atributos data-track-* como parámetros.
 * Además se detectan automáticamente mailto: y redes sociales.
 */
let installed = false;

export function installClickTracking() {
  if (installed || typeof document === "undefined") return;
  installed = true;

  document.addEventListener(
    "click",
    (e) => {
      const target = e.target as Element | null;
      const el = target?.closest?.("a, button") as HTMLElement | null;
      if (!el) return;

      const explicit = el.getAttribute("data-track") as AnalyticsEvent | null;
      if (explicit) {
        const params: Params = { page_path: location.pathname };
        for (const attr of Array.from(el.attributes)) {
          if (attr.name.startsWith("data-track-")) {
            params[attr.name.slice(11).replace(/-/g, "_")] = attr.value;
          }
        }
        track(explicit, params);
        return;
      }

      const href = el.getAttribute("href") ?? "";
      if (href.startsWith("mailto:")) {
        track("contact_click", { method: "email", page_path: location.pathname });
      } else if (/instagram\.com/.test(href)) {
        track("social_click", { network: "instagram", page_path: location.pathname });
      } else if (/linkedin\.com/.test(href)) {
        track("social_click", { network: "linkedin", page_path: location.pathname });
      }
    },
    { capture: true }
  );
}
