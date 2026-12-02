/*
 * Motor de la escena de la portada.
 *
 * Una clase, fuera de React: posee el renderer, la escena, la cámara y el
 * único bucle. React solo le pasa elementos del DOM y le avisa de gestos.
 *
 * 02-SCENE  objeto, materiales, estudio, guion de cámara
 * 03-PAGE   mantener pulsado, cursor, inclinación, modo plano, sonido, etiquetas
 * 04-QUALITY calidad adaptativa, arranque sin tirones, movimiento reducido
 *
 * Reglas que se cumplen aquí:
 *  - three.js por módulos, nunca `import * as THREE`.
 *  - El PMREM se genera una sola vez.
 *  - Cero asignaciones dentro del bucle: todos los vectores se reutilizan.
 *  - El scroll se lee en el bucle, no en un escuchador.
 *  - El bucle se para con la pestaña oculta y cuando el lienzo ya no se ve.
 */
import {
  ACESFilmicToneMapping,
  BufferGeometry,
  CatmullRomCurve3,
  Color,
  DirectionalLight,
  EdgesGeometry,
  ExtrudeGeometry,
  Group,
  HalfFloatType,
  LineSegments,
  MathUtils,
  Mesh,
  MeshBasicMaterial,
  PCFShadowMap,
  PerspectiveCamera,
  PlaneGeometry,
  PMREMGenerator,
  Scene,
  ShaderMaterial,
  ShadowMaterial,
  Shape,
  SRGBColorSpace,
  Texture,
  TubeGeometry,
  Vector2,
  Vector3,
  WebGLRenderer,
  WebGLRenderTarget,
  AdditiveBlending,
} from "three";
import { EffectComposer } from "three/examples/jsm/postprocessing/EffectComposer.js";
import { RenderPass } from "three/examples/jsm/postprocessing/RenderPass.js";
import { UnrealBloomPass } from "three/examples/jsm/postprocessing/UnrealBloomPass.js";
import { OutputPass } from "three/examples/jsm/postprocessing/OutputPass.js";
import { ShaderPass } from "three/examples/jsm/postprocessing/ShaderPass.js";
import { toCreasedNormals } from "three/examples/jsm/utils/BufferGeometryUtils.js";
import { createMaterials, type Materials } from "./materials";
import { Sound } from "./audio";
import { PIECES, curveCenterlineMm, piecePolygonSvg, toMm, type PieceDef } from "./symbolGeometry";

/* --------------------------------------------------------------------------
 * Guion de cámara (CAMERA_SCRIPT § 2)
 * ------------------------------------------------------------------------ */

interface Shot {
  fit: number;
  polar: number;
  azimuth: number;
  offsetX: number;
  offsetY: number;
  explode: number;
  timeScale: number;
  blueprint: number;
}

const CUES: { id: string; at: number; shot: Shot }[] = [
  { id: "hero", at: 0.0, shot: { fit: 150, polar: 16, azimuth: -18, offsetX: 0.18, offsetY: 0, explode: 0, timeScale: 1, blueprint: 0 } },
  { id: "detalle", at: 0.22, shot: { fit: 34, polar: 4, azimuth: 26, offsetX: 0, offsetY: 0, explode: 0, timeScale: 1 / 12, blueprint: 0 } },
  { id: "despiece", at: 0.48, shot: { fit: 210, polar: 62, azimuth: 12, offsetX: -0.12, offsetY: 0, explode: 1, timeScale: 1, blueprint: 0 } },
  { id: "orbita", at: 0.72, shot: { fit: 180, polar: 38, azimuth: 172, offsetX: 0, offsetY: 0, explode: 0.35, timeScale: 1, blueprint: 1 } },
  { id: "final", at: 1.0, shot: { fit: 140, polar: 12, azimuth: 0, offsetX: 0, offsetY: 0, explode: 0, timeScale: 1, blueprint: 0 } },
];

/*
 * Ajuste de composición sobre el guion documentado. Las marcas de
 * CAMERA_SCRIPT asumen la pantalla entera para el objeto; aquí cada tiempo
 * tiene además un titular que tiene que leerse. Se aleja la cámara y se
 * desplaza el encuadre para que objeto y texto no se pisen. Los ángulos,
 * el despiece, la cámara lenta y el modo plano no cambian.
 */
const ADJUST: Record<string, { desktop: [number, number, number]; mobile: [number, number, number] }> = {
  //            [fit ×, offsetX, offsetY]
  hero: { desktop: [1, 0.18, 0], mobile: [1, 0, 0] },
  detalle: { desktop: [1, 0.14, 0], mobile: [1, 0, 0.1] },
  despiece: { desktop: [1.35, 0.05, 0.02], mobile: [1.5, 0, 0.3] },
  orbita: { desktop: [1.35, 0, 0.14], mobile: [1.3, 0, 0.2] },
  final: { desktop: [1.95, 0, 0.21], mobile: [1.5, 0, 0.26] },
};

