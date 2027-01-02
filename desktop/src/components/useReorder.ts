import { useEffect, useRef } from "react";
import { flushSync } from "react-dom";
import { player, type Place } from "../lib/player";

const EDGE = 56; // this close to the top or bottom, the list scrolls by itself

/**
 * Dragging songs to another place in the queue. The songs to come are one column, in which the heading between the
 * hand-made queue and the rest of the list is just another thing to move past.
 * Done with the pointer, as Windows keeps the browser's own drag and drop for files.
 */
export function useReorder(keys: string[]) {
  const box = useRef<HTMLDivElement>(null);
  const cancel = useRef<(() => void) | null>(null);
  const held = useRef<string[]>([]);

  // the list changed underneath, because the song ended for example: let go. Songs added at the end do no harm.
  const now = keys.join("\n");
  useEffect(() => {
    if (cancel.current && !now.startsWith(held.current.join("\n"))) cancel.current();
  }, [now]);
  useEffect(() => () => cancel.current?.(), []);

  const onPointerDown = (e: React.PointerEvent) => {
    const row = (e.target as Element).closest<HTMLElement>("[data-move]");
    if (!row || e.button !== 0 || e.pointerType === "touch" || (e.target as Element).closest(".q-tools") || cancel.current) return;
    const list = box.current!;
    const scroller = list.closest<HTMLElement>(".right-scroll")!;
    const startY = e.clientY, startScroll = scroller.scrollTop;
    let y = startY, dragging = false, frame = 0;
    let items: Array<{ el: HTMLElement; top: number; height: number }> = [];
    let from = 0, slot = 0;

    const begin = () => {
      dragging = true;
      held.current = keys;
      items = [...list.querySelectorAll<HTMLElement>("[data-move], [data-split]")].map((el) => ({ el, top: el.offsetTop, height: el.offsetHeight }));
      from = slot = items.findIndex((i) => i.el === row);
      list.classList.add("moving");
      row.classList.add("held");
      document.documentElement.classList.add("grabbing");
      frame = requestAnimationFrame(tick);
    };
    const place = () => {
      const me = items[from], last = items[items.length - 1];
      const by = Math.max(items[0].top - me.top, Math.min(last.top + last.height - me.top - me.height, y - startY + scroller.scrollTop - startScroll));
      row.style.transform = `translateY(${by}px) scale(1.02)`;
      slot = from;
      items.forEach((it, i) => {
        if (i === from) return;
        const middle = it.top + it.height / 2;
        const shift = i > from && me.top + by + me.height > middle ? -1 : i < from && me.top + by < middle ? 1 : 0;
        slot -= shift;
        it.el.style.transform = shift ? `translateY(${shift * me.height}px)` : "";
      });
    };
    const tick = () => {
      const r = scroller.getBoundingClientRect();
      const over = y < r.top + EDGE ? y - r.top - EDGE : y > r.bottom - EDGE ? y - r.bottom + EDGE : 0;
      if (over) scroller.scrollTop += Math.max(-14, Math.min(14, over * 0.25));
      place();
      frame = requestAnimationFrame(tick);
    };
    const move = (ev: PointerEvent) => {
      y = ev.clientY;
      if (!dragging && Math.abs(y - startY) > 5) begin();
    };
    const stop = () => {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", drop);
      window.removeEventListener("pointercancel", letGo);
      window.removeEventListener("blur", letGo);
      window.removeEventListener("keydown", key);
      cancelAnimationFrame(frame);
    };
    const clean = () => {
      list.classList.remove("moving");
      row.classList.remove("held");
      document.documentElement.classList.remove("grabbing");
      for (const i of items) i.el.style.transform = "";
      cancel.current = null;
    };
    const letGo = () => {
      stop();
      clean();
    };
    const key = (ev: KeyboardEvent) => {
      if (ev.key !== "Escape" || !dragging) return;
      ev.stopPropagation();
      letGo();
    };
    const drop = () => {
      stop();
      if (!dragging) return void (cancel.current = null);
      // the click that follows letting go is not a click on the song
      const swallow = (ev: Event) => (ev.stopPropagation(), ev.preventDefault());
      window.addEventListener("click", swallow, { capture: true, once: true });
      window.setTimeout(() => window.removeEventListener("click", swallow, true), 60);

      place();
      const me = items[from];
      const after = items.filter((_, i) => i !== from);
      after.splice(slot, 0, me);
      let top = items[0].top;
      for (const i of after.slice(0, slot)) top += i.height;
      row.classList.add("landing");
      row.style.transform = `translateY(${top - me.top}px)`;
      let done = false;
      const land = () => {
        if (done) return;
        done = true;
        window.clearTimeout(timer);
        row.classList.remove("landing");
        const split = after.findIndex((i) => i.el.dataset.split !== undefined);
        const queued = split >= 0 ? slot < split : row.dataset.move === "queue";
        const to: Place = { queued, index: split >= 0 && !queued ? slot - split - 1 : slot };
        const oldSplit = items.findIndex((i) => i.el.dataset.split !== undefined);
        const wasQueued = row.dataset.move === "queue";
        const was: Place = { queued: wasQueued, index: oldSplit >= 0 && !wasQueued ? from - oldSplit - 1 : from };
        clean();
        if (slot !== from) flushSync(() => player.move(was, to));
      };
      const timer = window.setTimeout(land, 170);
      cancel.current = () => {                          // the list changed while the song was landing
        done = true;
        window.clearTimeout(timer);
        row.classList.remove("landing");
        clean();
      };
    };
    cancel.current = letGo;
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", drop);
    window.addEventListener("pointercancel", letGo);
    window.addEventListener("blur", letGo);
    window.addEventListener("keydown", key);
  };
  return { box, onPointerDown };
}
