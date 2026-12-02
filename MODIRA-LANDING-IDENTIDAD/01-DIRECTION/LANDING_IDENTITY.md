# Identidad de la landing

## 1. Qué es esta página

Una página que **demuestra** lo que Modira vende en lugar de describirlo. Modira automatiza procesos: la landing es un proceso automatizado funcionando delante del visitante. Siete piezas dispersas se montan solas en una pieza única, y cada pieza lleva el nombre de un módulo real del producto.

El objetivo de negocio es una conversión: **pedir un diagnóstico de automatización**. Todo lo demás está al servicio de eso.

## 2. El principio técnico

El objeto no es un vídeo ni un modelo descargado. **Es código.** Se construye con geometría procedural, se ilumina con un estudio fotográfico creado dentro de la escena, y lo dirige el scroll.

Tres consecuencias que son el argumento de venta de la propia página:

1. **Reacciona.** El cursor gira la iluminación, la inclinación del móvil la mueve, el scroll mueve la cámara, mantener pulsado monta la pieza. Un vídeo no puede hacer nada de eso.
2. **Pesa poco.** El objetivo es menos de 400 kB para la página entera. Un solo vídeo de cabecera son 20 MB.
3. **Es honesto.** El modo plano desnuda las aristas y enseña que debajo hay geometría. Es la prueba de que Modira construye cosas, no las compra hechas.

## 3. El objeto: el símbolo de Modira

No hay objeto de atrezo. El protagonista es **el propio símbolo de la marca, extruido y construido por código**.

Es la decisión más importante del proyecto y se sostiene sola:

- El símbolo ya es, por construcción, un trazo que se canaliza y termina en una base maciza. Eso es literalmente lo que hace una automatización con la actividad dispersa de una empresa.
- Está medido: el trazo es exactamente 1/10 del lado, la cúpula ocupa el 55 % de la altura, el encuentro cae al 48 %. Son proporciones reales, no inventadas para la ocasión.
- Es la marca. Cada fotograma de la página refuerza el logotipo sin repetirlo.

Medidas reales: **120 × 120 × 18 mm**, trazo de 12 mm. Ver `../02-SCENE/OBJECT_SPEC.md`.

## 4. El verbo: mantener pulsado para automatizar

Al cargar, las piezas están separadas y quietas. El visitante mantiene pulsado; un anillo de progreso se llena en 1,1 s y las piezas se montan en orden, de abajo arriba. Al completarse, un pulso azul recorre la curva y entra en la cúpula.

Es un gesto físico, de un dedo, y cambia el objeto. Además resuelve un problema técnico: los navegadores exigen una interacción del usuario antes de permitir audio y acceso al giroscopio, así que ese mismo gesto desbloquea el sonido y la inclinación.

## 5. Las siete piezas

El despiece no es decoración: es el catálogo.

| # | Pieza | Etiqueta en pantalla | `order` |
|---|---|---|---|
| 1 | Barra | Procesos dispersos | 1,00 |
| 2 | Curva | Automatización con IA | 0,84 |
| 3 | Lámina 1 | Clientes | 0,66 |
| 4 | Lámina 2 | Proyectos | 0,50 |
| 5 | Lámina 3 | Presupuestos | 0,34 |
| 6 | Lámina 4 | Facturación | 0,18 |
| 7 | Base | Balance y control | 0,00 |

Las de `order` alto salen primero al explotar y vuelven las últimas al recomponerse, de modo que la base ya está puesta cuando llega el trazo. Es la lectura correcta: primero los cimientos.

## 6. El guion en cinco tiempos

| Tiempo | Scroll | Qué pasa |
|---|---|---|
| 01 Hero | 0 % | Símbolo montado, giro lento. La promesa |
| 02 Detalle | 22 % | Primer plano del bisel, cámara lenta. «Esto no es un vídeo» |
| 03 Despiece | 48 % | Siete piezas separadas con etiquetas. El catálogo |
| 04 Órbita | 72 % | Vuelta completa y modo plano. La prueba |
| 05 Recomposición | 100 % | Se vuelve a montar, pulso azul, llamada a la acción |

Valores de cámara en `../02-SCENE/CAMERA_SCRIPT.md`.

## 7. Por qué la paleta es oscura

No es una decisión de moda. **El metal solo vale lo que refleja**, y lo que refleja es el estudio que montamos dentro de la escena. Sobre un fondo claro, un objeto metálico se ve gris y sucio; sobre una sala oscura, las luces dibujan las aristas y el objeto parece caro.

El complementario cálido —cobre `#E09A4F`, el opuesto del azul 217° en la rueda— cumple dos funciones a la vez: es el color de la luz principal del estudio que vemos reflejada en el acero, y es el color de la llamada a la acción. Al ser el único elemento cálido de una página fría, el botón es imposible de no ver, y además parece hecho de la misma luz que ilumina el objeto.

## 8. Qué se hereda y qué cambia

**Se hereda:** el símbolo · Highway Gothic Plus 30 en el logotipo · Archivo en toda la tipografía · el tono azul 217° · los grises azulados `#A8BBD6` y `#7E95BB`, que en el producto ya eran los del texto sobre marino · el trazo uniforme de 1,75 en iconos · la disciplina de no usar color decorativo.

**Cambia:** el fondo pasa a oscuro · aparece el complementario cobre · los radios suben un paso (8 / 14 / 20 en lugar de 6 / 10 / 14) · los titulares son mucho mayores · las alturas de control son 44 y 52 px, nunca 36.

## 9. Lo que esta página evita

- Vídeo de cabecera, de cualquier tipo.
- Modelos 3D descargados en `.glb` o `.gltf`.
- Más de dos resplandores por pantalla.
- Degradados en el texto o en los botones.
- Animaciones de entrada disparadas por observadores de intersección: se calculan desde la posición de scroll.
- Paralaje por paralaje. Cada movimiento tiene que contar algo.
- Testimonios, logotipos de clientes o cifras inventados. Donde no haya dato real va un marcador entre corchetes.
