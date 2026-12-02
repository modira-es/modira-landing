# Guion de cámara

El scroll no mueve la cámara directamente: alimenta una **lista de marcas**. El motor interpola entre las dos marcas que rodean la posición actual y después suaviza hacia ese resultado cada fotograma.

---

## 1. Encuadrar por tamaño, no por distancia

La regla que hace que el mismo guion valga en un móvil y en un monitor.

Una marca no dice «la cámara a 340 mm». Dice **«que quepan 150 mm en pantalla»**, y el motor calcula la distancia:

```ts
function distanceFor(fitMm: number, camera: THREE.PerspectiveCamera) {
  const vFov = (camera.fov * Math.PI) / 180;
  // en pantallas apaisadas manda la altura; en verticales, el ancho
  const fov = camera.aspect >= 1
    ? vFov
    : 2 * Math.atan(Math.tan(vFov / 2) * camera.aspect);
  return (fitMm / 2) / Math.tan(fov / 2);
}
```

Así, en un móvil vertical la cámara retrocede sola para que el objeto siga cabiendo, sin una sola media query.

`fov` fijo en **32°**. Un ángulo corto comprime la perspectiva y hace que la pieza parezca fotografiada con teleobjetivo, que es como se fotografía un producto.

---

## 2. Las cinco marcas

```ts
export const cues: Cue[] = [
  { id: 'hero',    at: 0.00, shot: { fit: 150, polar: 16, azimuth: -18, offsetX:  0.18, explode: 0,    timeScale: 1,    blueprint: 0 } },
  { id: 'detalle', at: 0.22, shot: { fit:  34, polar:  4, azimuth:  26, offsetX:  0.00, explode: 0,    timeScale: 1/12, blueprint: 0 } },
  { id: 'despiece',at: 0.48, shot: { fit: 210, polar: 62, azimuth:  12, offsetX: -0.12, explode: 1,    timeScale: 1,    blueprint: 0 } },
  { id: 'orbita',  at: 0.72, shot: { fit: 180, polar: 38, azimuth: 172, offsetX:  0.00, explode: 0.35, timeScale: 1,    blueprint: 1 } },
  { id: 'final',   at: 1.00, shot: { fit: 140, polar: 12, azimuth:   0, offsetX:  0.00, explode: 0,    timeScale: 1,    blueprint: 0 } },
];
```

| Campo | Qué es |
|---|---|
| `at` | Posición de scroll normalizada, 0 a 1 |
| `fit` | Milímetros que deben caber en pantalla |
| `polar` | Grados sobre el horizonte |
| `azimuth` | Grados alrededor del eje vertical |
| `offsetX` | Desplazamiento lateral del objeto, en fracción de la anchura de pantalla. Positivo = a la derecha, deja hueco al texto |
| `explode` | 0 montado, 1 despiezado |
| `timeScale` | Multiplicador del reloj. 1/12 es cámara lenta real |
| `blueprint` | 0 metal, 1 aristas |

El `offsetX` de la portada es `+0.18` porque el titular ocupa la mitad izquierda. En el despiece es `−0.12` para dejar sitio a la columna derecha de etiquetas.

El `azimuth` de la órbita es 172°, no 180°: una vuelta exacta deja el objeto de perfil perfecto y se pierde el volumen.

---

## 3. Interpolación

```ts
function sampleCues(t: number): Shot {
  // localizar el par de marcas que rodea a t
  let i = 0;
  while (i < cues.length - 2 && t > cues[i + 1].at) i++;
  const a = cues[i], b = cues[i + 1];
  const k = THREE.MathUtils.clamp((t - a.at) / (b.at - a.at), 0, 1);
  const e = easeInOutCubic(k);
  return {
    fit:       THREE.MathUtils.lerp(a.shot.fit, b.shot.fit, e),
    polar:     THREE.MathUtils.lerp(a.shot.polar, b.shot.polar, e),
    azimuth:   lerpAngle(a.shot.azimuth, b.shot.azimuth, e),
    offsetX:   THREE.MathUtils.lerp(a.shot.offsetX, b.shot.offsetX, e),
    explode:   THREE.MathUtils.lerp(a.shot.explode, b.shot.explode, e),
    timeScale: THREE.MathUtils.lerp(a.shot.timeScale, b.shot.timeScale, e),
    blueprint: THREE.MathUtils.lerp(a.shot.blueprint, b.shot.blueprint, e),
  };
}
```

`azimuth` se interpola por el **camino más corto** (`lerpAngle`), si no la órbita de 12° a 172° puede irse por el lado largo.

## 4. Suavizado por fotograma

El resultado de las marcas es un objetivo, no la posición. Cada fotograma la cámara se acerca a ese objetivo:

```ts
const k = 1 - Math.pow(1 - 0.085, dt * 60);   // independiente de la tasa de refresco
current.lerp(target, k);
```

La corrección por `dt` es obligatoria: un `lerp(target, 0.085)` a pelo va al doble de velocidad en una pantalla de 120 Hz que en una de 60 Hz.

Ese suavizado es lo que hace que el scroll se sienta pesado y mecánico en lugar de pegado al dedo. **No sustituirlo por un scroll suavizado de librería**: eso secuestra el scroll nativo del navegador y rompe la accesibilidad.

---

## 5. De qué scroll se trata

`t` es la posición dentro del contenedor del guion, no de la página entera:

```ts
const rect = storyEl.getBoundingClientRect();
const total = storyEl.offsetHeight - window.innerHeight;
const t = THREE.MathUtils.clamp(-rect.top / total, 0, 1);
```

Se lee en el bucle de render, **no** en un escuchador de `scroll`. Un escuchador dispara a una cadencia distinta de la del render y produce un fotograma de retraso visible.

---

## 6. Movimiento propio

Además de las marcas, el objeto tiene vida propia:

| Dónde | Qué |
|---|---|
| Portada | giro continuo de 0,05 rad/s sobre Y, que se suma al `azimuth` |
| Siempre | cabeceo de ±0,8° con periodo de 7 s, para que nunca quede del todo quieto |
| Siempre | la envolvente gira con el cursor (ver `LIGHTING.md` § 2) |

El giro de la portada se detiene en cuanto `t > 0.05`: a partir de ahí manda el guion.

---

## 7. Reglas

1. **El encuadre se expresa en milímetros a cubrir**, nunca en distancia de cámara.
2. La cámara mira siempre al centro del objeto, desplazado por `offsetX`. No hay objetivo libre.
3. Las apariciones de texto se calculan desde `t`, **no** con `IntersectionObserver`: en un fotograma pesado el observador se salta el aviso y el texto no aparece nunca.
4. Entre dos marcas nunca hay más de 0,3 de diferencia en `at`: tramos más largos producen un movimiento que parece congelado.
5. Nada de scroll secuestrado, ni desplazamiento automático, ni bloqueo del scroll durante una animación.
6. En móvil, `fit` se multiplica por 1,15 en todas las marcas para compensar el formato vertical.