const clamp01 = (v: number) => (v < 0 ? 0 : v > 1 ? 1 : v);
const smoothstep = (a: number, b: number, v: number) => {
  const k = clamp01((v - a) / (b - a));
  return k * k * (3 - 2 * k);
};
const easeInOutCubic = (k: number) => (k < 0.5 ? 4 * k * k * k : 1 - Math.pow(-2 * k + 2, 3) / 2);
const easeOutCubic = (k: number) => 1 - Math.pow(1 - k, 3);
function lerpAngle(a: number, b: number, k: number) {
  let d = ((b - a + 540) % 360) - 180;
  if (d < -180) d += 360;
  return a + d * k;
}

/* --------------------------------------------------------------------------
 * Tipos públicos
 * ------------------------------------------------------------------------ */

export interface EngineDom {
  /** Contenedor fijo: el motor crea y destruye su propio <canvas> dentro. */
  host: HTMLElement;
  story: HTMLElement;
  cues: HTMLElement[];
  labels: HTMLElement[];
  leaders: SVGLineElement[];
  heroSlot: HTMLElement | null;
  /** El anillo se monta cuando el motor ya está listo: se busca al usarlo. */
  holdRing: () => HTMLElement | null;
}

export interface EngineEvents {
  onAutomated?: () => void;
  onHoldChange?: (holding: boolean) => void;
  onBlueprint?: (on: boolean) => void;
  onQualityLow?: (low: boolean) => void;
  onHeroDim?: (dim: boolean) => void;
  onLost?: () => void;
}

interface Part {
  def: PieceDef;
  mesh: Mesh;
  edges: LineSegments | null;
  lift: Vector3;
  anchor: Vector3;
  k: number;
}

const PIECE_SPACING_PX = 56;

export class Engine {
  private dom: EngineDom;
  private canvas: HTMLCanvasElement;
  private ev: EngineEvents;
  private renderer: WebGLRenderer;
  private scene = new Scene();
  private camera = new PerspectiveCamera(32, 1, 1, 4000);
  private root = new Group();
  private parts: Part[] = [];
  private mats: Materials | null = null;
  private envTexture: Texture | null = null;
  private composer: EffectComposer | null = null;
  private bloom: UnrealBloomPass | null = null;
  private grain: ShaderPass | null = null;
  private key: DirectionalLight | null = null;
  private ground: Mesh | null = null;
  private pulse: Mesh | null = null;
  private pulseMat: ShaderMaterial | null = null;
  private disposables: { dispose(): void }[] = [];
  readonly sound = new Sound();

  /* estado */
  private raf = 0;
  private running = false;
  private last = 0;
  private time = 0;
  private spin = 0;
  private reduce: boolean;
  private mobile = false;
  private desktopLabels = false;
  private width = 1;
  private height = 1;
  private t = 0;
  private cur: Shot = { ...CUES[0].shot };
  private target: Shot = { ...CUES[0].shot };
  private first = true;
  private heroOffsetY = 0;
  private heroOffsetX = 0.18;
  private heroFitScale = 1;
  private pointer = new Vector2();
  private pointerTarget = new Vector2();
  private tiltActive = false;
  private holding = false;
  private hold = 0;
  private automated = false;
  private pulseT = -1;
  private pulseFired = false;
  private blueprint = 0;
  private blueprintOverride: boolean | null = null;
  private lastBlueprintState = false;
  private cueLatch: number[] = [];
  private cueAt: number[] = [];
  private labelOpacity = -1;
  private stageOpacity = 1;
  private dimmed = false;

  /* calidad adaptativa (PERFORMANCE § 2) */
  private tier = 0;
  private frameTimes = new Float32Array(60);
  private frameIdx = 0;
  private frameCount = 0;
  private lowSince = 0;
  private highSince = 0;
  private maxDpr: number;

  /* temporales reutilizados: cero asignaciones en el bucle */
  private v1 = new Vector3();
  private v2 = new Vector3();
  private screen = new Float32Array(PIECES.length * 2);
  private order = PIECES.map((_, i) => i);
  private placed = new Float32Array(PIECES.length);

  constructor(dom: EngineDom, events: EngineEvents = {}) {
    this.dom = dom;
    this.ev = events;
    this.reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    this.mobile = window.matchMedia("(max-width: 767px)").matches;
    this.maxDpr = Math.min(window.devicePixelRatio || 1, this.mobile ? 1.75 : 2);
    this.canvas = document.createElement("canvas");
    this.canvas.setAttribute("aria-hidden", "true");
    this.canvas.style.cssText = "display:block;width:100%;height:100%";
    dom.host.appendChild(this.canvas);
    this.renderer = new WebGLRenderer({
      canvas: this.canvas,
      antialias: false, // el MSAA va en el render target del composer
      alpha: false,
      powerPreference: "high-performance",
      stencil: false,
    });
    this.renderer.setPixelRatio(this.maxDpr);
    this.renderer.toneMapping = ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.05;
    this.renderer.outputColorSpace = SRGBColorSpace;
    this.renderer.shadowMap.enabled = true;
    this.renderer.shadowMap.type = PCFShadowMap;
    this.scene.background = new Color(0x050e1f);
    this.scene.add(this.root);
    this.cueAt = dom.cues.map((el) => Number(el.dataset.cue) || 0);
    this.cueLatch = dom.cues.map(() => 0);
    this.canvas.addEventListener("webglcontextlost", this.onLost, false);
  }

  /* ------------------------------------------------------------------ init */

