import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { BOOT_SCRIPT } from "../src/lib/boot";
import { renderText } from "../src/lib/modiraAi";
import { parseLegal } from "../src/lib/legalDocs";
import { CARE_PLANS, EMPLOYEE_RANGES, SERVICES } from "../src/data/site";

describe("CSP", () => {
  it("vercel.json incluye el hash del script de arranque", () => {
    const hash = createHash("sha256").update(BOOT_SCRIPT, "utf8").digest("base64");
    const vercel = readFileSync(new URL("../vercel.json", import.meta.url), "utf8");
    // Si falla: ejecuta `npm run gen:vercel`.
    expect(vercel).toContain(`'sha256-${hash}'`);
  });
  it("la CSP no permite scripts en línea arbitrarios", () => {
    const vercel = readFileSync(new URL("../vercel.json", import.meta.url), "utf8");
    const scriptSrc = vercel.match(/script-src[^;"]*/)?.[0] ?? "";
    expect(scriptSrc).not.toBe("");
    expect(scriptSrc).not.toContain("'unsafe-inline'");
    expect(scriptSrc).not.toContain("'unsafe-eval'");
  });
  it("el arranque fija el consentimiento denegado por defecto", () => {
    expect(BOOT_SCRIPT).toContain("analytics_storage:'denied'");
    expect(BOOT_SCRIPT).toContain("ad_storage:'denied'");
    expect(BOOT_SCRIPT).not.toContain("googletagmanager");
  });
});

describe("Modira AI · renderText", () => {
  it("escapa HTML", () => {
    const out = renderText('<img src=x onerror="alert(1)"> <script>alert(1)</script>');
    expect(out).not.toContain("<img");
    expect(out).not.toContain("<script");
    expect(out).toContain("&lt;img");
  });
  it("no crea enlaces javascript:", () => {
    const out = renderText("[clic](javascript:alert(1))");
    expect(out).not.toMatch(/href="javascript:/i);
  });
  it("crea enlaces https y relativos seguros", () => {
    const out = renderText("Ver [precios](/precios) o [web](https://www.modira.es)");
    expect(out).toContain('href="/precios"');
    expect(out).toContain('href="https://www.modira.es"');
  });
  it("aplica negrita y listas", () => {
    const out = renderText("**Hola**\n- uno\n- dos");
    expect(out).toContain("<strong>Hola</strong>");
    expect(out).toMatch(/<ul>.*<li>uno<\/li>.*<\/ul>/s);
  });
});

describe("Documentos legales", () => {
  it("no altera el texto: cada línea aparece íntegra", () => {
    const src = "POLÍTICA DE PRUEBA\nÚltima actualización: 1/1/2026\n1. Objeto\nTexto del objeto.\nIncluye:\nuno;\ndos;\ntres.\n1.1. Detalle\nMás texto.";
    const blocks = parseLegal(src, "Política de prueba");
    const flat = blocks.flatMap((b) => ("items" in b ? b.items : "text" in b ? [b.text] : []));
    for (const l of src.split("\n").slice(1)) expect(flat).toContain(l);
    expect(blocks.find((b) => b.t === "h2")).toMatchObject({ text: "1. Objeto" });
    expect(blocks.find((b) => b.t === "h3")).toMatchObject({ text: "1.1. Detalle" });
    expect(blocks.find((b) => b.t === "ul")).toMatchObject({ items: ["uno;", "dos;", "tres."] });
  });
});

describe("Contenido", () => {
  it("precios oficiales de Modira Care (Mantenimientos.txt)", () => {
    expect(CARE_PLANS.map((p) => [p.id, p.price, p.hours])).toEqual([
      ["essential", 149, 3],
      ["growth", 299, 6],
      ["business", 499, 12],
    ]);
  });
  it("títulos y descripciones con longitud SEO razonable", () => {
    for (const s of SERVICES) {
      expect(s.title.length, s.slug).toBeLessThanOrEqual(65);
      expect(s.description.length, s.slug).toBeLessThanOrEqual(160);
    }
  });
  it("rangos de empleados compatibles con el RPC (texto ≤ 50)", () => {
    for (const r of EMPLOYEE_RANGES) expect(r.length).toBeLessThanOrEqual(50);
  });
});
