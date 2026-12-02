import { useRef, useState, type KeyboardEvent, type PointerEvent } from "react";
import { Link } from "wouter";
import { cn } from "@/lib/utils";
import { CARE_PLANS, HOME_FAQS, METHOD_STEPS, PAGE_WEIGHT_KB } from "@/site/content";
import { ButtonLink } from "@/site/components/Button";
import { Faq, IndexRow, SectionHead, stagger, Zone } from "@/site/components/Blocks";
import { SteelSymbol } from "@/site/components/SteelSymbol";
import { PIECES } from "@/site/scene/symbolGeometry";
import { useStage } from "@/site/home/HomeStage";

/*
 * Portada (03-PAGE/PAGE_STRUCTURE.md).
 *
 * Un lienzo fijo detrás y la historia delante, en cinco tiempos ligados al
 * guion de cámara: hero 0 % · detalle 22 % · despiece 48 % · órbita 72 % ·
 * recomposición 100 %. Las apariciones de estas cinco secciones salen de la
 * posición de scroll del guion (data-cue), no de un observador.
 *
 * Después del guion, el lienzo se apaga y la portada continúa sin 3D con el
 * índice de servicios, el método, Modira Care y las preguntas frecuentes.
 * Todo el texto está en el HTML prerenderizado: la página se lee entera con
 * el lienzo apagado.
 */

