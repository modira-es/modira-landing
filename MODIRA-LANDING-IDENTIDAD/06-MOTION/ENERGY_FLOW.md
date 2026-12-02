# Flujo de energía

El fondo de todas las páginas lleva un **conducto**: una línea fina y tenue que recorre la página de arriba abajo, con un pulso de luz que avanza con el scroll y va encendiendo las zonas por las que pasa.

No es un adorno. Es el símbolo de Modira desenrollado: un trazo que canaliza y ordena. La página entera es la misma idea que el logotipo, estirada.

---

## 1. Qué se ve

| Elemento | Descripción |
|---|---|
| **Conducto** | Trazo de 1,5 px, `rgba(255,255,255,0.07)`, que baja serpenteando por el margen izquierdo y se curva hacia el centro a la altura de cada sección |
| **Estela** | El tramo ya recorrido queda teñido en `rgba(46,124,246,0.22)`: se ve por dónde has pasado |
| **Pulso** | Un punto de luz difusa de 160 px en `accent.brand`, que viaja por el conducto siguiendo el scroll |
| **Nodos** | Un anillo de 10 px en cada sección, donde el conducto la roza. Apagado en `line.base`; al pasar el pulso se enciende 500 ms y se queda tenue en azul |

El pulso **no adelanta ni persigue** al scroll: su posición es el scroll. Lo que suaviza es el desfase, con un `lerp` de 0,12, para que el movimiento tenga algo de inercia y no vaya pegado al dedo.

---

## 2. Geometría

El conducto es un `<svg>` de posición fija, a pantalla completa, detrás del contenido.

```
z-index:  0  lienzo 3D (solo la portada)
          1  conducto de energía
         10  contenido
         50  cabecera
```

El trazado se genera a partir del número de secciones de la página. No se dibuja a mano.

```ts
function buildConduit(nodes: number, w: number, h: number): string {
  const x0 = w < 768 ? 22 : Math.min(96, w * 0.08);   // carril base
  const amp = w < 768 ? 26 : 120;                      // cuánto se abre hacia el centro
  const step = h / (nodes + 1);
  let d = `M ${x0} 0`;
  for (let i = 1; i <= nodes; i++) {
    const y = step * i;
    const bow = i % 2 ? amp : amp * 0.45;              // alterna la amplitud
    d += ` C ${x0 + bow} ${y - step * 0.45}, ${x0 + bow} ${y + step * 0.45}, ${x0} ${y + step}`;
  }
  return d;
}
```

| Pantalla | Carril | Amplitud | Grosor |
|---|---|---|---|
| ≥ 1280 px | 96 px desde el borde | 120 px | 1,5 px |
| 768–1279 px | 8 % del ancho | 80 px | 1,5 px |
| < 768 px | 22 px desde el borde | 26 px | 1 px |

En móvil la amplitud baja mucho a propósito: una curva ancha en una pantalla estrecha cruza por debajo del texto y estorba.

El `viewBox` es `0 0 <ancho> 1000` con `preserveAspectRatio="none"`, de modo que el trazado se estira a la altura de la ventana sin recalcularlo. Solo se regenera al cambiar el ancho, con un `ResizeObserver` y 150 ms de espera.

---

## 3. Cómo se mueve, sin gastar casi nada

Tres capas, de más barata a menos:

### Conducto y estela — CSS puro, cero JavaScript por fotograma

```css
.conduit__trail {
  stroke: rgba(46, 124, 246, 0.22);
  stroke-dasharray: 1;
  stroke-dashoffset: 1;
  animation: draw linear forwards;
  animation-timeline: scroll(root block);   /* animación ligada al scroll */
}
@keyframes draw { to { stroke-dashoffset: 0; } }
```

Con `animation-timeline: scroll()` el navegador lleva la animación **fuera del hilo principal**: no cuesta absolutamente nada por fotograma. Es la razón de plantear el efecto así y no con JavaScript.

`pathLength="1"` en el `<path>` para que el `dasharray` se exprese en fracciones y no haya que medir la longitud real.

### Pulso — una propiedad, sobre el trazado

```css
.conduit__pulse {
  offset-path: var(--conduit-path);   /* el mismo trazado */
  offset-distance: 0%;
  offset-rotate: 0deg;
  animation: travel linear forwards;
  animation-timeline: scroll(root block);
}
@keyframes travel { to { offset-distance: 100%; } }
```

