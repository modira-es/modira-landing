// @ts-check
import { defineConfig } from "astro/config";
import sitemap from "@astrojs/sitemap";

const SITE = "https://www.modira.es";

// Rutas que no deben aparecer en el sitemap (no indexables).
const NOINDEX = ["/diagnostico/gracias", "/404"];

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
      filter: (page) => !NOINDEX.some((p) => page.replace(/\/$/, "").endsWith(p)),
      changefreq: "monthly",
      i18n: undefined,
    }),
  ],
  server: { port: 3000, host: true },
  vite: {
    // Sin scripts en línea: la CSP solo permite el script de arranque (por hash).
    build: { cssCodeSplit: true, assetsInlineLimit: 0 },
  },
});
