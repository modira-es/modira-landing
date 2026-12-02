/**
 * Dinamismo de la web (Home-html-dinamismo de Claude Design + extras).
 *
 * Cursor (solo puntero fino):
 *  - [data-tilt]       tarjeta que se inclina hacia el cursor con brillo (±7°/±9°, -4px).
 *  - [data-tilt3d]     objeto 3D del hero (tarjeta metálica): ±maxº, reposo configurable.
 *  - [data-depth]      capas del hero que se desplazan en profundidad (parallax de cursor).
 *  - .hero-bg          foco de luz que ilumina la retícula de puntos bajo el cursor.
 *  - [data-magnetic]   botón principal que se acerca levemente al cursor.
 * Scroll:
 *  - .scroll-progress  progreso de lectura.
 *  - [data-parallax]   el visual del hero sube más despacio que la página.
 *  - [data-deck]       tarjetas que salen apiladas y se reparten al entrar.
 *  - [data-prob]       problemas que pasan a "Automatizado" al cruzar el 60 % de la pantalla.
 *  - [data-method]     barra de avance del método y números que se encienden.
 *
 * prefers-reduced-motion: nada se mueve; los estados finales se muestran directamente.
 * Un único listener de puntero y uno de scroll, ambos con requestAnimationFrame.
 */

const reduced = matchMedia("(prefers-reduced-motion: reduce)");
const fine = matchMedia("(hover: hover) and (pointer: fine)");
const root = document.documentElement;

const clamp01 = (n: number) => Math.max(0, Math.min(1, n));
const clamp1 = (n: number) => Math.max(-1, Math.min(1, n));
const ease = (t: number) => 1 - Math.pow(1 - t, 3);

