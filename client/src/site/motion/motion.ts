/*
 * Capa de movimiento de la landing (06-MOTION).
 *
 *  - Un único escuchador de scroll, pasivo y limitado a un fotograma. Escribe
 *    --scroll en <html> solo si el navegador no tiene animation-timeline, y
 *    reparte la lectura a los suscriptores (conducto y cabecera).
 *  - Dos IntersectionObserver en toda la página: apariciones al 12 % y datos
 *    (cifras y barras) al 25 %. Una sola vez cada elemento.
 *  - Un único bucle requestAnimationFrame para todos los contadores, que se
 *    detiene solo cuando no queda ninguno.
 *
 * Sin librerías de animación.
 */

type ScrollSub = (y: number, progress: number) => void;

const subs = new Set<ScrollSub>();
let listening = false;
let ticking = false;
let lastY = 0;
let lastP = 0;

export const supportsScrollTimeline =
  typeof CSS !== "undefined" && typeof CSS.supports === "function" && CSS.supports("animation-timeline: scroll()");

export function prefersReducedMotion() {
  return typeof window !== "undefined" && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
}

function read() {
  ticking = false;
  const y = window.scrollY;
  const max = document.documentElement.scrollHeight - window.innerHeight;
  const p = max > 0 ? Math.min(Math.max(y / max, 0), 1) : 0;
  lastY = y;
  lastP = p;
  if (!supportsScrollTimeline) document.documentElement.style.setProperty("--scroll", p.toFixed(4));
  subs.forEach((fn) => fn(y, p));
}

function onScroll() {
  if (ticking) return;
  ticking = true;
  requestAnimationFrame(read);
}

/** Suscribe una función al único lector de scroll. Devuelve la baja. */
export function onScrollFrame(fn: ScrollSub) {
  subs.add(fn);
  if (!listening) {
    listening = true;
    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", onScroll, { passive: true });
  }
  fn(lastY, lastP);
  return () => {
    subs.delete(fn);
  };
}

/** Fuerza una lectura (tras navegar o cambiar la altura de la página). */
export function refreshScroll() {
  if (typeof window === "undefined") return;
  onScroll();
}

/* --------------------------------------------------------------------------
 * Contadores
 * ------------------------------------------------------------------------ */

const FORMATS: Record<string, Intl.NumberFormat> = {};
function fmt(kind: string) {
  if (!FORMATS[kind]) {
    FORMATS[kind] =
      kind === "currency"
        ? new Intl.NumberFormat("es-ES", { style: "currency", currency: "EUR", maximumFractionDigits: 0 })
        : kind === "percent"
          ? new Intl.NumberFormat("es-ES", { style: "percent", maximumFractionDigits: 1 })
          : new Intl.NumberFormat("es-ES", { maximumFractionDigits: 0, useGrouping: "min2" as never });
  }
  return FORMATS[kind];
}

interface CountItem {
  el: HTMLElement;
  to: number;
  t0: number;
  dur: number;
  f: Intl.NumberFormat;
  suffix: string;
  final: string;
}

const counting: CountItem[] = [];
let countLoop = 0;

function tick(now: number) {
  for (let i = counting.length - 1; i >= 0; i--) {
    const it = counting[i];
    const k = Math.min(Math.max((now - it.t0) / it.dur, 0), 1);
    const e = 1 - Math.pow(1 - k, 4); // aproximación de expoOut
    if (k === 1) {
      it.el.textContent = it.final;
      counting.splice(i, 1);
    } else {
      it.el.textContent = it.f.format(Math.round(it.to * e)) + it.suffix;
    }
  }
  countLoop = counting.length ? requestAnimationFrame(tick) : 0;
}

function startCount(el: HTMLElement, delay: number) {
  const to = Number(el.dataset.countTo);
  if (!Number.isFinite(to)) return;
  const final = el.textContent ?? "";
  // Reserva el ancho del valor final antes de empezar: nada se mueve de sitio.
  el.style.setProperty("--count-width", `${el.getBoundingClientRect().width}px`);
  const digits = String(Math.abs(Math.round(to))).length;
  const dur = Number(el.dataset.countDuration) || (digits >= 4 ? 900 : 750);
  const f = fmt(el.dataset.countFormat ?? "integer");
  const suffix = el.dataset.countSuffix ?? "";
  el.textContent = f.format(0) + suffix;
  counting.push({ el, to, t0: performance.now() + delay, dur: Math.min(dur, 1100), f, suffix, final });
  if (!countLoop) countLoop = requestAnimationFrame(tick);
}

/* --------------------------------------------------------------------------
 * Observadores
 * ------------------------------------------------------------------------ */

let revealIO: IntersectionObserver | null = null;
let dataIO: IntersectionObserver | null = null;

function ensureObservers() {
  if (revealIO || typeof IntersectionObserver === "undefined") return;
  revealIO = new IntersectionObserver(
    (entries) => {
      for (const e of entries) {
        if (!e.isIntersecting) continue;
        e.target.classList.add("is-in");
        revealIO!.unobserve(e.target);
      }
    },
    { threshold: 0.12, rootMargin: "0px 0px -8% 0px" }
  );
  dataIO = new IntersectionObserver(
    (entries) => {
      for (const e of entries) {
        if (!e.isIntersecting) continue;
        const el = e.target as HTMLElement;
        dataIO!.unobserve(el);
        el.classList.add("is-in");
        // El dato se carga 120 ms después de que su bloque haya aparecido.
        if (el.dataset.countTo) startCount(el, 120 + Number(el.dataset.countDelay ?? 0));
      }
    },
    { threshold: 0.25 }
  );
}

/**
 * Registra las apariciones, cifras y barras de un subárbol. Se llama al montar
 * cada página. Lo que ya está dentro de la pantalla al cargar aparece sin
 * esperar al scroll.
 */
export function scanMotion(root: ParentNode = document) {
  if (typeof window === "undefined") return;
  const reduce = prefersReducedMotion();
  const reveals = root.querySelectorAll<HTMLElement>(".reveal:not(.is-in)");
  const data = root.querySelectorAll<HTMLElement>("[data-count-to]:not(.is-in), .bar[data-bar]:not(.is-in)");

  if (reduce || typeof IntersectionObserver === "undefined") {
    reveals.forEach((el) => el.classList.add("is-in"));
    data.forEach((el) => el.classList.add("is-in"));
    return;
  }
  ensureObservers();
  reveals.forEach((el) => revealIO!.observe(el));
  data.forEach((el) => dataIO!.observe(el));
}

/** Marca un subárbol entero como visible (p. ej. al desmontar el 3D). */
export function revealAll(root: ParentNode = document) {
  root.querySelectorAll<HTMLElement>(".reveal").forEach((el) => el.classList.add("is-in"));
}
