// ============================================================================
// Adaptadores de proveedor → modelo normalizado de automation_ingest (mig. 215)
//
// Cada proveedor traduce SU formato a NormalizedWorkflow / NormalizedExecution.
// La base de datos solo conoce el modelo normalizado, así que añadir otro
// proveedor (Make, Zapier…) es escribir otro adaptador, sin tocar tablas.
// Solo n8n está implementado.
// ============================================================================

export class ValidationError extends Error {}

export type NormalizedWorkflow = {
  external_id: string;
  name: string;
  active: boolean | null;
  archived: boolean;
  created_at: string | null;
  updated_at: string | null;
  project_id: string | null;
  project_name: string | null;
  folder_id: string | null;
  folder_path: string | null;
  tags: string[];
  trigger_types: string[];
  integrations: string[];
  node_count: number | null;
  error_workflow_configured: boolean | null;
  frequency: string | null;
  url: string | null;
};

export type NormalizedExecution = {
  external_id: string;
  workflow_external_id: string;
  status: string;
  mode: string | null;
  started_at: string | null;
  stopped_at: string | null;
  finished: boolean | null;
  retry_of: string | null;
  retry_success_id: string | null;
  wait_till: string | null;
  error: { message: string | null; node: string | null; type: string | null } | null;
};

export type Adapter = {
  workflows(raw: unknown[], ctx: { editorBaseUrl: string | null }): { items: NormalizedWorkflow[]; rejected: number };
  executions(raw: unknown[]): { items: NormalizedExecution[]; rejected: number };
};

// ---------------------------------------------------------------- utilidades
const ID_RE = /^[A-Za-z0-9_\-:.]{1,200}$/;
const STATUSES = new Set(["success", "error", "crashed", "canceled", "cancelled", "running", "new", "waiting", "unknown", "failed"]);

function obj(value: unknown): Record<string, unknown> | null {
  return value && typeof value === "object" && !Array.isArray(value) ? (value as Record<string, unknown>) : null;
}

function str(value: unknown, max: number): string | null {
  if (typeof value === "number" && Number.isFinite(value)) value = String(value);
  if (typeof value !== "string") return null;
  // Sin caracteres de control (salvo saltos de línea y tabuladores).
  const clean = value.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, "").trim();
  return clean ? clean.slice(0, max) : null;
}

function id(value: unknown): string | null {
  const s = str(value, 200);
  return s && ID_RE.test(s) ? s : null;
}

function iso(value: unknown): string | null {
  const s = str(value, 40);
  if (!s) return null;
  const t = Date.parse(s);
  if (!Number.isFinite(t)) return null;
  // Rango razonable: 2015 – 2 días en el futuro.
  if (t < Date.UTC(2015, 0, 1) || t > Date.now() + 2 * 86_400_000) return null;
  return new Date(t).toISOString();
}

function bool(value: unknown): boolean | null {
  return typeof value === "boolean" ? value : null;
}

// --------------------------------------------------------------------- n8n
// Nodos de lógica interna de n8n que no son una integración con un servicio.
const N8N_CORE = new Set([
  "set", "if", "switch", "merge", "code", "function", "functionItem", "noOp", "wait", "splitInBatches",
  "itemLists", "filter", "sort", "limit", "removeDuplicates", "aggregate", "summarize", "splitOut",
  "stickyNote", "executeWorkflow", "executeWorkflowTrigger", "respondToWebhook", "dateTime", "crypto",
  "html", "xml", "markdown", "compareDatasets", "renameKeys", "start", "manualTrigger", "scheduleTrigger",
  "cron", "interval", "webhook", "errorTrigger", "formTrigger", "form", "stopAndError", "executionData",
  "debugHelper", "n8nTrainingCustomerDatastore", "simulate", "editImage", "readWriteFile", "convertToFile",
  "extractFromFile", "chatTrigger", "workflowTrigger", "localFileTrigger", "n8nTrigger",
]);

function n8nNodeShortType(type: string): string {
  return type.split(".").pop() ?? type;
}

function n8nTriggerKind(shortType: string): string | null {
  const t = shortType.toLowerCase();
  if (t === "scheduletrigger" || t === "cron" || t === "interval") return "schedule";
  if (t === "webhook" || t === "formtrigger" || t === "chattrigger") return "webhook";
  if (t === "manualtrigger" || t === "start") return "manual";
  if (t === "errortrigger") return "error";
  if (t === "executeworkflowtrigger" || t === "workflowtrigger") return "subworkflow";
  if (t.endsWith("trigger")) return "event";
  return null;
}

