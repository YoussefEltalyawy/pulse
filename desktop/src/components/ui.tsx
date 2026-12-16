import React, { createContext, useCallback, useContext, useEffect, useLayoutEffect, useRef, useState } from "react";
import {
  ChevronLeft,
  ChevronRight,
  Clock3,
  Disc3,
  Download,
  Heart,
  ListEnd,
  ListStart,
  MoreHorizontal,
  Music2,
  Pause,
  Play,
  Plus,
  Radio,
  Trash2,
  User,
} from "lucide-react";
import { fetchCollectionPage, fetchRadioQueue } from "../lib/engine";
import { usePulse } from "../lib/store";
import { formatClock, type Coll, type Track } from "../lib/types";

/* ---------------- Artwork ---------------- */

export function Cover({
  src,
  alt = "",
  round = false,
  icon,
  className = "",
  style,
}: {
  src?: string | null;
  alt?: string;
  round?: boolean;
  icon?: React.ReactNode;
  className?: string;
  style?: React.CSSProperties;
}) {
  const [loaded, setLoaded] = useState(false);
  const [failed, setFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    setLoaded(false);
    setFailed(false);
    setAttempt(0);
  }, [src]);
  const onError = () => {
    if (attempt >= 2) return setFailed(true);
    window.setTimeout(() => setAttempt((a) => a + 1), 600 * (attempt + 1));
  };
  const url = src && attempt ? `${src}${src.includes("?") ? "&" : "?"}r=${attempt}` : src;
  return (
    <div className={`cover ${round ? "round" : ""} ${className}`} style={style}>
      {src && !failed ? (
        <img
          key={attempt}
          src={url ?? undefined}
          alt={alt}
          draggable={false}
          loading="lazy"
          className={loaded ? "loaded" : ""}
          onLoad={() => setLoaded(true)}
          onError={onError}
        />
      ) : (
        <div className="cover-fallback">{icon ?? <Music2 size={28} />}</div>
      )}
    </div>
  );
}

export function LikedCover({ size = 48 }: { size?: number }) {
  return (
    <div className="liked-cover" style={{ width: size, height: size }}>
      <Heart size={Math.round(size * 0.38)} fill="currentColor" />
    </div>
  );
}

