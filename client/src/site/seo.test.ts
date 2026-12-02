import { describe, expect, it } from "vitest";
import { CARE_PLANS, MAIN_NAV } from "./content";
import { headTags, jsonLdFor, metaFor, ROUTES } from "./seo";

describe("SEO de la web pública", () => {
  const indexable = ROUTES.filter((r) => r.indexable);

  it("cada página indexable tiene title y description únicos", () => {
    const titles = indexable.map((r) => r.title);
    const descs = indexable.map((r) => r.description);
    expect(new Set(titles).size).toBe(titles.length);
    expect(new Set(descs).size).toBe(descs.length);
  });

  it("títulos ≤ 60 caracteres y descripciones entre 50 y 160", () => {
    for (const r of indexable) {
      expect(r.title.length, r.path).toBeLessThanOrEqual(60);
      expect(r.description.length, r.path).toBeLessThanOrEqual(160);
      expect(r.description.length, r.path).toBeGreaterThanOrEqual(50);
    }
  });

  it("canonical absoluto en www.modira.es y noindex sin canonical", () => {
    const home = headTags(metaFor("/"));
    expect(home).toContain('<link rel="canonical" href="https://www.modira.es/" />');
    const thanks = headTags(metaFor("/auditoria-gratuita/gracias"));
    expect(thanks).toContain("noindex");
    expect(thanks).not.toContain('rel="canonical"');
  });

  it("rutas desconocidas resuelven a la meta 404 (noindex)", () => {
    expect(metaFor("/no-existe").indexable).toBe(false);
    expect(metaFor("/servicios/").path).toBe("/servicios");
  });

  it("cada servicio tiene ruta con metadatos y breadcrumb", () => {
    for (const s of MAIN_NAV) {
      const m = metaFor(s.href);
      expect(m.path).toBe(s.href);
      expect(m.indexable).toBe(true);
      expect(m.breadcrumb?.at(-1)?.path).toBe(s.href);
    }
  });

  it("JSON-LD de Modira Care publica los precios con IVA incluido", () => {
    const ld = JSON.stringify(jsonLdFor(metaFor("/mantenimiento")));
    for (const p of CARE_PLANS) expect(ld).toContain(`"price":${p.price}`);
    expect(ld).toContain('"valueAddedTaxIncluded":true');
  });

  it("el JSON-LD incrustado no puede cerrar la etiqueta <script>", () => {
    for (const r of ROUTES) {
      const tags = headTags(r);
      const json = tags.split('id="ld-json">')[1].split("</script>")[0];
      expect(() => JSON.parse(json)).not.toThrow();
    }
  });
});
