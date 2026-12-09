// Lógica pura de hosting-stripe (sin red): qué se envía a Stripe para cada acción
// del plan que devuelve public.hosting_billing_plan(). Se prueba con deno test.

export type HostingAction =
  | "none"
  | "pending_setup"
  | "create"
  | "change_price"
  | "cancel_at_period_end"
  | "resume";

export type HostingPlan = {
  request_id: string;
  company_id: string;
  idempotency_key: string;
  create_idempotency_key: string;
  action: HostingAction;
  plan: {
    id: string;
    code: string;
    nombre: string;
    precio: number;
    stripe_price_id: string | null;
    hosting_tier: string;
  } | null;
  contract: {
    id: string;
    stripe_subscription_id: string | null;
    stripe_subscription_item_id: string | null;
    current_period_end: string | null;
    cancel_at_period_end: boolean;
    tier: string | null;
  } | null;
  customer: { stripe_customer_id: string | null; payment_method_id: string | null };
  collection_method: "charge_automatically" | "send_invoice";
  days_until_due: number;
  vat: { iva_aplicado: boolean; iva_porcentaje: number; provisional: boolean };
  user_id: string | null;
};

export const HOSTING_METADATA_KIND = "hosting";

/** Metadatos que identifican una suscripción del hosting en el webhook. */
export function hostingMetadata(plan: HostingPlan): Record<string, string> {
  return {
    modira_contract_kind: HOSTING_METADATA_KIND,
    modira_company_id: plan.company_id,
    modira_plan_id: plan.plan?.id ?? "",
    modira_hosting_tier: plan.plan?.hosting_tier ?? "",
    modira_request_id: plan.request_id,
  };
}

/** Porcentaje de IVA normalizado (null = sin IVA). Provisional: ver hosting_vat_configuration. */
export function vatPercentage(plan: HostingPlan): number | null {
  if (!plan.vat?.iva_aplicado) return null;
  const pct = Number(plan.vat.iva_porcentaje);
  if (!Number.isFinite(pct) || pct <= 0 || pct > 100) return null;
  return Number(pct.toFixed(2));
}

/** Parámetros del alta. Nunca prorratea; sin método guardado, factura a 15 días (opción (b)). */
export function createSubscriptionParams(
  plan: HostingPlan,
  customerId: string,
  taxRateId: string | null,
) {
  if (!plan.plan?.stripe_price_id) throw new Error("El plan de hosting no tiene precio de Stripe");
  const automatic = plan.collection_method === "charge_automatically" && !!plan.customer.payment_method_id;
  return {
    customer: customerId,
    items: [{ price: plan.plan.stripe_price_id }],
    collection_method: automatic ? "charge_automatically" as const : "send_invoice" as const,
    ...(automatic
      ? { default_payment_method: plan.customer.payment_method_id as string }
      : { days_until_due: plan.days_until_due || 15 }),
    ...(taxRateId ? { default_tax_rates: [taxRateId] } : {}),
    proration_behavior: "none" as const,
    metadata: hostingMetadata(plan),
  };
}

/**
 * Cambio de modalidad: el nuevo precio entra en la siguiente renovación. Con
 * proration_behavior "none" Stripe no toca la factura del periodo en curso ni
 * las emitidas; la BD aplica el plan al llegar pending_change_effective_at.
 */
export function changePriceParams(plan: HostingPlan) {
  if (!plan.plan?.stripe_price_id) throw new Error("El plan de hosting no tiene precio de Stripe");
  if (!plan.contract?.stripe_subscription_item_id) throw new Error("El contrato de hosting no tiene línea de suscripción");
  return {
    items: [{ id: plan.contract.stripe_subscription_item_id, price: plan.plan.stripe_price_id }],
    proration_behavior: "none" as const,
    cancel_at_period_end: false,
    metadata: hostingMetadata(plan),
  };
}

/** Clave de idempotencia de cada operación: derivada de la solicitud, estable entre reintentos. */
export function idempotencyKeyFor(plan: HostingPlan): string | null {
  switch (plan.action) {
    case "create":
      return plan.create_idempotency_key;
    case "change_price":
      return `${plan.idempotency_key}:change:${plan.plan?.stripe_price_id ?? ""}`;
    case "cancel_at_period_end":
      return `${plan.idempotency_key}:cancel`;
    case "resume":
      return `${plan.idempotency_key}:resume`;
    default:
      return null;
  }
}

/** Estado final de la solicitud cuando no hay que llamar a Stripe. */
export function terminalStatusWithoutStripe(plan: HostingPlan): { status: string; message: string } | null {
  if (plan.action === "none") return { status: "done", message: "Nada que cambiar en Stripe." };
  if (plan.action === "pending_setup") {
    return {
      status: "pending_setup",
      message:
        "Pendiente de configurar: el plan de hosting todavía no tiene precio en Stripe. No se ha creado ninguna suscripción ni se cobra nada hasta configurarlo.",
    };
  }
  return null;
}

export function isoDateFromUnix(value: number | null | undefined): string | null {
  if (!value) return null;
  return new Date(value * 1000).toISOString().slice(0, 10);
}

type SubscriptionLike = {
  id: string;
  status: string;
  customer: string | { id: string };
  cancel_at_period_end: boolean;
  cancel_at?: number | null;
  ended_at?: number | null;
  canceled_at?: number | null;
  start_date?: number | null;
  created?: number | null;
  collection_method?: string | null;
  items: {
    data: Array<{
      id: string;
      price: string | { id: string };
      current_period_start?: number | null;
      current_period_end?: number | null;
    }>;
  };
};

/** Forma que esperan hosting_record_subscription / hosting_sync_subscription. */
export function subscriptionPayload(subscription: SubscriptionLike, extra: Record<string, unknown> = {}) {
  const item = subscription.items?.data?.[0];
  return {
    id: subscription.id,
    item_id: item?.id ?? null,
    customer_id: typeof subscription.customer === "string" ? subscription.customer : subscription.customer?.id ?? null,
    price_id: typeof item?.price === "string" ? item.price : item?.price?.id ?? null,
    period_start: isoDateFromUnix(item?.current_period_start ?? subscription.start_date ?? subscription.created ?? null),
    period_end: isoDateFromUnix(item?.current_period_end ?? null),
    status: subscription.status,
    cancel_at_period_end: subscription.cancel_at_period_end,
    cancel_at: isoDateFromUnix(subscription.cancel_at ?? null),
    ended_at: isoDateFromUnix(subscription.ended_at ?? subscription.canceled_at ?? null),
    collection_method: subscription.collection_method ?? null,
    ...extra,
  };
}

/** Una suscripción del hosting de la empresa que sigue viva (recuperación tras un fallo). */
export function findLiveHostingSubscription<T extends { status: string; metadata?: Record<string, string> | null }>(
  subscriptions: T[],
  companyId: string,
): T | null {
  return subscriptions.find((s) =>
    s.metadata?.modira_contract_kind === HOSTING_METADATA_KIND &&
    s.metadata?.modira_company_id === companyId &&
    !["canceled", "incomplete_expired"].includes(s.status)
  ) ?? null;
}

/** Errores para el panel: sin datos sensibles y acotados. */
export function safeErrorMessage(error: unknown): string {
  const raw = error instanceof Error ? error.message : String(error ?? "Error desconocido");
  return raw.replace(/(sk|rk|pk)_(test|live)_[A-Za-z0-9]+/g, "[clave]").slice(0, 500);
}