const FREQUENCY_LABEL: Record<string, string> = {
  schedule: "Programada",
  webhook: "Webhook",
  event: "Por evento",
  manual: "Manual",
  error: "Gestor de errores",
  subworkflow: "Subflujo",
};

function n8nIntegration(fullType: string): string | null {
  const short = n8nNodeShortType(fullType);
  if (N8N_CORE.has(short)) return null;
  if (short === "httpRequest") return "HTTP";
  // googleSheetsTrigger → googleSheets ; @n8n/n8n-nodes-langchain.lmChatOpenAi → lmChatOpenAi
  const base = short.replace(/Trigger$/, "").replace(/Tool$/, "");
  return base ? base.slice(0, 80) : null;
}

export const n8nAdapter: Adapter = {
  workflows(raw, ctx) {
    const items: NormalizedWorkflow[] = [];
    let rejected = 0;
    for (const entry of raw) {
      const w = obj(entry);
      const externalId = w ? id(w.id) : null;
      const name = w ? str(w.name, 200) : null;
      if (!w || !externalId || !name) {
        rejected++;
        continue;
      }
      const nodes = Array.isArray(w.nodes) ? w.nodes.slice(0, 1000).map(obj).filter(Boolean) as Record<string, unknown>[] : [];
      const enabledTypes = nodes.filter((n) => n.disabled !== true).map((n) => str(n.type, 200)).filter(Boolean) as string[];
      const triggers = Array.from(new Set(enabledTypes.map((t) => n8nTriggerKind(n8nNodeShortType(t))).filter(Boolean) as string[]));
      const integrations = Array.from(new Set(enabledTypes.map(n8nIntegration).filter(Boolean) as string[])).sort();
      const tags = (Array.isArray(w.tags) ? w.tags : [])
        .map((t) => (typeof t === "string" ? str(t, 60) : str(obj(t)?.name, 60)))
        .filter(Boolean)
        .slice(0, 50) as string[];
      const project = obj(w.project);
      const folder = obj(w.folder);
      const settings = obj(w.settings);
      const errorWorkflow = settings ? str(settings.errorWorkflow, 200) : null;
      const base = ctx.editorBaseUrl ? ctx.editorBaseUrl.replace(/\/+$/, "") : null;
      items.push({
        external_id: externalId,
        name,
        active: bool(w.active),
        archived: w.isArchived === true,
        created_at: iso(w.createdAt),
        updated_at: iso(w.updatedAt),
        project_id: project ? id(project.id) : null,
        project_name: project ? str(project.name, 200) : null,
        folder_id: folder ? id(folder.id) : null,
        folder_path: folder ? str(folder.path, 500) : null,
        tags,
        trigger_types: triggers,
        integrations: integrations.slice(0, 100),
        node_count: nodes.length || (typeof w.nodeCount === "number" ? Math.max(0, Math.min(10_000, Math.trunc(w.nodeCount))) : null),
        // Un workflow que es él mismo un Error Trigger no necesita otro gestor.
        error_workflow_configured: settings ? Boolean(errorWorkflow) || triggers.includes("error") : null,
        frequency: triggers.length ? triggers.map((t) => FREQUENCY_LABEL[t] ?? t).join(" · ").slice(0, 50) : null,
        url: base ? `${base}/workflow/${encodeURIComponent(externalId)}` : null,
      });
    }
    return { items, rejected };
  },

  executions(raw) {
    const items: NormalizedExecution[] = [];
    let rejected = 0;
    for (const entry of raw) {
      const e = obj(entry);
      const externalId = e ? id(e.id) : null;
      const workflowId = e ? id(e.workflowId) : null;
      if (!e || !externalId || !workflowId) {
        rejected++;
        continue;
      }
      let status = (str(e.status, 40) ?? "unknown").toLowerCase();
      if (!STATUSES.has(status)) status = "unknown";
      const err = obj(e.error);
      items.push({
        external_id: externalId,
        workflow_external_id: workflowId,
        status,
        mode: str(e.mode, 40),
        started_at: iso(e.startedAt),
        stopped_at: iso(e.stoppedAt),
        finished: bool(e.finished),
        retry_of: id(e.retryOf),
        retry_success_id: id(e.retrySuccessId),
        wait_till: iso(e.waitTill),
        error: err
          ? { message: str(err.message, 4000), node: str(err.node, 300), type: str(err.type, 200) }
          : null,
      });
    }
    return { items, rejected };
  },
};

