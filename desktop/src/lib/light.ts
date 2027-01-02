import { useEffect } from "react";

/** Glass that the pointer's light passes over: its edge brightens where the pointer is. */
const GLASS = ".rim, .card, .quick-tile, .tt-row, .stat-tile, .top-result, .np-card, .browse-tile";
/** Covers that lean slightly towards the pointer. */
const LEAN = ".hero-cover, .np-cover, .ty-now-art";

/** Gives the glass under the pointer its position, as --mx and --my. One listener serves the whole window. */
export function useLight() {
  useEffect(() => {
    let frame = 0;
    let last: PointerEvent | null = null;
    let leaning: HTMLElement | null = null;
    const place = () => {
      frame = 0;
      const target = last?.target as Element | null;
      if (!last || !target?.closest) return;
      for (let el = target.closest<HTMLElement>(GLASS); el; el = el.parentElement?.closest<HTMLElement>(GLASS) ?? null) {
        const r = el.getBoundingClientRect();
        el.style.setProperty("--mx", `${Math.round(last.clientX - r.left)}px`);
        el.style.setProperty("--my", `${Math.round(last.clientY - r.top)}px`);
      }
      const cover = target.closest<HTMLElement>(LEAN);
      if (leaning && leaning !== cover) leaning.style.transform = "";
      leaning = cover;
      if (!cover || matchMedia("(prefers-reduced-motion: reduce)").matches) return;
      const r = cover.getBoundingClientRect();
      const x = (last.clientX - r.left) / r.width - 0.5;
      const y = (last.clientY - r.top) / r.height - 0.5;
      cover.style.setProperty("--gx", `${Math.round((x + 0.5) * 100)}%`);
      cover.style.setProperty("--gy", `${Math.round((y + 0.5) * 100)}%`);
      cover.style.transform = `perspective(700px) rotateX(${(-y * 7).toFixed(1)}deg) rotateY(${(x * 7).toFixed(1)}deg)`;
    };
    const move = (e: PointerEvent) => {
      last = e;
      frame ||= requestAnimationFrame(place);
    };
    window.addEventListener("pointermove", move, { passive: true });
    return () => {
      window.removeEventListener("pointermove", move);
      cancelAnimationFrame(frame);
      if (leaning) leaning.style.transform = "";
    };
  }, []);
}
