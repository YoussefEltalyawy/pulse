import { useEffect, useMemo, useState } from "react";
import { ArrowDownCircle, CheckCircle2, Clock, Disc3, Heart, ListEnd, MoreHorizontal, Pencil, PlusCircle, Shuffle, Trash2, UserCheck } from "lucide-react";
import { fetchCollectionPage, type CollectionPage } from "../lib/engine";
import { usePulse } from "../lib/store";
import { formatTotal, type Coll, type Track } from "../lib/types";
import { useArtworkColor } from "../lib/useArtworkColor";
import { ActionBar, Hero, Page, PageBody } from "./page";
import { CardGrid, CollCard, Cover, EmptyState, LikedCover, Mosaic, PlayCircle, Shelf, SkeletonRows, TrackTable, useMenu } from "./ui";

function songsMeta(tracks: Track[]): string {
  const total = tracks.reduce((s, t) => s + (t.seconds || 0), 0);
  const n = `${tracks.length} ${tracks.length === 1 ? "song" : "songs"}`;
  return total > 0 ? `${n}, ${formatTotal(total)}` : n;
}

function usePlayState(tracks: Track[]) {
  const { currentTrack, isPlaying, playTrack, togglePlayPause } = usePulse();
  const inList = !!currentTrack && tracks.some((t) => t.id === currentTrack.id);
  return {
    playing: inList && isPlaying,
    play: () => {
      if (inList) togglePlayPause();
      else if (tracks[0]) playTrack(tracks[0], tracks);
    },
    shuffle: () => {
      const s = [...tracks].sort(() => Math.random() - 0.5);
      if (s[0]) playTrack(s[0], s);
    },
  };
}

function ListActions({ tracks, extra }: { tracks: Track[]; extra?: React.ReactNode }) {
  const { playing, play, shuffle } = usePlayState(tracks);
  return (
    <ActionBar>
      <PlayCircle size={56} playing={playing} onClick={play} />
      <button className="icon-btn xl" onClick={shuffle} disabled={!tracks.length} title="Shuffle play" aria-label="Shuffle play">
        <Shuffle size={28} />
      </button>
      {extra}
    </ActionBar>
  );
}

