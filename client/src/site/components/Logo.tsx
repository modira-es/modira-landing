import { Link } from "wouter";
import { cn } from "@/lib/utils";
import { SYMBOL_D, SYMBOL_VIEWBOX } from "../symbol";

/*
 * Símbolo y logotipo de Modira con el contorno autoritativo
 * (MODIRA-LANDING-IDENTIDAD/02-SCENE/modira-symbol.svg). En la landing el
 * símbolo plano va en texto principal sobre fondo oscuro; el logotipo
 * conserva Highway Gothic Plus 30.
 */

export function ModiraSymbol({ className, title }: { className?: string; title?: string }) {
  return (
    <svg
      viewBox={SYMBOL_VIEWBOX}
      className={className}
      role={title ? "img" : undefined}
      aria-hidden={title ? undefined : true}
      focusable="false"
    >
      {title ? <title>{title}</title> : null}
      <path d={SYMBOL_D} fill="currentColor" />
    </svg>
  );
}

/** Lockup horizontal: símbolo H, nombre a 0,525 H, separación 0,34 H. */
export function Logo({ className, size = 28 }: { className?: string; size?: number }) {
  return (
    <Link
      href="/"
      aria-label="Modira, ir al inicio"
      className={cn("inline-flex min-h-11 items-center rounded-md text-fg", className)}
      style={{ fontSize: size, gap: "0.34em" }}
    >
      <ModiraSymbol className="block h-[1em] w-[1em] shrink-0" />
      <span className="font-wordmark leading-none tracking-[0.01em]" style={{ fontSize: "0.525em", marginTop: "0.04em" }}>
        MODIRA
      </span>
    </Link>
  );
}
