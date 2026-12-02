import { useSearch } from "wouter";
import { AuditForm } from "@/site/components/AuditForm";
import { Breadcrumbs, Faq, SectionHead, stagger, Zone } from "@/site/components/Blocks";
import { CARE_PLANS, HOME_FAQS } from "@/site/content";
import { metaFor } from "@/site/seo";

/* Conversión principal: solicitud de auditoría gratuita (RPC submit_audit_request). */

const NEXT = [
  { title: "Recibimos tu solicitud", text: "Queda registrada y te escribimos al email que nos indiques." },
  { title: "Analizamos el proceso", text: "Si necesitamos aclarar algo, te lo preguntamos." },
  { title: "Te enviamos las conclusiones", text: "Qué tiene sentido hacer y qué no. Tú decides si seguir." },
];

const SEND = ["Qué hacéis hoy a mano", "Qué herramientas usáis", "Qué resultado buscas"];
const DONT_SEND = ["Contraseñas o claves de acceso", "Datos bancarios", "Datos personales de clientes o empleados"];

function planIntro(search: string) {
  const plan = new URLSearchParams(search).get("plan");
  if (plan === "custom") return "Me interesa un mantenimiento a medida (Modira Care Custom). ";
  const p = CARE_PLANS.find((x) => x.code === plan);
  return p ? `Me interesa el plan ${p.name} de Modira Care. ` : "";
}

export default function AuditPage() {
  const search = useSearch();
  return (
    <>
      <section data-zone="" aria-labelledby="page-title" className="relative overflow-x-clip pb-[var(--section-pad)] pt-[calc(72px+24px)] md:pt-[calc(72px+40px)]">
        <div aria-hidden="true" className="glow glow-warm -top-40 right-[10%] h-[340px] w-[480px] max-w-[80vw]" />
        <div className="container-l relative">
          <Breadcrumbs items={metaFor("/auditoria-gratuita").breadcrumb ?? []} />
          <div className="mt-6 grid gap-12 lg:grid-cols-[minmax(0,1.2fr)_minmax(0,0.8fr)] lg:gap-16">
            <div className="min-w-0">
              <p className="eyebrow enter">Auditoría gratuita</p>
              <h1 id="page-title" className="t-hero enter mt-5 max-w-[16ch] text-fg" style={stagger(1)}>
                Cuéntanos qué proceso te quita tiempo.
              </h1>
              <p className="t-lead enter measure mt-6 text-fg-2" style={stagger(2)}>
                Lo analizamos y te explicamos qué tiene sentido automatizar. No tiene coste, no genera permanencia y no
                te obliga a contratar nada.
              </p>
              <div className="enter panel mt-10 p-6 sm:p-9" style={stagger(3)}>
                <h2 className="t-subsection text-fg">Tu solicitud</h2>
                <p className="t-body-sm mt-1 text-fg-muted">Te llevará unos dos minutos.</p>
                <AuditForm location="audit_page" className="mt-7" initialProcess={planIntro(search)} />
              </div>
            </div>

            <aside className="grid content-start gap-12 lg:pt-[260px]">
              <div className="reveal">
                <h2 className="t-label text-fg-muted">Qué pasa después</h2>
                <ol className="relative mt-6 grid gap-6 pl-8">
                  <span aria-hidden="true" className="absolute bottom-2 left-[5px] top-2 w-px bg-line" />
                  {NEXT.map((n, i) => (
                    <li key={n.title} className="relative">
                      <span aria-hidden="true" className="absolute -left-[31px] top-[6px] size-[11px] rounded-full border border-brand-text bg-ground" />
                      <p className="tnum t-caption text-fg-muted">Paso {i + 1}</p>
                      <h3 className="t-subsection mt-1 text-fg">{n.title}</h3>
                      <p className="t-body-sm mt-1 text-fg-2">{n.text}</p>
                    </li>
                  ))}
                </ol>
              </div>
              <div className="reveal grid gap-8 border-t border-line-subtle pt-8" style={stagger(1)}>
                <div>
                  <h2 className="t-subsection text-fg">Con esto nos basta</h2>
                  <ul className="mt-4 grid gap-2">
                    {SEND.map((s) => (
                      <li key={s} className="t-body-sm grid grid-cols-[18px_minmax(0,1fr)] gap-3 text-fg-2">
                        <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="#5B93F8" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" className="mt-[3px] size-4">
                          <path d="m5 12 5 5 9-10" />
                        </svg>
                        {s}
                      </li>
                    ))}
                  </ul>
                </div>
                <div>
                  <h2 className="t-subsection text-fg">No nos envíes</h2>
                  <ul className="mt-4 grid gap-2">
                    {DONT_SEND.map((s) => (
                      <li key={s} className="t-body-sm grid grid-cols-[18px_minmax(0,1fr)] gap-3 text-fg-2">
                        <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" className="mt-[3px] size-4 text-fg-muted">
                          <path d="M6 6l12 12M18 6 6 18" />
                        </svg>
                        {s}
                      </li>
                    ))}
                  </ul>
                </div>
              </div>
            </aside>
          </div>
        </div>
      </section>

      <Zone labelledBy="audit-faq">
        <div className="container-l grid gap-12 lg:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)] lg:gap-16">
          <SectionHead id="audit-faq" eyebrow="Preguntas frecuentes" title="Antes de enviarla." />
          <Faq items={HOME_FAQS.slice(0, 4)} />
        </div>
      </Zone>
    </>
  );
}