export function Mosaic({ tracks, size = 48 }: { tracks: Track[]; size?: number }) {
  const thumbs = Array.from(new Set(tracks.map((t) => t.thumbnail).filter(Boolean) as string[])).slice(0, 4);
  if (thumbs.length < 4) return <Cover src={thumbs[0]} style={{ width: size, height: size }} />;
  return (
    <div className="mosaic" style={{ width: size, height: size }}>
      {thumbs.map((t) => (
        <img key={t} src={t} alt="" draggable={false} />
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
}: {
  playing?: boolean;
  onClick: (e: React.MouseEvent) => void;
  size?: number;
  className?: string;
}) {
  return (
    <button
      className={`play-circle ${className}`}
      style={{ width: size, height: size }}
      onClick={(e) => {
        e.stopPropagation();
        onClick(e);
      }}
      aria-label={playing ? "Pause" : "Play"}
    >
      {playing ? (
        <Pause size={size * 0.4} fill="currentColor" strokeWidth={0} />
      ) : (
        <Play size={size * 0.4} fill="currentColor" strokeWidth={0} style={{ marginLeft: size * 0.05 }} />
      )}
    </button>
  );
}

export function Equalizer({ paused }: { paused?: boolean }) {
  return (
    <span className={`eq ${paused ? "paused" : ""}`} aria-hidden>
      <i />
      <i />
      <i />
      <i />
    </span>
  );
}

export function Slider({
  value,
  max,
  onChange,
  onCommit,
  className = "",
  label,
}: {
  value: number;
  max: number;
  onChange?: (v: number) => void;
  onCommit?: (v: number) => void;
  className?: string;
  label: string;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const [drag, setDrag] = useState<number | null>(null);
  const shown = drag ?? value;
  const pct = max > 0 ? Math.max(0, Math.min(100, (shown / max) * 100)) : 0;

  const valueAt = (clientX: number) => {
    const r = ref.current!.getBoundingClientRect();
    return Math.max(0, Math.min(1, (clientX - r.left) / r.width)) * max;
  };

  return (
    <div
      ref={ref}
      className={`slider ${drag !== null ? "dragging" : ""} ${className}`}
      role="slider"
      aria-label={label}
      aria-valuemin={0}
      aria-valuemax={max}
      aria-valuenow={Math.round(shown)}
      tabIndex={0}
      onPointerDown={(e) => {
        e.currentTarget.setPointerCapture(e.pointerId);
        const v = valueAt(e.clientX);
        setDrag(v);
        onChange?.(v);
      }}
      onPointerMove={(e) => {
        if (drag === null) return;
        const v = valueAt(e.clientX);
        setDrag(v);
        onChange?.(v);
      }}
      onPointerUp={(e) => {
        if (drag === null) return;
        const v = valueAt(e.clientX);
        setDrag(null);
        onCommit?.(v);
      }}
      onKeyDown={(e) => {
        const step = max / 20;
        if (e.key === "ArrowRight") onCommit?.(Math.min(max, value + step));
        if (e.key === "ArrowLeft") onCommit?.(Math.max(0, value - step));
      }}
    >
      <div className="slider-track">
        <div className="slider-fill" style={{ width: `${pct}%` }} />
      </div>
      <div className="slider-knob" style={{ left: `${pct}%` }} />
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
    window.addEventListener("wheel", close, { passive: true });
    return () => {
      window.removeEventListener("pointerdown", close);
      window.removeEventListener("keydown", onKey);
      window.removeEventListener("resize", close);
      window.removeEventListener("wheel", close);
    };
  }, [menu]);

  return (
    <MenuContext.Provider value={open}>
      {children}
      {menu && <MenuList x={menu.x} y={menu.y} items={menu.items} onClose={() => setMenu(null)} />}
    </MenuContext.Provider>
  );
}

function MenuList({ x, y, items, onClose, nested }: MenuState & { onClose: () => void; nested?: boolean }) {
  const ref = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState({ x, y });
  const [sub, setSub] = useState<{ idx: number; x: number; y: number } | null>(null);

  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const r = el.getBoundingClientRect();
    const nx = x + r.width > window.innerWidth - 8 ? (nested ? x - r.width - 236 : window.innerWidth - r.width - 8) : x;
    const ny = y + r.height > window.innerHeight - 8 ? Math.max(8, window.innerHeight - r.height - 8) : y;
    setPos({ x: nx, y: ny });
  }, [x, y, nested]);

  return (
    <div
      ref={ref}
      className="menu"
      style={{ left: pos.x, top: pos.y }}
      onPointerDown={(e) => e.stopPropagation()}
      onContextMenu={(e) => e.preventDefault()}
    >
      {items.map((it, i) =>
        it.divider ? (
          <div key={`d${i}`} className="menu-divider" />
        ) : (
          <button
            key={it.label}
            className={`menu-item ${it.danger ? "danger" : ""} ${sub?.idx === i ? "open" : ""}`}
            onMouseEnter={(e) => {
              if (it.submenu) {
                const r = e.currentTarget.getBoundingClientRect();
                setSub({ idx: i, x: r.right + 2, y: r.top - 4 });
              } else setSub(null);
            }}
            onClick={() => {
              if (it.submenu) return;
              it.onClick?.();
              onClose();
            }}
          >
            {it.icon && <span className="menu-icon">{it.icon}</span>}
            <span className="menu-label">{it.label}</span>
            {it.submenu && <ChevronRight size={15} className="menu-chev" />}
          </button>
        )
      )}
      {sub && items[sub.idx]?.submenu && (
        <MenuList x={sub.x} y={sub.y} items={items[sub.idx].submenu!} onClose={onClose} nested />
      )}
    </div>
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
        icon: <Plus size={16} />,
        submenu: [
          {
            label: "New playlist",
            icon: <Plus size={16} />,
            onClick: () => {
              const pl = p.createPlaylist(`${t.title} mix`, t);
              p.setRoute({ kind: "playlist", id: pl.id });
            },
          },
          ...(p.playlists.length ? [{ label: "div", divider: true } as MenuItem] : []),
          ...p.playlists.map((pl) => ({ label: pl.name, onClick: () => p.addToPlaylist(pl.id, t) })),
        ],
      },
      ...(opts.playlistId
        ? [{ label: "Remove from this playlist", icon: <Trash2 size={16} />, onClick: () => p.removeFromPlaylist(opts.playlistId!, t.id) }]
        : []),
      {
        label: liked ? "Remove from Liked Songs" : "Save to Liked Songs",
        icon: <Heart size={16} fill={liked ? "currentColor" : "none"} />,
        onClick: () => p.toggleLike(t),
      },
      { label: "Add to queue", icon: <ListEnd size={16} />, onClick: () => p.addToQueue(t) },
      { label: "Play next", icon: <ListStart size={16} />, onClick: () => p.playNext(t) },
      { label: "divider", divider: true },
      {
        label: "Go to song radio",
        icon: <Radio size={16} />,
        onClick: () => {
          void fetchRadioQueue(t.id).then((radio) => p.playTrack(t, [t, ...radio.filter((r) => r.id !== t.id)]));
        },
      },
      ...(t.artistId
        ? [{ label: "Go to artist", icon: <User size={16} />, onClick: () => p.setRoute({ kind: "collection", coll: { kind: "artist", id: t.artistId!, title: t.artist.split(",")[0] } }) }]
        : []),
      ...(t.albumId
        ? [{ label: "Go to album", icon: <Disc3 size={16} />, onClick: () => p.setRoute({ kind: "collection", coll: { kind: "album", id: t.albumId!, title: t.album ?? "Album", thumbnail: t.thumbnail } }) }]
        : []),
      { label: "divider2", divider: true },
      downloaded
        ? { label: "Remove download", icon: <Trash2 size={16} />, onClick: () => void p.removeDownload(t.id) }
        : { label: "Download", icon: <Download size={16} />, onClick: () => void p.downloadTrack(t) },
    ];
    open(e, items);
  };
}

