# Contadores y barras

Las cifras cuentan desde cero y las barras se llenan desde cero. Rápido, una sola vez, y sin que nada se mueva de sitio mientras ocurre.

---

## 1. Contadores de cifra

### Comportamiento

| Propiedad | Valor |
|---|---|
| Duración base | **750 ms** |
| Con 4 o más dígitos significativos | 900 ms |
| Tope | 1100 ms |
| Curva | `expoOut` — `cubic-bezier(0.16, 1, 0.3, 1)` |
| Disparo | Al entrar el elemento un 25 % en pantalla |
| Repetición | Ninguna. Cuenta una vez y se olvida |
| Retardo | 120 ms después de que haya aparecido su bloque |

La curva `expoOut` es la que da la sensación de velocidad: la cifra sube muy rápido al principio y frena mucho al final, de modo que se lee el valor definitivo durante la mitad del tiempo. Con una curva lineal, 750 ms se perciben lentos.

### El valor final ya está en el DOM

Esto no es opcional:

```html
<span class="count tnum" data-count-to="548420" data-count-format="currency">548.420 €</span>
```

El elemento **se renderiza con su valor final**. El script lo lee, lo guarda, pone el cero y anima hasta volver a él. Si no hay JavaScript, si falla, o si un buscador lo rastrea, lo que hay es el número correcto.

### Formato

Formateado en español en cada fotograma, con `Intl.NumberFormat` creado **una vez** por formato, nunca dentro del bucle:

```ts
const fmt = {
  currency: new Intl.NumberFormat('es-ES', { style: 'currency', currency: 'EUR', maximumFractionDigits: 0 }),
  integer:  new Intl.NumberFormat('es-ES'),
  percent:  new Intl.NumberFormat('es-ES', { style: 'percent', maximumFractionDigits: 1 }),
};
```

### Cifras tabulares, obligatorio

```css
.count { font-variant-numeric: tabular-nums; }
```

Sin esto la cifra **cambia de ancho** en cada fotograma mientras cuenta, y arrastra lo que tenga al lado. Es el fallo que convierte un contador en algo barato. La regla ya existe en `../01-DIRECTION/TYPOGRAPHY.md` § 3; aquí es crítica.

Para las cifras que crecen en número de dígitos (de 0 a 548.420 pasa de 1 a 7 caracteres), además se reserva el ancho final:

```css
.count { display: inline-block; min-width: var(--count-width); }
```

con `--count-width` medido del valor final antes de empezar. Si no, el bloque entero se ensancha durante la cuenta.

### Implementación

Un **único** bucle para todos los contadores de la página:

```ts
const items: { el: HTMLElement; to: number; from: number; t0: number; dur: number; fmt: Intl.NumberFormat }[] = [];

function tick(now: number) {
  for (let i = items.length - 1; i >= 0; i--) {
    const it = items[i];
    const k = Math.min((now - it.t0) / it.dur, 1);
    const e = 1 - Math.pow(1 - k, 4);                  // aproximación de expoOut
    it.el.textContent = it.fmt.format(it.from + (it.to - it.from) * e);
    if (k === 1) items.splice(i, 1);                   // se retira al terminar
  }
  if (items.length) requestAnimationFrame(tick);
}
```

Cuando no queda ningún contador activo, el bucle se detiene solo. **Nunca un `requestAnimationFrame` por contador.**

### Accesibilidad

- Sin `aria-live`. Una cifra anunciada veinte veces mientras cuenta es ruido insoportable con lector de pantalla.
- El valor en reposo, antes y después, es el real.
- Con movimiento reducido, el contador no se registra: la cifra se queda como está.

---

## 2. Barras de llenado

### Comportamiento

| Propiedad | Valor |
|---|---|
| Duración | **900 ms** |
| Curva | `standard` — `cubic-bezier(0.2, 0, 0, 1)` |
| Disparo | Igual que los contadores: 25 % en pantalla, 120 ms tras la aparición |
| Escalonado | 80 ms entre barras de un mismo grupo, tope de seis |
| Repetición | Ninguna |

### Con `scaleX`, no con `width`

```css
.bar__fill {
  transform: scaleX(0);
  transform-origin: left center;
  transition: transform 900ms cubic-bezier(0.2, 0, 0, 1);
}
.bar.is-in .bar__fill { transform: scaleX(var(--value)); }   /* 0..1 */
```

`transform` lo resuelve el compositor y no cuesta nada. `width` dispara maquetación en cada fotograma de cada barra, y con seis barras a la vez se nota.

El redondeo del extremo se mantiene con un contenedor que recorta:

```css
.bar       { overflow: hidden; border-radius: 999px; background: rgba(255,255,255,0.08); height: 8px; }
.bar__fill { height: 100%; background: var(--brand); border-radius: 999px; }
```

`scaleX` deforma el redondeo del relleno, por eso el radio lo pone el contenedor y el relleno va recortado dentro.

### Cuando la barra lleva cifra

La cifra del extremo es un contador normal y **comparte la duración de la barra**, 900 ms, no 750: si la cifra llega antes que la barra, el conjunto se ve descoordinado.

### Accesibilidad

```html
<div class="bar" role="progressbar" aria-valuenow="68" aria-valuemin="0" aria-valuemax="100" aria-label="Progreso">
```

`aria-valuenow` lleva el valor **final** desde el primer momento, no el animado.

El porcentaje aparece siempre también en texto. Una barra sin número no es un dato.

---

## 3. Disparo compartido

Contadores y barras usan el **mismo** observador que las apariciones, con otro umbral:

```ts
const dataIO = new IntersectionObserver(onEnter, { threshold: 0.25 });
```

Dos observadores en toda la página: uno para apariciones al 12 % y otro para datos al 25 %. Ni uno más.

El 25 % es a propósito más tardío: una cifra que empieza a contar cuando aún está medio fuera de pantalla se pierde.

---

## 4. Reglas

1. El valor final está en el DOM desde el servidor. La animación lo sustituye, no lo crea.
2. `tabular-nums` y ancho reservado, siempre.
3. Un bucle para todos los contadores, que se detiene al acabar.
4. Barras con `scaleX`, nunca con `width`.
5. Una sola vez. Nada vuelve a contar al subir el scroll.
6. Nada cuenta durante más de 1100 ms.
7. Con movimiento reducido, cifras y barras aparecen en su valor final.
8. Ninguna cifra inventada: si no hay dato real, no hay contador. Ver `../03-PAGE/COPY.md`.
