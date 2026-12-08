// deno test --allow-env --allow-run --allow-read supabase/functions/_shared/stripe_env.test.ts
import { assert, assertEquals, assertRejects, assertStringIncludes, assertThrows } from "jsr:@std/assert@1";
import {
  assertCustomerInThisEnv,
  assertStripeEnvConfig,
  customerEnvMismatch,
  StripeEnvMismatchError,
} from "./stripe_env.ts";

// Claves de forma válida pero inventadas: nunca se llama a Stripe.
const LIVE = "sk_live_" + "x".repeat(24);
const RESTRICTED_LIVE = "rk_live_" + "x".repeat(24);
const TEST = "sk_test_" + "x".repeat(24);

// --- Riesgo 1: clave live + MODIRA_STRIPE_ENV ---------------------------------------

Deno.test("clave live con MODIRA_STRIPE_ENV: error", () => {
  assertThrows(() => assertStripeEnvConfig(LIVE, "local-e2e"), Error, "clave live");
  assertThrows(() => assertStripeEnvConfig(RESTRICTED_LIVE, "local-e2e"), Error, "clave live");
  assertThrows(() => assertStripeEnvConfig(`  ${LIVE}  `, "x"), Error, "clave live");
});

Deno.test("combinaciones permitidas: live sin entorno, test con o sin entorno, sin clave", () => {
  assertStripeEnvConfig(LIVE, "");
  assertStripeEnvConfig(TEST, "local-e2e");
  assertStripeEnvConfig(TEST, "");
  assertStripeEnvConfig(undefined, "local-e2e");
});

async function loadModuleWith(env: Record<string, string>) {
  const url = new URL("./stripe_env.ts", import.meta.url).href;
  const cmd = new Deno.Command(Deno.execPath(), {
    args: ["eval", `await import(${JSON.stringify(url)}); console.log("CARGADO");`],
    env: { ...env, DENO_NO_UPDATE_CHECK: "1" },
    clearEnv: false,
    stdout: "piped",
    stderr: "piped",
  });
  const out = await cmd.output();
  const dec = new TextDecoder();
  return { code: out.code, stdout: dec.decode(out.stdout), stderr: dec.decode(out.stderr) };
}

Deno.test("la función no arranca: importar el módulo con clave live y MODIRA_STRIPE_ENV falla", async () => {
  const r = await loadModuleWith({ STRIPE_SECRET_KEY: LIVE, MODIRA_STRIPE_ENV: "local-e2e" });
  assert(r.code !== 0, "el proceso debía terminar con error");
  assert(!r.stdout.includes("CARGADO"));
  assertStringIncludes(r.stderr, "no está permitido con una clave live");
});

Deno.test("el módulo carga con clave live y sin MODIRA_STRIPE_ENV (producción en live)", async () => {
  const r = await loadModuleWith({ STRIPE_SECRET_KEY: LIVE, MODIRA_STRIPE_ENV: "" });
  assertEquals(r.code, 0, r.stderr);
  assertStringIncludes(r.stdout, "CARGADO");
});

// --- Riesgo 2: en un entorno de prueba, solo clientes con su etiqueta -------------------

const tagged = { id: "cus_e2e", metadata: { modira_env: "local-e2e" } };
const untagged = { id: "cus_prod", metadata: { modira_company_id: "c1" } };
const otherEnv = { id: "cus_otro", metadata: { modira_env: "staging" } };

Deno.test("producción (sin entorno) acepta cualquier cliente, como antes", () => {
  assertEquals(customerEnvMismatch(untagged, ""), null);
  assertEquals(customerEnvMismatch(tagged, ""), null);
});

Deno.test("entorno local-e2e: solo el cliente con la misma etiqueta", () => {
  assertEquals(customerEnvMismatch(tagged, "local-e2e"), null);
  assertStringIncludes(customerEnvMismatch(untagged, "local-e2e") ?? "", "no lleva la etiqueta");
  assertStringIncludes(customerEnvMismatch(otherEnv, "local-e2e") ?? "", 'tiene "staging"');
  assertStringIncludes(customerEnvMismatch({ id: "cus_x", deleted: true }, "local-e2e") ?? "", "eliminado");
  assertStringIncludes(customerEnvMismatch({ id: "cus_y", metadata: null }, "local-e2e") ?? "", "no lleva la etiqueta");
});

function fakeStripe(customers: Record<string, unknown>) {
  const calls: string[] = [];
  return {
    calls,
    stripe: {
      customers: {
        retrieve: (id: string) => {
          calls.push(id);
          return Promise.resolve(customers[id]);
        },
      },
    } as never,
  };
}

Deno.test("assertCustomerInThisEnv rechaza por id un cliente sin etiqueta", async () => {
  const f = fakeStripe({ cus_prod: untagged });
  await assertRejects(() => assertCustomerInThisEnv(f.stripe, "cus_prod", "local-e2e"), StripeEnvMismatchError);
  assertEquals(f.calls, ["cus_prod"]);
});

Deno.test("assertCustomerInThisEnv acepta un cliente etiquetado (por id u objeto)", async () => {
  const f = fakeStripe({ cus_e2e: tagged });
  await assertCustomerInThisEnv(f.stripe, "cus_e2e", "local-e2e");
  await assertCustomerInThisEnv(f.stripe, tagged as never, "local-e2e");
  assertEquals(f.calls, ["cus_e2e"]);
});

Deno.test("en producción assertCustomerInThisEnv no llama a Stripe", async () => {
  const f = fakeStripe({});
  await assertCustomerInThisEnv(f.stripe, "cus_prod", "");
  assertEquals(f.calls, []);
});
