import { useEffect, useState } from "react";
import { artistIdOf, firstArtist } from "../lib/artists";
import { artistRoute } from "../lib/nav";
import { player, usePlayer, usePosition } from "../lib/player";
import { usePulse } from "../lib/store";
import { formatClock } from "../lib/types";
import { LyricsIcon, MutedIcon, NextIcon, NowPlayingIcon, PauseIcon, PlayIcon, PreviousIcon, QueueIcon, RepeatIcon, RepeatOneIcon, ShuffleIcon, SpinnerIcon, VolumeHighIcon, VolumeLowIcon } from "./icons";
import { Cover, LikeButton, Slider, useTrackMenu } from "./ui";

function Progress() {
  const now = usePosition();
  const duration = usePlayer((s) => s.duration);
  const active = usePlayer((s) => !!s.current);
  const [scrub, setScrub] = useState<number | null>(null);
  return (
    <div className={`progress ${active ? "" : "off"}`}>
      <span className="time">{active ? formatClock(scrub ?? now) : "-:--"}</span>
      <Slider label="Seek" value={Math.min(now, duration || now)} max={Math.max(duration, 1)} step={5} onChange={setScrub} onCommit={(v) => player.seek(v)} />
      <span className="time">{active ? formatClock(duration) : "-:--"}</span>
    </div>
  );
}

function Transport() {
  const playing = usePlayer((s) => s.playing);
  const loading = usePlayer((s) => s.loading);
  const shuffle = usePlayer((s) => s.shuffle);
  const repeat = usePlayer((s) => s.repeat);
  const active = usePlayer((s) => !!s.current);
  // a quick start should not flash a spinner
  const [slow, setSlow] = useState(false);
  useEffect(() => {
    setSlow(false);
    if (!loading || !playing) return;
    const t = window.setTimeout(() => setSlow(true), 500);
    return () => window.clearTimeout(t);
  }, [loading, playing]);
  const repeatTip = ["Enable repeat", "Enable repeat one", "Disable repeat"][repeat];
  return (
    <div className="transport">
      <button className={`icon-btn toggle ${shuffle ? "on" : ""}`} onClick={() => player.toggleShuffle()} data-tip={shuffle ? "Disable shuffle" : "Enable shuffle"} aria-label="Shuffle" aria-pressed={shuffle}>
        <ShuffleIcon size={18} />
      </button>
      <button className="icon-btn" disabled={!active} onClick={() => player.previous()} data-tip="Previous" aria-label="Previous">
        <PreviousIcon size={17} />
      </button>
      <button className="main-play" onClick={() => player.toggle()} disabled={!active} data-tip={playing ? "Pause" : "Play"} aria-label={playing ? "Pause" : "Play"}>
        {slow ? <SpinnerIcon size={18} /> : playing ? <PauseIcon size={17} /> : <PlayIcon size={17} />}
      </button>
      <button className="icon-btn" disabled={!active} onClick={() => player.next()} data-tip="Next" aria-label="Next">
        <NextIcon size={17} />
      </button>
      <button className={`icon-btn toggle ${repeat ? "on" : ""}`} onClick={() => player.cycleRepeat()} data-tip={repeatTip} aria-label={repeatTip}>
        {repeat === 2 ? <RepeatOneIcon size={18} /> : <RepeatIcon size={18} />}
      </button>
    </div>
  );
}

function Volume() {
  const volume = usePlayer((s) => s.volume);
  const muted = usePlayer((s) => s.muted);
  const shown = muted ? 0 : volume;
  const Icon = shown === 0 ? MutedIcon : shown < 0.5 ? VolumeLowIcon : VolumeHighIcon;
  return (
    <div className="volume" onWheel={(e) => player.setVolume(shown + (e.deltaY < 0 ? 0.05 : -0.05))}>
      <button className="icon-btn" onClick={() => player.toggleMute()} data-tip={shown ? "Mute" : "Unmute"} aria-label={shown ? "Mute" : "Unmute"}>
        <Icon size={18} />
      </button>
      <Slider label="Volume" value={shown} max={1} step={0.1} onChange={(v) => v !== null && player.setVolume(v)} onCommit={(v) => player.setVolume(v)} />
    </div>
  );
}

