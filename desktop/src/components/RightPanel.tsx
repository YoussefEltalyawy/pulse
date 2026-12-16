import { useEffect, useMemo, useRef } from "react";
import { Heart, MoreHorizontal, Music2, X } from "lucide-react";
import { usePulse } from "../lib/store";
import type { Track } from "../lib/types";
import { useArtworkColor } from "../lib/useArtworkColor";
import { Cover, Equalizer, useTrackMenu } from "./ui";

function QueueRow({ t, onPlay, current, onRemove }: { t: Track; onPlay: () => void; current?: boolean; onRemove?: () => void }) {
  const openMenu = useTrackMenu();
  const { isPlaying } = usePulse();
  return (
    <div
      className={`q-row ${current ? "current" : ""}`}
      onDoubleClick={onPlay}
      onContextMenu={(e) => {
        e.preventDefault();
        openMenu(e, t);
      }}
    >
      <button className="q-art" onClick={onPlay} aria-label={`Play ${t.title}`}>
        <Cover src={t.thumbnail} />
        {current && isPlaying && (
          <span className="q-eq">
            <Equalizer />
          </span>
        )}
      </button>
      <span className="q-text">
        <span className="q-title" dir="auto">
          {t.title}
        </span>
        <span className="q-artist" dir="auto">
          {t.artist}
        </span>
      </span>
      {onRemove && (
        <button className="icon-btn q-remove" onClick={onRemove} aria-label="Remove from queue">
          <X size={16} />
        </button>
      )}
    </div>
  );
}

export function RightPanel() {
  const p = usePulse();
  const { rightPanel, setRightPanel, currentTrack, userQueue, autoplayQueue, lyrics, lyricsLoading, elapsed } = p;
  const tint = useArtworkColor(currentTrack?.thumbnail);
  const openMenu = useTrackMenu();
  const lyricsBox = useRef<HTMLDivElement>(null);

  const activeLine = useMemo(() => {
    const lines = lyrics?.lines;
    if (!lines?.length) return -1;
    let idx = -1;
    for (let i = 0; i < lines.length; i++) if (lines[i].start <= elapsed + 0.25) idx = i;
    return idx;
  }, [lyrics, elapsed]);

  useEffect(() => {
    if (rightPanel !== "lyrics" || activeLine < 0) return;
    const el = lyricsBox.current?.querySelector<HTMLElement>(`[data-line="${activeLine}"]`);
    el?.scrollIntoView({ block: "center", behavior: "smooth" });
  }, [activeLine, rightPanel]);

  if (rightPanel === "none") return null;

  const title = rightPanel === "queue" ? "Queue" : rightPanel === "lyrics" ? "Lyrics" : currentTrack?.album || currentTrack?.title || "Now playing";
  const liked = currentTrack ? p.isLiked(currentTrack.id) : false;
  const nextUp = userQueue[0] ?? autoplayQueue[0];

  return (
    <aside className="right panel" style={rightPanel === "lyrics" ? { background: `linear-gradient(180deg, ${tint} 0%, color-mix(in srgb, ${tint} 55%, #000) 100%)` } : undefined}>
      <header className="right-head">
        <span className="right-title" dir="auto">
          {title}
        </span>
        <div style={{ display: "flex", gap: 2 }}>
          {currentTrack && rightPanel === "nowplaying" && (
            <button className="icon-btn" onClick={(e) => openMenu(e, currentTrack)} aria-label="More options">
              <MoreHorizontal size={18} />
            </button>
          )}
          <button className="icon-btn" onClick={() => setRightPanel("none")} aria-label="Close panel">
            <X size={18} />
          </button>
        </div>
      </header>

      <div className="right-scroll" ref={lyricsBox}>
        {!currentTrack ? (
          <div className="right-empty">
            <Music2 size={40} />
            <p>Play something to see it here.</p>
          </div>
        ) : rightPanel === "nowplaying" ? (
          <div className="np">
            <div className="np-glow" style={{ background: `radial-gradient(120% 80% at 50% 0%, ${tint}aa, transparent 70%)` }} />
            <Cover src={currentTrack.thumbnail} className="np-cover" />
            <div className="np-meta">
              <div style={{ minWidth: 0 }}>
                <div className="np-title" dir="auto">
                  {currentTrack.title}
                </div>
                <div className="np-artist" dir="auto">
                  {currentTrack.artist}
                </div>
              </div>
              <button className={`icon-btn like ${liked ? "on" : ""}`} onClick={() => p.toggleLike(currentTrack)} aria-label="Like">
                <Heart size={20} fill={liked ? "currentColor" : "none"} />
              </button>
            </div>

            <button className="np-card lyrics-card" style={{ background: tint }} onClick={() => setRightPanel("lyrics")}>
              <div className="np-card-head">Lyrics</div>
              {lyricsLoading ? (
                <div className="np-lyrics-preview muted">Loading lyrics…</div>
              ) : lyrics ? (
                <div className="np-lyrics-preview" dir="auto">
                  {lyrics.text.split("\n").map((l) => l.trim()).filter((l) => l && !/^[♪♫\s]+$/.test(l)).slice(0, 5).join("\n")}
                </div>
              ) : (
                <div className="np-lyrics-preview muted">No lyrics for this one.</div>
              )}
            </button>

            {nextUp && (
              <div className="np-card">
                <div className="np-card-head">
                  <span>Next in queue</span>
                  <button className="link-btn" onClick={() => setRightPanel("queue")}>
                    Open queue
                  </button>
                </div>
                <QueueRow t={nextUp} onPlay={() => p.nextTrack()} />
              </div>
            )}
          </div>
        ) : rightPanel === "queue" ? (
          <div className="queue">
            <h4>Now playing</h4>
            <QueueRow t={currentTrack} current onPlay={p.togglePlayPause} />
            {userQueue.length > 0 && (
              <>
                <div className="queue-head">
                  <h4>Next in queue</h4>
                  <button className="link-btn" onClick={p.clearUserQueue}>
                    Clear queue
                  </button>
                </div>
                {userQueue.map((t, i) => (
                  <QueueRow key={`${t.id}-${i}`} t={t} onPlay={() => p.playTrack(t)} onRemove={() => p.removeFromUserQueue(i)} />
                ))}
              </>
            )}
            <h4>Next from: Autoplay</h4>
            {autoplayQueue.length === 0 ? (
              <p className="muted small">Autoplay will add similar songs here.</p>
            ) : (
              autoplayQueue.slice(0, 40).map((t, i) => <QueueRow key={`${t.id}-${i}`} t={t} onPlay={() => p.playTrack(t, autoplayQueue)} />)
            )}
          </div>
        ) : (
          <div className="lyrics">
            {lyricsLoading ? (
              <p className="lyric-line">Loading lyrics…</p>
            ) : !lyrics ? (
              <p className="lyric-line">Looks like we don't have lyrics for this song.</p>
            ) : lyrics.lines?.length ? (
              lyrics.lines.map((l, i) => (
                <p
                  key={i}
                  data-line={i}
                  dir="auto"
                  className={`lyric-line synced ${i === activeLine ? "active" : i < activeLine ? "past" : ""}`}
                  onClick={() => p.seek(l.start)}
                >
                  {l.text}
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
        )}
      </div>
    </aside>
  );
}
