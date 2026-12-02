/*
 * Trazado del conducto de energía (ENERGY_FLOW.md § 2).
 *
 * Se genera a partir del número de zonas de la página, nunca a mano. El
 * conducto baja por el margen izquierdo y se abre hacia el centro una vez por
 * zona, alternando la amplitud. Cada nodo queda en el vértice de su curva:
 * el punto donde el conducto «roza» la zona.
 *
 * Coordenadas en píxeles CSS del lienzo fijo (ancho × alto de la ventana
 * grande), de modo que el mismo trazado sirve para el <path> y para
 * offset-path del pulso.
 */

export interface ConduitGeometry {
  d: string;
  nodes: { x: number; y: number; at: number }[];
}

export function conduitMetrics(w: number) {
  // Valores de la doc como máximo (ENERGY_FLOW § 2)…
  const doc = w < 768 ? { rail: 22, amp: 26 } : w < 1280 ? { rail: Math.round(w * 0.08), amp: 80 } : { rail: 96, amp: 120 };
  // …limitados por la regla 6: el conducto nunca pasa por debajo del texto.
  // El texto empieza en el borde del contenedor (1240 px + relleno lateral).
  const pad = w < 768 ? 20 : 32;
  const contentLeft = (w - Math.min(w, 1240 + pad * 2)) / 2 + pad;
  const limit = contentLeft - 10; // el vértice de la curva se queda a 10 px del texto
  const rail = Math.max(6, Math.min(doc.rail, contentLeft * 0.4));
  const amp = Math.max(0, Math.min(doc.amp, (limit - rail) / 0.75));
  return { rail: Math.round(rail), amp: Math.round(amp) };
}

export function buildConduit(zones: number, w: number, h: number): ConduitGeometry {
  const n = Math.max(1, zones);
  const { rail, amp } = conduitMetrics(w);
  const top = h * 0.02;
  const step = (h - top * 2) / n;
  let d = `M ${rail} 0 L ${rail} ${top.toFixed(1)}`;
  const nodes: ConduitGeometry["nodes"] = [];

  for (let i = 0; i < n; i++) {
    const y0 = top + step * i;
    const y1 = y0 + step;
    const bow = i % 2 === 0 ? amp : amp * 0.45;
    const cx = rail + bow;
    // Curva cúbica simétrica: el vértice cae en el centro del tramo, a 0,75 · bow.
    d += ` C ${cx.toFixed(1)} ${(y0 + step * 0.05).toFixed(1)}, ${cx.toFixed(1)} ${(y1 - step * 0.05).toFixed(1)}, ${rail} ${y1.toFixed(1)}`;
    nodes.push({ x: rail + bow * 0.75, y: y0 + step / 2, at: 0 });
  }
  d += ` L ${rail} ${h.toFixed(1)}`;
  return { d, nodes };
}
