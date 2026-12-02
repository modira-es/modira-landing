import { Link } from "wouter";
import { openCookieSettings } from "@/components/CookieBanner";
import { MAIN_NAV, SECONDARY_NAV, SITE } from "../content";
import { Logo } from "./Logo";

/*
 * Pie (03-PAGE/COPY.md § Pie). Fondo ground.deep. Cada página cierra con su
 * propia llamada a la acción; el pie solo navega y da los legales.
 */

const LEGAL = [
  { href: "/aviso-legal", label: "Aviso legal" },
  { href: "/politica-privacidad", label: "Privacidad" },
  { href: "/politica-cookies", label: "Cookies" },
  { href: "/terminos", label: "Términos" },
  { href: "/condiciones-auditoria-gratuita", label: "Condiciones de la auditoría" },
];

export function SiteFooter() {
  const year = new Date().getFullYear();
  return (
    <footer className="relative z-10 border-t border-line-subtle bg-ground-deep" data-zone-end>
      <div className="container-l grid gap-12 pb-10 pt-16 md:pt-20">
        <div className="grid gap-10 sm:grid-cols-2 lg:grid-cols-[minmax(0,1.4fr)_repeat(3,minmax(0,1fr))]">
          <div className="grid content-start gap-5">
            <Logo size={30} className="-ml-1 w-fit px-1" />
            <p className="t-body-sm max-w-[34ch] text-fg-muted">
              Automatización de procesos, software y mantenimiento para empresas. Villaviciosa de Odón, Madrid.
            </p>
            <a href={`mailto:${SITE.email}`} className="link t-body w-fit font-semibold">
              {SITE.email}
            </a>
          </div>

          <nav aria-label="Servicios">
            <h2 className="t-label text-fg-muted">Servicios</h2>
            <ul className="mt-4 grid gap-1">
              {MAIN_NAV.map((l) => (
                <li key={l.href}>
                  <Link href={l.href} className="inline-flex min-h-11 items-center text-fg-2 transition-colors duration-[120ms] hover:text-fg">
                    {l.label}
                  </Link>
                </li>
              ))}
              <li>
                <Link href="/servicios" className="inline-flex min-h-11 items-center text-fg-2 transition-colors duration-[120ms] hover:text-fg">
                  Todos los servicios
                </Link>
              </li>
            </ul>
          </nav>

          <nav aria-label="Modira">
            <h2 className="t-label text-fg-muted">Modira</h2>
            <ul className="mt-4 grid gap-1">
              {SECONDARY_NAV.map((l) => (
                <li key={l.href}>
                  <Link href={l.href} className="inline-flex min-h-11 items-center text-fg-2 transition-colors duration-[120ms] hover:text-fg">
                    {l.label}
                  </Link>
                </li>
              ))}
              <li>
                <Link href="/auditoria-gratuita" className="inline-flex min-h-11 items-center text-fg-2 transition-colors duration-[120ms] hover:text-fg">
                  Auditoría gratuita
                </Link>
              </li>
              <li>
                <Link href={SITE.clientAccess} className="inline-flex min-h-11 items-center text-fg-2 transition-colors duration-[120ms] hover:text-fg" data-track="client_access_click" data-track-cta-location="footer">
                  Área de cliente
                </Link>
              </li>
            </ul>
          </nav>

          <nav aria-label="Legal">
            <h2 className="t-label text-fg-muted">Legal</h2>
            <ul className="mt-4 grid gap-1">
              {LEGAL.map((l) => (
                <li key={l.href}>
                  <Link href={l.href} className="inline-flex min-h-11 items-center text-fg-2 transition-colors duration-[120ms] hover:text-fg">
                    {l.label}
                  </Link>
                </li>
              ))}
              <li>
                <button
                  type="button"
                  onClick={openCookieSettings}
                  className="inline-flex min-h-11 items-center text-left text-fg-2 transition-colors duration-[120ms] hover:text-fg"
                >
                  Configurar cookies
                </button>
              </li>
            </ul>
          </nav>
        </div>

        <div className="flex flex-col gap-4 border-t border-line-subtle pt-6 sm:flex-row sm:items-center sm:justify-between">
          <p className="t-caption text-fg-muted">
            © {year} Modira · {SITE.legalName}
          </p>
          <ul className="flex gap-2" aria-label="Redes sociales">
            <li>
              <a href={SITE.linkedin} target="_blank" rel="noopener noreferrer" className="icon-btn" aria-label="Modira en LinkedIn (se abre en una pestaña nueva)">
                <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.75} strokeLinecap="round" strokeLinejoin="round" className="size-5">
                  <rect x="3" y="3" width="18" height="18" rx="3" />
                  <path d="M8 10.5V16M8 7.5v.01M12 16v-3.2c0-1.4 1-2.3 2.2-2.3s2 .9 2 2.3V16M12 10.5V16" />
                </svg>
              </a>
            </li>
            <li>
              <a href={SITE.instagram} target="_blank" rel="noopener noreferrer" className="icon-btn" aria-label="Modira en Instagram (se abre en una pestaña nueva)">
                <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.75} strokeLinecap="round" strokeLinejoin="round" className="size-5">
                  <rect x="3" y="3" width="18" height="18" rx="5" />
                  <circle cx="12" cy="12" r="4" />
                  <path d="M17.5 6.5v.01" />
                </svg>
              </a>
            </li>
          </ul>
        </div>
      </div>
    </footer>
  );
}
