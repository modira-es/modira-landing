# Paleta de la landing

Valores canónicos en `landing-tokens.json`. Aquí, dónde va cada uno y qué está prohibido.

Todos los contrastes están calculados con la fórmula de WCAG 2.2, no estimados.

---

## 1. Fondo y superficies

| Token | HEX | Uso |
|---|---|---|
| `ground.base` | `#050E1F` | Fondo de la página. Es la sala del estudio |
| `ground.deep` | `#020814` | Pie de página y viñeta de los bordes |
| `ground.surface` | `#0C1A30` | Panel o tarjeta elevada |
| `ground.glass` | `rgba(255,255,255,0.03)` | Panel translúcido |
| `ground.glassStrong` | `rgba(255,255,255,0.06)` | Panel translúcido con más presencia |

Sobre fondo oscuro la profundidad **no se consigue con sombras**: se consigue con un borde claro de 1 px y, cuando hace falta, con un fondo translúcido. Una sombra sobre negro no se ve.

## 2. Líneas

| Token | Valor | Uso |
|---|---|---|
| `line.subtle` | `rgba(255,255,255,0.08)` | Separador entre secciones |
| `line.base` | `rgba(255,255,255,0.10)` | Borde de panel |
| `line.strong` | `rgba(255,255,255,0.18)` | Borde de botón secundario |

Siempre blanco con alfa, nunca un gris sólido: así la línea funciona igual sobre `ground.base` que sobre `ground.surface`.

## 3. Texto

| Token | HEX | Contraste sobre `#050E1F` | Uso |
|---|---|---|---|
| `text.primary` | `#F4F7FC` | 17,96 : 1 | Titulares y texto principal |
| `text.secondary` | `#A8BBD6` | 9,87 : 1 | Párrafos y entradillas |
| `text.muted` | `#7E95BB` | 6,34 : 1 | Pies, etiquetas, metadatos |
| `text.faint` | `#566B8C` | 3,56 : 1 | **Solo** numeración decorativa y texto de 18 px o mayor |
| `text.ink` | `#050E1F` | — | Texto sobre relleno cobre |

`text.secondary` y `text.muted` son exactamente los mismos valores que `onSecondary.muted` y `onSecondary.label` del producto. No es casualidad: en el producto ya eran los colores del texto sobre el marino, así que la landing y la barra lateral del CRM hablan el mismo idioma.

`text.faint` a 3,56 : 1 **no alcanza AA para texto normal**. Solo vale para cifras decorativas grandes (18 px o más en negrita, donde el umbral baja a 3:1) o para elementos no textuales.

## 4. Acentos

| Token | HEX | Uso |
|---|---|---|
| `accent.copper` | `#E09A4F` | Llamada a la acción, antetítulos de sección, luz principal del estudio |
| `accent.copperHover` | `#EBAA62` | Puntero encima |
| `accent.copperActive` | `#C9833A` | Pulsado |
| `accent.brand` | `#2E7CF6` | Resplandores, pulso de activación, luz de relleno |
| `accent.brandText` | `#5B93F8` | Enlaces dentro de texto corrido |

### El cobre

Es el complementario del azul de marca: tono 33° frente a 217°. Cumple dos papeles a la vez y por eso funciona:

1. Es el color de la **luz principal** del estudio, la que vemos reflejada en el bisel del acero.
2. Es el color de la **llamada a la acción**.

Al ser el único elemento cálido de una página fría, el botón no necesita ser grande ni parpadear: destaca solo. Y como es la misma luz que baña el objeto, no parece pegado encima de la página.

**Regla:** el cobre no se usa para nada más. Ni para texto corrido, ni para bordes, ni para iconos decorativos. Cada vez que aparece cobre en la pantalla, es algo en lo que se puede pulsar o un antetítulo que anuncia una sección.

### El azul

`accent.brand` `#2E7CF6` es el `accent` del producto, aquí promovido a protagonista. Sobre fondo oscuro da 4,89 : 1, así que **aquí sí puede ser texto**, al contrario que en el producto.

Para enlaces dentro de un párrafo se usa `accent.brandText` `#5B93F8`, que mantiene el contraste también sobre `ground.surface` (5,78 : 1).

## 5. Botones

| Variante | Reposo | Hover | Active | Contraste |
|---|---|---|---|---|
| **Primario** | fondo `#E09A4F`, texto `#050E1F` | fondo `#EBAA62` | fondo `#C9833A` | 8,18 : 1 |
| **Secundario** | sin fondo, borde 1 px `rgba(255,255,255,0.18)`, texto `#F4F7FC` | fondo `rgba(255,255,255,0.06)` | fondo `rgba(255,255,255,0.10)` | 17,96 : 1 |
| **Enlace** | texto `#5B93F8` | `#8FB4F5` + subrayado | — | 6,40 : 1 |

El botón primario lleva texto **oscuro** sobre cobre, nunca blanco: blanco sobre `#E09A4F` da 2,36 : 1 y es ilegible.

Alturas: 52 px en llamadas principales, 44 px en la cabecera y en el resto.

## 6. Resplandores

Dos por pantalla como máximo, uno cálido y uno frío, siempre detrás del contenido:

```css
/* cálido, arriba */
background: rgba(224, 154, 79, 0.13); filter: blur(110px);
/* frío, abajo a la derecha */
background: rgba(46, 124, 246, 0.16); filter: blur(120px);
```

**Nunca** debajo de un bloque de texto: un resplandor sube la luminancia del fondo y tira el contraste calculado por los suelos. Se colocan en zonas vacías o detrás del objeto.

En móvil se reduce el `blur` a 70 px y la opacidad a la mitad: un `filter: blur` grande sobre un área grande es de lo más caro que se puede pedir a una GPU móvil.

## 7. Colores del objeto

El acero no es un color plano: es un metal que refleja el estudio. El material lleva `metalness: 1` y su `color` solo **tiñe el reflejo**.

| Token | HEX | Qué es |
|---|---|---|
| `steel.tint` | `#A7B4C6` | El `color` del `MeshPhysicalMaterial` |
| `steel.highlight` | `#EAF0F8` | Parada clara del degradado en maquetas estáticas |
| `steel.mid` | `#93A7C2` | Parada media |
| `steel.core` | `#1E2C44` | Parada oscura |
| `light.key` | `#FFD9A8` | Softbox principal, cálido |
| `light.fill` | `#9FC4FF` | Tira lateral, fría |
| `light.rim` | `#CFE0FF` | Tira de contorno |

El reparto cálido-frío de las luces es lo que ata la paleta de la página al render: el cobre del CTA y el reflejo cálido del bisel son la misma luz.

## 8. Prohibido

| Qué | Por qué |
|---|---|
| Blanco sobre cobre | 2,36 : 1 |
| `text.faint` en texto corrido | 3,56 : 1 |
| Cobre en texto corrido, bordes o iconos decorativos | El cobre significa «pulsa aquí» |
| Cualquier token del producto (`#F4F6FA`, `#0B45A0`, `#06214B`…) | Son otro sistema |
| Degradados en texto o en relleno de botón | — |
| Un tercer color de acento | Dos bastan y el contraste cálido-frío es la identidad |
| Resplandor debajo de un texto | Tira el contraste |
| Verde o rojo semánticos | La landing no tiene estados de documento |