export function usePlayCollection() {
  const { playTrack, notify } = usePulse();
  return async (c: Coll) => {
    try {
      const page = await fetchCollectionPage(c.kind, c.id);
      if (page.tracks[0]) playTrack(page.tracks[0], page.tracks);
      else notify("Nothing to play here");
    } catch {
      notify("Couldn't load this right now");
    }
  };
}

/* ---------------- Track table ---------------- */

export function TrackTable({
  tracks,
  playlistId,
  showAlbum = true,
  showCover = true,
  numbered = true,
  extra,
}: {
  tracks: Track[];
  playlistId?: string;
  showAlbum?: boolean;
  showCover?: boolean;
  numbered?: boolean;
  extra?: (t: Track, i: number) => React.ReactNode;
}) {
  const { currentTrack, isPlaying, playTrack, togglePlayPause, isLiked, toggleLike, setRoute, downloads } = usePulse();
  const openMenu = useTrackMenu();
  const [selected, setSelected] = useState<string | null>(null);
  showAlbum = showAlbum && tracks.some((t) => t.album);
  const cls = `track-table ${showAlbum ? "with-album" : ""}`;

  return (
    <div className={cls} role="grid">
      <div className="tt-head" role="row">
        <span className="tt-num">#</span>
        <span>Title</span>
        {showAlbum && <span>Album</span>}
        <span />
        <span className="tt-dur">
          <Clock3 size={16} />
        </span>
        <span />
      </div>
      {tracks.map((t, i) => {
        const current = currentTrack?.id === t.id;
        const liked = isLiked(t.id);
        const key = `${t.id}-${i}`;
        return (
          <div
            key={key}
            role="row"
            className={`tt-row ${current ? "current" : ""} ${selected === key ? "selected" : ""}`}
            onClick={() => setSelected(key)}
            onDoubleClick={() => playTrack(t, tracks)}
            onContextMenu={(e) => {
              e.preventDefault();
              setSelected(key);
              openMenu(e, t, { playlistId });
            }}
          >
            <span className="tt-num">
              {current && isPlaying ? <Equalizer /> : <span className="tt-index">{numbered ? i + 1 : "•"}</span>}
              <button
                className="tt-play"
                aria-label={current && isPlaying ? "Pause" : `Play ${t.title}`}
                onClick={(e) => {
                  e.stopPropagation();
                  if (current) togglePlayPause();
                  else playTrack(t, tracks);
                }}
              >
                {current && isPlaying ? <Pause size={15} fill="currentColor" strokeWidth={0} /> : <Play size={15} fill="currentColor" strokeWidth={0} />}
              </button>
            </span>
            <span className="tt-main">
              {showCover && <Cover src={t.thumbnail} className="tt-cover" />}
              <span className="tt-text">
                <span className="tt-title" dir="auto">
                  {t.title}
                </span>
                <span className="tt-artist" dir="auto">
                  {t.video && <span className="badge">VIDEO</span>}
                  {downloads.some((d) => d.id === t.id) && (
                    <span className="dl-dot" title="Downloaded">
                      <Download size={10} strokeWidth={3} />
                    </span>
                  )}
                  {t.artistId ? (
                    <a
                      onClick={(e) => {
                        e.stopPropagation();
                        setRoute({ kind: "collection", coll: { kind: "artist", id: t.artistId!, title: t.artist.split(",")[0] } });
                      }}
                    >
                      {t.artist}
                    </a>
                  ) : (
                    t.artist
                  )}
                </span>
              </span>
            </span>
            {showAlbum && (
              <span className="tt-album" dir="auto">
                {t.album && t.albumId ? (
                  <a
                    onClick={(e) => {
                      e.stopPropagation();
                      setRoute({ kind: "collection", coll: { kind: "album", id: t.albumId!, title: t.album!, thumbnail: t.thumbnail } });
                    }}
                  >
                    {t.album}
                  </a>
                ) : (
                  t.album ?? ""
                )}
              </span>
            )}
            <span className="tt-like">
              {extra?.(t, i)}
              <button
                className={`icon-btn like ${liked ? "on" : ""}`}
                aria-label={liked ? "Remove from Liked Songs" : "Save to Liked Songs"}
                onClick={(e) => {
                  e.stopPropagation();
                  toggleLike(t);
                }}
              >
                <Heart size={16} fill={liked ? "currentColor" : "none"} />
              </button>
            </span>
            <span className="tt-dur">{t.seconds > 0 ? formatClock(t.seconds) : ""}</span>
            <span className="tt-more">
              <button
                className="icon-btn"
                aria-label={`More options for ${t.title}`}
                onClick={(e) => {
                  e.stopPropagation();
                  openMenu(e, t, { playlistId });
                }}
              >
                <MoreHorizontal size={18} />
              </button>
            </span>
          </div>
        );
      })}
    </div>
  );
}

