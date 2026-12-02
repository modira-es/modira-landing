import { forwardRef, type AnchorHTMLAttributes, type ButtonHTMLAttributes, type ReactNode } from "react";
import { Link } from "wouter";
import { cn } from "@/lib/utils";

/*
 * Botones de la landing (COLOR_PALETTE § 5 · COMPONENT_MOTION § 1–2).
 *  primary   cobre con texto tinta. Lo único cobre de la página es pulsable.
 *  secondary sin fondo, borde line.strong.
 * Alturas: 44 px (md) y 52 px (lg). Estados: hover, active, focus (sin
 * transición), cargando (arco de 18 px que conserva el ancho), deshabilitado.
 */

type Variant = "primary" | "secondary";
type Size = "md" | "lg";

interface Common {
  variant?: Variant;
  size?: Size;
  arrow?: boolean;
  children: ReactNode;
  className?: string;
}

export function Arrow({ className }: { className?: string }) {
  return (
    <svg
      aria-hidden="true"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.75}
      strokeLinecap="round"
      strokeLinejoin="round"
      className={cn("btn-arrow", className)}
    >
      <path d="M5 12h14M13 6l6 6-6 6" />
    </svg>
  );
}

function Spinner() {
  return (
    <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" className="btn-spinner">
      <circle cx="12" cy="12" r="9" stroke="currentColor" strokeOpacity="0.25" strokeWidth="2.25" />
      <path d="M21 12a9 9 0 0 0-9-9" stroke="currentColor" strokeWidth="2.25" strokeLinecap="round" />
    </svg>
  );
}

function classes(variant: Variant, className?: string) {
  return cn("btn", variant === "primary" ? "btn-primary" : "btn-secondary", className);
}

export const Button = forwardRef<
  HTMLButtonElement,
  Common & ButtonHTMLAttributes<HTMLButtonElement> & { loading?: boolean }
>(function Button({ variant = "primary", size = "md", arrow, loading, children, className, type, ...rest }, ref) {
  return (
    <button
      ref={ref}
      type={type ?? "button"}
      data-size={size}
      aria-busy={loading || undefined}
      className={classes(variant, className)}
      {...rest}
    >
      <span className="btn-label inline-flex items-center gap-2.5">
        {children}
        {arrow ? <Arrow /> : null}
      </span>
      {loading ? <Spinner /> : null}
    </button>
  );
});

/** Enlace con aspecto de botón. Rutas internas con wouter; externas con <a>. */
export function ButtonLink({
  href,
  variant = "primary",
  size = "md",
  arrow,
  children,
  className,
  ...rest
}: Common & { href: string } & Omit<AnchorHTMLAttributes<HTMLAnchorElement>, "href">) {
  const inner = (
    <span className="btn-label inline-flex items-center gap-2.5">
      {children}
      {arrow ? <Arrow /> : null}
    </span>
  );
  const internal = href.startsWith("/") && !href.startsWith("//");
  if (internal) {
    return (
      <Link href={href} data-size={size} className={classes(variant, className)} {...rest}>
        {inner}
      </Link>
    );
  }
  return (
    <a href={href} data-size={size} className={classes(variant, className)} {...rest}>
      {inner}
    </a>
  );
}
