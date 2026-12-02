import { useId } from "react";
import { cn } from "@/lib/utils";
import { PIECES, piecePolygonSvg, polygonToPath } from "../scene/symbolGeometry";

/*
 * El símbolo en acero, estático (ACCESSIBILITY § 1: alternativa sin WebGL,
 * «con el mismo tratamiento de acero del tablero de dirección»).
 *
 * Se dibuja con las mismas siete piezas que el objeto 3D. Cada página interior
 * lo usa para señalar qué piezas le corresponden: las resaltadas llevan la
 * arista azul del modo plano, que se dibuja al entrar en pantalla.
 */

const PATHS = PIECES.map((p) => ({ id: p.id, d: polygonToPath(piecePolygonSvg(p), 9) }));
const EXPLODE_SCALE = 0.3 / 0.12; // 30 % del despiece real, en unidades SVG por mm

export type PieceId = (typeof PIECES)[number]["id"];

export function SteelSymbol({
  className,
  exploded = false,
  highlight = [],
  title,
}: {
  className?: string;
  exploded?: boolean;
  highlight?: PieceId[];
  title?: string;
}) {
  const uid = useId().replace(/:/g, "");
  const pad = exploded ? 240 : 24;
  const top = exploded ? -250 : -24;
  return (
    <svg
      viewBox={`${-pad} ${top} ${1000 + pad * 2} ${1020 - top + (exploded ? 40 : 0)}`}
      className={cn("block h-auto w-full overflow-visible", className)}
      role={title ? "img" : undefined}
      aria-hidden={title ? undefined : true}
      focusable="false"
    >
      {title ? <title>{title}</title> : null}
      <defs>
        <linearGradient id={`${uid}-steel`} x1="0" y1="0" x2="1000" y2="1000" gradientUnits="userSpaceOnUse">
          <stop offset="0" stopColor="#EAF0F8" />
          <stop offset="0.22" stopColor="#A9BDD6" />
          <stop offset="0.48" stopColor="#93A7C2" />
          <stop offset="0.78" stopColor="#4C5F7E" />
          <stop offset="1" stopColor="#1E2C44" />
        </linearGradient>
        {/* Reflejo cálido de la luz principal en el canto superior izquierdo */}
        <linearGradient id={`${uid}-edge`} x1="0" y1="0" x2="1000" y2="1000" gradientUnits="userSpaceOnUse">
          <stop offset="0" stopColor="#FFD9A8" stopOpacity="0.9" />
          <stop offset="0.35" stopColor="#EAF0F8" stopOpacity="0.45" />
          <stop offset="1" stopColor="#CFE0FF" stopOpacity="0.15" />
        </linearGradient>
      </defs>
      {PATHS.map((p, i) => {
        const def = PIECES[i];
        const dx = exploded ? def.lift[0] * EXPLODE_SCALE : 0;
        const dy = exploded ? -def.lift[1] * EXPLODE_SCALE : 0;
        const on = highlight.includes(p.id);
        const dim = highlight.length > 0 && !on;
        return (
          <g key={p.id} transform={`translate(${dx.toFixed(1)} ${dy.toFixed(1)})`} className="steel-piece">
            {/* El relleno va en el grupo, no en el trazado: así <use> puede reutilizarlo sin relleno. */}
            <g fill={`url(#${uid}-steel)`} opacity={dim ? 0.32 : 1}>
              <path id={`${uid}-${p.id}`} d={p.d} />
            </g>
            <use
              href={`#${uid}-${p.id}`}
              fill="none"
              stroke={`url(#${uid}-edge)`}
              strokeWidth={1.25}
              vectorEffect="non-scaling-stroke"
              opacity={dim ? 0.4 : 1}
            />
            {on ? (
              <path
                d={p.d}
                fill="none"
                stroke="#5B93F8"
                strokeWidth={1.5}
                vectorEffect="non-scaling-stroke"
                pathLength={1}
                className="draw-path"
                style={{ ["--i" as string]: i }}
              />
            ) : null}
          </g>
        );
      })}
    </svg>
  );
}
