import { useEffect, useState } from "react";
import { artistIdOf, firstArtist } from "../lib/artists";
import { fetchCollectionPage, peekCollection, type CollectionPage } from "../lib/engine";
import { useLyrics } from "../lib/lyrics";
import { artistRoute } from "../lib/nav";
import { player, usePlayer } from "../lib/player";
import { usePulse } from "../lib/store";
import type { Track } from "../lib/types";
import { useArtworkColor } from "../lib/useArtworkColor";
import { CloseIcon, MoreIcon, NoteIcon, PauseIcon, PlayIcon } from "./icons";
import { useReorder } from "./useReorder";
import { Chips, Cover, LikeButton, useTrackMenu } from "./ui";

function QueueRow({ t, onPlay, current, onRemove, move }: { t: Track; onPlay: () => void; current?: boolean; onRemove?: () => void; move?: "queue" | "list" }) {
  const openMenu = useTrackMenu();
  const playing = usePlayer((s) => !!current && s.playing);
  return (
    <div
      className={`q-row ${current ? "current" : ""}`}
      data-move={move}
      onDoubleClick={onPlay}
      onContextMenu={(e) => {
        e.preventDefault();
        openMenu(e, t);
      }}
    >
      <span className="q-art">
        <Cover src={t.thumbnail} px={96} />
        <button className="art-play" onClick={onPlay} onDoubleClick={(e) => e.stopPropagation()} aria-label={playing ? "Pause" : `Play ${t.title}`}>
          {playing ? <PauseIcon size={18} /> : <PlayIcon size={18} />}
        </button>
      </span>
      <span className="q-text">
        <span className="q-title" dir="auto">
          {t.title}
        </span>
        <span className="q-artist" dir="auto">
          {t.artist}
        </span>
      </span>
      <span className="q-tools">
        {onRemove && (
          <button className="icon-btn" onClick={onRemove} data-tip="Remove from queue" aria-label="Remove from queue">
            <CloseIcon size={14} />
          </button>
        )}
        <button className="icon-btn" onClick={(e) => openMenu(e, t)} aria-label={`More options for ${t.title}`}>
          <MoreIcon size={16} />
        </button>
      </span>
    </div>
  );
}

const Empty = () => (
  <div className="right-empty">
    <NoteIcon size={36} />
    <p>Play something to see it here.</p>
  </div>
);

function Queue() {
  const { history } = usePulse();
  const current = usePlayer((s) => s.current);
  const queue = usePlayer((s) => s.queue);
  const upcoming = usePlayer((s) => s.upcoming);
  const source = usePlayer((s) => s.source);
  const [tab, setTab] = useState<"queue" | "recent">("queue");
  // the same song can wait more than once, so each is named by which of its copies it is
  const copies = new Map<string, number>();
  const named = (list: Track[]) =>
    list.map((t) => {
      const n = copies.get(t.id) ?? 0;
      copies.set(t.id, n + 1);
      return { t, key: `${t.id}-${n}` };
    });
  const waiting = named(queue);
  const coming = named(upcoming.slice(0, 50));
  const { box, onPointerDown } = useReorder([...waiting, ...coming].map((r) => r.key));
  return (
    <>
      <div className="queue-tabs">
        <Chips options={[["queue", "Queue"], ["recent", "Recently played"]]} value={tab} onChange={setTab} />
      </div>
      {tab === "recent" ? (
        <div className="queue">
          {history.slice(0, 50).map((t) => (
            <QueueRow key={t.id} t={t} onPlay={() => player.play(t, history, { key: "history", title: "Recently Played", route: { kind: "history" } })} />
          ))}
          {!history.length && <p className="muted small">Songs you play show up here.</p>}
        </div>
      ) : !current ? (
        <Empty />
      ) : (
        <div className="queue" ref={box} onPointerDown={onPointerDown}>
          <h4>Now playing</h4>
          <QueueRow t={current} current onPlay={() => player.toggle()} />
          {/* one flat list of named rows, so a song dragged from one part to the other stays the same row */}
          {[
            ...(waiting.length
              ? [
                  <div className="queue-head" key="head">
                    <h4>Next in queue</h4>
                    <button className="link-btn" onClick={() => player.clearQueue()}>
                      Clear queue
                    </button>
                  </div>,
                ]
              : []),
            ...waiting.map(({ t, key }, i) => <QueueRow key={key} t={t} move="queue" onPlay={() => player.jumpToQueued(i)} onRemove={() => player.removeFromQueue(i)} />),
            ...(coming.length
              ? [
                  <h4 dir="auto" key="rest" data-split={waiting.length ? "" : undefined}>
                    {source ? `Next from: ${source.title}` : "Next up"}
                  </h4>,
                ]
              : []),
            ...coming.map(({ t, key }, i) => <QueueRow key={key} t={t} move="list" onPlay={() => player.jumpToUpcoming(i)} />),
          ]}
        </div>
      )}
    </>
  );
}

