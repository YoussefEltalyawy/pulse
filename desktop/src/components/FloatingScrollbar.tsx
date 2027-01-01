import { useEffect, useRef, type RefObject } from "react";

/** The page's scrollbar, floating over it so colours and photos reach the edge. Shown while the pointer is over the page. */
export function FloatingScrollbar({ within }: { within: RefObject<HTMLElement | null> }) {
  const thumb = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const root = within.current!, bar = thumb.current!;
    const page = () => root.querySelector<HTMLElement>(":scope > .scroll");
    const sizes = (p: HTMLElement) => {
      const height = Math.max(40, (p.clientHeight * p.clientHeight) / p.scrollHeight);
      return { height, track: p.clientHeight - height, range: p.scrollHeight - p.clientHeight };
    };
    const place = () => {
      const p = page();
      const s = p && sizes(p);
      bar.hidden = !s || s.range < 2;
      if (!p || !s || bar.hidden) return;
      bar.style.height = `${s.height}px`;
      bar.style.transform = `translateY(${(p.scrollTop / s.range) * s.track}px)`;
    };
    let grab: { y: number; top: number } | null = null;
    const down = (e: PointerEvent) => {
      const p = page();
      if (!p) return;
      e.preventDefault();
      grab = { y: e.clientY, top: p.scrollTop };
      bar.setPointerCapture(e.pointerId);
      bar.classList.add("held");
    };
    const move = (e: PointerEvent) => {
      const p = page();
      if (!grab || !p) return;
      const s = sizes(p);
      p.scrollTop = grab.top + ((e.clientY - grab.y) / s.track) * s.range;
    };
    const up = () => {
      grab = null;
      bar.classList.remove("held");
    };
    place();
    root.addEventListener("scroll", place, true);               // scroll does not bubble
    root.addEventListener("pointerenter", place);
    root.addEventListener("pointermove", place);
    window.addEventListener("resize", place);
    bar.addEventListener("pointerdown", down);
    bar.addEventListener("pointermove", move);
    bar.addEventListener("lostpointercapture", up);
    return () => {
      root.removeEventListener("scroll", place, true);
      root.removeEventListener("pointerenter", place);
      root.removeEventListener("pointermove", place);
      window.removeEventListener("resize", place);
    };
  }, []);
  return <div className="page-thumb" ref={thumb} hidden />;
}