export function PlayerBar() {
  const { rightPanel, setRightPanel, route, setRoute, goBack } = usePulse();
  const t = usePlayer((s) => s.current);
  const openMenu = useTrackMenu();
  const toggle = (panel: typeof rightPanel) => setRightPanel(rightPanel === panel ? "none" : panel);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (/INPUT|TEXTAREA/.test((e.target as HTMLElement)?.tagName)) return;
      const ctrl = e.ctrlKey || e.metaKey;
      const run = (fn: () => void) => {
        e.preventDefault();
        fn();
      };
      if (e.code === "Space") run(() => player.toggle());
      else if (ctrl && e.key === "ArrowRight") run(() => player.next());
      else if (ctrl && e.key === "ArrowLeft") run(() => player.previous());
      else if (ctrl && e.key === "ArrowUp") run(() => player.setVolume(player.get().volume + 0.05));
      else if (ctrl && e.key === "ArrowDown") run(() => player.setVolume(player.get().volume - 0.05));
      else if (ctrl && e.key.toLowerCase() === "s") run(() => player.toggleShuffle());
      else if (ctrl && e.key.toLowerCase() === "r") run(() => player.cycleRepeat());
    };
    // a focused button would also react to the key being released
    const onUp = (e: KeyboardEvent) => e.code === "Space" && (e.target as HTMLElement)?.tagName === "BUTTON" && e.preventDefault();
    window.addEventListener("keydown", onKey);
    window.addEventListener("keyup", onUp);
    return () => {
      window.removeEventListener("keydown", onKey);
      window.removeEventListener("keyup", onUp);
    };
  }, []);

  return (
    <footer className="player">
      <div className="player-left">
        {t && (
          <>
            <button className="player-art" onClick={() => toggle("nowplaying")} aria-label="Now playing view">
              <Cover src={t.thumbnail} px={120} key={t.id} />
            </button>
            <div
              className="player-meta"
              onContextMenu={(e) => {
                e.preventDefault();
                openMenu(e, t);
              }}
            >
              <a
                className={`player-title ${t.albumId ? "" : "plain"}`}
                dir="auto"
                onClick={() => t.albumId && setRoute({ kind: "collection", coll: { kind: "album", id: t.albumId, title: t.album ?? "Album", thumbnail: t.thumbnail } })}
              >
                {t.title}
              </a>
              <a className={`player-artist ${artistIdOf(t) ? "" : "plain"}`} dir="auto" onClick={() => artistIdOf(t) && setRoute(artistRoute(artistIdOf(t)!, firstArtist(t)))}>
                {t.artist}
              </a>
            </div>
            <LikeButton t={t} />
          </>
        )}
      </div>
      <div className="player-center">
        <Transport />
        <Progress />
      </div>
      <div className="player-right">
        <button className={`icon-btn toggle ${rightPanel === "nowplaying" ? "on" : ""}`} onClick={() => toggle("nowplaying")} data-tip="Now playing view" aria-label="Now playing view">
          <NowPlayingIcon size={18} />
        </button>
        <button className={`icon-btn toggle ${route.kind === "lyrics" ? "on" : ""}`} disabled={!t} onClick={() => (route.kind === "lyrics" ? goBack() : setRoute({ kind: "lyrics" }))} data-tip="Lyrics" aria-label="Lyrics">
          <LyricsIcon size={18} />
        </button>
        <button className={`icon-btn toggle ${rightPanel === "queue" ? "on" : ""}`} onClick={() => toggle("queue")} data-tip="Queue" aria-label="Queue">
          <QueueIcon size={18} />
        </button>
        <Volume />
      </div>
    </footer>
  );
}
