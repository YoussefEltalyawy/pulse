import React, { createContext, memo, useCallback, useContext, useEffect, useLayoutEffect, useRef, useState } from "react";
import { Disc3, Link, ListEnd, ListStart, Radio, Trash2, User } from "./glyphs";
import { artistIdOf, firstArtist } from "../lib/artists";
import { fetchCollectionPage, fetchRadioQueue, resizeCover } from "../lib/engine";
import { artistRoute } from "../lib/nav";
import { player, usePlayer, type PlaySource } from "../lib/player";
import { useTalyo } from "../lib/look";
import { usePulse } from "../lib/store";
import { notify } from "../lib/toast";
import { formatClock, type Coll, type Track } from "../lib/types";
import { AddedIcon, AddIcon, ClockIcon, DownloadedIcon, DownloadIcon, HeartIcon, LeftIcon, MoreIcon, NoteIcon, PauseIcon, PlayIcon, PlusIcon, RightIcon } from "./icons";

/* ---------------- Artwork ---------------- */

const seen = new Set<string>(); // pictures already shown once appear without fading in again

export function Cover({
  src,
  px = 300,
  round = false,
  icon,
  className = "",
  style,
}: {
  src?: string | null;
  /** The size asked from YouTube; small covers load much faster as small files. */
  px?: number;
  round?: boolean;
  icon?: React.ReactNode;
  className?: string;
  style?: React.CSSProperties;
}) {
  const url = src ? resizeCover(src, px) : null;
  const [failed, setFailed] = useState<string | null>(null);
  const [loaded, setLoaded] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);
  const shown = !!url && (loaded === url || seen.has(url));
  return (
    <div className={`cover ${round ? "round" : ""} ${className}`} style={style}>
      {url && failed !== url ? (
        <img
          key={`${url}${attempt}`}
          src={url}
          alt=""
          draggable={false}
          loading="lazy"
          decoding="async"
          className={shown ? "loaded" : ""}
          onLoad={() => {
            seen.add(url);
            setLoaded(url);
          }}
          onError={() => (attempt < 2 ? window.setTimeout(() => setAttempt((a) => a + 1), 700 * (attempt + 1)) : setFailed(url))}
        />
      ) : (
        <div className="cover-fallback">{icon ?? <NoteIcon size={24} />}</div>
      )}
    </div>
  );
}

export function LikedCover({ size }: { size?: number }) {
  return (
    <div className="liked-cover" style={size ? { width: size, height: size } : undefined}>
      <HeartIcon size={size ? Math.round(size * 0.42) : 20} />
    </div>
  );
}

export function Mosaic({ tracks, px = 64 }: { tracks: Track[]; px?: number }) {
  const thumbs = Array.from(new Set(tracks.map((t) => t.thumbnail).filter(Boolean) as string[])).slice(0, 4);
  if (thumbs.length < 4) return <Cover src={thumbs[0]} px={px * 2} />;
  return (
    <div className="mosaic">
      {thumbs.map((t) => (
        <Cover key={t} src={t} px={px} />
      ))}
    </div>
  );
}

/* ---------------- Controls ---------------- */

export function PlayCircle({
  playing,
  onClick,
  size = 48,
  className = "",
  label,
}: {
  playing?: boolean;
  onClick: (e: React.MouseEvent) => void;
  size?: number;
  className?: string;
  label?: string;
}) {
  return (
    <button
      className={`play-circle ${className}`}
      style={{ width: size, height: size }}
      onClick={(e) => {
        e.stopPropagation();
        onClick(e);
      }}
      aria-label={playing ? "Pause" : label ?? "Play"}
    >
      {playing ? <PauseIcon size={size * 0.46} /> : <PlayIcon size={size * 0.46} />}
    </button>
  );
}

export function Equalizer() {
  return (
    <span className="eq" aria-hidden>
      <i />
      <i />
      <i />
      <i />
    </span>
  );
}

