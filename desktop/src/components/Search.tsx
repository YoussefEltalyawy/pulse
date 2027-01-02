import { useEffect, useState } from "react";
import { fetchCollectionPage, fetchExplore, fetchMood, findAll, searchSongs, type Mood, type SearchResults } from "../lib/engine";
import { player, usePlayer, type PlaySource } from "../lib/player";
import { rememberSearch } from "../lib/searches";
import { usePulse } from "../lib/store";
import { formatClock, type Coll, type Track } from "../lib/types";
import { NoteIcon, PauseIcon, PlayIcon, SearchIcon } from "./icons";
import { Hero, Page, PageBody } from "./page";
import { CardGrid, Chips, CollCard, collSource, Cover, EmptyState, LikeButton, PlayCircle, Shelf, SkeletonRows, SkeletonShelf, TrackTable, usePlaySource, useTrackMenu } from "./ui";

const TILE_COLORS = ["#dc148c", "#006450", "#8400e7", "#1e3264", "#e8115b", "#148a08", "#bc5900", "#477d95", "#7358ff", "#ba5d07", "#503750", "#0d73ec", "#af2896", "#27856a", "#e91429", "#8d67ab"];

let moodsCache: Array<{ section: string; items: Mood[] }> | null = null;

function BrowseAll() {
  const { setRoute } = usePulse();
  const [moods, setMoods] = useState(moodsCache);
  useEffect(() => {
    if (moodsCache) return;
    void fetchExplore()
      .then((e) => {
        if (e.moods.length) moodsCache = e.moods;
        setMoods(e.moods);
      })
      .catch(() => setMoods([]));
  }, []);
  return (
    <div className="main-scroll scroll">
      <div className="page-pad">
        {!moods ? (
          <>
            <h2 className="section-h2">Browse all</h2>
            <div className="browse-grid">
              {Array.from({ length: 16 }, (_, i) => (
                <div key={i} className="sk browse-tile" />
              ))}
            </div>
          </>
        ) : !moods.length ? (
          <EmptyState icon={<NoteIcon size={40} />} title="Couldn't load the categories" body="You can still search for any song, artist or album." />
        ) : (
          moods.map((sec, si) => (
            <section key={sec.section} style={{ marginBottom: 32 }}>
              <h2 className="section-h2">{sec.section}</h2>
              <div className="browse-grid">
                {sec.items.map((m, i) => (
                  <button key={m.params} className="browse-tile" style={{ backgroundColor: TILE_COLORS[(i + si * 5) % TILE_COLORS.length] }} onClick={() => setRoute({ kind: "mood", title: m.title, params: m.params })}>
                    <span dir="auto">{m.title}</span>
                    <span className="browse-glyph">
                      <NoteIcon size={44} />
                    </span>
                  </button>
                ))}
              </div>
            </section>
          ))
        )}
      </div>
    </div>
  );
}

function TopSong({ t, list, source }: { t: Track; list: Track[]; source: PlaySource }) {
  const current = usePlayer((s) => s.current?.id === t.id);
  const playing = usePlayer((s) => s.current?.id === t.id && s.playing);
  const openMenu = useTrackMenu();
  const play = () => (current ? player.toggle() : player.play(t, list, source));
  return (
    <div
      className="top-result"
      role="button"
      onClick={play}
      onContextMenu={(e) => {
        e.preventDefault();
        openMenu(e, t);
      }}
    >
      <Cover src={t.thumbnail} px={240} className="top-result-art" />
      <div className="top-result-title" dir="auto">
        {t.title}
      </div>
      <div className="top-result-sub" dir="auto">
        {t.video ? "Video" : "Song"} • <strong>{t.artist}</strong>
      </div>
      <PlayCircle size={48} className={`top-result-play ${playing ? "show" : ""}`} playing={playing} onClick={play} />
    </div>
  );
}

