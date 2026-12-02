import { useEffect, useRef, useState, type RefObject } from "react";
import { canRender3D } from "../scene/capability";
import { conduitControl } from "../motion/ConduitLayer";
import { onScrollFrame } from "../motion/motion";
import { isMuted, onMutedChange } from "../soundPref";
import type { Engine } from "../scene/Engine";

/*
 * Monta el motor 3D de la portada una sola vez (IMPLEMENTATION_GUIDE § 5).
 * three.js llega en un fragmento aparte y diferido: la portada se lee entera
 * antes de que el lienzo exista, y sigue entera si no llega nunca.
 */

export type StageMode = "loading" | "3d" | "static";

export interface StageRefs {
  story: RefObject<HTMLDivElement | null>;
  heroSlot: RefObject<HTMLDivElement | null>;
  holdRing: RefObject<HTMLSpanElement | null>;
  labels: RefObject<HTMLUListElement | null>;
  leaders: RefObject<SVGSVGElement | null>;
  loader: RefObject<HTMLDivElement | null>;
}

export function useStage(refs: StageRefs) {
  const canvasRef = useRef<HTMLDivElement>(null);
  const engineRef = useRef<Engine | null>(null);
  const [mode, setMode] = useState<StageMode>("loading");
  const [automated, setAutomated] = useState(false);
  const [holding, setHolding] = useState(false);
  const [blueprint, setBlueprint] = useState(false);

  useEffect(() => {
    if (!canRender3D()) {
      setMode("static");
      return;
    }
    let alive = true;
    let offScroll: (() => void) | null = null;
    let offMute: (() => void) | null = null;

    const boot = async () => {
      try {
        const { Engine } = await import("../scene/Engine");
        if (!alive || !canvasRef.current || !refs.story.current) return;
        const story = refs.story.current;
        const labelEls = Array.from(refs.labels.current?.querySelectorAll<HTMLElement>("[data-piece]") ?? []);
        const leaderEls = Array.from(refs.leaders.current?.querySelectorAll<SVGLineElement>("line") ?? []);
        const engine = new Engine(
          {
            host: canvasRef.current,
            story,
            cues: Array.from(story.querySelectorAll<HTMLElement>("[data-cue]")),
            labels: labelEls,
            leaders: leaderEls,
            heroSlot: refs.heroSlot.current,
            holdRing: () => refs.holdRing.current,
          },
          {
            onAutomated: () => setAutomated(true),
            onHoldChange: setHolding,
            onBlueprint: setBlueprint,
            onQualityLow: (low) => conduitControl.setLowQuality(low),
            onHeroDim: (dim) => conduitControl.setDim(dim),
            onLost: () => alive && setMode("static"),
          }
        );
        engineRef.current = engine;
        engine.setMuted(isMuted());
        offMute = onMutedChange((m) => engine.setMuted(m));
        await engine.init((p) => refs.loader.current?.style.setProperty("--load", p.toFixed(2)));
        if (!alive) {
          engine.stop();
          return;
        }
        engine.primeCues();
        engine.start();
        setMode("3d");
        document.documentElement.dataset.stage = "3d";
        offScroll = onScrollFrame(() => engine.wake());
      } catch (err) {
        console.warn("[modira] La escena 3D no ha podido arrancar; se muestra el símbolo estático.", err);
        if (alive) setMode("static");
      }
    };

    // Después de la primera pintura y en reposo: el 3D nunca retrasa el contenido.
    const ric = (window as unknown as { requestIdleCallback?: (cb: () => void, o?: { timeout: number }) => number })
      .requestIdleCallback;
    const handle = ric ? ric(() => void boot(), { timeout: 1500 }) : window.setTimeout(() => void boot(), 200);

    return () => {
      alive = false;
      const cic = (window as unknown as { cancelIdleCallback?: (h: number) => void }).cancelIdleCallback;
      if (ric && cic) cic(handle);
      else window.clearTimeout(handle);
      offScroll?.();
      offMute?.();
      engineRef.current?.stop();
      engineRef.current = null;
      delete document.documentElement.dataset.stage;
      conduitControl.setDim(false);
      conduitControl.setLowQuality(false);
    };
    // El array vacío no es negociable: el motor se crea una sola vez.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  return { canvasRef, engineRef, mode, automated, holding, blueprint, setBlueprint };
}