  /** Arranque en el orden de PERFORMANCE § 3. `progress` es real, de 0 a 1. */
  async init(progress: (p: number) => void) {
    const step = (p: number) => new Promise<void>((r) => requestAnimationFrame(() => (progress(p), r())));
    this.resize();
    await step(0.1);

    // 2. Texturas de cepillado (canvas)
    this.mats = createMaterials();
    this.disposables.push(...this.mats.all, ...this.mats.textures);
    await step(0.25);

    // 3. Estudio y PMREM, una sola vez
    this.buildStudio();
    await step(0.45);

    // 4. Contorno, cortes y extrusión
    this.buildObject();
    this.buildPulse();
    await step(0.7);

    // Composer: escena → MSAA → bloom → ACES → grano
    this.buildComposer();

    // 5. Compilar los shaders detrás del indicador de carga
    this.applyCamera(1);
    await this.renderer.compileAsync(this.scene, this.camera);
    await step(1);

    // 7. En reposo: aristas del modo plano
    const idle = (window as unknown as { requestIdleCallback?: (cb: () => void) => number }).requestIdleCallback;
    (idle ?? ((cb: () => void) => window.setTimeout(cb, 300)))(() => this.buildEdges());

    window.addEventListener("resize", this.onResize, { passive: true });
    window.addEventListener("pointermove", this.onPointer, { passive: true });
    document.addEventListener("visibilitychange", this.onVisibility);
  }

  private buildStudio() {
    const studio = new Scene();
    studio.background = new Color(0x050e1f);
    const panel = (w: number, h: number, intensity: number, pos: [number, number, number], color: number) => {
      const g = new PlaneGeometry(w, h);
      const m = new MeshBasicMaterial({ color, toneMapped: false, side: 2 });
      m.color.multiplyScalar(intensity);
      const mesh = new Mesh(g, m);
      mesh.position.set(...pos);
      mesh.lookAt(0, 0, 0);
      studio.add(mesh);
      return [g, m];
    };
    const made = [
      panel(260, 170, 7.5, [-230, 210, 220], 0xffd9a8), // softbox principal, cálido
      panel(30, 400, 3.2, [320, 40, 130], 0x9fc4ff), // tira de relleno, fría
      panel(26, 340, 4.0, [-120, 60, -260], 0xcfe0ff), // tira de contorno, detrás
    ];
    const pmrem = new PMREMGenerator(this.renderer);
    const rt = pmrem.fromScene(studio, 0.04, 1, 2000); // near/far en mm: los paneles están a ~400 mm
    this.envTexture = rt.texture;
    this.scene.environment = rt.texture;
    this.disposables.push(rt, pmrem);
    made.forEach(([g, m]) => {
      g.dispose();
      m.dispose();
    });

    // Una sola luz directa, a 0,35 y solo para la sombra de contacto.
    const key = new DirectionalLight(0xffd9a8, 0.35);
    key.position.set(-180, 260, 180);
    key.castShadow = true;
    key.shadow.mapSize.set(1024, 1024);
    key.shadow.camera.left = -120;
    key.shadow.camera.right = 120;
    key.shadow.camera.top = 120;
    key.shadow.camera.bottom = -120;
    key.shadow.camera.near = 50;
    key.shadow.camera.far = 900;
    key.shadow.bias = -0.0008;
    this.scene.add(key);
    this.key = key;

    const groundGeo = new PlaneGeometry(900, 900);
    const groundMat = new ShadowMaterial({ opacity: 0.35 });
    const ground = new Mesh(groundGeo, groundMat);
    ground.rotation.x = -Math.PI / 2;
    ground.position.y = -62;
    ground.receiveShadow = true;
    this.scene.add(ground);
    this.ground = ground;
    this.disposables.push(groundGeo, groundMat);
  }

  private buildObject() {
    const m = this.mats!;
    for (const def of PIECES) {
      const poly = piecePolygonSvg(def).map(toMm);
      const shape = new Shape(poly.map((p) => new Vector2(p.x, p.y)));
      const extruded = new ExtrudeGeometry(shape, {
        depth: 18,
        curveSegments: 64,
        bevelEnabled: true,
        bevelThickness: 0.5,
        bevelSize: 0.6,
        bevelOffset: 0,
        bevelSegments: 4,
      });
      extruded.translate(0, 0, -9);
      // Normales suaves a lo largo del contorno y nítidas en esquinas, cara y bisel.
      const geometry = toCreasedNormals(extruded, MathUtils.degToRad(20)) as BufferGeometry;
      if (geometry !== extruded) extruded.dispose();
      const face =
        def.id === "bar" ? m.satin.bar : def.id === "curve" ? m.satin.curve : def.id === "base" ? m.satin.base : m.satin.plate;
      const mesh = new Mesh(geometry, [face, m.polished]); // grupo 0 cara, grupo 1 canto
      mesh.castShadow = true;
      mesh.receiveShadow = true;
      mesh.name = `part_${def.id}`;
      this.root.add(mesh);
      this.disposables.push(geometry);

      // Ancla de la etiqueta: borde derecho de la pieza a media altura, cara frontal.
      const midY = (def.top + def.bottom) / 2;
      let right = -Infinity;
      for (let i = 0; i < poly.length; i++) {
        const a = poly[i];
        const b = poly[(i + 1) % poly.length];
        if ((a.y - midY) * (b.y - midY) <= 0 && a.y !== b.y) {
          right = Math.max(right, a.x + ((b.x - a.x) * (midY - a.y)) / (b.y - a.y));
        }
      }
      if (!Number.isFinite(right)) right = 0;
      this.parts.push({
        def,
        mesh,
        edges: null,
        lift: new Vector3(...def.lift),
        anchor: new Vector3(right, midY, 9.5),
        k: 0,
      });
    }
  }