export function CollectionView({ coll }: { coll: Coll }) {
  const p = usePulse();
  const openMenu = useMenu();
  const [data, setData] = useState<CollectionPage | null>(null);
  const [error, setError] = useState(false);
  const [showAll, setShowAll] = useState(false);
  const thumb = data?.thumbnail || coll.thumbnail;
  const tint = useArtworkColor(thumb);
  const tracks = data?.tracks ?? [];
  const { playing, play } = usePlayState(tracks);
  const saved = p.isSaved(coll);
  const isArtist = coll.kind === "artist";

  useEffect(() => {
    setData(null);
    setError(false);
    setShowAll(false);
    let alive = true;
    void fetchCollectionPage(coll.kind, coll.id)
      .then((d) => alive && setData(d))
      .catch(() => alive && setError(true));
    return () => {
      alive = false;
    };
  }, [coll.kind, coll.id]);

  const title = data?.title || coll.title;
  const label = isArtist ? "Artist" : coll.kind === "album" ? "Album" : "Playlist";
  const savedColl: Coll = { ...coll, title, thumbnail: thumb ?? null, subtitle: data?.subtitle ?? coll.subtitle ?? null };

  const more = (e: React.MouseEvent) =>
    openMenu(e, [
      { label: "Add to queue", icon: <ListEnd size={16} />, onClick: () => tracks.forEach((t) => p.addToQueue(t)) },
      {
        label: "Save as playlist",
        icon: <PlusCircle size={16} />,
        onClick: () => {
          const pl = p.createPlaylist(title);
          tracks.forEach((t) => p.addToPlaylist(pl.id, t));
        },
      },
      { label: "Download all", icon: <ArrowDownCircle size={16} />, onClick: () => tracks.forEach((t) => void p.downloadTrack(t)) },
    ]);

  return (
    <Page tint={tint} title={title} onPlay={play} playing={playing}>
      {isArtist ? (
        <Hero tint={tint} backdrop={thumb} label="Artist" title={title} meta={data ? `${tracks.length} popular songs` : undefined} />
      ) : (
        <Hero
          tint={tint}
          art={<Cover src={thumb} className="hero-cover" />}
          label={label}
          title={title}
          meta={
            <>
              {(data?.subtitle || coll.subtitle) && <strong>{data?.subtitle || coll.subtitle}</strong>}
              {data?.meta && <span>{data.meta}</span>}
              {data && <span>{songsMeta(tracks)}</span>}
            </>
          }
        />
      )}
      <PageBody tint={tint}>
        <ActionBar>
          <PlayCircle size={56} playing={playing} onClick={play} />
          {isArtist ? (
            <button className={`btn-outline ${saved ? "on" : ""}`} onClick={() => p.toggleSaved(savedColl)}>
              {saved ? (
                <>
                  <UserCheck size={16} /> Following
                </>
              ) : (
                "Follow"
              )}
            </button>
          ) : (
            <button className={`icon-btn xl save ${saved ? "on" : ""}`} onClick={() => p.toggleSaved(savedColl)} title={saved ? "Remove from Your Library" : "Save to Your Library"} aria-label="Save to Your Library">
              {saved ? <CheckCircle2 size={32} fill="currentColor" stroke="#000" /> : <PlusCircle size={32} />}
            </button>
          )}
          <button className="icon-btn xl" onClick={more} aria-label="More options" disabled={!tracks.length}>
            <MoreHorizontal size={30} />
          </button>
        </ActionBar>

        {error ? (
          <EmptyState icon={<Disc3 size={40} />} title="Couldn't load this page" body="Check your connection and try again." />
        ) : !data ? (
          <SkeletonRows count={10} />
        ) : isArtist ? (
          <>
            <h2 className="section-h2">Popular</h2>
            <TrackTable tracks={showAll ? tracks : tracks.slice(0, 5)} showAlbum={false} />
            {tracks.length > 5 && (
              <button className="see-more" onClick={() => setShowAll((v) => !v)}>
                {showAll ? "Show less" : "See more"}
              </button>
            )}
            {data.albums.length > 0 && (
              <Shelf title="Discography">
                {data.albums.map((c) => (
                  <CollCard key={c.id} c={c} />
                ))}
              </Shelf>
            )}
          </>
        ) : (
          <TrackTable tracks={tracks} showAlbum={coll.kind !== "album"} showCover={coll.kind !== "album"} />
        )}
      </PageBody>
    </Page>
  );
}

