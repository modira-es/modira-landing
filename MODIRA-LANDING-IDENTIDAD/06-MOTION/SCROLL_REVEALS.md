# Apariciones al hacer scroll

Cada bloque entra una vez, se queda, y no vuelve a moverse.

---

## 1. El gesto

Uno solo, en toda la página:

```css
.reveal {
  opacity: 0;
  transform: translateY(18px);
  transition: opacity 600ms cubic-bezier(0, 0, 0.2, 1),
              transform 600ms cubic-bezier(0, 0, 0.2, 1);
}
.reveal.is-in { opacity: 1; transform: none; }
```

**18 px y nada más.** Un desplazamiento mayor se lee como un salto y obliga al ojo a seguir el elemento en lugar de leerlo. No hay variantes laterales, ni escalas, ni rotaciones, ni desenfoques de entrada: un único gesto repetido es lo que hace que una página se sienta hecha por una sola mano.

## 2. Cuándo entra

Cuando el bloque ha subido un **12 %** dentro del viewport por abajo. Es decir, se dispara con el elemento ya claramente visible, no cuando asoma un píxel.

Donde se pueda, con CSS y sin JavaScript:

```css
@supports (animation-timeline: view()) {
  .reveal {
    animation: reveal-in 600ms cubic-bezier(0, 0, 0.2, 1) forwards;
    animation-timeline: view();
    animation-range: entry 12% entry 55%;
  }
}
@keyframes reveal-in {
  from { opacity: 0; transform: translateY(18px); }
  to   { opacity: 1; transform: none; }
}
```

Respaldo con un **único** `IntersectionObserver` compartido por todos los elementos de la página:

```ts
const io = new IntersectionObserver((entries) => {
  for (const e of entries) {
    if (!e.isIntersecting) continue;
    e.target.classList.add('is-in');
    io.unobserve(e.target);            // una vez y se olvida
  }
}, { threshold: 0.12, rootMargin: '0px 0px -8% 0px' });
```

`unobserve` tras disparar no es un detalle: es lo que garantiza que un bloque no se vuelva a ocultar al subir, y además libera al observador.

### La excepción de la portada

Las cinco secciones del guion 3D de la portada **no usan observador**. Sus apariciones se calculan desde la posición de scroll `t` que ya computa el motor:

```ts
const appear = smoothstep(cue.at - 0.08, cue.at - 0.02, t);
```

El motivo está en `../03-PAGE/PAGE_STRUCTURE.md` § 7: en una página con 3D, un observador se salta avisos en los fotogramas pesados y el texto a veces no llega a aparecer nunca. Es un fallo intermitente y muy caro de diagnosticar.

En el resto de páginas, que no llevan lienzo, el observador es correcto y más barato.

## 3. Escalonado

```
elemento 1 → 0 ms
elemento 2 → 60 ms
elemento 3 → 120 ms
...
elemento 6 → 300 ms
elemento 7+ → 300 ms (tope)
```

El tope importa: doce elementos escalonados a 60 ms tardan 720 ms en terminar de entrar y la página parece lenta.

```css
.reveal-group > * { transition-delay: calc(min(var(--i), 5) * 60ms); }
```

El escalonado se aplica **entre hermanos de un mismo grupo**, nunca entre secciones. Dos secciones distintas no se coordinan: cada una entra cuando le toca.

## 4. Qué entra escalonado y qué no

| Entra escalonado | Entra de una pieza |
|---|---|
| Tarjetas de una rejilla | Titular de sección |
| Etiquetas del despiece | Párrafo de entradilla |
| Elementos de una lista | Imagen o panel |
| Cifras de una fila | Botones de un grupo |

Un titular y su entradilla entran **juntos**, no escalonados: separarlos rompe la lectura de la frase.

## 5. Orden dentro de una sección

1. Antetítulo y titular, juntos
2. Entradilla, 60 ms después
3. Contenido (tarjetas, cifras, panel), escalonado
4. Botones, al final, sin escalonar entre ellos

El botón es lo último que aparece a propósito: cuando llega, el visitante ya ha leído por qué pulsarlo.

## 6. Reglas

1. **Una vez.** Nunca se revierte una aparición.
2. Un solo observador por página, compartido.
3. Solo `opacity` y `transform`.
4. El contenido es legible con JavaScript desactivado: el estado inicial `opacity: 0` se aplica **solo** si la clase raíz `js` está presente, que la añade un script en línea en el `<head>`.
5. Nada aparece con más de 300 ms de retardo acumulado.
6. Con movimiento reducido, todo está ya en su sitio desde el principio.
