import { type CSSProperties, type ReactNode } from "react";
import { Link } from "wouter";
import { cn } from "@/lib/utils";
import { Arrow, ButtonLink } from "./Button";
import { SteelSymbol, type PieceId } from "./SteelSymbol";

/*
 * Bloques de maquetación compartidos por las páginas interiores. Comparten
 * contenedor (1240 px), relleno de sección (96 / 72 / 56 px), escala
 * tipográfica, antetítulo cobre y el único gesto de aparición.
 */

export const stagger = (i: number) => ({ ["--i" as string]: Math.min(i, 5) }) as CSSProperties;

/** Zona del conducto: cada página declara las suyas con data-zone. */
export function Zone({
  id,
  labelledBy,
  className,
  children,
  as: Tag = "section",
}: {
  id?: string;
  labelledBy?: string;
  className?: string;
  children: ReactNode;
  as?: "section" | "div";
}) {
  return (
    <Tag id={id} data-zone="" aria-labelledby={labelledBy} className={cn("relative section-pad", className)}>
      {children}
    </Tag>
  );
}

export function Eyebrow({ children, number, className }: { children: ReactNode; number?: string; className?: string }) {
  return (
    <p className={cn("eyebrow", className)} data-numbered={number ? "" : undefined}>
      {number ? <span className="tnum">{number} ·</span> : null}
      {children}
    </p>
  );
}

/** Cabecera de sección: antetítulo + titular + entradilla, que entran juntos. */
export function SectionHead({
  id,
  eyebrow,
  number,
  title,
  lead,
  className,
  xl = false,
}: {
  id: string;
  eyebrow: string;
  number?: string;
  title: ReactNode;
  lead?: ReactNode;
  className?: string;
  xl?: boolean;
}) {
  return (
    <div className={cn("reveal grid max-w-[760px] content-start gap-5 self-start", className)}>
      <Eyebrow number={number}>{eyebrow}</Eyebrow>
      <h2 id={id} className={cn(xl ? "t-section-xl" : "t-section", "text-fg")}>
        {title}
      </h2>
      {lead ? <p className="t-lead measure text-fg-2">{lead}</p> : null}
    </div>
  );
}

/** Migas de pan visibles (y en JSON-LD desde seo.ts). */
export function Breadcrumbs({ items }: { items: { name: string; path: string }[] }) {
  if (items.length < 2) return null;
  return (
    <nav aria-label="Migas de pan" className="enter">
      <ol className="t-caption flex flex-wrap items-center gap-x-2 text-fg-muted">
        {items.map((it, i) => (
          <li key={it.path} className="flex items-center gap-2">
            {i > 0 ? <span aria-hidden="true">/</span> : null}
            {i === items.length - 1 ? (
              <span aria-current="page" className="text-fg-2">
                {it.name}
              </span>
            ) : (
              <Link href={it.path} className="inline-flex min-h-11 items-center hover:text-fg">
                {it.name}
              </Link>
            )}
          </li>
        ))}
      </ol>
    </nav>
  );
}

/**
 * Cabecera de página interior: titular de página (un solo h1), entradilla,
 * dos botones y el símbolo de acero con las piezas de esta página resaltadas.
 * Visible desde el primer fotograma: entra con CSS, sin esperar al JavaScript.
 */
