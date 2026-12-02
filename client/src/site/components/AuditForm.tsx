import { useEffect, useId, useRef, useState, type FormEvent, type ReactNode } from "react";
import { useLocation } from "wouter";
import { AlertCircle } from "lucide-react";
import { rpc } from "@/lib/publicApi";
import { cn } from "@/lib/utils";
import { EMPLOYEE_RANGES, SITE } from "../content";
import { track } from "../analytics";
import { Button } from "./Button";

/*
 * Formulario de auditoría gratuita.
 * Escribe vía RPC submit_audit_request (migración 205: 8 argumentos) →
 * audit_requests → trigger → lead en marketing_leads (CRM de Modira Employee),
 * con aceptación de privacidad y condiciones registradas en legal_acceptances.
 *
 * Antispam: límite de 3 solicitudes/hora por identidad y límite global en BD,
 * campo trampa y tiempo mínimo de cumplimentación en cliente.
 */

export const AUDIT_SUBMITTED_KEY = "modira_audit_submitted";

type Fields = {
  nombre: string;
  email: string;
  empresa: string;
  empleados: string;
  proceso: string;
};
type Checks = { privacy: boolean; terms: boolean; marketing: boolean };
type FieldKey = keyof Fields | "privacy" | "terms";

const EMAIL_RE = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
const MIN_PROCESS = 20;

function validate(f: Fields, c: Checks): Partial<Record<FieldKey, string>> {
  const e: Partial<Record<FieldKey, string>> = {};
  if (!f.nombre.trim()) e.nombre = "Escribe tu nombre para saber a quién dirigirnos.";
  if (!f.email.trim()) e.email = "Escribe tu email: te enviaremos ahí las conclusiones.";
  else if (!EMAIL_RE.test(f.email.trim()) || f.email.trim().length > 320)
    e.email = "Este email no parece válido. Revisa que tenga el formato nombre@empresa.com.";
  if (!f.empresa.trim()) e.empresa = "Indica el nombre de tu empresa o actividad.";
  if (!f.empleados) e.empleados = "Elige cuántas personas trabajan en la empresa.";
  if (f.proceso.trim().length < MIN_PROCESS)
    e.proceso = `Cuéntanos un poco más (mínimo ${MIN_PROCESS} caracteres): qué haces hoy a mano y con qué herramientas.`;
  if (!c.privacy) e.privacy = "Confirma que has leído la información sobre protección de datos.";
  if (!c.terms) e.terms = "Acepta las condiciones de la auditoría gratuita para enviarla.";
  return e;
}

function friendlyError(message: string | undefined) {
  if (message?.includes("Demasiadas solicitudes"))
    return "Hemos recibido varias solicitudes desde tu conexión en la última hora. Espera un poco e inténtalo de nuevo, o escríbenos a info@modira.es.";
  return `No hemos podido enviar la solicitud. Comprueba tu conexión e inténtalo de nuevo. Si el problema continúa, escríbenos a ${SITE.email}.`;
}

function Field({
  id,
  label,
  error,
  hint,
  children,
  className,
}: {
  id: string;
  label: string;
  error?: string;
  hint?: string;
  children: ReactNode;
  className?: string;
}) {
  return (
    <div className={cn("grid content-start gap-1", className)}>
      <label htmlFor={id} className="text-[15px] font-semibold leading-[22px] text-fg">
        {label}
      </label>
      {children}
      {hint && !error ? (
        <p id={`${id}-hint`} className="t-caption text-fg-muted">
          {hint}
        </p>
      ) : null}
      {error ? (
        <p id={`${id}-error`} className="t-caption flex items-start gap-1.5 text-danger">
          <AlertCircle aria-hidden className="mt-px size-4 shrink-0" strokeWidth={1.75} />
          {error}
        </p>
      ) : null}
    </div>
  );
}

const control = "field";

