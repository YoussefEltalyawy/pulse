import { useEffect, useState } from "react";
import {
  Heart,
  ListMusic,
  Loader2,
  Mic2,
  Pause,
  Play,
  Repeat,
  Repeat1,
  Shuffle,
  SkipBack,
  SkipForward,
  SquarePlay,
  Volume,
  Volume1,
  Volume2,
  VolumeX,
} from "lucide-react";
import { usePulse } from "../lib/store";
import { formatClock } from "../lib/types";
import { Cover, Slider, useTrackMenu } from "./ui";

export function PlayerBar() {
  const p = usePulse();
  const {
    currentTrack,
    isPlaying,
    isLoadingTrack,
    elapsed,
    duration,
    volume,
    muted,
    shuffle,
    repeatMode,
    rightPanel,
    setRightPanel,
  } = p;
  const [scrub, setScrub] = useState<number | null>(null);
  const openMenu = useTrackMenu();

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const tag = (e.target as HTMLElement)?.tagName;
      if (tag === "INPUT" || tag === "TEXTAREA") return;
      if (e.code === "Space") {
        e.preventDefault();
        p.togglePlayPause();
      } else if ((e.ctrlKey || e.metaKey) && e.key === "ArrowRight") p.nextTrack();
      else if ((e.ctrlKey || e.metaKey) && e.key === "ArrowLeft") p.prevTrack();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [p]);

  const liked = currentTrack ? p.isLiked(currentTrack.id) : false;
  const vol = muted ? 0 : volume;
  const VolIcon = vol === 0 ? VolumeX : vol < 0.34 ? Volume : vol < 0.67 ? Volume1 : Volume2;
  const toggle = (panel: typeof rightPanel) => setRightPanel(rightPanel === panel ? "none" : panel);

  return (
    <footer className="player">
      <div className="player-left">
        {currentTrack && (
          <>
            <button className="player-art" onClick={() => toggle("nowplaying")} aria-label="Now playing view">
              <Cover src={currentTrack.thumbnail} />
            </button>
            <div
              className="player-meta"
              onContextMenu={(e) => {
                e.preventDefault();
                openMenu(e, currentTrack);
              }}
            >
              <span
                className="player-title link"
                dir="auto"
                onClick={() =>
                  currentTrack.albumId &&
                  p.setRoute({ kind: "collection", coll: { kind: "album", id: currentTrack.albumId, title: currentTrack.album ?? "Album", thumbnail: currentTrack.thumbnail } })
                }
              >
                {currentTrack.title}
              </span>
              <span
                className="player-artist link"
                dir="auto"
                onClick={() =>
                  currentTrack.artistId &&
                  p.setRoute({ kind: "collection", coll: { kind: "artist", id: currentTrack.artistId, title: currentTrack.artist.split(",")[0] } })
                }
              >
                {currentTrack.artist}
              </span>
            </div>
            <button
              className={`icon-btn like ${liked ? "on" : ""}`}
              onClick={() => p.toggleLike(currentTrack)}
              aria-label={liked ? "Remove from Liked Songs" : "Save to Liked Songs"}
              title={liked ? "Remove from Liked Songs" : "Save to Liked Songs"}
            >
              <Heart size={16} fill={liked ? "currentColor" : "none"} />
            </button>
          </>
        )}
      </div>

      <div className="player-center">
        <div className="transport">
          <button className={`icon-btn toggle ${shuffle ? "on" : ""}`} onClick={p.toggleShuffle} title="Shuffle" aria-label="Shuffle">
            <Shuffle size={16} />
          </button>
          <button className="icon-btn strong" onClick={p.prevTrack} title="Previous" aria-label="Previous">
            <SkipBack size={18} fill="currentColor" />
          </button>
          <button className="main-play" onClick={p.togglePlayPause} disabled={!currentTrack} title={isPlaying ? "Pause" : "Play"} aria-label={isPlaying ? "Pause" : "Play"}>
            {isLoadingTrack ? (
              <Loader2 size={16} className="spin" />
            ) : isPlaying ? (
              <Pause size={16} fill="currentColor" strokeWidth={0} />
            ) : (
              <Play size={16} fill="currentColor" strokeWidth={0} style={{ marginLeft: 2 }} />
            )}
          </button>
          <button className="icon-btn strong" onClick={p.nextTrack} title="Next" aria-label="Next">
            <SkipForward size={18} fill="currentColor" />
          </button>
          <button className={`icon-btn toggle ${repeatMode > 0 ? "on" : ""}`} onClick={p.cycleRepeat} title="Repeat" aria-label="Repeat">
            {repeatMode === 2 ? <Repeat1 size={16} /> : <Repeat size={16} />}
          </button>
        </div>
        <div className="progress">
          <span className="time">{formatClock(scrub ?? elapsed)}</span>
          <Slider
            label="Seek"
            value={elapsed}
            max={Math.max(duration, 1)}
            onChange={setScrub}
            onCommit={(v) => {
              setScrub(null);
              p.seek(v);
            }}
          />
          <span className="time">{formatClock(duration)}</span>
        </div>
      </div>

      <div className="player-right">
        <button className={`icon-btn toggle ${rightPanel === "nowplaying" ? "on" : ""}`} onClick={() => toggle("nowplaying")} title="Now playing view" aria-label="Now playing view">
          <SquarePlay size={17} />
        </button>
        <button className={`icon-btn toggle ${rightPanel === "lyrics" ? "on" : ""}`} onClick={() => toggle("lyrics")} title="Lyrics" aria-label="Lyrics">
          <Mic2 size={17} />
        </button>
        <button className={`icon-btn toggle ${rightPanel === "queue" ? "on" : ""}`} onClick={() => toggle("queue")} title="Queue" aria-label="Queue">
          <ListMusic size={17} />
        </button>
        <div className="volume">
          <button className="icon-btn" onClick={p.toggleMute} title={vol === 0 ? "Unmute" : "Mute"} aria-label="Mute">
            <VolIcon size={17} />
          </button>
          <Slider label="Volume" value={vol} max={1} onChange={p.setVolume} onCommit={p.setVolume} className="vol-slider" />
        </div>
      </div>
    </footer>
  );
}
