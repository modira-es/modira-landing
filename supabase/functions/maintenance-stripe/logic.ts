// Lógica pura de la baja de Modira Care (sin red). Se prueba con deno test
// (logic.test.ts), igual que hosting-stripe/logic.ts.
//
// Regla desde la versión 3.2 de las condiciones de Care (decisión del titular,
// 2026-12-09): la baja se puede pedir en cualquier momento, sin preaviso, y tiene
// efecto al final del periodo ya pagado. No se cobra ninguna renovación más.
//
// Caso límite: Stripe genera la factura de renovación en el instante en que empieza
// el periodo nuevo (borrador; la finaliza y la cobra alrededor de una hora después).
// Si la baja llega cuando esa factura ya existe pero el cliente todavía no la ha
// pagado, y no han pasado RENEWAL_GRACE_HOURS desde que se generó, la renovación se
// descarta: el borrador se borra (no tiene número fiscal) o la factura abierta se
// anula, y la suscripción termina ya, con efecto el día en que acababa el periodo
// pagado. Si la renovación ya está pagada, el periodo nuevo es un periodo pagado y la
// baja se aplica a su final, como cualquier otra.

export const RENEWAL_GRACE_HOURS = 24;

export type RenewalInvoiceLike = {
  id: string;
  status: string | null;
  billing_reason: string | null;
  created: number;
  amount_due?: number | null;
  amount_remaining?: number | null;
};

export type CareCancellationInput = {
  /** Instante de la petición, en segundos Unix. */
  now: number;
  /** Periodo en curso de la suscripción en Stripe (segundos Unix). */
  periodStart: number;
  periodEnd: number;
  /** subscription.latest_invoice expandida, si la hay. */
  latestInvoice?: RenewalInvoiceLike | null;
};

export type CareCancellationPlan =
  | {
    kind: "period_end";
    /** Fecha (YYYY-MM-DD, UTC) en que termina el servicio: límite exclusivo, como en Stripe. */
    effectiveAt: string;
  }
  | {
    kind: "end_now_discard_renewal";
    effectiveAt: string;
    invoiceId: string;
    /**
     * stop_draft: borrador de la renovación. Stripe no deja borrar una factura creada por
     * una suscripción, así que se le quita la finalización automática (auto_advance:
     * false) y se cancela la suscripción: el borrador nunca se numera ni se cobra.
     * void_open: ya finalizada (con número) y sin pagar: se anula y se emite rectificativa.
     */
    invoiceAction: "stop_draft" | "void_open";
  };

export function isoDate(unixSeconds: number): string {
  return new Date(unixSeconds * 1000).toISOString().slice(0, 10);
}

/**
 * La factura que abrió el periodo en curso es una renovación pendiente de pago que
 * todavía se puede descartar.
 */
export function pendingRenewalInvoice(input: CareCancellationInput): RenewalInvoiceLike | null {
  const inv = input.latestInvoice;
  if (!inv) return null;
  if (inv.billing_reason !== "subscription_cycle") return null;
  if (inv.status !== "draft" && inv.status !== "open") return null;
  const remaining = inv.amount_remaining ?? inv.amount_due ?? 0;
  if (!(remaining > 0)) return null;
  // Debe ser la renovación del periodo en curso (se crea al empezar el periodo),
  // no una factura antigua.
  if (inv.created < input.periodStart - 60 * 60) return null;
  if (input.now - inv.created > RENEWAL_GRACE_HOURS * 60 * 60) return null;
  return inv;
}

/** Qué hacer en Stripe y qué fecha de fin guardar cuando el cliente pide la baja. */
export function planCareCancellation(input: CareCancellationInput): CareCancellationPlan {
  if (!Number.isFinite(input.periodStart) || !Number.isFinite(input.periodEnd) || input.periodEnd <= input.periodStart) {
    throw new Error("La suscripción no tiene un periodo de facturación válido");
  }
  const renewal = pendingRenewalInvoice(input);
  if (renewal) {
    return {
      kind: "end_now_discard_renewal",
      // El periodo pagado terminó cuando empezó el que se descarta.
      effectiveAt: isoDate(input.periodStart),
      invoiceId: renewal.id,
      invoiceAction: renewal.status === "draft" ? "stop_draft" : "void_open",
    };
  }
  return { kind: "period_end", effectiveAt: isoDate(input.periodEnd) };
}

/**
 * Último día con servicio (inclusivo) para una fecha de fin de Stripe (exclusiva):
 * el mismo criterio que service_coverages.ends_on (migración 225).
 */
