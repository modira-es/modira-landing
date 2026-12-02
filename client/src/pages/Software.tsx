import { metaFor } from "@/site/seo";
import { SOFTWARE } from "@/site/pagesContent";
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

/* Software: diseño web que capta clientes y desarrollo a medida. Piezas: las cuatro láminas. */
export default function Software() {
  return (
    <>
      <PageHero
        crumbs={metaFor("/software").breadcrumb ?? []}
        eyebrow="Desarrollo de software y diseño web"
        title="Software a medida y webs que captan clientes."
        lead="Webs rápidas y preparadas para SEO cuyos formularios llegan directos a tu CRM, y software a medida cuando una herramienta estándar no encaja. Todo conectado con tus automatizaciones desde el primer día."
        pieces={SOFTWARE.pieces}
        pieceCaption={SOFTWARE.pieceCaption}
        primary={{ href: "/auditoria-gratuita", label: "Contarnos tu proyecto", track: "software_hero" }}
        secondary={{ href: "/plataforma", label: "Conocer la plataforma" }}
      />

      <Zone labelledBy="sw-problemas-title">
        <div className="container-l grid gap-12 lg:grid-cols-[minmax(0,0.85fr)_minmax(0,1.15fr)] lg:gap-16">
          <SectionHead
            id="sw-problemas-title"
            eyebrow="Cuándo tiene sentido"
            title="Cuando la web o las herramientas frenan en lugar de ayudar."
          />
          <Ledger items={SOFTWARE.problems} />
        </div>
      </Zone>

      <Zone labelledBy="web-title" className="overflow-x-clip">
        <div aria-hidden="true" className="glow glow-warm -top-20 right-[6%] h-[300px] w-[440px] max-w-[70vw]" />
        <div className="container-l relative">
          <SectionHead id="web-title" eyebrow="Diseño web" title="Una web pensada para convertir visitas en contactos." lead={SOFTWARE.webIntro} />
          <div className="mt-14">
            <Deliverables items={SOFTWARE.webDeliverables} />
          </div>
          <div className="mt-14 border-b border-line-subtle">
            {SOFTWARE.examples.map((ex) => (
              <FlowChain key={ex.label} label={ex.label} steps={ex.flow} />
            ))}
          </div>
        </div>
      </Zone>

      <Zone labelledBy="medida-title">
        <div className="container-l">
          <SectionHead id="medida-title" eyebrow="Software a medida" title="La pieza que falta, construida y conectada." lead={SOFTWARE.customIntro} />
          <div className="mt-14">
            <Deliverables items={SOFTWARE.customItems} />
          </div>
        </div>
      </Zone>

      <Zone labelledBy="stack-title">
        <div className="container-l grid gap-12 md:grid-cols-2 md:gap-16">
          <div className="reveal">
            <p className="eyebrow">Tecnología</p>
            <h2 id="stack-title" className="t-section mt-5 text-fg">
              Tecnología actual, rápida y mantenible.
            </h2>
            <ul className="mt-8 flex flex-wrap gap-2" aria-label="Tecnologías con las que trabajamos">
              {SOFTWARE.tools.map((t, i) => (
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
              {SOFTWARE.notIncluded.map((t) => (
                <li key={t} className="t-body grid grid-cols-[20px_minmax(0,1fr)] gap-3 text-fg-2">
                  <span aria-hidden="true" className="mt-[13px] block h-px w-3 bg-fg-muted" />
                  {t}
                </li>
              ))}
            </ul>
          </div>
        </div>
      </Zone>

      <Zone labelledBy="faq-sw-title">
        <div className="container-l grid gap-12 lg:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)] lg:gap-16">
          <SectionHead id="faq-sw-title" eyebrow="Preguntas frecuentes" title="Sobre webs y software a medida." />
          <Faq items={SOFTWARE.faqs} />
        </div>
      </Zone>

      <ClosingCta
        title="¿Qué necesita tu web o tu software para trabajar por ti?"
        lead="Cuéntanoslo en la auditoría gratuita. Te explicamos qué tiene sentido construir y qué no."
        secondary={{ href: "/automatizacion", label: "Ver automatización" }}
      />
    </>
  );
}
