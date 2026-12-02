import { useCallback, useEffect, useId, useRef, useState } from "react";
import { X } from "lucide-react";
import { Link } from "wouter";
import { rpc } from "@/lib/publicApi";
import { cn } from "@/lib/utils";

/*
 * ============================================================
 * MODIRA — CONSENTIMIENTO DE COOKIES
 * ============================================================
 *
 * Conserva la integración existente:
 *  - Google Consent Mode v2: todo denegado por defecto.
 *  - GA4 (VITE_GA_MEASUREMENT_ID) solo se carga tras consentimiento.
 *  - Registro de la decisión en Supabase: RPC record_cookie_consent.
 *  - Preferencias en localStorage["cookiePreferences"].
 *
 * Mejoras (auditoría 30/11/2026, Guía de cookies AEPD 2023):
 *  - Enlace a la Política de Cookies en la primera capa.
 *  - Aceptar y Rechazar con el mismo peso visual.
 *  - Caducidad del consentimiento a los 24 meses (se vuelve a preguntar).
 *  - Al retirar el consentimiento se eliminan las cookies _ga existentes.
 *  - Panel de configuración accesible: role="dialog", Escape, foco.
 *  - openCookieSettings() para reabrir el panel desde el pie de página.
 */

type CookiePreferences = {
  essential: true;
  analytics: boolean;
  policyVersion: string;
  /** ISO 8601 de la decisión; ausente en decisiones anteriores al 30/11/2026 */
  decidedAt?: string;
};

const COOKIE_PREFERENCES_KEY = "cookiePreferences";
const OPEN_EVENT = "modira:open-cookie-settings";

/*
 * Debe coincidir con la versión vigente utilizada por la RPC
 * record_cookie_consent() en Supabase. Si se publica una nueva versión
 * que requiera renovar el consentimiento, cambiar este valor.
 */
const COOKIE_POLICY_VERSION = "2026-09";

/** 24 meses (Guía AEPD 3.2.8). */
const CONSENT_MAX_AGE_MS = 1000 * 60 * 60 * 24 * 730;

const DEFAULT_PREFERENCES: CookiePreferences = {
  essential: true,
  analytics: false,
  policyVersion: COOKIE_POLICY_VERSION,
};

declare global {
  interface Window {
    dataLayer: unknown[];
    gtag: (...args: unknown[]) => void;
    [key: `ga-disable-${string}`]: boolean | undefined;
  }
}

export function openCookieSettings() {
  window.dispatchEvent(new Event(OPEN_EVENT));
}

/* ============================ GOOGLE ANALYTICS ============================ */

function getGoogleAnalyticsId(): string | null {
  const measurementId = import.meta.env.VITE_GA_MEASUREMENT_ID;
  if (!measurementId || typeof measurementId !== "string" || measurementId.startsWith("%")) {
    return null;
  }
  return measurementId.trim() || null;
}

/** Crea dataLayer + gtag sin cargar todavía Google Analytics. */
function initializeGoogleTag() {
  window.dataLayer = window.dataLayer || [];
  if (!window.gtag) {
    window.gtag = function () {
      // eslint-disable-next-line prefer-rest-params
      window.dataLayer.push(arguments);
    } as (...args: unknown[]) => void;
  }
}

/** Todo lo opcional comienza denegado. */
function setDefaultConsent() {
  initializeGoogleTag();
  window.gtag("consent", "default", {
    analytics_storage: "denied",
    ad_storage: "denied",
    ad_user_data: "denied",
    ad_personalization: "denied",
  });
}

function updateGoogleConsent(analyticsGranted: boolean) {
  initializeGoogleTag();
  window.gtag("consent", "update", {
    analytics_storage: analyticsGranted ? "granted" : "denied",
    // Modira no utiliza Google Ads ni remarketing.
    ad_storage: "denied",
    ad_user_data: "denied",
    ad_personalization: "denied",
  });
  const measurementId = getGoogleAnalyticsId();
  if (measurementId) window[`ga-disable-${measurementId}`] = !analyticsGranted;
}

