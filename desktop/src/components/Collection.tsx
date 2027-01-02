import { useEffect, useMemo, useState } from "react";
import { Disc3, ListEnd, ListPlus, Pencil, Trash2 } from "./glyphs";
import { firstArtist } from "../lib/artists";
import { fetchCollectionPage, fetchDiscography, peekCollection, type CollectionPage } from "../lib/engine";
import { artistRoute, routeKey } from "../lib/nav";
import { player, usePlayer, type PlaySource } from "../lib/player";
import { usePulse } from "../lib/store";
import { notify } from "../lib/toast";
import { formatTotal, type Coll, type Track } from "../lib/types";
import { useArtworkColor } from "../lib/useArtworkColor";
import { AddedIcon, AddIcon, ClockIcon, DownloadedIcon, DownloadIcon, HeartIcon, MoreIcon, SearchIcon, ShuffleIcon, SpinnerIcon } from "./icons";
import { ActionBar, Hero, Page, PageBody } from "./page";
import { CardGrid, Chips, CollCard, collSource, Cover, EmptyState, LikedCover, Mosaic, PlayCircle, Shelf, SkeletonRows, TrackTable, useMenu, usePlaySource } from "./ui";

function songsMeta(tracks: Track[]): string {
  const total = tracks.reduce((s, t) => s + (t.seconds || 0), 0);
  const n = `${tracks.length} ${tracks.length === 1 ? "song" : "songs"}`;
  return total > 0 ? `${n}, ${formatTotal(total)}` : n;
}

/** Shuffle on or off for this list: pressing it while another list plays starts this one shuffled. */
function ShuffleButton({ tracks, source }: { tracks: Track[]; source: PlaySource }) {
  const on = usePlayer((s) => s.shuffle);
  const { here } = usePlaySource(source);
  return (
    <button
      className={`icon-btn xl toggle ${on ? "on" : ""}`}
      disabled={!tracks.length}
      onClick={() => (here ? player.toggleShuffle() : player.playList(tracks, source, true))}
      data-tip={here && on ? `Disable shuffle for ${source.title}` : `Shuffle ${source.title}`}
      aria-label="Shuffle"
    >
      <ShuffleIcon size={30} />
    </button>
  );
}

function DownloadAll({ tracks }: { tracks: Track[] }) {
  const { downloads, downloading, downloadMany, removeDownload } = usePulse();
  const have = new Set(downloads.map((d) => d.id));
  const all = tracks.length > 0 && tracks.every((t) => have.has(t.id));
  const busy = tracks.some((t) => downloading.has(t.id));
  return (
    <button
      className={`icon-btn xl ${all ? "on" : ""}`}
      disabled={!tracks.length || busy}
      onClick={() => (all ? tracks.forEach((t) => void removeDownload(t.id)) : void downloadMany(tracks))}
      data-tip={busy ? "Downloading" : all ? "Remove download" : "Download"}
      aria-label={all ? "Remove download" : "Download"}
    >
      {busy ? <SpinnerIcon size={28} /> : all ? <DownloadedIcon size={30} /> : <DownloadIcon size={30} />}
    </button>
  );
}

