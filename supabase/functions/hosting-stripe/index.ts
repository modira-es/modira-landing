import { SESSION_BLOCK_MESSAGE, sessionSecurityBlock } from "../_shared/session_gate.ts";
// MODIRA — Supabase Edge Function: hosting-stripe (242)
//
// Cobro de la cuota de hosting por empresa. activate_project_service y los
// cambios de modalidad no llaman a Stripe: dejan una solicitud en
// public.hosting_billing_requests. Esta función la procesa:
//   - process_queue          Dirección (JWT) o el cron (cabecera x-modira-cron-secret)
//   - create_setup_session   cliente: Checkout en modo setup para guardar el método de pago
//   - confirm_setup_session  cliente: al volver de Checkout, guarda el método
//
// Los webhooks de Stripe de estas suscripciones los recibe el endpoint ya
// registrado de maintenance-stripe (metadata modira_contract_kind = hosting).
//
// Garantías:
//   - Mientras el plan no tenga stripe_price_id, la solicitud queda en
//     pending_setup y no se llama a Stripe (no se cobra nada).
//   - Cada operación usa una clave de idempotencia derivada de la solicitud; el
//     alta usa una clave estable por empresa y, antes de crear, busca una
//     suscripción viva del hosting de la empresa: reintentos y solicitudes
//     repetidas no duplican.
//   - Los cambios de modalidad no prorratean: entran en la siguiente renovación
//     y no tocan facturas emitidas. Un impago nunca pausa nada.
//   - Solo modo test hasta nueva orden: la función se niega a operar con una
//     clave live salvo que HOSTING_STRIPE_ALLOW_LIVE = "true".
//
// Secretos: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, STRIPE_SECRET_KEY,
// MODIRA_APP_URL, MODIRA_ALLOWED_ORIGINS y, opcional, HOSTING_QUEUE_CRON_SECRET.
import Stripe from "npm:stripe@18.5.0";
import { createClient } from "npm:@supabase/supabase-js@2";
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
import { assertCustomerInThisEnv, customerEnvMetadata } from "../_shared/stripe_env.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const STRIPE_SECRET_KEY = Deno.env.get("STRIPE_SECRET_KEY");
const MODIRA_APP_URL = Deno.env.get("MODIRA_APP_URL");
const HOSTING_QUEUE_CRON_SECRET = Deno.env.get("HOSTING_QUEUE_CRON_SECRET") ?? "";
const ALLOW_LIVE = Deno.env.get("HOSTING_STRIPE_ALLOW_LIVE") === "true";

if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY || !STRIPE_SECRET_KEY) {
  throw new Error("Missing required server environment variables");
}

const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: { autoRefreshToken: false, persistSession: false },
});
const stripe = new Stripe(STRIPE_SECRET_KEY, { maxNetworkRetries: 2 });
const STRIPE_IS_LIVE = /^(sk|rk)_live_/.test(STRIPE_SECRET_KEY);

const ALLOWED_ORIGINS = new Set(
  (Deno.env.get("MODIRA_ALLOWED_ORIGINS") ?? "").split(",").map((o) => o.trim()).filter(Boolean),
);

const corsHeaders = () => ({
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-modira-cron-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Max-Age": "86400",
  "Content-Type": "application/json",
});

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: corsHeaders() });

function withAllowedOrigin(response: Response, origin: string | null): Response {
  if (origin && ALLOWED_ORIGINS.has(origin)) {
    response.headers.set("Access-Control-Allow-Origin", origin);
    response.headers.set("Vary", "Origin");
  }
  return response;
}

class HttpError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

function getBearerToken(req: Request): string {
  const match = (req.headers.get("Authorization") || "").match(/^Bearer\s+(.+)$/i);
  if (!match) throw new HttpError(401, "Falta el token de autenticación");
  return match[1];
}

function timingSafeEqual(a: string, b: string): boolean {
  const ea = new TextEncoder().encode(a);
  const eb = new TextEncoder().encode(b);
  if (ea.length !== eb.length) return false;
  let diff = 0;
  for (let i = 0; i < ea.length; i++) diff |= ea[i] ^ eb[i];
  return diff === 0;
}

async function rateLimit(key: string, limit: number, windowSeconds: number) {
  const { error } = await supabase.rpc("enforce_security_rate_limit", {
    p_rate_key: key,
    p_limit: limit,
    p_window_seconds: windowSeconds,
  });
  if (error) throw new HttpError(429, "Demasiadas solicitudes. Inténtalo de nuevo más tarde.");
}