const Sparks = () => (
  <span className="sparks" aria-hidden>
    {[0, 60, 120, 180, 240, 300].map((a) => (
      <i key={a} style={{ "--a": `${a}deg` } as React.CSSProperties} />
    ))}
  </span>
);

/** Save to Liked Songs: a plus that turns into a filled check. */
export function LikeButton({ t, size = 16, className = "" }: { t: Track; size?: number; className?: string }) {
  const { isLiked, toggleLike } = usePulse();
  const liked = isLiked(t.id);
  const talyo = useTalyo();
  const [burst, setBurst] = useState(false); // only a song liked just now celebrates
  return (
    <button
      className={`icon-btn like ${liked ? "on" : ""} ${className} ${burst && liked ? "burst" : ""}`}
      data-tip={liked ? "Remove from Liked Songs" : "Add to Liked Songs"}
      aria-label={liked ? "Remove from Liked Songs" : "Add to Liked Songs"}
      onClick={(e) => {
        e.stopPropagation();
        setBurst(talyo && !liked);
        toggleLike(t);
      }}
    >
      {burst && liked && <Sparks />}
      {liked ? <AddedIcon size={size} /> : <AddIcon size={size} />}
    </button>
  );
}

export function Slider({
  value,
  max,
  onChange,
  onCommit,
  className = "",
  label,
  step = max / 20,
}: {
  value: number;
  max: number;
  onChange?: (v: number | null) => void;
  onCommit: (v: number) => void;
  className?: string;
  label: string;
  step?: number;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const [drag, setDrag] = useState<number | null>(null);
  const shown = drag ?? value;
  const part = max > 0 ? Math.max(0, Math.min(1, shown / max)) : 0;
  const valueAt = (x: number) => {
    const r = ref.current!.getBoundingClientRect();
    return Math.max(0, Math.min(1, (x - r.left) / r.width)) * max;
  };
  const move = (x: number) => {
    const v = valueAt(x);
    setDrag(v);
    onChange?.(v);
  };
  const end = () => {
    setDrag(null);
    onChange?.(null);
  };
  return (
    <div
      ref={ref}
      className={`slider ${drag !== null ? "dragging" : ""} ${className}`}
      role="slider"
      aria-label={label}
      aria-valuemin={0}
      aria-valuemax={Math.round(max * 100) / 100}
      aria-valuenow={Math.round(shown * 100) / 100}
      tabIndex={0}
      onPointerDown={(e) => {
        if (e.button !== 0) return;
        e.currentTarget.setPointerCapture(e.pointerId);
        move(e.clientX);
      }}
      onPointerMove={(e) => drag !== null && move(e.clientX)}
      onPointerUp={(e) => {
        if (drag === null) return;
        onCommit(valueAt(e.clientX));
        end();
      }}
      onPointerCancel={end}
      onKeyDown={(e) => {
        const d = e.key === "ArrowRight" || e.key === "ArrowUp" ? step : e.key === "ArrowLeft" || e.key === "ArrowDown" ? -step : 0;
        if (!d || e.ctrlKey) return;
        e.preventDefault();
        e.stopPropagation();
        onCommit(Math.max(0, Math.min(max, value + d)));
      }}
    >
      <div className="slider-track">
        <div className="slider-fill" style={{ transform: `translateX(${part * 100 - 100}%)` }} />
      </div>
      <div className="slider-knob" style={{ left: `${part * 100}%` }} />
    </div>
  );
}

/* ---------------- Context menu ---------------- */

export interface MenuItem {
  label: string;
  icon?: React.ReactNode;
  onClick?: () => void;
  danger?: boolean;
  divider?: boolean;
  submenu?: MenuItem[];
}

interface MenuState {
  x: number;
  y: number;
  items: MenuItem[];
}

const MenuContext = createContext<(e: { clientX: number; clientY: number }, items: MenuItem[]) => void>(() => {});
export const useMenu = () => useContext(MenuContext);

export function MenuProvider({ children }: { children: React.ReactNode }) {
  const [menu, setMenu] = useState<MenuState | null>(null);
  const open = useCallback((e: { clientX: number; clientY: number }, items: MenuItem[]) => {
    setMenu({ x: e.clientX, y: e.clientY, items });
  }, []);

  useEffect(() => {
    if (!menu) return;
    const close = () => setMenu(null);
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && close();
    window.addEventListener("pointerdown", close);
    window.addEventListener("keydown", onKey);
    window.addEventListener("resize", close);
    const onWheel = (e: WheelEvent) => !(e.target as HTMLElement)?.closest?.(".menu") && close();
    window.addEventListener("wheel", onWheel, { passive: true });
    return () => {
      window.removeEventListener("pointerdown", close);
      window.removeEventListener("keydown", onKey);
      window.removeEventListener("resize", close);
      window.removeEventListener("wheel", onWheel);
    };
  }, [menu]);

  return (
    <MenuContext.Provider value={open}>
      {children}
      {menu && <MenuList x={menu.x} y={menu.y} items={menu.items} onClose={() => setMenu(null)} />}
    </MenuContext.Provider>
  );
}

/** `beside`: the menu this one belongs to, when it opens next to it. */
function MenuList({ x, y, items, onClose, beside, onEnter }: MenuState & { onClose: () => void; beside?: DOMRect; onEnter?: () => void }) {
  const ref = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState({ x, y });
  const [sub, setSub] = useState<{ idx: number; y: number; beside: DOMRect } | null>(null);
  const timer = useRef(0);
  useEffect(() => () => window.clearTimeout(timer.current), []);

  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const w = el.offsetWidth, h = el.offsetHeight;      // its real size, whatever its entrance does to it
    let left = beside ? beside.right + 2 : x;
    if (left + w > window.innerWidth - 8) left = beside ? beside.left - w - 2 : window.innerWidth - w - 8;
    setPos({ x: Math.max(8, left), y: Math.max(8, Math.min(y, window.innerHeight - h - 8)) });
  }, [x, y, beside, items]);

  const show = (i: number, row: HTMLElement) => {
    window.clearTimeout(timer.current);
    const next = items[i].submenu ? { idx: i, y: row.getBoundingClientRect().top - 5, beside: ref.current!.getBoundingClientRect() } : null;
    // the pointer may cross other rows on its way into the open one
    if (sub && sub.idx !== i) timer.current = window.setTimeout(() => setSub(next), 160);
    else if (!sub) setSub(next);
  };

  return (
    <>
      <div
        ref={ref}
        className={`menu ${beside ? "sub" : ""}`}
        style={{ left: pos.x, top: pos.y }}
        onPointerDown={(e) => e.stopPropagation()}
        onPointerEnter={onEnter}
        onContextMenu={(e) => e.preventDefault()}
      >
        <div className="menu-scroll scroll">
          {items.map((it, i) =>
            it.divider ? (
              <div key={i} className="menu-divider" />
            ) : (
              <button
                key={i}
                className={`menu-item ${it.danger ? "danger" : ""} ${sub?.idx === i ? "open" : ""}`}
                aria-haspopup={it.submenu ? "menu" : undefined}
                onMouseEnter={(e) => show(i, e.currentTarget)}
                onClick={(e) => {
                  if (it.submenu) return show(i, e.currentTarget);
                  it.onClick?.();
                  onClose();
                }}
              >
                {it.icon && <span className="menu-icon">{it.icon}</span>}
                <span className="menu-label" dir="auto">{it.label}</span>
                {it.submenu && <RightIcon size={12} className="menu-chev" />}
              </button>
            )
          )}
        </div>
      </div>
      {/* next to the menu rather than inside it, where it would be cut off at the menu's edge */}
      {sub && items[sub.idx]?.submenu && (
        <MenuList key={sub.idx} x={0} y={sub.y} beside={sub.beside} items={items[sub.idx].submenu!} onClose={onClose} onEnter={() => window.clearTimeout(timer.current)} />
      )}
    </>
  );
}

