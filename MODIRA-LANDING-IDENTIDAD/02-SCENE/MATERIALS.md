# Materiales

Todo el objeto es metal. En un metal el `color` no es el color que se ve: es el **tinte del reflejo**. Lo que decide el aspecto es la rugosidad y lo que haya alrededor para reflejar.

---

## 1. Los dos materiales de cada pieza

`ExtrudeGeometry` entrega dos grupos, así que cada pieza lleva dos materiales sin trabajo extra.

### Cara satinada — grupo 0

```ts
const satin = new THREE.MeshPhysicalMaterial({
  color: 0xA7B4C6,
  metalness: 1,
  roughness: 0.32,
  anisotropy: 0.75,
  anisotropyRotation: 0,
  anisotropyMap: brushedLinear,   // generada al arrancar, § 2
  envMapIntensity: 1.0,
});
```

### Canto pulido — grupo 1

```ts
const polished = new THREE.MeshPhysicalMaterial({
  color: 0xBDC8D8,
  metalness: 1,
  roughness: 0.08,
  envMapIntensity: 1.25,
});
```

**Dos materiales por pieza: la cara plana y el canto.** Ese contraste es lo que se lee como pieza mecanizada. Con un solo material el objeto parece de plástico pintado por mucha calidad que tenga la iluminación.

### Por pieza

| Pieza | Cara | Rugosidad | Anisotropía | Nota |
|---|---|---|---|---|
| Barra | satinado lineal | 0,32 | horizontal | el cepillado sigue el eje largo |
| Curva | satinado lineal | 0,28 | sigue la curva | ligeramente más pulida: es la que capta el pulso |
| Láminas 1–4 | satinado circular | 0,34 | radial | cepillado concéntrico, como un torneado |
| Base | satinado circular | 0,40 | radial | la más mate: es el cimiento, no debe competir |

El canto es el mismo en las siete.

---

## 2. Texturas de cepillado

Se generan al arrancar, en un canvas, y no se descarga ningún archivo.

```ts
function brushedTexture(kind: 'linear' | 'radial', size = 512) {
  const c = document.createElement('canvas');
  c.width = c.height = size;
  const ctx = c.getContext('2d')!;
  ctx.fillStyle = '#808080';
  ctx.fillRect(0, 0, size, size);
  // ~4000 trazos de ruido de baja amplitud, lineales o radiales según `kind`
  // valor medio 0.5, amplitud ±0.08: la anisotropía exagera muy poco ruido
  const tex = new THREE.CanvasTexture(c);
  tex.wrapS = tex.wrapT = THREE.RepeatWrapping;
  tex.colorSpace = THREE.NoColorSpace;   // es un mapa de datos, no de color
  return tex;
}
```

Dos texturas en total: una lineal y una radial. Se comparten entre piezas; no hay una por pieza.

La amplitud importa: **±0,08 es suficiente**. La anisotropía estira los reflejos a lo largo de la dirección del ruido, así que un ruido fuerte produce un metal que parece rayado, no cepillado.

`colorSpace = NoColorSpace` es obligatorio. Si se deja el valor por defecto, three.js aplica una corrección sRGB a un mapa que no es de color y el acabado sale mal.

---

## 3. El pulso de activación

Cuando se completa el gesto de mantener pulsado, un pulso azul recorre la curva y entra en la cúpula.

No se hace con emisión en el metal —un metal con emisión deja de parecer metal—. Se hace con una **banda independiente**:

```ts
const pulse = new THREE.Mesh(
  new THREE.TubeGeometry(curvePath, 128, 0.9, 8, false),   // radio 0.9 mm
  new THREE.MeshBasicMaterial({
    color: 0x2E7CF6,
    transparent: true,
    blending: THREE.AdditiveBlending,
    depthWrite: false,
  })
);
```

`curvePath` es la línea central de la curva, 1,5 mm por delante de la cara frontal (`z = +9.75`), de modo que el pulso se ve sin atravesar el metal.

La animación recorre el parámetro con un gradiente en la opacidad: una ventana de un 18 % del recorrido viaja de principio a fin en **1,2 s**, con `easeInOutCubic`. Al llegar al final se desvanece en 300 ms.

`depthWrite: false` y mezcla aditiva son necesarios: sin ellos el pulso recorta el objeto en lugar de encenderlo.

---

## 4. Material del modo plano

```ts
new THREE.LineBasicMaterial({
  color: 0x5B93F8,
  transparent: true,
  opacity: 0,          // se cruza con la opacidad del metal
});
```

Un solo color, sin variación por pieza. El modo plano es una prueba, no un gráfico.

---

## 5. Reglas

1. **Nada de emisión en el metal.** Un metal que emite luz propia deja de leerse como metal. El brillo viene del entorno y del bloom.
2. **Nada de texturas de color.** El objeto no lleva mapa difuso, ni calcomanías, ni logotipo grabado. Es acero y punto.
3. `envMapIntensity` sube en el canto (1,25) y se queda en 1,0 en la cara. Es lo que hace que la arista cante.
4. Una rugosidad por debajo de 0,05 convierte el objeto en un espejo y deja ver que el «estudio» son cuatro paneles. 0,08 en el canto es el suelo.
5. Los materiales se crean **una sola vez** y se comparten. Siete piezas, dos materiales, no catorce.
6. `transmission`, `clearcoat` e `iridescence` no se usan: no hay vidrio ni laca en esta pieza. Añadirlos cuesta rendimiento y no cambia nada.
