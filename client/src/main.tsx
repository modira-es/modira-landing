import { createRoot, hydrateRoot } from "react-dom/client";
import App from "./App";
import "./index.css";

/*
 * Las rutas públicas llegan prerenderizadas (HTML estático + datos legales
 * en #modira-legal-data). Si el contenedor ya tiene HTML, se hidrata; si no
 * (rutas solo cliente como /auth), se renderiza desde cero.
 */
const legalData = document.getElementById("modira-legal-data");
if (legalData?.textContent) {
  try {
    globalThis.__MODIRA_LEGAL__ = JSON.parse(legalData.textContent);
  } catch {
    /* datos legales opcionales: el cliente los vuelve a pedir */
  }
}

const container = document.getElementById("root")!;
if (container.hasChildNodes()) {
  hydrateRoot(container, <App />);
} else {
  createRoot(container).render(<App />);
}
