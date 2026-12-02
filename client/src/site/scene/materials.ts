/*
 * Materiales del objeto (02-SCENE/MATERIALS.md).
 *
 * Todo es metal: el color solo tiñe el reflejo. Cara satinada con cepillado
 * anisotrópico generado en un canvas al arrancar (sin archivos) y canto
 * pulido. Los materiales se crean una vez y se comparten entre piezas.
 *
 * Nota sobre el mapa de anisotropía: en three.js los canales RG codifican la
 * dirección en el espacio tangente ([-1, 1]) y B la intensidad. Un mapa gris
 * uniforme (0,5) daría una dirección nula; por eso aquí el ruido de ±0,08 se
 * aplica al ángulo y a la intensidad, no a un gris.
 */
import {
  CanvasTexture,
  Color,
  LineBasicMaterial,
  MeshPhysicalMaterial,
  NoColorSpace,
  RepeatWrapping,
  Vector2,
} from "three";

function brushedTexture(kind: "linear" | "radial", size = 512) {
  const c = document.createElement("canvas");
  c.width = c.height = size;
  const ctx = c.getContext("2d")!;
  const img = ctx.createImageData(size, size);
  const data = img.data;
  // Ruido de baja amplitud estirado a lo largo de la dirección del cepillado.
  const rows = new Float32Array(size * 4);
  for (let i = 0; i < rows.length; i++) rows[i] = Math.random() * 2 - 1;
  // Centro del torneado: centro de la cúpula (abajo en el centro).
  const cx = size / 2;
  const cy = size; // uv y crece hacia arriba; el canvas, hacia abajo
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      let angle: number;
      let streak: number;
      if (kind === "linear") {
        angle = 0;
        streak = rows[y] * 0.7 + rows[(y * 7 + (x >> 6)) % rows.length] * 0.3;
      } else {
        const dx = x - cx;
        const dy = cy - y;
        const r = Math.sqrt(dx * dx + dy * dy);
        angle = Math.atan2(dy, dx) + Math.PI / 2; // tangente a los círculos
        streak = rows[Math.floor(r * 1.5) % rows.length];
      }
      const a = angle + streak * 0.08;
      const strength = 0.82 + streak * 0.08;
      const o = (y * size + x) * 4;
      data[o] = Math.round((Math.cos(a) * 0.5 + 0.5) * 255);
      data[o + 1] = Math.round((Math.sin(a) * 0.5 + 0.5) * 255);
      data[o + 2] = Math.round(Math.min(1, Math.max(0, strength)) * 255);
      data[o + 3] = 255;
    }
  }
  ctx.putImageData(img, 0, 0);
  const tex = new CanvasTexture(c);
  tex.wrapS = tex.wrapT = RepeatWrapping;
  tex.colorSpace = NoColorSpace; // mapa de datos, no de color
  // Las UV de ExtrudeGeometry están en mm: la textura cubre los 120 mm.
  tex.repeat = new Vector2(1 / 120, 1 / 120);
  tex.offset = new Vector2(0.5, 0.5);
  return tex;
}

export interface Materials {
  satin: Record<"bar" | "curve" | "plate" | "base", MeshPhysicalMaterial>;
  polished: MeshPhysicalMaterial;
  edges: LineBasicMaterial;
  all: (MeshPhysicalMaterial | LineBasicMaterial)[];
  textures: CanvasTexture[];
}

export function createMaterials(): Materials {
  const linear = brushedTexture("linear");
  const radial = brushedTexture("radial");

  const satin = (roughness: number, map: CanvasTexture) =>
    new MeshPhysicalMaterial({
      color: new Color(0xa7b4c6),
      metalness: 1,
      roughness,
      anisotropy: 0.75,
      anisotropyRotation: 0,
      anisotropyMap: map,
      envMapIntensity: 1.0,
      transparent: true, // permite cruzar con el modo plano sin recompilar
      opacity: 1,
    });

  const polished = new MeshPhysicalMaterial({
    color: new Color(0xbdc8d8),
    metalness: 1,
    roughness: 0.08,
    envMapIntensity: 1.25,
    transparent: true,
    opacity: 1,
  });

  const edges = new LineBasicMaterial({ color: 0x5b93f8, transparent: true, opacity: 0, toneMapped: false });

  const mats = {
    bar: satin(0.32, linear),
    curve: satin(0.28, linear),
    plate: satin(0.34, radial),
    base: satin(0.4, radial),
  };
  return {
    satin: mats,
    polished,
    edges,
    all: [mats.bar, mats.curve, mats.plate, mats.base, polished, edges],
    textures: [linear, radial],
  };
}