  private buildEdges() {
    if (!this.mats) return;
    for (const p of this.parts) {
      if (p.edges) continue;
      const g = new EdgesGeometry(p.mesh.geometry, 18);
      const lines = new LineSegments(g, this.mats.edges);
      lines.visible = false;
      p.mesh.add(lines);
      p.edges = lines;
      this.disposables.push(g);
    }
  }

  private buildPulse() {
    const pts = curveCenterlineMm().map((p) => new Vector3(p.x, p.y, 9.75));
    const path = new CatmullRomCurve3(pts, false, "centripetal");
    const geo = new TubeGeometry(path, 128, 0.9, 8, false);
    const mat = new ShaderMaterial({
      uniforms: { uHead: { value: -1 }, uOpacity: { value: 0 }, uFlat: { value: 0 } },
      vertexShader: /* glsl */ `
        varying float vS;
        void main() {
          vS = uv.x;
          gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
        }`,
      fragmentShader: /* glsl */ `
        uniform float uHead;
        uniform float uOpacity;
        uniform float uFlat;
        varying float vS;
        void main() {
          // Ventana del 18 % del recorrido; cabeza brillante, cola que se apaga.
          float d = uHead - vS;
          float w = 0.18;
          float a = (d >= 0.0 && d <= w) ? pow(1.0 - d / w, 2.0) : 0.0;
          a = mix(a, 0.85, uFlat);
          gl_FragColor = vec4(vec3(0.18, 0.49, 0.96) * 2.4, a * uOpacity);
        }`,
      transparent: true,
      blending: AdditiveBlending,
      depthWrite: false,
      toneMapped: false,
    });
    const mesh = new Mesh(geo, mat);
    mesh.visible = false;
    mesh.renderOrder = 10;
    this.root.add(mesh);
    this.pulse = mesh;
    this.pulseMat = mat;
    this.disposables.push(geo, mat);
  }

  private buildComposer() {
    const size = this.renderer.getDrawingBufferSize(new Vector2());
    const rt = new WebGLRenderTarget(size.x, size.y, { type: HalfFloatType, samples: this.mobile ? 0 : 4 });
    const composer = new EffectComposer(this.renderer, rt);
    composer.addPass(new RenderPass(this.scene, this.camera));
    const bloom = new UnrealBloomPass(new Vector2(size.x, size.y), 0.35, 0.4, 0.92);
    composer.addPass(bloom);
    composer.addPass(new OutputPass());
    const grain = new ShaderPass({
      uniforms: { tDiffuse: { value: null }, uSeed: { value: 0 }, uAmount: { value: 0.018 } },
      vertexShader: /* glsl */ `
        varying vec2 vUv;
        void main() { vUv = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }`,
      fragmentShader: /* glsl */ `
        uniform sampler2D tDiffuse;
        uniform float uSeed;
        uniform float uAmount;
        varying vec2 vUv;
        float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233)) + uSeed) * 43758.5453); }
        void main() {
          vec4 c = texture2D(tDiffuse, vUv);
          c.rgb += (hash(gl_FragCoord.xy) - 0.5) * uAmount;
          gl_FragColor = c;
        }`,
    });
    composer.addPass(grain);
    composer.setPixelRatio(this.renderer.getPixelRatio());
    composer.setSize(this.width, this.height);
    this.composer = composer;
    this.bloom = bloom;
    this.grain = grain;
    this.disposables.push(composer, bloom, grain);
  }

  /* --------------------------------------------------------------- control */

  start() {
    if (this.running) return;
    this.running = true;
    this.last = performance.now();
    this.dom.host.dataset.ready = "true";
    this.raf = requestAnimationFrame(this.frame);
  }

  /** Reanuda el bucle si estaba en pausa (lo llama el lector de scroll). */
  wake() {
    if (!this.running || this.raf || document.hidden) return;
    this.last = performance.now();
    this.raf = requestAnimationFrame(this.frame);
  }

  stop() {
    this.running = false;
    cancelAnimationFrame(this.raf);
    this.raf = 0;
    window.removeEventListener("resize", this.onResize);
    window.removeEventListener("pointermove", this.onPointer);
    window.removeEventListener("deviceorientation", this.onTilt);
    document.removeEventListener("visibilitychange", this.onVisibility);
    this.canvas.removeEventListener("webglcontextlost", this.onLost);
    for (const d of this.disposables) {
      try {
        d.dispose();
      } catch {
        /* ya liberado */
      }
    }
    this.disposables = [];
    this.envTexture?.dispose();
    this.sound.dispose();
    this.renderer.dispose();
    this.renderer.forceContextLoss();
    this.canvas.remove();
    delete this.dom.host.dataset.ready;
  }

