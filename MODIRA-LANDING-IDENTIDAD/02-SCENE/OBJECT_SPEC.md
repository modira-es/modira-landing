# El objeto

El símbolo de Modira, extruido y partido en siete piezas. Construido con geometría, nunca cargado como modelo.

**Unidad de escena: 1 unidad = 1 mm.** Todas las medidas de este documento son milímetros reales. Trabajar en unidades reales mantiene las proporciones honestas y hace que los valores de cámara, bisel y separación de piezas signifiquen algo.

---

## 1. Medidas generales

| Medida | Valor | Origen |
|---|---|---|
| Ancho | 120 mm | caja 1 : 1 del símbolo |
| Alto | 120 mm | ídem |
| Profundidad de extrusión | 18 mm | decisión de diseño: 15 % del lado |
| Grosor del trazo | 12 mm | 1/10 del lado, medido en el original |
| Altura de la cúpula | 66 mm | 55 % de la altura, medido |
| Encuentro trazo-cúpula | y = +6 mm | 48 % de la altura, medido |

Origen de coordenadas en el **centro de la caja**: `x ∈ [−60, +60]`, `y ∈ [−60, +60]`, `z ∈ [−9, +9]`, con `y` hacia arriba.

---

## 2. El contorno

El contorno autoritativo es `modira-symbol.svg`, en esta misma carpeta: un único trazado cerrado, `viewBox="0 0 1000 996.2"`.

```
escala = 120 / 1000 = 0.12
x_mm =  (x_svg * 0.12) - 60
y_mm =  60 - (y_svg * 0.12)      // el SVG crece hacia abajo, la escena hacia arriba
```

Se carga con `SVGLoader` de three.js, se toma el primer `path`, se convierte a puntos con `toShapes()` o `getPoints()`, y se aplica la transformación de arriba.

**Alternativa procedural**, si se prefiere no depender del SVG: componer el contorno con campos de distancia 2D —un círculo, una cápsula y un rectángulo— unidos con una mezcla suave de radio 1,2 mm, y trazar el resultado con marching squares para obtener el polígono. Da una silueta equivalente y permite animar la forma. Es más trabajo y no aporta nada a esta página: **usar el SVG salvo que haya un motivo**.

---

## 3. Las siete piezas

Las piezas se obtienen **cortando el contorno con planos horizontales**. Nada más: siete cortes limpios, sin modelar pieza por pieza.

| # | Pieza | Desde y | Hasta y | Alto | Ancho máx. | `order` | Etiqueta |
|---|---|---|---|---|---|---|---|
| 1 | Barra | +60 | +48 | 12 mm | 120 mm | 1,00 | Procesos dispersos |
| 2 | Curva | +48 | +6 | 42 mm | ~12 mm | 0,84 | Automatización con IA |
| 3 | Lámina 1 | +6 | −5 | 11 mm | 66 mm | 0,66 | Clientes |
| 4 | Lámina 2 | −5 | −16 | 11 mm | 89 mm | 0,50 | Proyectos |
| 5 | Lámina 3 | −16 | −27 | 11 mm | 104 mm | 0,34 | Presupuestos |
| 6 | Lámina 4 | −27 | −38 | 11 mm | 113 mm | 0,18 | Facturación |
| 7 | Base | −38 | −60 | 22 mm | 120 mm | 0,00 | Balance y control |

Los anchos salen de la semielipse de la cúpula (semiejes 60 × 66) y son una comprobación: si al cortar sale otro número, el contorno está mal escalado.

### Cómo cortar

Recorte de polígono contra un semiplano, Sutherland–Hodgman, aplicado dos veces por pieza (una por el corte superior y otra por el inferior):

```ts
function clipHalfPlane(poly: Vec2[], keepAbove: boolean, y: number): Vec2[] {
  const out: Vec2[] = [];
  const inside = (p: Vec2) => (keepAbove ? p.y >= y : p.y <= y);
  for (let i = 0; i < poly.length; i++) {
    const a = poly[i], b = poly[(i + 1) % poly.length];
    const ia = inside(a), ib = inside(b);
    if (ia) out.push(a);
    if (ia !== ib) {
      const t = (y - a.y) / (b.y - a.y);
      out.push({ x: a.x + (b.x - a.x) * t, y });
    }
  }
  return out;
}
```

