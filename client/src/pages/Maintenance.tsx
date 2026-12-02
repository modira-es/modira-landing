import { metaFor } from "@/site/seo";
import {
  CARE_CUSTOM_NEEDS,
  CARE_FAQS,
  CARE_INCLUDED_EXAMPLES,
  CARE_MATRIX,
  CARE_NOT_INCLUDED,
  CARE_PLANS,
} from "@/site/content";
import { ButtonLink } from "@/site/components/Button";
import { ClosingCta, Faq, PageHero, SectionHead, stagger, Zone } from "@/site/components/Blocks";

/*
 * Modira Care (Mantenimientos.txt; precios IVA incluido confirmados por el
 * titular). Cifras reales: precio y horas cuentan desde cero al entrar; las
 * horas se ven además como barras proporcionales al plan mayor (12 h).
 */

function Cell({ v }: { v: boolean | string }) {
  if (v === true)
    return (
      <span className="inline-flex items-center gap-2 text-fg">
        <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="#5B93F8" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" className="size-4">
          <path d="m5 12 5 5 9-10" />
        </svg>
        <span className="sr-only">Incluido</span>
      </span>
    );
  if (v === false)
    return (
      <span className="text-fg-faint">
        <span aria-hidden="true">—</span>
        <span className="sr-only">No incluido</span>
      </span>
    );
  return <span className="t-body-sm text-fg">{v}</span>;
}