  /** Empieza el gesto de mantener pulsado. Desbloquea audio e inclinación. */
  holdStart() {
    this.sound.unlock();
    this.requestTilt();
    if (this.automated) return;
    if (this.reduce) {
      // Con movimiento reducido una sola pulsación monta el objeto sin animación.
      this.hold = 1;
      this.complete();
      return;
    }
    this.holding = true;
    this.ev.onHoldChange?.(true);
    this.wake();
  }

  holdEnd() {
    if (!this.holding) return;
    this.holding = false;
    this.ev.onHoldChange?.(false);
  }

  toggleBlueprint() {
    const on = this.blueprint < 0.5;
    this.blueprintOverride = on;
    this.sound.toggle();
    this.ev.onBlueprint?.(on);
    this.lastBlueprintState = on;
    this.wake();
  }

  setMuted(v: boolean) {
    this.sound.muted = v;
  }

  isAutomated() {
    return this.automated;
  }

  /* ------------------------------------------------------------- eventos */

  private onLost = (e: Event) => {
    e.preventDefault();
    this.running = false;
    cancelAnimationFrame(this.raf);
    this.raf = 0;
    this.ev.onLost?.();
  };

  private onVisibility = () => {
    if (document.hidden) {
      cancelAnimationFrame(this.raf);
      this.raf = 0;
    } else this.wake();
  };

  private onResize = () => {
    this.resize();
    this.wake();
  };

  private onPointer = (e: PointerEvent) => {
    if (this.tiltActive || e.pointerType === "touch") return;
    this.pointerTarget.set((e.clientX / window.innerWidth) * 2 - 1, (e.clientY / window.innerHeight) * 2 - 1);
    this.wake();
  };

  private onTilt = (e: DeviceOrientationEvent) => {
    if (e.beta == null || e.gamma == null) return;
    this.tiltActive = true;
    const b = MathUtils.clamp(e.beta - 40, -25, 25) / 25; // posición natural del móvil ~40°
    const g = MathUtils.clamp(e.gamma, -25, 25) / 25;
    this.pointerTarget.set(g, b);
  };

  private requestTilt() {
    if (this.reduce || this.tiltActive) return;
    const DOE = (window as unknown as { DeviceOrientationEvent?: { requestPermission?: () => Promise<string> } })
      .DeviceOrientationEvent;
    if (!DOE || !("ontouchstart" in window)) return;
    const add = () => window.addEventListener("deviceorientation", this.onTilt, { passive: true });
    if (typeof DOE.requestPermission === "function") {
      DOE.requestPermission()
        .then((r) => r === "granted" && add())
        .catch(() => undefined);
    } else add();
  }

  private resize() {
    const w = window.innerWidth;
    const h = this.dom.host.clientHeight || window.innerHeight;
    this.width = w;
    this.height = h;
    this.mobile = w < 768;
    this.desktopLabels = w >= 768;
    this.camera.aspect = w / h;
    this.renderer.setSize(w, h, false);
    this.composer?.setPixelRatio(this.renderer.getPixelRatio());
    this.composer?.setSize(w, h);
    this.bloom?.setSize(w, h);
    // La toma del hero se encaja en la columna reservada del HTML (a la derecha
    // en escritorio, arriba y con 320 px de alto en móvil). El resto del guion
    // usa los valores documentados tal cual.
    const slot = this.dom.heroSlot;
    if (slot) {
      const r = slot.getBoundingClientRect();
      const cx = r.left + r.width / 2;
      const cy = r.top + window.scrollY + r.height / 2;
      const side = Math.max(160, Math.min(r.width, r.height));
      this.heroOffsetX = cx / w - 0.5;
      this.heroOffsetY = 0.5 - cy / h;
      const ref = w / h >= 1 ? h : w; // dimensión que manda en distanceFor
      this.heroFitScale = Math.max(1, (ref / side) * (w < 768 ? 1.3 : 1.08));
    }
  }

  /* ---------------------------------------------------------------- bucle */

  private sample(t: number, out: Shot) {
    let i = 0;
    while (i < CUES.length - 2 && t > CUES[i + 1].at) i++;
    const a = CUES[i].shot;
    const b = CUES[i + 1].shot;
    const ja = ADJUST[CUES[i].id][this.mobile ? "mobile" : "desktop"];
    const jb = ADJUST[CUES[i + 1].id][this.mobile ? "mobile" : "desktop"];
    const e = easeInOutCubic(clamp01((t - CUES[i].at) / (CUES[i + 1].at - CUES[i].at)));
    out.fit = MathUtils.lerp(a.fit * ja[0], b.fit * jb[0], e);
    out.polar = MathUtils.lerp(a.polar, b.polar, e);
    out.azimuth = lerpAngle(a.azimuth, b.azimuth, e);
    out.offsetX = MathUtils.lerp(ja[1], jb[1], e);
    out.offsetY = MathUtils.lerp(ja[2], jb[2], e);
    out.explode = MathUtils.lerp(a.explode, b.explode, e);
    out.timeScale = MathUtils.lerp(a.timeScale, b.timeScale, e);
    out.blueprint = MathUtils.lerp(a.blueprint, b.blueprint, e);
    if (this.mobile) out.fit *= 1.15;
    const hero = 1 - smoothstep(0, 0.2, t);
    if (hero > 0) {
      out.fit = MathUtils.lerp(out.fit, CUES[0].shot.fit * this.heroFitScale, hero);
      out.offsetX = MathUtils.lerp(out.offsetX, this.heroOffsetX, hero);
      out.offsetY = MathUtils.lerp(out.offsetY, this.heroOffsetY, hero);
    }
  }

