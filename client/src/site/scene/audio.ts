/*
 * Sonido sintetizado con Web Audio (03-PAGE/INTERACTIONS.md § 6).
 * Cero archivos. Nada suena sin un gesto previo del visitante; el contexto se
 * crea dentro del gesto de mantener pulsado. Volumen máximo 0,14.
 */

import { isMuted } from "../soundPref";

export class Sound {
  private ctx: AudioContext | null = null;
  private noise: AudioBuffer | null = null;
  muted = isMuted();

  /** Debe llamarse dentro de un gesto del usuario. */
  unlock() {
    if (this.ctx) {
      if (this.ctx.state === "suspended") void this.ctx.resume();
      return;
    }
    const Ctor = window.AudioContext ?? (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext;
    if (!Ctor) return;
    try {
      this.ctx = new Ctor();
      const len = Math.floor(this.ctx.sampleRate * 0.2);
      this.noise = this.ctx.createBuffer(1, len, this.ctx.sampleRate);
      const ch = this.noise.getChannelData(0);
      for (let i = 0; i < len; i++) ch[i] = Math.random() * 2 - 1;
    } catch {
      this.ctx = null;
    }
  }

  private burst(at: number, type: BiquadFilterType, freq: number, length: number, gainValue: number) {
    const ctx = this.ctx;
    if (!ctx || !this.noise || this.muted) return;
    const src = ctx.createBufferSource();
    src.buffer = this.noise;
    const filter = ctx.createBiquadFilter();
    filter.type = type;
    filter.frequency.value = freq;
    filter.Q.value = 6;
    const gain = ctx.createGain();
    const t0 = ctx.currentTime + at;
    gain.gain.setValueAtTime(Math.min(gainValue, 0.14), t0);
    gain.gain.exponentialRampToValueAtTime(0.0001, t0 + length);
    src.connect(filter).connect(gain).connect(ctx.destination);
    src.start(t0);
    src.stop(t0 + length + 0.02);
  }

  /** Encaje de una pieza: ruido filtrado, 18 ms, paso banda a 2,2 kHz. */
  click() {
    this.burst(0, "bandpass", 2200, 0.018, 0.14);
  }

  /** Montaje completado: dos ráfagas separadas 90 ms, la segunda más grave. */
  complete() {
    this.burst(0, "bandpass", 2200, 0.018, 0.14);
    this.burst(0.09, "bandpass", 1300, 0.022, 0.12);
  }

  /** Cambio a modo plano: clic corto, 8 ms, paso alto. */
  toggle() {
    this.burst(0, "highpass", 3200, 0.008, 0.1);
  }

  dispose() {
    void this.ctx?.close();
    this.ctx = null;
  }
}
