# Guía de implementación

---

## 1. Stack

| Pieza | Elección | Por qué |
|---|---|---|
| Framework | Next.js (App Router) | Es un sitio público: hace falta renderizado en servidor y metadatos |
| 3D | **three.js a pelo** | Una clase de motor que se controla entera. React Three Fiber añade reconciliación donde solo hace falta un bucle |
| Estilos | Tailwind con preset propio, o CSS con variables | Indiferente, mientras los valores salgan de los tokens |
| Lenguaje | TypeScript | — |
| Tipos | `@types/three` | — |

```bash
npx create-next-app@latest modira-landing --typescript --tailwind --app
cd modira-landing
npm i three
npm i -D @types/three
```

**El 3D vive fuera de React.** React pinta el HTML; una clase instanciada una sola vez en un `useEffect` posee el renderer, la escena y el bucle. No se guarda nada de three.js en el estado de React: cada cambio de estado provocaría un repintado en el peor momento.

---

## 2. Estructura de archivos

```
app/
  layout.tsx
  page.tsx                  armazón: lienzo + secciones
  globals.css               tokens como variables CSS + base

components/
  Header.tsx  Footer.tsx
  sections/   Hero.tsx  Detalle.tsx  Despiece.tsx  Orbita.tsx  Final.tsx
  ui/         Button.tsx  Eyebrow.tsx  Glow.tsx  HoldToActivate.tsx
  ExplodeLabels.tsx         etiquetas proyectadas, HTML

motion/
  ConduitLayer.tsx          el conducto de energía, en el layout
  buildConduit.ts           trazado a partir del número de zonas
  scrollVar.ts              único escuchador de scroll → variable --scroll
  reveals.ts                un IntersectionObserver para apariciones
  counters.ts               un bucle compartido para todas las cifras

scene/
  Engine.ts                 renderer, bucle, composer, calidad adaptativa
  buildObject.ts            SVG → cortes → extrusión → 7 piezas
  clipPolygon.ts            recorte por semiplano
  materials.ts              satinado, pulido, texturas de cepillado
  studio.ts                 paneles, PMREM, direccional de sombra
  cues.ts                   la lista de marcas
  cameraRig.ts              encuadre por tamaño, interpolación, suavizado
  pose.ts                   reloj, despiece, pulso
  audio.ts                  Web Audio sintetizado
  quality.ts                medidor de fps y escalones

public/
  brand/modira-symbol.svg   copiar desde MODIRA-LANDING/02-SCENE/
  fonts/Highwaygothicplus30-Modira.woff2
```

---

## 3. Orden de trabajo

No se pasa de fase con la anterior a medias.

| Fase | Qué | Cómo se sabe que está |
|---|---|---|
| 1 | Tokens en `globals.css` y preset de Tailwind | Ningún hexadecimal suelto en el código |
| 2 | Maqueta estática completa, **sin 3D** | La página se lee entera y es accesible con Tab |
| 3 | `Engine` con un cubo y el estudio | El cubo parece metal y reacciona al cursor |
| 4 | `buildObject`: SVG, cortes, extrusión | La caja envolvente mide 120 × 120 × 18 mm |
| 5 | Materiales y bisel | El canto capta una línea de luz continua al girar |
| 6 | Marcas de cámara y scroll | Las cinco tomas se encadenan sin saltos |
| 7 | Despiece, etiquetas y modo plano | Las etiquetas no se solapan a ningún ancho |
| 8 | Mantener pulsado, pulso y sonido | Funciona con teclado y con dedo |
| 9 | Conducto de energía, apariciones, contadores y barras | Sin un segundo escuchador de scroll en toda la página |
| 10 | Calidad adaptativa y postproducción | 45 fps en un móvil real durante el despiece |
| 11 | Accesibilidad y responsive | Las dos listas de `../04-QUALITY/` en verde |

**La fase 2 es la que más se salta y la que más cuesta recuperar.** Si la página no funciona sin 3D, nunca va a ser accesible: añadir la alternativa al final obliga a rehacer la maquetación.

---

## 4. Tokens como variables CSS

