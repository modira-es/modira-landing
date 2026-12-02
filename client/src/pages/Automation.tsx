import { metaFor } from "@/site/seo";
import { AUTOMATION } from "@/site/pagesContent";
import {
  ClosingCta,
  Deliverables,
  Faq,
  FlowChain,
  Ledger,
  PageHero,
  SectionHead,
  stagger,
  Zone,
} from "@/site/components/Blocks";

/* Automatización (procesos + IA aplicada). Piezas: barra y curva. */
export default function Automation() {
  return (
    <>
      <PageHero
        crumbs={metaFor("/automatizacion").breadcrumb ?? []}
        eyebrow="Automatización de procesos con IA"
        title="Automatización de procesos: que los datos viajen solos."
        lead={AUTOMATION.intro}
        pieces={AUTOMATION.pieces}
        pieceCaption={AUTOMATION.pieceCaption}
        primary={{ href: "/auditoria-gratuita", label: "Ver qué podemos automatizar", track: "automation_hero" }}
        secondary={{ href: "#ejemplos", label: "Ver flujos de ejemplo" }}
      />

      <Zone labelledBy="tareas-title">
        <div className="container-l grid gap-12 lg:grid-cols-[minmax(0,0.85fr)_minmax(0,1.15fr)] lg:gap-16">
          <SectionHead
            id="tareas-title"
            eyebrow="El punto de partida"
            title="Tareas que suelen poder automatizarse."
            lead="Si en tu empresa pasa alguna de estas cosas, hay un proceso que se repite, sigue reglas y mueve datos entre herramientas. Es justo lo que se automatiza."
          />
          <Ledger items={AUTOMATION.problems} />
        </div>
      </Zone>

      <Zone id="ejemplos" labelledBy="ejemplos-title" className="scroll-mt-20">
        <div className="container-l">
          <SectionHead
            id="ejemplos-title"
            eyebrow="Flujos de ejemplo"
            title="Así se ve un proceso cuando deja de depender de alguien."
            lead="Cada flujo tiene un disparador, unas reglas y un destino. Lo diseñamos contigo antes de construirlo, para que sepas qué hará en cada caso."
          />
          <div className="mt-12 border-b border-line-subtle">
            {AUTOMATION.examples.map((ex) => (
              <FlowChain key={ex.label} label={ex.label} steps={ex.flow} />
            ))}
          </div>
        </div>
      </Zone>

      <Zone labelledBy="ia-title" className="overflow-x-clip">
        <div aria-hidden="true" className="glow glow-cool right-[2%] top-10 h-[300px] w-[420px] max-w-[70vw]" />
        <div className="container-l relative">
          <SectionHead id="ia-title" eyebrow="IA aplicada a procesos" title="Inteligencia artificial donde aporta, no por todas partes." lead={AUTOMATION.iaIntro} />
          <div className="mt-14">
            <Deliverables items={AUTOMATION.iaDeliverables} />
          </div>
        </div>
      </Zone>

      <Zone labelledBy="proyecto-title">
        <div className="container-l">
          <SectionHead
            id="proyecto-title"
            eyebrow="Qué incluye un proyecto"
            title="Del análisis a un flujo funcionando en producción."
          />
          <div className="mt-14">
            <Deliverables items={AUTOMATION.deliverables} />
          </div>
        </div>
      </Zone>

      <Zone labelledBy="herramientas-title">
        <div className="container-l grid gap-12 md:grid-cols-2 md:gap-16">
          <div className="reveal">
            <p className="eyebrow">Herramientas</p>
            <h2 id="herramientas-title" className="t-section mt-5 text-fg">
              Con lo que ya usáis, o con lo que mejor encaje.
            </h2>
            <ul className="mt-8 flex flex-wrap gap-2" aria-label="Herramientas con las que trabajamos">
              {AUTOMATION.tools.map((t, i) => (
                <li key={t} className="reveal t-body-sm rounded-md border border-line px-3 py-2 text-fg-2" style={stagger(i)}>
                  {t}
                </li>
              ))}
            </ul>
          </div>
          <div className="reveal" style={stagger(1)}>
            <p className="eyebrow">Para que no haya sorpresas</p>
            <h2 className="t-section mt-5 text-fg">Lo que no está incluido.</h2>
            <ul className="mt-8 grid gap-4">
              {AUTOMATION.notIncluded.map((t) => (
                <li key={t} className="t-body grid grid-cols-[20px_minmax(0,1fr)] gap-3 text-fg-2">
                  <span aria-hidden="true" className="mt-[13px] block h-px w-3 bg-fg-muted" />
                  {t}
                </li>
              ))}
            </ul>
          </div>
        </div>
      </Zone>

      <Zone labelledBy="faq-auto-title">
        <div className="container-l grid gap-12 lg:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)] lg:gap-16">
          <SectionHead id="faq-auto-title" eyebrow="Preguntas frecuentes" title="Sobre automatizar procesos con IA." />
          <Faq items={AUTOMATION.faqs} />
        </div>
      </Zone>

      <ClosingCta
        title="Cuéntanos qué hacéis a mano. Te decimos qué parte se automatiza."
        lead="Un análisis inicial gratuito de tu proceso y las conclusiones por escrito. Sin compromiso de contratar."
        secondary={{ href: "/plataforma", label: "Conocer la plataforma" }}
      />
    </>
  );
}
