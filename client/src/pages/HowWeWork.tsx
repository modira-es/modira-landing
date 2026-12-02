import { Link } from "wouter";
import { metaFor } from "@/site/seo";
import { METHOD_STEPS } from "@/site/content";
import { ClosingCta, PageHero, SectionHead, stagger, Zone } from "@/site/components/Blocks";

/* Método (Guía de pagos y Condiciones de la auditoría). Sin porcentajes internos. */

const BUDGET_FIXES = ["Importe total", "Distribución de pagos", "Hitos", "Condiciones de cada pago", "Alcance del proyecto"];
const TIMELINE = [
  "Aceptación del presupuesto",
  "Pago inicial",
  "Inicio del proyecto",
  "Hito de desarrollo",
  "Pago del hito",
  "Fase de pruebas",
  "Entrega",
  "Pago final",
];

export default function HowWeWork() {
  return (
    <>
      <PageHero
        crumbs={metaFor("/como-trabajamos").breadcrumb ?? []}
        eyebrow="Cómo trabajamos"
        title="De la auditoría al soporte, sin sorpresas."
        lead="Un proceso pensado para que sepas en todo momento qué se está haciendo, qué está incluido y qué vas a pagar."
        pieces={["curve"]}
        pieceCaption="La curva · el proceso que se ordena"
      />

      <Zone labelledBy="fases-title">
        <div className="container-l">
          <SectionHead id="fases-title" eyebrow="Cinco fases" title="Una relación clara de principio a fin." />
          <ol className="mt-12 border-t border-line-subtle">
            {METHOD_STEPS.map((s, i) => (
              <li
                key={s.title}
                className="reveal grid gap-3 border-b border-line-subtle py-8 md:grid-cols-[96px_minmax(0,0.8fr)_minmax(0,1.2fr)] md:items-baseline md:gap-8"
                style={stagger(i)}
              >
                <span aria-hidden="true" className="tnum text-[36px] font-semibold leading-none tracking-[-0.03em] text-fg-faint">
                  {String(i + 1).padStart(2, "0")}
                </span>
                <h3 className="t-subsection text-[22px] leading-[28px] text-fg">{s.title}</h3>
                <p className="t-body text-fg-2">{s.text}</p>
              </li>
            ))}
          </ol>
        </div>
      </Zone>

      <Zone labelledBy="pagos-title" className="overflow-x-clip">
        <div aria-hidden="true" className="glow glow-cool right-[4%] top-24 h-[300px] w-[420px] max-w-[70vw]" />
        <div className="container-l relative grid gap-14 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] lg:gap-20">
          <div>
            <SectionHead
              id="pagos-title"
              eyebrow="Pagos"
              title="Pagos vinculados al avance real."
              lead="No aplicamos el mismo porcentaje a todos los proyectos. Valoramos la complejidad, la duración y el riesgo de cada uno, y con eso definimos un plan de pagos por hitos que verás en el presupuesto."
            />
            <div className="reveal mt-10">
              <h3 className="t-label text-fg-muted">El presupuesto aceptado fija</h3>
              <ul className="mt-4 flex flex-wrap gap-2">
                {BUDGET_FIXES.map((b) => (
                  <li key={b} className="t-body-sm rounded-md border border-line px-3 py-2 text-fg">
                    {b}
                  </li>
                ))}
              </ul>
              <p className="t-body mt-5 text-fg-2">Al aceptarlo, esas condiciones quedan fijadas.</p>
            </div>
          </div>
          <ol className="reveal relative grid self-center pl-8" aria-label="Relación entre avance y pagos">
            <span aria-hidden="true" className="absolute bottom-3 left-[5px] top-3 w-px overflow-hidden bg-line">
              <span className="draw-y block h-full w-full bg-brand-text" />
            </span>
            {TIMELINE.map((p) => {
              const pay = p.startsWith("Pago");
              return (
                <li key={p} className="relative py-3">
                  <span
                    aria-hidden="true"
                    className={
                      pay
                        ? "absolute -left-[32px] top-1/2 size-[11px] -translate-y-1/2 rounded-full bg-brand"
                        : "absolute -left-[31px] top-1/2 size-[9px] -translate-y-1/2 rounded-full border border-line-strong bg-ground"
                    }
                  />
                  <span className={pay ? "t-body font-semibold text-fg" : "t-body text-fg-2"}>{p}</span>
                </li>
              );
            })}
          </ol>
        </div>
      </Zone>

      <Zone labelledBy="alcance-cambia-title">
        <div className="container-l grid gap-12 md:grid-cols-2 md:gap-16">
          <div className="reveal border-t border-line-subtle pt-8">
            <h2 id="alcance-cambia-title" className="t-section text-fg">
              Si el alcance cambia
            </h2>
            <p className="t-lead mt-5 text-fg-2">
              Nuevo alcance, nuevo presupuesto y nueva distribución de pagos. Una ampliación nunca modifica en silencio las
              condiciones del proyecto original.
            </p>
          </div>
          <div className="reveal border-t border-line-subtle pt-8" style={stagger(1)}>
            <h2 className="t-section text-fg">Garantía y mantenimiento</h2>
            <p className="t-lead mt-5 text-fg-2">
              Durante el periodo de garantía corregimos sin coste los defectos de la implementación original. Para el
              soporte y la evolución continuos existe{" "}
              <Link href="/mantenimiento" className="link link-underlined font-semibold">
                Modira Care
              </Link>
              .
            </p>
          </div>
        </div>
      </Zone>

      <ClosingCta
        title="El primer paso no cuesta nada."
        lead="La auditoría es gratuita, no genera cuotas ni permanencias y no te obliga a aceptar ningún presupuesto."
        secondary={{ href: "/condiciones-auditoria-gratuita", label: "Leer las condiciones" }}
      />
    </>
  );
}