async function requireClient(req: Request) {
  const token = getBearerToken(req);
  const { data, error } = await supabase.auth.getUser(token);
  if (error || !data.user) throw new HttpError(401, "Sesión no válida");
  if (await sessionSecurityBlock(token)) throw new HttpError(403, SESSION_BLOCK_MESSAGE);
  const { data: profile } = await supabase
    .from("profiles").select("id, company_id, status").eq("id", data.user.id).maybeSingle();
  if (!profile || profile.status !== "active" || !profile.company_id) {
    throw new HttpError(403, "La cuenta no está activa o no tiene empresa");
  }
  const { data: worker } = await supabase.from("workers").select("id").eq("auth_user_id", data.user.id).maybeSingle();
  if (worker) throw new HttpError(403, "Esta acción es del área de cliente");
  return { userId: data.user.id, email: data.user.email ?? undefined, companyId: profile.company_id as string };
}

async function requireDirection(req: Request) {
  const token = getBearerToken(req);
  const { data, error } = await supabase.auth.getUser(token);
  if (error || !data.user) throw new HttpError(401, "Sesión no válida");
  if (await sessionSecurityBlock(token)) throw new HttpError(403, SESSION_BLOCK_MESSAGE);
  const userClient = createClient(SUPABASE_URL!, Deno.env.get("SUPABASE_ANON_KEY") ?? SUPABASE_SERVICE_ROLE_KEY!, {
    auth: { autoRefreshToken: false, persistSession: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
  const { data: isDirection, error: rpcError } = await userClient.rpc("current_worker_is_direction");
  if (rpcError || isDirection !== true) throw new HttpError(403, "Solo Dirección procesa la cola del hosting");
  return { userId: data.user.id };
}

function assertTestMode() {
  if (STRIPE_IS_LIVE && !ALLOW_LIVE) {
    throw new HttpError(503, "El cobro del hosting solo está habilitado en modo test de Stripe.");
  }
}

// ---------------------------------------------------------------------------
// Stripe: cliente e IVA (mismo criterio que maintenance-stripe)
// ---------------------------------------------------------------------------
async function findOrCreateCustomer(companyId: string, knownCustomerId: string | null, email?: string) {
  if (knownCustomerId) {
    await assertCustomerInThisEnv(stripe, knownCustomerId);
    return knownCustomerId;
  }
  const search = await stripe.customers.search({ query: `metadata['modira_company_id']:'${companyId}'`, limit: 1 });
  if (search.data.length > 0) {
    await assertCustomerInThisEnv(stripe, search.data[0]);
    return search.data[0].id;
  }
  const { data: company } = await supabase
    .from("companies").select("company_name, legal_name, cif_vat, billing_email").eq("id", companyId).maybeSingle();
  const customer = await stripe.customers.create(
    {
      name: company?.legal_name || company?.company_name || "Cliente Modira",
      email: company?.billing_email || email,
      metadata: { modira_company_id: companyId, ...(company?.cif_vat ? { modira_tax_id: company.cif_vat } : {}), ...customerEnvMetadata() },
    },
    { idempotencyKey: `hosting:customer:${companyId}` },
  );
  return customer.id;
}

async function getOrCreateTaxRate(percentage: number | null) {
  if (percentage === null) return null;
  const rates = await stripe.taxRates.list({ active: true, limit: 100 });
  const existing = rates.data.find((r) =>
    r.metadata?.modira_maintenance === "true" &&
    r.metadata?.modira_iva_porcentaje === String(percentage) &&
    r.inclusive === true && r.percentage === percentage
  );
  if (existing) return existing.id;
  // El precio del hosting es final, IVA incluido (provisional: hosting_vat_configuration).
  const created = await stripe.taxRates.create({
    display_name: "IVA",
    description: `IVA mantenimiento Modira ${percentage}%`,
    percentage,
    inclusive: true,
    country: "ES",
    tax_type: "vat",
    metadata: { modira_maintenance: "true", modira_iva_porcentaje: String(percentage) },
  });
  return created.id;
}

// ---------------------------------------------------------------------------
// Cola
// ---------------------------------------------------------------------------
async function complete(requestId: string, status: string, message: string, result?: unknown) {
  const { error } = await supabase.rpc("hosting_complete_request", {
    p_request_id: requestId,
    p_status: status,
    p_message: message,
    p_result: result ?? null,
  });
  if (error) console.error("[hosting-stripe] could not complete request", { requestId, error });
}

async function record(requestId: string, payload: Record<string, unknown>) {
  const { data, error } = await supabase.rpc("hosting_record_subscription", {
    p_request_id: requestId,
    p_subscription: payload,
  });
  if (error) throw error;
  return data as string;
}

async function processRequest(requestId: string) {
  const { data, error } = await supabase.rpc("hosting_billing_plan", { p_request_id: requestId });
  if (error) throw error;
  const plan = data as HostingPlan;

  const terminal = terminalStatusWithoutStripe(plan);
  if (terminal) {
    await complete(requestId, terminal.status, terminal.message, { action: plan.action });
    return { request_id: requestId, action: plan.action, status: terminal.status };
  }
  assertTestMode();
  const key = idempotencyKeyFor(plan)!;

  switch (plan.action) {
    case "create": {
      const customerId = await findOrCreateCustomer(plan.company_id, plan.customer.stripe_customer_id);
      // Recuperación: si una ejecución anterior creó la suscripción y no llegó a
      // registrarla, se registra esa en vez de crear otra.
      const existing = await stripe.subscriptions.list({ customer: customerId, status: "all", limit: 100 });
      let subscription = findLiveHostingSubscription(existing.data, plan.company_id);
      if (!subscription) {
        const taxRateId = await getOrCreateTaxRate(vatPercentage(plan));
        subscription = await stripe.subscriptions.create(
          createSubscriptionParams(plan, customerId, taxRateId),
          { idempotencyKey: key },
        );
      }
      const contractId = await record(requestId, subscriptionPayload(subscription, {
        plan_id: plan.plan?.id,
        user_id: plan.user_id,
      }));
      await complete(requestId, "done", "Suscripción de hosting creada.", {
        action: "create", contract_id: contractId, subscription_id: subscription.id,
      });
      return { request_id: requestId, action: "create", status: "done" };
    }
    case "change_price": {
      const subscriptionId = plan.contract?.stripe_subscription_id;
      if (!subscriptionId) throw new Error("El contrato de hosting no tiene suscripción");
      const subscription = await stripe.subscriptions.update(subscriptionId, changePriceParams(plan), { idempotencyKey: key });
      await record(requestId, subscriptionPayload(subscription, {
        plan_id: plan.plan?.id,
        change_effective_at: plan.contract?.current_period_end,
      }));
      await complete(requestId, "done", "Modalidad cambiada: se cobra desde la siguiente renovación.", {
        action: "change_price", effective_from: plan.contract?.current_period_end,
      });
      return { request_id: requestId, action: "change_price", status: "done" };
    }
    case "cancel_at_period_end":
    case "resume": {
      const subscriptionId = plan.contract?.stripe_subscription_id;
      if (!subscriptionId) throw new Error("El contrato de hosting no tiene suscripción");
      const subscription = await stripe.subscriptions.update(
        subscriptionId,
        { cancel_at_period_end: plan.action === "cancel_at_period_end" },
        { idempotencyKey: key },
      );
      const { error: syncError } = await supabase.rpc("hosting_sync_subscription", {
        p_subscription: subscriptionPayload(subscription),
      });
      if (syncError) throw syncError;
      await complete(requestId, "done",
        plan.action === "resume" ? "Baja anulada." : "Hosting cancelado al final del periodo pagado.",
        { action: plan.action });
      return { request_id: requestId, action: plan.action, status: "done" };
    }
    default:
      throw new Error(`Acción de hosting desconocida: ${plan.action}`);
  }
}

async function processQueue(req: Request, body: Record<string, unknown>) {
  const cronHeader = req.headers.get("x-modira-cron-secret") ?? "";
  if (!(HOSTING_QUEUE_CRON_SECRET && cronHeader && timingSafeEqual(cronHeader, HOSTING_QUEUE_CRON_SECRET))) {
    const { userId } = await requireDirection(req);
    await rateLimit(`hosting:process_queue:${userId}`, 30, 3600);
  }
  const limit = Math.min(Math.max(Number(body.limit) || 10, 1), 25);
  const { data: claimed, error } = await supabase.rpc("hosting_claim_billing_requests", { p_limit: limit });
  if (error) throw error;
  const results: unknown[] = [];
  for (const request of (claimed ?? []) as Array<{ id: string }>) {
    try {
      results.push(await processRequest(request.id));
    } catch (err) {
      const message = err instanceof HttpError ? err.message : safeErrorMessage(err);
      console.error("[hosting-stripe] request failed", { request_id: request.id, message });
      await complete(request.id, "failed", message);
      results.push({ request_id: request.id, status: "failed", message });
    }
  }
  return json({ processed: results.length, results });
}

// ---------------------------------------------------------------------------
// Método de pago (opción (a))
// ---------------------------------------------------------------------------
async function createSetupSession(req: Request) {
  assertTestMode();
  const client = await requireClient(req);
  await rateLimit(`hosting:setup_session:${client.userId}`, 10, 3600);
  if (!MODIRA_APP_URL) throw new HttpError(500, "Falta la URL de la aplicación");
  const { data: billing } = await supabase
    .from("company_hosting_billing").select("stripe_customer_id").eq("company_id", client.companyId).maybeSingle();
  const customerId = await findOrCreateCustomer(client.companyId, billing?.stripe_customer_id ?? null, client.email);
  const metadata = {
    modira_purpose: "hosting_payment_method",
    modira_company_id: client.companyId,
    modira_user_id: client.userId,
  };
  const base = MODIRA_APP_URL.replace(/\/+$/, "");
  const session = await stripe.checkout.sessions.create({
    mode: "setup",
    currency: "eur",
    customer: customerId,
    success_url: `${base}/area-cliente/mantenimiento?hosting_setup={CHECKOUT_SESSION_ID}`,
    cancel_url: `${base}/area-cliente/mantenimiento?hosting_setup=cancelled`,
    metadata,
    setup_intent_data: { metadata },
  });
  return json({ url: session.url });
}

async function confirmSetupSession(req: Request, body: Record<string, unknown>) {
  const client = await requireClient(req);
  await rateLimit(`hosting:setup_confirm:${client.userId}`, 20, 3600);
  const sessionId = String(body.session_id ?? "");
  if (!/^cs_(test|live)_[A-Za-z0-9]+$/.test(sessionId)) throw new HttpError(400, "Sesión no válida");
  const session = await stripe.checkout.sessions.retrieve(sessionId, { expand: ["setup_intent.payment_method"] });
  if (session.mode !== "setup" || session.metadata?.modira_purpose !== "hosting_payment_method" ||
      session.metadata?.modira_company_id !== client.companyId) {
    throw new HttpError(403, "Esta sesión no corresponde a tu empresa");
  }
  const setupIntent = session.setup_intent as Stripe.SetupIntent | null;
  const paymentMethod = setupIntent?.payment_method as Stripe.PaymentMethod | string | null | undefined;
  const paymentMethodId = typeof paymentMethod === "string" ? paymentMethod : paymentMethod?.id;
  const customerId = typeof session.customer === "string" ? session.customer : session.customer?.id;
  if (setupIntent?.status !== "succeeded" || !paymentMethodId || !customerId) {
    return json({ saved: false, message: "El método de pago todavía no está confirmado." });
  }
  const card = typeof paymentMethod === "string" ? null : paymentMethod?.card ?? null;
  await stripe.customers.update(customerId, { invoice_settings: { default_payment_method: paymentMethodId } });
  const { error } = await supabase.rpc("hosting_save_payment_method", {
    p_company_id: client.companyId,
    p_user_id: client.userId,
    p_customer_id: customerId,
    p_payment_method_id: paymentMethodId,
    p_brand: card?.brand ?? null,
    p_last4: card?.last4 ?? null,
    p_session_id: session.id,
  });
  if (error) throw error;
  // Con un hosting ya en marcha por factura, pasa a cobro automático con el método nuevo.
  const { data: contract } = await supabase
    .from("maintenance_contracts")
    .select("stripe_subscription_id")
    .eq("company_id", client.companyId).eq("contract_kind", "hosting").in("estado", ["activo", "pausado"])
    .maybeSingle();
  if (contract?.stripe_subscription_id) {
    await stripe.subscriptions.update(contract.stripe_subscription_id, {
      collection_method: "charge_automatically",
      default_payment_method: paymentMethodId,
    });
  }
  return json({ saved: true, brand: card?.brand ?? null, last4: card?.last4 ?? null });
}

// ---------------------------------------------------------------------------
async function handleRequest(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders() });
  if (req.method !== "POST") return json({ error: "Method Not Allowed" }, 405);
  try {
    const body = await req.json().catch(() => ({})) as Record<string, unknown>;
    switch (String(body.action ?? "")) {
      case "process_queue":
        return await processQueue(req, body);
      case "create_setup_session":
        return await createSetupSession(req);
      case "confirm_setup_session":
        return await confirmSetupSession(req, body);
      default:
        throw new HttpError(400, "Acción de hosting no soportada");
    }
  } catch (error) {
    if (error instanceof HttpError) return json({ error: error.message }, error.status);
    console.error("[hosting-stripe] unhandled error", safeErrorMessage(error));
    return json({ error: "Error interno del servidor" }, 500);
  }
}

Deno.serve(async (req) => withAllowedOrigin(await handleRequest(req), req.headers.get("Origin")));
