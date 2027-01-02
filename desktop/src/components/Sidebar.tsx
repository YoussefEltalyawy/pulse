import React, { useMemo, useRef, useState } from "react";
import { ListMusic, Pencil, Trash2 } from "./glyphs";
import { fetchCollectionPage } from "../lib/engine";
import { routeKey, type NavRoute } from "../lib/nav";
import { player, usePlayer } from "../lib/player";
import { usePulse } from "../lib/store";
import { notify } from "../lib/toast";
import type { Track } from "../lib/types";
import { ClockIcon, CloseIcon, DownloadedIcon, LibraryFilledIcon, LibraryIcon, PauseIcon, PinIcon, PlayIcon, PlusIcon, SearchIcon, SpeakerOnIcon } from "./icons";
import { Cover, LikedCover, Mosaic, useMenu, type MenuItem } from "./ui";

export type Filter = "playlists" | "albums" | "artists" | "downloaded";

export interface Row {
  key: string;
  title: string;
  sub: string;
  art: React.ReactNode;
  route: NavRoute;
  pinned?: boolean;
  round?: boolean;
  kind: Filter;
  load: () => Promise<Track[]>;
  menu?: () => MenuItem[];
}

const songs = (n: number) => `${n} ${n === 1 ? "song" : "songs"}`;
const MIN = 260;
const MAX = 460;

/** Everything in the library, as rows for a sidebar, and how to play one of them. */
export function useLibrary() {
  const p = usePulse();
  const { route, setRoute, playlists, likes, history, downloads, saved, createPlaylist } = p;
  const playingKey = usePlayer((s) => (s.playing ? s.source?.key : undefined));
  const sourceKey = usePlayer((s) => s.source?.key);
  const rows: Row[] = useMemo(() => {
    const list: Row[] = [
      { key: "liked", title: "Liked Songs", sub: `Playlist • ${songs(likes.length)}`, art: <LikedCover />, route: { kind: "liked" }, pinned: true, kind: "playlists", load: async () => likes },
    ];
    if (history.length)
      list.push({
        key: "history",
        title: "Recently Played",
        sub: songs(history.length),
        art: (
          <div className="tile-icon">
            <ClockIcon size={20} />
          </div>
        ),
        route: { kind: "history" },
        pinned: true,
        kind: "playlists",
        load: async () => history,
      });
    if (downloads.length)
      list.push({
        key: "downloads",
        title: "Downloads",
        sub: songs(downloads.length),
        art: (
          <div className="tile-icon">
            <DownloadedIcon size={22} />
          </div>
        ),
        route: { kind: "downloads" },
        pinned: true,
        kind: "downloaded",
        load: async () => downloads.map((d) => d.track).filter((t): t is Track => !!t),
      });
    for (const pl of playlists)
      list.push({
        key: `playlist:${pl.id}`,
        title: pl.name,
        sub: `Playlist • ${songs(pl.tracks.length)}`,
        art: <Mosaic tracks={pl.tracks} />,
        route: { kind: "playlist", id: pl.id },
        kind: "playlists",
        load: async () => pl.tracks,
        menu: () => [
          { label: "Add to queue", icon: <ListMusic size={16} />, onClick: () => (player.addToQueue(...pl.tracks), notify("Added to queue")) },
          { label: "Rename", icon: <Pencil size={16} />, onClick: () => setRoute({ kind: "playlist", id: pl.id }) },
          { label: "d", divider: true },
          {
            label: "Delete",
            icon: <Trash2 size={16} />,
            onClick: () => {
              p.deletePlaylist(pl.id);
              if (routeKey(route) === `playlist:${pl.id}`) setRoute({ kind: "home" });
            },
          },
        ],
      });
    for (const c of saved) {
      const label = c.kind === "artist" ? "Artist" : c.kind === "album" ? "Album" : "Playlist";
      list.push({
        key: `collection:${c.kind}:${c.id}`,
        title: c.title,
        sub: c.kind === "artist" ? label : `${label}${c.subtitle ? ` • ${c.subtitle}` : ""}`,
        art: <Cover src={c.thumbnail} px={96} round={c.kind === "artist"} />,
        route: { kind: "collection", coll: c },
        kind: c.kind === "artist" ? "artists" : c.kind === "album" ? "albums" : "playlists",
        load: () => fetchCollectionPage(c.kind, c.id).then((x) => x.tracks),
        menu: () => [{ label: c.kind === "artist" ? "Unfollow" : "Remove from Your Library", icon: <CloseIcon size={14} />, onClick: () => p.toggleSaved(c) }],
      });
    }
    return list;
  }, [likes, history, downloads, playlists, saved, route]);

  const create = () => {
    const pl = createPlaylist(`My Playlist #${playlists.length + 1}`);
    setRoute({ kind: "playlist", id: pl.id });
  };
  const play = (r: Row) => {
    if (sourceKey === r.key) return player.toggle();
    void r
      .load()
      .then((t) => (t.length ? player.playList(t, { key: r.key, title: r.title, route: r.route }) : notify("There's nothing to play here")))
      .catch(() => notify("Couldn't load this. Check your connection."));
  };
  return { rows, create, play, playingKey, sourceKey };
}