```css
:root {
  --ground:        #050E1F;
  --ground-deep:   #020814;
  --surface:       #0C1A30;
  --glass:         rgba(255, 255, 255, 0.03);
  --line-subtle:   rgba(255, 255, 255, 0.08);
  --line:          rgba(255, 255, 255, 0.10);
  --line-strong:   rgba(255, 255, 255, 0.18);

  --text:          #F4F7FC;
  --text-2:        #A8BBD6;
  --text-muted:    #7E95BB;
  --text-faint:    #566B8C;
  --ink:           #050E1F;

  --copper:        #E09A4F;
  --copper-hover:  #EBAA62;
  --copper-active: #C9833A;
  --brand:         #2E7CF6;
  --brand-text:    #5B93F8;

  --font-ui:       Archivo, 'Helvetica Neue', Arial, sans-serif;
  --font-wordmark: 'Modira Wordmark', Archivo, sans-serif;

  --r-sm: 6px; --r-md: 8px; --r-lg: 14px; --r-xl: 20px;
  --content: 1240px;
  --focus: 0 0 0 3px rgba(224, 154, 79, 0.55);
}

body { margin: 0; background: var(--ground); color: var(--text); font-family: var(--font-ui); }
:focus-visible { outline: none; box-shadow: var(--focus); }
```

---

## 5. El motor

```ts
export class Engine {
  constructor(canvas: HTMLCanvasElement) { /* renderer, escena, cámara, composer */ }
  async init() { /* estudio, PMREM, objeto, compileAsync */ }
  start() { /* requestAnimationFrame */ }
  stop()  { /* cancelar y liberar */ }
  setScroll(t: number) {}
  setPointer(x: number, y: number) {}
  setHold(v: number) {}
  setBlueprint(v: number) {}
}
```

Montaje desde React, una sola vez:

```tsx
useEffect(() => {
  const engine = new Engine(canvasRef.current!);
  let alive = true;
  engine.init().then(() => { if (alive) engine.start(); });
  return () => { alive = false; engine.stop(); };
}, []);
```

El array de dependencias **vacío** no es negociable. Y `stop()` tiene que liberar de verdad: `renderer.dispose()`, `geometry.dispose()`, `material.dispose()` y el PMREM. En desarrollo, el modo estricto de React monta dos veces y una fuga aquí se nota enseguida.

---

## 6. Los cinco fallos que hay que evitar desde el principio

Cuestan horas y no se ven venir:

1. **`overflow-x: hidden` en el envoltorio.** Convierte la página en un contenedor de desplazamiento propio y cualquier `position: sticky` deja de pegarse. Se usa `clip`.
2. **Apariciones de texto con `IntersectionObserver`.** Se salta avisos en fotogramas pesados y el texto a veces no aparece nunca. Se calculan desde la posición de scroll.
3. **PMREM regenerado en el bucle.** Hunde los fotogramas. Se genera una vez al arrancar.
4. **Asignaciones dentro del bucle.** `new THREE.Vector3()` por fotograma son 3600 objetos por minuto y tirones del recolector. Todo reutilizado.
5. **Juzgar por capturas.** Un navegador sin ventana renderiza 3D a un fotograma por segundo. Una captura vale para la composición, nunca para el movimiento.

Y uno más de los nuestros: **`colorSpace` en las texturas de cepillado**. Son mapas de datos, no de color: sin `NoColorSpace` el acabado sale mal y cuesta ver por qué.

---

## 7. Qué no hacer

- Cargar un `.glb` o un `.gltf`. El objeto es código.
- Poner un vídeo de cabecera «mientras tanto».
- Usar React Three Fiber para esto.
- Importar `* as THREE`.
- Secuestrar el scroll con una librería de scroll suavizado.
- Mezclar tokens del producto con los de la landing.
- Añadir una librería de animación. Ver `../06-MOTION/MOTION_PRINCIPLES.md` § 7.
- Cobre en algo que no sea pulsable o un antetítulo.
- Un tercer color de acento.
- Testimonios, logotipos o cifras que no sean reales y autorizados.

---

## 8. Antes de publicar

1. Las dos listas de comprobación de `../04-QUALITY/`.
2. Probado en un móvil físico, no en el simulador.
3. Probado con el lienzo apagado a la fuerza.
4. Probado con movimiento reducido activado en el sistema.
5. Probado a 320 px de ancho y con zoom al 200 %.
6. Todos los marcadores entre corchetes de `../03-PAGE/COPY.md` resueltos o eliminados.
7. La entrada «Casos» del menú, diseñada o quitada.
