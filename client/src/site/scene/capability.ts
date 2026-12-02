/*
 * ¿Se renderiza el lienzo? (04-QUALITY/ACCESSIBILITY.md § 1)
 * Archivo aparte para no arrastrar three.js al paquete principal.
 * El movimiento reducido NO apaga el lienzo: deja el objeto quieto.
 */
export function canRender3D(): boolean {
  try {
    const nav = navigator as Navigator & { connection?: { saveData?: boolean } };
    if (nav.connection?.saveData) return false;
    const touch = "ontouchstart" in window || navigator.maxTouchPoints > 0;
    if (touch && (navigator.hardwareConcurrency || 4) <= 2) return false;
    const c = document.createElement("canvas");
    const gl = c.getContext("webgl2");
    if (!gl) return false;
    gl.getExtension("WEBGL_lose_context")?.loseContext();
    return true;
  } catch {
    return false;
  }
}
