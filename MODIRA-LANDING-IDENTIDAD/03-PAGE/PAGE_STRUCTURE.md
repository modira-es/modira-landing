# Estructura de la página

Un lienzo fijo detrás, el contenido delante. El lienzo no se mueve nunca; lo que se mueve es la página por encima de él.

---

## 1. Esqueleto

```tsx
<main className="relative overflow-x-clip">
  <canvas className="fixed inset-0 z-0" />        {/* el mundo 3D */}

  <div className="relative z-10">                  {/* la historia */}
    <Header />
    <section id="hero" />
    <section id="detalle" />
    <section id="despiece" />
    <section id="orbita" />
    <section id="final" />
    <Footer />
  </div>
</main>
```

**`overflow-x: clip`, nunca `hidden`.** `hidden` convierte la página en un contenedor de desplazamiento propio y, a partir de ahí, cualquier `position: sticky` deja de pegarse y el cálculo de scroll del guion devuelve valores que no corresponden. Es el fallo más caro de depurar de todo el montaje, porque la página parece correcta hasta que algo no se queda fijo y no se entiende por qué.

El lienzo es `position: fixed`, no `sticky`: no hay que pensar en contenedores ni en apilamiento.

---

## 2. Las secciones

Cada sección reserva el alto que necesita su tramo del guion. El contenido va dentro de un bloque pegajoso centrado.

| Sección | Alto | Marca | Contenido |
|---|---|---|---|
| Hero | `100vh`, mínimo 720 px | `hero` 0 % | Titular, entradilla, dos botones, aviso de mantener pulsado |
| Detalle | `180vh` | `detalle` 22 % | Titular, párrafo, tres cifras |
| Despiece | `220vh` | `despiece` 48 % | Titular y las siete etiquetas en dos columnas |
| Órbita | `140vh` | `orbita` 72 % | Franja con el conmutador de modo plano |
| Final | `160vh` | `final` 100 % | Titular, entradilla, dos botones |
| Pie | automático | — | Navegación y legales |

Los altos en `vh` son lo que da espacio al scroll para mover la cámara. Una sección de `100vh` con una marca a cada extremo da un movimiento brusco; `180vh` o más da un desplazamiento que se lee.

```css
.section { min-height: 180vh; }
.section__sticky {
  position: sticky;
  top: 0;
  min-height: 100vh;
  display: flex;
  align-items: center;
}
```

---

## 3. Contenedor

```css
.container {
  max-width: 1240px;
  margin: 0 auto;
  padding-inline: 32px;
}
@media (max-width: 767px) { .container { padding-inline: 20px; } }
```

El párrafo dentro del contenedor no pasa de **580 px**, unos 70 caracteres.

---

## 4. Cabecera

72 px de alto, borde inferior `line.subtle`, **no pegajosa**: desaparece al bajar y vuelve a verse al llegar al pie. Una cabecera fija sobre un lienzo 3D roba altura justo donde hace falta.

Contenido: logotipo a la izquierda, navegación en el centro, «Acceder» (secundario) y «Hablemos» (cobre) a la derecha. Todos los controles a 44 px.

Por debajo de 768 px: logotipo, botón cobre y un botón de menú de 44 px que abre un panel a pantalla completa.

---

## 5. El hero

Dos columnas con `flex-wrap`:

```css
.hero { display: flex; flex-wrap: wrap; gap: 48px; align-items: center; }
.hero__copy   { flex: 999 1 440px; min-width: 0; }
.hero__object { flex: 1 1 380px; min-width: 0; }
```

La columna del objeto está **vacía**: solo reserva el hueco donde el lienzo de detrás dibuja la pieza. Dentro lleva los dos aros decorativos y el aviso de mantener pulsado, que sí son HTML.

Por debajo de 768 px las columnas se apilan, el objeto queda arriba con 320 px de alto y el texto debajo.

---

## 6. Etiquetas del despiece

Las etiquetas son HTML, no textura: tienen que ser seleccionables y legibles por un lector de pantalla.

Cada fotograma se proyecta el centro de cada pieza a coordenadas de pantalla y se reparten las etiquetas en **dos columnas limpias**, no pegadas a la pieza:

```ts
const v = part.mesh.getWorldPosition(new THREE.Vector3()).project(camera);
const x = (v.x * 0.5 + 0.5) * width;
const y = (-v.y * 0.5 + 0.5) * height;
```

Las piezas con `x` por debajo de la mitad van a la columna izquierda, el resto a la derecha. Dentro de cada columna se ordenan por `y` y se separan un mínimo de 56 px empujándolas, de modo que nunca se solapan. Una línea guía de 1 px `line.strong` une la etiqueta con su pieza.

Las etiquetas solo existen entre `t` 0,40 y 0,60, y entran y salen con opacidad en 320 ms.

---

## 7. Apariciones de texto

Se calculan desde `t`, no con `IntersectionObserver`.

```ts
const appear = smoothstep(cue.at - 0.08, cue.at - 0.02, t);
el.style.opacity = String(appear);
el.style.transform = `translateY(${(1 - appear) * 18}px)`;
```

Un observador se salta avisos en fotogramas pesados, que es justo lo que pasa en una página con 3D, y el resultado es un texto que a veces no aparece. Es un fallo intermitente y muy difícil de reproducir.

---

## 8. Responsive

| | ≥ 1280 px | 768–1279 px | < 768 px |
|---|---|---|---|
| Contenedor | 1240 px | fluido, 32 px | fluido, 20 px |
| Titular de portada | 60 px, con salto manual | 48 px, sin salto | 38 px |
| Hero | dos columnas | dos columnas | apilado, objeto arriba |
| Etiquetas del despiece | dos columnas con guías | dos columnas | lista debajo del objeto, sin guías |
| Relleno de sección | 96 px | 72 px | 56 px |
| Resplandores | `blur` 110–120 px | igual | `blur` 70 px, mitad de opacidad |
| `fit` de cámara | según marca | según marca | × 1,15 |
| Controles | 44 / 52 px | 44 / 52 px | 44 / 52 px, botones a ancho completo |

Se prueba a **320 px** de ancho. Sin desplazamiento horizontal de página en ningún ancho.

---

## 9. Reglas

1. `overflow-x: clip` en el envoltorio. Nunca `hidden`.
2. El lienzo es `fixed`, nunca `sticky`, y nunca lleva eventos de puntero: `pointer-events: none`.
3. Todo el texto es HTML. Nada de texto dibujado en el lienzo.
4. Cada sección reserva alto de sobra: el movimiento necesita recorrido.
5. Las apariciones se calculan desde `t`.
6. Un solo `<h1>` en la página, el de la portada.
7. El contenido tiene que leerse entero con el lienzo apagado. Ver `../04-QUALITY/ACCESSIBILITY.md`.
