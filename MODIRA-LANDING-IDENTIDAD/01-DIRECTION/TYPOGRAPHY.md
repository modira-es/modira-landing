# Tipografía de la landing

Misma familia que el producto: **Archivo**, variable, de Google Fonts. Lo que cambia es la escala.

```html
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Archivo:wght@400;500;600;700&display=swap">
```

El logotipo conserva Highway Gothic Plus 30, cargada localmente. Ver `MODIRA-DESIGN/01-BRAND/TYPOGRAPHY.md` § 2.

---

## 1. Escala

| Token | Escritorio | Móvil (< 768 px) | Peso | Tracking | Uso |
|---|---|---|---|---|---|
| `hero` | 60 / 64 | 38 / 42 | 600 | −0,03 em | Titular de la portada |
| `sectionXl` | 44 / 50 | 32 / 38 | 600 | −0,03 em | Titular de la sección de cierre |
| `section` | 38 / 44 | 28 / 34 | 600 | −0,025 em | Titular de sección |
| `subsection` | 19 / 26 | 17 / 24 | 600 | −0,01 em | Subtítulo dentro de sección |
| `lead` | 19 / 29 | 17 / 27 | 400 | 0 | Entradilla bajo un titular |
| `body` | 17 / 27 | 16 / 26 | 400 | 0 | Párrafo |
| `bodySm` | 15 / 23 | 15 / 23 | 400 | 0 | Texto de apoyo |
| `caption` | 13 / 20 | 13 / 20 | 400 | 0 | Pies y notas |
| `eyebrow` | 12 / 16 | 12 / 16 | 600 | 0,1 em · MAYÚS | Antetítulo de sección, en cobre |
| `label` | 12 / 16 | 12 / 16 | 600 | 0,08 em · MAYÚS | Etiquetas de pieza y de estado |
| `stat` | 28 / 32 | 24 / 28 | 600 | −0,02 em · tnum | Cifra suelta |
| `button` | 16 / 20 | 16 / 20 | 600 | 0 | Texto de botón |

Mínimo absoluto: **13 px**. Dos puntos por encima del producto, porque aquí nadie está trabajando con una tabla.

## 2. Diferencias con el producto, y por qué

| | Producto | Landing |
|---|---|---|
| Titular mayor | 32 px | 60 px |
| Cuerpo | 14 px | 17 px |
| Mínimo | 12 px | 13 px |
| Tracking del titular | −0,02 em | −0,03 em |
| Peso 700 | no se usa | disponible, solo en marca |

El tracking es más cerrado porque a 60 px el espaciado por defecto de Archivo se abre demasiado. A 38 px o menos, el valor del producto ya vale.

## 3. Reglas

1. **Un solo titular `hero` por página.** El de la sección de cierre es `sectionXl`, que es menor a propósito: la portada abre y el cierre remata, no compiten.
2. `text-wrap: pretty` en todos los titulares; `text-wrap: balance` en los centrados de dos o tres líneas.
3. El ancho máximo de un párrafo es **580 px**, unos 70 caracteres. Un párrafo a todo lo ancho de 1240 px no se lee.
4. El antetítulo (`eyebrow`) va siempre en cobre y siempre acompañado de una regla de 28 × 2 px del mismo color a su izquierda, o del número de sección.
5. Cifras con `font-variant-numeric: tabular-nums`, igual que en el producto.
6. Solo dos pesos visibles: 400 y 600. El 700 queda para el material de marca, no para la página.
7. Los saltos de línea manuales en el titular de portada (`<br>`) son parte del diseño y solo se aplican por encima de 1024 px. Por debajo, el texto fluye.

## 4. Implementación

```css
.t-hero       { font: 600 60px/64px var(--font-ui); letter-spacing: -0.03em; }
.t-section-xl { font: 600 44px/50px var(--font-ui); letter-spacing: -0.03em; }
.t-section    { font: 600 38px/44px var(--font-ui); letter-spacing: -0.025em; }
.t-lead       { font: 400 19px/29px var(--font-ui); }
.t-body       { font: 400 17px/27px var(--font-ui); }
.t-eyebrow    { font: 600 12px/16px var(--font-ui); letter-spacing: 0.1em; text-transform: uppercase; }

@media (max-width: 767px) {
  .t-hero       { font-size: 38px; line-height: 42px; }
  .t-section-xl { font-size: 32px; line-height: 38px; }
  .t-section    { font-size: 28px; line-height: 34px; }
  .t-lead       { font-size: 17px; line-height: 27px; }
}
```