/** The artist's own photo and a follow button. */
function AboutArtist({ id, name }: { id: string; name: string }) {
  const { setRoute, isSaved, toggleSaved } = usePulse();
  const [page, setPage] = useState<CollectionPage | null>(() => peekCollection("artist", id));
  useEffect(() => {
    let alive = true;
    setPage(peekCollection("artist", id));
    // the song itself goes first
    const timer = window.setTimeout(() => void fetchCollectionPage("artist", id).then((p) => alive && setPage(p), () => {}), 1200);
    return () => {
      alive = false;
      window.clearTimeout(timer);
    };
  }, [id]);
  const coll = { kind: "artist", id: page?.id ?? id, title: page?.title || name, thumbnail: page?.thumbnail ?? null };
  return (
    <div className="np-card about" role="button" onClick={() => setRoute(artistRoute(id, name))}>
      {page?.thumbnail && <Cover src={page.thumbnail} px={640} className="about-photo" />}
      <div className={`np-card-head ${page?.thumbnail ? "over" : ""}`}>About the artist</div>
      <div className="about-foot">
        <strong dir="auto">{coll.title}</strong>
        <button
          className="btn-outline"
          onClick={(e) => {
            e.stopPropagation();
            toggleSaved(coll);
          }}
        >
          {isSaved(coll) ? "Following" : "Follow"}
        </button>
      </div>
    </div>
  );
}

function NowPlaying({ t }: { t: Track }) {
  const { setRoute, setRightPanel } = usePulse();
  const tint = useArtworkColor(t.thumbnail);
  const lyrics = useLyrics(t);
  const nextUp = usePlayer((s) => s.queue[0] ?? s.upcoming[0]);
  const queued = usePlayer((s) => s.queue.length > 0);
  const preview = lyrics?.text
    .split("\n")
    .map((l) => l.trim())
    .filter((l) => l && !/^[♪♫\s]+$/.test(l))
    .slice(0, 5)
    .join("\n");
  return (
    <div className="np" style={{ "--tint": tint } as React.CSSProperties}>
      <Cover src={t.thumbnail} px={720} className="np-cover" key={t.id} />
      <div className="np-meta">
        <div>
          <a className={`np-title ${t.albumId ? "" : "plain"}`} dir="auto" onClick={() => t.albumId && setRoute({ kind: "collection", coll: { kind: "album", id: t.albumId, title: t.album ?? "Album", thumbnail: t.thumbnail } })}>
            {t.title}
          </a>
          <a className={`np-artist ${artistIdOf(t) ? "" : "plain"}`} dir="auto" onClick={() => artistIdOf(t) && setRoute(artistRoute(artistIdOf(t)!, firstArtist(t)))}>
            {t.artist}
          </a>
        </div>
        <LikeButton t={t} size={22} />
      </div>
      {preview && (
        <div className="np-card lyrics-card" style={{ background: tint }} role="button" onClick={() => setRoute({ kind: "lyrics" })}>
          <div className="np-card-head">Lyrics</div>
          <div className="np-lyrics-preview" dir="auto">
            {preview}
          </div>
        </div>
      )}
      {artistIdOf(t) && <AboutArtist id={artistIdOf(t)!} name={firstArtist(t)} />}
      {nextUp && (
        <div className="np-card">
          <div className="np-card-head">
            <span>Next in queue</span>
            <button className="link-btn" onClick={() => setRightPanel("queue")}>
              Open queue
            </button>
          </div>
          <QueueRow t={nextUp} onPlay={() => (queued ? player.jumpToQueued(0) : player.jumpToUpcoming(0))} />
        </div>
      )}
    </div>
  );
}

export function RightPanel() {
  const { rightPanel, setRightPanel, setRoute } = usePulse();
  const t = usePlayer((s) => s.current);
  const source = usePlayer((s) => s.source);
  const openMenu = useTrackMenu();
  if (rightPanel === "none") return null;
  const queue = rightPanel === "queue";
  return (
    <aside className="right panel">
      <header className="right-head">
        {queue ? (
          <span className="right-title">Queue</span>
        ) : (
          <a className={`right-title ${source?.route ? "" : "plain"}`} dir="auto" onClick={() => source?.route && setRoute(source.route)}>
            {source?.title ?? t?.album ?? t?.title ?? "Now playing"}
          </a>
        )}
        <div>
          {t && !queue && (
            <button className="icon-btn" onClick={(e) => openMenu(e, t)} data-tip="More options" aria-label="More options">
              <MoreIcon size={18} />
            </button>
          )}
          <button className="icon-btn" onClick={() => setRightPanel("none")} data-tip="Close" aria-label="Close panel">
            <CloseIcon size={16} />
          </button>
        </div>
      </header>
      <div className="right-scroll scroll">{queue ? <Queue /> : t ? <NowPlaying t={t} /> : <Empty />}</div>
    </aside>
  );
}
