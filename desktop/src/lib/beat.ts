import { player } from "./player";

/** How the song sounds right now, each from 0 to 1 and measured against the song itself, so quiet songs move too. */
export interface Beat {
  /** Kicks and bass notes: jumps up with each one and falls back. */
  bass: number;
  /** How full the song is at the moment. */
  energy: number;
}

// The sound is listened to through a copy, never rerouted: whatever goes wrong here, the music plays on.
type Capturing = HTMLAudioElement & { captureStream?: () => MediaStream };
let ctx: AudioContext | null = null;
let ears: AnalyserNode | null = null;
let tap: { from: HTMLAudioElement; src: string; stream: MediaStream; node: MediaStreamAudioSourceNode } | null = null;
let retryAt = 0;
const bins = new Uint8Array(512);
const range = { bass: [90, 110], all: [60, 90] };
const now: Beat = { bass: 0, energy: 0 };

function release() {
  tap?.node.disconnect();
  tap?.stream.getTracks().forEach((t) => t.stop());
  tap = null;
}

function listen(): boolean {
  const a = player.element() as Capturing | null;
  if (!a?.src || a.paused || a.readyState < 3) return false;
  if (tap && tap.from === a && tap.src === a.src) return true;
  if (performance.now() < retryAt) return false;
  retryAt = performance.now() + 1000;
  release();
  try {
    const stream = a.captureStream?.();
    if (!stream?.getAudioTracks().length) return false;
    ctx ??= new AudioContext();
    if (!ears) {
      ears = ctx.createAnalyser();
      ears.fftSize = 1024;
      ears.smoothingTimeConstant = 0.35;
      ears.minDecibels = -85;
      ears.maxDecibels = -12;
    }
    const node = ctx.createMediaStreamSource(stream);
    node.connect(ears);
    tap = { from: a, src: a.src, stream, node };
    range.bass = [90, 110];
    range.all = [60, 90];
    return true;
  } catch {
    return false;
  }
}

const mean = (from: number, to: number) => {
  let s = 0;
  for (let i = from; i < to; i++) s += bins[i];
  return s / (to - from);
};
/** Where `v` lies between the quietest and loudest of the last while. */
function within(r: number[], v: number, dt: number): number {
  const drift = Math.min(1, dt * 0.12);
  r[0] = v < r[0] ? v : r[0] + (v - r[0]) * drift;
  r[1] = v > r[1] ? v : r[1] + (v - r[1]) * drift;
  return Math.max(0, Math.min(1, (v - r[0]) / Math.max(24, r[1] - r[0])));
}

/** Call once per drawn frame, with the seconds since the last. */
export function beat(dt: number): Beat {
  let bass = 0, energy = 0;
  if (listen() && ears) {
    if (ctx!.state === "suspended") void ctx!.resume().catch(() => {});
    ears.getByteFrequencyData(bins);
    const low = mean(1, 4), all = mean(2, 120);
    if (all > 2) {
      bass = within(range.bass, low, dt) ** 1.6;
      energy = within(range.all, all, dt);
    }
  }
  // up quickly, down slowly: it moves with the song and never flickers
  now.bass += (bass - now.bass) * Math.min(1, dt * (bass > now.bass ? 16 : 3.6));
  now.energy += (energy - now.energy) * Math.min(1, dt * (energy > now.energy ? 3 : 1.2));
  return now;
}

export function stopListening() {
  release();
  void ctx?.suspend().catch(() => {});
}
