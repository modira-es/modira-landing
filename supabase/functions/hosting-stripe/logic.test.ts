// deno test supabase/functions/hosting-stripe/logic.test.ts
import { assert, assertEquals, assertThrows } from "jsr:@std/assert@1";
import {
  changePriceParams,
  createSubscriptionParams,
  findLiveHostingSubscription,
  type HostingPlan,
  idempotencyKeyFor,
  safeErrorMessage,
  subscriptionPayload,
  terminalStatusWithoutStripe,
  vatPercentage,
} from "./logic.ts";

function plan(overrides: Partial<HostingPlan> = {}): HostingPlan {
  return {
    request_id: "req-1",
    company_id: "company-1",
    idempotency_key: "hosting:activation:act-1",
    create_idempotency_key: "hosting:company-1:create:0",
    action: "create",
    plan: { id: "plan-adv", code: "hosting_advanced", nombre: "Hosting Avanzado", precio: 49.9, stripe_price_id: "price_adv", hosting_tier: "advanced" },
    contract: null,
    customer: { stripe_customer_id: "cus_1", payment_method_id: null },
    collection_method: "send_invoice",
    days_until_due: 15,
    vat: { iva_aplicado: true, iva_porcentaje: 21, provisional: true },
    user_id: "user-1",
    ...overrides,
  };
}

Deno.test("sin método guardado: factura a 15 días, sin prorrateo y con metadatos de hosting", () => {
  const params = createSubscriptionParams(plan(), "cus_1", "txr_21");
  assertEquals(params.collection_method, "send_invoice");
  assertEquals((params as Record<string, unknown>).days_until_due, 15);
  assertEquals(params.proration_behavior, "none");
  assertEquals(params.default_tax_rates, ["txr_21"]);
  assertEquals(params.metadata.modira_contract_kind, "hosting");
  assertEquals(params.metadata.modira_company_id, "company-1");
});

Deno.test("con método guardado: cobro automático con ese método", () => {
  const params = createSubscriptionParams(
    plan({ collection_method: "charge_automatically", customer: { stripe_customer_id: "cus_1", payment_method_id: "pm_1" } }),
    "cus_1",
    null,
  );
  assertEquals(params.collection_method, "charge_automatically");
  assertEquals((params as Record<string, unknown>).default_payment_method, "pm_1");
  assertEquals((params as Record<string, unknown>).default_tax_rates, undefined);
});

Deno.test("sin precio de Stripe no se crea nada", () => {
  assertThrows(() => createSubscriptionParams(plan({ plan: { ...plan().plan!, stripe_price_id: null } }), "cus_1", null));
  assertEquals(terminalStatusWithoutStripe(plan({ action: "pending_setup" }))?.status, "pending_setup");
  assert(terminalStatusWithoutStripe(plan({ action: "pending_setup" }))!.message.includes("ninguna suscripción"));
  assertEquals(terminalStatusWithoutStripe(plan({ action: "none" }))?.status, "done");
  assertEquals(terminalStatusWithoutStripe(plan()), null);
});

Deno.test("cambio de modalidad: misma línea, sin prorrateo, anula una baja programada", () => {
  const params = changePriceParams(plan({
    action: "change_price",
    contract: { id: "c1", stripe_subscription_id: "sub_1", stripe_subscription_item_id: "si_1", current_period_end: "2027-01-04", cancel_at_period_end: true, tier: "basic" },
  }));
  assertEquals(params.items, [{ id: "si_1", price: "price_adv" }]);
  assertEquals(params.proration_behavior, "none");
  assertEquals(params.cancel_at_period_end, false);
});

Deno.test("claves de idempotencia estables por solicitud; el alta, estable por empresa", () => {
  assertEquals(idempotencyKeyFor(plan()), "hosting:company-1:create:0");
  assertEquals(idempotencyKeyFor(plan({ action: "change_price" })), "hosting:activation:act-1:change:price_adv");
  assertEquals(idempotencyKeyFor(plan({ action: "cancel_at_period_end" })), "hosting:activation:act-1:cancel");
  assertEquals(idempotencyKeyFor(plan({ action: "none" })), null);
  // Dos solicitudes distintas de la misma empresa comparten la clave del alta.
  assertEquals(idempotencyKeyFor(plan({ request_id: "req-2", idempotency_key: "hosting:resync:x" })), "hosting:company-1:create:0");
});

Deno.test("IVA provisional: porcentaje normalizado o sin IVA", () => {
  assertEquals(vatPercentage(plan()), 21);
  assertEquals(vatPercentage(plan({ vat: { iva_aplicado: false, iva_porcentaje: 21, provisional: true } })), null);
  assertEquals(vatPercentage(plan({ vat: { iva_aplicado: true, iva_porcentaje: 0, provisional: true } })), null);
});

Deno.test("recupera una suscripción viva del hosting de la empresa (no duplica)", () => {
  const subs = [
    { id: "sub_m", status: "active", metadata: { modira_contract_kind: "maintenance", modira_company_id: "company-1" } },
    { id: "sub_old", status: "canceled", metadata: { modira_contract_kind: "hosting", modira_company_id: "company-1" } },
    { id: "sub_h", status: "past_due", metadata: { modira_contract_kind: "hosting", modira_company_id: "company-1" } },
  ];
  assertEquals(findLiveHostingSubscription(subs, "company-1")?.id, "sub_h");
  assertEquals(findLiveHostingSubscription(subs, "company-2"), null);
});

Deno.test("payload de suscripción con fechas ISO", () => {
  const p = subscriptionPayload({
    id: "sub_1", status: "active", customer: "cus_1", cancel_at_period_end: false, collection_method: "send_invoice",
    items: { data: [{ id: "si_1", price: { id: "price_adv" }, current_period_start: 1796342400, current_period_end: 1799020800 }] },
  }, { plan_id: "plan-adv" });
  assertEquals(p.price_id, "price_adv");
  assertEquals(p.period_start, "2026-12-04");
  assertEquals(p.period_end, "2027-01-04");
  assertEquals((p as Record<string, unknown>).plan_id, "plan-adv");
});

Deno.test("los errores no exponen claves", () => {
  assertEquals(safeErrorMessage(new Error("Invalid API Key provided: sk_test_abc123")), "Invalid API Key provided: [clave]");
});