export function lastServiceDay(effectiveAt: string): string {
  const d = new Date(`${effectiveAt}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() - 1);
  return d.toISOString().slice(0, 10);
}

/**
 * Fecha de fin que guarda el webhook al terminar la suscripción: la que fijó la baja
 * (metadato modira_cancel_effective_at) o, si no hay, la de Stripe.
 */
export function endedOnFor(subscription: {
  metadata?: Record<string, string> | null;
  ended_at?: number | null;
  canceled_at?: number | null;
}): string | null {
  const fixed = subscription.metadata?.modira_cancel_effective_at;
  if (fixed && /^\d{4}-\d{2}-\d{2}$/.test(fixed)) return fixed;
  const ts = subscription.ended_at ?? subscription.canceled_at ?? null;
  return ts ? isoDate(ts) : null;
}

/**
 * Un cambio de plan pendiente vive en una Subscription Schedule. La baja manda: si la
 * programación sigue viva se libera antes de programar la baja. Devuelve su id o null.
 */
export function scheduleToRelease(
  schedule: string | { id: string } | null | undefined,
  status: string | null | undefined,
): string | null {
  if (!schedule) return null;
  if (status !== "active" && status !== "not_started") return null;
  return typeof schedule === "string" ? schedule : schedule.id;
}

// ---------------------------------------------------------------------------
// Cambio de plan de Care (091; condiciones generales §13 y particulares)
// ---------------------------------------------------------------------------
// Regla publicada: el cambio se aplica al inicio del siguiente periodo de
// facturación, sin prorrateo, y desde entonces se cobra el nuevo precio. Vale igual
// para subir y para bajar. Una petición por empresa cada 7 días (lo aplica la BD).
// Hasta la verificación final de 2026-12 el código retrasaba un periodo más el cambio
// pedido en los últimos 7 días (resto del antiguo preaviso de baja); ya no.

export type SchedulePhaseLike = {
  start_date: number;
  end_date: number | null;
  items: Array<{
    price: string | { id: string };
    quantity?: number | null;
    tax_rates?: Array<string | { id: string }> | null;
  }>;
};

type ScheduleItem = { price: string; quantity: number; tax_rates?: string[] };

export type PlanChangeSchedule = {
  /** Fecha (YYYY-MM-DD, UTC) desde la que se cobra el plan nuevo. */
  effectiveAt: string;
  phases: Array<{
    start_date: number;
    end_date: number;
    items: ScheduleItem[];
    proration_behavior: "none";
  }>;
};

export function addOneCalendarMonth(unixSeconds: number): number {
  const d = new Date(unixSeconds * 1000);
  d.setUTCMonth(d.getUTCMonth() + 1);
  return Math.floor(d.getTime() / 1000);
}

/** La fase que está en curso ahora (o la última, si ninguna lo está). */
export function currentSchedulePhase<T extends SchedulePhaseLike>(phases: T[], now: number): T | null {
  return phases.find((p) => p.start_date <= now && (p.end_date ?? Infinity) > now) ??
    phases[phases.length - 1] ?? null;
}

/**
 * Fases de la Subscription Schedule para cambiar al precio `newPriceId`: la fase en
 * curso intacta (sin prorrateo) y el plan nuevo desde su final. Descarta cualquier
 * cambio pendiente anterior (solo cuenta la última petición).
 */
export function planChangeSchedule(input: {
  now: number;
  phases: SchedulePhaseLike[];
  newPriceId: string;
}): PlanChangeSchedule {
  const current = currentSchedulePhase(input.phases, input.now);
  if (!current || !current.end_date) {
    throw new Error("No se pudo determinar el periodo en curso de la suscripción");
  }
  const idOf = (v: string | { id: string }) => (typeof v === "string" ? v : v.id);
  const currentItems: ScheduleItem[] = current.items.map((item) => {
    const rates = (item.tax_rates ?? []).map(idOf);
    return { price: idOf(item.price), quantity: item.quantity ?? 1, ...(rates.length ? { tax_rates: rates } : {}) };
  });
  // El IVA (tipo incluido en el precio) sigue igual con el plan nuevo: mismo criterio
  // que en el alta. Sin esto la fase nueva se cobraría sin tipo de IVA.
  const rates = currentItems[0]?.tax_rates;
  if (currentItems.length === 0) throw new Error("La suscripción no tiene ningún elemento de precio");
  if (currentItems.length === 1 && currentItems[0].price === input.newPriceId) {
    throw new Error("El periodo en curso ya usa ese plan");
  }
  return {
    effectiveAt: isoDate(current.end_date),
    phases: [
      { start_date: current.start_date, end_date: current.end_date, items: currentItems, proration_behavior: "none" },
      {
        start_date: current.end_date,
        end_date: addOneCalendarMonth(current.end_date),
        items: [{ price: input.newPriceId, quantity: 1, ...(rates ? { tax_rates: rates } : {}) }],
        proration_behavior: "none",
      },
    ],
  };
}

/**
 * Un customer.subscription.updated con el precio de siempre no debe borrar un cambio
 * pendiente: solo se da por aplicado cuando la suscripción ya cobra el plan pendiente
 * o cuando ya no queda programación que lo vaya a aplicar.
 */
export function pendingPlanChangeResolved(input: {
  pendingPlanId: string | null | undefined;
  currentPlanId: string | null | undefined;
  hasLiveSchedule: boolean;
}): boolean {
  if (!input.pendingPlanId) return true;
  if (input.currentPlanId && input.currentPlanId === input.pendingPlanId) return true;
  return !input.hasLiveSchedule;
}
