import { useEffect, useRef, type ReactNode } from "react";
import { useLocation } from "wouter";
import { applyHead, metaFor } from "../seo";
import { installClickTracking } from "../analytics";
import { ConduitLayer } from "../motion/ConduitLayer";
import { refreshScroll, scanMotion } from "../motion/motion";
import { SiteFooter } from "./SiteFooter";
import { SiteHeader } from "./SiteHeader";

/*
 * Armazón persistente del sitio: vive fuera del enrutador, así que cabecera,
 * pie y conducto de energía no se desmontan al navegar (ENERGY_FLOW § 5).
 *
 * <main> usa overflow-x: clip, nunca hidden: hidden rompe position: sticky y
 * el cálculo de scroll del guion (PAGE_STRUCTURE § 1).
 */
export function Shell({ children, bare = false }: { children: ReactNode; bare?: boolean }) {
  const [location] = useLocation();
  const mainRef = useRef<HTMLElement>(null);
  const first = useRef(true);

  useEffect(() => {
    installClickTracking();
    document.documentElement.classList.add("motion-ready");
  }, []);

  useEffect(() => {
    applyHead(metaFor(location));
    if (!first.current) {
      // Navegación cliente: arriba (salvo ancla) y foco al contenido principal.
      if (!window.location.hash) window.scrollTo({ top: 0, behavior: "instant" as ScrollBehavior });
      mainRef.current?.focus({ preventScroll: true });
    }
    first.current = false;
    const raf = requestAnimationFrame(() => {
      if (mainRef.current) scanMotion(mainRef.current);
      refreshScroll();
    });
    return () => cancelAnimationFrame(raf);
  }, [location]);

  if (bare) return <>{children}</>;

  return (
    <>
      <a
        href="#contenido"
        className="btn btn-primary sr-only z-[200] focus:not-sr-only focus:fixed focus:left-4 focus:top-4"
      >
        Saltar al contenido
      </a>
      <SiteHeader />
      <ConduitLayer />
      <main id="contenido" ref={mainRef} tabIndex={-1} className="relative z-10 overflow-x-clip outline-none">
        {children}
      </main>
      <SiteFooter />
    </>
  );
}