function TopColl({ c }: { c: Coll }) {
  const { setRoute } = usePulse();
  const { playing, toggle } = usePlaySource(collSource(c));
  return (
    <div className="top-result" role="button" onClick={() => setRoute({ kind: "collection", coll: c })}>
      <Cover src={c.thumbnail} px={240} round={c.kind === "artist"} className="top-result-art" />
      <div className="top-result-title" dir="auto">
        {c.title}
      </div>
      <div className="top-result-sub" dir="auto">
        {c.kind === "artist" ? "Artist" : c.subtitle || (c.kind === "album" ? "Album" : "Playlist")}
      </div>
      <PlayCircle size={48} className={`top-result-play ${playing ? "show" : ""}`} playing={playing} onClick={() => toggle(() => fetchCollectionPage(c.kind, c.id).then((p) => p.tracks))} />
    </div>
  );
}

function CompactSong({ t, list, source }: { t: Track; list: Track[]; source: PlaySource }) {
  const current = usePlayer((s) => s.current?.id === t.id);
  const playing = usePlayer((s) => s.current?.id === t.id && s.playing);
  const openMenu = useTrackMenu();
  const play = () => (current ? player.toggle() : player.play(t, list, source));
  return (
    <div
      className={`compact-row ${current ? "current" : ""}`}
      onDoubleClick={play}
      onContextMenu={(e) => {
        e.preventDefault();
        openMenu(e, t);
      }}
    >
      <span className="q-art">
        <Cover src={t.thumbnail} px={96} />
        <button className={`art-play ${playing ? "show" : ""}`} onClick={play} onDoubleClick={(e) => e.stopPropagation()} aria-label={playing ? "Pause" : `Play ${t.title}`}>
          {playing ? <PauseIcon size={16} /> : <PlayIcon size={16} />}
        </button>
      </span>
      <span className="q-text">
        <span className="q-title" dir="auto">
          {t.title}
        </span>
        <span className="q-artist" dir="auto">
          {t.explicit && <span className="badge">E</span>}
          {t.artist}
        </span>
      </span>
      <LikeButton t={t} />
      <span className="tt-dur">{t.seconds ? formatClock(t.seconds) : ""}</span>
    </div>
  );
}

type Tab = "all" | "songs" | "artists" | "albums" | "playlists" | "videos";
const results = new Map<string, SearchResults>();
const videos = new Map<string, Track[]>();

/** Results while typing. The previous ones stay on screen until the new ones are in. */
function useResults(q: string) {
  const key = q.toLowerCase();
  const [got, setGot] = useState<{ key: string; r: SearchResults } | null>(() => (results.has(key) ? { key, r: results.get(key)! } : null));
  const [failed, setFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    setFailed(false);
    if (!key) return;
    const hit = results.get(key);
    if (hit) return setGot({ key, r: hit });
    let alive = true;
    const timer = window.setTimeout(() => {
      findAll(q).then(
        (r) => {
          if (!r.partial) results.set(key, r);
          if (results.size > 100) results.delete(results.keys().next().value!);
          if (!alive) return;
          setGot({ key, r });
          player.prepare(r.songs.slice(0, 1));
        },
        () => alive && setFailed(true)
      );
    }, 300);
    return () => {
      alive = false;
      window.clearTimeout(timer);
    };
  }, [key, attempt]);
  return { r: got?.r ?? null, stale: got?.key !== key, failed, retry: () => setAttempt((a) => a + 1) };
}

export function SearchView() {
  const { searchQuery } = usePulse();
  const q = searchQuery.trim();
  return q ? <Results q={q} /> : <BrowseAll />;
}