export function CollectionView({ coll }: { coll: Coll }) {
  const p = usePulse();
  const openMenu = useMenu();
  const [data, setData] = useState<CollectionPage | null>(() => peekCollection(coll.kind, coll.id));
  const [error, setError] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const thumb = data?.thumbnail || coll.thumbnail;
  const tint = useArtworkColor(thumb);
  const tracks = data?.tracks ?? [];
  const isArtist = coll.kind === "artist";
  const isAlbum = coll.kind === "album";
  const title = data?.title || coll.title;
  const source = collSource({ ...coll, title, thumbnail: thumb });
  const { playing, toggle } = usePlaySource(source);
  const play = () => tracks.length && toggle(tracks);
  const saved = p.isSaved(coll);

  useEffect(() => {
    if (data) return;
    setError(false);
    let alive = true;
    void fetchCollectionPage(coll.kind, coll.id)
      .then((d) => alive && setData(d))
      .catch(() => alive && setError(true));
    return () => {
      alive = false;
    };
  }, [attempt]);
  useEffect(() => player.prepare(tracks.slice(0, 1)), [data]);

  const label = isArtist ? "Artist" : isAlbum ? "Album" : "Playlist";
  const sub = data?.subtitle || coll.subtitle;
  const savedColl: Coll = { ...coll, id: data?.id ?? coll.id, title, thumbnail: thumb ?? null, subtitle: sub ?? null };
  const artist = isAlbum ? tracks.find((t) => t.artistId) : undefined;

  const more = (e: React.MouseEvent) =>
    openMenu(e, [
      { label: "Add to queue", icon: <ListEnd size={16} />, onClick: () => (player.addToQueue(...tracks), notify("Added to queue")) },
      {
        label: "Copy to a new playlist",
        icon: <ListPlus size={16} />,
        onClick: () => {
          const pl = p.createPlaylist(title);
          p.addManyToPlaylist(pl.id, tracks);
          p.setRoute({ kind: "playlist", id: pl.id });
        },
      },
      ...(artist ? [{ label: "Go to artist", icon: <Disc3 size={16} />, onClick: () => p.setRoute(artistRoute(artist.artistId!, artist.artist.split(",")[0])) }] : []),
    ]);

  return (
    <Page tint={tint} title={title} onPlay={play} playing={playing}>
      {isArtist ? (
        <Hero tint={tint} backdrop={thumb} label="Artist" title={title} />
      ) : (
        <Hero
          tint={tint}
          art={<Cover src={thumb} px={640} className="hero-cover" />}
          label={label}
          title={title}
          meta={
            <>
              {artist ? (
                <a dir="auto" onClick={() => p.setRoute(artistRoute(artist.artistId!, artist.artist.split(",")[0]))}>
                  <strong>{artist.artist}</strong>
                </a>
              ) : (
                sub && <strong dir="auto">{sub}</strong>
              )}
              {artist && sub && /\b(19|20)\d\d\b/.test(sub) && <span>{/\b(19|20)\d\d\b/.exec(sub)![0]}</span>}
              {data && <span>{songsMeta(tracks)}</span>}
            </>
          }
        />
      )}
      <PageBody tint={tint}>
        <ActionBar>
          <PlayCircle size={56} playing={playing} onClick={play} />
          <ShuffleButton tracks={tracks} source={source} />
          {isArtist ? (
            <button className="btn-outline" onClick={() => p.toggleSaved(savedColl)}>
              {saved ? "Following" : "Follow"}
            </button>
          ) : (
            <button className={`icon-btn xl ${saved ? "on" : ""}`} onClick={() => p.toggleSaved(savedColl)} data-tip={saved ? "Remove from Your Library" : "Save to Your Library"} aria-label={saved ? "Remove from Your Library" : "Save to Your Library"}>
              {saved ? <AddedIcon size={30} /> : <AddIcon size={30} />}
            </button>
          )}
          {!isArtist && <DownloadAll tracks={tracks} />}
          <button className="icon-btn xl" onClick={more} aria-label="More options" data-tip={`More options for ${title}`} disabled={!tracks.length}>
            <MoreIcon size={28} />
          </button>
        </ActionBar>

        {error ? (
          <EmptyState
            icon={<Disc3 size={40} />}
            title="Couldn't load this page"
            body="Check your connection and try again."
            action={
              <button className="btn-white" onClick={() => setAttempt((a) => a + 1)}>
                Try again
              </button>
            }
          />
        ) : !data ? (
          <SkeletonRows count={10} />
        ) : isArtist ? (
          <ArtistBody data={data} coll={{ ...coll, id: data.id ?? coll.id, title }} source={source} />
        ) : (
          <>
            <TrackTable tracks={tracks} source={source} showAlbum={!isAlbum} showCover={!isAlbum} />
            {artist && <MoreBy id={artist.artistId!} name={artist.artist.split(",")[0]} except={coll.id} />}
          </>
        )}
      </PageBody>
    </Page>
  );
}