/** Elimina las cookies propias de GA4 (_ga, _ga_<id>) al retirar el consentimiento. */
function deleteAnalyticsCookies() {
  const host = location.hostname;
  const domains = ["", host, `.${host}`, `.${host.replace(/^www\./, "")}`];
  document.cookie
    .split(";")
    .map((c) => c.split("=")[0].trim())
    .filter((name) => name === "_ga" || name.startsWith("_ga_") || name === "_gid")
    .forEach((name) => {
      for (const d of domains) {
        document.cookie = `${name}=; Max-Age=0; path=/${d ? `; domain=${d}` : ""}`;
      }
    });
}

/** Solo se ejecuta después de que exista consentimiento analítico. */
function loadGoogleAnalytics() {
  const measurementId = getGoogleAnalyticsId();
  if (!measurementId) {
    console.error("[MODIRA GA4] No se ha encontrado VITE_GA_MEASUREMENT_ID.");
    return;
  }
  initializeGoogleTag();

  const grant = () => {
    window.gtag("consent", "update", {
      analytics_storage: "granted",
      ad_storage: "denied",
      ad_user_data: "denied",
      ad_personalization: "denied",
    });
    window[`ga-disable-${measurementId}`] = false;
  };

  // Evitar duplicar la etiqueta.
  if (document.getElementById("google-analytics-script")) {
    grant();
    window.gtag("config", measurementId, { send_page_view: true });
    return;
  }

  window.gtag("js", new Date());
  grant();
  window.gtag("config", measurementId, { send_page_view: true });

  const script = document.createElement("script");
  script.id = "google-analytics-script";
  script.async = true;
  script.src = `https://www.googletagmanager.com/gtag/js?id=${encodeURIComponent(measurementId)}`;
  script.onerror = () => console.error("[MODIRA GA4] Error al cargar el script.");
  document.head.appendChild(script);
}

/*
 * Registra la decisión en Supabase mediante la RPC pública
 * record_cookie_consent(boolean). El servidor fija UUID, fecha y versión.
 * Un error no bloquea el banner.
 */
async function recordCookieConsent(analytics: boolean) {
  const { error } = await rpc("record_cookie_consent", { p_analytics: analytics });
  if (error) console.error("No se pudo registrar el consentimiento de cookies.", error.message);
}

function readStoredPreferences(): CookiePreferences | null {
  const raw = localStorage.getItem(COOKIE_PREFERENCES_KEY);
  if (!raw) return null;
  const parsed = JSON.parse(raw) as Partial<CookiePreferences>;
  if (parsed?.policyVersion !== COOKIE_POLICY_VERSION) return null;

  // Decisiones antiguas sin fecha: se conservan, y la fecha se fija ahora
  // para que caduquen dentro de 24 meses.
  const decidedAt = parsed.decidedAt ?? new Date().toISOString();
  if (Date.now() - new Date(decidedAt).getTime() > CONSENT_MAX_AGE_MS) return null;

  const normalized: CookiePreferences = {
    essential: true,
    analytics: parsed.analytics === true,
    policyVersion: COOKIE_POLICY_VERSION,
    decidedAt,
  };
  if (!parsed.decidedAt) {
    localStorage.setItem(COOKIE_PREFERENCES_KEY, JSON.stringify(normalized));
  }
  return normalized;
}

/* ================================ COMPONENTE ================================ */

