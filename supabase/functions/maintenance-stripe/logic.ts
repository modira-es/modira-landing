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