export function PageHero({
  crumbs,
  eyebrow,
  title,
  lead,
  pieces,
  pieceCaption,
  primary = { href: "/auditoria-gratuita", label: "Pedir la auditoría gratuita", track: "page_hero" },
  secondary,
  children,
}: {
  crumbs: { name: string; path: string }[];
  eyebrow: string;
  title: ReactNode;
  lead: ReactNode;
  pieces?: PieceId[];
  pieceCaption?: string;
  primary?: { href: string; label: string; track?: string };
  secondary?: { href: string; label: string };
  children?: ReactNode;
}) {
  return (
    <section data-zone="" aria-labelledby="page-title" className="relative overflow-x-clip pb-[var(--section-pad)] pt-[calc(72px+24px)] md:pt-[calc(72px+40px)]">
      <div aria-hidden="true" className="glow glow-warm -top-40 left-[8%] h-[360px] w-[520px] max-w-[80vw]" />
      <div className="container-l relative grid items-center gap-12 lg:grid-cols-[minmax(0,1.15fr)_minmax(0,0.85fr)]">
        <div className="min-w-0">
          <Breadcrumbs items={crumbs} />
          <p className="eyebrow enter mt-6" style={stagger(1)}>
            {eyebrow}
          </p>
          <h1 id="page-title" className="t-hero enter mt-5 max-w-[17ch] text-fg" style={stagger(1)}>
            {title}
          </h1>
          <p className="t-lead enter measure mt-6 text-fg-2" style={stagger(2)}>
            {lead}
          </p>
          <div className="enter mt-9 flex flex-wrap gap-3" style={stagger(3)}>
            <ButtonLink
              href={primary.href}
              size="lg"
              arrow
              className="max-sm:w-full"
              data-track="cta_click"
              data-track-cta-id={primary.track ?? "page_hero"}
              data-track-cta-location="page_hero"
            >
              {primary.label}
            </ButtonLink>
            {secondary ? (
              <ButtonLink href={secondary.href} size="lg" variant="secondary" className="max-sm:w-full">
                {secondary.label}
              </ButtonLink>
            ) : null}
          </div>
          {children}
        </div>
        {pieces ? (
          <figure className="reveal relative mx-auto w-full max-w-[420px] lg:max-w-[460px]">
            <SteelSymbol exploded highlight={pieces} />
            {pieceCaption ? (
              <figcaption className="t-label mt-6 text-center text-fg-muted">{pieceCaption}</figcaption>
            ) : null}
          </figure>
        ) : null}
      </div>
    </section>
  );
}

/** Lista numerada de problemas o puntos: filas separadas, no tarjetas. */
export function Ledger({ items, className }: { items: ReactNode[]; className?: string }) {
  return (
    <ol className={cn("border-t border-line-subtle", className)}>
      {items.map((item, i) => (
        <li
          key={i}
          className="reveal grid grid-cols-[48px_minmax(0,1fr)] items-baseline gap-4 border-b border-line-subtle py-6 md:grid-cols-[72px_minmax(0,1fr)]"
          style={stagger(i)}
        >
          <span aria-hidden="true" className="tnum text-[20px] font-semibold text-fg-faint">
            {String(i + 1).padStart(2, "0")}
          </span>
          <div className="t-body text-fg-2">{item}</div>
        </li>
      ))}
    </ol>
  );
}

/** Rejilla de entregables con línea superior que se dibuja. */
export function Deliverables({ items }: { items: { title: string; text: string }[] }) {
  return (
    <ul className="grid gap-x-12 gap-y-10 sm:grid-cols-2">
      {items.map((d, i) => (
        <li key={d.title} className="reveal relative pt-6" style={stagger(i)}>
          <span aria-hidden="true" className="draw-x absolute inset-x-0 top-0 block h-px bg-line-strong" />
          <span aria-hidden="true" className="absolute left-0 top-0 block h-[2px] w-7 bg-brand" />
          <h3 className="t-subsection text-fg">{d.title}</h3>
          <p className="t-body mt-3 text-fg-2">{d.text}</p>
        </li>
      ))}
    </ul>
  );
}

/**
 * Un flujo automatizado de ejemplo: nodos unidos por una línea que se dibuja
 * y un pulso azul que la recorre una vez. Es el conducto de energía en pequeño.
 */
export function FlowChain({ label, steps }: { label: string; steps: string[] }) {
  return (
    <div className="reveal grid gap-4 border-t border-line-subtle py-6 md:grid-cols-[160px_minmax(0,1fr)] md:items-center">
      <p className="t-label text-fg-muted">{label}</p>
      <ol className="relative flex flex-wrap items-center gap-x-0 gap-y-3" aria-label={`Flujo de ejemplo: ${label}`}>
        {steps.map((s, i) => (
          <li key={s} className="flex items-center">
            <span className="t-body-sm inline-flex min-h-10 items-center rounded-md border border-line bg-glass px-3 text-fg">
              {s}
            </span>
            {i < steps.length - 1 ? (
              <span aria-hidden="true" className="relative mx-2 block h-px w-6 overflow-hidden bg-line-strong md:w-10">
                <span className="draw-x absolute inset-0 block bg-brand-text" style={stagger(i)} />
              </span>
            ) : null}
          </li>
        ))}
      </ol>
    </div>
  );
}

