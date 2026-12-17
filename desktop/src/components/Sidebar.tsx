import React, { useMemo, useState } from "react";
import { ArrowDownCircle, Clock, Library, Pin, Plus, Search, Volume2, X } from "lucide-react";
import { usePulse, type NavRoute } from "../lib/store";
import { Cover, LikedCover, Mosaic } from "./ui";

type Filter = "all" | "playlists" | "albums" | "artists";

interface Row {
  key: string;
  title: string;
  sub: string;
  art: React.ReactNode;
  route: NavRoute;
  pinned?: boolean;
  kind: Filter;
}

export function Sidebar() {
  const { route, setRoute, playlists, likes, history, downloads, saved, createPlaylist, currentTrack, isPlaying } = usePulse();
  const [filter, setFilter] = useState<Filter>("all");
  const [query, setQuery] = useState("");
  const [searching, setSearching] = useState(false);
  const [creating, setCreating] = useState(false);
  const [newName, setNewName] = useState("");

  const rows: Row[] = useMemo(() => {
    const list: Row[] = [
      { key: "liked", title: "Liked Songs", sub: `Playlist • ${likes.length} ${likes.length === 1 ? "song" : "songs"}`, art: <LikedCover />, route: { kind: "liked" }, pinned: true, kind: "playlists" },
      {
        key: "history",
        title: "Recently Played",
        sub: `${history.length} songs`,
        art: (
          <div className="tile-icon recent">
            <Clock size={20} />
          </div>
        ),
        route: { kind: "history" },
        kind: "playlists",
      },
    ];
    if (downloads.length > 0) {
      list.push({
        key: "downloads",
        title: "Downloaded",
        sub: `${downloads.length} offline songs`,
        art: (
          <div className="tile-icon dl">
            <ArrowDownCircle size={22} />
          </div>
        ),
        route: { kind: "downloads" },
        kind: "playlists",
      });
    }
    for (const p of playlists) {
      list.push({
        key: `pl:${p.id}`,
        title: p.name,
        sub: `Playlist • ${p.tracks.length} ${p.tracks.length === 1 ? "song" : "songs"}`,
        art: <Mosaic tracks={p.tracks} />,
        route: { kind: "playlist", id: p.id },
        kind: "playlists",
      });
    }
    for (const c of saved) {
      const kind: Filter = c.kind === "artist" ? "artists" : c.kind === "album" ? "albums" : "playlists";
      const label = c.kind === "artist" ? "Artist" : c.kind === "album" ? "Album" : "Playlist";
      list.push({
        key: `c:${c.kind}:${c.id}`,
        title: c.title,
        sub: c.kind === "artist" ? label : `${label}${c.subtitle ? ` • ${c.subtitle}` : ""}`,
        art: <Cover src={c.thumbnail} round={c.kind === "artist"} />,
        route: { kind: "collection", coll: c },
        kind,
      });
    }
    return list;
  }, [likes.length, history.length, downloads.length, playlists, saved]);

  const shown = rows.filter(
    (r) => (filter === "all" || r.kind === filter) && (!query.trim() || r.title.toLowerCase().includes(query.trim().toLowerCase()))
  );

  const isActive = (r: Row) => {
    if (r.route.kind !== route.kind) return false;
    if (r.route.kind === "playlist" && route.kind === "playlist") return r.route.id === route.id;
    if (r.route.kind === "collection" && route.kind === "collection") return r.route.coll.id === route.coll.id;
    return true;
  };
  const playingFrom = (r: Row) => isPlaying && currentTrack && r.route.kind === "liked" && likes.some((t) => t.id === currentTrack.id);

  const submitNew = (e: React.FormEvent) => {
    e.preventDefault();
    const p = createPlaylist(newName || `My Playlist #${playlists.length + 1}`);
    setNewName("");
    setCreating(false);
    setRoute({ kind: "playlist", id: p.id });
  };

  return (
    <aside className="sidebar panel">
      <div className="lib-head">
        <button className="lib-title" onClick={() => setFilter("all")}>
          <Library size={24} />
          <span>Your Library</span>
        </button>
        <button className="create-btn" onClick={() => setCreating((v) => !v)} aria-label="Create playlist" title="Create playlist">
          <Plus size={18} /> <span>Create</span>
        </button>
      </div>

      {creating && (
        <form className="create-form" onSubmit={submitNew}>
          <input
            autoFocus
            placeholder={`My Playlist #${playlists.length + 1}`}
            value={newName}
            onChange={(e) => setNewName(e.target.value)}
            onKeyDown={(e) => e.key === "Escape" && setCreating(false)}
          />
          <button className="btn-accent sm">Create</button>
        </form>
      )}

      <div className="chips">
        {filter !== "all" && (
          <button className="chip icon" onClick={() => setFilter("all")} aria-label="Clear filter">
            <X size={14} />
          </button>
        )}
        {(["playlists", "albums", "artists"] as Filter[])
          .filter((f) => filter === "all" || filter === f)
          .map((f) => (
            <button key={f} className={`chip ${filter === f ? "active" : ""}`} onClick={() => setFilter(filter === f ? "all" : f)}>
              {f[0].toUpperCase() + f.slice(1)}
            </button>
          ))}
      </div>

      <div className="lib-tools">
        {searching ? (
          <div className="lib-search">
            <Search size={15} />
            <input autoFocus placeholder="Search in Your Library" value={query} onChange={(e) => setQuery(e.target.value)} onBlur={() => !query && setSearching(false)} />
          </div>
        ) : (
          <button className="icon-btn" onClick={() => setSearching(true)} aria-label="Search in Your Library">
            <Search size={16} />
          </button>
        )}
        <span className="lib-sort">Recents</span>
      </div>

      <div className="lib-list">
        {shown.map((r) => {
          const active = isActive(r);
          return (
            <button key={r.key} className={`lib-row ${active ? "active" : ""}`} onClick={() => setRoute(r.route)}>
              <span className="lib-art">{r.art}</span>
              <span className="lib-text">
                <span className={`lib-name ${playingFrom(r) ? "accent" : ""}`} dir="auto">
                  {r.title}
                </span>
                <span className="lib-sub" dir="auto">
                  {r.pinned && <Pin size={12} className="pin" fill="currentColor" />}
                  {r.sub}
                </span>
              </span>
              {playingFrom(r) && <Volume2 size={16} className="accent" />}
            </button>
          );
        })}
        {shown.length === 0 && <div className="lib-empty">Nothing here yet.</div>}
      </div>
    </aside>
  );
}