export function Sidebar({ width, setWidth }: { width: number; setWidth: (w: number) => void }) {
  const { route, setRoute, playlists } = usePulse();
  const { rows, create, play, playingKey, sourceKey } = useLibrary();
  const openMenu = useMenu();
  const [filter, setFilter] = useState<Filter | null>(null);
  const [query, setQuery] = useState("");
  const [searching, setSearching] = useState(false);
  const narrow = width < MIN;

  const q = query.trim().toLowerCase();
  const shown = rows.filter((r) => (!filter || r.kind === filter) && (!q || r.title.toLowerCase().includes(q)));
  const here = routeKey(route);

  // drag the edge to resize; far enough in, only the covers stay
  const drag = useRef(false);
  const edge = (
    <div
      className="resizer"
      onPointerDown={(e) => {
        drag.current = true;
        e.currentTarget.setPointerCapture(e.pointerId);
      }}
      onPointerMove={(e) => {
        if (!drag.current) return;
        const w = e.clientX - 8;
        setWidth(w < 180 ? 72 : Math.max(MIN, Math.min(MAX, w)));
      }}
      onPointerUp={() => (drag.current = false)}
    />
  );

  const filters: Array<[Filter, string]> = [
    ["playlists", "Playlists"],
    ["albums", "Albums"],
    ["artists", "Artists"],
  ];

  return (
    <aside className={`sidebar panel ${narrow ? "narrow" : ""}`}>
      <div className="lib-head">
        <button className="lib-title" onClick={() => setWidth(narrow ? 320 : 72)} data-tip={narrow ? "Open Your Library" : "Collapse Your Library"} aria-label="Your Library">
          {narrow ? <LibraryIcon size={24} /> : <LibraryFilledIcon size={24} />}
          <span>Your Library</span>
        </button>
        <button className="create-btn" onClick={create} data-tip="Create a playlist" aria-label="Create a playlist">
          <PlusIcon size={16} /> <span>Create</span>
        </button>
      </div>
      {!narrow && (
        <>
          <div className="chips lib-chips">
            {filter && (
              <button className="chip icon" onClick={() => setFilter(null)} aria-label="Clear filter">
                <CloseIcon size={12} />
              </button>
            )}
            {filters
              .filter(([f]) => !filter || filter === f)
              .map(([f, label]) => (
                <button key={f} className={`chip ${filter === f ? "active" : ""}`} onClick={() => setFilter(filter === f ? null : f)}>
                  {label}
                </button>
              ))}
          </div>
          <div className="lib-tools">
            <div className={`lib-search ${searching || query ? "open" : ""}`}>
              <button className="icon-btn" onClick={() => setSearching(true)} data-tip="Search in Your Library" aria-label="Search in Your Library">
                <SearchIcon size={16} />
              </button>
              {(searching || query) && (
                <input autoFocus placeholder="Search in Your Library" value={query} onChange={(e) => setQuery(e.target.value)} onBlur={() => setSearching(false)} onKeyDown={(e) => e.key === "Escape" && (setQuery(""), setSearching(false))} />
              )}
            </div>
            <span className="lib-sort">Recents</span>
          </div>
        </>
      )}
      <div className="lib-list scroll">
        {shown.map((r) => {
          const on = sourceKey === r.key;
          const live = playingKey === r.key;
          return (
            <div
              key={r.key}
              role="button"
              tabIndex={0}
              className={`lib-row ${here === r.key ? "active" : ""}`}
              data-tip={narrow ? r.title : undefined}
              data-tip-side="right"
              onClick={() => setRoute(r.route)}
              onDoubleClick={() => !on && play(r)}
              onKeyDown={(e) => e.key === "Enter" && setRoute(r.route)}
              onContextMenu={(e) => {
                e.preventDefault();
                openMenu(e, [{ label: live ? "Pause" : "Play", icon: live ? <PauseIcon size={16} /> : <PlayIcon size={16} />, onClick: () => play(r) }, ...(r.menu?.() ?? [])]);
              }}
            >
              <span className="lib-art">
                {r.art}
                {!narrow && (
                  <button
                    className={`art-play ${r.kind === "artists" ? "round" : ""}`}
                    aria-label={live ? "Pause" : `Play ${r.title}`}
                    onClick={(e) => {
                      e.stopPropagation();
                      play(r);
                    }}
                  >
                    {live ? <PauseIcon size={20} /> : <PlayIcon size={20} />}
                  </button>
                )}
              </span>
              {!narrow && (
                <>
                  <span className="lib-text">
                    <span className={`lib-name ${on ? "accent" : ""}`} dir="auto">
                      {r.title}
                    </span>
                    <span className="lib-sub">
                      {r.pinned && <PinIcon size={12} className="accent" />}
                      <span dir="auto">{r.sub}</span>
                    </span>
                  </span>
                  {live && <SpeakerOnIcon size={16} className="accent" />}
                </>
              )}
            </div>
          );
        })}
        {!shown.length && !narrow && <div className="lib-empty">{q ? `Couldn't find "${query.trim()}"` : "Nothing here yet."}</div>}
        {!narrow && !playlists.length && !q && !filter && (
          <div className="lib-card">
            <strong>Create your first playlist</strong>
            <span>It's easy, just press the button.</span>
            <button className="btn-white sm" onClick={create}>
              Create playlist
            </button>
          </div>
        )}
      </div>
      {edge}
    </aside>
  );
}
