/*
 * Geometría 2D del símbolo, sin three.js (02-SCENE/OBJECT_SPEC.md).
 *
 * La comparten el motor 3D y el símbolo estático de acero (alternativa sin
 * WebGL y maquetas de las páginas interiores).
 *
 *  1. Se lee el contorno autoritativo (modira-symbol.svg, viewBox 1000 × 996,2).
 *  2. Se limpia el escalonado del trazado original (vectorizado de un mapa de
 *     bits): se remuestrea y se suaviza entre esquinas, sin tocar las esquinas.
 *     Sin este paso el canto pulido refleja dientes de sierra.
 *  3. Se corta con planos horizontales en siete piezas (Sutherland–Hodgman).
 *
 * Unidades: «svg» en el viewBox original; «mm» en la escena (1 u = 1 mm),
 * origen en el centro de la caja de 120 × 120 mm, y hacia arriba.
 */

import { SYMBOL_D } from "../symbol";

export interface Vec2 {
  x: number;
  y: number;
}

export const MM_PER_SVG = 0.12;
export const toMm = (p: Vec2): Vec2 => ({ x: p.x * MM_PER_SVG - 60, y: 60 - p.y * MM_PER_SVG });
export const svgY = (yMm: number) => (60 - yMm) / MM_PER_SVG;

export interface PieceDef {
  id: string;
  label: string;
  sub: string;
  /** Corte superior e inferior, en mm. */
  top: number;
  bottom: number;
  /** 0..1: las de order alto salen primero y vuelven las últimas. */
  order: number;
  /** Desplazamiento en despiece completo, en mm. */
  lift: [number, number, number];
  /** Acabado de la cara (MATERIALS.md § 1). */
  finish: "linear" | "radial";
  roughness: number;
}

/* OBJECT_SPEC § 3 y § 6 · LANDING_IDENTITY § 5 · COPY § 03 */
export const PIECES: PieceDef[] = [
  { id: "bar", label: "Procesos dispersos", sub: "Barra · entrada", top: 60, bottom: 48, order: 1, lift: [0, 86, 10], finish: "linear", roughness: 0.32 },
  { id: "curve", label: "Automatización con IA", sub: "Curva · el proceso se canaliza", top: 48, bottom: 6, order: 0.84, lift: [-14, 54, 6], finish: "linear", roughness: 0.28 },
  { id: "plate1", label: "Clientes", sub: "Lámina 1", top: 6, bottom: -5, order: 0.66, lift: [0, 34, 2], finish: "radial", roughness: 0.34 },
  { id: "plate2", label: "Proyectos", sub: "Lámina 2", top: -5, bottom: -16, order: 0.5, lift: [0, 20, 0], finish: "radial", roughness: 0.34 },
  { id: "plate3", label: "Presupuestos", sub: "Lámina 3", top: -16, bottom: -27, order: 0.34, lift: [0, 9, 0], finish: "radial", roughness: 0.34 },
  { id: "plate4", label: "Facturación", sub: "Lámina 4", top: -27, bottom: -38, order: 0.18, lift: [0, 2, 0], finish: "radial", roughness: 0.34 },
  { id: "base", label: "Balance y control", sub: "Base · sobre la que se apoya todo", top: -38, bottom: -60, order: 0, lift: [0, -6, 0], finish: "radial", roughness: 0.4 },
];

/** Holgura de cada corte: la pieza superior sube 0,125 mm y la inferior baja otro tanto. */
export const CUT_GAP = 0.25;

/* ------------------------------------------------------------------------- */

function parseOutline(): Vec2[] {
  const nums = SYMBOL_D.match(/-?\d+(?:\.\d+)?/g)!.map(Number);
  const pts: Vec2[] = [];
  for (let i = 0; i + 1 < nums.length; i += 2) {
    const p = { x: nums[i], y: nums[i + 1] };
    const prev = pts[pts.length - 1];
    if (!prev || Math.hypot(prev.x - p.x, prev.y - p.y) > 1e-6) pts.push(p);
  }
  const first = pts[0];
  const last = pts[pts.length - 1];
  if (Math.hypot(first.x - last.x, first.y - last.y) < 1e-6) pts.pop();
  return pts;
}

/** Remuestreo uniforme de un tramo abierto [a..b] de una polilínea. */
function resampleOpen(pts: Vec2[], spacing: number): Vec2[] {
  const out: Vec2[] = [pts[0]];
  let carry = 0;
  for (let i = 1; i < pts.length; i++) {
    const a = pts[i - 1];
    const b = pts[i];
    const len = Math.hypot(b.x - a.x, b.y - a.y);
    let t = spacing - carry;
    while (t < len) {
      out.push({ x: a.x + ((b.x - a.x) * t) / len, y: a.y + ((b.y - a.y) * t) / len });
      t += spacing;
    }
    carry = len - (t - spacing);
  }
  const end = pts[pts.length - 1];
  const tail = out[out.length - 1];
  if (Math.hypot(end.x - tail.x, end.y - tail.y) < spacing * 0.4) out.pop();
  out.push(end);
  return out;
}

