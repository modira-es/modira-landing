# Accesibilidad

Una página con 3D no tiene ninguna excusa para ser inaccesible: el 3D es la capa de debajo, el contenido está en HTML.

Objetivo: **WCAG 2.2 AA**.

---

## 1. La página funciona sin el lienzo

Es la regla de la que dependen todas las demás. Con el lienzo apagado, la página sigue siendo una landing completa y legible: titulares, párrafos, etiquetas y botones están en el DOM.

El lienzo no se renderiza cuando:

- El navegador no soporta WebGL
- La creación del contexto falla
- El usuario pide movimiento reducido (§ 2)
- `navigator.hardwareConcurrency <= 2` y el dispositivo es táctil

En su lugar se muestra el símbolo en SVG, estático, con el mismo tratamiento de acero del tablero de dirección. La página pierde el espectáculo y no pierde nada más.

```tsx
<canvas aria-hidden="true" />   {/* el lienzo nunca es contenido */}
```

El lienzo lleva `aria-hidden="true"` y `pointer-events: none`. Nunca contiene texto.

---

## 2. Movimiento reducido

```css
@media (prefers-reduced-motion: reduce) {
  *, *::before, *::after {
    animation-duration: 0.01ms !important;
    transition-duration: 0.01ms !important;
    scroll-behavior: auto !important;
  }
}
```

En el 3D:

| Qué | Con movimiento reducido |
|---|---|
| Cámara dirigida por scroll | **Desactivada.** Una sola toma fija, la de la marca `hero` |
| Giro continuo y cabeceo | Desactivados |
| Rotación con cursor e inclinación | Desactivadas |
| Mantener pulsado | Una sola pulsación monta el objeto, sin animación |
| Pulso azul | Aparece y desaparece con opacidad, sin recorrido |
| Grano animado | Fijo |
| Apariciones de texto | Solo opacidad, sin desplazamiento |

Lo correcto aquí **no** es apagar el lienzo: es dejar el objeto quieto y bien iluminado. Quien pide movimiento reducido quiere que nada se mueva, no quedarse sin la imagen.

---

## 3. Contraste

Todos los valores calculados sobre `ground.base` `#050E1F`. Tabla completa en `../01-DIRECTION/COLOR_PALETTE.md`.

| Combinación | Ratio | Nivel |
|---|---|---|
| `text.primary` sobre fondo | 17,96 : 1 | AAA |
| `text.secondary` sobre fondo | 9,87 : 1 | AAA |
| `text.muted` sobre fondo | 6,34 : 1 | AA |
| `text.ink` sobre cobre | 8,18 : 1 | AAA |
| `accent.brandText` sobre fondo | 6,40 : 1 | AA |
| `accent.brandText` sobre panel | 5,78 : 1 | AA |
| `accent.copper` sobre fondo | 8,18 : 1 | AAA |
| `text.faint` sobre fondo | 3,56 : 1 | **solo ≥ 18 px en negrita** |

Prohibido: blanco sobre cobre (2,36 : 1) y `text.faint` en texto corrido.

**Un resplandor nunca va debajo de un texto.** Sube la luminancia del fondo y tira por tierra el contraste calculado. Los resplandores van en zonas vacías o detrás del objeto.

---

## 4. Teclado

- Todo lo interactivo es `<button>` o `<a href>` real y se alcanza con Tab.
- El aviso de mantener pulsado es un `<button>`: `Espacio` o `Intro` mantenidos hacen lo mismo que el dedo.
- El conmutador de modo plano es `<button role="switch" aria-checked>`.
- Orden de tabulación igual al orden visual. Nada de `tabindex` positivos.
- Enlace de salto al contenido como primer elemento enfocable.
- El scroll no se secuestra: `Inicio`, `Fin`, `AvPág` y `RePág` funcionan.

### Foco

```css
:focus-visible {
  outline: none;
  box-shadow: 0 0 0 3px rgba(224, 154, 79, 0.55);
  border-radius: 8px;
}
```

Cobre al 55 % sobre el fondo oscuro, muy por encima del 3:1 exigido. Visible sobre cualquier superficie de la página, incluido el relleno cobre de un botón.

---

## 5. Semántica

| Elemento | Obligatorio |
|---|---|
| Títulos | Un solo `<h1>`, el de la portada. Un `<h2>` por sección, sin saltos |
| Secciones | `<section aria-labelledby="...">` apuntando a su `<h2>` |
| Navegación | `<nav aria-label>` distinto en cabecera y pie |
| Botones | `<button type="button">`, nunca un `div` con `onClick` |
| Etiquetas del despiece | Lista `<ul>` real, no texto dibujado |
| Lienzo | `aria-hidden="true"` |
| Iconos | `aria-hidden="true"` si acompañan texto; `aria-label` si van solos |

### Las etiquetas del despiece

Son contenido, no decoración: **tienen que existir en el DOM siempre**, no solo cuando el guion las muestra. Se ocultan con `opacity`, nunca con `display: none` ni `visibility: hidden`, para que un lector de pantalla las encuentre y se puedan seleccionar.

En móvil se muestran como lista debajo del objeto, sin líneas guía.

---

## 6. Sonido

- Nunca suena nada sin un gesto previo del visitante.
- Botón de silencio de 44 px en la cabecera, con su estado anunciado.
- La preferencia se recuerda con `localStorage`, siempre dentro de `try/catch`.
- Ninguna información se transmite solo por sonido.

---

## 7. Áreas pulsables

Mínimo **44 × 44 px** en toda la página, en escritorio y en móvil. Separación mínima de 8 px entre dos objetivos.

---

## 8. Lista de comprobación

1. Con el lienzo apagado, ¿la página sigue entendiéndose entera?
2. Con movimiento reducido, ¿queda quieto todo y aún se ve el objeto?
3. ¿Se recorre entera con Tab y se ve siempre el foco?
4. ¿Hay algún texto por debajo de 13 px?
5. ¿Algún resplandor cae debajo de un texto?
6. ¿Las etiquetas del despiece están en el DOM aunque no se vean?
7. ¿Funciona a 320 px sin desplazamiento horizontal?
8. ¿Funciona con zoom al 200 %?
9. ¿Suena algo antes de que el visitante toque nada?
10. ¿Hay algún `div` con `onClick` que debería ser `button`?
