import {
  ArrowLeft,
  ArrowRight,
  CheckCircle2,
  ChevronDown,
  ChevronUp,
  ClipboardList,
  CreditCard,
  FileCheck,
  FileText,
  HelpCircle,
  LifeBuoy,
  Mail,
  Eye,
  Download,
  Check,
  X,
  Clock3,
  CirclePause,
  Rocket,
  PackageCheck,
  CircleCheck,
  ShieldCheck,
  UserRound,
  LayoutDashboard,
  MessageSquare,
  Search,
  Zap,
  Receipt,
  ExternalLink,
  Lock,
  AlertCircle,
} from "lucide-react";

import { useEffect, useState } from "react";
import { useLocation } from "wouter";

export default function UserGuide() {
  const [, setLocation] = useLocation();

  const [isOpen, setIsOpen] = useState(false);
  const [isScrolled, setIsScrolled] = useState(false);

  const [activeProjectStep, setActiveProjectStep] = useState(0);
  const [activeQuotationStep, setActiveQuotationStep] = useState(0);
  const [activeInvoiceStep, setActiveInvoiceStep] = useState(0);

  const [openFaq, setOpenFaq] = useState<number | null>(null);

  useEffect(() => {
    const handleScroll = () => {
      setIsScrolled(window.scrollY > 10);
    };

    window.addEventListener("scroll", handleScroll);

    return () => window.removeEventListener("scroll", handleScroll);
  }, []);

  /*
   * ============================================================
   * REVEAL DE ELEMENTOS
   * ============================================================
   */

  useEffect(() => {
    const elements = document.querySelectorAll<HTMLElement>(
      ".scroll-reveal-item"
    );

    if (!elements.length) return;

    const observer = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (entry.isIntersecting) {
            entry.target.classList.add("is-visible");
            observer.unobserve(entry.target);
          }
        });
      },
      {
        threshold: 0.1,
        rootMargin: "0px 0px -40px 0px",
      }
    );

    elements.forEach((element) => observer.observe(element));

    return () => observer.disconnect();
  }, []);

  /*
   * ============================================================
   * DATOS DEL FLUJO DE PROYECTOS
   * ============================================================
   */

  const projectSteps = [
    {
      status: "Pendiente",
      color: "gray",
      icon: Clock3,
      title: "Tu proyecto está en revisión",
      description:
        "El proyecto se encuentra pendiente mientras concretamos el alcance, revisamos tus necesidades y preparamos la propuesta correspondiente.",
      action:
        "En esta fase no tienes que hacer nada más que revisar la información cuando esté disponible.",
    },
    {
      status: "Pendiente",
      color: "gray",
      icon: FileCheck,
      title: "Recibes el presupuesto",
      description:
        "Cuando la solución está definida, el presupuesto aparece en tu Área de Cliente. Desde allí puedes consultar sus detalles, abrir la vista previa y revisar el documento PDF.",
      action:
        "Revisa los servicios, importes, condiciones y documentación antes de decidir.",
    },
    {
      status: "Activo",
      color: "green",
      icon: Rocket,
      title: "El proyecto comienza",
      description:
        "Una vez aceptado el presupuesto y confirmado el alcance, el proyecto pasa a Activo y el equipo técnico comienza la ejecución.",
      action:
        "Puedes consultar la evolución del proyecto desde tu Área de Cliente.",
    },
    {
      status: "Pausado",
      color: "yellow",
      icon: CirclePause,
      title: "El proyecto puede pausarse",
      description:
        "Este estado puede utilizarse cuando existe un imprevisto, necesitamos información adicional, el cliente solicita una pausa o existe alguna circunstancia que impide continuar temporalmente.",
      action:
        "Si necesitamos algo de tu parte, te lo comunicaremos para poder continuar.",
    },
    {
      status: "Entregado",
      color: "blue",
      icon: PackageCheck,
      title: "La solución está preparada",
      description:
        "El trabajo técnico ha terminado y el resultado está preparado para su entrega y demostración.",
      action:
        "Realizamos la demostración correspondiente y ponemos a tu disposición la información necesaria para finalizar el proyecto.",
    },
    {
      status: "Completado",
      color: "purple",
      icon: CircleCheck,
      title: "Proyecto completado",
      description:
        "Una vez finalizada la entrega y gestionado el pago correspondiente, el proyecto pasa a Completado.",
      action:
        "Puedes seguir consultando la información del proyecto desde tu Área de Cliente.",
    },
  ];

  /*
   * ============================================================
   * FLUJO PRESUPUESTOS
   * ============================================================
   */

  const quotationSteps = [
    {
      number: "01",
      title: "Aparece un nuevo presupuesto",
      description:
        "Cuando el presupuesto está preparado, podrás encontrarlo en el apartado Presupuestos de tu Área de Cliente.",
      icon: BellIcon,
    },
    {
      number: "02",
      title: "Revisa la propuesta",
      description:
        "Puedes consultar el proyecto asociado, fecha de emisión, validez, importe y estado del presupuesto.",
      icon: Eye,
    },
    {
      number: "03",
      title: "Abre la vista previa",
      description:
        "Desde las acciones puedes abrir una vista previa con la información principal de la propuesta y acceder al documento PDF.",
      icon: FileText,
    },
    {
      number: "04",
      title: "Decide qué hacer",
      description:
        "Si estás conforme, puedes aceptar el presupuesto. Si no deseas continuar con la propuesta, también puedes rechazarla.",
      icon: CheckCircle2,
    },
  ];

  /*
   * ============================================================
   * FLUJO FACTURACIÓN
   * ============================================================
   */

  const invoiceSteps = [
    {
      number: "01",
      title: "Se genera tu factura",
      description:
        "Cuando corresponde emitir la factura de tu proyecto, esta aparece en el apartado Facturación de tu Área de Cliente.",
      icon: Receipt,
    },
    {
      number: "02",
      title: "Consulta los datos",
      description:
        "Puedes consultar número de factura, proyecto asociado, fecha de emisión, vencimiento, importe y estado.",
      icon: Eye,
    },
    {
      number: "03",
      title: "Consulta o descarga el PDF",
      description:
        "Desde las acciones puedes abrir la factura, visualizar su documentación y descargar el PDF cuando esté disponible.",
      icon: Download,
    },
    {
      number: "04",
      title: "Realiza el pago",
      description:
        "Si la factura está pendiente o vencida, podrás iniciar el pago desde el botón correspondiente y continuar mediante la pasarela de pago segura.",
      icon: CreditCard,
    },
    {
      number: "05",
      title: "La factura pasa a pagada",
      description:
        "Una vez confirmado correctamente el pago, la factura pasa a estado Pagada y deja de estar pendiente de pago.",
      icon: CircleCheck,
    },
  ];

  /*
   * ============================================================
   * FAQ
   * ============================================================
   */

  const faqItems = [
    {
      question: "¿Tengo que crear yo el proyecto?",
      answer:
        "No necesariamente. Puedes crear directamente un proyecto desde tu Área de Cliente o podemos crearlo nosotros después de una auditoría y de haber concretado contigo las necesidades y el alcance del trabajo.",
    },
    {
      question: "¿Qué ocurre después de crear un proyecto?",
      answer:
        "El proyecto queda disponible en tu Área de Cliente. Si lo has creado tú, comienza en estado Pendiente. Nuestro equipo revisará la información y concretará contigo los detalles necesarios antes de preparar el presupuesto.",
    },
    {
      question: "¿Cuándo empieza realmente el proyecto?",
      answer:
        "El proyecto pasa a Activo cuando la solución está definida, el alcance está alineado con tus necesidades y el presupuesto correspondiente ha sido aceptado.",
    },
    {
      question: "¿Qué tengo que hacer cuando recibo un presupuesto?",
      answer:
        "Solo tienes que revisarlo. Puedes consultar sus datos, abrir la vista previa, acceder al PDF y comprobar servicios, importes y condiciones. Si estás conforme, puedes aceptarlo desde el Área de Cliente.",
    },
    {
      question: "¿Puedo rechazar un presupuesto?",
      answer:
        "Sí. Mientras el presupuesto esté pendiente puedes utilizar la opción de rechazarlo desde su vista de detalle.",
    },
    {
      question: "¿Qué ocurre cuando un proyecto pasa a Entregado?",
      answer:
        "Significa que el trabajo técnico está preparado para su entrega. En esta fase podemos realizar la demostración correspondiente y gestionar la parte final del proyecto.",
    },
    {
      question: "¿Cómo puedo pagar una factura?",
      answer:
        "Desde Facturación puedes abrir la factura o utilizar directamente la acción Pagar cuando esté disponible. El pago se realiza mediante la pasarela segura habilitada por Modira.",
    },
    {
      question: "¿Qué hago si tengo un problema con la plataforma?",
      answer:
        "Puedes utilizar el apartado Soporte para abrir un ticket, explicar el problema y realizar posteriormente el seguimiento de la solicitud.",
    },
  ];

  /*
   * ============================================================
   * COLORES ESTADOS
   * ============================================================
   */

  const getStatusClasses = (color: string) => {
    switch (color) {
      case "green":
        return {
          badge: "border-brand/40 bg-brand/10 text-brand-text",
          icon: "border border-brand/40 bg-surface text-brand-text",
          line: "bg-brand",
        };

      case "yellow":
        return {
          badge: "border-line bg-glass text-fg-2",
          icon: "border border-line bg-surface text-fg-2",
          line: "bg-line-strong",
        };

      case "blue":
        return {
          badge: "border-brand/40 bg-brand/10 text-brand-text",
          icon: "border border-brand/40 bg-surface text-brand-text",
          line: "bg-brand",
        };

      case "purple":
        return {
          badge: "border-brand/40 bg-brand/10 text-brand-text",
          icon: "border border-brand/40 bg-surface text-brand-text",
          line: "bg-brand",
        };

      default:
        return {
          badge: "border-line bg-glass text-fg-2",
          icon: "border border-line bg-surface text-fg-2",
          line: "bg-line-strong",
        };
    }
  };

  return (
    <div className="min-h-screen bg-ground text-fg">

      {/* ========================================================
          ANIMACIONES
          ======================================================== */}

      <style>{`
        .scroll-reveal-item {
          opacity: 0;
          transform: translateY(24px);
          transition:
            opacity 700ms ease-out,
            transform 700ms cubic-bezier(0.22, 1, 0.36, 1);
          will-change: transform, opacity;
        }

        .scroll-reveal-item.is-visible {
          opacity: 1;
          transform: translateY(0);
        }

        .guide-pulse {
          animation: guidePulse 3s ease-in-out infinite;
        }

        .guide-float {
          animation: guideFloat 4s ease-in-out infinite;
        }

        @keyframes guidePulse {
          0%, 100% {
            transform: scale(1);
            opacity: .45;
          }

          50% {
            transform: scale(1.08);
            opacity: .8;
          }
        }

        @keyframes guideFloat {
          0%, 100% {
            transform: translateY(0);
          }

          50% {
            transform: translateY(-6px);
          }
        }

        @media (prefers-reduced-motion: reduce) {
          .scroll-reveal-item {
            opacity: 1 !important;
            transform: none !important;
            transition: none !important;
          }

          .guide-pulse,
          .guide-float {
            animation: none !important;
          }
        }
      `}</style>

      {/* ========================================================
    HEADER
    ======================================================== */}


      {/* ========================================================
          HERO
          ======================================================== */}

      <section className="overflow-hidden border-b border-line-subtle bg-ground pt-24 md:pt-28">

        <div className="container-l pb-14 pt-4 md:pb-16">

          <div className="flex items-center justify-between gap-10">

            {/* Texto */}
            <div className="min-w-0">

              <p className="text-sm font-semibold uppercase tracking-[0.16em] text-copper">
                Guía del Área de Cliente
              </p>

              <h1 className="mt-3 text-[40px] md:text-[44px] lg:text-[47px] font-semibold text-white leading-[1.25]">
                Todo lo que ocurre con tu proyecto, en un solo lugar
              </h1>

              <p className="mt-7 text-[17px] md:text-[18px] text-fg-2 leading-[1.5] max-w-[650px]">
                Te explicamos qué encontrarás en tu Área de Cliente, cómo
                evolucionan tus proyectos y qué hacer cuando recibes un
                presupuesto, una factura o necesitas contactar con Modira.
              </p>

            </div>

            {/* Visual dinámico */}
            <div className="hidden md:flex relative w-[280px] h-[190px] shrink-0 items-center justify-center mr-10 lg:mr-16">

              {/* Anillos */}
              <div className="absolute w-[150px] h-[150px] rounded-full border border-white/[0.10]" />

              <div className="absolute w-[115px] h-[115px] rounded-full border border-white/[0.13]" />

              <div className="absolute w-[180px] h-[180px] rounded-full border border-dashed border-white/[0.10] animate-[rotateGuide_20s_linear_infinite] motion-reduce:animate-none" />

              {/* Conexiones */}
              <svg
                className="absolute inset-0 h-full w-full overflow-visible"
                viewBox="0 0 280 190"
                fill="none"
              >

                <path
                  d="M140 95 C140 65 140 43 140 20"
                  stroke="rgba(255,255,255,0.30)"
                  strokeWidth="1.3"
                />

                <path
                  d="M154 84 C177 67 201 53 238 52"
                  stroke="rgba(255,255,255,0.30)"
                  strokeWidth="1.3"
                />

                <path
                  d="M154 106 C178 123 202 137 238 138"
                  stroke="rgba(255,255,255,0.30)"
                  strokeWidth="1.3"
                />

                <path
                  d="M126 84 C102 67 78 53 42 52"
                  stroke="rgba(255,255,255,0.30)"
                  strokeWidth="1.3"
                />

                <path
                  d="M126 106 C102 123 78 137 42 138"
                  stroke="rgba(255,255,255,0.30)"
                  strokeWidth="1.3"
                />

                <circle r="2" fill="rgba(255,255,255,0.9)">
                  <animateMotion
                    dur="2.8s"
                    repeatCount="indefinite"
                    path="M140 95 C140 65 140 43 140 20"
                  />
                </circle>

                <circle r="1.7" fill="rgba(255,255,255,0.85)">
                  <animateMotion
                    dur="3.2s"
                    begin="0.8s"
                    repeatCount="indefinite"
                    path="M154 84 C177 67 201 53 238 52"
                  />
                </circle>

                <circle r="1.7" fill="rgba(255,255,255,0.85)">
                  <animateMotion
                    dur="3.4s"
                    begin="1.2s"
                    repeatCount="indefinite"
                    path="M154 106 C178 123 202 137 238 138"
                  />
                </circle>

                <circle r="1.7" fill="rgba(255,255,255,0.85)">
                  <animateMotion
                    dur="3.3s"
                    begin="0.4s"
                    repeatCount="indefinite"
                    path="M126 84 C102 67 78 53 42 52"
                  />
                </circle>

                <circle r="1.7" fill="rgba(255,255,255,0.85)">
                  <animateMotion
                    dur="3.5s"
                    begin="1.4s"
                    repeatCount="indefinite"
                    path="M126 106 C102 123 78 137 42 138"
                  />
                </circle>

              </svg>

              {/* Núcleo */}
              <div className="absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2">

                <div className="absolute -inset-4 rounded-full border border-white/[0.10] guide-pulse" />

                <div className="relative flex h-[62px] w-[62px] items-center justify-center rounded-full border border-white/25 bg-surface/80 backdrop-blur-md">

                  <LayoutDashboard className="h-6 w-6 text-white/90" />

                </div>

              </div>

              {/* Nodo superior */}
              <div className="absolute top-[4px] left-1/2 -translate-x-1/2">
                <FlowNode icon={FileText} />
              </div>

              {/* Nodo derecha */}
              <div className="absolute right-[7px] top-[35px]">
                <FlowNode icon={CreditCard} />
              </div>

              {/* Nodo derecha inferior */}
              <div className="absolute right-[7px] bottom-[35px]">
                <FlowNode icon={LifeBuoy} />
              </div>

              {/* Nodo izquierda */}
              <div className="absolute left-[7px] top-[35px]">
                <FlowNode icon={ClipboardList} />
              </div>

              {/* Nodo izquierda inferior */}
              <div className="absolute left-[7px] bottom-[35px]">
                <FlowNode icon={ShieldCheck} />
              </div>

            </div>
          </div>
        </div>

        <style>{`
          @keyframes rotateGuide {
            from {
              transform: rotate(0deg);
            }

            to {
              transform: rotate(360deg);
            }
          }
        `}</style>

      </section>

      <div>

        {/* ========================================================
            INTRO
            ======================================================== */}

        <section
          id="como-funciona"
          className="relative bg-ground py-14 md:py-20"
        >
          <div className="container-l">

            <div className="mx-auto max-w-4xl text-center">

              <p className="scroll-reveal-item text-sm font-semibold uppercase tracking-[0.16em] text-copper">
                Una guía sencilla
              </p>

              <h2 className="scroll-reveal-item mt-3 text-3xl font-semibold text-fg md:text-4xl">
                ¿Qué encontrarás en tu Área de Cliente?
              </h2>

              <p className="scroll-reveal-item mt-5 text-base leading-relaxed text-fg-2 md:text-lg">
                Tu Área de Cliente reúne en un único espacio la información
                relacionada con tus proyectos, presupuestos, facturas y
                solicitudes de soporte. De esta forma puedes consultar qué
                está ocurriendo y qué acción necesitas realizar en cada
                momento.
              </p>

            </div>

            <div className="mx-auto mt-12 grid max-w-6xl gap-6 md:grid-cols-2 lg:grid-cols-4">

              {[
                {
                  icon: Zap,
                  title: "Proyectos",
                  text: "Consulta tus proyectos y sigue su evolución mediante sus diferentes estados.",
                  id: "proyectos",
                },
                {
                  icon: FileText,
                  title: "Presupuestos",
                  text: "Consulta tus propuestas comerciales, revisa sus detalles y decide si aceptarlas.",
                  id: "presupuestos",
                },
                {
                  icon: CreditCard,
                  title: "Facturación",
                  text: "Consulta tus facturas, revisa su estado, accede a sus documentos y realiza el pago.",
                  id: "facturacion",
                },
                {
                  icon: LifeBuoy,
                  title: "Soporte",
                  text: "Abre tickets y realiza el seguimiento de las incidencias o consultas.",
                  id: "soporte",
                },
              ].map((item) => (
                <button
                  key={item.title}
                  type="button"
                  onClick={() =>
                    document
                      .getElementById(item.id)
                      ?.scrollIntoView({ behavior: "smooth" })
                  }
                  className="scroll-reveal-item group rounded-[14px] border border-line bg-glass p-7 text-left transition-all duration-300 hover:-translate-y-1 hover:border-line-strong"
                >
                  <div className="mb-5 flex h-12 w-12 items-center justify-center rounded-lg bg-brand/10 text-brand-text transition group-hover:bg-brand/20 group-hover:text-white">
                    <item.icon className="h-6 w-6" />
                  </div>

                  <h3 className="text-xl font-semibold text-fg">
                    {item.title}
                  </h3>

                  <p className="mt-2 leading-relaxed text-fg-2">
                    {item.text}
                  </p>

                  <span className="mt-5 inline-flex items-center text-sm font-semibold text-brand-text">
                    Saber más
                    <ArrowRight className="ml-1 h-4 w-4 transition-transform group-hover:translate-x-1" />
                  </span>
                </button>
              ))}

            </div>

          </div>
        </section>

        {/* ========================================================
            PROYECTOS
            ======================================================== */}

        <section
          id="proyectos"
          className="relative border-y border-line-subtle bg-ground-deep py-16 md:py-24"
        >
          <div className="container-l">

            <div className="mx-auto max-w-4xl text-center">

              <p className="scroll-reveal-item text-sm font-semibold uppercase tracking-[0.16em] text-copper">
                Mis proyectos
              </p>

              <h2 className="scroll-reveal-item mt-3 text-3xl font-semibold text-fg md:text-4xl">
                Sigue tu proyecto desde que nace hasta que termina
              </h2>

              <p className="scroll-reveal-item mt-4 text-fg-2 md:text-lg">
                El estado del proyecto te permite saber en qué punto se
                encuentra el trabajo y qué está ocurriendo en cada etapa.
              </p>

            </div>

            {/* FLUJO */}
            <div className="scroll-reveal-item mx-auto mt-14 max-w-6xl rounded-[20px] border border-line bg-surface p-6 md:p-10">

              {/* Línea de estados */}
              <div className="relative">

                <div className="absolute left-0 right-0 top-[21px] hidden h-0.5 bg-line md:block" />

                <div
                  className="absolute left-0 top-[21px] hidden h-0.5 bg-brand transition-all duration-500 md:block"
                  style={{
                    width: `${(activeProjectStep / (projectSteps.length - 1)) * 100}%`,
                  }}
                />

                <div className="relative grid gap-5 md:grid-cols-6">

                  {projectSteps.map((step, index) => {
                    const classes = getStatusClasses(step.color);

                    const Icon = step.icon;

                    return (
                      <button
                        key={step.status + index}
                        type="button"
                        onClick={() => setActiveProjectStep(index)}
                        className="group flex flex-col items-center text-center"
                      >
                        <div
                          className={`relative z-10 flex h-[44px] w-[44px] items-center justify-center rounded-full transition-all duration-300 ${
                            index <= activeProjectStep
                              ? "border border-brand bg-brand text-white"
                              : `${classes.icon}`
                          } ${
                            index === activeProjectStep
                              ? "scale-110"
                              : ""
                          }`}
                        >
                          <Icon className="h-5 w-5" />
                        </div>

                        <span
                          className={`mt-3 text-xs font-semibold transition-colors ${
                            index === activeProjectStep
                              ? "text-fg"
                              : "text-fg-muted"
                          }`}
                        >
                          {step.status}
                        </span>
                      </button>
                    );
                  })}

                </div>
              </div>

              {/* Detalle */}
              <div className="mt-10 grid gap-8 md:grid-cols-[180px_1fr]">

                <div className="flex justify-center md:justify-start">

                  <div
                    className={`flex h-32 w-32 flex-col items-center justify-center rounded-[20px] ${
                      getStatusClasses(projectSteps[activeProjectStep].color)
                        .icon
                    }`}
                  >
                    {(() => {
                      const Icon = projectSteps[activeProjectStep].icon;

                      return <Icon className="h-9 w-9" />;
                    })()}

                    <span className="mt-2 text-sm font-semibold">
                      {projectSteps[activeProjectStep].status}
                    </span>
                  </div>

                </div>

                <div>

                  <p className="text-sm font-semibold text-brand-text">
                    Estado {activeProjectStep + 1} de {projectSteps.length}
                  </p>

                  <h3 className="mt-1 text-2xl font-semibold text-fg md:text-3xl">
                    {projectSteps[activeProjectStep].title}
                  </h3>

                  <p className="mt-4 leading-relaxed text-fg-2">
                    {projectSteps[activeProjectStep].description}
                  </p>

                  <div className="mt-5 flex items-start gap-3 rounded-lg border border-line bg-glass p-4">

                    <HelpCircle className="mt-0.5 h-5 w-5 flex-shrink-0 text-brand-text" />

                    <p className="text-sm leading-relaxed text-fg-2">
                      <strong className="text-fg">
                        ¿Qué tienes que hacer?
                      </strong>{" "}
                      {projectSteps[activeProjectStep].action}
                    </p>

                  </div>

                </div>

              </div>

              {/* Navegación */}
              <div className="mt-8 flex items-center justify-between border-t border-line pt-6">

                <button
                  type="button"
                  disabled={activeProjectStep === 0}
                  onClick={() =>
                    setActiveProjectStep((current) =>
                      Math.max(current - 1, 0)
                    )
                  }
                  className="inline-flex items-center gap-2 rounded-lg border border-line px-4 py-2.5 text-sm font-semibold text-fg-2 transition hover:bg-glass-strong disabled:cursor-not-allowed disabled:opacity-40"
                >
                  <ArrowLeft className="h-4 w-4" />
                  Anterior
                </button>

                <span className="text-xs font-medium text-fg-muted">
                  Pulsa cada estado para conocerlo
                </span>

                <button
                  type="button"
                  disabled={activeProjectStep === projectSteps.length - 1}
                  onClick={() =>
                    setActiveProjectStep((current) =>
                      Math.min(current + 1, projectSteps.length - 1)
                    )
                  }
                  className="inline-flex items-center gap-2 rounded-lg border border-line-strong px-4 py-2.5 text-sm font-semibold text-fg transition hover:bg-glass-strong disabled:cursor-not-allowed disabled:opacity-40"
                >
                  Siguiente
                  <ArrowRight className="h-4 w-4" />
                </button>

              </div>

            </div>

            {/* Explicación creación */}
            <div className="mx-auto mt-8 grid max-w-6xl gap-6 md:grid-cols-2">

              <div className="scroll-reveal-item rounded-[14px] border border-line bg-surface p-7">

                <div className="mb-5 flex h-11 w-11 items-center justify-center rounded-lg bg-brand/10 text-brand-text">
                  <UserRound className="h-5 w-5" />
                </div>

                <h3 className="text-xl font-semibold text-fg">
                  Si tú creas el proyecto
                </h3>

                <p className="mt-3 leading-relaxed text-fg-2">
                  Puedes crear un proyecto desde tu Área de Cliente
                  proporcionando una descripción detallada de lo que
                  necesitas. Nuestro equipo revisará la información y podrá
                  concretar o mejorar la descripción para reflejar mejor el
                  alcance acordado.
                </p>

                <div className="mt-5 flex items-center gap-2 text-sm font-semibold text-brand-text">
                  Crear proyecto
                  <ArrowRight className="h-4 w-4" />
                  Revisión
                  <ArrowRight className="h-4 w-4" />
                  Presupuesto
                </div>

              </div>

              <div className="scroll-reveal-item rounded-[14px] border border-line bg-surface p-7">

                <div className="mb-5 flex h-11 w-11 items-center justify-center rounded-lg bg-brand/10 text-brand-text">
                  <ClipboardList className="h-5 w-5" />
                </div>

                <h3 className="text-xl font-semibold text-fg">
                  Si empezamos con una auditoría
                </h3>

                <p className="mt-3 leading-relaxed text-fg-2">
                  Primero analizamos contigo tus necesidades y procesos.
                  Cuando el alcance está suficientemente definido, nuestro
                  equipo crea el proyecto en el Área de Cliente para que
                  puedas consultarlo y seguir su evolución.
                </p>

                <div className="mt-5 flex items-center gap-2 text-sm font-semibold text-brand-text">
                  Auditoría
                  <ArrowRight className="h-4 w-4" />
                  Análisis
                  <ArrowRight className="h-4 w-4" />
                  Proyecto
                </div>

              </div>

            </div>
            {/* DETALLE DEL PROYECTO */}
            <div className="scroll-reveal-item mx-auto mt-8 max-w-6xl rounded-[20px] border border-line bg-surface p-7 md:p-9">

              <div className="flex flex-col gap-7 md:flex-row">

                <div className="flex h-14 w-14 flex-shrink-0 items-center justify-center rounded-[14px] bg-brand/10 text-brand-text">
                  <Eye className="h-7 w-7" />
                </div>

                <div className="flex-1">

                  <p className="text-sm font-semibold uppercase tracking-[0.16em] text-copper">
                    Vista del proyecto
                  </p>

                  <h3 className="mt-2 text-2xl font-semibold text-fg">
                    Al entrar en un proyecto, tienes toda su información a mano
                  </h3>

                  <p className="mt-3 max-w-4xl leading-relaxed text-fg-2">
                    Desde <em className="text-fg">Mis Proyectos</em>, verás toda la información básica de tus proyectos. 
                    Puedes abrir cualquier proyecto mediante el botón<em className="text-fg"> Ver</em>, ahí encontrarás la información necesaria para
                    consultar su evolución y mantenerte al día durante todo el trabajo:
                  </p>

                  <div className="mt-6 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">

                    <div className="rounded-lg border border-line bg-glass p-4">
                      <div className="flex items-center gap-2 text-sm font-semibold text-fg">
                        <FileText className="h-4 w-4 text-brand-text" />
                        Información
                      </div>
                      <p className="mt-2 text-sm leading-relaxed text-fg-2">
                        Consulta la descripción, estado y fechas de inicio y finalización.
                      </p>
                    </div>

                    <div className="rounded-lg border border-line bg-glass p-4">
                      <div className="flex items-center gap-2 text-sm font-semibold text-fg">
                        <Download className="h-4 w-4 text-brand-text" />
                        Documentos
                      </div>
                      <p className="mt-2 text-sm leading-relaxed text-fg-2">
                        Accede a los documentos PDF asociados al proyecto y descárgalos cuando estén disponibles.
                      </p>
                    </div>

                    <div className="rounded-lg border border-line bg-glass p-4">
                      <div className="flex items-center gap-2 text-sm font-semibold text-fg">
                        <ClipboardList className="h-4 w-4 text-brand-text" />
                        Solicitudes de cambio
                      </div>
                      <p className="mt-2 text-sm leading-relaxed text-fg-2">
                        Realiza solicitudes de cambio y consulta si tienes solicitudes abiertas y revisa su estado.
                      </p>
                    </div>

                    <div className="rounded-lg border border-line bg-glass p-4">
                      <div className="flex items-center gap-2 text-sm font-semibold text-fg">
                        <MessageSquare className="h-4 w-4 text-brand-text" />
                        Observaciones
                      </div>
                      <p className="mt-2 text-sm leading-relaxed text-fg-2">
                        Consulta las observaciones que el trabajador haya añadido sobre tus solicitudes.
                      </p>
                    </div>

                  </div>

                  {/* <div className="mt-6 flex items-start gap-3 rounded-lg border border-line bg-surface p-4">

                    <HelpCircle className="mt-0.5 h-5 w-5 flex-shrink-0 text-brand-text" />

                    <p className="text-sm leading-relaxed text-fg-2">
                      <strong className="text-fg">
                        Consejo:
                      </strong>{" "}
                      entra en la vista de detalle del proyecto cuando quieras
                      consultar su información, revisar documentación o comprobar
                      si existe alguna actualización o solicitud relacionada.
                    </p>

                  </div> */}

                </div>

              </div>

            </div>
          </div>
        </section>

        {/* ========================================================
            PRESUPUESTOS
            ======================================================== */}

        <section
          id="presupuestos"
          className="relative bg-ground py-16 md:py-24"
        >
          <div className="container-l">

            <div className="mx-auto max-w-4xl text-center">

              <p className="scroll-reveal-item text-sm font-semibold uppercase tracking-[0.16em] text-copper">
                Presupuestos
              </p>

              <h2 className="scroll-reveal-item mt-3 text-3xl font-semibold text-fg md:text-4xl">
                Cuando recibas un presupuesto, todo estará preparado para que puedas revisarlo
              </h2>

              <p className="scroll-reveal-item mt-4 text-fg-2 md:text-lg">
                El apartado de Presupuestos te permite saber qué propuestas
                están pendientes y cuáles ya han sido aceptadas.
              </p>

            </div>

            {/* Tarjetas resumen */}
            <div className="scroll-reveal-item mx-auto mt-12 grid max-w-4xl gap-5 md:grid-cols-2">

              <div className="rounded-[14px] border border-line bg-surface p-6">

                <div className="flex items-center gap-4">

                  <div className="flex h-12 w-12 items-center justify-center rounded-lg border border-line bg-glass-strong text-fg-2">
                    <Clock3 className="h-6 w-6" />
                  </div>

                  <div>
                    <p className="text-sm font-semibold text-fg-2">
                      Pendientes
                    </p>

                    <p className="text-2xl font-semibold text-fg">
                      Presupuestos por revisar
                    </p>
                  </div>

                </div>

              </div>

              <div className="rounded-[14px] border border-line bg-surface p-6">

                <div className="flex items-center gap-4">

                  <div className="flex h-12 w-12 items-center justify-center rounded-lg border border-brand/40 bg-brand/10 text-brand-text">
                    <CheckCircle2 className="h-6 w-6" />
                  </div>

                  <div>
                    <p className="text-sm font-semibold text-brand-text">
                      Aceptados
                    </p>

                    <p className="text-2xl font-semibold text-fg">
                      Propuestas aprobadas
                    </p>
                  </div>

                </div>

              </div>

            </div>

            {/* Simulación tabla */}
            <div className="scroll-reveal-item mx-auto mt-8 max-w-6xl overflow-hidden rounded-[20px] border border-line bg-surface">

              <div className="border-b border-line bg-glass px-6 py-5">

                <div className="flex items-center justify-between">

                  <div>
                    <h3 className="font-semibold text-fg">
                      Tus presupuestos
                    </h3>

                    <p className="mt-1 text-sm text-fg-muted">
                      Ejemplo de la información que encontrarás
                    </p>
                  </div>

                  <FileText className="h-6 w-6 text-brand-text" />

                </div>

              </div>

              <div className="hidden overflow-x-auto md:block">

                <table className="w-full text-left text-sm">

                  <thead className="border-b border-line bg-surface">

                    <tr>
                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Nº presupuesto
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Proyecto
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Emisión
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Validez
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Importe
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Estado
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Acciones
                      </th>
                    </tr>

                  </thead>

                  <tbody>

                    <tr className="border-b border-line">

                      <td className="px-5 py-5 font-semibold text-fg">
                        PRES-26-AAAA
                      </td>

                      <td className="px-5 py-5 text-fg-2">
                        Automatización comercial
                      </td>

                      <td className="px-5 py-5 text-fg-2">
                        20/08/2026
                      </td>

                      <td className="px-5 py-5 text-fg-2">
                        30/08/2026
                      </td>

                      <td className="px-5 py-5 font-semibold text-fg">
                        1.250 €
                      </td>

                      <td className="px-5 py-5">

                        <span className="inline-flex rounded-full border border-line bg-glass px-3 py-1 text-xs font-semibold text-fg-2">
                          Pendiente
                        </span>

                      </td>

                      <td className="px-5 py-5">

                        <div className="flex items-center gap-2">

                          <button
                            type="button"
                            onClick={() => setActiveQuotationStep(2)}
                            className="rounded-lg border border-line p-2 text-brand-text transition hover:bg-glass-strong"
                            title="Ver presupuesto"
                          >
                            <Eye className="h-4 w-4" />
                          </button>

                          <button
                            type="button"
                            onClick={() => setActiveQuotationStep(2)}
                            className="rounded-lg border border-line p-2 text-brand-text transition hover:bg-glass-strong"
                            title="Descargar PDF"
                          >
                            <Download className="h-4 w-4" />
                          </button>

                        </div>

                      </td>

                    </tr>

                  </tbody>

                </table>

              </div>

              {/* Móvil */}
              <div className="p-5 md:hidden">

                <div className="rounded-[14px] border border-line p-5">

                  <div className="flex items-start justify-between gap-4">

                    <div>
                      <p className="text-xs font-semibold text-fg-muted">
                        Nº presupuesto
                      </p>

                      <p className="mt-1 font-semibold text-fg">
                        PRES-26-AAAA
                      </p>
                    </div>

                    <span className="rounded-full border border-line bg-glass px-3 py-1 text-xs font-semibold text-fg-2">
                      Pendiente
                    </span>

                  </div>

                  <p className="mt-4 text-sm font-medium text-fg">
                    Automatización comercial
                  </p>

                  <p className="mt-1 text-sm text-fg-2">
                    Importe: <strong>1.250 €</strong>
                  </p>

                  <div className="mt-5 flex gap-2">

                    <button
                      type="button"
                      onClick={() => setActiveQuotationStep(2)}
                      className="flex-1 rounded-lg border border-line py-2 text-sm font-semibold text-brand-text"
                    >
                      Ver
                    </button>

                    <button
                      type="button"
                      onClick={() => setActiveQuotationStep(2)}
                      className="flex-1 rounded-lg border border-line py-2 text-sm font-semibold text-brand-text"
                    >
                      PDF
                    </button>

                  </div>

                </div>

              </div>

            </div>

            {/* Flujo interactivo */}
            <div className="scroll-reveal-item mx-auto mt-10 max-w-5xl rounded-[20px] border border-line bg-surface p-7 text-white md:p-10">

              <div className="grid gap-8 md:grid-cols-[1fr_260px] md:items-center">

                <div>

                  <p className="text-sm font-semibold uppercase tracking-[0.16em] text-copper">
                    Qué ocurre después
                  </p>

                  <h3 className="mt-2 text-2xl font-semibold md:text-3xl">
                    {quotationSteps[activeQuotationStep].title}
                  </h3>

                  <p className="mt-4 leading-relaxed text-fg-2">
                    {quotationSteps[activeQuotationStep].description}
                  </p>

                  <div className="mt-6 flex gap-2">

                    {quotationSteps.map((_, index) => (
                      <button
                        key={index}
                        type="button"
                        aria-label={`Paso ${index + 1}`}
                        onClick={() => setActiveQuotationStep(index)}
                        className={`relative h-2 rounded-full transition-all before:absolute before:-inset-x-2 before:-inset-y-[9px] before:content-[""] ${
                          index === activeQuotationStep
                            ? "w-8 bg-fg"
                            : "w-2 bg-line-strong"
                        }`}
                      />
                    ))}

                  </div>

                </div>

                <div className="flex justify-center">

                  <div className="guide-float flex h-32 w-32 flex-col items-center justify-center rounded-[20px] border border-line bg-glass-strong">

                    {(() => {
                      const Icon = quotationSteps[activeQuotationStep].icon;

                      return <Icon className="h-9 w-9" />;
                    })()}

                    <span className="mt-3 text-xs font-semibold text-fg-2">
                      PASO {quotationSteps[activeQuotationStep].number}
                    </span>

                  </div>

                </div>

              </div>

              <div className="mt-8 flex justify-between border-t border-line pt-6">

                <button
                  type="button"
                  disabled={activeQuotationStep === 0}
                  onClick={() =>
                    setActiveQuotationStep((current) =>
                      Math.max(current - 1, 0)
                    )
                  }
                  className="inline-flex items-center gap-2 rounded-lg border border-line px-4 py-2.5 text-sm font-semibold text-fg-2 transition hover:bg-glass-strong disabled:opacity-30"
                >
                  <ArrowLeft className="h-4 w-4" />
                  Anterior
                </button>

                <button
                  type="button"
                  disabled={activeQuotationStep === quotationSteps.length - 1}
                  onClick={() =>
                    setActiveQuotationStep((current) =>
                      Math.min(current + 1, quotationSteps.length - 1)
                    )
                  }
                  className="inline-flex items-center gap-2 rounded-lg border border-line-strong px-4 py-2.5 text-sm font-semibold text-fg transition hover:bg-glass-strong disabled:opacity-30"
                >
                  Siguiente
                  <ArrowRight className="h-4 w-4" />
                </button>

              </div>

            </div>

            {/* Vista previa */}
            <div className="mx-auto mt-8 max-w-5xl">

              <div className="scroll-reveal-item rounded-[14px] border border-line bg-glass p-6 md:p-7">

                <div className="flex flex-col gap-5 md:flex-row md:items-center">

                  <div className="flex h-12 w-12 flex-shrink-0 items-center justify-center rounded-lg bg-brand/10 text-brand-text">
                    <Eye className="h-6 w-6" />
                  </div>

                  <div className="flex-1">

                    <h3 className="font-semibold text-fg">
                      ¿Qué puedes hacer desde la vista del presupuesto?
                    </h3>

                    <p className="mt-1 text-sm leading-relaxed text-fg-2">
                      La vista de detalle te permite revisar la propuesta
                      antes de tomar una decisión. Desde ella puedes
                      consultar la información disponible, acceder al PDF,
                      descargarlo y, mientras esté pendiente, aceptar o
                      rechazar el presupuesto.
                    </p>

                  </div>

                  <div className="flex flex-wrap gap-2">

                    <span className="inline-flex items-center gap-1.5 rounded-lg border border-line bg-surface px-3 py-2 text-xs font-semibold text-fg-2">
                      <Eye className="h-3.5 w-3.5" />
                      Ver
                    </span>

                    <span className="inline-flex items-center gap-1.5 rounded-lg border border-line bg-surface px-3 py-2 text-xs font-semibold text-fg-2">
                      <Download className="h-3.5 w-3.5" />
                      PDF
                    </span>

                    <span className="inline-flex items-center gap-1.5 rounded-lg border border-brand/40 bg-brand/15 px-3 py-2 text-xs font-semibold text-fg">
                      <Check className="h-3.5 w-3.5" />
                      Aceptar
                    </span>

                    <span className="inline-flex items-center gap-1.5 rounded-lg border border-danger/40 px-3 py-2 text-xs font-semibold text-danger">
                      <X className="h-3.5 w-3.5" />
                      Rechazar
                    </span>

                  </div>

                </div>

              </div>

            </div>

          </div>
        </section>

        {/* ========================================================
            FACTURACIÓN
            ======================================================== */}

        <section
          id="facturacion"
          className="relative border-y border-line-subtle bg-ground-deep py-16 md:py-24"
        >
          <div className="container-l">

            <div className="mx-auto max-w-4xl text-center">

              <p className="scroll-reveal-item text-sm font-semibold uppercase tracking-[0.16em] text-copper">
                Facturación
              </p>

              <h2 className="scroll-reveal-item mt-3 text-3xl font-semibold text-fg md:text-4xl">
                Consulta y paga tus facturas desde el mismo espacio
              </h2>

              <p className="scroll-reveal-item mt-4 text-fg-2 md:text-lg">
                Cuando tengas facturas disponibles podrás consultar su estado,
                revisar la documentación y realizar el pago cuando corresponda.
              </p>

            </div>

            {/* Resumen */}
            <div className="scroll-reveal-item mx-auto mt-12 grid max-w-4xl gap-5 md:grid-cols-2">

              <div className="rounded-[14px] border border-line bg-surface p-6">

                <div className="flex items-center gap-4">

                  <div className="flex h-12 w-12 items-center justify-center rounded-lg border border-line bg-glass-strong text-fg-2">
                    <Clock3 className="h-6 w-6" />
                  </div>

                  <div>
                    <p className="text-sm font-semibold text-fg-2">
                      Pendientes
                    </p>

                    <p className="text-2xl font-semibold text-fg">
                      Facturas por pagar
                    </p>
                  </div>

                </div>

              </div>

              <div className="rounded-[14px] border border-line bg-surface p-6">

                <div className="flex items-center gap-4">

                  <div className="flex h-12 w-12 items-center justify-center rounded-lg border border-brand/40 bg-brand/10 text-brand-text">
                    <CheckCircle2 className="h-6 w-6" />
                  </div>

                  <div>
                    <p className="text-sm font-semibold text-brand-text">
                      Pagadas
                    </p>

                    <p className="text-2xl font-semibold text-fg">
                      Facturas abonadas
                    </p>
                  </div>

                </div>

              </div>

            </div>

            {/* Tabla */}
            <div className="scroll-reveal-item mx-auto mt-8 max-w-6xl overflow-hidden rounded-[20px] border border-line bg-surface">

              <div className="border-b border-line bg-glass px-6 py-5">

                <div className="flex items-center justify-between">

                  <div>
                    <h3 className="font-semibold text-fg">
                      Tus facturas
                    </h3>

                    <p className="mt-1 text-sm text-fg-muted">
                      Ejemplo de la información disponible
                    </p>
                  </div>

                  <Receipt className="h-6 w-6 text-brand-text" />

                </div>

              </div>

              <div className="hidden overflow-x-auto md:block">

                <table className="w-full text-left text-sm">

                  <thead className="border-b border-line">

                    <tr>
                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Nº factura
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Proyecto
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Emisión
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Vencimiento
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Importe
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Estado
                      </th>

                      <th className="px-5 py-4 font-semibold text-fg-2">
                        Acciones
                      </th>
                    </tr>

                  </thead>

                  <tbody>

                    <tr className="border-b border-line">

                      <td className="px-5 py-5 font-semibold text-fg">
                        MODIRA-26-AAAA
                      </td>

                      <td className="px-5 py-5 text-fg-2">
                        Automatización comercial
                      </td>

                      <td className="px-5 py-5 text-fg-2">
                        01/09/2026
                      </td>

                      <td className="px-5 py-5 text-fg-2">
                        15/09/2026
                      </td>

                      <td className="px-5 py-5 font-semibold text-fg">
                        1.512,50 €
                      </td>

                      <td className="px-5 py-5">

                        <span className="inline-flex rounded-full border border-line bg-glass px-3 py-1 text-xs font-semibold text-fg-2">
                          Pendiente
                        </span>

                      </td>

                      <td className="px-5 py-5">

                        <div className="flex items-center gap-2">

                          <button
                            type="button"
                            onClick={() => setActiveInvoiceStep(2)}
                            className="rounded-lg border border-line p-2 text-brand-text transition hover:bg-glass-strong"
                            title="Ver factura"
                          >
                            <Eye className="h-4 w-4" />
                          </button>

                          <button
                            type="button"
                            onClick={() => setActiveInvoiceStep(2)}
                            className="rounded-lg border border-line p-2 text-brand-text transition hover:bg-glass-strong"
                            title="Descargar PDF"
                          >
                            <Download className="h-4 w-4" />
                          </button>

                          <button
                            type="button"
                            onClick={() => setActiveInvoiceStep(3)}
                            className="rounded-lg border border-brand/40 bg-brand/15 px-3 py-2 text-xs font-semibold text-fg transition hover:bg-brand/25"
                          >
                            Pagar
                          </button>

                        </div>

                      </td>

                    </tr>

                  </tbody>

                </table>

              </div>

              {/* Móvil */}
              <div className="p-5 md:hidden">

                <div className="rounded-[14px] border border-line p-5">

                  <div className="flex items-start justify-between gap-4">

                    <div>
                      <p className="text-xs font-semibold text-fg-muted">
                        Nº factura
                      </p>

                      <p className="mt-1 break-all font-semibold text-fg">
                        MODIRA-26-AAAA
                      </p>
                    </div>

                    <span className="rounded-full border border-line bg-glass px-3 py-1 text-xs font-semibold text-fg-2">
                      Pendiente
                    </span>

                  </div>

                  <p className="mt-4 text-sm text-fg-2">
                    Automatización comercial
                  </p>

                  <p className="mt-1 text-sm text-fg-2">
                    Importe: <strong>1.512,50 €</strong>
                  </p>

                  <div className="mt-5 grid grid-cols-3 gap-2">

                    <button
                      type="button"
                      onClick={() => setActiveInvoiceStep(2)}
                      className="rounded-lg border border-line py-2 text-sm font-semibold text-brand-text"
                    >
                      Ver
                    </button>

                    <button
                      type="button"
                      onClick={() => setActiveInvoiceStep(2)}
                      className="rounded-lg border border-line py-2 text-sm font-semibold text-brand-text"
                    >
                      PDF
                    </button>

                    <button
                      type="button"
                      onClick={() => setActiveInvoiceStep(3)}
                      className="rounded-lg border border-brand/40 bg-brand/15 py-2 text-sm font-semibold text-fg"
                    >
                      Pagar
                    </button>

                  </div>

                </div>

              </div>

            </div>

            {/* Flujo pago */}
            <div className="scroll-reveal-item mx-auto mt-10 max-w-5xl rounded-[20px] border border-line bg-surface p-7 md:p-10">

              <div className="grid gap-8 md:grid-cols-[1fr_220px] md:items-center">

                <div>

                  <p className="text-sm font-semibold uppercase tracking-[0.16em] text-copper">
                    Flujo de facturación
                  </p>

                  <h3 className="mt-2 text-2xl font-semibold text-fg md:text-3xl">
                    {invoiceSteps[activeInvoiceStep].title}
                  </h3>

                  <p className="mt-4 leading-relaxed text-fg-2">
                    {invoiceSteps[activeInvoiceStep].description}
                  </p>

                  <div className="mt-6 flex gap-2">

                    {invoiceSteps.map((_, index) => (
                      <button
                        key={index}
                        type="button"
                        onClick={() => setActiveInvoiceStep(index)}
                        className={`relative h-2 rounded-full transition-all before:absolute before:-inset-x-2 before:-inset-y-[9px] before:content-[""] ${
                          index === activeInvoiceStep
                            ? "w-8 bg-brand"
                            : "w-2 bg-line-strong"
                        }`}
                      />
                    ))}

                  </div>

                </div>

                <div className="flex justify-center">

                  <div className="guide-float flex h-32 w-32 flex-col items-center justify-center rounded-[20px] bg-brand/10 text-brand-text">

                    {(() => {
                      const Icon = invoiceSteps[activeInvoiceStep].icon;

                      return <Icon className="h-9 w-9" />;
                    })()}

                    <span className="mt-3 text-xs font-semibold">
                      PASO {invoiceSteps[activeInvoiceStep].number}
                    </span>

                  </div>

                </div>

              </div>

              <div className="mt-8 flex justify-between border-t border-line pt-6">

                <button
                  type="button"
                  disabled={activeInvoiceStep === 0}
                  onClick={() =>
                    setActiveInvoiceStep((current) =>
                      Math.max(current - 1, 0)
                    )
                  }
                  className="inline-flex items-center gap-2 rounded-lg border border-line px-4 py-2.5 text-sm font-semibold text-fg-2 disabled:opacity-30"
                >
                  <ArrowLeft className="h-4 w-4" />
                  Anterior
                </button>

                <button
                  type="button"
                  disabled={activeInvoiceStep === invoiceSteps.length - 1}
                  onClick={() =>
                    setActiveInvoiceStep((current) =>
                      Math.min(current + 1, invoiceSteps.length - 1)
                    )
                  }
                  className="inline-flex items-center gap-2 rounded-lg border border-line-strong px-4 py-2.5 text-sm font-semibold text-fg transition hover:bg-glass-strong disabled:opacity-30"
                >
                  Siguiente
                  <ArrowRight className="h-4 w-4" />
                </button>

              </div>

            </div>

            {/* Seguridad pago */}
            <div className="mx-auto mt-8 max-w-5xl">

              <div className="scroll-reveal-item rounded-[14px] border border-line bg-surface p-6 md:p-7">

                <div className="flex flex-col gap-5 md:flex-row md:items-center">

                  <div className="flex h-12 w-12 flex-shrink-0 items-center justify-center rounded-lg bg-brand/10 text-brand-text">
                    <Lock className="h-6 w-6" />
                  </div>

                  <div>

                    <h3 className="font-semibold text-fg">
                      Pago gestionado mediante una pasarela segura
                    </h3>

                    <p className="mt-1 text-sm leading-relaxed text-fg-2">
                      Al pulsar Pagar, el sistema inicia el proceso de pago
                      utilizando la integración segura configurada para
                      Modira. El importe real de la factura se obtiene desde
                      el sistema y la confirmación definitiva del pago se
                      realiza mediante la infraestructura de pagos.
                    </p>

                  </div>

                </div>

              </div>

            </div>

          </div>
        </section>

        {/* ========================================================
            SOPORTE
            ======================================================== */}

        <section
          id="soporte"
          className="relative bg-ground py-16 md:py-24"
        >
          <div className="container-l">

            <div className="mx-auto max-w-4xl text-center">

              <p className="scroll-reveal-item text-sm font-semibold uppercase tracking-[0.16em] text-copper">
                Soporte
              </p>

              <h2 className="scroll-reveal-item mt-3 text-3xl font-semibold text-fg md:text-4xl">
                Si tienes un problema, puedes abrir un ticket
              </h2>

              <p className="scroll-reveal-item mt-4 text-fg-2 md:text-lg">
                El Área de Cliente incluye un apartado de soporte para que
                puedas comunicar incidencias relacionadas con la plataforma y
                realizar el seguimiento de tus solicitudes.
              </p>

            </div>

            <div className="mx-auto mt-12 grid max-w-5xl gap-6 md:grid-cols-3">

              {[
                {
                  icon: MessageSquare,
                  number: "01",
                  title: "Describe el problema",
                  text: "Indica qué ocurre y aporta todos los detalles que puedan ayudarnos a entender la incidencia.",
                },
                {
                  icon: Clock3,
                  number: "02",
                  title: "Seguimos tu solicitud",
                  text: "Puedes consultar tus tickets y comprobar el estado de cada solicitud.",
                },
                {
                  icon: CheckCircle2,
                  number: "03",
                  title: "Resolvemos y cerramos",
                  text: "Nuestro equipo trabaja sobre la solicitud hasta que el problema queda solucionado o atendido.",
                },
              ].map((item) => (
                <div
                  key={item.number}
                  className="scroll-reveal-item rounded-[14px] border border-line bg-glass p-7"
                >

                  <div className="flex items-center justify-between">

                    <div className="flex h-11 w-11 items-center justify-center rounded-lg bg-brand/10 text-brand-text">
                      <item.icon className="h-5 w-5" />
                    </div>

                    <span className="text-sm font-semibold text-fg-muted">
                      {item.number}
                    </span>

                  </div>

                  <h3 className="mt-6 text-xl font-semibold text-fg">
                    {item.title}
                  </h3>

                  <p className="mt-3 text-sm leading-relaxed text-fg-2">
                    {item.text}
                  </p>

                </div>
              ))}

            </div>

            {/* Ticket visual */}
            <div className="scroll-reveal-item mx-auto mt-8 max-w-5xl rounded-[20px] border border-line bg-surface p-7 md:p-9">

              <div className="flex flex-col gap-7 md:flex-row">

                <div className="flex h-14 w-14 flex-shrink-0 items-center justify-center rounded-[14px] bg-brand/10 text-brand-text">
                  <LifeBuoy className="h-7 w-7" />
                </div>

                <div className="flex-1">

                  <div className="flex flex-col justify-between gap-3 md:flex-row md:items-center">

                    <div>
                      <p className="text-xs font-semibold uppercase tracking-[0.14em] text-fg-muted">
                        Ejemplo de ticket
                      </p>

                      <h3 className="mt-1 text-xl font-semibold text-fg">
                        Problema al consultar un proyecto
                      </h3>
                    </div>

                    <span className="w-fit rounded-full border border-brand/40 bg-brand/10 px-3 py-1 text-xs font-semibold text-brand-text">
                      En progreso
                    </span>

                  </div>

                  <p className="mt-4 text-sm leading-relaxed text-fg-2">
                    "Al acceder a mi proyecto aparece un mensaje de error y
                    no puedo consultar la información."
                  </p>

                  <div className="mt-5 flex flex-wrap gap-3">

                    <span className="rounded-lg border border-line bg-glass px-3 py-2 text-xs font-medium text-fg-2">
                      Prioridad normal
                    </span>

                    <span className="rounded-lg border border-line bg-glass px-3 py-2 text-xs font-medium text-fg-2">
                      Creado recientemente
                    </span>

                    <span className="rounded-lg border border-line bg-glass px-3 py-2 text-xs font-medium text-fg-2">
                      Seguimiento disponible
                    </span>

                  </div>

                </div>

              </div>

            </div>

          </div>
        </section>

        {/* ========================================================
            CONTACTO DIRECTO
            ======================================================== */}

        <section className="relative border-y border-line-subtle bg-ground-deep py-16 md:py-24">

          <div className="container-l">

            <div className="scroll-reveal-item mx-auto max-w-5xl rounded-[20px] border border-line bg-surface px-7 py-12 text-white md:px-14 md:py-14">

              <div className="grid gap-10 md:grid-cols-[1fr_auto] md:items-center">

                <div>

                  <p className="text-sm font-semibold uppercase tracking-[0.16em] text-copper">
                    Contacto directo
                  </p>

                  <h2 className="mt-3 text-3xl font-semibold md:text-4xl">
                    ¿Necesitas hablar directamente con Modira?
                  </h2>

                  <p className="mt-5 max-w-2xl leading-relaxed text-fg-2">
                    Si tienes una pregunta que no puedes resolver desde el
                    Área de Cliente, puedes contactar directamente con
                    nosotros mediante tu aplicación de correo electrónico.
                  </p>

                </div>

                <a
                  href="mailto:info@modira.es"
                  className="inline-flex items-center justify-center gap-2 rounded-lg bg-copper px-6 py-3.5 font-semibold text-ink transition hover:bg-copper/90"
                >
                  <Mail className="h-4 w-4" />
                  Contactar con Modira
                </a>

              </div>

            </div>

          </div>

        </section>

        {/* ========================================================
            FAQ
            ======================================================== */}

        <section className="relative bg-ground py-16 md:py-24">

          <div className="container-l">

            <div className="mx-auto max-w-3xl text-center">

              <p className="scroll-reveal-item text-sm font-semibold uppercase tracking-[0.16em] text-copper">
                Preguntas frecuentes
              </p>

              <h2 className="scroll-reveal-item mt-3 text-3xl font-semibold text-fg md:text-4xl">
                Las dudas más habituales
              </h2>

              <p className="scroll-reveal-item mt-4 text-fg-2 md:text-lg">
                Si todavía tienes alguna duda sobre el funcionamiento del
                Área de Cliente, aquí tienes algunas respuestas rápidas.
              </p>

            </div>

            <div className="mx-auto mt-12 max-w-4xl space-y-3">

              {faqItems.map((item, index) => {
                const isActive = openFaq === index;

                return (
                  <div
                    key={item.question}
                    className="scroll-reveal-item overflow-hidden rounded-[14px] border border-line bg-surface"
                  >

                    <button
                      type="button"
                      onClick={() =>
                        setOpenFaq(isActive ? null : index)
                      }
                      className="flex w-full items-center justify-between gap-5 px-6 py-5 text-left"
                    >

                      <span className="font-semibold text-fg">
                        {item.question}
                      </span>

                      {isActive ? (
                        <ChevronUp className="h-5 w-5 flex-shrink-0 text-brand-text" />
                      ) : (
                        <ChevronDown className="h-5 w-5 flex-shrink-0 text-fg-muted" />
                      )}

                    </button>

                    {isActive && (
                      <div className="border-t border-line px-6 py-5">

                        <p className="text-sm leading-relaxed text-fg-2">
                          {item.answer}
                        </p>

                      </div>
                    )}

                  </div>
                );
              })}

            </div>

          </div>

        </section>

        {/* ========================================================
            CTA FINAL
            ======================================================== */}

        <section className="relative border-y border-line-subtle bg-ground-deep py-16 md:py-24">

          <div className="container-l">

            <div className="scroll-reveal-item mx-auto max-w-4xl text-center">

              <div className="mx-auto flex h-14 w-14 items-center justify-center rounded-[14px] bg-brand/10 text-brand-text">
                <LayoutDashboard className="h-7 w-7" />
              </div>

              <h2 className="mt-5 text-3xl font-semibold text-fg md:text-4xl">
                ¿Listo para entrar en tu Área de Cliente?
              </h2>

              <p className="mx-auto mt-4 max-w-2xl text-fg-2 md:text-lg">
                Accede a tus proyectos, presupuestos, facturas y soporte
                desde un único espacio.
              </p>

              <button
                type="button"
                onClick={() => setLocation("/auth")}
                className="mt-8 inline-flex items-center gap-2 rounded-lg bg-copper px-7 py-3.5 font-semibold text-ink transition hover:bg-copper/90"
              >
                Acceder al Área de Cliente
                <ArrowRight className="h-4 w-4" />
              </button>

            </div>

          </div>

        </section>

      </div>

      {/* ========================================================
          FOOTER
          ======================================================== */}


    </div>
  );
}

/* ================================================================
   COMPONENTES AUXILIARES
   ================================================================ */

function FlowNode({
  icon: Icon,
}: {
  icon: React.ComponentType<{ className?: string }>;
}) {
  return (
    <div className="flex h-[34px] w-[34px] items-center justify-center rounded-full border border-white/20 bg-white/[0.09] backdrop-blur-sm">
      <Icon className="h-[16px] w-[16px] text-white/85" />
    </div>
  );
}

function BellIcon({
  className,
}: {
  className?: string;
}) {
  return (
    <AlertCircle className={className} />
  );
}

function MenuIcon() {
  return (
    <svg
      width="24"
      height="24"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      <line x1="4" y1="6" x2="20" y2="6" />
      <line x1="4" y1="12" x2="20" y2="12" />
      <line x1="4" y1="18" x2="20" y2="18" />
    </svg>
  );
}

function XIcon() {
  return (
    <svg
      width="24"
      height="24"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      <line x1="18" y1="6" x2="6" y2="18" />
      <line x1="6" y1="6" x2="18" y2="18" />
    </svg>
  );
}