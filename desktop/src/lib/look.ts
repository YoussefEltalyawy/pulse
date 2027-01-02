import { useSyncExternalStore } from "react";
import { flushSync } from "react-dom";

/** The app's two designs: the Spotify one, and Talyo's, after his own app YEX. */
export type Look = "spotify" | "talyo";

const SAVED = "pulse_look"; // index.html reads it too, so the window never opens in the wrong design
let look: Look = localStorage.getItem(SAVED) === "talyo" ? "talyo" : "spotify";
const listeners = new Set<() => void>();

const apply = () => document.documentElement.setAttribute("data-look", look);
apply();

export function setLook(next: Look) {
  if (next === look) return;
  look = next;
  localStorage.setItem(SAVED, next);
  apply();
  listeners.forEach((f) => f());
}

export const useLook = () =>
  useSyncExternalStore(
    (f) => {
      listeners.add(f);
      return () => void listeners.delete(f);
    },
    () => look
  );
export const useTalyo = () => useLook() === "talyo";

/** Changes the whole window's appearance as a circle that opens from where the pointer is. */
export function reveal(change: () => void, from?: { clientX: number; clientY: number }) {
  if (!document.startViewTransition || matchMedia("(prefers-reduced-motion: reduce)").matches) return change();
  const x = from?.clientX || innerWidth / 2;
  const y = from?.clientY || innerHeight / 2;
  const root = document.documentElement;
  root.style.setProperty("--reveal-at", `${x}px ${y}px`);
  root.style.setProperty("--reveal-size", `${Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y))}px`);
  document.startViewTransition(() => flushSync(change));
}
