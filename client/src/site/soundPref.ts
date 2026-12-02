/*
 * Preferencia de sonido de la portada (INTERACTIONS § 6). Se recuerda entre
 * visitas con localStorage, siempre dentro de try/catch.
 */
const KEY = "modira_sound_muted";
type Listener = (muted: boolean) => void;
const listeners = new Set<Listener>();
let muted: boolean | null = null;

export function isMuted(): boolean {
  if (muted === null) {
    try {
      muted = localStorage.getItem(KEY) === "1";
    } catch {
      muted = false;
    }
  }
  return muted;
}

export function setMuted(v: boolean) {
  muted = v;
  try {
    localStorage.setItem(KEY, v ? "1" : "0");
  } catch {
    /* almacenamiento no disponible: la preferencia dura la visita */
  }
  listeners.forEach((fn) => fn(v));
}

export function onMutedChange(fn: Listener) {
  listeners.add(fn);
  return () => {
    listeners.delete(fn);
  };
}