/* ---------------- Cards & shelves ---------------- */

export function Card({
  title,
  subtitle,
  image,
  round,
  onOpen,
  onPlay,
  playing,
  icon,
  onContextMenu,
}: {
  title: string;
  subtitle?: string | null;
  image?: string | null;
  round?: boolean;
  onOpen: () => void;
  onPlay?: () => void;
  playing?: boolean;
  icon?: React.ReactNode;
  onContextMenu?: (e: React.MouseEvent) => void;
}) {
  return (
    <div className="card" onClick={onOpen} onContextMenu={onContextMenu} role="button" tabIndex={0} onKeyDown={(e) => e.key === "Enter" && onOpen()}>
      <div className="card-art">
        <Cover src={image} round={round} icon={icon} />
        {onPlay && <PlayCircle className={`card-play ${playing ? "show" : ""}`} playing={playing} onClick={onPlay} />}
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

export function TrackCard({ t, list }: { t: Track; list: Track[] }) {
  const { currentTrack, isPlaying, playTrack, togglePlayPause } = usePulse();
  const openMenu = useTrackMenu();
  const current = currentTrack?.id === t.id;
  const play = () => (current ? togglePlayPause() : playTrack(t, list));
  return (
    <Card
      title={t.title}
      subtitle={t.artist}
      image={t.thumbnail}
      onOpen={play}
      onPlay={play}
      playing={current && isPlaying}
      onContextMenu={(e) => {
        e.preventDefault();
        openMenu(e, t);
      }}
    />
  );
}

export function CollCard({ c }: { c: Coll }) {
  const { setRoute } = usePulse();
  const playColl = usePlayCollection();
  const kindLabel = c.kind === "artist" ? "Artist" : c.kind === "album" ? "Album" : "Playlist";
  return (
    <Card
      title={c.title}
      subtitle={c.kind === "artist" ? "Artist" : c.subtitle ? c.subtitle : kindLabel}
      image={c.thumbnail}
      round={c.kind === "artist"}
      onOpen={() => setRoute({ kind: "collection", coll: c })}
      onPlay={() => void playColl(c)}
    />
  );
}

export function Shelf({
  title,
  subtitle,
  children,
  onShowAll,
}: {
  title: string;
  subtitle?: string;
  children: React.ReactNode;
  onShowAll?: () => void;
}) {
  const row = useRef<HTMLDivElement>(null);
  const [edges, setEdges] = useState({ left: false, right: false });
  const update = () => {
    const el = row.current;
    if (!el) return;
    setEdges({ left: el.scrollLeft > 4, right: el.scrollLeft + el.clientWidth < el.scrollWidth - 4 });
  };
  useEffect(() => {
    update();
    const el = row.current;
    if (!el) return;
    const ro = new ResizeObserver(update);
    ro.observe(el);
    return () => ro.disconnect();
  }, [children]);
  const scroll = (dir: number) => row.current?.scrollBy({ left: dir * row.current.clientWidth * 0.8, behavior: "smooth" });

  return (
    <section className="shelf">
      <header className="shelf-head">
        <div>
          {subtitle && <div className="shelf-kicker">{subtitle}</div>}
          <h2 className="shelf-title" onClick={onShowAll} style={{ cursor: onShowAll ? "pointer" : "default" }}>
            {title}
          </h2>
        </div>
        <div className="shelf-tools">
          {onShowAll && (
            <button className="show-all" onClick={onShowAll}>
              Show all
            </button>
          )}
          <button className="shelf-arrow" disabled={!edges.left} onClick={() => scroll(-1)} aria-label="Scroll left">
            <ChevronLeft size={18} />
          </button>
          <button className="shelf-arrow" disabled={!edges.right} onClick={() => scroll(1)} aria-label="Scroll right">
            <ChevronRight size={18} />
          </button>
        </div>
      </header>
      <div className="shelf-row" ref={row} onScroll={update}>
        {children}
      </div>
    </section>
  );
}

export function CardGrid({ children }: { children: React.ReactNode }) {
  return <div className="card-grid">{children}</div>;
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

