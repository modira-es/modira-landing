// ============================================================================
// MODIRA — Edge Function automation-sync (migración 215)
//
// Recibe del agente local (modira-automation-agent) los datos de un proveedor
// de automatización y los registra en Supabase. El agente es el único que
// habla con n8n: la API key de n8n nunca llega aquí ni a la base de datos.
//
// Autenticación: Authorization: Bearer <connection_id>.<secreto de 64 hex>
//   El secreto se compara por su SHA-256 con automation_connection_secrets
//   (RPC automation_agent_authenticate, solo service_role). Conexión
//   desactivada = rechazo. verify_jwt = false: el agente no tiene JWT.
//
// Acciones (POST JSON):
//   { action: "hello", instance, agent }      latido + estado del servidor
//   { action: "ingest", provider, batch_id, kind, workflows, executions,
//     present_workflow_ids?, cursor?, resync_ack?, attempt?, agent_version? }
//
// Respuestas: 200 ok · 400 lote no válido (no reintentar) · 401 token ·
// 413 demasiado grande · 5xx error temporal (el agente reintenta el MISMO
// batch_id: la ingesta es idempotente).
// ============================================================================

import { createClient } from "npm:@supabase/supabase-js@2";
import { buildBatch, LIMITS, parseToken, sha256Hex, ValidationError } from "./providers.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const HEADERS = { "Content-Type": "application/json", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" };

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: HEADERS });
}

/** Mensaje apto para devolver y guardar: sin trazas ni datos internos. */
function safeMessage(error: unknown): string {
  const message = error && typeof error === "object" && "message" in error ? String((error as { message: unknown }).message) : "";
  return message.replace(/\s+/g, " ").slice(0, 300) || "Error interno";
}

async function readBody(req: Request): Promise<Record<string, unknown>> {
  const declared = Number(req.headers.get("content-length") ?? "0");
  if (declared > LIMITS.bodyBytes) throw new RangeError("too_large");
  const buffer = await req.arrayBuffer();
  if (buffer.byteLength > LIMITS.bodyBytes) throw new RangeError("too_large");
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder().decode(buffer));
  } catch {
    throw new ValidationError("El cuerpo no es JSON válido");
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) throw new ValidationError("El cuerpo debe ser un objeto JSON");
  return parsed as Record<string, unknown>;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "Método no permitido" }, 405);
  if (!SUPABASE_URL || !SERVICE_ROLE_KEY) return json({ error: "Función no configurada" }, 503);

  const token = parseToken(req.headers.get("Authorization"));
  if (!token) return json({ error: "Token de conexión ausente o con formato no válido" }, 401);

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });

  const tokenHash = await sha256Hex(token.secret);
  const { data: connection, error: authError } = await admin.rpc("automation_agent_authenticate", {
    p_connection_id: token.connectionId,
    p_token_hash: tokenHash,
  });
  if (authError) {
    console.error("[automation-sync] authenticate:", authError.code, authError.message);
    return json({ error: "No se ha podido comprobar el token. Reintenta.", retryable: true }, 503);
  }
  if (!connection) return json({ error: "Token no válido o conexión desactivada" }, 401);

  let body: Record<string, unknown>;
  try {
    body = await readBody(req);
  } catch (error) {
    if (error instanceof RangeError) return json({ error: `El lote supera ${LIMITS.bodyBytes} bytes: divídelo` }, 413);
    return json({ error: safeMessage(error) }, 400);
  }

  const conn = connection as { id: string; provider_code: string; editor_base_url: string | null };

  if (body.action === "hello") {
    const instance = body.instance && typeof body.instance === "object" ? body.instance as Record<string, unknown> : {};
    const agent = body.agent && typeof body.agent === "object" ? body.agent as Record<string, unknown> : {};
    const info = {
      instance: {
        edition: typeof instance.edition === "string" ? instance.edition.slice(0, 80) : undefined,
        version: typeof instance.version === "string" ? instance.version.slice(0, 80) : undefined,
        editor_base_url: typeof instance.editor_base_url === "string" && /^https?:\/\/[^\s]+$/.test(instance.editor_base_url)
          ? instance.editor_base_url.slice(0, 500).replace(/\/+$/, "") : undefined,
        // Solo pares clave → booleano/texto corto (p. ej. team_projects: false).
        capabilities: instance.capabilities && typeof instance.capabilities === "object" && !Array.isArray(instance.capabilities)
          ? Object.fromEntries(
            Object.entries(instance.capabilities as Record<string, unknown>)
              .slice(0, 20)
              .filter(([, v]) => typeof v === "boolean" || (typeof v === "string" && v.length <= 60))
              .map(([k, v]) => [k.slice(0, 40), v]),
          )
          : undefined,
      },
      agent: {
        version: typeof agent.version === "string" ? agent.version.slice(0, 40) : undefined,
        host: typeof agent.host === "string" ? agent.host.slice(0, 80) : undefined,
        outbox: Number.isInteger(agent.outbox) ? agent.outbox : undefined,
        last_error: typeof agent.last_error === "string" ? agent.last_error.slice(0, 300) : undefined,
      },
    };
    const { data, error } = await admin.rpc("automation_agent_heartbeat", { p_connection_id: conn.id, p_info: info });
    if (error) {
      console.error("[automation-sync] heartbeat:", error.code, error.message);
      return json({ error: "No se ha podido registrar el latido", retryable: true }, 503);
    }
    return json({ status: "ok", connection_id: conn.id, provider: conn.provider_code, server: data });
  }

  if (body.action !== "ingest") return json({ error: "Acción no válida" }, 400);

  let built: ReturnType<typeof buildBatch>;
  try {
    built = buildBatch(body, conn.provider_code, conn.editor_base_url);
  } catch (error) {
    if (error instanceof ValidationError) return json({ error: error.message }, 400);
    throw error;
  }

  const { data, error } = await admin.rpc("automation_ingest", { p_connection_id: conn.id, p_batch: built.batch });
  if (error) {
    const message = safeMessage(error);
    console.error("[automation-sync] ingest:", error.code, message);
    // Se registra el fallo para verlo en el CRM; el agente reintentará el mismo lote.
    await admin.rpc("automation_record_sync_failure", {
      p_connection_id: conn.id,
      p_batch_id: built.batch.batch_id,
      p_kind: built.batch.kind,
      p_message: message,
      p_attempt: built.batch.attempt,
    });
    return json({ error: "No se ha podido registrar el lote", detail: message, retryable: true }, 500);
  }
  return json({ status: "ok", result: data, rejected: built.rejected });
});