export const ADAPTERS: Record<string, Adapter> = { n8n: n8nAdapter };

// ----------------------------------------------------------- lote completo
export const LIMITS = { workflows: 500, executions: 2000, presentIds: 20_000, bodyBytes: 6 * 1024 * 1024 };
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function buildBatch(
  body: Record<string, unknown>,
  provider: string,
  editorBaseUrl: string | null,
): { batch: Record<string, unknown>; rejected: { workflows: number; executions: number } } {
  const adapter = ADAPTERS[provider];
  if (!adapter) throw new ValidationError(`Proveedor sin adaptador: ${provider}`);
  if (body.provider !== provider) throw new ValidationError("El proveedor del lote no coincide con el de la conexión");
  const batchId = str(body.batch_id, 40);
  if (!batchId || !UUID_RE.test(batchId)) throw new ValidationError("batch_id debe ser un UUID");
  const kind = body.kind === "full" ? "full" : body.kind === "incremental" ? "incremental" : null;
  if (!kind) throw new ValidationError("kind debe ser incremental o full");
  const trigger = ["agent", "manual_resync", "retry", "initial"].includes(String(body.trigger)) ? String(body.trigger) : "agent";
  const attempt = Number.isInteger(body.attempt) ? Math.max(1, Math.min(1000, body.attempt as number)) : 1;

  const rawWorkflows = body.workflows ?? [];
  const rawExecutions = body.executions ?? [];
  if (!Array.isArray(rawWorkflows) || !Array.isArray(rawExecutions)) throw new ValidationError("workflows y executions deben ser listas");
  if (rawWorkflows.length > LIMITS.workflows) throw new ValidationError(`Máximo ${LIMITS.workflows} workflows por lote`);
  if (rawExecutions.length > LIMITS.executions) throw new ValidationError(`Máximo ${LIMITS.executions} ejecuciones por lote`);

  let present: string[] | undefined;
  if (kind === "full") {
    if (!Array.isArray(body.present_workflow_ids)) throw new ValidationError("Una sincronización completa debe incluir present_workflow_ids");
    if (body.present_workflow_ids.length > LIMITS.presentIds) throw new ValidationError("Demasiados identificadores");
    present = body.present_workflow_ids.map(id).filter(Boolean) as string[];
    if (present.length !== body.present_workflow_ids.length) throw new ValidationError("present_workflow_ids contiene identificadores no válidos");
  }

  const cursorObj = obj(body.cursor);
  const cursor = cursorObj
    ? Object.fromEntries(Object.entries(cursorObj).slice(0, 20).map(([k, v]) => [k.slice(0, 60), str(v, 200)]).filter(([, v]) => v !== null))
    : undefined;

  const wf = adapter.workflows(rawWorkflows, { editorBaseUrl });
  const ex = adapter.executions(rawExecutions);
  const agentVersion = str(body.agent_version, 40);
  // Se conserva literal (con microsegundos): el servidor lo compara con su
  // propio resync_requested_at y una versión redondeada a ms nunca lo alcanzaría.
  const rawAck = str(body.resync_ack, 40);
  const resyncAck = rawAck && /^\d{4}-\d{2}-\d{2}[T ][\d:.]+(Z|[+-]\d{2}(:?\d{2})?)$/.test(rawAck) && iso(rawAck) ? rawAck : null;

  return {
    batch: {
      batch_id: batchId,
      kind,
      trigger,
      attempt,
      agent_version: agentVersion,
      cursor,
      resync_ack: resyncAck,
      workflows: wf.items,
      executions: ex.items,
      ...(present ? { present_workflow_ids: present } : {}),
    },
    rejected: { workflows: wf.rejected, executions: ex.rejected },
  };
}

export function parseToken(header: string | null): { connectionId: string; secret: string } | null {
  const raw = String(header ?? "").replace(/^Bearer\s+/i, "").trim();
  const match = /^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.([0-9a-f]{64})$/i.exec(raw);
  return match ? { connectionId: match[1].toLowerCase(), secret: match[2].toLowerCase() } : null;
}

export async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, "0")).join("");
}