const yearOf = (c: Coll) => Number(/\b(19|20)\d{2}\b/.exec(c.subtitle ?? "")?.[0]) || 0;
type Releases = { albums: Coll[]; singles: Coll[] };
const discographies = new Map<string, Releases>();

/** The releases on the artist's page first, and the complete list as soon as it has been collected. */
function useReleases(id: string, first?: Releases): { releases: Releases | null; complete: boolean } {
  const [all, setAll] = useState<Releases | null>(discographies.get(id) ?? null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    if (all) return;
    let alive = true;
    void fetchDiscography(id)
      .then((d) => {
        discographies.set(id, d);
        if (alive) setAll(d);
      })
      .catch(() => alive && setFailed(true));
    return () => {
      alive = false;
    };
  }, [id]);
  return { releases: all && (all.albums.length || all.singles.length) ? all : first ?? all, complete: !!all || failed };
}

function ArtistBody({ data, coll, source }: { data: CollectionPage; coll: Coll; source: PlaySource }) {
  const { setRoute, likes } = usePulse();
  const [more, setMore] = useState(false);
  const [kind, setKind] = useState<"popular" | "albums" | "singles">("popular");
  const { releases } = useReleases(coll.id, { albums: data.albums, singles: data.singles });
  const albums = releases?.albums ?? [];
  const singles = releases?.singles ?? [];
  const mine = likes.filter((t) => (t.artistId ? t.artistId === coll.id : firstArtist(t) === coll.title));
  const popular = useMemo(() => [...albums.slice(0, 8), ...singles.slice(0, 8)].sort((a, b) => yearOf(b) - yearOf(a)), [albums, singles]);
  const shown = (kind === "popular" ? popular : kind === "albums" ? albums : singles).slice(0, 20);
  const kinds: Array<[typeof kind, string]> = [["popular", "Latest releases"]];
  if (albums.length) kinds.push(["albums", "Albums"]);
  if (singles.length) kinds.push(["singles", "Singles and EPs"]);
  return (
    <>
      {data.tracks.length > 0 && (
        <section className="popular">
          <h2 className="section-h2">Popular</h2>
          <TrackTable tracks={data.tracks.slice(0, more ? 20 : 5)} source={source} head={false} />
          {data.tracks.length > 5 && (
            <button className="see-more" onClick={() => setMore((v) => !v)}>
              {more ? "Show less" : "See more"}
            </button>
          )}
        </section>
      )}
      {mine.length > 0 && (
        <div className="liked-by" role="button" onClick={() => player.playList(mine, { key: `liked:${coll.id}`, title: `Liked songs by ${coll.title}` })}>
          <LikedCover size={56} />
          <div>
            <strong>You liked {mine.length === 1 ? "1 song" : `${mine.length} songs`}</strong>
            <span dir="auto">By {coll.title}</span>
          </div>
        </div>
      )}
      {(albums.length > 0 || singles.length > 0) && (
        <Shelf swap={kinds.findIndex(([k]) => k === kind)} title="Discography" onShowAll={() => setRoute({ kind: "discography", coll })} head={<Chips options={kinds} value={kind} onChange={setKind} />}>
          {shown.map((c) => (
            <CollCard key={`${kind}${c.id}`} c={c} />
          ))}
        </Shelf>
      )}
    </>
  );
}

function MoreBy({ id, name, except }: { id: string; name: string; except: string }) {
  const { setRoute } = usePulse();
  const [list, setList] = useState<Coll[]>([]);
  useEffect(() => {
    let alive = true;
    void fetchCollectionPage("artist", id)
      .then((p) => alive && setList([...p.albums, ...p.singles].filter((c) => c.id !== except)))
      .catch(() => {});
    return () => {
      alive = false;
    };
  }, [id, except]);
  return list.length ? (
    <Shelf title={`More by ${name}`} onShowAll={() => setRoute({ kind: "discography", coll: { kind: "artist", id, title: name } })}>
      {list.map((c) => (
        <CollCard key={c.id} c={c} />
      ))}
    </Shelf>
  ) : null;
}

