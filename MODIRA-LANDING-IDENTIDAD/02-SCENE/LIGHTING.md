# Iluminación

El metal solo vale lo que refleja. Así que no se ilumina el objeto: se **construye un estudio dentro de la escena** y se cuece en el entorno.

---

## 1. El estudio

Una sala oscura con tres fuentes. Cada fuente es un plano con material emisivo; no hay ni una sola luz direccional sobre el objeto.

```ts
const studio = new THREE.Scene();
studio.background = new THREE.Color(0x050E1F);

function panel(w: number, h: number, intensity: number, pos: [number, number, number], color: number) {
  const m = new THREE.Mesh(
    new THREE.PlaneGeometry(w, h),
    new THREE.MeshBasicMaterial({ color, toneMapped: false })
  );
  m.material.color.multiplyScalar(intensity);
  m.position.set(...pos);
  m.lookAt(0, 0, 0);
  studio.add(m);
  return m;
}

panel(260, 170,  7.5, [-230,  210,  220], 0xFFD9A8);  // softbox principal, cálido
panel( 30, 400,  3.2, [ 320,   40,  130], 0x9FC4FF);  // tira de relleno, fría
panel( 26, 340,  4.0, [-120,   60, -260], 0xCFE0FF);  // tira de contorno, detrás

const pmrem = new THREE.PMREMGenerator(renderer);
scene.environment = pmrem.fromScene(studio, 0.04).texture;
```

| Fuente | Tamaño | Posición | Color | Intensidad | Qué hace |
|---|---|---|---|---|---|
| Softbox principal | 260 × 170 mm | (−230, 210, 220) | `#FFD9A8` | 7,5 | La luz grande y cálida. Es la que se ve reflejada en el bisel |
| Tira de relleno | 30 × 400 mm | (320, 40, 130) | `#9FC4FF` | 3,2 | Levanta el lado oscuro sin aplanar |
| Tira de contorno | 26 × 340 mm | (−120, 60, −260) | `#CFE0FF` | 4,0 | Dibuja la arista contra el fondo |

**El reparto cálido-frío es la identidad de la página dentro del render.** El cobre del botón y el reflejo cálido del bisel son la misma luz; el azul de marca y el relleno frío, también. Si se igualan las temperaturas, la página deja de parecer de Modira y pasa a parecer un render genérico.

La fuente principal va **fuera de eje**, arriba a la izquierda y por delante. Una luz frontal y centrada aplana cualquier metal.

---

## 2. Rotación con el cursor

El entorno gira con el puntero. Las fuentes no se mueven: se mueve el reflejo.

```ts
// pointer.x, pointer.y normalizados a [-1, 1], suavizados con lerp 0.06
scene.environmentRotation.set(pointer.y * 0.45, -pointer.x * 0.8, 0);
```

Es el gesto que convence de que la página está viva: basta mover el ratón un centímetro para que el metal cambie. Más barato que cualquier otra interacción y es lo primero que nota el visitante.

En móvil la rotación la gobierna el giroscopio, con los mismos valores y un suavizado mayor. Ver `../03-PAGE/INTERACTIONS.md` § 4.

---

## 3. Luz directa

**Una sola**, y solo para la sombra de contacto:

```ts
const key = new THREE.DirectionalLight(0xFFD9A8, 0.35);
key.position.set(-180, 260, 180);
key.castShadow = true;
key.shadow.mapSize.set(1024, 1024);
key.shadow.camera.left = -120; key.shadow.camera.right = 120;
key.shadow.camera.top = 120;  key.shadow.camera.bottom = -120;
key.shadow.bias = -0.0008;
```

Intensidad 0,35: no está para iluminar, está para que las piezas proyecten sombra unas sobre otras en el despiece y el conjunto no parezca flotando en el vacío.

El suelo es un `ShadowMaterial` con opacidad 0,35 a `y = −62`, invisible salvo por la sombra.

---

## 4. Tono y exposición

```ts
renderer.toneMapping = THREE.ACESFilmicToneMapping;
renderer.toneMappingExposure = 1.05;
renderer.outputColorSpace = THREE.SRGBColorSpace;
```

ACES es lo que impide que los reflejos del bisel se quemen a blanco puro. Sin él, la luz principal recorta y el metal pierde el modelado justo donde más se mira.

---

## 5. Cadena de postproducción

Corta, en este orden: **escena → MSAA → bloom → ACES → grano**.

| Paso | Ajuste | Por qué |
|---|---|---|
| MSAA | 4 muestras en escritorio, 0 en móvil | El bisel es una arista fina: sin suavizado, parpadea al girar |
| Bloom | umbral 0,92 · intensidad 0,35 · radio 0,4 | **Umbral alto a propósito**: solo deben florecer los destellos del canto, no la pieza entera |
| ACES | exposición 1,05 | Ver arriba |
| Grano | 0,018, animado | Rompe el bandeado del degradado del fondo oscuro, que es donde más se nota |

El umbral del bloom es el ajuste que más se equivoca. Por debajo de 0,85 el objeto entero se emborrona y parece de plástico iluminado desde dentro.

El grano es poco pero necesario: un fondo `#050E1F` a `#020814` en un panel de 8 bits produce bandas visibles, y 1,8 % de ruido las elimina.

---

## 6. Reglas

1. **Ninguna luz directa ilumina el objeto.** Todo viene del entorno. La única direccional está a 0,35 y es para la sombra.
2. El PMREM se genera **una vez**, al arrancar. Regenerarlo cada fotograma es el error de rendimiento más caro posible.
3. `toneMapped: false` en los materiales de los paneles del estudio: son fuentes de luz, no superficies que haya que exponer.
4. La sala es `#050E1F`, el mismo color que el fondo de la página. Así el objeto parece estar **en** la página y no pegado encima.
5. Si hay que ahorrar, lo primero que se quita es el bloom; lo último, el entorno. Sin entorno no hay metal.