/* ---------------- Track menu & playback helpers ---------------- */

export function useTrackMenu() {
  const open = useMenu();
  const p = usePulse();
  return (e: { clientX: number; clientY: number }, t: Track, opts: { playlistId?: string } = {}) => {
    const liked = p.isLiked(t.id);
    const downloaded = p.downloads.some((d) => d.id === t.id);
    const items: MenuItem[] = [
      {
        label: "Add to playlist",
        icon: <PlusIcon size={16} />,
        submenu: [
          {
            label: "New playlist",
            icon: <PlusIcon size={16} />,
            onClick: () => {
              const pl = p.createPlaylist(t.title, t);
              p.setRoute({ kind: "playlist", id: pl.id });
            },
          },
          ...(p.playlists.length ? [{ label: "div", divider: true } as MenuItem] : []),
          ...p.playlists.map((pl) => ({ label: pl.name, onClick: () => void p.addToPlaylist(pl.id, t) })),
        ],
      },
      ...(opts.playlistId ? [{ label: "Remove from this playlist", icon: <Trash2 size={16} />, onClick: () => p.removeFromPlaylist(opts.playlistId!, t.id) }] : []),
      {
        label: liked ? "Remove from your Liked Songs" : "Save to your Liked Songs",
        icon: liked ? <AddedIcon size={16} className="accent" /> : <AddIcon size={16} />,
        onClick: () => p.toggleLike(t),
      },
      {
        label: "Add to queue",
        icon: <ListEnd size={16} />,
        onClick: () => {
          player.addToQueue(t);
          notify("Added to queue");
        },
      },
      {
        label: "Play next",
        icon: <ListStart size={16} />,
        onClick: () => {
          player.playNext(t);
          notify("Playing next");
        },
      },
      { label: "divider", divider: true },
      {
        label: "Go to song radio",
        icon: <Radio size={16} />,
        onClick: () =>
          void fetchRadioQueue(t.id).then((radio) =>
            player.play(t, [t, ...radio.filter((r) => r.id !== t.id)], { key: `radio:${t.id}`, title: `${t.title} Radio` })
          ),
      },
      ...(artistIdOf(t) ? [{ label: "Go to artist", icon: <User size={16} />, onClick: () => p.setRoute(artistRoute(artistIdOf(t)!, firstArtist(t))) }] : []),
      ...(t.albumId
        ? [{ label: "Go to album", icon: <Disc3 size={16} />, onClick: () => p.setRoute({ kind: "collection", coll: { kind: "album", id: t.albumId!, title: t.album ?? "Album", thumbnail: t.thumbnail } }) }]
        : []),
      { label: "divider2", divider: true },
      downloaded
        ? { label: "Remove download", icon: <Trash2 size={16} />, onClick: () => void p.removeDownload(t.id) }
        : { label: "Download", icon: <DownloadIcon size={16} />, onClick: () => void p.downloadMany([t]) },
      {
        label: "Copy link to song",
        icon: <Link size={16} />,
        onClick: () => void navigator.clipboard.writeText(`https://music.youtube.com/watch?v=${t.id}`).then(() => notify("Link copied to clipboard")),
      },
    ];
    open(e, items);
  };
}