export function AuditForm({
  compact = false,
  location = "audit_page",
  className,
  initialProcess = "",
  onSubmitted,
}: {
  /** Se espera antes de navegar a /gracias (p. ej. la animación de asentado). */
  onSubmitted?: () => Promise<void> | void;
  compact?: boolean;
  location?: string;
  className?: string;
  /** Texto inicial del proceso (p. ej. al llegar desde un plan de Modira Care). */
  initialProcess?: string;
}) {
  const uid = useId();
  const [, navigate] = useLocation();
  const [fields, setFields] = useState<Fields>({
    nombre: "",
    email: "",
    empresa: "",
    empleados: "",
    proceso: "",
  });
  const [checks, setChecks] = useState<Checks>({ privacy: false, terms: false, marketing: false });
  const [errors, setErrors] = useState<Partial<Record<FieldKey, string>>>({});
  const [touched, setTouched] = useState<Partial<Record<FieldKey, boolean>>>({});
  const [status, setStatus] = useState<"idle" | "sending" | "error">("idle");
  const [serverError, setServerError] = useState("");
  const [honeypot, setHoneypot] = useState("");
  const mountedAt = useRef(Date.now());
  const started = useRef(false);
  const summaryRef = useRef<HTMLDivElement>(null);
  const formRef = useRef<HTMLFormElement>(null);

  useEffect(() => {
    mountedAt.current = Date.now();
  }, []);

  // Texto inicial (p. ej. ?plan=growth). Se aplica tras hidratar para no
  // desajustar el HTML prerenderizado; nunca pisa lo que ya escribió el usuario.
  useEffect(() => {
    if (!initialProcess) return;
    setFields((f) => (f.proceso ? f : { ...f, proceso: initialProcess }));
  }, [initialProcess]);

  const id = (k: string) => `${uid}-${k}`;

  const onStart = () => {
    if (started.current) return;
    started.current = true;
    track("audit_form_start", { form_location: location });
  };

  const set = (k: keyof Fields, v: string) => {
    const next = { ...fields, [k]: v };
    setFields(next);
    if (touched[k]) setErrors((prev) => ({ ...prev, [k]: validate(next, checks)[k] }));
  };

  const setCheck = (k: keyof Checks, v: boolean) => {
    const next = { ...checks, [k]: v };
    setChecks(next);
    if (k !== "marketing" && touched[k]) setErrors((prev) => ({ ...prev, [k]: validate(fields, next)[k] }));
  };

  const blur = (k: FieldKey) => {
    setTouched((t) => ({ ...t, [k]: true }));
    setErrors((prev) => ({ ...prev, [k]: validate(fields, checks)[k] }));
  };

  const describedBy = (k: FieldKey, hint = false) =>
    errors[k] ? `${id(k)}-error` : hint ? `${id(k)}-hint` : undefined;

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    if (status === "sending") return;
    setServerError("");

    const found = validate(fields, checks);
    setErrors(found);
    setTouched({ nombre: true, email: true, empresa: true, empleados: true, proceso: true, privacy: true, terms: true });
    const keys = Object.keys(found) as FieldKey[];
    if (keys.length) {
      track("audit_form_error", { error_type: "validation", error_field: keys[0], form_location: location });
      requestAnimationFrame(() => {
        formRef.current?.querySelector<HTMLElement>(`#${CSS.escape(id(keys[0]))}`)?.focus();
      });
      return;
    }

    // Campo trampa o envío demasiado rápido: se descarta en silencio.
    if (honeypot || Date.now() - mountedAt.current < 2500) {
      navigate("/auditoria-gratuita/gracias");
      return;
    }

    setStatus("sending");
    const { data, error } = await rpc<string>("submit_audit_request", {
      p_nombre: fields.nombre.trim(),
      p_email: fields.email.trim(),
      p_empresa: fields.empresa.trim(),
      p_empleados: fields.empleados,
      p_proceso: fields.proceso.trim(),
      p_privacy_acknowledged: checks.privacy,
      p_audit_terms_accepted: checks.terms,
      p_marketing_consent: checks.marketing,
    });

    if (error) {
      setStatus("error");
      setServerError(friendlyError(error.message));
      track("audit_form_error", { error_type: "server", form_location: location });
      requestAnimationFrame(() => summaryRef.current?.focus());
      return;
    }

    // Conversión única: la página de agradecimiento no vuelve a emitirla.
    try {
      sessionStorage.setItem(AUDIT_SUBMITTED_KEY, String(data ?? "ok"));
    } catch {
      /* almacenamiento no disponible: la conversión ya se ha enviado aquí */
    }
    track("generate_lead", {
      form_id: "audit_request",
      form_location: location,
      company_size: fields.empleados,
      marketing_consent: checks.marketing,
    });
    if (onSubmitted) await onSubmitted();
    navigate("/auditoria-gratuita/gracias");
  }

  const pad = compact ? "!h-11" : "";

  return (
    <form
      ref={formRef}
      noValidate
      onSubmit={onSubmit}
      onFocusCapture={onStart}
      aria-describedby={id("intro")}
      className={cn("grid gap-4", className)}
    >
      <p id={id("intro")} className="sr-only">
        Formulario de solicitud de auditoría gratuita. Los campos marcados con asterisco son
        obligatorios.
      </p>

      <div
        ref={summaryRef}
        tabIndex={-1}
        role="alert"
        aria-live="assertive"
        className={cn(
          "t-body-sm rounded-md border border-danger/40 bg-danger-soft p-4 text-fg outline-none",
          !serverError && "hidden"
        )}
      >
        {serverError}
      </div>

      <div className="grid items-start gap-4 sm:grid-cols-2">
        <Field id={id("nombre")} label="Nombre *" error={errors.nombre}>
          <input
            id={id("nombre")}
            name="name"
            autoComplete="name"
            maxLength={200}
            value={fields.nombre}
            onChange={(e) => set("nombre", e.target.value)}
            onBlur={() => blur("nombre")}
            aria-invalid={!!errors.nombre}
            aria-describedby={describedBy("nombre")}
            aria-required
            className={cn(control, pad)}
          />
        </Field>
        <Field id={id("email")} label="Email *" error={errors.email}>
          <input
            id={id("email")}
            name="email"
            type="email"
            inputMode="email"
            autoComplete="email"
            maxLength={320}
            value={fields.email}
            onChange={(e) => set("email", e.target.value)}
            onBlur={() => blur("email")}
            aria-invalid={!!errors.email}
            aria-describedby={describedBy("email")}
            aria-required
            className={cn(control, pad)}
          />
        </Field>
        <Field id={id("empresa")} label="Empresa *" error={errors.empresa}>
          <input
            id={id("empresa")}
            name="organization"
            autoComplete="organization"
            maxLength={200}
            value={fields.empresa}
            onChange={(e) => set("empresa", e.target.value)}
            onBlur={() => blur("empresa")}
            aria-invalid={!!errors.empresa}
            aria-describedby={describedBy("empresa")}
            aria-required
            className={cn(control, pad)}
          />
        </Field>
        <Field id={id("empleados")} label="Número de empleados *" error={errors.empleados}>
          <select
            id={id("empleados")}
            name="employees"
            value={fields.empleados}
            onChange={(e) => set("empleados", e.target.value)}
            onBlur={() => blur("empleados")}
            aria-invalid={!!errors.empleados}
            aria-describedby={describedBy("empleados")}
            aria-required
            className={cn(control, pad)}
          >
            <option value="" disabled>
              Elige una opción
            </option>
            {EMPLOYEE_RANGES.map((r) => (
              <option key={r} value={r}>
                {r}
              </option>
            ))}
          </select>
        </Field>
      </div>

      <Field
        id={id("proceso")}
        label="¿Qué proceso te quita tiempo? *"
        error={errors.proceso}
        hint="Qué hacéis hoy a mano, con qué herramientas y qué resultado buscas. No incluyas contraseñas ni datos de terceros."
      >
        <textarea
          id={id("proceso")}
          name="process"
          rows={compact ? 3 : 5}
          maxLength={4000}
          value={fields.proceso}
          onChange={(e) => set("proceso", e.target.value)}
          onBlur={() => blur("proceso")}
          aria-invalid={!!errors.proceso}
          aria-describedby={describedBy("proceso", true)}
          aria-required
          className={control}
        />
      </Field>

      {/* Campo trampa para bots: invisible y fuera del orden de tabulación */}
      <div aria-hidden className="absolute -left-[9999px] h-px w-px overflow-hidden">
        <label htmlFor={id("website")}>Sitio web</label>
        <input
          id={id("website")}
          name="website"
          tabIndex={-1}
          autoComplete="off"
          value={honeypot}
          onChange={(e) => setHoneypot(e.target.value)}
        />
      </div>

      <fieldset className="grid gap-3">
        <legend className="sr-only">Información legal y consentimientos</legend>
        <CheckRow
          id={id("privacy")}
          checked={checks.privacy}
          onChange={(v) => setCheck("privacy", v)}
          onBlur={() => blur("privacy")}
          error={errors.privacy}
          required
        >
          He leído la{" "}
          <a href="/politica-privacidad" className="link link-underlined font-semibold" target="_blank" rel="noopener">
            información sobre protección de datos<span className="sr-only"> (se abre en una pestaña nueva)</span>
          </a>
          . *
        </CheckRow>
        <CheckRow
          id={id("terms")}
          checked={checks.terms}
          onChange={(v) => setCheck("terms", v)}
          onBlur={() => blur("terms")}
          error={errors.terms}
          required
        >
          Acepto las{" "}
          <a
            href="/condiciones-auditoria-gratuita"
            className="link link-underlined font-semibold"
            target="_blank"
            rel="noopener"
          >
            condiciones de la auditoría gratuita<span className="sr-only"> (se abre en una pestaña nueva)</span>
          </a>
          . *
        </CheckRow>
        <CheckRow id={id("marketing")} checked={checks.marketing} onChange={(v) => setCheck("marketing", v)}>
          Quiero recibir por email información sobre servicios de automatización, IA y web de Modira.
          Puedo darme de baja cuando quiera. <span className="text-fg-muted">(Opcional)</span>
        </CheckRow>
      </fieldset>

      <Button
        type="submit"
        size="lg"
        arrow
        loading={status === "sending"}
        className="w-full"
      >
        Solicitar auditoría gratuita
      </Button>

      <details className="group t-caption rounded-md text-fg-muted">
        <summary className="inline-flex min-h-11 cursor-pointer list-none items-center rounded-sm font-semibold text-fg-2 marker:hidden hover:text-fg">
          <span className="underline decoration-line-strong underline-offset-4 group-open:no-underline">
            Información básica sobre protección de datos
          </span>
        </summary>
        <dl className="mt-2 grid gap-1.5">
          <div>
            <dt className="inline font-semibold text-fg-2">Responsable: </dt>
            <dd className="inline">{SITE.legalName} (Modira), {SITE.email}.</dd>
          </div>
          <div>
            <dt className="inline font-semibold text-fg-2">Finalidad: </dt>
            <dd className="inline">
              gestionar tu solicitud, analizar el proceso que describes, contactarte sobre ella y,
              si lo pides, preparar una propuesta. Solo recibirás comunicaciones comerciales si
              marcas la casilla opcional.
            </dd>
          </div>
          <div>
            <dt className="inline font-semibold text-fg-2">Legitimación: </dt>
            <dd className="inline">
              medidas precontractuales a petición tuya (art. 6.1.b RGPD). Comunicaciones
              comerciales: tu consentimiento, que puedes retirar en cualquier momento.
            </dd>
          </div>
          <div>
            <dt className="inline font-semibold text-fg-2">Destinatarios: </dt>
            <dd className="inline">
              no se ceden datos a terceros salvo obligación legal. Los proveedores tecnológicos que
              prestan servicio a Modira los tratan por su cuenta.
            </dd>
          </div>
          <div>
            <dt className="inline font-semibold text-fg-2">Derechos: </dt>
            <dd className="inline">
              acceso, rectificación, supresión, oposición, limitación y portabilidad en{" "}
              {SITE.email}. Puedes reclamar ante la AEPD.
            </dd>
          </div>
          <div>
            <dt className="inline font-semibold text-fg-2">Más información: </dt>
            <dd className="inline">
              <a href="/politica-privacidad" className="link link-underlined font-semibold" target="_blank" rel="noopener">
                Política de privacidad<span className="sr-only"> (se abre en una pestaña nueva)</span>
              </a>
              .
            </dd>
          </div>
        </dl>
      </details>
    </form>
  );
}

function CheckRow({
  id,
  checked,
  onChange,
  onBlur,
  error,
  required,
  children,
}: {
  id: string;
  checked: boolean;
  onChange: (v: boolean) => void;
  onBlur?: () => void;
  error?: string;
  required?: boolean;
  children: ReactNode;
}) {
  return (
    <div className="grid gap-1">
      <div className="flex items-start gap-3">
        <input
          id={id}
          type="checkbox"
          checked={checked}
          onChange={(e) => onChange(e.target.checked)}
          onBlur={onBlur}
          aria-invalid={error ? true : undefined}
          aria-describedby={error ? `${id}-error` : undefined}
          aria-required={required || undefined}
          className="check"
        />
        <label htmlFor={id} className="t-body-sm cursor-pointer text-fg-2">
          {children}
        </label>
      </div>
      {error ? (
        <p id={`${id}-error`} className="t-caption ml-9 flex items-start gap-1.5 text-danger">
          <AlertCircle aria-hidden className="mt-px size-4 shrink-0" strokeWidth={1.75} />
          {error}
        </p>
      ) : null}
    </div>
  );
}