function Results({ q }: { q: string }) {
  const [tab, setTab] = useState<Tab>("all");
  const { r, stale, failed, retry } = useResults(q);
  const [vids, setVids] = useState<Track[] | null>(null);
  const source: PlaySource = { key: `search:${q.toLowerCase()}`, title: `"${q}"`, route: { kind: "search" } };

  useEffect(() => {
    if (tab !== "videos") return;
    const key = q.toLowerCase();
    if (videos.has(key)) return setVids(videos.get(key)!);
    setVids(null);
    let alive = true;
    const timer = window.setTimeout(
      () =>
        void searchSongs(q, "videos", 30).then(
          (v) => {
            videos.set(key, v);
            if (alive) setVids(v);
          },
          () => alive && setVids([])
        ),
      220
    );
    return () => {
      alive = false;
      window.clearTimeout(timer);
    };
  }, [tab, q]);

  const nothing = r && !r.songs.length && !r.artists.length && !r.albums.length && !r.playlists.length;
  const songs = r?.songs ?? [];
  const tabs: Array<[Tab, string]> = [["all", "All"], ["songs", "Songs"], ["artists", "Artists"], ["albums", "Albums"], ["playlists", "Playlists"], ["videos", "Videos"]];

  return (
    <div className="main-scroll scroll" onPointerDownCapture={() => !stale && r && rememberSearch(q)}>
      <div className="search-chips">
        <Chips options={tabs} value={tab} onChange={setTab} />
      </div>
      <div className={`search-body ${stale && r ? "stale" : ""}`}>
        {failed ? (
          <EmptyState
            icon={<SearchIcon size={40} />}
            title="The search didn't go through"
            body={navigator.onLine ? "YouTube isn't answering this search right now. Try again in a moment." : "Check your internet connection and try again."}
            action={
              <button className="btn-white" onClick={retry}>
                Try again
              </button>
            }
          />
        ) : !r ? (
          <>
            <div className="search-top">
              <div className="sk" style={{ height: 268, borderRadius: 8 }} />
              <SkeletonRows count={4} />
            </div>
            <SkeletonShelf round />
          </>
        ) : tab === "videos" ? (
          vids ? <TrackTable tracks={vids} source={{ ...source, key: `${source.key}:videos` }} /> : <SkeletonRows count={8} />
        ) : nothing ? (
          !stale && <EmptyState icon={<SearchIcon size={40} />} title={`No results found for "${q}"`} body="Check the spelling, or try fewer or different words." />
        ) : tab === "all" ? (
          <>
            {songs.length > 0 && (
              <div className="search-top">
                <section>
                  <h2 className="section-h2">Top result</h2>
                  {r.top ? <TopColl c={r.top} /> : <TopSong t={songs[0]} list={songs} source={source} />}
                </section>
                <section>
                  <h2 className="section-h2 link" onClick={() => setTab("songs")}>
                    Songs
                  </h2>
                  {songs.slice(0, 4).map((t) => (
                    <CompactSong key={t.id} t={t} list={songs} source={source} />
                  ))}
                </section>
              </div>
            )}
            {(["artists", "albums", "playlists"] as const).map(
              (k) =>
                r[k].length > 0 && (
                  <Shelf key={k} title={k[0].toUpperCase() + k.slice(1)} onShowAll={() => setTab(k)}>
                    {r[k].map((c) => (
                      <CollCard key={c.id} c={c} />
                    ))}
                  </Shelf>
                )
            )}
          </>
        ) : tab === "songs" ? (
          <TrackTable tracks={songs} source={source} />
        ) : r[tab].length ? (
          <CardGrid>
            {r[tab].map((c) => (
              <CollCard key={c.id} c={c} />
            ))}
          </CardGrid>
        ) : (
          <p className="muted">No {tab} found.</p>
        )}
      </div>
    </div>
  );
}

const moodLists = new Map<string, Coll[]>();

export function MoodView({ title, params }: { title: string; params: string }) {
  const [items, setItems] = useState<Coll[] | null>(moodLists.get(params) ?? null);
  const tint = TILE_COLORS[[...params].reduce((a, c) => a + c.charCodeAt(0), 0) % TILE_COLORS.length];
  useEffect(() => {
    if (items) return;
    void fetchMood(params)
      .then((l) => {
        moodLists.set(params, l);
        setItems(l);
      })
      .catch(() => setItems([]));
  }, [params]);
  return (
    <Page tint={tint} title={title}>
      <Hero tint={tint} title={title} />
      <PageBody tint={tint}>
        {!items ? (
          <SkeletonShelf />
        ) : items.length ? (
          <CardGrid>
            {items.map((c) => (
              <CollCard key={c.id} c={c} />
            ))}
          </CardGrid>
        ) : (
          <EmptyState icon={<NoteIcon size={40} />} title="Nothing to show" body="Check your connection and open this page again." />
        )}
      </PageBody>
    </Page>
  );
}