export const collSource = (c: Coll): PlaySource => ({ key: `collection:${c.kind}:${c.id}`, title: c.title, route: { kind: "collection", coll: c } });

/** Plays a list, or pauses and resumes it when it is the one being played. */
export function usePlaySource(source: PlaySource) {
  const here = usePlayer((s) => s.source?.key === source.key && !!s.current);
  const playing = usePlayer((s) => s.source?.key === source.key && s.playing);
  const toggle = (load: Track[] | (() => Promise<Track[]>)) => {
    if (here) return player.toggle();
    if (Array.isArray(load)) return player.playList(load, source);
    void load()
      .then((t) => (t.length ? player.playList(t, source) : notify("There's nothing to play here")))
      .catch(() => notify("Couldn't load this. Check your connection."));
  };
  return { here, playing, toggle };
}

/* ---------------- Track table ---------------- */

interface RowProps {
  t: Track;
  i: number;
  current: boolean;
  playing: boolean;
  selected: boolean;
  downloaded: boolean;
  showAlbum: boolean;
  showCover: boolean;
  date?: string;
  extra?: React.ReactNode;
  act: React.RefObject<RowActions>;
}
interface RowActions {
  play: (i: number) => void;
  select: (i: number) => void;
  menu: (e: React.MouseEvent, i: number) => void;
  go: (t: Track, to: "artist" | "album") => void;
}