El contorno del símbolo es un único trazado sin agujeros, así que un recorte convexo simple basta. Tras cortar, descartar los anillos de menos de 3 puntos.

### Separación entre piezas

En reposo las piezas se tocan. Para que las aristas se lean, cada corte deja **0,25 mm** de holgura: la pieza superior sube 0,125 mm y la inferior baja otro tanto. Es casi invisible de frente y, de perfil, es lo que hace que se vea una pila y no un bloque.

---

## 4. Extrusión

```ts
new THREE.ExtrudeGeometry(shape, {
  depth: 18,
  curveSegments: 64,
  bevelEnabled: true,
  bevelThickness: 0.5,
  bevelSize: 0.6,
  bevelOffset: 0,
  bevelSegments: 4,
});
```

Después: `geometry.center()` sobre el eje Z para que la pieza quede centrada en `z = 0`, y guardar su posición original en `part.base`.

**El bisel es lo más importante de todo el modelo.** Un canto a 90° se lee como un render de CAD; 0,6 mm de bisel pulido captan una línea de luz y se lee como una pieza mecanizada. Es la diferencia entre barato y caro, y cuesta cuatro segmentos de geometría.

`curveSegments: 64` es necesario en la cúpula: con el valor por defecto la elipse se facetea y se ve a simple vista en el primer plano del tiempo 02.

---

## 5. Grupos de material

`ExtrudeGeometry` genera dos grupos: el **0** son las dos caras planas y el **1** es el contorno lateral más el bisel. Eso permite dos materiales por pieza sin trabajo extra:

```ts
mesh.material = [satin, polished];   // cara, luego canto
```

El contraste entre una cara satinada y un canto pulido es lo que hace que la pieza parezca mecanizada. Ver `MATERIALS.md`.

---

## 6. Estructura en la escena

```
scene
└── objectRoot            // gira con el scroll y con la inclinación
    ├── part_bar          // Mesh, userData: { order: 1.00, lift, label }
    ├── part_curve        //        order: 0.84
    ├── part_plate_1..4   //        order: 0.66 / 0.50 / 0.34 / 0.18
    ├── part_base         //        order: 0.00
    └── pulseRail         // banda fina para el pulso de activación
```

Cada pieza guarda:

```ts
type Part = {
  mesh: THREE.Mesh;
  base: THREE.Vector3;   // posición montada
  lift: THREE.Vector3;   // desplazamiento en despiece completo
  order: number;         // 0..1
  label: string;
};
```

### Vectores de elevación

En despiece completo (`explode = 1`) cada pieza se separa a lo largo de `lift`:

| Pieza | lift (x, y, z) mm |
|---|---|
| Barra | (0, +86, +10) |
| Curva | (−14, +54, +6) |
| Lámina 1 | (0, +34, +2) |
| Lámina 2 | (0, +20, 0) |
| Lámina 3 | (0, +9, 0) |
| Lámina 4 | (0, +2, 0) |
| Base | (0, −6, 0) |

La base baja un poco en lugar de quedarse quieta: así el conjunto se abre desde su centro y no parece que todo cuelgue de arriba.

---

## 7. Modo plano

Un solo conmutador sustituye todas las superficies por sus aristas. Se prepara al construir, no al pulsar:

```ts
const edges = new THREE.LineSegments(
  new THREE.EdgesGeometry(geometry, 18),           // umbral 18°
  new THREE.LineBasicMaterial({ color: 0x5B93F8, transparent: true })
);
```

Se añade como hijo de cada pieza, con `visible = false` y opacidad 0. La transición cruza la opacidad de las dos capas en 320 ms.

El umbral de 18° deja fuera los segmentos de la elipse y conserva el perímetro y el bisel, que es lo que hay que ver.

---

## 8. Comprobaciones

Antes de dar el objeto por bueno:

1. La caja envolvente mide 120 × 120 × 18 mm. Si no, la escala del SVG está mal.
2. El ancho de cada lámina coincide con la tabla de § 3, con un margen de 1 mm.
3. En primer plano, el canto de la cúpula no se vuelve poligonal.
4. Al rotar el objeto, el bisel capta una línea de luz continua, sin cortes.
5. Ninguna pieza deja ver el interior hueco: el contorno de cada corte tiene que estar cerrado.
