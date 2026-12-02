import { useEffect, useRef, useState } from "react";
import { Link, useLocation } from "wouter";
import { cn } from "@/lib/utils";
import { onScrollFrame } from "../motion/motion";
import { isMuted, onMutedChange, setMuted } from "../soundPref";
import { MAIN_NAV, SECONDARY_NAV, SITE } from "../content";
import { ButtonLink } from "./Button";
import { Logo } from "./Logo";

/*
 * Cabecera (PAGE_STRUCTURE § 4 · COMPONENT_MOTION § 8–9).
 * 72 px, borde inferior line.subtle. Se oculta al bajar (pasados 120 px) y
 * vuelve al subir 24 px seguidos; nunca tapa un elemento con foco.
 * Por debajo de 768 px: logotipo, botón cobre y menú a pantalla completa.
 */

function isActive(location: string, href: string) {
  return location === href || location.startsWith(`${href}/`);
}

function SoundToggle({ className }: { className?: string }) {
  const [muted, setLocal] = useState(false);
  useEffect(() => {
    setLocal(isMuted());
    return onMutedChange(setLocal);
  }, []);
  return (
    <button
      type="button"
      className={cn("icon-btn sound-toggle", className)}
      aria-pressed={muted}
      aria-label={muted ? "Activar el sonido de la escena" : "Silenciar el sonido de la escena"}
      onClick={() => setMuted(!muted)}
    >
      <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.75} strokeLinecap="round" strokeLinejoin="round" className="size-5">
        <path d="M11 5 6 9H3v6h3l5 4V5Z" />
        {muted ? <path d="m22 9-6 6M16 9l6 6" /> : <path d="M15.5 8.5a5 5 0 0 1 0 7M18.5 5.5a9 9 0 0 1 0 13" />}
      </svg>
    </button>
  );
}