const TrackRow = memo(function TrackRow({ t, i, current, playing, selected, downloaded, showAlbum, showCover, date, extra, act }: RowProps) {
  return (
    <div
      role="row"
      className={`tt-row ${current ? "current" : ""} ${selected ? "selected" : ""}`}
      tabIndex={-1}
      onClick={() => act.current.select(i)}
      onDoubleClick={() => act.current.play(i)}
      onContextMenu={(e) => {
        e.preventDefault();
        act.current.select(i);
        act.current.menu(e, i);
      }}
    >
      <span className="tt-num">
        {current && playing ? <Equalizer /> : <span className="tt-index">{i + 1}</span>}
        <button
          className="tt-play"
          aria-label={current && playing ? "Pause" : `Play ${t.title}`}
          onDoubleClick={(e) => e.stopPropagation()}
          onClick={(e) => {
            e.stopPropagation();
            if (current) player.toggle();
            else act.current.play(i);
          }}
        >
          {current && playing ? <PauseIcon size={16} /> : <PlayIcon size={16} />}
        </button>
      </span>
      <span className="tt-main">
        {showCover && <Cover src={t.thumbnail} px={96} className="tt-cover" />}
        <span className="tt-text">
          <span className="tt-title" dir="auto">
            {t.title}
          </span>
          <span className="tt-artist">
            {t.explicit && (
              <span className="badge" title="Explicit">
                E
              </span>
            )}
            {t.video && showCover && <span className="badge">VIDEO</span>}
            {downloaded && (
              <span className="accent dl-mark" title="Downloaded">
                <DownloadedIcon size={14} />
              </span>
            )}
            {artistIdOf(t) ? (
              <a
                dir="auto"
                onClick={(e) => {
                  e.stopPropagation();
                  act.current.go(t, "artist");
                }}
              >
                {t.artist}
              </a>
            ) : (
              <span dir="auto">{t.artist}</span>
            )}
          </span>
        </span>
      </span>
      {showAlbum && (
        <span className="tt-album">
          {t.album && t.albumId ? (
            <a
              dir="auto"
              onClick={(e) => {
                e.stopPropagation();
                act.current.go(t, "album");
              }}
            >
              {t.album}
            </a>
          ) : (
            t.album ?? ""
          )}
        </span>
      )}
      {date !== undefined && <span className="tt-date">{date}</span>}
      <span className="tt-end">
        {extra}
        <LikeButton t={t} />
        <span className="tt-dur">{t.seconds > 0 ? formatClock(t.seconds) : ""}</span>
        <button
          className="icon-btn tt-more"
          data-tip="More options"
          aria-label={`More options for ${t.title}`}
          onClick={(e) => {
            e.stopPropagation();
            act.current.menu(e, i);
          }}
        >
          <MoreIcon size={16} />
        </button>
      </span>
    </div>
  );
});

const day = new Intl.DateTimeFormat("en", { month: "short", day: "numeric", year: "numeric" });
function when(at?: number): string {
  if (!at) return "";
  const mins = (Date.now() - at) / 60e3;
  if (mins < 1) return "Just now";
  if (mins < 60) return `${Math.floor(mins)} min ago`;
  if (mins < 1440) return `${Math.floor(mins / 60)} hr ago`;
  if (mins < 1440 * 7) return `${Math.floor(mins / 1440)} day${mins < 2880 ? "" : "s"} ago`;
  return day.format(at);
}