El pulso es un `div` de 160 px con un degradado radial y `filter: blur(28px)`. Un solo elemento pequeño: aunque repinte, el área es mínima.

### Nodos — una clase, sin bucle

Cada nodo se enciende cuando el pulso lo cruza. Se resuelve con `animation-timeline: view()` sobre la sección correspondiente, no comparando posiciones cada fotograma.

---

## 4. Respaldo sin animaciones ligadas al scroll

En navegadores sin `animation-timeline`, un **único** lector de scroll compartido escribe una variable CSS:

```ts
let ticking = false;
addEventListener('scroll', () => {
  if (ticking) return;
  ticking = true;
  requestAnimationFrame(() => {
    const t = scrollY / (document.body.scrollHeight - innerHeight);
    root.style.setProperty('--scroll', String(t));
    ticking = false;
  });
}, { passive: true });
```

```css
.conduit__trail { stroke-dashoffset: calc(1 - var(--scroll)); }
.conduit__pulse { offset-distance: calc(var(--scroll) * 100%); }
```

Un escuchador, pasivo, limitado a un fotograma, escribiendo **una** variable. Todo lo demás de la página lee esa misma variable: no hay un segundo escuchador de scroll en ningún sitio.

---

## 5. Todas las páginas

El conducto es un componente del layout, no de la portada. Vive en `app/layout.tsx` y cada página declara cuántas zonas tiene:

```tsx
<ConduitLayer nodes={sections.length} />
```

| Página | Nodos |
|---|---|
| Portada | 5 |
| Automatización | 4 |
| Software | 4 |
| Plataforma | 4 |
| Casos | según los casos publicados |

El trazado **no se reinicia** entre páginas: la posición del pulso se guarda en `sessionStorage` y al entrar en una página nueva arranca desde arriba con una entrada de 400 ms. Así el conducto se lee como un único sistema que atraviesa el sitio y no como un adorno repetido.

En la portada el conducto pasa **por detrás** del lienzo 3D en la sección del hero: se le baja la opacidad al 40 % mientras `t < 0.08` para que no compita con el objeto.

---

## 6. Coste

| Concepto | Medida |
|---|---|
| Nodos del DOM | 1 `svg` + 2 `path` + 1 pulso + N anillos |
| JavaScript | ~1,4 kB: generar el trazado y el respaldo de scroll |
| Por fotograma, con `animation-timeline` | **0** en el hilo principal |
| Por fotograma, con respaldo | una escritura de variable CSS |
| Repintado | solo el pulso, 160 × 160 px |

Reglas de coste:

1. `will-change: offset-distance` **solo** en el pulso, y se retira tras 3 s sin scroll.
2. El `blur` del pulso es fijo. Un `filter` animado sobre un área grande es de lo más caro que existe.
3. En móvil, el pulso baja a 110 px y el `blur` a 18 px.
4. El conducto se oculta con `content-visibility: auto` cuando la pestaña no está visible.
5. Si el medidor de fotogramas de `../04-QUALITY/PERFORMANCE.md` § 2 baja al tercer escalón, **el pulso se apaga y el conducto se queda estático**. Es lo primero que se sacrifica después del bloom.

---

## 7. Movimiento reducido

El conducto **sigue visible**, dibujado entero y con los nodos encendidos en su estado tenue. El pulso no viaja: se queda fijo en el primer nodo, sin desenfoque animado.

No se oculta el conducto: es parte de la composición de la página, no un efecto.

---

## 8. Reglas

1. El conducto nunca pasa por encima del contenido. `pointer-events: none` y `z-index: 1`.
2. Nunca cruza por debajo de un bloque de texto en móvil: por eso la amplitud baja a 26 px.
3. El pulso es azul. **El cobre no aparece en el conducto**: el cobre significa «pulsa aquí» y un fondo no es pulsable.
4. Un solo pulso en pantalla. Nada de partículas, ni de varios puntos viajando.
5. El conducto no emite sonido ni reacciona al puntero.
6. Si el trazado no cabe sin cruzar el contenido en algún ancho, se reduce la amplitud; no se recorta el conducto.
