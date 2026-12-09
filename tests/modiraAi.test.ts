// Mensajes del chat de Modira AI ante errores del backend (verificación final 2026-12):
// el visitante nunca ve un error técnico y, si la IA no está disponible, recibe una salida humana.
import { describe, expect, it, vi } from "vitest";

const invoke = vi.fn();
vi.mock("../src/lib/api", async () => {
  const real = await vi.importActual<typeof import("../src/lib/api")>("../src/lib/api");
  return { ...real, invoke: (...args: unknown[]) => invoke(...args) };
});
async function askWith(status: number, body: unknown, message = "x") {
  const { ApiError } = await import("../src/lib/api");
  const { ask } = await import("../src/lib/modiraAi");
  invoke.mockImplementation(async () => { throw new ApiError(message, status, body); });
  return ask(history);
}

const history = [{ role: "user" as const, content: "Hola" }];

describe("ask(): errores de Modira AI", () => {
  it("cuota económica global agotada: no se presenta como límite del visitante", async () => {
    const r = await askWith(429, { error: "Se ha alcanzado la cuota económica de Modira AI.", retryAfterSeconds: 3600 }, "x");
    expect(r.ok).toBe(false);
    if (!r.ok) {
      expect(r.message).toMatch(/no está disponible ahora mismo/);
      expect(r.message).not.toMatch(/Has alcanzado/);
      expect(r.message).toMatch(/info@modira\.es/);
    }
  });

  it("límite del visitante: indica cuándo puede seguir", async () => {
    const r = await askWith(429, { error: "Demasiados mensajes", retryAfterSeconds: 600 }, "x");
    if (!r.ok) expect(r.message).toMatch(/Has alcanzado el límite temporal de mensajes\. Podrás seguir en unos 10 minutos/);
  });

  it("fallo del proveedor (p. ej. OpenAI sin saldo → 500): mensaje digno, sin detalle técnico", async () => {
    const r = await askWith(500, { error: "Error al procesar la solicitud con Modira AI." }, "x");
    if (!r.ok) {
      expect(r.status).toBe(500);
      expect(r.message).toMatch(/no está disponible ahora mismo/);
      expect(r.message).toMatch(/diagnóstico gratuito/);
    }
  });

  it("origen no permitido o configuración (403/503)", async () => {
    for (const status of [403, 503]) {
      const r = await askWith(status, {});
      if (!r.ok) expect(r.message).toMatch(/no está disponible ahora mismo/);
    }
  });

  it("sin red: invita a reintentar o escribir", async () => {
    const r = await askWith(0, null, "network");
    if (!r.ok) expect(r.message).toMatch(/No hemos podido conectar/);
  });
});
