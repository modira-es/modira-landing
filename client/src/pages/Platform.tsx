import { Link } from "wouter";
import { metaFor } from "@/site/seo";
import { SITE } from "@/site/content";
import { CLIENT_AREA, PLATFORM_FAQS, PLATFORM_PIECES } from "@/site/pagesContent";
import { ButtonLink } from "@/site/components/Button";
import { ClosingCta, Faq, PageHero, SectionHead, stagger, Zone } from "@/site/components/Blocks";
import { SteelSymbol } from "@/site/components/SteelSymbol";

/*
 * Plataforma: las siete piezas del símbolo explicadas como módulos, y el área
 * de cliente de Modira como prueba de que esta forma de trabajar existe.
 */
export default function Platform() {
  return (
    <>
      <PageHero
        crumbs={metaFor("/plataforma").breadcrumb ?? []}
        eyebrow="Plataforma"
        title="Clientes, proyectos, presupuestos y facturas en el mismo sitio."
        lead="Las automatizaciones necesitan un lugar donde dejar el trabajo hecho. Construimos y conectamos la plataforma de gestión de tu empresa para que cada dato entre una vez y llegue a donde tiene que llegar."
        pieces={PLATFORM_PIECES.map((p) => p.id)}
        pieceCaption="Siete piezas · una plataforma"
        primary={{ href: "/auditoria-gratuita", label: "Ver qué podemos automatizar", track: "platform_hero" }}
        secondary={{ href: "#area-cliente", label: "Ver un ejemplo real" }}
      />

      <Zone labelledBy="piezas-title">
        <div className="container-l">
          <SectionHead
            id="piezas-title"
            eyebrow="Despiece"
            title="Cada pieza del símbolo es una parte de la plataforma."
            lead="Cada plataforma se diseña según el caso. Estas son las piezas con las que trabajamos, de arriba abajo: de lo disperso a lo que está bajo control."
          />
          <div className="mt-14 grid gap-12 lg:grid-cols-[minmax(0,0.7fr)_minmax(0,1.3fr)] lg:gap-16">
            <div className="reveal hidden lg:block">
              <div className="sticky top-28">
                <SteelSymbol exploded />
              </div>
            </div>
            <ol className="border-t border-line-subtle">
              {PLATFORM_PIECES.map((p, i) => (
                <li
                  key={p.id}
                  className="reveal grid grid-cols-[48px_minmax(0,1fr)] gap-4 border-b border-line-subtle py-7 md:grid-cols-[72px_minmax(0,0.8fr)_minmax(0,1.2fr)] md:gap-8"
                  style={stagger(i)}
                >
                  <span aria-hidden="true" className="tnum text-[20px] font-semibold text-fg-faint">
                    {String(i + 1).padStart(2, "0")}
                  </span>
                  <h3 className="t-subsection text-fg">{p.title}</h3>
                  <p className="t-body col-start-2 text-fg-2 md:col-start-auto">{p.text}</p>
                </li>
              ))}
            </ol>
          </div>
        </div>
      </Zone>

      <Zone id="area-cliente" labelledBy="area-title" className="scroll-mt-20 overflow-x-clip">
        <div aria-hidden="true" className="glow glow-cool -top-16 left-[4%] h-[300px] w-[420px] max-w-[70vw]" />
        <div className="container-l relative grid gap-12 lg:grid-cols-[minmax(0,0.9fr)_minmax(0,1.1fr)] lg:gap-16">
          <div className="reveal">
            <p className="eyebrow">La nuestra funciona así</p>
            <h2 id="area-title" className="t-section mt-5 text-fg">
              Tu proyecto con Modira vive en tu área de cliente.
            </h2>
            <p className="t-lead measure mt-5 text-fg-2">
              Es la misma idea aplicada a nosotros: cuando trabajas con Modira, todo lo del proyecto está en un acceso
              privado, no repartido entre correos.
            </p>
            <div className="mt-9 flex flex-wrap gap-3">
              <ButtonLink href={SITE.clientAccess} variant="secondary" size="lg" className="max-sm:w-full" data-track="client_access_click" data-track-cta-location="platform">
                Acceder al área de cliente
              </ButtonLink>
            </div>
            <p className="t-body-sm mt-5 text-fg-muted">
              ¿Cómo se usa?{" "}
              <Link href="/guia-usuario" className="link link-underlined font-semibold">
                Guía del área de cliente
              </Link>
            </p>
          </div>
          <ul className="grid gap-3 sm:grid-cols-2">
            {CLIENT_AREA.map((s, i) => (
              <li key={s.title} className="reveal panel grid content-start gap-2 p-6" style={stagger(i)}>
                <h3 className="t-subsection text-fg">{s.title}</h3>
                <p className="t-body-sm text-fg-2">{s.text}</p>
              </li>
            ))}
          </ul>
        </div>
      </Zone>

      <Zone labelledBy="faq-plat-title">
        <div className="container-l grid gap-12 lg:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)] lg:gap-16">
          <SectionHead id="faq-plat-title" eyebrow="Preguntas frecuentes" title="Sobre la plataforma." />
          <Faq items={PLATFORM_FAQS} />
        </div>
      </Zone>

      <ClosingCta
        title="Empieza por el proceso que más tiempo os quita."
        lead="En la auditoría gratuita vemos qué piezas tenéis ya, cuáles faltan y en qué orden conviene montarlas."
        secondary={{ href: "/mantenimiento", label: "Ver el mantenimiento" }}
      />
    </>
  );
}