/** Suavizado gaussiano de un tramo abierto con los extremos fijos. */
function smoothOpen(pts: Vec2[], radius: number, passes: number): Vec2[] {
  let cur = pts;
  for (let pass = 0; pass < passes; pass++) {
    const next = cur.map((p) => ({ ...p }));
    for (let i = 1; i < cur.length - 1; i++) {
      let sx = 0;
      let sy = 0;
      let sw = 0;
      for (let k = -radius; k <= radius; k++) {
        const j = Math.min(Math.max(i + k, 0), cur.length - 1);
        const w = Math.exp(-(k * k) / (2 * (radius / 2) ** 2));
        sx += cur[j].x * w;
        sy += cur[j].y * w;
        sw += w;
      }
      // Cerca de una esquina el suavizado se atenúa para no redondearla.
      const edge = Math.min(i, cur.length - 1 - i);
      const f = Math.min(1, edge / radius);
      next[i] = { x: cur[i].x + (sx / sw - cur[i].x) * f, y: cur[i].y + (sy / sw - cur[i].y) * f };
    }
    cur = next;
  }
  return cur;
}

/**
 * Esquinas reales del símbolo: donde la dirección del contorno cambia más de
 * 38° medida con una ventana de ±16 unidades (el escalonado del trazado
 * original es de 1–5 unidades y queda por debajo).
 */
function findCorners(pts: Vec2[]): number[] {
  const n = pts.length;
  const cum: number[] = [0];
  for (let i = 1; i <= n; i++) {
    const a = pts[i - 1];
    const b = pts[i % n];
    cum.push(cum[i - 1] + Math.hypot(b.x - a.x, b.y - a.y));
  }
  const total = cum[n];
  const pointAt = (s: number): Vec2 => {
    s = ((s % total) + total) % total;
    let lo = 0;
    let hi = n;
    while (hi - lo > 1) {
      const mid = (lo + hi) >> 1;
      if (cum[mid] <= s) lo = mid;
      else hi = mid;
    }
    const a = pts[lo];
    const b = pts[(lo + 1) % n];
    const seg = cum[lo + 1] - cum[lo] || 1;
    const t = (s - cum[lo]) / seg;
    return { x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t };
  };
  const W = 16;
  const angles = pts.map((p, i) => {
    const a = pointAt(cum[i] - W);
    const b = pointAt(cum[i] + W);
    const v1x = p.x - a.x;
    const v1y = p.y - a.y;
    const v2x = b.x - p.x;
    const v2y = b.y - p.y;
    const d = (v1x * v2x + v1y * v2y) / (Math.hypot(v1x, v1y) * Math.hypot(v2x, v2y) || 1);
    return Math.acos(Math.min(1, Math.max(-1, d)));
  });
  const LIMIT = (38 * Math.PI) / 180;
  const corners: number[] = [];
  for (let i = 0; i < n; i++) {
    if (angles[i] < LIMIT) continue;
    // Máximo local dentro de la ventana: una esquina, un índice.
    let isMax = true;
    for (let k = 1; k < 12 && isMax; k++) {
      const s = cum[i];
      for (const j of [(i + k) % n, (i - k + n) % n]) {
        const dist = Math.abs(cum[j] - s);
        if (Math.min(dist, total - dist) <= W && angles[j] > angles[i]) isMax = false;
      }
    }
    if (isMax) corners.push(i);
  }
  return corners;
}

let cachedOutline: Vec2[] | null = null;

/** Contorno limpio en unidades SVG, cerrado implícitamente. */
export function symbolOutline(): Vec2[] {
  if (cachedOutline) return cachedOutline;
  const raw = parseOutline();
  const corners = findCorners(raw);
  if (corners.length < 3) {
    cachedOutline = raw;
    return raw;
  }
  const out: Vec2[] = [];
  for (let c = 0; c < corners.length; c++) {
    const i0 = corners[c];
    const i1 = corners[(c + 1) % corners.length];
    const run: Vec2[] = [];
    for (let i = i0; ; i = (i + 1) % raw.length) {
      run.push(raw[i]);
      if (i === i1) break;
    }
    const resampled = resampleOpen(run, 4);
    const smooth = resampled.length > 6 ? smoothOpen(resampled, 5, 3) : resampled;
    // El último punto es la esquina siguiente: la añade el tramo siguiente.
    out.push(...smooth.slice(0, -1));
  }
  cachedOutline = out;
  return out;
}

