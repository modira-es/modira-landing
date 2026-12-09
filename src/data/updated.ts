/**
 * Fecha del último cambio de CONTENIDO de cada página (no de la cabecera, el
 * pie ni el estilo). La usan el sitemap (lastmod) y la línea «Actualizado: mes
 * año» de servicios, sectores y precios, para que nunca se contradigan.
 * Al cambiar el texto de una página, actualiza su fecha aquí.
 */
import { SECTORS, SERVICES } from "./site";

const STATIC_UPDATED: Record<string, string> = {
  "/": "2026-12-08",
  "/servicios": "2026-12-08",
  "/sectores": "2026-12-08",
  "/precios": "2026-12-08",
  "/como-trabajamos": "2026-12-02",
  "/contacto": "2026-12-02",
  "/diagnostico": "2026-12-02",
  "/recursos/calculadora-de-ahorro": "2026-12-02",
};

export const PAGE_UPDATED: Record<string, string> = {
  ...STATIC_UPDATED,
  ...Object.fromEntries(SERVICES.map((s) => [`/servicios/${s.slug}`, s.updated])),
  ...Object.fromEntries(SECTORS.map((s) => [`/sectores/${s.slug}`, s.updated])),
};

const MONTH = new Intl.DateTimeFormat("es-ES", { month: "long", year: "numeric", timeZone: "Europe/Madrid" });

/** «diciembre de 2026» para la línea visible, o null si la página no tiene fecha. */
export function updatedLabel(path: string): { iso: string; text: string } | null {
  const iso = PAGE_UPDATED[path];
  if (!iso) return null;
  return { iso, text: MONTH.format(new Date(`${iso}T12:00:00Z`)) };
}
