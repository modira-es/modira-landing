# Rendimiento

El argumento de la página es que pesa poco y va fluida. Si no se cumple, el discurso se cae solo.

---

## 1. Presupuesto

| Concepto | Objetivo | Tope |
|---|---|---|
| Página completa, comprimida | 320 kB | 400 kB |
| three.js, con tree-shaking | 160 kB | 190 kB |
| Fuentes | 45 kB | 60 kB |
| Archivos de vídeo | 0 | 0 |
| Modelos descargados | 0 | 0 |
| Imágenes | solo el SVG del símbolo | 10 kB |
| Capa de movimiento, sin el 3D | 6 kB | 8 kB |
| Librerías de animación | 0 | 0 |
| Primera pintura con contenido | < 1,2 s en 4G | 1,8 s |
| Fotogramas | 60 fps en escritorio, 45 en móvil de gama media | 30 |

three.js se importa **por módulos**, nunca entero:

```ts
import { Scene, PerspectiveCamera, WebGLRenderer, Mesh } from 'three';
```

Un `import * as THREE` se lleva por delante el presupuesto él solo.

---

## 2. Calidad adaptativa

```ts
renderer.setPixelRatio(Math.min(devicePixelRatio, isMobile ? 1.75 : 2));
```

Un medidor de fotogramas con media móvil de 60 muestras y tres escalones. Se baja rápido y se sube despacio, con 3 s de espera, para que no oscile:

| fps medios | Acción |
|---|---|
| < 40 durante 1 s | Bajar `pixelRatio` a 1,25 |
| < 34 durante 1 s | Apagar el bloom |
| < 28 durante 1 s | Apagar MSAA y sombras |
| > 52 durante 3 s | Subir un escalón |

Lo que **nunca** se quita es el entorno PMREM. Sin entorno no hay metal, y sin metal no hay página.

---

## 3. Arranque sin tirones

El tirón al entrar en la primera sección es el fallo más visible, y pasa porque el controlador compila el shader la primera vez que se dibuja el material.

```ts
await renderer.compileAsync(scene, camera);   // detrás del indicador de carga
```

Orden de arranque:

1. Renderer, escena y cámara
2. Texturas de cepillado (canvas, inmediato)
3. Estudio y PMREM — **una sola vez**
4. SVG del símbolo, cortes y extrusión
5. `compileAsync`
6. Quitar el indicador de carga y arrancar el bucle
7. Con `requestIdleCallback`: aristas del modo plano, contexto de audio, texturas de más

El indicador de carga es el logotipo con un arco de progreso en cobre, sobre `ground.base`. Nada de barras de carga falsas: el progreso es real.

---

## 4. El bucle

```ts
function frame(now: number) {
  const dt = Math.min((now - last) / 1000, 0.05);   // tope al volver de otra pestaña
  last = now;
  const t = readScroll();          // leído aquí, no en un escuchador de scroll
  const shot = sampleCues(t);
  camera.update(shot, dt);
  time += dt * shot.timeScale;
  pose(time, shot.explode);
  composer.render();
  requestAnimationFrame(frame);
}
```

Reglas:

- **Cero asignaciones dentro del bucle.** Vectores, cuaterniones y matrices reutilizados fuera. Un `new THREE.Vector3()` por fotograma son 3600 objetos por minuto y un recolector de basura que produce tirones.
- El scroll se lee en el bucle, no en un escuchador: un escuchador va a otra cadencia y produce un fotograma de retraso visible.
- `IntersectionObserver` no se usa para nada que deba ocurrir a tiempo.
- El bucle se para con `document.hidden` y al salir el lienzo del viewport.

---

## 5. Geometría

| Qué | Valor |
|---|---|
| Triángulos del objeto | < 90 000 en total |
| `curveSegments` de la extrusión | 64 |
| `bevelSegments` | 4 |
| Mapa de sombras | 1024 × 1024 |
| Texturas | 2, de 512 px, generadas en canvas |
| Materiales | 2, compartidos por las 7 piezas |

Las geometrías se construyen **una vez**. El despiece mueve posiciones, no reconstruye nada.

---

## 6. Resplandores CSS

`filter: blur(110px)` sobre un área grande es de lo más caro que se puede pedir a una GPU móvil, y compite con el lienzo por el mismo recurso.

| | Escritorio | Móvil |
|---|---|---|
| `blur` | 110–120 px | 70 px |
| Opacidad | 0,13 / 0,16 | la mitad |
| Cantidad | 2 por pantalla | 2 por pantalla |

Van sobre su propia capa con `will-change: transform` y **nunca** se animan.

---

## 7. Medir de verdad

- **Las capturas mienten.** Un navegador sin ventana renderiza 3D a un fotograma por segundo o directamente con software. Una captura sirve para ver la composición, nunca para juzgar el movimiento ni el rendimiento.
- Se juzga en un **móvil real**, no en el simulador del navegador: el simulador usa la GPU del escritorio.
- Dispositivo de referencia: un móvil de gama media de hace tres años. Si va bien ahí, va bien en todas partes.
- Se mide con la pestaña en primer plano y la batería sin modo de ahorro: el ahorro de energía limita a 30 fps y falsea la medición.

---

## 8. Lista de comprobación

1. ¿La página comprimida baja de 400 kB?
2. ¿Hay algún `import * as THREE`?
3. ¿Se genera el PMREM más de una vez?
4. ¿Hay asignaciones dentro del bucle?
5. ¿`compileAsync` corre detrás del indicador de carga?
6. ¿Se para el bucle con la pestaña oculta?
7. ¿Se ha probado en un móvil físico, no en el simulador?
8. ¿Aguanta 45 fps en ese móvil durante el despiece, que es el tramo más caro?