/** Recorte de un polígono contra un semiplano horizontal (OBJECT_SPEC § 3). */
export function clipHalfPlane(poly: Vec2[], keepAbove: boolean, y: number): Vec2[] {
  // keepAbove en sentido visual (y de escena hacia arriba): en SVG, y menor.
  const out: Vec2[] = [];
  const inside = (p: Vec2) => (keepAbove ? p.y <= y : p.y >= y);
  for (let i = 0; i < poly.length; i++) {
    const a = poly[i];
    const b = poly[(i + 1) % poly.length];
    const ia = inside(a);
    const ib = inside(b);
    if (ia) out.push(a);
    if (ia !== ib) {
      const t = (y - a.y) / (b.y - a.y);
      out.push({ x: a.x + (b.x - a.x) * t, y });
    }
  }
  return out;
}

/** Polígono de una pieza en unidades SVG, con la holgura de corte aplicada. */
export function piecePolygonSvg(piece: PieceDef): Vec2[] {
  const outline = symbolOutline();
  const top = piece.top >= 60 ? -1 : svgY(piece.top);
  const bottom = piece.bottom <= -60 ? 2000 : svgY(piece.bottom);
  let poly = clipHalfPlane(outline, false, top); // por debajo del corte superior
  poly = clipHalfPlane(poly, true, bottom); // por encima del corte inferior
  // Limpieza: puntos repetidos tras el recorte.
  const clean: Vec2[] = [];
  for (const p of poly) {
    const prev = clean[clean.length - 1];
    if (!prev || Math.hypot(prev.x - p.x, prev.y - p.y) > 0.05) clean.push(p);
  }
  if (clean.length > 2) {
    const a = clean[0];
    const b = clean[clean.length - 1];
    if (Math.hypot(a.x - b.x, a.y - b.y) < 0.05) clean.pop();
  }
  const half = CUT_GAP / 2 / MM_PER_SVG;
  const shiftTop = piece.top >= 60 ? 0 : half; // baja el canto superior
  const shiftBottom = piece.bottom <= -60 ? 0 : half; // sube el canto inferior
  return clean.map((p) => {
    if (Math.abs(p.y - top) < 1e-6) return { x: p.x, y: p.y + shiftTop };
    if (Math.abs(p.y - bottom) < 1e-6) return { x: p.x, y: p.y - shiftBottom };
    return p;
  });
}

/**
 * Trazado SVG de un polígono. `minStep` (unidades SVG) descarta puntos más
 * cercanos que esa distancia: el símbolo estático no necesita la densidad de
 * la geometría 3D y así el HTML prerenderizado pesa mucho menos.
 */
export function polygonToPath(poly: Vec2[], minStep = 0) {
  if (!poly.length) return "";
  const r = (v: number) => (minStep >= 1 ? Math.round(v) : Math.round(v * 10) / 10);
  let last = poly[0];
  let d = `M${r(last.x)} ${r(last.y)}`;
  for (let i = 1; i < poly.length; i++) {
    const p = poly[i];
    const corner = i === poly.length - 1;
    if (!corner && Math.hypot(p.x - last.x, p.y - last.y) < minStep) continue;
    d += `L${r(p.x)} ${r(p.y)}`;
    last = p;
  }
  return d + "Z";
}

/**
 * Línea central de la curva, en mm, para el pulso de activación
 * (MATERIALS § 3): punto medio del trazo a cada altura, desde la barra hasta
 * dentro de la cúpula.
 */
export function curveCenterlineMm(): Vec2[] {
  const outline = symbolOutline();
  const pts: Vec2[] = [];
  for (let yMm = 47; yMm >= 7; yMm -= 1) {
    const y = svgY(yMm);
    const xs: number[] = [];
    for (let i = 0; i < outline.length; i++) {
      const a = outline[i];
      const b = outline[(i + 1) % outline.length];
      if ((a.y - y) * (b.y - y) <= 0 && a.y !== b.y) xs.push(a.x + ((b.x - a.x) * (y - a.y)) / (b.y - a.y));
    }
    if (xs.length < 2) continue;
    xs.sort((m, n) => m - n);
    pts.push(toMm({ x: (xs[0] + xs[1]) / 2, y }));
  }
  // Entrada en la cúpula: continúa la dirección hasta su centro.
  const last = pts[pts.length - 1];
  pts.push({ x: last.x * 0.55, y: -4 }, { x: last.x * 0.2, y: -18 }, { x: 0, y: -30 });
  return pts;
}