export default function Home() {
  const story = useRef<HTMLDivElement>(null);
  const heroSlot = useRef<HTMLDivElement>(null);
  const holdRing = useRef<HTMLSpanElement>(null);
  const labels = useRef<HTMLUListElement>(null);
  const leaders = useRef<SVGSVGElement>(null);
  const loader = useRef<HTMLDivElement>(null);
  const { canvasRef, engineRef, mode, automated, holding, blueprint } = useStage({
    story,
    heroSlot,
    holdRing,
    labels,
    leaders,
    loader,
  });
  const [staticBlueprint, setStaticBlueprint] = useState(false);
  const keyDown = useRef(false);

  const startHold = (e: PointerEvent<HTMLButtonElement>) => {
    if (e.button !== 0) return;
    e.currentTarget.setPointerCapture?.(e.pointerId);
    engineRef.current?.holdStart();
  };
  const endHold = () => engineRef.current?.holdEnd();
  const onHoldKey = (e: KeyboardEvent<HTMLButtonElement>, down: boolean) => {
    if (e.key !== " " && e.key !== "Enter") return;
    e.preventDefault();
    if (down && !keyDown.current) {
      keyDown.current = true;
      engineRef.current?.holdStart();
    } else if (!down) {
      keyDown.current = false;
      engineRef.current?.holdEnd();
    }
  };

  const planoOn = mode === "3d" ? blueprint : staticBlueprint;
  const togglePlano = () => {
    if (mode === "3d" && engineRef.current) engineRef.current.toggleBlueprint();
    else setStaticBlueprint((v) => !v);
  };

  return (
    <>
      {/* El mundo 3D: fijo, detrás, sin eventos de puntero y sin contenido. */}
      <div ref={canvasRef} className="stage-canvas" aria-hidden="true" />

      <div ref={story} className="relative">
        {/* 01 · HERO */}
        <section id="hero" data-zone="" aria-labelledby="hero-title" className="story-step flex min-h-[max(100svh,720px)] items-center pb-16 pt-[96px] max-md:min-h-0 max-md:pt-[72px]">
          <div className="container-l flex flex-wrap items-center gap-12 max-md:flex-col-reverse max-md:items-stretch max-md:gap-6">
            <div className="min-w-0 flex-[999_1_440px] max-md:flex-none" data-cue="0">
              <p className="eyebrow enter">Automatización empresarial con IA</p>
              <h1 id="hero-title" className="t-hero enter mt-6 max-w-[15ch] text-fg" style={stagger(1)}>
                Tu empresa deja de <br className="hidden lg:inline" />
                perseguir procesos.
              </h1>
              <p className="t-lead enter measure mt-6 text-fg-2" style={stagger(2)}>
                Automatizamos lo que hoy hacéis a mano y lo dejamos funcionando dentro de una plataforma que ya conoce
                a vuestros clientes, proyectos y facturas.
              </p>
              <div className="enter mt-9 flex flex-wrap gap-3" style={stagger(3)}>
                <ButtonLink href="/auditoria-gratuita" size="lg" arrow className="max-sm:w-full" data-track="cta_click" data-track-cta-id="hero_automate" data-track-cta-location="home_hero">
                  Ver qué podemos automatizar
                </ButtonLink>
                <ButtonLink href="/plataforma" size="lg" variant="secondary" className="max-sm:w-full" data-track="cta_click" data-track-cta-id="hero_platform" data-track-cta-location="home_hero">
                  Conocer la plataforma
                </ButtonLink>
              </div>
              <p className="t-label enter mt-10 text-fg-muted" style={stagger(4)}>
                Procesos · Software a medida · Web · Soporte
              </p>
            </div>

            {/* Columna del objeto: vacía, reserva el hueco que dibuja el lienzo. */}
            <div
              ref={heroSlot}
              className="relative grid min-w-0 flex-[1_1_380px] place-items-center self-stretch max-md:h-[320px] max-md:flex-none md:min-h-[520px]"
            >
              <span aria-hidden="true" className="absolute aspect-square w-[min(86%,440px)] rounded-full border border-line-subtle max-md:w-[290px]" />
              <span aria-hidden="true" className="absolute aspect-square w-[min(62%,320px)] rounded-full border border-line-subtle max-md:w-[210px]" />

              {/* Símbolo estático: indicador de carga y alternativa sin WebGL */}
              <div
                ref={loader}
                aria-hidden="true"
                className={cn(
                  "relative w-[min(58%,300px)] transition-opacity duration-[600ms] max-md:w-[180px]",
                  mode === "3d" && "opacity-0"
                )}
              >
                <SteelSymbol className={cn(staticBlueprint && mode === "static" && "[&_path]:fill-none [&_path]:stroke-[#5B93F8]")} />
                {mode === "loading" ? (
                  <svg viewBox="0 0 40 40" className="absolute -bottom-12 left-1/2 size-7 -translate-x-1/2">
                    <circle cx="20" cy="20" r="17" fill="none" stroke="rgba(255,255,255,0.18)" strokeWidth="2" />
                    <circle cx="20" cy="20" r="17" fill="none" stroke="#E09A4F" strokeWidth="2" strokeLinecap="round" pathLength={1} strokeDasharray="1" style={{ strokeDashoffset: "calc(1 - var(--load, 0))" }} transform="rotate(-90 20 20)" />
                  </svg>
                ) : null}
              </div>

              {mode === "3d" ? (
                <div className="absolute bottom-2 left-1/2 -translate-x-1/2 md:bottom-6">
                  <button
                    type="button"
                    className="btn btn-secondary select-none gap-3 rounded-full border-line pl-3 pr-5 [-webkit-touch-callout:none]"
                    onPointerDown={startHold}
                    onPointerUp={endHold}
                    onPointerCancel={endHold}
                    onLostPointerCapture={endHold}
                    onKeyDown={(e) => onHoldKey(e, true)}
                    onKeyUp={(e) => onHoldKey(e, false)}
                    onContextMenu={(e) => e.preventDefault()}
                    aria-describedby="hold-help"
                    aria-pressed={automated}
                  >
                    <span ref={holdRing} aria-hidden="true" className="block size-[26px]">
                      <svg viewBox="0 0 26 26" className="size-[26px] -rotate-90">
                        <circle className="hold-ring__track" cx="13" cy="13" r="11" />
                        <circle className="hold-ring__fill" cx="13" cy="13" r="11" pathLength={1} />
                      </svg>
                    </span>
                    <span className="text-[15px] font-medium text-fg-2">
                      {automated ? (
                        "Listo"
                      ) : (
                        <>
                          Mantén pulsado para <strong className="font-semibold text-copper">automatizar</strong>
                        </>
                      )}
                    </span>
                  </button>
                  <span id="hold-help" className="sr-only">
                    Mantén pulsado el botón, o las teclas Espacio o Intro, para montar las siete piezas del símbolo.
                  </span>
                  <span className="sr-only" aria-live="polite">
                    {automated ? "Piezas montadas." : holding ? "Montando las piezas." : ""}
                  </span>
                </div>
              ) : null}
            </div>
          </div>

          <p aria-hidden="true" className="t-label absolute bottom-6 left-1/2 hidden -translate-x-1/2 text-fg-muted md:block">
            Desplázate · 01 / 05 — Geometría, no vídeo
          </p>
        </section>

        {/* 02 · DETALLE */}
        <section id="detalle" data-zone="" aria-labelledby="detalle-title" className="story-step min-h-[180vh]">
          <div className="story-sticky scrim-left max-md:items-end max-md:pb-16">
            <div className="container-l">
              <div className="max-w-[560px]" data-cue="0.22">
                <p className="eyebrow" data-numbered="">
                  <span className="tnum">02 ·</span> Detalle
                </p>
                <h2 id="detalle-title" className="t-section mt-5 text-fg">
                  Esto no es un vídeo. Se está dibujando ahora.
                </h2>
                <p className="t-body mt-5 text-fg-2">
                  Cada arista se calcula en tu dispositivo, fotograma a fotograma. Por eso reacciona al cursor, al
                  scroll y a la inclinación del móvil, y por eso la página entera pesa menos que una sola imagen de
                  cabecera.
                </p>
                <dl className="mt-10 grid grid-cols-3 gap-6 border-t border-line-subtle pt-6">
                  <div className="flex flex-col-reverse">
                    <dt className="t-caption mt-1 text-fg-muted">archivos de vídeo</dt>
                    <dd className="t-stat text-fg">0</dd>
                  </div>
                  <div className="flex flex-col-reverse">
                    <dt className="t-caption mt-1 text-fg-muted">lienzo</dt>
                    <dd className="t-stat text-fg">1</dd>
                  </div>
                  <div className="flex flex-col-reverse">
                    <dt className="t-caption mt-1 text-fg-muted">la página, comprimida</dt>
                    <dd className="t-stat text-fg">
                      <span className="count" data-count-to={PAGE_WEIGHT_KB} data-count-suffix=" kB">
                        {PAGE_WEIGHT_KB} kB
                      </span>
                    </dd>
                  </div>
                </dl>
                <p className="t-label mt-8 text-fg-muted">Bisel 0,6 mm · Cámara lenta 1/12</p>
              </div>
            </div>
          </div>
        </section>

        {/* 03 · DESPIECE */}
        <section id="despiece" data-zone="" aria-labelledby="despiece-title" className="story-step min-h-[220vh]">
          <div className="story-sticky scrim-left max-md:items-end max-md:pb-12">
            <div className="container-l w-full">
              <div className="max-w-[440px]" data-cue="0.48">
                <p className="eyebrow" data-numbered="">
                  <span className="tnum">03 ·</span> Despiece
                </p>
                <h2 id="despiece-title" className="t-section mt-5 text-fg">
                  Siete piezas. Una plataforma.
                </h2>
                <p className="t-lead mt-5 text-fg-2">
                  El símbolo se abre y cada pieza lleva el nombre de lo que hace Modira por dentro.
                </p>
              </div>

              {/* Etiquetas: HTML real, en el DOM siempre. Con el 3D en escritorio se
                  proyectan junto a su pieza; si no, son una lista. */}
              <ul
                ref={labels}
                aria-label="Las siete piezas del símbolo"
                data-mode={mode === "3d" ? "projected" : "list"}
                className="mt-6 grid grid-cols-2 gap-x-4 md:mt-10 md:gap-x-8 md:data-[mode=projected]:pointer-events-none md:data-[mode=projected]:fixed md:data-[mode=projected]:inset-0 md:data-[mode=projected]:z-10 md:data-[mode=projected]:mt-0 md:data-[mode=projected]:block"
              >
                {PIECES.map((p, i) => (
                  <li
                    key={p.id}
                    data-piece={p.id}
                    className="part-label flex items-baseline gap-3 border-t border-line-subtle py-3 md:gap-4 md:py-4 md:in-data-[mode=projected]:absolute md:in-data-[mode=projected]:left-0 md:in-data-[mode=projected]:top-0 md:in-data-[mode=projected]:w-[280px] md:in-data-[mode=projected]:border-0 md:in-data-[mode=projected]:py-0 md:in-data-[mode=projected]:opacity-0"
                  >
                    <span aria-hidden="true" className="tnum text-[13px] font-semibold text-fg-muted">
                      {String(i + 1).padStart(2, "0")}
                    </span>
                    <span className="grid">
                      <span className="t-subsection text-fg max-md:text-[15px] max-md:leading-[20px]">{p.label}</span>
                      <span className="t-label mt-1 text-fg-muted max-md:hidden">{p.sub}</span>
                    </span>
                  </li>
                ))}
              </ul>
              <svg ref={leaders} aria-hidden="true" className="pointer-events-none fixed inset-0 z-10 hidden h-full w-full md:block" style={{ display: mode === "3d" ? undefined : "none" }}>
                {PIECES.map((p) => (
                  <line key={p.id} stroke="rgba(255,255,255,0.18)" strokeWidth="1" style={{ opacity: 0 }} />
                ))}
              </svg>
            </div>
          </div>
        </section>

        {/* 04 · ÓRBITA */}
        <section id="orbita" data-zone="" aria-labelledby="orbita-title" className="story-step min-h-[140vh]">
          <div className="story-sticky items-end pb-16">
            <div className="container-l">
              <div className="flex flex-col gap-6 border-y border-line-subtle bg-[rgba(5,14,31,0.78)] px-1 py-6 md:flex-row md:items-center md:justify-between" data-cue="0.72">
                <div className="max-w-[560px]">
                  <p className="eyebrow" data-numbered="">
                    <span className="tnum">04 ·</span> Órbita
                  </p>
                  <h2 id="orbita-title" className="t-subsection mt-4 text-[22px] leading-[30px] text-fg md:text-[26px] md:leading-[34px]">
                    Modo plano: las aristas desnudas, por si quedaba alguna duda.
                  </h2>
                </div>
                <div className="flex items-center gap-3">
                  <span id="plano-off" className={cn("text-[15px] text-fg-2", !planoOn && "font-semibold text-fg")}>
                    Geometría
                  </span>
                  <button
                    type="button"
                    role="switch"
                    aria-checked={planoOn}
                    aria-label="Modo plano"
                    onClick={togglePlano}
                    className="switch grid min-h-11 min-w-[52px] place-items-center bg-clip-content"
                  >
                    <span className="switch__thumb" aria-hidden="true" />
                  </button>
                  <span className={cn("text-[15px] text-fg-2", planoOn && "font-semibold text-fg")}>Plano</span>
                </div>
              </div>
            </div>
          </div>
        </section>

        {/* 05 · RECOMPOSICIÓN */}
        <section id="final" data-zone="" aria-labelledby="final-title" className="story-step min-h-[160vh]">
          <div className="story-sticky scrim-center items-end pb-[10vh]">
            <div className="container-l">
              <div className="mx-auto max-w-[760px] text-center" data-cue="1">
                <p className="eyebrow justify-center" data-numbered="">
                  <span className="tnum">05 ·</span> Recomposición
                </p>
                <h2 id="final-title" className="t-section-xl mt-5 text-fg [text-wrap:balance]">
                  Cuéntanos qué hacéis a mano. Te decimos qué parte se automatiza.
                </h2>
                <p className="t-lead mx-auto mt-5 max-w-[520px] text-fg-2">
                  Un análisis inicial gratuito de tu proceso y las conclusiones por escrito. Sin compromiso de contratar.
                </p>
                <div className="mt-9 flex flex-wrap justify-center gap-3">
                  <ButtonLink href="/auditoria-gratuita" size="lg" arrow className="max-sm:w-full" data-track="cta_click" data-track-cta-id="final_audit" data-track-cta-location="home_final">
                    Pedir la auditoría gratuita
                  </ButtonLink>
                  <ButtonLink href="/auth" size="lg" variant="secondary" className="max-sm:w-full" data-track="client_access_click" data-track-cta-location="home_final">
                    Ya soy cliente
                  </ButtonLink>
                </div>
              </div>
            </div>
          </div>
        </section>
      </div>

      {/* ------------------------------------------------------------------
          Sin lienzo a partir de aquí
          ------------------------------------------------------------------ */}

      <div className="relative">
        {/* 06 · Servicios */}
        <Zone labelledBy="servicios-title" className="overflow-x-clip">
          <div aria-hidden="true" className="glow glow-warm -top-32 right-[6%] h-[320px] w-[480px] max-w-[70vw]" />
          <div className="container-l relative">
            <SectionHead
              id="servicios-title"
              eyebrow="Qué hacemos"
              title="Automatización de procesos, software a medida y mantenimiento para empresas."
              lead="Cuatro líneas de trabajo que se conectan entre sí. Empezamos por el proceso que más tiempo os quita y lo dejamos funcionando."
            />
            <ul className="mt-12 grid gap-3">
              <IndexRow index={0} href="/automatizacion" number="01" title="Automatización" meta="Make · n8n · Zapier · IA" text="Flujos que mueven los datos solos entre formularios, CRM, email y facturación, con IA donde aporta: clasificar, extraer y redactar." />
              <IndexRow index={1} href="/software" number="02" title="Software" meta="Web · aplicaciones · integraciones" text="Webs que captan clientes y software a medida conectado a vuestras herramientas desde el primer día." />
              <IndexRow index={2} href="/plataforma" number="03" title="Plataforma" meta="Clientes · proyectos · presupuestos · facturación" text="Clientes, proyectos, presupuestos y facturación en un mismo sitio, con las automatizaciones trabajando dentro." />
              <IndexRow index={3} href="/mantenimiento" number="04" title="Mantenimiento" meta="Modira Care · desde 149 €/mes IVA incluido" text="Soporte, corrección de errores y evolución de lo que ya funciona, con horas y alcance publicados." />
            </ul>
          </div>
        </Zone>

        {/* 07 · Método */}
        <Zone labelledBy="metodo-title">
          <div className="container-l">
            <SectionHead
              id="metodo-title"
              eyebrow="Cómo trabajamos"
              title="Presupuesto cerrado y pagos ligados a hitos reales."
              lead="Sin cuotas sorpresa ni alcances que cambian en silencio. Cada fase tiene un entregable y cada pago, un momento concreto del proyecto."
            />
            <ol className="relative mt-14 grid gap-10 md:grid-cols-5 md:gap-6">
              <span aria-hidden="true" className="reveal absolute left-0 right-0 top-[5px] hidden h-px md:block">
                <span className="draw-x block h-px w-full bg-line-strong" />
              </span>
              {METHOD_STEPS.map((s, i) => (
                <li key={s.title} className="reveal relative pl-8 md:pl-0 md:pt-10" style={stagger(i)}>
                  <span aria-hidden="true" className="absolute left-0 top-[1px] size-[11px] rounded-full border border-brand-text bg-ground md:top-0" />
                  <p className="tnum t-caption font-semibold text-fg-muted">Paso {i + 1}</p>
                  <h3 className="t-subsection mt-2 text-fg">{s.title}</h3>
                  <p className="t-body-sm mt-2 text-fg-2">{s.text}</p>
                </li>
              ))}
            </ol>
            <p className="reveal mt-12">
              <Link href="/como-trabajamos" className="link link-underlined t-body font-semibold">
                Ver el método completo, la garantía y los cambios de alcance
              </Link>
            </p>
          </div>
        </Zone>

        {/* 08 · Modira Care */}
        <Zone labelledBy="care-title" className="overflow-x-clip">
          <div aria-hidden="true" className="glow glow-cool bottom-0 left-[4%] h-[300px] w-[420px] max-w-[70vw]" />
          <div className="container-l relative grid gap-12 lg:grid-cols-[minmax(0,0.9fr)_minmax(0,1.1fr)] lg:gap-16">
            <SectionHead
              id="care-title"
              eyebrow="Modira Care"
              title="Lo que entregamos, lo seguimos manteniendo."
              lead="Tres planes con precio, horas y alcance técnico publicados. El plan mínimo lo marca la complejidad de lo que hay que mantener."
            />
            <ul className="grid content-start gap-3">
              {CARE_PLANS.map((p, i) => (
                <li key={p.code} className="reveal panel grid gap-4 p-6" style={stagger(i)}>
                  <div className="flex flex-wrap items-baseline justify-between gap-x-6 gap-y-2">
                    <h3 className="t-subsection text-fg">{p.name}</h3>
                    <p className="text-fg">
                      <span className="t-stat">
                        <span className="count" data-count-to={p.price} data-count-suffix=" €">
                          {p.price} €
                        </span>
                      </span>
                      <span className="t-caption ml-2 text-fg-muted">/mes, IVA incluido</span>
                    </p>
                  </div>
                  <div className="grid grid-cols-[minmax(0,1fr)_auto] items-center gap-4">
                    <div
                      className="bar"
                      data-bar=""
                      role="progressbar"
                      aria-valuemin={0}
                      aria-valuemax={12}
                      aria-valuenow={p.hours}
                      aria-label={`Horas incluidas al mes en ${p.name}`}
                      style={{ ["--b" as string]: i }}
                    >
                      <span className="bar__fill block" style={{ ["--value" as string]: p.hours / 12 }} />
                    </div>
                    <p className="t-body-sm tnum w-[11ch] text-right text-fg-2">
                      hasta <span className="count" data-count-to={p.hours} data-count-duration="900" data-count-suffix=" h">{p.hours} h</span>
                    </p>
                  </div>
                  <p className="t-body-sm text-fg-muted">
                    Alcance {p.scope.toLowerCase()} · {p.tagline}
                  </p>
                </li>
              ))}
              <li className="reveal" style={stagger(3)}>
                <Link href="/mantenimiento" className="link link-underlined t-body mt-3 inline-block font-semibold">
                  Comparar planes, qué incluye y qué no
                </Link>
              </li>
            </ul>
          </div>
        </Zone>

        {/* 09 · Preguntas */}
        <Zone labelledBy="faq-title">
          <div className="container-l grid gap-12 lg:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)] lg:gap-16">
            <SectionHead
              id="faq-title"
              eyebrow="Preguntas frecuentes"
              title="Antes de pedir la auditoría."
              lead="Lo que más nos preguntan sobre el coste, el proceso y lo que pasa después de la entrega."
            />
            <Faq items={HOME_FAQS} />
          </div>
        </Zone>
      </div>
    </>
  );
}
