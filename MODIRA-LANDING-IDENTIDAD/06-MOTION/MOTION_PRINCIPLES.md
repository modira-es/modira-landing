# Principios de movimiento

El movimiento de esta página tiene un trabajo: **hacer visible que algo fluye y se ordena**. Es el mismo argumento que vende Modira. Nada se mueve por quedar bien.

Tres reglas por encima de todas:

1. **Sutil pero que se note.** La medida está en que el visitante perciba el movimiento sin poder describirlo. Si puede contar los efectos de una pantalla, hay demasiados.
2. **El movimiento no retrasa la lectura.** Nada tarda más de 600 ms en llegar a su sitio, y el contenido es legible desde el primer fotograma aunque la animación no llegue a correr.
3. **Barato o no está.** Toda la capa de movimiento, sin contar el 3D, cabe en 6 kB de JavaScript y no añade ninguna librería.

---

## 1. Qué se anima y qué no

| Se anima | Nunca se anima |
|---|---|
| `opacity` | `width`, `height` |
| `transform` (translate, scale) | `top`, `left`, `right`, `bottom` |
| `background-color`, `border-color`, `color` | `margin`, `padding` |
| `stroke-dashoffset`, `offset-distance` | `box-shadow` con desenfoque variable |
| `filter: blur()` fijo, solo en un elemento | `filter` animado en áreas grandes |

Una barra crece con `transform: scaleX()` y origen a la izquierda, **no** con `width`: `width` dispara maquetación en cada fotograma y es la causa habitual de que una página con animaciones se note pesada.

## 2. Duraciones

| Token | Valor | Dónde |
|---|---|---|
| `fast` | 120 ms | Cambio de color en hover |
| `base` | 200 ms | Entrada de desplegables, cambio de estado |
| `slow` | 320 ms | Modo plano, apertura de panel |
| `reveal` | 600 ms | Aparición de un bloque al entrar en pantalla |
| `count` | 750 ms | Contador de cifra |
| `bar` | 900 ms | Llenado de barra |
| `pulse` | 1200 ms | Pulso azul recorriendo la curva |

## 3. Curvas

| Token | Valor | Cuándo |
|---|---|---|
| `standard` | `cubic-bezier(0.2, 0, 0, 1)` | Por defecto. Arranca rápido y aterriza suave |
| `enter` | `cubic-bezier(0, 0, 0.2, 1)` | Algo que aparece |
| `exit` | `cubic-bezier(0.4, 0, 1, 1)` | Algo que desaparece |
| `expoOut` | `cubic-bezier(0.16, 1, 0.3, 1)` | Contadores: frena mucho al final, que es lo que da sensación de velocidad |

Nada es lineal salvo el pulso del conducto, que es un recorrido continuo y con curva se notaría el tirón en cada ciclo.

## 4. Jerarquía: tres capas

| Capa | Qué | Cómo se mueve |
|---|---|---|
| **Fondo** | Conducto de energía | Continuo, ligado al scroll. Nunca se detiene ni llama la atención |
| **Estructura** | Secciones y bloques | Aparecen una vez al entrar, y no vuelven a ocultarse |
| **Dato** | Cifras y barras | Se cargan de 0 a su valor cuando entran en pantalla, una sola vez |

Las tres pueden coincidir en pantalla, pero **nunca empiezan a la vez**: el conducto ya está en marcha, el bloque aparece, y el dato se carga 120 ms después de que su bloque haya aparecido.

## 5. Reglas que evitan los errores típicos

1. **Una aparición ocurre una vez.** Nunca se vuelve a ocultar un bloque al subir el scroll. Es el patrón que más irrita y el que más se implementa por descuido.
2. **Nada se anima dos veces.** Un contador que ya ha contado muestra su valor y se olvida.
3. **El escalonado tiene tope.** 60 ms entre hermanos, máximo seis; a partir del séptimo todos entran con el retardo del sexto. Un escalonado de doce elementos tarda casi un segundo en terminar y parece una página lenta.
4. **Nada se mueve más de 18 px.** Un desplazamiento mayor se lee como un salto.
5. **El foco no se anima.** La respuesta al teclado es instantánea; una transición de 120 ms en el anillo de foco se percibe como retraso.
6. **Un solo bucle.** Todo lo que no se pueda hacer con CSS comparte un único `requestAnimationFrame`. Nunca un bucle por componente.

## 6. Movimiento reducido

Con `prefers-reduced-motion: reduce`, todo llega instantáneamente a su estado final:

| Elemento | Comportamiento |
|---|---|
| Conducto de energía | **Visible y estático.** No desaparece: se queda dibujado con el pulso en reposo |
| Apariciones | Sin desplazamiento, sin opacidad: el bloque ya está |
| Contadores | Muestran el valor final directamente |
| Barras | Aparecen llenas |
| Botones y tarjetas | Solo cambio de color, sin escala ni desplazamiento |
| Cámara 3D | Ver `../04-QUALITY/ACCESSIBILITY.md` § 2 |

Quien pide movimiento reducido quiere que nada se mueva, **no quedarse sin contenido**. Ninguna animación puede ser la única forma de ver un dato.

## 7. Sobre las herramientas

Da igual con qué se implemente mientras el resultado cumpla estos valores y estas restricciones. Dos límites que no dependen de la herramienta:

- **No se añade ninguna librería de animación al paquete.** El presupuesto de la página son 400 kB y el 3D ya se lleva la mitad. Lo que se puede hacer con CSS se hace con CSS.
- Lo que no se puede hacer con CSS —contadores y el reparto del escalonado— son unas pocas decenas de líneas compartiendo un bucle.

Si una herramienta propone un planteamiento distinto al de estos documentos, **manda el documento**: aquí está decidido qué se mueve, cuánto y por qué.
