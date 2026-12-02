import { useEffect, useState } from "react";
import { ButtonLink } from "@/site/components/Button";
import { AUDIT_SUBMITTED_KEY } from "@/site/components/AuditForm";
import { SteelSymbol } from "@/site/components/SteelSymbol";
import { SITE } from "@/site/content";

/*
 * Página de agradecimiento (noindex).
 * La conversión generate_lead se emite UNA vez en el envío del formulario;
 * esta página no emite ninguna, así que recargarla no duplica conversiones.
 * El símbolo aparece montado: la solicitud es la primera pieza en su sitio.
 */
export default function AuditThanks() {
  const [confirmed, setConfirmed] = useState(true);

  useEffect(() => {
    try {
      setConfirmed(Boolean(sessionStorage.getItem(AUDIT_SUBMITTED_KEY)));
    } catch {
      setConfirmed(true);
    }
  }, []);

  return (
    <section data-zone="" aria-labelledby="page-title" className="relative overflow-x-clip">
      <div aria-hidden="true" className="glow glow-cool right-[10%] top-1/3 h-[340px] w-[440px] max-w-[70vw]" />
      <div className="container-l relative grid min-h-[100svh] items-center gap-12 pb-20 pt-[120px] lg:grid-cols-[minmax(0,1.2fr)_minmax(0,0.8fr)]">
        <div className="max-w-[640px]" role="status">
          <p className="eyebrow enter">Auditoría gratuita</p>
          <h1 id="page-title" className="t-hero enter mt-5 text-fg" style={{ ["--i" as string]: 1 }}>
            {confirmed ? "Solicitud recibida. Gracias." : "Gracias por tu interés."}
          </h1>
          <p className="t-lead enter mt-6 text-fg-2" style={{ ["--i" as string]: 2 }}>
            {confirmed
              ? "Hemos registrado tu solicitud de auditoría gratuita. Te escribiremos al email que nos has indicado. Si necesitamos aclarar algo del proceso, te lo preguntaremos."
              : "Si has enviado una solicitud de auditoría, te escribiremos al email que nos indicaste. Si no, puedes hacerlo ahora."}
          </p>
          <p className="t-body enter mt-4 text-fg-muted" style={{ ["--i" as string]: 2 }}>
            ¿Quieres añadir algo? Escríbenos a{" "}
            <a href={`mailto:${SITE.email}`} className="link link-underlined font-semibold">
              {SITE.email}
            </a>
            .
          </p>
          <div className="enter mt-10 flex flex-wrap gap-3" style={{ ["--i" as string]: 3 }}>
            {confirmed ? (
              <ButtonLink href="/como-trabajamos" size="lg" arrow className="max-sm:w-full">
                Ver cómo trabajamos
              </ButtonLink>
            ) : (
              <ButtonLink href="/auditoria-gratuita" size="lg" arrow className="max-sm:w-full">
                Pedir la auditoría gratuita
              </ButtonLink>
            )}
            <ButtonLink href="/" size="lg" variant="secondary" className="max-sm:w-full">
              Volver al inicio
            </ButtonLink>
          </div>
        </div>
        <figure className="enter mx-auto w-full max-w-[300px]" style={{ ["--i" as string]: 2 }}>
          <SteelSymbol highlight={["bar", "curve", "plate1", "plate2", "plate3", "plate4", "base"]} />
        </figure>
      </div>
    </section>
  );
}