/** Preguntas frecuentes con <details> nativo: accesible sin JavaScript. */
export function Faq({ items, onOpen }: { items: { q: string; a: string }[]; onOpen?: string }) {
  return (
    <div className="border-t border-line-subtle">
      {items.map((f, i) => (
        <details key={f.q} className="faq-item reveal border-b border-line-subtle" style={stagger(i)} data-faq={onOpen}>
          <summary className="flex min-h-16 items-center justify-between gap-6 py-5 text-left">
            <h3 className="t-subsection text-fg">{f.q}</h3>
            <span aria-hidden="true" className="faq-icon grid size-8 shrink-0 place-items-center rounded-md border border-line text-fg-2">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.75} strokeLinecap="round" className="size-4">
                <path d="M12 5v14M5 12h14" />
              </svg>
            </span>
          </summary>
          <p className="t-body measure pb-6 pr-12 text-fg-2">{f.a}</p>
        </details>
      ))}
    </div>
  );
}

/** Fila pulsable hacia otra página (índice de servicios). */
export function IndexRow({
  href,
  number,
  title,
  text,
  meta,
  index = 0,
}: {
  href: string;
  number: string;
  title: string;
  text: string;
  meta?: string;
  index?: number;
}) {
  return (
    <li className="reveal" style={stagger(index)}>
      <Link
        href={href}
        className="tap-card group grid gap-3 rounded-lg p-6 md:grid-cols-[72px_minmax(0,1fr)_minmax(0,1.2fr)_44px] md:items-center md:gap-8 md:p-8"
      >
        <span aria-hidden="true" className="tnum text-[20px] font-semibold text-fg-faint">
          {number}
        </span>
        <span className="grid gap-1">
          <span className="t-subsection text-[22px] text-fg md:text-[24px]">{title}</span>
          {meta ? <span className="t-caption text-fg-muted">{meta}</span> : null}
        </span>
        <span className="t-body text-fg-2">{text}</span>
        <span aria-hidden="true" className="hidden size-11 place-items-center rounded-md border border-line text-fg md:grid">
          <Arrow className="size-[18px]" />
        </span>
      </Link>
    </li>
  );
}

/** Cierre de página con la llamada a la acción. */
export function ClosingCta({
  title,
  lead,
  primary = { href: "/auditoria-gratuita", label: "Pedir la auditoría gratuita" },
  secondary,
  id = "cierre",
}: {
  title: ReactNode;
  lead: ReactNode;
  primary?: { href: string; label: string };
  secondary?: { href: string; label: string };
  id?: string;
}) {
  return (
    <Zone labelledBy={`${id}-title`} className="overflow-x-clip">
      <div aria-hidden="true" className="glow glow-cool -bottom-24 right-[4%] h-[320px] w-[460px] max-w-[70vw]" />
      <div className="container-l relative">
        <div className="reveal grid gap-6 border-t border-line-subtle pt-14 md:grid-cols-[minmax(0,1.2fr)_minmax(0,0.8fr)] md:items-end md:gap-12">
          <div className="min-w-0">
            <p className="eyebrow">Siguiente paso</p>
            <h2 id={`${id}-title`} className="t-section-xl mt-5 max-w-[20ch] text-fg">
              {title}
            </h2>
            <p className="t-lead measure mt-5 text-fg-2">{lead}</p>
          </div>
          <div className="flex flex-wrap gap-3 md:justify-end">
            <ButtonLink href={primary.href} size="lg" arrow className="max-sm:w-full" data-track="cta_click" data-track-cta-id="closing" data-track-cta-location="closing">
              {primary.label}
            </ButtonLink>
            {secondary ? (
              <ButtonLink href={secondary.href} size="lg" variant="secondary" className="max-sm:w-full">
                {secondary.label}
              </ButtonLink>
            ) : null}
          </div>
        </div>
      </div>
    </Zone>
  );
}
