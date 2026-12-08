import { assert, assertEquals, assertThrows } from "jsr:@std/assert@1";
import { buildBatch, n8nAdapter, parseToken, sha256Hex, ValidationError } from "./providers.ts";

const BID = "6f1c2b8e-1d2a-4c3b-9e4f-0a1b2c3d4e5f";

Deno.test("parseToken acepta <uuid>.<64hex> y rechaza el resto", () => {
  const t = parseToken(`Bearer 11111111-2222-4333-8444-555555555555.${"a".repeat(64)}`);
  assertEquals(t?.connectionId, "11111111-2222-4333-8444-555555555555");
  assertEquals(parseToken("Bearer x.y"), null);
  assertEquals(parseToken(null), null);
  assertEquals(parseToken(`Bearer 11111111-2222-4333-8444-555555555555.${"a".repeat(63)}`), null);
});

Deno.test("sha256Hex", async () => {
  assertEquals(await sha256Hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
});

Deno.test("adaptador n8n: workflow normalizado sin datos de nodos", () => {
  const { items, rejected } = n8nAdapter.workflows([
    {
      id: "AbC123", name: "  Informe\u0000 semanal ", active: true, isArchived: false,
      createdAt: "2026-11-01T10:00:00.000Z", updatedAt: "2026-12-01T10:00:00.000Z",
      tags: [{ id: "1", name: "modira-interna" }], settings: { errorWorkflow: "Zz9" },
      nodes: [
        { type: "n8n-nodes-base.scheduleTrigger", parameters: { secret: "no debe salir" } },
        { type: "n8n-nodes-base.httpRequest", credentials: { httpBasicAuth: { id: "9" } } },
        { type: "n8n-nodes-base.googleSheets" },
        { type: "n8n-nodes-base.slack", disabled: true },
        { type: "n8n-nodes-base.set" },
      ],
    },
    { id: "bad id with spaces", name: "x" },
    { name: "sin id" },
  ], { editorBaseUrl: "http://localhost:5678/" });
  assertEquals(rejected, 2);
  const w = items[0];
  assertEquals(w.name, "Informe semanal");
  assertEquals(w.tags, ["modira-interna"]);
  assertEquals(w.trigger_types, ["schedule"]);
  assertEquals(w.integrations, ["HTTP", "googleSheets"]);
  assertEquals(w.node_count, 5);
  assertEquals(w.error_workflow_configured, true);
  assertEquals(w.url, "http://localhost:5678/workflow/AbC123");
  assert(!JSON.stringify(w).includes("no debe salir"));
});

Deno.test("adaptador n8n: ejecuciones, estados desconocidos y fechas absurdas", () => {
  const { items, rejected } = n8nAdapter.executions([
    { id: 7, workflowId: "AbC123", status: "error", mode: "trigger", startedAt: "2026-12-01T10:00:00Z", stoppedAt: "3020-01-01T00:00:00Z",
      error: { message: "boom", node: "HTTP Request" } },
    { id: 8, workflowId: "AbC123", status: "rarísimo" },
    { id: 9 },
  ]);
  assertEquals(rejected, 1);
  assertEquals(items[0].external_id, "7");
  assertEquals(items[0].stopped_at, null);
  assertEquals(items[0].error?.node, "HTTP Request");
  assertEquals(items[1].status, "unknown");
});

Deno.test("buildBatch valida el lote", () => {
  const ok = buildBatch({ provider: "n8n", batch_id: BID, kind: "incremental", workflows: [], executions: [] }, "n8n", null);
  assertEquals(ok.batch.kind, "incremental");
  assertThrows(() => buildBatch({ provider: "make", batch_id: BID, kind: "incremental" }, "n8n", null), ValidationError);
  assertThrows(() => buildBatch({ provider: "n8n", batch_id: "x", kind: "incremental" }, "n8n", null), ValidationError);
  assertThrows(() => buildBatch({ provider: "n8n", batch_id: BID, kind: "full" }, "n8n", null), ValidationError);
  assertThrows(() => buildBatch({ provider: "n8n", batch_id: BID, kind: "full", present_workflow_ids: ["ok", "no válido"] }, "n8n", null), ValidationError);
  assertThrows(() => buildBatch({ provider: "n8n", batch_id: BID, kind: "incremental", executions: new Array(2001).fill({}) }, "n8n", null), ValidationError);
});

Deno.test("resync_ack conserva los microsegundos", () => {
  const ack = "2026-12-03T12:23:52.646123+00:00";
  const b = buildBatch({ provider: "n8n", batch_id: BID, kind: "full", present_workflow_ids: [], resync_ack: ack }, "n8n", null);
  assertEquals(b.batch.resync_ack, ack);
  const bad = buildBatch({ provider: "n8n", batch_id: BID, kind: "full", present_workflow_ids: [], resync_ack: "'; drop" }, "n8n", null);
  assertEquals(bad.batch.resync_ack, null);
});