  private readScroll() {
    const rect = this.dom.story.getBoundingClientRect();
    const total = this.dom.story.offsetHeight - window.innerHeight;
    this.t = total > 0 ? clamp01(-rect.top / total) : 0;
    // El lienzo se apaga al terminar el guion: el resto de la portada va sin 3D.
    const h = window.innerHeight;
    return clamp01((rect.bottom - h * 0.35) / (h * 0.45));
  }

  private frame = (now: number) => {
    this.raf = 0;
    if (!this.running) return;
    const dt = Math.min((now - this.last) / 1000, 0.05);
    this.last = now;

    const visible = this.readScroll();
    if (Math.abs(visible - this.stageOpacity) > 0.004) {
      this.stageOpacity = visible;
      this.dom.host.style.setProperty("--stage-opacity", visible.toFixed(3));
    }
    const dim = this.t < 0.08;
    if (dim !== this.dimmed) {
      this.dimmed = dim;
      this.ev.onHeroDim?.(dim);
    }

    this.updateCues();
    this.updateHold(dt);

    if (visible <= 0) {
      // Fuera de pantalla: no se dibuja ni se mantiene el bucle. El lector de
      // scroll compartido lo despierta al volver.
      return;
    }

    // Guion
    const t = this.reduce ? 0 : this.t;
    this.sample(t, this.target);
    if (this.first || this.reduce) {
      Object.assign(this.cur, this.target);
      this.first = false;
    } else {
      const k = 1 - Math.pow(1 - 0.085, dt * 60);
      const c = this.cur;
      const g = this.target;
      c.fit += (g.fit - c.fit) * k;
      c.polar += (g.polar - c.polar) * k;
      c.azimuth = lerpAngle(c.azimuth, g.azimuth, k);
      c.offsetX += (g.offsetX - c.offsetX) * k;
      c.offsetY += (g.offsetY - c.offsetY) * k;
      c.explode += (g.explode - c.explode) * k;
      c.timeScale += (g.timeScale - c.timeScale) * k;
      c.blueprint += (g.blueprint - c.blueprint) * k;
    }

    // Un solo reloj mueve todo; la cámara lenta es una multiplicación.
    this.time += dt * this.cur.timeScale;

    // Giro propio de la portada y cabeceo
    if (!this.reduce) {
      if (this.t <= 0.05) this.spin += dt * this.cur.timeScale * 0.05;
      else this.spin -= this.spin * (1 - Math.pow(1 - 0.04, dt * 60));
      this.root.rotation.y = this.spin;
      this.root.rotation.x = MathUtils.degToRad(0.8) * Math.sin((this.time * Math.PI * 2) / 7);
      // Envolvente que gira con el cursor o la inclinación
      const pk = 1 - Math.pow(1 - (this.tiltActive ? 0.04 : 0.06), dt * 60);
      this.pointer.x += (this.pointerTarget.x - this.pointer.x) * pk;
      this.pointer.y += (this.pointerTarget.y - this.pointer.y) * pk;
      this.scene.environmentRotation.set(this.pointer.y * 0.45, -this.pointer.x * 0.8, 0);
    }

    this.pose(dt);
    this.updateBlueprint(dt);
    this.updatePulse(dt);
    this.applyCamera(this.cur.fit);
    this.updateLabels();
    this.measure(dt);

    if (this.grain && !this.reduce) this.grain.uniforms.uSeed.value = (this.time * 13.37) % 100;
    this.composer!.render(dt);

    // Con movimiento reducido no hay nada que se mueva solo: se dibuja bajo demanda.
    if (this.reduce && !this.holding && this.pulseT < 0) return;
    this.raf = requestAnimationFrame(this.frame);
  };

  private applyCamera(fit: number) {
    const cam = this.camera;
    const vFov = MathUtils.degToRad(cam.fov);
    const fov = cam.aspect >= 1 ? vFov : 2 * Math.atan(Math.tan(vFov / 2) * cam.aspect);
    const dist = fit / 2 / Math.tan(fov / 2);
    const polar = MathUtils.degToRad(this.cur.polar);
    const az = MathUtils.degToRad(this.cur.azimuth);
    cam.position.set(dist * Math.cos(polar) * Math.sin(az), dist * Math.sin(polar), dist * Math.cos(polar) * Math.cos(az));
    cam.lookAt(0, 0, 0);
    // offsetX desplaza el encuadre, no el objeto: la cámara sigue mirando a su centro.
    cam.setViewOffset(
      this.width,
      this.height,
      -this.cur.offsetX * this.width,
      this.cur.offsetY * this.height,
      this.width,
      this.height
    );
    cam.near = Math.max(1, dist - 400);
    cam.far = dist + 1200;
    cam.updateProjectionMatrix();
  }

