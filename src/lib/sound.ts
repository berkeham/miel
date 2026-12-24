let ctx: AudioContext | null = null;
/** Tarayıcılar ilk dokunuşa kadar sesi engeller; ilk dokunuşta açılır. */
if (typeof window !== 'undefined') window.addEventListener('pointerdown', () => { ctx ??= new AudioContext(); if (ctx.state === 'suspended') ctx.resume(); }, { passive: true });
const tunes = { order: [660, 880], ready: [880, 1175], bill: [740, 740] };
export function chime(kind: keyof typeof tunes) {
  if (!ctx || ctx.state !== 'running') return;
  tunes[kind].forEach((f, i) => { const o = ctx!.createOscillator(), g = ctx!.createGain(), t = ctx!.currentTime + i * 0.16; o.type = 'sine'; o.frequency.value = f; g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(0.28, t + 0.02); g.gain.exponentialRampToValueAtTime(0.001, t + 0.42); o.connect(g).connect(ctx!.destination); o.start(t); o.stop(t + 0.45); });
}