function init() {
  const motion = !reduced.matches;
  root.classList.toggle("motion", motion);

  /* ---------------- Scroll ---------------- */
  const progress = document.querySelector<HTMLElement>(".scroll-progress");
  const parallax = [...document.querySelectorAll<HTMLElement>("[data-parallax]")];
  const decks = [...document.querySelectorAll<HTMLElement>("[data-deck]")];
  const probs = [...document.querySelectorAll<HTMLElement>("[data-prob]")];
  const methods = [...document.querySelectorAll<HTMLElement>("[data-method]")];

  const applyScroll = () => {
    const vh = window.innerHeight || 800;
    const y = window.scrollY || 0;
    if (progress) {
      const max = document.documentElement.scrollHeight - vh;
      progress.style.setProperty("--progress", max > 0 ? (y / max).toFixed(4) : "0");
    }
    for (const el of parallax) {
      const f = Number(el.dataset.parallax) || 0.14;
      el.style.translate = motion ? `0 ${(Math.min(y, 800) * -f).toFixed(1)}px` : "";
    }
    for (const deck of decks) {
      const r = deck.getBoundingClientRect();
      // En pantallas estrechas las tarjetas van en una columna: no se apilan.
      const stackable = motion && deck.clientWidth >= 720;
      const p = stackable ? ease(clamp01((vh * 0.92 - r.top) / (vh * 0.7))) : 1;
      const k = 1 - p;
      const cx = deck.clientWidth / 2;
      const cy = deck.clientHeight / 2;
      const rot = [-7, 5, -3, 8];
      deck.querySelectorAll<HTMLElement>("[data-deck-card]").forEach((c, i) => {
        if (k < 0.001) {
          c.style.translate = c.style.rotate = c.style.scale = c.style.zIndex = "";
          return;
        }
        const dx = cx - (c.offsetLeft + c.offsetWidth / 2) + (i - 1.5) * 14;
        const dy = cy - (c.offsetTop + c.offsetHeight / 2) + i * 10;
        c.style.translate = `${(dx * k).toFixed(1)}px ${(dy * k).toFixed(1)}px`;
        c.style.rotate = `${(rot[i % 4] * k).toFixed(2)}deg`;
        c.style.scale = (1 - 0.08 * k).toFixed(3);
        c.style.zIndex = String(10 - i);
      });
    }
    for (const el of probs) {
      if (!motion || el.getBoundingClientRect().top < vh * 0.6) el.classList.add("is-done");
    }
    for (const m of methods) {
      const r = m.getBoundingClientRect();
      const p = motion ? clamp01((vh * 0.85 - r.top) / (vh * 0.5)) : 1;
      m.style.setProperty("--p", p.toFixed(3));
      const steps = (m.closest("[data-method-host]") ?? m.parentElement)?.querySelectorAll<HTMLElement>("[data-mstep]") ?? [];
      const n = Math.max(1, steps.length - 1);
      steps.forEach((el) => {
        const i = Number(el.dataset.mstep);
        el.style.color = i === 0 || p >= i / n - 0.02 ? "var(--acc-t)" : "";
      });
    }
  };
  let sraf = 0;
  const onScroll = () => {
    if (!sraf) sraf = requestAnimationFrame(() => { sraf = 0; applyScroll(); });
  };
  window.addEventListener("scroll", onScroll, { passive: true });
  window.addEventListener("resize", onScroll);
  applyScroll();

  /* ---------------- Cursor ---------------- */
  if (!motion || !fine.matches) return;

  const heroes = [...document.querySelectorAll<HTMLElement>(".hero-bg")];
  const objs = [...document.querySelectorAll<HTMLElement>("[data-tilt3d]")];
  const depths = [...document.querySelectorAll<HTMLElement>("[data-depth]")];
  const magnets = [...document.querySelectorAll<HTMLElement>("[data-magnetic]")];
  const rest = (el: HTMLElement) => el.dataset.rest ?? "rotateX(8deg) rotateY(-14deg)";
  objs.forEach((el) => (el.style.transform = rest(el)));

  let px = 0, py = 0, target: Element | null = null, raf = 0;
  let tiltEl: HTMLElement | null = null;

  const frame = () => {
    raf = 0;
    const vw = window.innerWidth, vh = window.innerHeight;

    // Tarjetas [data-tilt]
    const t = (target as Element | null)?.closest?.("[data-tilt]") as HTMLElement | null;
    if (tiltEl && tiltEl !== t) tiltEl.style.transform = "";
    tiltEl = t;
    if (t) {
      const r = t.getBoundingClientRect();
      const nx = (px - r.left) / r.width - 0.5;
      const ny = (py - r.top) / r.height - 0.5;
      t.style.transform = `perspective(1000px) rotateX(${(-ny * 7).toFixed(2)}deg) rotateY(${(nx * 9).toFixed(2)}deg) translateY(-4px)`;
      t.style.setProperty("--mx", `${((nx + 0.5) * 100).toFixed(1)}%`);
      t.style.setProperty("--my", `${((ny + 0.5) * 100).toFixed(1)}%`);
    }

    // Foco sobre la retícula del hero
    for (const h of heroes) {
      const r = h.getBoundingClientRect();
      const inside = px >= r.left && px <= r.right && py >= r.top && py <= r.bottom;
      h.classList.toggle("is-lit", inside);
      if (inside) {
        h.style.setProperty("--sx", `${(px - r.left).toFixed(0)}px`);
        h.style.setProperty("--sy", `${(py - r.top).toFixed(0)}px`);
      }
    }

    // Objetos 3D del hero: siguen al cursor en toda la pantalla mientras se ven.
    for (const el of objs) {
      const r = el.getBoundingClientRect();
      if (r.bottom < 0 || r.top > vh) continue;
      const max = Number(el.dataset.tilt3d) || 16;
      const nx = clamp1((px - (r.left + r.width / 2)) / r.width);
      const ny = clamp1((py - (r.top + r.height / 2)) / r.height);
      el.style.transform = `rotateX(${(-ny * max).toFixed(2)}deg) rotateY(${(nx * max).toFixed(2)}deg)`;
      el.style.setProperty("--mx", `${(50 + nx * 50).toFixed(1)}%`);
      el.style.setProperty("--my", `${(50 + ny * 50).toFixed(1)}%`);
    }

    // Capas en profundidad: se desplazan según la posición del cursor en la ventana.
    const cx = px / vw - 0.5, cy = py / vh - 0.5;
    for (const el of depths) {
      const d = Number(el.dataset.depth) || 10;
      el.style.translate = `${(-cx * d).toFixed(1)}px ${(-cy * d).toFixed(1)}px`;
    }

    // Botones magnéticos
    for (const m of magnets) {
      const r = m.getBoundingClientRect();
      const dx = px - (r.left + r.width / 2), dy = py - (r.top + r.height / 2);
      const near = Math.abs(dx) < r.width / 2 + 40 && Math.abs(dy) < r.height / 2 + 40;
      m.style.translate = near ? `${(dx * 0.12).toFixed(1)}px ${(dy * 0.2).toFixed(1)}px` : "";
    }
  };

  window.addEventListener(
    "pointermove",
    (e) => {
      if (e.pointerType !== "mouse") return;
      px = e.clientX; py = e.clientY; target = e.target as Element;
      if (!raf) raf = requestAnimationFrame(frame);
    },
    { passive: true },
  );
  document.addEventListener("mouseleave", () => {
    objs.forEach((el) => (el.style.transform = rest(el)));
    depths.forEach((el) => (el.style.translate = ""));
    heroes.forEach((h) => h.classList.remove("is-lit"));
    magnets.forEach((m) => (m.style.translate = ""));
    if (tiltEl) tiltEl.style.transform = "";
  });
}

init();
reduced.addEventListener("change", () => location.reload());
