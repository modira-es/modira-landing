import { useEffect, useRef } from "react";
import { useLocation } from "wouter";
import { buildConduit, type ConduitGeometry } from "./buildConduit";
import { onScrollFrame, prefersReducedMotion } from "./motion";

/*
 * Conducto de energía (06-MOTION/ENERGY_FLOW.md).
 *
 * Vive en el armazón del sitio, fuera del enrutador: no se desmonta al
 * navegar. Cada página declara sus zonas con [data-zone]; el trazado se
 * regenera al cambiar de página o de ancho.
 *
 * Coste por fotograma con animation-timeline: cero en el hilo principal. El
 * único escuchador de scroll de la página (motion.ts) solo comprueba si el
 * pulso ha cruzado un nodo.
 */

const STORE_KEY = "modira_conduit";

/** Control del conducto desde la portada (atenuar bajo el hero, calidad). */
export const conduitControl = {
  el: null as HTMLDivElement | null,
  setDim(v: boolean) {
    if (this.el) this.el.dataset.dim = v ? "true" : "false";
  },
  setLowQuality(v: boolean) {
    if (this.el) this.el.dataset.quality = v ? "low" : "full";
  },
};

export function ConduitLayer() {
  const [location] = useLocation();
  const rootRef = useRef<HTMLDivElement>(null);
  const svgRef = useRef<SVGSVGElement>(null);
  const baseRef = useRef<SVGPathElement>(null);
  const trailRef = useRef<SVGPathElement>(null);
  const pulseRef = useRef<HTMLDivElement>(null);
  const nodesRef = useRef<SVGGElement>(null);
  const geo = useRef<ConduitGeometry | null>(null);
  const zones = useRef(0);
  const lastWidth = useRef(0);

  useEffect(() => {
    conduitControl.el = rootRef.current;
    return () => {
      conduitControl.el = null;
    };
  }, []);

  /* Construcción del trazado y de los nodos. */
  const rebuild = () => {
    const root = rootRef.current;
    const svg = svgRef.current;
    if (!root || !svg) return;
    const w = root.clientWidth;
    const h = root.clientHeight;
    if (!w || !h) return;
    const n = document.querySelectorAll("main [data-zone]").length || 1;
    zones.current = n;
    lastWidth.current = w;
    const g = buildConduit(n, w, h);
    svg.setAttribute("viewBox", `0 0 ${w} ${h}`);
    baseRef.current!.setAttribute("d", g.d);
    trailRef.current!.setAttribute("d", g.d);
    root.style.setProperty("--conduit-path", `path("${g.d}")`);

    // Posición de cada nodo como fracción del recorrido: el pulso lo cruza
    // cuando la fracción de scroll de la página llega a ese valor.
    const path = baseRef.current!;
    const total = path.getTotalLength();
    const samples = 600;
    for (const node of g.nodes) {
      let best = 0;
      let bestD = Infinity;
      for (let s = 0; s <= samples; s++) {
        const p = path.getPointAtLength((total * s) / samples);
        const dd = (p.x - node.x) ** 2 + (p.y - node.y) ** 2;
        if (dd < bestD) {
          bestD = dd;
          best = s / samples;
        }
      }
      node.at = best;
    }
    geo.current = g;
    root.style.setProperty("--first-node", `${((g.nodes[0]?.at ?? 0) * 100).toFixed(2)}%`);

    const group = nodesRef.current!;
    group.replaceChildren(
      ...g.nodes.map((node) => {
        const c = document.createElementNS("http://www.w3.org/2000/svg", "circle");
        c.setAttribute("cx", node.x.toFixed(1));
        c.setAttribute("cy", node.y.toFixed(1));
        c.setAttribute("r", "5");
        c.setAttribute("class", "conduit__node");
        return c;
      })
    );
  };

  /* Al cambiar de página: el conducto no se reinicia; el pulso entra desde
     arriba en 400 ms y la posición anterior queda guardada. */
  useEffect(() => {
    const root = rootRef.current;
    if (!root) return;
    let raf = requestAnimationFrame(() => {
      raf = requestAnimationFrame(() => {
        rebuild();
        root.dataset.entering = "true";
        requestAnimationFrame(() => {
          root.dataset.entering = "false";
        });
      });
    });
    return () => {
      cancelAnimationFrame(raf);
      try {
        sessionStorage.setItem(STORE_KEY, String(window.scrollY));
      } catch {
        /* almacenamiento no disponible */
      }
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [location]);

  /* Cambios de ancho: regenerar con 150 ms de espera. */
  useEffect(() => {
    const root = rootRef.current;
    if (!root || typeof ResizeObserver === "undefined") return;
    let t = 0;
    const ro = new ResizeObserver(() => {
      window.clearTimeout(t);
      t = window.setTimeout(() => {
        if (root.clientWidth !== lastWidth.current) rebuild();
      }, 150);
    });
    ro.observe(root);
    return () => {
      ro.disconnect();
      window.clearTimeout(t);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  /* Nodos que se encienden al pasar el pulso + will-change solo mientras hay scroll. */
  useEffect(() => {
    const reduce = prefersReducedMotion();
    let idle = 0;
    const off = onScrollFrame((_y, p) => {
      const g = geo.current;
      const group = nodesRef.current;
      if (g && group) {
        const circles = group.children;
        for (let i = 0; i < g.nodes.length; i++) {
          const lit = reduce || p >= g.nodes[i].at - 0.002;
          const el = circles[i] as SVGElement | undefined;
          if (el && (el.dataset.lit === "true") !== lit) el.dataset.lit = lit ? "true" : "false";
        }
      }
      const pulse = pulseRef.current;
      if (pulse && !reduce) {
        pulse.dataset.active = "true";
        window.clearTimeout(idle);
        idle = window.setTimeout(() => {
          pulse.dataset.active = "false";
        }, 3000);
      }
    });
    const onVis = () => {
      if (rootRef.current) rootRef.current.style.contentVisibility = document.hidden ? "hidden" : "";
    };
    document.addEventListener("visibilitychange", onVis);
    return () => {
      off();
      window.clearTimeout(idle);
      document.removeEventListener("visibilitychange", onVis);
    };
  }, []);

  return (
    <div ref={rootRef} className="conduit" aria-hidden="true" data-dim="false" data-quality="full">
      <svg ref={svgRef} preserveAspectRatio="none" focusable="false">
        <path ref={baseRef} className="conduit__base" />
        <path ref={trailRef} className="conduit__trail" pathLength={1} />
        <g ref={nodesRef} />
      </svg>
      <div ref={pulseRef} className="conduit__pulse" />
    </div>
  );
}