export function SiteHeader() {
  const [location] = useLocation();
  const [open, setOpen] = useState(false);
  const headerRef = useRef<HTMLElement>(null);
  const panelRef = useRef<HTMLDivElement>(null);
  const menuBtnRef = useRef<HTMLButtonElement>(null);
  const isHome = location === "/";

  /* Ocultar al bajar, mostrar al subir: con umbrales para no parpadear. */
  useEffect(() => {
    let last = window.scrollY;
    let upRun = 0;
    let hidden = false;
    const set = (v: boolean) => {
      if (v === hidden) return;
      hidden = v;
      if (headerRef.current) headerRef.current.dataset.hidden = v ? "true" : "false";
    };
    return onScrollFrame((y) => {
      const dy = y - last;
      last = y;
      if (headerRef.current) headerRef.current.dataset.scrolled = y > 8 ? "true" : "false";
      if (y < 120) {
        upRun = 0;
        set(false);
        return;
      }
      if (dy > 0) {
        upRun = 0;
        set(true);
      } else if (dy < 0) {
        upRun -= dy;
        if (upRun >= 24) set(false);
      }
    });
  }, []);

  useEffect(() => setOpen(false), [location]);

  /* Panel móvil: foco atrapado, Escape cierra, scroll de fondo bloqueado. */
  useEffect(() => {
    if (!open) return;
    const panel = panelRef.current;
    const prev = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    const focusables = () =>
      Array.from(panel?.querySelectorAll<HTMLElement>("a[href], button:not([disabled])") ?? []);
    focusables()[0]?.focus();
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        setOpen(false);
        menuBtnRef.current?.focus();
        return;
      }
      if (e.key !== "Tab") return;
      const list = focusables();
      if (!list.length) return;
      const first = list[0];
      const last = list[list.length - 1];
      if (e.shiftKey && document.activeElement === first) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && document.activeElement === last) {
        e.preventDefault();
        first.focus();
      }
    };
    document.addEventListener("keydown", onKey);
    return () => {
      document.body.style.overflow = prev;
      document.removeEventListener("keydown", onKey);
    };
  }, [open]);

  return (
    <>
      <header
        ref={headerRef}
        data-hidden="false"
        data-scrolled="false"
        className="site-header fixed inset-x-0 top-0 z-50 border-b border-line-subtle bg-[rgba(5,14,31,0.86)] data-[scrolled=false]:border-transparent data-[scrolled=false]:bg-transparent"
      >
        <div className="container-l flex h-[72px] items-center gap-3">
          <Logo className="-ml-1 px-1" />

          <nav aria-label="Principal" className="ml-auto hidden lg:block">
            <ul className="flex items-center">
              {MAIN_NAV.map((item) => (
                <li key={item.href}>
                  <Link
                    href={item.href}
                    className="nav-link"
                    aria-current={isActive(location, item.href) ? "page" : undefined}
                  >
                    {item.label}
                  </Link>
                </li>
              ))}
            </ul>
          </nav>

          <div className="ml-auto flex items-center gap-2 lg:ml-6">
            {isHome ? <SoundToggle className="hidden min-[400px]:inline-flex" /> : null}
            <ButtonLink
              href={SITE.clientAccess}
              variant="secondary"
              className="hidden md:inline-flex"
              data-track="client_access_click"
              data-track-cta-location="header"
            >
              Acceder
            </ButtonLink>
            <ButtonLink
              href="/auditoria-gratuita"
              className="max-[359px]:px-3"
              data-track="cta_click"
              data-track-cta-id="hablemos"
              data-track-cta-location="header"
            >
              Hablemos
            </ButtonLink>
            <button
              ref={menuBtnRef}
              type="button"
              className="icon-btn lg:hidden"
              aria-expanded={open}
              aria-controls="menu-movil"
              aria-label={open ? "Cerrar el menú" : "Abrir el menú"}
              onClick={() => setOpen((v) => !v)}
            >
              <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.75} strokeLinecap="round" className="size-5">
                <path d="M4 7h16M4 12h16M4 17h10" />
              </svg>
            </button>
          </div>
        </div>
      </header>

      {/* Menú móvil a pantalla completa */}
      <div
        className={cn("mobile-scrim fixed inset-0 z-[90] bg-[rgba(2,8,20,0.7)] lg:hidden", !open && "pointer-events-none")}
        data-open={open}
        aria-hidden="true"
        onClick={() => setOpen(false)}
      />
      <div
        ref={panelRef}
        id="menu-movil"
        role="dialog"
        aria-modal="true"
        aria-label="Menú"
        data-open={open}
        inert={!open}
        className="mobile-panel fixed inset-y-0 right-0 z-[100] flex w-full max-w-[420px] flex-col border-l border-line bg-ground-deep lg:hidden"
      >
        <div className="flex h-[72px] items-center justify-between gap-2 px-5">
          <span className="t-label mr-auto text-fg-muted">Menú</span>
          {isHome ? <SoundToggle /> : null}
          <button
            type="button"
            className="icon-btn"
            aria-label="Cerrar el menú"
            onClick={() => {
              setOpen(false);
              menuBtnRef.current?.focus();
            }}
          >
            <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.75} strokeLinecap="round" className="size-5">
              <path d="M6 6l12 12M18 6 6 18" />
            </svg>
          </button>
        </div>
        <nav aria-label="Menú móvil" className="flex-1 overflow-y-auto px-5 pb-8">
          <ul className="border-t border-line-subtle">
            {MAIN_NAV.map((item, i) => (
              <li key={item.href} className="border-b border-line-subtle">
                <Link
                  href={item.href}
                  aria-current={isActive(location, item.href) ? "page" : undefined}
                  className="flex min-h-16 items-center gap-4 text-[22px] font-semibold tracking-[-0.015em] text-fg aria-[current=page]:text-brand-text"
                >
                  <span aria-hidden="true" className="tnum w-6 text-[13px] font-semibold text-fg-muted">
                    0{i + 1}
                  </span>
                  {item.label}
                </Link>
              </li>
            ))}
          </ul>
          <ul className="mt-6 grid gap-1">
            {SECONDARY_NAV.map((item) => (
              <li key={item.href}>
                <Link href={item.href} className="flex min-h-11 items-center text-fg-2 hover:text-fg">
                  {item.label}
                </Link>
              </li>
            ))}
          </ul>
          <div className="mt-8 grid gap-3">
            <ButtonLink href="/auditoria-gratuita" size="lg" arrow className="w-full" data-track="cta_click" data-track-cta-id="hablemos" data-track-cta-location="mobile_menu">
              Pedir la auditoría gratuita
            </ButtonLink>
            <ButtonLink href={SITE.clientAccess} variant="secondary" size="lg" className="w-full" data-track="client_access_click" data-track-cta-location="mobile_menu">
              Acceder al área de cliente
            </ButtonLink>
          </div>
        </nav>
      </div>
    </>
  );
}
