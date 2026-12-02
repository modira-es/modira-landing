import { metaFor } from "@/site/seo";
import { ClosingCta, IndexRow, PageHero, SectionHead, Zone } from "@/site/components/Blocks";

/* Índice de servicios (URL histórica /servicios, se conserva por SEO). */
export default function Services() {
  return (
    <>
      <PageHero
        crumbs={metaFor("/servicios").breadcrumb ?? []}
        eyebrow="Servicios"
        title="Automatización, software y mantenimiento para empresas."
        lead="Cuatro líneas de trabajo que se conectan entre sí: automatizamos los procesos, construimos lo que falta, lo reunimos en una plataforma y lo mantenemos funcionando."
        pieces={["bar", "curve", "plate1", "plate2", "plate3", "plate4", "base"]}
        pieceCaption="Siete piezas · cuatro líneas de trabajo"
      />
      <Zone labelledBy="lineas-title">
        <div className="container-l">
          <SectionHead id="lineas-title" eyebrow="Líneas de trabajo" title="Elige por dónde empezar." lead="Si no lo tienes claro, empieza por la auditoría gratuita: te decimos qué tiene sentido hacer primero." />
          <ul className="mt-12 grid gap-3">
            <IndexRow index={0} href="/automatizacion" number="01" title="Automatización de procesos e IA" meta="Make · n8n · Zapier · IA aplicada" text="Conectamos formularios, CRM, email, facturación y bases de datos para que el trabajo repetitivo se haga solo, con IA donde aporta." />
            <IndexRow index={1} href="/software" number="02" title="Software y diseño web" meta="Webs · aplicaciones a medida · integraciones" text="Webs que convierten visitas en contactos y software a medida conectado a tus herramientas." />
            <IndexRow index={2} href="/plataforma" number="03" title="Plataforma de gestión" meta="Clientes · proyectos · presupuestos · facturación" text="Las piezas de tu gestión en un mismo sitio, con las automatizaciones trabajando dentro." />
            <IndexRow index={3} href="/mantenimiento" number="04" title="Mantenimiento · Modira Care" meta="Essential 149 € · Growth 299 € · Business 499 € al mes, IVA incluido" text="Soporte, corrección de errores y evolución de lo que ya funciona, con horas y alcance técnico publicados." />
          </ul>
        </div>
      </Zone>
      <ClosingCta
        title="Empieza por una auditoría gratuita."
        lead="Nos cuentas qué proceso te quita tiempo, lo analizamos y te explicamos qué tiene sentido hacer. Sin coste y sin obligación de contratar."
        secondary={{ href: "/como-trabajamos", label: "Cómo trabajamos" }}
      />
    </>
  );
}
