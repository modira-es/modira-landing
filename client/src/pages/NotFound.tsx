import { Link } from "wouter";
import { MAIN_NAV } from "@/site/content";
import { ButtonLink } from "@/site/components/Button";
import { SteelSymbol } from "@/site/components/SteelSymbol";

/* 404: el símbolo despiezado, sin montar. Estas páginas sí siguen aquí. */
export default function NotFound() {
  return (
    <section data-zone="" aria-labelledby="nf-title" className="relative overflow-x-clip">
      <div className="container-l grid min-h-[100svh] items-center gap-12 pb-20 pt-[120px] lg:grid-cols-[minmax(0,1.2fr)_minmax(0,0.8fr)]">
        <div className="max-w-[640px]">
          <p className="eyebrow enter">Error 404</p>
          <h1 id="nf-title" className="t-hero enter mt-5 text-fg" style={{ ["--i" as string]: 1 }}>
            Esta pieza no está en su sitio.
          </h1>
          <p className="t-lead enter mt-6 text-fg-2" style={{ ["--i" as string]: 2 }}>
            La página no existe o ha cambiado de dirección. Estas sí siguen aquí:
          </p>
          <ul className="enter mt-6 grid gap-1" style={{ ["--i" as string]: 3 }}>
            {MAIN_NAV.map((l) => (
              <li key={l.href}>
                <Link href={l.href} className="link link-underlined t-body inline-flex min-h-11 items-center font-semibold">
                  {l.label}
                </Link>
              </li>
            ))}
          </ul>
          <div className="enter mt-8 flex flex-wrap gap-3" style={{ ["--i" as string]: 4 }}>
            <ButtonLink href="/" size="lg" variant="secondary" className="max-sm:w-full">
              Volver al inicio
            </ButtonLink>
            <ButtonLink href="/auditoria-gratuita" size="lg" arrow className="max-sm:w-full">
              Pedir la auditoría gratuita
            </ButtonLink>
          </div>
        </div>
        <figure className="enter mx-auto w-full max-w-[380px]" style={{ ["--i" as string]: 2 }} aria-hidden="true">
          <SteelSymbol exploded />
        </figure>
      </div>
    </section>
  );
}
