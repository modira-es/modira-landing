/**
 * Los textos fuente de supabase/legal/*.md son los publicados por la migración
 * 227. Comprueba que el parser los convierte en una estructura limpia: título
 * omitido, secciones numeradas, tablas cuadradas y ninguna línea perdida.
 */
import fs from "node:fs";
import path from "node:path";
import { describe, expect, test } from "vitest";
import { parseLegal } from "../src/lib/legalDocs";
import { LEGAL_DOCS } from "../src/data/site";

const DIR = path.resolve(__dirname, "../supabase/legal");

describe("documentos legales v2", () => {
  for (const entry of LEGAL_DOCS) {
    test(`${entry.type} se analiza sin perder estructura`, () => {
      const file = path.join(DIR, `${entry.type}.md`);
      expect(fs.existsSync(file)).toBe(true);
      const text = fs.readFileSync(file, "utf8");
      const title = text.split("\n")[0].replace(/^#\s+/, "").trim();
      const blocks = parseLegal(text, title);

      const h2 = blocks.filter((b) => b.t === "h2");
      expect(h2.length).toBeGreaterThanOrEqual(5);
      expect(h2.every((b) => b.t === "h2" && /^\d+\.\s/.test(b.text))).toBe(true);
      // El título no se repite como sección.
      expect(blocks.some((b) => (b.t === "h2" || b.t === "p") && b.text === title)).toBe(false);

      for (const b of blocks) {
        if (b.t === "table") {
          const cols = b.head.length || b.rows[0].length;
          expect(b.rows.every((r) => r.length === cols)).toBe(true);
          expect(b.rows.flat().every((c) => c.length > 0)).toBe(true);
        }
        if (b.t === "ul") expect(b.items.every((it) => it.length > 0)).toBe(true);
        if (b.t === "p") expect(b.text.startsWith("|") || b.text.startsWith("- ") || b.text.startsWith("#")).toBe(false);
      }

      // Termina con la sección de versión.
      expect(h2.at(-1)?.t === "h2" && /Versión/.test(h2.at(-1)!.text)).toBe(true);
    });
  }

  test("los textos antiguos sin marcas siguen usando las heurísticas", () => {
    const blocks = parseLegal("TÍTULO\n1. Objeto\nTexto del objeto.\nIncluye:\nuno;\ndos.", "Título");
    expect(blocks[0]).toMatchObject({ t: "h2", text: "1. Objeto" });
    expect(blocks.some((b) => b.t === "ul")).toBe(true);
  });
});
