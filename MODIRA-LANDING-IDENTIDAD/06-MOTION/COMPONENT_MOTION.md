# Movimiento de componentes

Micromovimiento. Nada aquí dura más de 200 ms y nada se desplaza más de 3 px.

---

## 1. Botón cobre (primario)

| Estado | Qué cambia | Duración |
|---|---|---|
| Hover | fondo a `#EBAA62` · el icono de flecha avanza 3 px | 120 ms |
| Active | fondo a `#C9833A` · `scale(0.985)` | 80 ms |
| Focus | anillo de foco, **sin transición** | 0 |
| Cargando | el texto se sustituye por un arco girando de 18 px, manteniendo el ancho | — |

```css
.btn-primary { transition: background-color 120ms var(--ease-standard), transform 80ms var(--ease-standard); }
.btn-primary svg { transition: transform 120ms var(--ease-standard); }
.btn-primary:hover svg { transform: translateX(3px); }
.btn-primary:active { transform: scale(0.985); }
```

El desplazamiento de la flecha es el detalle que hace que el botón se sienta vivo sin moverse entero. 3 px: más se nota como un tic.

En un botón de 52 px, `scale(0.985)` es menos de un píxel. Esa es la intención: se percibe la presión, no se ve el cambio.

## 2. Botón secundario

| Estado | Qué cambia |
|---|---|
| Hover | fondo `rgba(255,255,255,0.06)` · borde a `rgba(255,255,255,0.28)` |
| Active | fondo `rgba(255,255,255,0.10)` · `scale(0.985)` |

Sin movimiento de icono: el secundario no compite con el primario.

## 3. Enlaces en texto

Subrayado que crece desde la izquierda, con un degradado de fondo en lugar de `border-bottom`:

```css
.link {
  background-image: linear-gradient(currentColor, currentColor);
  background-size: 0% 1px;
  background-position: 0 100%;
  background-repeat: no-repeat;
  transition: background-size 160ms var(--ease-standard), color 120ms var(--ease-standard);
}
.link:hover { background-size: 100% 1px; color: var(--brand-text-hover); }
```

`background-size` no dispara maquetación, al contrario que animar un `border` o un pseudoelemento con `width`.

## 4. Elementos de navegación

Línea de 2 px que crece **desde el centro** hacia los lados, 160 ms. El activo la lleva ya completa y no se anima.

```css
.nav-link::after {
  transform: scaleX(0);
  transform-origin: center;
  transition: transform 160ms var(--ease-standard);
}
.nav-link:hover::after { transform: scaleX(1); }
```

## 5. Tarjetas y paneles

| Estado | Qué cambia | Duración |
|---|---|---|
| Hover, si es pulsable | borde a `rgba(255,255,255,0.18)` · fondo `rgba(255,255,255,0.05)` | 160 ms |
| Active | `scale(0.995)` | 80 ms |

**Sin elevación.** Sobre fondo oscuro una sombra no se ve, así que levantar una tarjeta con `translateY` sin sombra que lo acompañe parece un fallo de maquetación. La profundidad aquí la da el borde.

Una tarjeta que no es pulsable no reacciona al puntero. Es la forma de saber qué se puede tocar.

## 6. Conmutador de modo plano

Pulgar de 18 px que se desplaza con `transform: translateX()` en 200 ms, curva `standard`, y la pista cambia de color en 120 ms. Las dos etiquetas de los lados cambian de peso, de 400 a 600, sin transición: el peso no se interpola bien y parpadea.

## 7. Anillo de mantener pulsado

Arco de 26 px que se llena con `stroke-dashoffset` durante 1100 ms, lineal. Es el único movimiento lineal de la interfaz, porque representa un tiempo transcurrido y una curva mentiría sobre el progreso.

Al soltar antes de tiempo se vacía en 300 ms con curva `exit`.

## 8. Cabecera

Se oculta al bajar y reaparece al subir, con `transform: translateY(-100%)` en 200 ms.

Umbral: no se oculta hasta pasar 120 px desde arriba, y no reaparece hasta subir 24 px seguidos. Sin esos umbrales la cabecera parpadea con cualquier microscroll de trackpad.

## 9. Panel de menú en móvil

Entra desde la derecha, `transform: translateX(100%)` → `0`, 320 ms con curva `enter`. El velo de fondo cruza la opacidad en 200 ms. Al cerrar, curva `exit` y 200 ms: salir siempre es más rápido que entrar.

## 10. Tabla de referencia

| Componente | Propiedad | Duración | Curva |
|---|---|---|---|
| Botón, color | `background-color` | 120 ms | standard |
| Botón, presión | `transform` | 80 ms | standard |
| Icono de botón | `transform` | 120 ms | standard |
| Enlace | `background-size` | 160 ms | standard |
| Navegación | `transform` | 160 ms | standard |
| Tarjeta | `border-color`, `background-color` | 160 ms | standard |
| Conmutador | `transform` | 200 ms | standard |
| Cabecera | `transform` | 200 ms | standard |
| Panel móvil, entrada | `transform` | 320 ms | enter |
| Panel móvil, salida | `transform` | 200 ms | exit |
| Anillo de pulsación | `stroke-dashoffset` | 1100 ms | lineal |
| Foco | — | 0 ms | — |

## 11. Reglas

1. **El foco nunca se anima.** La respuesta al teclado es inmediata.
2. Ningún componente se desplaza más de 3 px ni escala por debajo de 0,98.
3. Nada de elevación por sombra sobre fondo oscuro.
4. Ningún efecto depende solo de `:hover`: en táctil no existe. Todo estado de hover tiene su equivalente en `:focus-visible` y en `:active`.
5. Nada de transiciones sobre `all`. Se nombra cada propiedad.
6. Con movimiento reducido, solo cambios de color; sin escalas ni desplazamientos.