export default function CookieBanner() {
  const [ready, setReady] = useState(false);
  const [showBanner, setShowBanner] = useState(false);
  const [showSettings, setShowSettings] = useState(false);
  const [preferences, setPreferences] = useState<CookiePreferences>(DEFAULT_PREFERENCES);
  const [draftAnalytics, setDraftAnalytics] = useState(false);
  const dialogRef = useRef<HTMLDivElement>(null);
  const bannerRef = useRef<HTMLElement>(null);
  const returnFocusRef = useRef<HTMLElement | null>(null);
  const titleId = useId();
  const descId = useId();

  useEffect(() => {
    setDefaultConsent();
    try {
      const stored = readStoredPreferences();
      if (!stored) {
        setPreferences(DEFAULT_PREFERENCES);
        setShowBanner(true);
        updateGoogleConsent(false);
      } else {
        setPreferences(stored);
        updateGoogleConsent(stored.analytics);
        if (stored.analytics) loadGoogleAnalytics();
      }
    } catch (error) {
      console.error("No se pudieron cargar las preferencias de cookies.", error);
      setPreferences(DEFAULT_PREFERENCES);
      setShowBanner(true);
      updateGoogleConsent(false);
    }
    setReady(true);
  }, []);

  // Mientras el aviso está visible, reservamos su altura al final de la página
  // y en el scroll de foco: ningún control enfocado queda debajo (WCAG 2.4.11).
  useEffect(() => {
    const el = bannerRef.current;
    const root = document.documentElement;
    if (!showBanner || showSettings || !el) return;
    const apply = () => {
      const h = `${el.offsetHeight}px`;
      root.style.scrollPaddingBottom = h;
      document.body.style.paddingBottom = h;
    };
    apply();
    const ro = new ResizeObserver(apply);
    ro.observe(el);
    return () => {
      ro.disconnect();
      root.style.scrollPaddingBottom = "";
      document.body.style.paddingBottom = "";
    };
  }, [showBanner, showSettings]);

  const openSettings = useCallback(() => {
    returnFocusRef.current = document.activeElement as HTMLElement | null;
    setDraftAnalytics(preferences.analytics);
    setShowSettings(true);
  }, [preferences.analytics]);

  useEffect(() => {
    window.addEventListener(OPEN_EVENT, openSettings);
    return () => window.removeEventListener(OPEN_EVENT, openSettings);
  }, [openSettings]);

  const closeSettings = useCallback(() => {
    setShowSettings(false);
    requestAnimationFrame(() => returnFocusRef.current?.focus?.());
  }, []);

  // Foco y teclado del panel de configuración.
  useEffect(() => {
    if (!showSettings) return;
    const dialog = dialogRef.current;
    dialog?.querySelector<HTMLElement>("input, button")?.focus();
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        e.preventDefault();
        closeSettings();
        return;
      }
      if (e.key !== "Tab" || !dialog) return;
      const items = Array.from(
        dialog.querySelectorAll<HTMLElement>("a[href], button:not([disabled]), input:not([disabled])")
      );
      if (!items.length) return;
      const first = items[0];
      const last = items[items.length - 1];
      if (e.shiftKey && document.activeElement === first) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && document.activeElement === last) {
        e.preventDefault();
        first.focus();
      }
    };
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [showSettings, closeSettings]);

  const savePreferences = (analytics: boolean) => {
    const normalized: CookiePreferences = {
      essential: true,
      analytics,
      policyVersion: COOKIE_POLICY_VERSION,
      decidedAt: new Date().toISOString(),
    };
    try {
      localStorage.setItem(COOKIE_PREFERENCES_KEY, JSON.stringify(normalized));
    } catch (error) {
      console.error("No se pudieron guardar las preferencias de cookies.", error);
    }
    const wasGranted = preferences.analytics;
    setPreferences(normalized);
    updateGoogleConsent(analytics);
    if (analytics) loadGoogleAnalytics();
    else if (wasGranted) deleteAnalyticsCookies();
    void recordCookieConsent(analytics);
    setShowBanner(false);
    if (showSettings) closeSettings();
  };

  if (!ready) return null;

  // Aceptar y rechazar con el mismo peso visual (RGPD): los tres son secundarios.
  const choiceBtn = "btn btn-secondary px-3 text-[15px] sm:px-5";
  const equalBtn = choiceBtn;

  return (
    <>
      {/* Retirada o cambio del consentimiento: enlace «Configurar cookies» del pie,
          presente en todas las páginas (openCookieSettings). */}

      {showBanner && !showSettings ? (
        <section
          ref={bannerRef}
          aria-labelledby={titleId}
          aria-describedby={descId}
          className="fixed inset-x-0 bottom-0 z-[60] border-t border-line-strong bg-ground-deep text-fg"
        >
          <div className="container-l flex flex-col gap-3 py-3 md:flex-row md:items-center md:justify-between md:gap-8">
            <p id={descId} className="text-sm leading-snug text-ink-2">
              <span id={titleId} className="font-semibold text-fg">
                Cookies.{" "}
              </span>
              Usamos las necesarias para que la web funcione y, si aceptas, Google Analytics para
              medir su uso. Puedes cambiarlo en «Configurar cookies», al pie.{" "}
              <Link href="/politica-cookies" className="link link-underlined font-semibold">
                Política de cookies
              </Link>
            </p>
            <div className="grid shrink-0 grid-cols-3 gap-2">
              <button type="button" onClick={() => savePreferences(false)} className={equalBtn}>
                Rechazar
              </button>
              <button type="button" onClick={() => savePreferences(true)} className={equalBtn}>
                Aceptar
              </button>
              <button
                type="button"
                onClick={openSettings}
                className={choiceBtn}
              >
                Configurar
              </button>
            </div>
          </div>
        </section>
      ) : null}

      {showSettings ? (
        <div className="fixed inset-0 z-[70] flex items-end justify-center bg-[rgba(2,8,20,0.72)] p-3 sm:items-center sm:p-6">
          <div
            ref={dialogRef}
            role="dialog"
            aria-modal="true"
            aria-labelledby={`${titleId}-s`}
            className="max-h-[90vh] w-full max-w-xl overflow-y-auto rounded-lg bg-surface text-fg border border-line shadow-[0_18px_48px_rgba(0,0,0,0.45)]"
          >
            <div className="flex items-center justify-between border-b border-line-subtle px-6 py-4">
              <h2 id={`${titleId}-s`} className="text-lg font-semibold">
                Configurar cookies
              </h2>
              <button
                type="button"
                onClick={closeSettings}
                aria-label="Cerrar sin guardar"
                className="inline-flex size-11 items-center justify-center rounded-md text-ink-3 hover:bg-glass-strong hover:text-fg"
              >
                <X aria-hidden className="size-5" strokeWidth={1.75} />
              </button>
            </div>

            <div className="space-y-3 p-6">
              <div className="flex items-start justify-between gap-4 rounded-md border border-line-subtle p-4">
                <div>
                  <h3 className="font-semibold">Necesarias</h3>
                  <p className="mt-1 text-sm leading-relaxed text-ink-2">
                    Permiten el funcionamiento básico, la seguridad y recordar tu elección de cookies.
                    No pueden desactivarse.
                  </p>
                </div>
                <span className="mt-0.5 shrink-0 rounded-sm bg-success-bg px-2 py-0.5 text-xs font-semibold text-success">
                  Siempre activas
                </span>
              </div>

              <label className="flex cursor-pointer items-start justify-between gap-4 rounded-md border border-line-subtle p-4">
                <span>
                  <span className="block font-semibold">Analítica (Google Analytics)</span>
                  <span className="mt-1 block text-sm leading-relaxed text-ink-2">
                    Información estadística sobre el uso de la web para analizarla y mejorarla. Solo
                    se activa con tu consentimiento.
                  </span>
                </span>
                <input
                  type="checkbox"
                  checked={draftAnalytics}
                  onChange={(e) => setDraftAnalytics(e.target.checked)}
                  className="mt-1 size-5 shrink-0 cursor-pointer accent-[#E09A4F]"
                />
              </label>

              <p className="text-sm text-ink-3">
                Consulta la{" "}
                <Link href="/politica-cookies" className="link link-underlined font-semibold">
                  Política de cookies
                </Link>
                .
              </p>
            </div>

            <div className="flex flex-wrap gap-2 border-t border-line-subtle bg-surface-2 px-6 py-4">
              <button type="button" onClick={() => savePreferences(false)} className={equalBtn}>
                Rechazar todas
              </button>
              <button type="button" onClick={() => savePreferences(true)} className={equalBtn}>
                Aceptar todas
              </button>
              <button
                type="button"
                onClick={() => savePreferences(draftAnalytics)}
                className={choiceBtn}
              >
                Guardar selección
              </button>
            </div>
          </div>
        </div>
      ) : null}
    </>
  );
}
