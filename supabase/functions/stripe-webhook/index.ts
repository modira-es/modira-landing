import Stripe from "npm:stripe@18.5.0";
import { createClient } from "npm:@supabase/supabase-js@2";
import { eventBelongsToThisEnv } from "../_shared/stripe_env.ts";

const stripeSecretKey = Deno.env.get("STRIPE_SECRET_KEY");
const webhookSecret = Deno.env.get("STRIPE_WEBHOOK_SECRET");
const supabaseUrl = Deno.env.get("SUPABASE_URL");
const supabaseServiceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

if (!stripeSecretKey) {
  throw new Error("STRIPE_SECRET_KEY no está configurado");
}

if (!webhookSecret) {
  throw new Error("STRIPE_WEBHOOK_SECRET no está configurado");
}

if (!supabaseUrl) {
  throw new Error("SUPABASE_URL no está configurado");
}

if (!supabaseServiceRoleKey) {
  throw new Error(
    "SUPABASE_SERVICE_ROLE_KEY no está configurado"
  );
}

const stripe = new Stripe(stripeSecretKey, {
  apiVersion: "2025-08-27.basil",
});

const supabase = createClient(
  supabaseUrl,
  supabaseServiceRoleKey
);

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return new Response(
      JSON.stringify({
        error: "Método no permitido",
      }),
      {
        status: 405,
        headers: {
          "Content-Type": "application/json",
        },
      }
    );
  }

  const signature = request.headers.get(
    "stripe-signature"
  );

  if (!signature) {
    return new Response(
      JSON.stringify({
        error: "Falta el header stripe-signature",
      }),
      {
        status: 400,
        headers: {
          "Content-Type": "application/json",
        },
      }
    );
  }

  const rawBody = await request.text();

  let event: Stripe.Event;

  try {
    event = await stripe.webhooks.constructEventAsync(
      rawBody,
      signature,
      webhookSecret
    );
  } catch (error) {
    console.error(
      "Error verificando firma de Stripe:",
      error
    );

    return new Response(
      JSON.stringify({
        error: "Firma de Stripe inválida",
      }),
      {
        status: 400,
        headers: {
          "Content-Type": "application/json",
        },
      }
    );
  }

  // Evento de otro entorno (pruebas E2E locales sobre el mismo sandbox): se confirma sin
  // procesarlo. Ver _shared/stripe_env.ts.
  if (!(await eventBelongsToThisEnv(stripe, event))) {
    return new Response(JSON.stringify({ received: true, ignored: "other_environment" }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  }

  console.log(
    `Stripe event recibido: ${event.id} (${event.type})`
  );

  /*
   * ============================================================
   * IDEMPOTENCIA
   * ============================================================
   *
   * Stripe puede reenviar el mismo evento.
   *
   * Si ya lo procesamos, devolvemos 200 y no hacemos nada más.
   */

  // Idempotencia por (endpoint, stripe_event_id) — migración 189.
  // Auditoría 2026-12-01 (S-15): el evento se RESERVA antes de procesarlo
  // (fila 'processing' con UNIQUE(endpoint, stripe_event_id)), igual que en
  // maintenance-stripe. Dos entregas simultáneas ya no se procesan dos veces.
  const claimed = await claimWebhookEvent(event.id, event.type);
  const claim = claimed.result;
  const claimStartedAt = claimed.startedAt;

  if (claim === "processed") {
    return new Response(
      JSON.stringify({ received: true, already_processed: true }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  }

  if (claim === "busy") {
    // Otra invocación lo está procesando: 409 para que Stripe reintente
    // más tarde si aquella falla.
    return new Response(
      JSON.stringify({ received: false, processing: true }),
      { status: 409, headers: { "Content-Type": "application/json" } },
    );
  }

  if (claim === "error") {
    return new Response(
      JSON.stringify({ error: "Error comprobando idempotencia" }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }

  /*
   * ============================================================
   * FUNCIÓN AUXILIAR
   * ============================================================
   *
   * Registra un PaymentIntent mediante la RPC segura de
   * PostgreSQL.
   *
   * La RPC:
   *
   * - obtiene la factura
   * - obtiene company_id
   * - obtiene user_id
   * - obtiene importe_a_pagar
   * - comprueba el importe
   * - comprueba la moneda
   * - registra payments
   * - marca invoices como pagada cuando corresponde
   */

  const registerPaymentIntent = async (
    paymentIntent: Stripe.PaymentIntent,
    checkoutSessionId: string | null = null
  ) => {
    const invoiceId = paymentIntent.metadata?.invoice_id;

    if (!invoiceId) {
      // Otros PaymentIntents de Stripe pueden pertenecer a pagos ajenos a Modira.
      console.log(`PaymentIntent ${paymentIntent.id} sin metadata.invoice_id; se ignora.`);
      return null;
    }

    // Si este pago procede del nuevo flujo fiscal, adjuntamos el PaymentIntent
    // a la factura de Stripe para que la factura quede marcada como pagada allí.
    const stripeInvoiceId = paymentIntent.metadata?.stripe_invoice_id;

    if (paymentIntent.status === "succeeded" && stripeInvoiceId) {
      const stripeInvoice = await stripe.invoices.retrieve(
        stripeInvoiceId,
        {
          expand: ["payments.data.payment.payment_intent"],
        },
      );
      const invoiceWithPayments = stripeInvoice as Stripe.Invoice & {
        payments?: {
          data?: Array<{
            payment?: {
              payment_intent?: string | Stripe.PaymentIntent | null;
            } | null;
          }>;
        };
      };
      const paymentEntries =
        invoiceWithPayments.payments?.data ?? [];
      const alreadyAttached = paymentEntries.some((entry) => {
        const attached = entry.payment?.payment_intent;
        const attachedId = typeof attached === "string"
          ? attached
          : attached?.id;

        return attachedId === paymentIntent.id;
      });
      const invoiceCustomerId =
        typeof stripeInvoice.customer === "string"
          ? stripeInvoice.customer
          : stripeInvoice.customer?.id;
      const paymentCustomerId =
        typeof paymentIntent.customer === "string"
          ? paymentIntent.customer
          : paymentIntent.customer?.id;

      if (
        stripeInvoice.metadata?.invoice_id !== invoiceId ||
        stripeInvoice.currency !== paymentIntent.currency ||
        stripeInvoice.total !== paymentIntent.amount ||
        !invoiceCustomerId ||
        !paymentCustomerId ||
        invoiceCustomerId !== paymentCustomerId
      ) {
        throw new Error(
          `PaymentIntent ${paymentIntent.id} no coincide con la factura fiscal ${stripeInvoiceId}`,
        );
      }

      const isAttachedTo = (invoice: Stripe.Invoice) =>
        ((invoice as Stripe.Invoice & {
          payments?: {
            data?: Array<{
              payment?: {
                payment_intent?: string | Stripe.PaymentIntent | null;
              } | null;
            }>;
          };
        }).payments?.data ?? []).some((entry) => {
          const attached = entry.payment?.payment_intent;
          const attachedId = typeof attached === "string"
            ? attached
            : attached?.id;

          return attachedId === paymentIntent.id;
        });

      let confirmedInvoice: Stripe.Invoice = stripeInvoice;

      if (!alreadyAttached) {
        if (
          stripeInvoice.status === "open" &&
          stripeInvoice.amount_due === paymentIntent.amount
        ) {
          try {
            await stripe.invoices.attachPayment(stripeInvoiceId, {
              payment_intent: paymentIntent.id,
            });
          } catch (attachError) {
            // Carrera conocida: checkout.session.completed y payment_intent.succeeded
            // del mismo pago llegan a la vez y ambos intentan adjuntarlo. El segundo
            // falla porque la factura ya está pagada; se comprueba abajo si fue con
            // este mismo pago y, si es así, se trata como ya procesado (sin 500).
            console.warn(
              `attachPayment ${stripeInvoiceId}/${paymentIntent.id} rechazado; se comprueba si ya estaba adjunto`,
              attachError instanceof Error ? attachError.message : attachError,
            );
          }
        }

        // Releer la factura (con reintentos cortos por si el otro evento aún
        // está terminando de adjuntar el pago).
        for (let attempt = 0; attempt < 3; attempt++) {
          if (attempt > 0) await new Promise((r) => setTimeout(r, 1000));
          confirmedInvoice = await stripe.invoices.retrieve(stripeInvoiceId, {
            expand: ["payments.data.payment.payment_intent"],
          });
          if (confirmedInvoice.status === "paid" && isAttachedTo(confirmedInvoice)) break;
        }
      }

      // Seguridad intacta: solo se continúa si Stripe tiene la factura pagada
      // precisamente con este PaymentIntent. Pagada con otro pago, anulada o
      // con otro importe sigue siendo un error.
      if (
        confirmedInvoice.status !== "paid" ||
        !isAttachedTo(confirmedInvoice)
      ) {
        throw new Error(
          `Stripe no confirmó como pagada la factura ${stripeInvoiceId} con el pago ${paymentIntent.id}`,
        );
      }
    }

    let status: string;


switch (paymentIntent.status) {
  case "succeeded":
    status = "succeeded";
    break;

  case "canceled":
    status = "canceled";
    break;

  case "requires_payment_method":
    status = "failed";
    break;

  default:
    throw new Error(
      `PaymentIntent ${paymentIntent.id} tiene un estado no soportado: ${paymentIntent.status}`
    );
}

    const paidAt =
      paymentIntent.status === "succeeded"
        ? new Date().toISOString()
        : null;

    if (
      !checkoutSessionId &&
      paymentIntent.status === "succeeded"
    ) {
      const sessions = await stripe.checkout.sessions.list({
        payment_intent: paymentIntent.id,
        limit: 1,
      });

      checkoutSessionId = sessions.data[0]?.id ?? null;
    }

    const { data, error } = await supabase.rpc(
      "register_stripe_invoice_payment",
      {
        p_invoice_id: invoiceId,
        p_checkout_session_id:
          checkoutSessionId,
        p_payment_intent_id:
          paymentIntent.id,
        p_amount: paymentIntent.amount,
        p_currency:
          paymentIntent.currency.toUpperCase(),
        p_status: status,
        p_paid_at: paidAt,
        p_description:
          paymentIntent.description ??
          null,
      }
    );

    if (error) {
      throw new Error(
        `Error registrando pago ${paymentIntent.id}: ${error.message}`
      );
    }

    if (stripeInvoiceId || checkoutSessionId) {
      const paymentLink: {
        stripe_invoice_id?: string;
        stripe_checkout_session_id?: string;
      } = {};

      if (stripeInvoiceId) {
        paymentLink.stripe_invoice_id = stripeInvoiceId;
      }

      if (checkoutSessionId) {
        paymentLink.stripe_checkout_session_id =
          checkoutSessionId;
      }

      const {
        data: linkedPayment,
        error: paymentLinkError,
      } = await supabase
        .from("payments")
        .update(paymentLink)
        .eq("invoice_id", invoiceId)
        .eq("stripe_payment_intent_id", paymentIntent.id)
        .select("id")
        .maybeSingle();

      if (paymentLinkError) {
        throw new Error(
          `Error vinculando el pago ${paymentIntent.id} con la factura de Stripe: ${paymentLinkError.message}`,
        );
      }

      if (!linkedPayment) {
        throw new Error(
          `No se encontró el pago ${paymentIntent.id} para vincularlo con la factura de Stripe`,
        );
      }
    }

    return data;
  };

  try {
    /*
     * ==========================================================
     * CHECKOUT SESSION COMPLETED
     * ==========================================================
     *
     * IMPORTANTE:
     *
     * checkout.session.completed NO marca la factura como
     * pagada por sí solo.
     *
     * La confirmación definitiva del pago la hacemos mediante
     * PaymentIntent.
     */

    if (
      event.type ===
      "checkout.session.completed"
    ) {
      const session =
        event.data.object as Stripe.Checkout.Session;

      console.log("Checkout Session completada:", session.id);

      // Las sesiones de suscripción (mantenimiento) no tienen
      // PaymentIntent propio y las procesa maintenance-stripe.
      if (session.mode !== "payment") {
        console.log(
          `Checkout Session ${session.id} en modo ${session.mode}; la gestiona otro endpoint, se ignora.`,
        );
      } else if (session.payment_status === "paid") {
        if (!session.payment_intent) {
          throw new Error(
            `Checkout Session ${session.id} no tiene PaymentIntent`,
          );
        }

        const paymentIntent =
          await stripe.paymentIntents.retrieve(
            typeof session.payment_intent === "string"
              ? session.payment_intent
              : session.payment_intent.id,
          );

        await registerPaymentIntent(
          paymentIntent,
          session.id,
        );
      }
    }

    /*
     * ==========================================================
     * CHECKOUT ASYNC PAYMENT SUCCEEDED
     * ==========================================================
     */

    if (
      event.type ===
      "checkout.session.async_payment_succeeded"
    ) {
      const session =
        event.data.object as Stripe.Checkout.Session;

      // Las sesiones de suscripción las gestiona maintenance-stripe.
      if (session.mode !== "payment") {
        console.log(`Checkout Session ${session.id} en modo ${session.mode}; se ignora.`);
      } else {
        if (!session.payment_intent) {
          throw new Error(
            `Checkout Session ${session.id} no tiene PaymentIntent`
          );
        }

        const paymentIntent =
          await stripe.paymentIntents.retrieve(
            typeof session.payment_intent === "string"
              ? session.payment_intent
              : session.payment_intent.id
          );

        await registerPaymentIntent(
          paymentIntent,
          session.id
        );
      }
    }
    /*
     * ==========================================================
     * CHECKOUT ASYNC PAYMENT FAILED
     * ==========================================================
     */

    if (
      event.type ===
      "checkout.session.async_payment_failed"
    ) {
      const session =
        event.data.object as Stripe.Checkout.Session;

      // Las sesiones de suscripción las gestiona maintenance-stripe.
      if (session.mode !== "payment") {
        console.log(`Checkout Session ${session.id} en modo ${session.mode}; se ignora.`);
      } else {
        if (!session.payment_intent) {
          throw new Error(
            `Checkout Session ${session.id} no tiene PaymentIntent`
          );
        }

        const paymentIntent =
          await stripe.paymentIntents.retrieve(
            typeof session.payment_intent === "string"
              ? session.payment_intent
              : session.payment_intent.id
          );

        await registerPaymentIntent(
          paymentIntent,
          session.id
        );
      }
    }

    /*
     * ==========================================================
     * PAYMENT INTENT SUCCEEDED
     * ==========================================================
     */

    if (
      event.type ===
      "payment_intent.succeeded"
    ) {
      const paymentIntent =
        event.data.object as Stripe.PaymentIntent;

      await registerPaymentIntent(
        paymentIntent
      );
    }

    /*
     * ==========================================================
     * PAYMENT INTENT FAILED
     * ==========================================================
     */

    if (
      event.type ===
      "payment_intent.payment_failed"
    ) {
      const paymentIntent =
        event.data.object as Stripe.PaymentIntent;

      await registerPaymentIntent(
        paymentIntent
      );
    }

    /*
     * ==========================================================
     * PAYMENT INTENT CANCELED
     * ==========================================================
     */

    if (
      event.type ===
      "payment_intent.canceled"
    ) {
      const paymentIntent =
        event.data.object as Stripe.PaymentIntent;

      await registerPaymentIntent(
        paymentIntent
      );
    }

    /*
     * ==========================================================
     * REGISTRAR EVENTO PROCESADO
     * ==========================================================
     */

    const { error: eventProcessedError } = await supabase
      .from("stripe_webhook_events")
      .update({
        status: "processed",
        processed_at: new Date().toISOString(),
        processing_started_at: null,
        last_error: null,
        updated_at: new Date().toISOString(),
      })
      .eq("stripe_event_id", event.id)
      .eq("endpoint", "stripe-webhook")
      .eq("processing_started_at", claimStartedAt);

    if (eventProcessedError) {
      throw eventProcessedError;
    }

    console.log(
      `Evento ${event.id} procesado correctamente`
    );

    return new Response(
      JSON.stringify({
        received: true,
      }),
      {
        status: 200,
        headers: {
          "Content-Type": "application/json",
        },
      }
    );
  } catch (error) {
    console.error(
      `Error procesando evento ${event.id}:`,
      error
    );

    await supabase
      .from("stripe_webhook_events")
      .update({
        status: "failed",
        processing_started_at: null,
        last_error: (error instanceof Error ? error.message : String(error)).slice(0, 4000),
        updated_at: new Date().toISOString(),
      })
      .eq("stripe_event_id", event.id)
      .eq("endpoint", "stripe-webhook")
      .eq("processing_started_at", claimStartedAt);

    return new Response(
      JSON.stringify({ error: "Error procesando webhook" }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }
});
// ============================================================
// RESERVA ATÓMICA DEL EVENTO (S-15)
// ============================================================
const WEBHOOK_PROCESSING_TIMEOUT_MS = 10 * 60 * 1000;

async function claimWebhookEvent(
  eventId: string,
  eventType: string,
): Promise<{ result: "claimed" | "processed" | "busy" | "error"; startedAt: string }> {
  const now = new Date().toISOString();
  // Evento ya registrado antes de la migración 189.
  const legacy = await supabase
    .from("stripe_webhook_events")
    .select("id")
    .eq("stripe_event_id", eventId)
    .eq("endpoint", "legacy")
    .limit(1)
    .maybeSingle();
  if (legacy.error) {
    console.error("Error comprobando evento legacy:", legacy.error);
    return { result: "error", startedAt: now };
  }
  if (legacy.data) return { result: "processed", startedAt: now };

  const insert = await supabase
    .from("stripe_webhook_events")
    .insert({
      stripe_event_id: eventId,
      event_type: eventType,
      endpoint: "stripe-webhook",
      status: "processing",
      attempt_count: 1,
      processing_started_at: now,
      updated_at: now,
    });
  if (!insert.error) return { result: "claimed", startedAt: now };
  if (insert.error.code !== "23505") {
    console.error("Error reservando evento:", insert.error);
    return { result: "error", startedAt: now };
  }

  const { data: row, error } = await supabase
    .from("stripe_webhook_events")
    .select("id, status, attempt_count, processing_started_at")
    .eq("stripe_event_id", eventId)
    .eq("endpoint", "stripe-webhook")
    .maybeSingle();
  if (error || !row) {
    console.error("Error leyendo evento reservado:", error);
    return { result: "error", startedAt: now };
  }
  if (row.status === "processed") return { result: "processed", startedAt: now };

  const started = row.processing_started_at ? new Date(row.processing_started_at).getTime() : NaN;
  const stale = !Number.isFinite(started) || Date.now() - started >= WEBHOOK_PROCESSING_TIMEOUT_MS;
  if (row.status === "processing" && !stale) return { result: "busy", startedAt: now };

  // Reintento de un evento fallido o de una reserva caducada: solo gana
  // quien actualiza la fila tal y como la leyó.
  let retry = supabase
    .from("stripe_webhook_events")
    .update({
      status: "processing",
      attempt_count: Number(row.attempt_count || 0) + 1,
      processing_started_at: now,
      processed_at: null,
      last_error: null,
      updated_at: now,
    })
    .eq("id", row.id)
    .eq("status", row.status);
  retry = row.processing_started_at
    ? retry.eq("processing_started_at", row.processing_started_at)
    : retry.is("processing_started_at", null);
  const { data: won, error: retryError } = await retry.select("id").maybeSingle();
  if (retryError) {
    console.error("Error reintentando evento:", retryError);
    return { result: "error", startedAt: now };
  }
  return { result: won ? "claimed" : "busy", startedAt: now };
}
