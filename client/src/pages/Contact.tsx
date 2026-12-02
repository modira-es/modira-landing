import { Link } from "wouter";
import { metaFor } from "@/site/seo";
import { SITE } from "@/site/content";
import { Arrow } from "@/site/components/Button";
import { Breadcrumbs, stagger, Zone } from "@/site/components/Blocks";
import { SteelSymbol } from "@/site/components/SteelSymbol";

/* Contacto: email (sin teléfono), auditoría, acceso de clientes y redes. */
export default function Contact() {
  return (
    <>
      <section
        data-zone=""
        aria-labelledby="page-title"
        className="relative overflow-x-clip pb-[var(--section-pad)] pt-[calc(72px+24px)] md:pt-[calc(72px+40px)]"
      >
        <div
          aria-hidden="true"
          className="glow glow-warm -top-40 left-[10%] h-[340px] w-[480px] max-w-[80vw]"
        />
        <div className="container-l relative grid items-center gap-12 lg:grid-cols-[minmax(0,1.2fr)_minmax(0,0.8fr)]">
          <div className="min-w-0">
            <Breadcrumbs items={metaFor("/contacto").breadcrumb ?? []} />
            <p className="eyebrow enter mt-6">Contacto</p>
            <h1
              id="page-title"
              className="t-hero enter mt-5 max-w-[15ch] text-fg"
              style={stagger(1)}
            >
              Hablemos de tu proyecto.
            </h1>
            <p
              className="t-lead enter measure mt-6 text-fg-2"
              style={stagger(2)}
            >
              Cuéntanos qué proceso quieres automatizar, qué web o software
              necesitas o qué sistema hay que mantener. Te respondemos por
              email.
            </p>
            <p className="enter mt-10" style={stagger(3)}>
              <a
                href={`mailto:${SITE.email}`}
                className="link link-underlined inline-block text-[28px] font-semibold leading-[36px] tracking-[-0.02em] [overflow-wrap:anywhere] md:text-[44px] md:leading-[52px]"
              >
                {SITE.email}
              </a>
            </p>
          </div>
          <figure
            className="enter mx-auto hidden w-full max-w-[300px] lg:block"
            style={stagger(2)}
            aria-hidden="true"
          >
            <SteelSymbol />
          </figure>
        </div>
      </section>

      <Zone labelledBy="vias-title">
        <div className="container-l">
          <h2 id="vias-title" className="sr-only">
            Otras vías
          </h2>
          <ul className="grid gap-3 md:grid-cols-2">
            <li className="reveal md:row-span-2">
              <Link
                href="/auditoria-gratuita"
                className="tap-card group flex h-full flex-col justify-between gap-10 rounded-lg p-7 md:p-9"
                data-track="cta_click"
                data-track-cta-id="audit"
                data-track-cta-location="contact_page"
              >
                <span className="grid gap-3">
                  <span className="eyebrow">¿Tienes un proceso concreto?</span>
                  <span className="t-section text-fg">
                    Pide la auditoría gratuita.
                  </span>
                  <span className="t-body measure text-fg-2">
                    Es el camino más rápido: con la descripción del proceso
                    podemos analizarlo y enviarte conclusiones concretas.
                  </span>
                </span>
                <span className="btn btn-primary w-fit" data-size="lg">
                  <span className="btn-label inline-flex items-center gap-2.5">
                    Pedir la auditoría gratuita
                    <Arrow />
                  </span>
                </span>
              </Link>
            </li>
            <li className="reveal" style={stagger(1)}>
              <Link
                href={SITE.clientAccess}
                className="tap-card flex items-center justify-between gap-6 rounded-lg p-7"
                data-track="client_access_click"
                data-track-cta-location="contact_page"
              >
                <span className="grid gap-1">
                  <span className="t-subsection text-fg">
                    ¿Ya eres cliente?
                  </span>
                  <span className="t-body-sm text-fg-2">
                    Proyectos, presupuestos, facturas y soporte en tu área
                    privada.
                  </span>
                </span>
                <Arrow className="size-5 shrink-0 text-fg" />
              </Link>
            </li>
            <li
              className="reveal panel grid content-start gap-4 p-7"
              style={stagger(2)}
            >
              <span className="t-subsection text-fg">
                Redes y datos del titular
              </span>
              <span className="flex flex-wrap gap-x-6 gap-y-2">
                <a
                  href={SITE.linkedin}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="link link-underlined t-body-sm inline-flex min-h-11 items-center font-semibold"
                >
                  LinkedIn
                  <span className="sr-only">
                    {" "}
                    (se abre en una pestaña nueva)
                  </span>
                </a>
                <a
                  href={SITE.instagram}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="link link-underlined t-body-sm inline-flex min-h-11 items-center font-semibold"
                >
                  Instagram
                  <span className="sr-only">
                    {" "}
                    (se abre en una pestaña nueva)
                  </span>
                </a>
              </span>
              <span className="t-body-sm text-fg-muted">
                {SITE.legalName} · Villaviciosa de Odón (Madrid). Datos
                completos en el{" "}
                <Link
                  href="/aviso-legal"
                  className="link link-underlined font-semibold"
                >
                  aviso legal
                </Link>
                .
              </span>
            </li>
          </ul>
        </div>
      </Zone>
    </>
  );
}