/** Everything an artist has released, newest first. */
export function DiscographyView({ coll }: { coll: Coll }) {
  const { setRoute } = usePulse();
  const page = peekCollection("artist", coll.id);
  const { releases, complete } = useReleases(coll.id, page ? { albums: page.albums, singles: page.singles } : undefined);
  const [kind, setKind] = useState<"all" | "albums" | "singles">("all");
  const list = useMemo(() => {
    if (!releases) return [];
    if (kind !== "all") return releases[kind];
    return [...releases.albums, ...releases.singles].sort((a, b) => yearOf(b) - yearOf(a));
  }, [releases, kind]);
  return (
    <div className="main-scroll scroll">
      <div className="page-pad">
        <h1 className="page-h1 link" dir="auto" onClick={() => setRoute(artistRoute(coll.id, coll.title))}>
          {coll.title}
        </h1>
        <Chips options={[["all", "All"], ["albums", "Albums"], ["singles", "Singles and EPs"]]} value={kind} onChange={setKind} />
        {list.length ? (
          <CardGrid>
            {list.map((c) => (
              <CollCard key={c.id} c={c} />
            ))}
          </CardGrid>
        ) : complete ? (
          <p className="muted" style={{ padding: "32px 0" }}>
            Nothing here.
          </p>
        ) : null}
        {!complete && (
          <p className="loading-line">
            <SpinnerIcon size={16} /> Looking for more releases
          </p>
        )}
      </div>
    </div>
  );
}

