import { useSyncExternalStore } from "react";

let message: { id: number; text: string } | null = null;
let timer = 0;
const listeners = new Set<() => void>();
const tell = () => listeners.forEach((f) => f());

/** A short message at the bottom of the window. */
export function notify(text: string) {
  message = { id: Date.now(), text };
  tell();
  window.clearTimeout(timer);
  timer = window.setTimeout(() => {
    message = null;
    tell();
  }, 2800);
}

export const useToast = () =>
  useSyncExternalStore(
    (f) => {
      listeners.add(f);
      return () => void listeners.delete(f);
    },
    () => message
  );