  /** Despiece con retardo por pieza (INTERACTIONS § 1). */
  private pose(_dt: number) {
    const fade = 1 - smoothstep(0.02, 0.14, this.t);
    // Sin automatizar, las piezas esperan separadas a algo más de media distancia:
    // así caben en el encuadre del hero.
    const unassembled = this.automated ? 0 : (1 - this.hold) * (this.reduce ? 1 : fade);
    const e = Math.max(this.cur.explode, unassembled);
    const spread = 1 - 0.5 * clamp01(unassembled - this.cur.explode);
    for (const p of this.parts) {
      const delay = (1 - p.def.order) * 0.42;
      const raw = clamp01((e - delay) / 0.58);
      const k = easeInOutCubic(raw);
      // Encaje: suena cuando la pieza llega a su sitio durante el montaje.
      if (this.holding && p.k > 0.02 && k <= 0.02) this.sound.click();
      p.k = k;
      p.mesh.position.copy(p.lift).multiplyScalar(k * spread);
    }
    if (this.ground) this.ground.position.y = -62 - 8 * e;
    if (this.pulse) this.pulse.visible = this.pulseT >= 0 && e < 0.05;
  }

  private updateHold(dt: number) {
    const before = this.hold;
    if (this.holding && !this.automated) {
      this.hold = Math.min(1, this.hold + dt / 1.1); // lineal: representa tiempo
      if (this.hold >= 1) this.complete();
    } else if (!this.automated && this.hold > 0) {
      this.hold = Math.max(0, this.hold - dt / 0.3);
    }
    if (before !== this.hold) this.dom.holdRing()?.style.setProperty("--hold", this.hold.toFixed(3));
  }

  private complete() {
    this.automated = true;
    this.holding = false;
    this.hold = 1;
    this.dom.holdRing()?.style.setProperty("--hold", "1");
    this.firePulse();
    this.sound.complete();
    this.ev.onHoldChange?.(false);
    this.ev.onAutomated?.();
    this.wake();
  }

  private firePulse() {
    this.pulseT = 0;
    this.wake();
  }

  private updatePulse(dt: number) {
    // Recomposición final: el pulso vuelve a recorrer la curva.
    if (this.t > 0.97 && !this.pulseFired) {
      this.pulseFired = true;
      this.firePulse();
    } else if (this.t < 0.9) this.pulseFired = false;

    const mat = this.pulseMat;
    if (!mat) return;
    if (this.pulseT < 0) {
      mat.uniforms.uOpacity.value = 0;
      return;
    }
    this.pulseT += dt;
    const run = 1.2;
    if (this.reduce) {
      // Sin recorrido: aparece y desaparece con opacidad.
      mat.uniforms.uFlat.value = 1;
      mat.uniforms.uHead.value = 1;
      mat.uniforms.uOpacity.value = this.pulseT < 0.6 ? 1 : Math.max(0, 1 - (this.pulseT - 0.6) / 0.3);
    } else if (this.pulseT <= run) {
      mat.uniforms.uFlat.value = 0;
      mat.uniforms.uOpacity.value = 1;
      mat.uniforms.uHead.value = easeInOutCubic(this.pulseT / run) * 1.18;
    } else {
      mat.uniforms.uHead.value = 1.18;
      mat.uniforms.uOpacity.value = Math.max(0, 1 - (this.pulseT - run) / 0.3);
    }
    if (this.pulseT > run + 0.3) this.pulseT = -1;
  }

  private updateBlueprint(dt: number) {
    // El guion lo lleva de 0 a 1 y vuelta en la órbita; el conmutador manda
    // mientras se está dentro de esa sección.
    if (this.blueprintOverride !== null && (this.t < 0.6 || this.t > 0.88)) this.blueprintOverride = null;
    const goal = this.blueprintOverride === null ? this.cur.blueprint : this.blueprintOverride ? 1 : 0;
    const step = this.reduce ? 1 : dt / 0.32;
    this.blueprint += MathUtils.clamp(goal - this.blueprint, -step, step);
    const b = this.blueprint;
    const m = this.mats!;
    for (const mat of [m.satin.bar, m.satin.curve, m.satin.plate, m.satin.base, m.polished]) mat.opacity = 1 - b;
    m.edges.opacity = b;
    const visibleMetal = b < 0.999;
    for (const p of this.parts) {
      if (p.edges) p.edges.visible = b > 0.001;
      p.mesh.castShadow = visibleMetal;
    }
    const on = b > 0.5;
    if (on !== this.lastBlueprintState) {
      this.lastBlueprintState = on;
      this.ev.onBlueprint?.(on);
    }
  }

  /** Apariciones de la portada calculadas desde t, una sola vez. */
  private updateCues() {
    const els = this.dom.cues;
    for (let i = 0; i < els.length; i++) {
      const at = this.cueAt[i];
      const appear = at <= 0 ? 1 : smoothstep(at - 0.08, at - 0.02, this.t);
      if (appear <= this.cueLatch[i] + 0.002) continue;
      this.cueLatch[i] = appear;
      const el = els[i];
      el.style.opacity = appear >= 0.999 ? "" : appear.toFixed(3);
      el.style.transform = this.reduce || appear >= 0.999 ? "" : `translateY(${((1 - appear) * 18).toFixed(1)}px)`;
    }
  }

