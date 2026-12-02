# Interacciones

Cinco, y cada una tiene un motivo. Ninguna existe porque quede bien.

---

## 1. Mantener pulsado para automatizar

**El gesto principal.** Al cargar, las piezas están separadas y quietas: el objeto está «sin automatizar».

| Fase | Qué pasa |
|---|---|
| Pulsación | El anillo de 26 px empieza a llenarse en cobre |
| 0 → 1,1 s | `explode` baja de 1 a 0 con los retardos por pieza. Las de `order` bajo entran primero |
| Al completar | Pulso azul por la curva, 1,2 s · un chasquido · el aviso se sustituye por «Listo» |
| Si se suelta antes | El anillo se vacía en 300 ms y las piezas vuelven a separarse |

Es un gesto físico, de un dedo, y cambia el objeto. Además resuelve un problema real: los navegadores exigen una interacción antes de permitir audio y giroscopio, así que **este mismo gesto desbloquea las dos cosas**.

Accesible con teclado: el aviso es un `<button>`; `Espacio` o `Intro` mantenidos hacen lo mismo. Con `prefers-reduced-motion`, una sola pulsación monta el objeto sin animación.

### Retardo por pieza

```ts
for (const p of parts) {
  const delay = (1 - p.order) * 0.42;
  const k = ease((e - delay) / 0.58);
  p.mesh.position.copy(p.base).addScaledVector(p.lift, clamp01(k));
}
```

Con `e` el valor de `explode`. Las piezas de `order` alto salen primero al explotar y vuelven las últimas al montarse, así que la base ya está puesta cuando llega el trazo.

---

## 2. Cursor

Mueve la rotación de la envolvente, no la cámara.

```ts
scene.environmentRotation.set(pointer.y * 0.45, -pointer.x * 0.8, 0);
```

Suavizado con `lerp` de 0,06. Es la interacción más barata de la página y la primera que nota el visitante: basta mover el ratón un centímetro para que el metal cambie.

El puntero se lee a nivel de `window`, no del lienzo: el lienzo lleva `pointer-events: none`.

---

## 3. Scroll

Dirige la cámara. Todo en `../02-SCENE/CAMERA_SCRIPT.md`.

No se secuestra el scroll, no hay desplazamiento automático y no se bloquea durante ninguna animación.

---

## 4. Inclinación del móvil

Sustituye al cursor en táctil. Requiere permiso, que se pide **dentro del gesto de mantener pulsado**, nunca al cargar:

```ts
if (typeof DeviceOrientationEvent?.requestPermission === 'function') {
  const r = await DeviceOrientationEvent.requestPermission();   // dentro del gesto
  if (r === 'granted') window.addEventListener('deviceorientation', onTilt);
}
```

`beta` y `gamma` se limitan a ±25° y se suavizan con `lerp` de 0,04, más lento que el cursor porque la señal es ruidosa. Si se deniega o no existe, no pasa nada: el objeto mantiene su cabeceo propio.

---

## 5. Modo plano

Conmutador en la sección 04. Cruza la opacidad entre el metal y las aristas en 320 ms.

Es un `<button role="switch" aria-checked>` real, con etiquetas «Geometría» y «Plano» visibles a los lados. Además de responder al clic, el guion lo lleva de 0 a 1 y vuelta dentro de la sección: quien no toque nada lo ve igualmente.

Su función es argumental: demuestra que debajo hay geometría y no un vídeo. Es la prueba de que Modira construye.

---

## 6. Sonido

Sintetizado con Web Audio. **Cero archivos de audio.**

| Momento | Sonido |
|---|---|
| Encaje de pieza | Ráfaga de ruido filtrado, 18 ms, paso banda a 2,2 kHz, caída exponencial |
| Montaje completado | Dos ráfagas separadas 90 ms, la segunda más grave |
| Cambio a modo plano | Clic corto, 8 ms, paso alto |

```ts
const noise = ctx.createBufferSource();      // ruido blanco, 0.2 s
const band = ctx.createBiquadFilter();       // 'bandpass', Q 6
const gain = ctx.createGain();
gain.gain.setValueAtTime(0.14, t0);
gain.gain.exponentialRampToValueAtTime(0.0001, t0 + 0.018);
```

Volumen máximo **0,14**. Nunca suena nada sin que el visitante haya pulsado antes, y hay un botón de silencio de 44 px en la cabecera que recuerda su estado entre visitas con `localStorage`, envuelto en `try/catch`.

---

## 7. El reloj

Un solo reloj mueve todo. Nada se anima por su cuenta.

```ts
time += dt * shot.timeScale;
pose(time);                                  // todas las piezas leen el mismo reloj
if (beat !== lastBeat) { sound.tick(); lastBeat = beat; }
```

Dos consecuencias:

- **La cámara lenta es una multiplicación.** `timeScale = 1/12` en el primer plano da cámara lenta real, sin material extra.
- Nada se desincroniza. Con animaciones independientes, al cabo de un minuto cada pieza va por su lado.

`dt` se limita a 0,05 s: al volver de una pestaña en segundo plano, el primer `dt` puede valer varios segundos y el objeto daría un salto.

---

## 8. Reglas

1. Ninguna interacción es imprescindible para entender la página. Quien no toque nada, se entera igual con solo bajar.
2. Nada suena ni vibra sin un gesto previo.
3. El scroll nativo no se toca.
4. Todo lo interactivo es un elemento real (`<button>`, `<a>`) y se alcanza con Tab.
5. Con `prefers-reduced-motion`, ver `../04-QUALITY/ACCESSIBILITY.md` § 2.
6. Ninguna interacción depende de hover: en táctil no existe.
