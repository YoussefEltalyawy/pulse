import { useEffect, useState } from "react";
import { fetchLyrics, type Lyrics } from "./engine";
import type { Track } from "./types";

const cache = new Map<string, Promise<Lyrics | null>>();

/** Lyrics of a song: undefined while they load, null when there are none. */
export function useLyrics(t: Track | null, wanted = true): Lyrics | null | undefined {
  const [got, setGot] = useState<{ id: string; lyrics: Lyrics | null } | null>(null);
  const id = t?.id;
  useEffect(() => {
    if (!t || !wanted) return;
    let alive = true;
    let job = cache.get(t.id);
    if (!job) {
      job = fetchLyrics(t.id, t.title, t.artist, t.seconds);
      cache.set(t.id, job);
      if (cache.size > 50) cache.delete(cache.keys().next().value!);
    }
    void job.then((lyrics) => alive && setGot({ id: t.id, lyrics }));
    return () => {
      alive = false;
    };
  }, [id, wanted]);
  return got && got.id === id ? got.lyrics : undefined;
}