export function TrackTable({
  tracks,
  source,
  playlistId,
  showAlbum = true,
  showCover = true,
  head = true,
  dates,
  extra,
}: {
  tracks: Track[];
  source: PlaySource;
  playlistId?: string;
  showAlbum?: boolean;
  showCover?: boolean;
  head?: boolean;
  dates?: Map<string, number>;
  extra?: (t: Track) => React.ReactNode;
}) {
  const { setRoute, downloads } = usePulse();
  const currentId = usePlayer((s) => s.current?.id);
  const playing = usePlayer((s) => s.playing);
  const openMenu = useTrackMenu();
  const [selected, setSelected] = useState(-1);
  const box = useRef<HTMLDivElement>(null);
  const saved = new Set(downloads.map((d) => d.id));
  const album = showAlbum && tracks.some((t) => t.album);
  const act = useRef<RowActions>(null!);
  act.current = {
    play: (i) => (tracks[i].id === currentId ? player.toggle() : player.play(tracks[i], tracks, source)),
    select: setSelected,
    menu: (e, i) => openMenu(e, tracks[i], { playlistId }),
    go: (t, to) =>
      setRoute(
        to === "artist" ? artistRoute(artistIdOf(t)!, firstArtist(t)) : { kind: "collection", coll: { kind: "album", id: t.albumId!, title: t.album!, thumbnail: t.thumbnail } }
      ),
  };
  return (
    <div
      ref={box}
      className={`track-table ${album ? "with-album" : ""} ${dates ? "with-date" : ""}`}
      role="grid"
      tabIndex={0}
      onKeyDown={(e) => {
        const to = e.key === "ArrowDown" ? selected + 1 : e.key === "ArrowUp" ? selected - 1 : -1;
        if (e.key === "Enter" && tracks[selected]) act.current.play(selected);
        else if (to >= 0 && to < tracks.length) {
          e.preventDefault();
          setSelected(to);
          box.current?.querySelectorAll(".tt-row")[to]?.scrollIntoView({ block: "nearest" });
        }
      }}
    >
      {head && (
        <div className="tt-head" role="row">
          <span className="tt-num">#</span>
          <span>Title</span>
          {album && <span>Album</span>}
          {dates && <span>Date added</span>}
          <span className="tt-end">
            <span className="tt-dur">
              <ClockIcon size={16} />
            </span>
          </span>
        </div>
      )}
      {tracks.map((t, i) => (
        <TrackRow
          key={`${t.id}-${i}`}
          t={t}
          i={i}
          current={t.id === currentId}
          playing={playing}
          selected={selected === i}
          downloaded={saved.has(t.id)}
          showAlbum={album}
          showCover={showCover}
          date={dates ? when(dates.get(t.id)) : undefined}
          extra={extra?.(t)}
          act={act}
        />
      ))}
    </div>
  );
}

/* ---------------- Cards & shelves ---------------- */

export function Card({
  title,
  subtitle,
  image,
  art,
  round,
  onOpen,
  onPlay,
  playing,
  onContextMenu,
}: {
  title: string;
  subtitle?: string | null;
  image?: string | null;
  art?: React.ReactNode;
  round?: boolean;
  onOpen: () => void;
  onPlay?: () => void;
  playing?: boolean;
  onContextMenu?: (e: React.MouseEvent) => void;
}) {
  return (
    <div className="card" onClick={onOpen} onContextMenu={onContextMenu} role="button" tabIndex={0} onKeyDown={(e) => e.key === "Enter" && onOpen()}>
      <div className="card-art">
        {art ?? <Cover src={image} round={round} px={360} />}
        {onPlay && <PlayCircle className={`card-play ${playing ? "show" : ""}`} playing={playing} onClick={onPlay} label={`Play ${title}`} />}
      </div>
      <div className="card-title" dir="auto">
        {title}
      </div>
      {subtitle && (
        <div className="card-sub" dir="auto">
          {subtitle}
        </div>
      )}
    </div>
  );
}