export function LibraryDetailView({ kind, playlistId }: { kind: "liked" | "history" | "saved" | "downloads" | "playlist"; playlistId?: string }) {
  const p = usePulse();
  const openMenu = useMenu();
  const [renaming, setRenaming] = useState(false);
  const [name, setName] = useState("");
  const playlist = kind === "playlist" ? p.playlists.find((x) => x.id === playlistId) : undefined;

  const downloadTracks = useMemo(() => {
    const known = new Map<string, Track>();
    for (const t of [...p.likes, ...p.history, ...p.playlists.flatMap((x) => x.tracks)]) known.set(t.id, t);
    return p.downloads.map((d) => known.get(d.id) ?? { id: d.id, title: d.id, artist: "Offline track", seconds: 0 });
  }, [p.downloads, p.likes, p.history, p.playlists]);

  const tracks = kind === "liked" ? p.likes : kind === "history" ? p.history : kind === "downloads" ? downloadTracks : playlist?.tracks ?? [];
  const tintBase = kind === "liked" ? "#1d4d5c" : kind === "history" ? "#3a3550" : kind === "downloads" ? "#1f4d3a" : undefined;
  const autoTint = useArtworkColor(tintBase ? null : tracks[0]?.thumbnail);
  const tint = tintBase ?? autoTint;
  const { playing, play } = usePlayState(tracks);
  const owner = p.session?.user.displayName || p.prefs.userName || "You";

  if (kind === "saved") {
    return (
      <Page tint="#2b2b2b" title="Saved">
        <div className="page-pad">
          <h1 className="page-h1">Saved</h1>
          {p.saved.length === 0 ? (
            <EmptyState icon={<Heart size={40} />} title="Nothing saved yet" body="Save albums, playlists and artists to find them here." />
          ) : (
            <CardGrid>
              {p.saved.map((c) => (
                <CollCard key={`${c.kind}:${c.id}`} c={c} />
              ))}
            </CardGrid>
          )}
        </div>
      </Page>
    );
  }

  if (kind === "playlist" && !playlist) {
    return (
      <Page tint="#2b2b2b">
        <EmptyState icon={<Disc3 size={40} />} title="Playlist not found" body="It may have been deleted on another device." />
      </Page>
    );
  }

  const title = kind === "liked" ? "Liked Songs" : kind === "history" ? "Recently Played" : kind === "downloads" ? "Downloaded" : playlist!.name;
  const art =
    kind === "liked" ? (
      <LikedCover size={232} />
    ) : kind === "history" ? (
      <div className="tile-icon recent hero-cover">
        <Clock size={84} />
      </div>
    ) : kind === "downloads" ? (
      <div className="tile-icon dl hero-cover">
        <ArrowDownCircle size={84} />
      </div>
    ) : (
      <Mosaic tracks={tracks} size={232} />
    );

  const startRename = () => {
    if (!playlist) return;
    setName(playlist.name);
    setRenaming(true);
  };

  return (
    <Page tint={tint} title={title} onPlay={play} playing={playing}>
      <Hero
        tint={tint}
        art={<div className="hero-cover-wrap">{art}</div>}
        label={kind === "history" ? "Your history" : kind === "downloads" ? "Offline" : "Playlist"}
        title={title}
        onTitleClick={playlist ? startRename : undefined}
        meta={
          <>
            <span className="owner-dot">{owner.slice(0, 1).toUpperCase()}</span>
            <strong>{owner}</strong>
            <span>{songsMeta(tracks)}</span>
          </>
        }
      />
      <PageBody tint={tint}>
        <ListActions
          tracks={tracks}
          extra={
            playlist && (
              <button
                className="icon-btn xl"
                aria-label="More options"
                onClick={(e) =>
                  openMenu(e, [
                    { label: "Rename", icon: <Pencil size={16} />, onClick: startRename },
                    { label: "Add all to queue", icon: <ListEnd size={16} />, onClick: () => tracks.forEach((t) => p.addToQueue(t)) },
                    { label: "d", divider: true },
                    {
                      label: "Delete playlist",
                      icon: <Trash2 size={16} />,
                      danger: true,
                      onClick: () => {
                        p.deletePlaylist(playlist.id);
                        p.setRoute({ kind: "home" });
                      },
                    },
                  ])
                }
              >
                <MoreHorizontal size={30} />
              </button>
            )
          }
        />
        {renaming && playlist && (
          <form
            className="rename"
            onSubmit={(e) => {
              e.preventDefault();
              p.renamePlaylist(playlist.id, name);
              setRenaming(false);
            }}
          >
            <input autoFocus value={name} onChange={(e) => setName(e.target.value)} onKeyDown={(e) => e.key === "Escape" && setRenaming(false)} />
            <button className="btn-accent sm">Save</button>
          </form>
        )}
        {tracks.length === 0 ? (
          <EmptyState
            icon={kind === "liked" ? <Heart size={40} /> : <Disc3 size={40} />}
            title={kind === "liked" ? "Songs you like will appear here" : kind === "downloads" ? "No downloads yet" : "Let's find something for your playlist"}
            body={kind === "liked" ? "Save songs by tapping the heart icon." : "Right-click any song and choose Add to playlist."}
            action={
              <button className="btn-white" onClick={() => p.setRoute({ kind: "search" })}>
                Find songs
              </button>
            }
          />
        ) : (
          <TrackTable tracks={tracks} playlistId={playlist?.id} />
        )}
        {kind === "history" && tracks.length > 0 && (
          <button className="see-more" onClick={p.clearHistory}>
            Clear listening history
          </button>
        )}
      </PageBody>
    </Page>
  );
}