export default function Maintenance() {
  return (
    <>
      <PageHero
        crumbs={metaFor("/mantenimiento").breadcrumb ?? []}
        eyebrow="Modira Care · Mantenimiento y soporte"
        title="Mantenimiento de automatizaciones, webs y software."
        lead="Soporte, corrección de errores y evolución de lo que ya funciona. Tres planes con precio, horas y alcance técnico publicados, desde 149 €/mes IVA incluido."
        pieces={["base"]}
        pieceCaption="La base · balance y control"
        primary={{ href: "#planes", label: "Ver los planes", track: "care_hero" }}
        secondary={{ href: "/auditoria-gratuita?plan=custom", label: "Pedir un plan a medida" }}
      />

      <Zone id="planes" labelledBy="planes-title" className="scroll-mt-20">
        <div className="container-l">
          <SectionHead
            id="planes-title"
            eyebrow="Planes"
            title="Tres planes, precios publicados."
            lead="Las horas limitan el trabajo; el alcance técnico limita la complejidad cubierta. La complejidad de tu sistema marca el plan mínimo y el nivel de servicio puede hacerte subir de plan."
          />
          <ul className="mt-14 grid gap-4 lg:grid-cols-3">
            {CARE_PLANS.map((p, i) => (
              <li key={p.code} className="reveal panel flex flex-col p-7 md:p-8" style={stagger(i)}>
                <p className="t-label text-fg-muted">Alcance {p.scope.toLowerCase()}</p>
                <h3 className="t-section mt-3 text-fg">{p.name}</h3>
                <p className="t-body-sm mt-3 min-h-[46px] text-fg-2">{p.tagline}</p>
                <p className="mt-6 flex items-baseline gap-2 text-fg">
                  <span className="text-[44px] font-semibold leading-[48px] tracking-[-0.03em] tnum">
                    <span className="count" data-count-to={p.price} data-count-suffix=" €">
                      {p.price} €
                    </span>
                  </span>
                  <span className="t-caption text-fg-muted">/mes, IVA incluido</span>
                </p>
                <div className="mt-6 grid gap-2">
                  <div className="flex items-baseline justify-between">
                    <span className="t-caption text-fg-muted">Horas de trabajo al mes</span>
                    <span className="t-body-sm tnum font-semibold text-fg">
                      hasta <span className="count" data-count-to={p.hours} data-count-duration="900" data-count-suffix=" h">{p.hours} h</span>
                    </span>
                  </div>
                  <div className="bar" data-bar="" role="progressbar" aria-valuemin={0} aria-valuemax={12} aria-valuenow={p.hours} aria-label={`Horas al mes del plan ${p.name}`} style={{ ["--b" as string]: i }}>
                    <span className="bar__fill block" style={{ ["--value" as string]: p.hours / 12 }} />
                  </div>
                </div>
                <p className="t-body-sm mt-6 text-fg-2">{p.forWho}</p>
                <ul className="mt-6 grid gap-3 border-t border-line-subtle pt-6">
                  {p.includes.map((t) => (
                    <li key={t} className="t-body-sm grid grid-cols-[18px_minmax(0,1fr)] gap-3 text-fg-2">
                      <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="#5B93F8" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" className="mt-[3px] size-4">
                        <path d="m5 12 5 5 9-10" />
                      </svg>
                      {t}
                    </li>
                  ))}
                </ul>
                <p className="t-caption mt-6 text-fg-muted">Ejemplos de alcance: {p.scopeExamples.join(" · ")}.</p>
                <div className="mt-auto pt-8">
                  <ButtonLink
                    href={`/auditoria-gratuita?plan=${p.code}`}
                    variant={i === 1 ? "primary" : "secondary"}
                    size="lg"
                    className="w-full"
                    data-track="plan_interest"
                    data-track-plan-name={p.code}
                    data-track-cta-location="care_plans"
                  >
                    Me interesa {p.name}
                  </ButtonLink>
                </div>
              </li>
            ))}
          </ul>
        </div>
      </Zone>

      <Zone labelledBy="comparativa-title">
        <div className="container-l">
          <SectionHead id="comparativa-title" eyebrow="Comparativa" title="Qué cubre cada plan." />
          <div className="reveal relative mt-12">
            <div className="overflow-x-auto rounded-lg border border-line" tabIndex={0} role="region" aria-label="Comparativa de planes (se desplaza en horizontal en pantallas estrechas)">
              <table className="w-full min-w-[620px] border-collapse text-left">
                <caption className="sr-only">Prestaciones incluidas en cada plan de Modira Care</caption>
                <thead>
                  <tr className="border-b border-line">
                    <th scope="col" className="t-label px-5 py-4 text-fg-muted">
                      Prestación
                    </th>
                    {CARE_PLANS.map((p) => (
                      <th key={p.code} scope="col" className="t-subsection px-5 py-4 text-fg">
                        {p.name}
                      </th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {CARE_MATRIX.map((row) => (
                    <tr key={row.label} className="border-b border-line-subtle last:border-0">
                      <th scope="row" className="t-body-sm px-5 py-3.5 font-normal text-fg-2">
                        {row.label}
                      </th>
                      {row.values.map((v, i) => (
                        <td key={i} className="px-5 py-3.5">
                          <Cell v={v} />
                        </td>
                      ))}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <p className="t-caption mt-3 text-fg-muted md:hidden">Desliza la tabla para ver los tres planes.</p>
          </div>
        </div>
      </Zone>

      <Zone labelledBy="alcance-title">
        <div className="container-l">
          <SectionHead
            id="alcance-title"
            eyebrow="Alcance"
            title="Mantener no es construir algo nuevo."
            lead="Que queden horas disponibles no convierte una funcionalidad nueva en parte del mantenimiento. Lo nuevo se presupuesta aparte."
          />
          <div className="mt-12 grid gap-10 md:grid-cols-2 md:gap-16">
            <div className="reveal">
              <h3 className="t-subsection text-fg">Entra en el mantenimiento</h3>
              <ul className="mt-5 grid gap-3 border-t border-line-subtle pt-5">
                {CARE_INCLUDED_EXAMPLES.map((t) => (
                  <li key={t} className="t-body grid grid-cols-[20px_minmax(0,1fr)] gap-3 text-fg-2">
                    <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="#5B93F8" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" className="mt-[5px] size-4">
                      <path d="m5 12 5 5 9-10" />
                    </svg>
                    {t}
                  </li>
                ))}
              </ul>
            </div>
            <div className="reveal" style={stagger(1)}>
              <h3 className="t-subsection text-fg">Se presupuesta aparte</h3>
              <ul className="mt-5 grid gap-3 border-t border-line-subtle pt-5">
                {CARE_NOT_INCLUDED.map((t) => (
                  <li key={t} className="t-body grid grid-cols-[20px_minmax(0,1fr)] gap-3 text-fg-2">
                    <span aria-hidden="true" className="mt-[13px] block h-px w-3 bg-fg-muted" />
                    {t}
                  </li>
                ))}
              </ul>
            </div>
          </div>
        </div>
      </Zone>

      <Zone labelledBy="custom-title">
        <div className="container-l">
          <div className="reveal grid gap-10 rounded-xl border border-line p-7 md:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] md:gap-16 md:p-12">
            <div>
              <p className="eyebrow">Custom</p>
              <h2 id="custom-title" className="t-section mt-5 text-fg">
                Mantenimiento a medida.
              </h2>
              <p className="t-body mt-5 text-fg-2">
                No es un cuarto plan: es un contrato diseñado según tus soluciones, integraciones, necesidades de soporte y
                nivel de criticidad. El precio depende del alcance, la criticidad y la dedicación.
              </p>
              <div className="mt-8">
                <ButtonLink href="/auditoria-gratuita?plan=custom" size="lg" arrow className="max-sm:w-full" data-track="plan_interest" data-track-plan-name="custom" data-track-cta-location="care_custom">
                  Cuéntanos tu caso
                </ButtonLink>
              </div>
            </div>
            <div>
              <h3 className="t-label text-fg-muted">Suele hacer falta cuando hay</h3>
              <ul className="mt-5 grid gap-3">
                {CARE_CUSTOM_NEEDS.map((n) => (
                  <li key={n} className="t-body grid grid-cols-[20px_minmax(0,1fr)] gap-3 text-fg-2">
                    <span aria-hidden="true" className="mt-[13px] block h-px w-3 bg-brand-text" />
                    {n}
                  </li>
                ))}
              </ul>
            </div>
          </div>
        </div>
      </Zone>

      <Zone labelledBy="faq-care-title">
        <div className="container-l grid gap-12 lg:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)] lg:gap-16">
          <SectionHead id="faq-care-title" eyebrow="Preguntas frecuentes" title="Sobre el mantenimiento." />
          <Faq items={CARE_FAQS} />
        </div>
      </Zone>

      <ClosingCta
        title="¿No sabes qué plan necesitas?"
        lead="Cuéntanos qué soluciones tienes y te diremos qué alcance técnico les corresponde. La consulta es gratuita."
        primary={{ href: "/auditoria-gratuita", label: "Pedir orientación gratuita" }}
      />
    </>
  );
}