export function TrackCard({ t, list, source }: { t: Track; list: Track[]; source: PlaySource }) {
  const current = usePlayer((s) => s.current?.id === t.id);
  const playing = usePlayer((s) => s.current?.id === t.id && s.playing);
  const openMenu = useTrackMenu();
  const play = () => (current ? player.toggle() : player.play(t, list, source));
  return (
    <Card
      title={t.title}
      subtitle={t.artist}
      image={t.thumbnail}
      onOpen={play}
      onPlay={play}
      playing={playing}
      onContextMenu={(e) => {
        e.preventDefault();
        openMenu(e, t);
      }}
    />
  );
}

export function CollCard({ c, hint }: { c: Coll; hint?: string }) {
  const { setRoute } = usePulse();
  const { playing, toggle } = usePlaySource(collSource(c));
  const label = c.kind === "artist" ? "Artist" : c.kind === "album" ? "Album" : "Playlist";
  return (
    <Card
      title={c.title}
      subtitle={hint ?? (c.kind === "artist" ? "Artist" : c.subtitle || label)}
      image={c.thumbnail}
      round={c.kind === "artist"}
      onOpen={() => setRoute({ kind: "collection", coll: c })}
      playing={playing}
      onPlay={() => toggle(() => fetchCollectionPage(c.kind, c.id).then((p) => p.tracks))}
    />
  );
}

/** Which way a choice last moved along its row, so what follows it can move the same way. */
function useWay(at: number): "on" | "back" | undefined {
  const last = useRef<{ at: number; way?: "on" | "back" }>({ at });
  if (last.current.at !== at) last.current = { at, way: at > last.current.at ? "on" : "back" };
  return last.current.way;
}

/** `swap`: which of several sets of cards is shown; changing it brings the new ones in from that side. */
export function Shelf({ title, kicker, children, onShowAll, head, swap = 0 }: { title: string; kicker?: string; children: React.ReactNode; onShowAll?: () => void; head?: React.ReactNode; swap?: number }) {
  const row = useRef<HTMLDivElement>(null);
  const way = useWay(swap);
  useLayoutEffect(() => {
    if (row.current) row.current.scrollLeft = 0;
  }, [swap]);
  const [edges, setEdges] = useState({ left: false, right: false });
  const update = useCallback(() => {
    const el = row.current;
    if (!el) return;
    const left = el.scrollLeft > 4;
    const right = el.scrollLeft + el.clientWidth < el.scrollWidth - 4;
    setEdges((e) => (e.left === left && e.right === right ? e : { left, right }));
  }, []);
  useEffect(() => {
    update();
    const ro = new ResizeObserver(update);
    if (row.current) ro.observe(row.current);
    return () => ro.disconnect();
  }, [update, React.Children.count(children)]);
  const scroll = (dir: number) => row.current?.scrollBy({ left: dir * row.current.clientWidth * 0.85, behavior: "smooth" });
  return (
    <section className="shelf">
      <header className="shelf-head">
        <div>
          {kicker && <div className="shelf-kicker">{kicker}</div>}
          <h2 className={`shelf-title ${onShowAll ? "link" : ""}`} onClick={onShowAll} dir="auto">
            {title}
          </h2>
        </div>
        {onShowAll && (
          <button className="show-all" onClick={onShowAll}>
            Show all
          </button>
        )}
      </header>
      {head && <div className="shelf-sub">{head}</div>}
      <div className="shelf-box">
        {edges.left && (
          <button className="shelf-arrow left" onClick={() => scroll(-1)} aria-label="Scroll left">
            <LeftIcon size={16} />
          </button>
        )}
        <div className={`shelf-row ${edges.left ? "fade-left" : ""} ${edges.right ? "fade-right" : ""}`} data-way={way} ref={row} onScroll={update}>
          {children}
        </div>
        {edges.right && (
          <button className="shelf-arrow right" onClick={() => scroll(1)} aria-label="Scroll right">
            <RightIcon size={16} />
          </button>
        )}
      </div>
    </section>
  );
}

export function CardGrid({ children }: { children: React.ReactNode }) {
  return <div className="card-grid">{children}</div>;
}