  /** Oculta lo que aún no ha llegado (solo al arrancar el motor). */
  primeCues() {
    this.readScroll();
    const els = this.dom.cues;
    for (let i = 0; i < els.length; i++) {
      const at = this.cueAt[i];
      const appear = at <= 0 ? 1 : smoothstep(at - 0.08, at - 0.02, this.t);
      this.cueLatch[i] = appear;
      els[i].style.opacity = appear >= 0.999 ? "" : appear.toFixed(3);
      els[i].style.transform = this.reduce || appear >= 0.999 ? "" : `translateY(${((1 - appear) * 18).toFixed(1)}px)`;
    }
  }

  /** Etiquetas del despiece proyectadas en una columna con líneas guía. */
  private updateLabels() {
    const { labels, leaders } = this.dom;
    if (!labels.length) return;
    const op = smoothstep(0.38, 0.42, this.t) * (1 - smoothstep(0.58, 0.62, this.t));
    if (!this.desktopLabels) {
      if (this.labelOpacity !== -2) {
        this.labelOpacity = -2;
        for (const el of labels) {
          el.style.opacity = "";
          el.style.transform = "";
        }
      }
      return;
    }
    if (op === 0 && this.labelOpacity === 0) return;
    this.labelOpacity = op;

    const w = this.width;
    const h = this.height;
    for (let i = 0; i < this.parts.length; i++) {
      const p = this.parts[i];
      this.v1.copy(p.anchor);
      p.mesh.localToWorld(this.v1);
      this.v1.project(this.camera);
      this.screen[i * 2] = (this.v1.x * 0.5 + 0.5) * w;
      this.screen[i * 2 + 1] = (-this.v1.y * 0.5 + 0.5) * h;
    }
    // Columna derecha (el offsetX −0,12 del despiece le deja sitio).
    const colX = Math.min(w - 300, Math.max(w * 0.62, (w - 1240) / 2 + 1240 - 300));
    this.order.sort((a, b) => this.screen[a * 2 + 1] - this.screen[b * 2 + 1]);
    let prev = -Infinity;
    for (const i of this.order) {
      const y = Math.max(this.screen[i * 2 + 1], prev + PIECE_SPACING_PX);
      this.placed[i] = y;
      prev = y;
    }
    // Si la columna se sale por abajo, se sube entera.
    const overflow = prev - (h - 64);
    if (overflow > 0) for (const i of this.order) this.placed[i] -= overflow;

    for (let i = 0; i < this.parts.length; i++) {
      const el = labels[i];
      const y = this.placed[i];
      el.style.opacity = op.toFixed(3);
      el.style.transform = `translate3d(${colX.toFixed(1)}px, ${(y - 20).toFixed(1)}px, 0)`;
      const line = leaders[i];
      if (line) {
        line.setAttribute("x1", (colX - 12).toFixed(1));
        line.setAttribute("y1", y.toFixed(1));
        line.setAttribute("x2", this.screen[i * 2].toFixed(1));
        line.setAttribute("y2", this.screen[i * 2 + 1].toFixed(1));
        line.style.opacity = op.toFixed(3);
      }
    }
  }

  /** Medidor de fotogramas: baja rápido, sube despacio (PERFORMANCE § 2). */
  private measure(dt: number) {
    if (dt <= 0) return;
    this.frameTimes[this.frameIdx] = dt;
    this.frameIdx = (this.frameIdx + 1) % 60;
    this.frameCount = Math.min(this.frameCount + 1, 60);
    if (this.frameCount < 60) return;
    let sum = 0;
    for (let i = 0; i < 60; i++) sum += this.frameTimes[i];
    const fps = 60 / sum;
    const now = performance.now();
    const limits = [40, 34, 28];
    if (this.tier < 3 && fps < limits[this.tier]) {
      if (!this.lowSince) this.lowSince = now;
      if (now - this.lowSince > 1000) {
        this.setTier(this.tier + 1);
        this.lowSince = 0;
        this.frameCount = 0;
      }
    } else this.lowSince = 0;
    if (this.tier > 0 && fps > 52) {
      if (!this.highSince) this.highSince = now;
      if (now - this.highSince > 3000) {
        this.setTier(this.tier - 1);
        this.highSince = 0;
        this.frameCount = 0;
      }
    } else this.highSince = 0;
  }

  private setTier(tier: number) {
    this.tier = tier;
    // 1: pixelRatio 1,25 · 2: sin bloom · 3: sin MSAA ni sombras, conducto estático.
    // El entorno PMREM no se quita nunca: sin entorno no hay metal.
    this.renderer.setPixelRatio(tier >= 1 ? Math.min(1.25, this.maxDpr) : this.maxDpr);
    this.composer?.setPixelRatio(this.renderer.getPixelRatio());
    this.composer?.setSize(this.width, this.height);
    if (this.bloom) this.bloom.enabled = tier < 2;
    const samples = tier >= 3 || this.mobile ? 0 : 4;
    if (this.composer && this.composer.renderTarget1.samples !== samples) {
      this.composer.renderTarget1.samples = samples;
      this.composer.renderTarget2.samples = samples;
      this.composer.renderTarget1.dispose();
      this.composer.renderTarget2.dispose();
    }
    this.renderer.shadowMap.enabled = tier < 3;
    if (this.key) this.key.castShadow = tier < 3;
    this.ev.onQualityLow?.(tier >= 3);
  }
}

export { easeOutCubic };
