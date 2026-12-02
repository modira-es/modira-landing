# Encargo

Resumen para arrancar. **No sustituye a los documentos**: cada punto remite al que lo desarrolla.

---

Construye la landing pública de Modira con Next.js y three.js a pelo: un lienzo fijo a pantalla completa detrás y secciones HTML normales desplazándose por delante.

**El objeto** es el símbolo de Modira, construido enteramente con geometría procedural: se carga el contorno de `public/brand/modira-symbol.svg`, se escala a 120 mm de lado, se corta con seis planos horizontales en siete piezas y cada una se extruye 18 mm con un bisel pulido de 0,6 mm. Todo en milímetros reales, 1 unidad de escena = 1 mm. → `02-SCENE/OBJECT_SPEC.md`

**Materiales:** `MeshPhysicalMaterial` con `metalness: 1`, dos por pieza, cara satinada y canto pulido, con texturas de cepillado anisotrópico generadas en un canvas al arrancar. Sin emisión, sin mapas de color, sin archivos. → `02-SCENE/MATERIALS.md`

**Iluminación:** un estudio dentro de la escena —sala oscura, un softbox principal cálido fuera de eje y dos tiras frías— cocido con `PMREMGenerator`. Ninguna luz directa ilumina el objeto; la única direccional está a 0,35 y es solo para la sombra. La envolvente gira con el cursor. → `02-SCENE/LIGHTING.md`

**Cámara:** dirigida por una lista de cinco marcas ancladas al scroll, interpoladas y suavizadas cada fotograma. El encuadre se expresa en milímetros a cubrir en pantalla, nunca en distancia, de modo que la misma marca vale en móvil y en monitor. → `02-SCENE/CAMERA_SCRIPT.md`

**Añade:** despiece escalonado con las siete etiquetas en dos columnas con líneas guía, conmutador de modo plano, gesto de mantener pulsado con anillo de progreso y sonido sintetizado con Web Audio, y postproducción corta: MSAA, bloom de umbral alto, ACES y grano. → `03-PAGE/INTERACTIONS.md`

**Paleta:** fondo `#050E1F`, texto `#F4F7FC` y `#A8BBD6`, cobre `#E09A4F` para la llamada a la acción y azul `#2E7CF6` para la luz y el pulso. Tipografía Archivo. Todos los valores en `01-DIRECTION/landing-tokens.json`. → `01-DIRECTION/COLOR_PALETTE.md`

**Movimiento:** todas las páginas llevan un conducto de energía de fondo —una línea tenue con un pulso de luz que avanza con el scroll y va encendiendo cada zona—, los bloques aparecen una vez al entrar en pantalla, las cifras cuentan desde cero y las barras se llenan desde cero. Resuelto con `animation-timeline` de CSS donde exista y, si no, con un único escuchador de scroll. Sin librerías de animación. → `06-MOTION/`

**Textos:** están todos escritos en `03-PAGE/COPY.md`. No inventes ninguno, y no rellenes los marcadores entre corchetes: si falta el dato, quita el elemento.

---

## Orden

Empieza por la **maqueta estática sin 3D**, completa y accesible. Solo después monta el motor. Si la página no funciona sin lienzo, hay que rehacer la maquetación entera más tarde.

Orden completo en `05-IMPLEMENTATION/IMPLEMENTATION_GUIDE.md` § 3.

## Cinco fallos que cuestan horas

1. `overflow-x: clip` en el envoltorio, nunca `hidden`: con `hidden` deja de funcionar cualquier `position: sticky`.
2. Las apariciones de texto se calculan desde la posición de scroll, no con `IntersectionObserver`.
3. El PMREM se genera una sola vez al arrancar, nunca en el bucle.
4. Cero asignaciones dentro del bucle de render.
5. Las capturas mienten: el movimiento y el rendimiento se juzgan en un móvil real.
6. Un solo escuchador de scroll y un solo bucle de contadores en toda la página. Nunca uno por componente.

## Cómo comprobar tu trabajo

Haz una captura de cada sección y corrige lo que se vea mal, pero **mide el rendimiento en un dispositivo real**. Las dos listas de comprobación de `04-QUALITY/` son el criterio de terminado.
