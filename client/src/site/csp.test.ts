import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";

/*
 * La CSP de producción (vercel.json) no permite scripts en línea salvo por
 * hash. Si cambia el script del <head> de client/index.html, su hash tiene que
 * cambiar también en vercel.json; si no, las apariciones dejan de funcionar en
 * producción sin ningún error visible en local.
 */
describe("CSP de la web pública", () => {
  it("cada script en línea de index.html está autorizado por hash en vercel.json", () => {
    const root = resolve(__dirname, "../../..");
    const html = readFileSync(resolve(root, "client/index.html"), "utf8");
    const vercel = readFileSync(resolve(root, "vercel.json"), "utf8");
    const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]);
    expect(scripts.length).toBeGreaterThan(0);
    for (const s of scripts) {
      const hash = createHash("sha256").update(s, "utf8").digest("base64");
      expect(vercel, `falta 'sha256-${hash}' en script-src`).toContain(`'sha256-${hash}'`);
    }
  });
});
