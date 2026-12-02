/*
 * Entrada de prerender (build). No se ejecuta en el navegador ni en el
 * servidor de producción: scripts/prerender.mjs la usa para generar el HTML
 * estático de cada ruta pública.
 */
import { renderToString } from "react-dom/server";
import { Router } from "wouter";
import App from "./App";

export { ROUTES, NOT_FOUND_META, headTags, metaFor } from "./site/seo";
export { SITE } from "./site/content";

export function render(path: string) {
  return renderToString(
    <Router ssrPath={path} ssrSearch="">
      <App />
    </Router>
  );
}