export function Chips<T extends string>({ options, value, onChange }: { options: Array<[T, string]>; value: T; onChange: (v: T) => void }) {
  const way = useWay(options.findIndex(([k]) => k === value));
  return (
    <div className="chips" role="tablist" data-way={way}>
      {options.map(([k, label]) => (
        <button key={k} role="tab" aria-selected={value === k} className={`chip ${value === k ? "active" : ""}`} onClick={() => onChange(k)}>
          {label}
        </button>
      ))}
    </div>
  );
}

/* ---------------- Skeletons ---------------- */

export function SkeletonShelf({ count = 7, round }: { count?: number; round?: boolean }) {
  return (
    <section className="shelf">
      <header className="shelf-head">
        <div className="sk sk-line" style={{ width: 220, height: 24 }} />
      </header>
      <div className="shelf-row">
        {Array.from({ length: count }, (_, i) => (
          <div key={i} className="card sk-card">
            <div className={`sk sk-art ${round ? "round" : ""}`} />
            <div className="sk sk-line" style={{ width: "80%" }} />
            <div className="sk sk-line" style={{ width: "55%" }} />
          </div>
        ))}
      </div>
    </section>
  );
}

export function SkeletonRows({ count = 8 }: { count?: number }) {
  return (
    <div className="sk-rows">
      {Array.from({ length: count }, (_, i) => (
        <div key={i} className="sk-row">
          <div className="sk" style={{ width: 16, height: 14 }} />
          <div className="sk" style={{ width: 40, height: 40, borderRadius: 4 }} />
          <div style={{ flex: 1, display: "grid", gap: 8 }}>
            <div className="sk sk-line" style={{ width: `${40 + ((i * 17) % 35)}%` }} />
            <div className="sk sk-line" style={{ width: `${20 + ((i * 11) % 20)}%` }} />
          </div>
        </div>
      ))}
    </div>
  );
}

export function EmptyState({ icon, title, body, action }: { icon: React.ReactNode; title: string; body: string; action?: React.ReactNode }) {
  return (
    <div className="empty">
      <div className="empty-icon">{icon}</div>
      <h3>{title}</h3>
      <p>{body}</p>
      {action}
    </div>
  );
}


/** One tooltip for the whole window: any element with data-tip gets it after a short hover. */
export function Tooltips() {
  const [tip, setTip] = useState<{ text: string; x: number; y: number; side: string } | null>(null);
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    let timer = 0;
    let on: Element | null = null;
    const hide = () => {
      window.clearTimeout(timer);
      on = null;
      setTip(null);
    };
    const over = (e: PointerEvent) => {
      const el = (e.target as Element)?.closest?.("[data-tip]") ?? null;
      if (el === on) return;
      hide();
      on = el;
      if (!el) return;
      timer = window.setTimeout(() => {
        const text = el.getAttribute("data-tip");
        const r = el.getBoundingClientRect();
        if (!text || !el.isConnected) return;
        const side = el.getAttribute("data-tip-side") ?? (r.top > 90 ? "top" : "bottom");
        setTip({ text, side, x: side === "right" ? r.right + 10 : r.left + r.width / 2, y: side === "right" ? r.top + r.height / 2 : side === "top" ? r.top - 8 : r.bottom + 8 });
      }, 450);
    };
    window.addEventListener("pointerover", over);
    window.addEventListener("pointerdown", hide);
    window.addEventListener("wheel", hide, { passive: true });
    window.addEventListener("blur", hide);
    return () => {
      hide();
      window.removeEventListener("pointerover", over);
      window.removeEventListener("pointerdown", hide);
      window.removeEventListener("wheel", hide);
      window.removeEventListener("blur", hide);
    };
  }, []);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el || !tip || tip.side === "right") return;
    const half = el.offsetWidth / 2;
    el.style.left = `${Math.max(half + 8, Math.min(window.innerWidth - half - 8, tip.x))}px`;
  }, [tip]);
  return tip ? (
    <div ref={ref} className={`tooltip at-${tip.side}`} style={{ left: tip.x, top: tip.y }}>
      {tip.text}
    </div>
  ) : null;
}
