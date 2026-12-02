import { Link } from "wouter";
import { metaFor } from "@/site/seo";
import { SITE } from "@/site/content";
import { ClosingCta, PageHero, SectionHead, stagger, Zone } from "@/site/components/Blocks";
import { SteelSymbol } from "@/site/components/SteelSymbol";

const PRINCIPLES = [
  {
    title: "Primero entender, después automatizar",
    text: "Cada proyecto empieza analizando cómo trabaja tu empresa. Si una regla sencilla resuelve el problema, no hace falta más tecnología.",
  },
  {
    title: "Todo por escrito",
    text: "Alcance, importe, hitos y pagos quedan fijados en el presupuesto. Lo que cubre el mantenimiento, también.",
  },
  {
    title: "Responsables después de entregar",
    text: "Una automatización depende de herramientas que cambian. Por eso ofrecemos garantía de implementación y mantenimiento continuo.",
  },
];

export default function About() {
  return (
    <>
      <PageHero
        crumbs={metaFor("/quienes-somos").breadcrumb ?? []}
        eyebrow="Quiénes somos"
        title="Ordenamos el trabajo disperso de las empresas."
        lead="Modira diseña, implementa y mantiene automatizaciones, inteligencia artificial aplicada a procesos, software y webs orientadas a captar clientes. Con base en Villaviciosa de Odón (Madrid)."
      />

      <Zone labelledBy="simbolo-title">
        <div className="container-l grid items-center gap-12 md:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)] md:gap-16">
          <figure className="reveal mx-auto w-full max-w-[320px]">
            <SteelSymbol title="Símbolo de Modira en acero" />
          </figure>
          <SectionHead
            id="simbolo-title"
            eyebrow="El símbolo"
            title="Un trazo que se canaliza y termina en una base maciza."
            lead="Es lo que hacemos: tomar procesos dispersos, canalizarlos y dejarlos funcionando sobre algo estable. El trazo mide exactamente una décima parte del lado y la cúpula ocupa el 55 % de la altura."
          />
        </div>
      </Zone>

      <Zone labelledBy="principios-title">
        <div className="container-l">
          <SectionHead id="principios-title" eyebrow="Cómo entendemos el trabajo" title="Tres compromisos." />
          <ol className="mt-12 grid gap-10 md:grid-cols-3 md:gap-8">
            {PRINCIPLES.map((p, i) => (
              <li key={p.title} className="reveal relative pt-6" style={stagger(i)}>
                <span aria-hidden="true" className="draw-x absolute inset-x-0 top-0 block h-px bg-line-strong" />
                <span aria-hidden="true" className="absolute left-0 top-0 block h-[2px] w-7 bg-brand" />
                <h3 className="t-subsection text-fg">{p.title}</h3>
                <p className="t-body mt-3 text-fg-2">{p.text}</p>
              </li>
            ))}
          </ol>
        </div>
      </Zone>

      <Zone labelledBy="quien-title">
        <div className="container-l grid gap-10 lg:grid-cols-2 lg:gap-16">
          <SectionHead id="quien-title" eyebrow="Quién está detrás" title="Un responsable con nombre y apellidos." />
          <div className="reveal t-lead measure grid gap-5 text-fg-2">
            <p>
              Modira es un proyecto de {SITE.legalName}. Trabajamos con empresas que quieren dejar de hacer a mano lo que
              un sistema puede hacer solo, y que necesitan a alguien que se haga cargo de ese sistema cuando ya está en
              marcha.
            </p>
            <p>
              Los datos identificativos completos están en el{" "}
              <Link href="/aviso-legal" className="link link-underlined font-semibold">
                aviso legal
              </Link>
              .
            </p>
          </div>
        </div>
      </Zone>

      <ClosingCta
        title="Hablemos de tu proceso."
        lead="Cuéntanos qué hacéis hoy a mano. Lo analizamos sin coste y te decimos qué tiene sentido automatizar."
        secondary={{ href: "/contacto", label: "Otras formas de contacto" }}
      />
    </>
  );
}
