import { useEffect, useState } from "react";
import { engineApi, resizeCover } from "./engine";
import type { Track } from "./types";

/** The artist behind a song. Songs saved without an artist id are opened by name; the engine finds the page. */
export function artistIdOf(t: Track): string | null {
  const name = firstArtist(t);
  return t.artistId || (name && name !== "Unknown artist" && t.artist !== t.id && !t.id.startsWith("local-") ? `name:${name}` : null);
}
export const firstArtist = (t: { artist: string }) => t.artist.split(",")[0].trim();

const SAVED = "pulse_artist_photos";
const KEEP = 400;
const photos = new Map<string, string>(
  (() => {
    try {
      return JSON.parse(localStorage.getItem(SAVED) ?? "[]");
    } catch {
      return [];
    }
  })()
);
const asked = new Map<string, Promise<string | null>>();
const plain = (s: string) => s.normalize("NFKD").replace(/[\u0300-\u036f]/g, "").toLowerCase().trim();

async function look(name: string): Promise<string | null> {
  const found = await engineApi<Array<{ title: string; thumbnail?: string | null }>>(`/api/artists/search?q=${encodeURIComponent(name)}`);
  const url = found.find((c) => plain(c.title) === plain(name))?.thumbnail;
  if (!url) return null;
  photos.set(name, url);
  while (photos.size > KEEP) photos.delete(photos.keys().next().value!);
  localStorage.setItem(SAVED, JSON.stringify([...photos]));
  return url;
}

/** An artist's own photo by name, remembered between launches. undefined while it is looked up, null when there is none. */
export function useArtistPhoto(name: string): string | null | undefined {
  const [, redraw] = useState(0);
  const [none, setNone] = useState<string | null>(null);
  useEffect(() => {
    if (photos.has(name)) return;
    let alive = true;
    if (!asked.has(name)) asked.set(name, look(name));
    asked.get(name)!.then(
      (url) => alive && (url ? redraw((n) => n + 1) : setNone(name)),
      () => {
        asked.delete(name);                                 // could not be asked: try again next time
        if (alive) setNone(name);
      }
    );
    return () => {
      alive = false;
    };
  }, [name]);
  const url = photos.get(name);
  return url ? resizeCover(url, 360) : none === name ? null : undefined;
}
