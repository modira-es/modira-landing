// @ts-check
import { defineConfig } from "astro/config";
import sitemap from "@astrojs/sitemap";

const SITE = "https://www.modira.es";

import { PAGE_UPDATED } from "./src/data/updated.ts";

// Rutas que no deben aparecer en el sitemap: no indexables o redirecciones.
const NOINDEX = ["/diagnostico/gracias", "/404", "/sobre-modira"];
const pathOf = (url) => new URL(url).pathname.replace(/\/$/, "") || "/";

export default defineConfig({
  site: SITE,
  // Vercel sirve URLs limpias sin barra final (cleanUrls + trailingSlash:false).
  trailingSlash: "never",
  build: { format: "file" },
  output: "static",
  compressHTML: true,
  prefetch: { prefetchAll: false, defaultStrategy: "hover" },
  integrations: [
    sitemap({
      filter: (page) => !NOINDEX.includes(pathOf(page)),
      // Sin changefreq ni priority (Google los ignora). lastmod solo si se conoce
      // la fecha real del último cambio de contenido (src/data/updated.ts).
      serialize: (item) => {
        const iso = PAGE_UPDATED[pathOf(item.url)];
        return { url: item.url, ...(iso ? { lastmod: iso } : {}) };
      },
    }),
  ],
  server: { port: 3000, host: true },
  vite: {
    // Sin scripts en línea: la CSP solo permite el script de arranque (por hash).
    build: { cssCodeSplit: true, assetsInlineLimit: 0 },
  },
});
