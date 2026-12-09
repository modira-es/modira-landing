// deno test supabase/functions/maintenance-stripe/logic.test.ts
import { assertEquals, assertThrows } from "jsr:@std/assert@1";
import {
  endedOnFor,
  lastServiceDay,
  planCareCancellation,
  RENEWAL_GRACE_HOURS,
  scheduleToRelease,
} from "./logic.ts";

const DAY = 24 * 60 * 60;
const HOUR = 60 * 60;
// Periodo 2026-12-10 10:00 UTC → 2027-01-10 10:00 UTC.
const START = Date.UTC(2026, 11, 10, 10) / 1000;
const END = Date.UTC(2027, 0, 10, 10) / 1000;

function plan(now: number, latestInvoice: Parameters<typeof planCareCancellation>[0]["latestInvoice"] = null) {
  return planCareCancellation({ now, periodStart: START, periodEnd: END, latestInvoice });
}

// La factura que abrió el periodo en curso, ya pagada: es la normal a mitad de periodo.
const paidOpening = { id: "in_open", status: "paid", billing_reason: "subscription_cycle", created: START, amount_due: 14900, amount_remaining: 0 };

for (const days of [30, 7, 1]) {
  Deno.test(`baja a ${days} días de la renovación: fin del periodo pagado, sin cobro siguiente`, () => {
    const now = Math.max(START + HOUR, END - days * DAY);
    assertEquals(plan(now, paidOpening), { kind: "period_end", effectiveAt: "2027-01-10" });
  });
}

Deno.test("baja el mismo día de la renovación, antes de la hora: fin del periodo pagado", () => {
  assertEquals(plan(END - 2 * HOUR, paidOpening), { kind: "period_end", effectiveAt: "2027-01-10" });
});

Deno.test("baja con la renovación en borrador (Stripe ya generó la factura): se detiene (nunca se numera ni se cobra) y termina ya", () => {
  // El periodo ya avanzó en Stripe: el nuevo empieza el 10-01 y la factura es un borrador.
  const newStart = END;
  const newEnd = Date.UTC(2027, 1, 10, 10) / 1000;
  const draft = { id: "in_draft", status: "draft", billing_reason: "subscription_cycle", created: newStart, amount_due: 14900, amount_remaining: 14900 };
  const p = planCareCancellation({ now: newStart + 20 * 60, periodStart: newStart, periodEnd: newEnd, latestInvoice: draft });
  assertEquals(p, { kind: "end_now_discard_renewal", effectiveAt: "2027-01-10", invoiceId: "in_draft", invoiceAction: "stop_draft" });
  // La cobertura termina el último día del periodo pagado.
  assertEquals(lastServiceDay(p.effectiveAt), "2027-01-09");
});

Deno.test("renovación finalizada y sin pagar (cobro fallido) dentro del margen: se anula y termina ya", () => {
  const newStart = END;
  const newEnd = Date.UTC(2027, 1, 10, 10) / 1000;
  const open = { id: "in_openrenew", status: "open", billing_reason: "subscription_cycle", created: newStart, amount_due: 14900, amount_remaining: 14900 };
  const p = planCareCancellation({ now: newStart + 3 * HOUR, periodStart: newStart, periodEnd: newEnd, latestInvoice: open });
  assertEquals(p, { kind: "end_now_discard_renewal", effectiveAt: "2027-01-10", invoiceId: "in_openrenew", invoiceAction: "void_open" });
});

Deno.test(`pasado el margen de ${RENEWAL_GRACE_HOURS} h, una renovación impagada no se descarta (impago)`, () => {
  const newStart = END;
  const newEnd = Date.UTC(2027, 1, 10, 10) / 1000;
  const open = { id: "in_late", status: "open", billing_reason: "subscription_cycle", created: newStart, amount_due: 14900, amount_remaining: 14900 };
  const p = planCareCancellation({ now: newStart + (RENEWAL_GRACE_HOURS + 1) * HOUR, periodStart: newStart, periodEnd: newEnd, latestInvoice: open });
  assertEquals(p, { kind: "period_end", effectiveAt: "2027-02-10" });
});

Deno.test("renovación ya pagada: el periodo nuevo está pagado y la baja va a su final", () => {
  const newStart = END;
  const newEnd = Date.UTC(2027, 1, 10, 10) / 1000;
  const paid = { id: "in_paid", status: "paid", billing_reason: "subscription_cycle", created: newStart, amount_due: 14900, amount_remaining: 0 };
  assertEquals(planCareCancellation({ now: newStart + 2 * HOUR, periodStart: newStart, periodEnd: newEnd, latestInvoice: paid }),
    { kind: "period_end", effectiveAt: "2027-02-10" });
});

Deno.test("la factura del alta o una factura manual nunca se descartan", () => {
  const firstInvoice = { id: "in_create", status: "open", billing_reason: "subscription_create", created: START, amount_due: 14900, amount_remaining: 14900 };
  assertEquals(plan(START + HOUR, firstInvoice).kind, "period_end");
  const manual = { id: "in_manual", status: "draft", billing_reason: "manual", created: START + HOUR, amount_due: 500, amount_remaining: 500 };
  assertEquals(plan(START + 2 * HOUR, manual).kind, "period_end");
});

Deno.test("una renovación a 0 € no se toca", () => {
  const zero = { id: "in_zero", status: "draft", billing_reason: "subscription_cycle", created: START, amount_due: 0, amount_remaining: 0 };
  assertEquals(plan(START + 10 * 60, zero).kind, "period_end");
});

Deno.test("con un cambio de plan pendiente: se libera la programación y la baja manda", () => {
  assertEquals(scheduleToRelease("sub_sched_1", "active"), "sub_sched_1");
  assertEquals(scheduleToRelease({ id: "sub_sched_2" }, "not_started"), "sub_sched_2");
  assertEquals(scheduleToRelease("sub_sched_3", "released"), null);
  assertEquals(scheduleToRelease(null, "active"), null);
  // La fecha de fin es la del periodo en curso, no la del plan nuevo.
  assertEquals(plan(END - 3 * DAY, paidOpening), { kind: "period_end", effectiveAt: "2027-01-10" });
});

Deno.test("periodo no válido: error claro", () => {
  assertThrows(() => planCareCancellation({ now: START, periodStart: END, periodEnd: START }));
});

Deno.test("fin guardado por el webhook: el de la baja o, si no, el de Stripe", () => {
  assertEquals(endedOnFor({ metadata: { modira_cancel_effective_at: "2027-01-10" }, ended_at: END + 30 * 60 }), "2027-01-10");
  assertEquals(endedOnFor({ metadata: {}, ended_at: Date.UTC(2027, 0, 11, 0, 30) / 1000 }), "2027-01-11");
  assertEquals(endedOnFor({ metadata: { modira_cancel_effective_at: "no-es-fecha" }, canceled_at: END }), "2027-01-10");
  assertEquals(endedOnFor({}), null);
});

Deno.test("último día de servicio: el anterior al fin exclusivo (como la 225)", () => {
  assertEquals(lastServiceDay("2027-01-10"), "2027-01-09");
  assertEquals(lastServiceDay("2027-03-01"), "2027-02-28");
});
