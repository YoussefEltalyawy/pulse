import { useEffect, useMemo, useRef, useState } from "react";
import { useTalyo } from "../lib/look";
import { useLyrics } from "../lib/lyrics";
import { player, usePlayer, usePosition } from "../lib/player";
import { useArtworkColor } from "../lib/useArtworkColor";
import { TalyoLyrics } from "./TalyoLyrics";

export function LyricsView() {
  return useTalyo() ? <TalyoLyrics /> : <ClassicLyrics />;
}

/** The whole main area in the colour of the cover, with the sung line in white. */
function ClassicLyrics() {
  const t = usePlayer((s) => s.current);
  const tint = useArtworkColor(t?.thumbnail);
  const lyrics = useLyrics(t);
  const now = usePosition();
  const box = useRef<HTMLDivElement>(null);
  const [following, setFollowing] = useState(true);
  const lines = lyrics?.lines?.length ? lyrics.lines : null;
  const active = useMemo(() => {
    let i = -1;
    lines?.forEach((l, n) => l.start <= now + 0.2 && (i = n));
    return i;
  }, [lines, now]);

  useEffect(() => {
    setFollowing(true);
    box.current?.scrollTo({ top: 0 });
  }, [t?.id]);
  useEffect(() => {
    if (following && active >= 0) box.current?.querySelector(`[data-line="${active}"]`)?.scrollIntoView({ block: "center", behavior: "smooth" });
  }, [active, following]);

  return (
    <div className="lyrics-page scroll" ref={box} style={{ background: tint }} onWheel={() => lines && setFollowing(false)}>
      <div className="lyrics">
        {!t ? (
          <p className="lyric-line active">Play a song to see its lyrics.</p>
        ) : lyrics === undefined ? (
          <p className="lyric-line">Loading the lyrics…</p>
        ) : !lyrics ? (
          <p className="lyric-line active">We don't have the lyrics for this song yet.</p>
        ) : lines ? (
          lines.map((l, i) => (
            <p
              key={i}
              data-line={i}
              dir="auto"
              className={`lyric-line synced ${i === active ? "active" : i < active ? "past" : ""}`}
              onClick={() => {
                player.seek(l.start);
                setFollowing(true);
              }}
            >
              {l.text.trim() || "♪"}
            </p>
          ))
        ) : (
          lyrics.text.split("\n").map((l, i) => (
            <p key={i} className="lyric-line active" dir="auto">
              {l || "\u00a0"}
            </p>
          ))
        )}
        {lyrics?.source && <p className="lyrics-source">{lyrics.source}</p>}
      </div>
      {!following && lines && (
        <button className="lyrics-sync btn-white sm" onClick={() => setFollowing(true)}>
          Sync lyrics
        </button>
      )}
    </div>
  );
}
