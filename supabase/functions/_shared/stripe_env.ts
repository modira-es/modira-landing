// Separación de entornos sobre la misma cuenta de Stripe (sandbox).
//
// El sandbox de Stripe envía TODOS sus eventos a los webhooks de producción. Para que las
// pruebas E2E en local no dejen rastro en producción:
//   - Con MODIRA_STRIPE_ENV definido (p. ej. "local-e2e"), los clientes de Stripe que crean
//     las funciones llevan metadata.modira_env = ese valor (customerEnvMetadata()).
//   - Cada webhook comprueba la etiqueta del cliente del evento (eventBelongsToThisEnv()) y
//     confirma con 200 sin procesar los eventos de otro entorno.
// En producción MODIRA_STRIPE_ENV NO existe: solo se procesan clientes sin etiqueta, que son
// todos los que ya había. Nada cambia para ellos.
//
// Dos barreras más (2026-12-07):
//   - Con una clave live de Stripe, MODIRA_STRIPE_ENV no puede existir: la función no arranca
//     (assertStripeEnvConfig se ejecuta al importar este módulo). En live la variable haría que
//     producción descartara eventos y etiquetara clientes reales.
//   - Con MODIRA_STRIPE_ENV definido, las funciones solo reutilizan clientes de Stripe que llevan
//     esa misma etiqueta (assertCustomerInThisEnv). Así una prueba local no puede operar sobre un
//     cliente de producción, cuyos eventos sí procesaría producción.
import type Stripe from "npm:stripe@18.5.0";

const LIVE_KEY = /^(sk|rk)_live_/;

/**
 * Falla si la combinación de clave y entorno es peligrosa: clave live con MODIRA_STRIPE_ENV.
 * Se ejecuta al cargar el módulo, así que la función no llega a arrancar.
 */
export function assertStripeEnvConfig(secretKey: string | undefined, env: string): void {
  if (env !== "" && LIVE_KEY.test((secretKey ?? "").trim())) {
    throw new Error(
      `MODIRA_STRIPE_ENV="${env}" no está permitido con una clave live de Stripe. ` +
        "Esa variable solo existe en entornos de prueba: bórrala o usa una clave de test.",
    );
  }
}

export const STRIPE_ENV = (Deno.env.get("MODIRA_STRIPE_ENV") ?? "").trim();

assertStripeEnvConfig(Deno.env.get("STRIPE_SECRET_KEY"), STRIPE_ENV);

export class StripeEnvMismatchError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "StripeEnvMismatchError";
  }
}

/**
 * null si el cliente puede usarse en este entorno; si no, el motivo. Sin entorno (producción)
 * se acepta cualquier cliente, como hasta ahora.
 */
export function customerEnvMismatch(
  customer: { id: string; deleted?: boolean; metadata?: Record<string, string> | null },
  env: string = STRIPE_ENV,
): string | null {
  if (env === "") return null;
  if (customer.deleted) return `El cliente de Stripe ${customer.id} está eliminado.`;
  const tag = String(customer.metadata?.modira_env ?? "");
  if (tag === env) return null;
  return `El cliente de Stripe ${customer.id} no lleva la etiqueta modira_env="${env}" ` +
    `(tiene "${tag}"). En un entorno de prueba solo se usan clientes creados en ese entorno.`;
}

/**
 * Comprueba un cliente que se va a reutilizar (id guardado o encontrado por búsqueda) y lanza
 * StripeEnvMismatchError si no es de este entorno. En producción no llama a Stripe.
 */
export async function assertCustomerInThisEnv(
  stripe: Pick<Stripe, "customers">,
  customerOrId: string | Stripe.Customer | Stripe.DeletedCustomer,
  env: string = STRIPE_ENV,
): Promise<void> {
  if (env === "") return;
  const customer = typeof customerOrId === "string"
    ? await stripe.customers.retrieve(customerOrId)
    : customerOrId;
  const reason = customerEnvMismatch(
    customer as { id: string; deleted?: boolean; metadata?: Record<string, string> },
    env,
  );
  if (reason) throw new StripeEnvMismatchError(reason);
}

/** Metadatos que se añaden al crear un cliente de Stripe en este entorno. */
export function customerEnvMetadata(): Record<string, string> {
  return STRIPE_ENV ? { modira_env: STRIPE_ENV } : {};
}

const customerEnvCache = new Map<string, string>();

function customerIdOf(object: Record<string, unknown>): string | null {
  if (object.object === "customer" && typeof object.id === "string") return object.id;
  const customer = object.customer as string | { id?: string } | null | undefined;
  if (typeof customer === "string") return customer;
  if (customer && typeof customer.id === "string") return customer.id;
  return null;
}

/**
 * true si el evento pertenece a este entorno. Los eventos sin cliente se tratan como de
 * producción (el comportamiento de siempre): en un entorno etiquetado se ignoran.
 */
export async function eventBelongsToThisEnv(stripe: Stripe, event: Stripe.Event): Promise<boolean> {
  const object = event.data.object as unknown as Record<string, unknown>;
  const customerId = customerIdOf(object);
  if (!customerId) return STRIPE_ENV === "";

  let env = customerEnvCache.get(customerId);
  if (env === undefined) {
    const customer = await stripe.customers.retrieve(customerId);
    env = "deleted" in customer && customer.deleted
      ? ""
      : String((customer as Stripe.Customer).metadata?.modira_env ?? "");
    customerEnvCache.set(customerId, env);
  }
  return env === STRIPE_ENV;
}