export function LibraryDetailView({ kind, playlistId }: { kind: "liked" | "history" | "downloads" | "playlist"; playlistId?: string }) {
  const p = usePulse();
  const openMenu = useMenu();
  const [renaming, setRenaming] = useState(false);
  const [name, setName] = useState("");
  const [query, setQuery] = useState("");
  const [finding, setFinding] = useState(false);
  const playlist = kind === "playlist" ? p.playlists.find((x) => x.id === playlistId) : undefined;

  const downloaded = useMemo(() => {
    const known = new Map([...p.likes, ...p.history, ...p.playlists.flatMap((x) => x.tracks)].map((t) => [t.id, t]));
    return p.downloads.map((d) => d.track ?? known.get(d.id) ?? { id: d.id, title: "Downloaded song", artist: d.id, seconds: 0 });
  }, [p.downloads, p.likes, p.history, p.playlists]);

  const tracks = kind === "liked" ? p.likes : kind === "history" ? p.history : kind === "downloads" ? downloaded : playlist?.tracks ?? [];
  const fixed = { liked: "#5038a0", history: "#3a3550", downloads: "#1f4d3a", playlist: undefined }[kind];
  const auto = useArtworkColor(fixed ? null : tracks[0]?.thumbnail);
  const tint = fixed ?? auto;
  const title = kind === "liked" ? "Liked Songs" : kind === "history" ? "Recently Played" : kind === "downloads" ? "Downloads" : playlist?.name ?? "";
  const route = kind === "playlist" ? ({ kind, id: playlistId! } as const) : ({ kind } as const);
  const source: PlaySource = { key: routeKey(route), title, route };
  const { playing, toggle } = usePlaySource(source);
  const q = query.trim().toLowerCase();
  const shown = q ? tracks.filter((t) => `${t.title} ${t.artist} ${t.album ?? ""}`.toLowerCase().includes(q)) : tracks;

  if (kind === "playlist" && !playlist) {
    return (
      <Page tint="#2b2b2b">
        <EmptyState icon={<Disc3 size={40} />} title="Playlist not found" body="It may have been deleted on another device." />
      </Page>
    );
  }

  const play = () => tracks.length && toggle(tracks);
  const owner = p.session?.user.displayName || p.prefs.userName || "You";
  const art =
    kind === "liked" ? (
      <LikedCover />
    ) : kind === "playlist" ? (
      <Mosaic tracks={tracks} px={240} />
    ) : (
      <div className="tile-icon">{kind === "history" ? <ClockIcon size={80} /> : <DownloadedIcon size={80} />}</div>
    );
  const startRename = () => {
    if (!playlist) return;
    setName(playlist.name);
    setRenaming(true);
  };
  const rename = () => {
    if (playlist && name.trim() && name.trim() !== playlist.name) p.renamePlaylist(playlist.id, name.trim());
    setRenaming(false);
  };

  return (
    <Page tint={tint} title={title} onPlay={play} playing={playing}>
      <Hero
        tint={tint}
        art={<div className="hero-cover">{art}</div>}
        label={kind === "history" ? "Your history" : kind === "downloads" ? "On this PC" : "Playlist"}
        title={title}
        onTitleClick={playlist ? startRename : undefined}
        edit={
          renaming && (
            <input
              className="hero-input"
              autoFocus
              value={name}
              aria-label="Playlist name"
              onFocus={(e) => e.target.select()}
              onChange={(e) => setName(e.target.value)}
              onBlur={rename}
              onKeyDown={(e) => (e.key === "Enter" ? rename() : e.key === "Escape" && setRenaming(false))}
            />
          )
        }
        meta={
          <>
            <span className="owner-dot">{owner.slice(0, 1).toUpperCase()}</span>
            <strong>{owner}</strong>
            <span>{songsMeta(tracks)}</span>
          </>
        }
      />
      <PageBody tint={tint}>
        {tracks.length > 0 && (
          <ActionBar>
            <PlayCircle size={56} playing={playing} onClick={play} />
            <ShuffleButton tracks={tracks} source={source} />
            {kind !== "downloads" && kind !== "history" && <DownloadAll tracks={tracks} />}
            <button
              className="icon-btn xl"
              aria-label="More options"
              onClick={(e) =>
                openMenu(e, [
                  { label: "Add to queue", icon: <ListEnd size={16} />, onClick: () => (player.addToQueue(...tracks), notify("Added to queue")) },
                  ...(playlist ? [{ label: "Rename", icon: <Pencil size={16} />, onClick: startRename }] : []),
                  ...(kind === "history" ? [{ label: "Clear recently played", icon: <Trash2 size={16} />, onClick: p.clearHistory }] : []),
                  ...(playlist
                    ? [
                        { label: "d", divider: true },
                        {
                          label: "Delete",
                          icon: <Trash2 size={16} />,
                          onClick: () => {
                            p.deletePlaylist(playlist.id);
                            p.setRoute({ kind: "home" });
                          },
                        },
                      ]
                    : []),
                ])
              }
            >
              <MoreIcon size={28} />
            </button>
            <div className={`lib-search end ${finding || query ? "open" : ""}`}>
              <button className="icon-btn" onClick={() => setFinding(true)} data-tip="Search in this list" aria-label="Search in this list">
                <SearchIcon size={18} />
              </button>
              {(finding || query) && (
                <input autoFocus placeholder="Search in this list" value={query} onChange={(e) => setQuery(e.target.value)} onBlur={() => setFinding(false)} onKeyDown={(e) => e.key === "Escape" && (setQuery(""), setFinding(false))} />
              )}
            </div>
          </ActionBar>
        )}
        {tracks.length === 0 ? (
          <EmptyState
            icon={kind === "liked" ? <HeartIcon size={40} /> : <Disc3 size={40} />}
            title={kind === "liked" ? "Songs you like will appear here" : kind === "downloads" ? "No downloads yet" : kind === "history" ? "Nothing played yet" : "Let's find something for your playlist"}
            body={kind === "liked" ? "Save songs with the plus icon." : kind === "playlist" ? "Right-click any song and choose Add to playlist." : kind === "downloads" ? "Right-click a song and choose Download." : "The songs you play show up here."}
            action={
              <button className="btn-white" onClick={() => p.setRoute({ kind: "search" })}>
                Find songs
              </button>
            }
          />
        ) : shown.length ? (
          <TrackTable tracks={shown} source={source} playlistId={playlist?.id} dates={kind === "liked" ? p.likedAt : undefined} />
        ) : (
          <p className="muted" style={{ padding: "24px 8px" }}>
            No songs match "{query.trim()}".
          </p>
        )}
      </PageBody>
    </Page>
  );
}
