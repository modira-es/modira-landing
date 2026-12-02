# MODIRA-LANDING

Especificación de la **landing pública de Modira**: una página con un objeto 3D que se renderiza en vivo en el dispositivo del visitante, sin archivos de vídeo ni modelos descargados, dirigido por el scroll.

Es un documento **independiente** de `MODIRA-DESIGN`. La landing y el producto comparten marca, tipografía y tono de azul, pero no comparten paleta ni densidad: el producto es claro, plano y denso porque sirve para trabajar; la landing es oscura y espaciosa porque sirve para mirar.

| | Producto (Employee / Client) | Landing |
|---|---|---|
| Documentación | `MODIRA-DESIGN/` | esta carpeta |
| Tokens | `01-BRAND/design-tokens.json` | `01-DIRECTION/landing-tokens.json` |
| Fondo | claro `#F4F6FA` | oscuro `#050E1F` |
| Acento | ninguno decorativo | cobre `#E09A4F` |
| Tipografía | Archivo | Archivo |
| Símbolo | plano, un color | extruido en acero, iluminado |

**No mezclar los dos conjuntos de tokens.** Un botón cobre no aparece nunca dentro del CRM, y el `#F4F6FA` del producto no aparece nunca en la landing.

---

## Orden de lectura

| # | Archivo | Qué resuelve |
|---|---|---|
| 1 | `01-DIRECTION/LANDING_IDENTITY.md` | Qué es esta página, qué objeto protagoniza y por qué |
| 2 | `01-DIRECTION/landing-tokens.json` | Todos los valores |
| 3 | `01-DIRECTION/COLOR_PALETTE.md` | Dónde va cada color y qué está prohibido |
| 4 | `01-DIRECTION/TYPOGRAPHY.md` | Escala de la landing |
| 5 | `05-IMPLEMENTATION/IMPLEMENTATION_GUIDE.md` | Stack, estructura de archivos, orden de trabajo |
| 6 | `02-SCENE/OBJECT_SPEC.md` | Geometría del objeto: piezas, medidas reales, receta de construcción |
| 7 | `02-SCENE/MATERIALS.md` | Materiales, acabados y el pulso de activación |
| 8 | `02-SCENE/LIGHTING.md` | El estudio dentro de la escena |
| 9 | `02-SCENE/CAMERA_SCRIPT.md` | Las cinco marcas de scroll y cómo se encuadra |
| 10 | `03-PAGE/PAGE_STRUCTURE.md` | Secciones, DOM y maquetación |
| 11 | `03-PAGE/COPY.md` | Todos los textos |
| 12 | `03-PAGE/INTERACTIONS.md` | Mantener pulsado, cursor, inclinación, modo plano, sonido |
| 13 | `06-MOTION/MOTION_PRINCIPLES.md` | Qué se mueve, cuánto y con qué curva |
| 14 | `06-MOTION/ENERGY_FLOW.md` | El conducto de energía del fondo, en todas las páginas |
| 15 | `06-MOTION/SCROLL_REVEALS.md` | Apariciones de bloques al entrar en pantalla |
| 16 | `06-MOTION/COUNTERS_AND_BARS.md` | Contadores de cifra y barras de llenado |
| 17 | `06-MOTION/COMPONENT_MOTION.md` | Micromovimiento de botones, enlaces y tarjetas |
| 18 | `04-QUALITY/PERFORMANCE.md` | Presupuesto, calidad adaptativa |
| 19 | `04-QUALITY/ACCESSIBILITY.md` | Movimiento reducido, alternativa sin WebGL, contraste |
| 20 | `05-IMPLEMENTATION/CLAUDE_CODE_BRIEF.md` | El encargo resumido, para empezar |

---

## Estructura

```
MODIRA-LANDING/
├── README.md
├── 01-DIRECTION/   identidad, color, tipografía, landing-tokens.json
├── 02-SCENE/       objeto, materiales, iluminación, cámara, modira-symbol.svg
├── 03-PAGE/        estructura, textos, interacciones
├── 04-QUALITY/     rendimiento, accesibilidad
├── 05-IMPLEMENTATION/  guía y encargo
└── 06-MOTION/      conducto de energía, apariciones, contadores, componentes
```

---

## Referencia visual

Lienzo de diseño, fila **07 · Landing**: <https://claude.ai/artifact/DCT4CnPpaaAcCCPYJn4jek>

- `#artboard-Landing-Direccion` — paleta, objeto, verbo, qué se hereda del producto
- `#artboard-Landing-Hero` — la sección de entrada
- `#artboard-Landing-Guion` — las cinco marcas de scroll con sus valores de cámara
- `#artboard-Landing-Secciones` — el resto de la página

Los tableros son maquetas estáticas: el objeto aparece como una imagen plana porque un artboard no renderiza 3D. **El aspecto final lo define esta documentación, no la maqueta.**

---

## Convenciones

- **`DERIVADO`** — valor deducido del sistema, no medido sobre un diseño aprobado. Es vinculante igual.
- Medidas de página en píxeles CSS. Medidas de escena en milímetros, con 1 unidad de escena = 1 mm.
- Donde falte un dato real del negocio aparece un marcador entre corchetes, por ejemplo `[Nº DE CLIENTES]`. **No inventar esos valores.**
