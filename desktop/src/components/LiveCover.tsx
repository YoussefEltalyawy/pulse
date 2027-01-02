import { useEffect, useRef } from "react";
import { beat, stopListening } from "../lib/beat";
import { resizeCover } from "../lib/engine";
import { usePlayer } from "../lib/player";

const W = 128, H = 84;
// each copy of the cover: its size, how far from the middle it circles, how fast it turns, and how much the bass swells it
const COPIES = [
  { size: 1.75, away: 0, turn: 0.5, at: 0, swell: 0.1, alpha: 1 },
  { size: 0.95, away: 0.34, turn: -0.8, at: 2.2, swell: 0.26, alpha: 0.9 },
  { size: 0.8, away: 0.4, turn: 1, at: 5.1, swell: 0.34, alpha: 0.85 },
];

/** The cover as slow moving colour behind the lyrics. It swells with the bass and drifts faster when the song gets fuller. */
export function LiveCover({ src }: { src: string }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const playing = usePlayer((s) => s.playing && !s.loading);
  const on = useRef(playing);
  const wake = useRef(() => {});
  on.current = playing;
  useEffect(() => wake.current(), [playing]);

  useEffect(() => {
    const el = canvas.current!;
    const out = el.getContext("2d")!;
    // blurred while it is tiny and only then enlarged, which costs next to nothing
    const mix = new OffscreenCanvas(W, H);
    const g = mix.getContext("2d")!;
    out.filter = "blur(9px) saturate(1.5) brightness(0.5)";
    const art = new Image();
    let frame = 0, last = 0, angle = Math.random() * 6, speed = 0;
    const draw = (bass: number) => {
      const side = Math.max(W, H);
      for (const c of COPIES) {
        const a = c.at + angle * c.turn, size = side * c.size * (1 + c.swell * bass);
        g.save();
        g.translate(W / 2 + Math.cos(a * 0.7) * W * c.away, H / 2 + Math.sin(a * 0.9) * H * c.away);
        g.rotate(a);
        g.globalAlpha = c.alpha;
        if (c.away) {
          g.beginPath();
          g.arc(0, 0, size / 2, 0, 7);
          g.clip();
        }
        g.drawImage(art, -size / 2, -size / 2, size, size);
        g.restore();
      }
      out.drawImage(mix, -16, -16, W + 32, H + 32);     // past the edges, where the blur would thin out
      el.style.opacity = String(0.82 + 0.18 * bass);
    };
    const step = (t: number) => {
      frame = requestAnimationFrame(step);
      if (t - last < 30) return;                        // thirty times a second is plenty for something this soft
      const dt = Math.min(0.1, (t - last) / 1000);
      last = t;
      const b = beat(dt);
      speed += ((on.current ? 0.26 + 0.6 * b.energy : 0) - speed) * Math.min(1, dt * 1.5);
      angle += speed * dt;
      draw(b.bass);
      if (!on.current && speed < 0.004 && b.bass < 0.01) {
        cancelAnimationFrame(frame);                    // paused and settled: nothing left to draw
        frame = 0;
        stopListening();
      }
    };
    wake.current = () => {
      if (frame || !art.complete || !art.naturalWidth) return;
      last = performance.now();
      frame = requestAnimationFrame(step);
    };
    art.onload = () => {
      draw(0);
      el.classList.add("ready");
      wake.current();
    };
    art.src = resizeCover(src, 96) ?? src;
    return () => {
      art.onload = null;
      wake.current = () => {};
      cancelAnimationFrame(frame);
      stopListening();
    };
  }, [src]);
  return <canvas ref={canvas} width={W} height={H} />;
}
