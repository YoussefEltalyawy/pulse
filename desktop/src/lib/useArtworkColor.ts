import { useEffect, useState } from "react";
import { artworkColor, FALLBACK_TINT } from "./color";

export function useArtworkColor(url?: string | null, fallback = FALLBACK_TINT): string {
  const [color, setColor] = useState(fallback);
  useEffect(() => {
    let alive = true;
    if (!url) {
      setColor(fallback);
      return;
    }
    void artworkColor(url).then((c) => alive && setColor(c));
    return () => {
      alive = false;
    };
  }, [url, fallback]);
  return color;
}
