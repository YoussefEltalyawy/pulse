import { useEffect, useState } from "react";
import { Music2, Search as SearchIcon } from "lucide-react";
import { fetchExplore, fetchMood, searchArtists, searchPlaylists, searchSongs, type Mood } from "../lib/engine";
import { usePulse } from "../lib/store";
import type { Coll, Track } from "../lib/types";
import { formatClock } from "../lib/types";
import { Page, Hero, PageBody } from "./page";
import { CardGrid, CollCard, Cover, EmptyState, Equalizer, PlayCircle, Shelf, SkeletonRows, SkeletonShelf, TrackTable, useTrackMenu } from "./ui";

const TILE_COLORS = ["#dc148c", "#006450", "#8400e7", "#1e3264", "#e8115b", "#148a08", "#bc5900", "#477d95", "#e1118c", "#7358ff", "#ba5d07", "#503750", "#0d73ec", "#af2896", "#27856a", "#e91429", "#8d67ab", "#509bf5"];

type Tab = "all" | "songs" | "artists" | "playlists" | "videos";

interface Results {
  songs: Track[];
  videos: Track[];
  artists: Coll[];
  playlists: Coll[];
}

const resultCache = new Map<string, Results>();
let moodsCache: Array<{ section: string; items: Mood[] }> | null = null;

function BrowseAll() {
  const { setRoute } = usePulse();
  const [moods, setMoods] = useState(moodsCache);
  useEffect(() => {
    if (moodsCache) return;
    void fetchExplore()
      .then((e) => {
        moodsCache = e.moods;
        setMoods(e.moods);
      })
      .catch(() => setMoods([]));
  }, []);

  return (
    <div className="main-scroll">
      <div className="browse">
        <h1 className="page-h1">Browse all</h1>
        {!moods ? (
          <div className="browse-grid">
            {Array.from({ length: 18 }, (_, i) => (
              <div key={i} className="sk browse-tile" />
            ))}
          </div>
        ) : (
          moods.map((sec, si) => (
            <section key={sec.section} style={{ marginBottom: 32 }}>
              <h2 className="section-h2">{sec.section}</h2>
              <div className="browse-grid">
                {sec.items.map((m, i) => (
                  <button
                    key={m.params}
                    className="browse-tile"
                    style={{ backgroundColor: TILE_COLORS[(i + si * 5) % TILE_COLORS.length] }}
                    onClick={() => setRoute({ kind: "mood", title: m.title, params: m.params })}
                  >
                    <span dir="auto">{m.title}</span>
                    <Music2 className="browse-glyph" size={84} />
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

function TopResult({ t, list }: { t: Track; list: Track[] }) {
  const { currentTrack, isPlaying, playTrack, togglePlayPause } = usePulse();
  const openMenu = useTrackMenu();
  const current = currentTrack?.id === t.id;
  const play = () => (current ? togglePlayPause() : playTrack(t, list));
  return (
    <div
      className="top-result"
      onClick={play}
      onContextMenu={(e) => {
        e.preventDefault();
        openMenu(e, t);
      }}
    >
      <Cover src={t.thumbnail} className="top-result-art" />
      <div className="top-result-title" dir="auto">
        {t.title}
      </div>
      <div className="top-result-sub" dir="auto">
        <span className="kind-chip">{t.video ? "Video" : "Song"}</span> {t.artist}
      </div>
      <PlayCircle size={48} className="top-result-play" playing={current && isPlaying} onClick={play} />
    </div>
  );
}

function CompactSongs({ tracks }: { tracks: Track[] }) {
  const { currentTrack, isPlaying, playTrack } = usePulse();
  const openMenu = useTrackMenu();
  return (
    <div className="compact-songs">
      {tracks.map((t) => {
        const current = currentTrack?.id === t.id;
        return (
          <div
            key={t.id}
            className={`compact-row ${current ? "current" : ""}`}
            onDoubleClick={() => playTrack(t, tracks)}
            onContextMenu={(e) => {
              e.preventDefault();
              openMenu(e, t);
            }}
          >
            <button className="compact-art" onClick={() => playTrack(t, tracks)} aria-label={`Play ${t.title}`}>
              <Cover src={t.thumbnail} />
              <span className="compact-overlay">{current && isPlaying ? <Equalizer /> : <PlayGlyph />}</span>
            </button>
            <span className="compact-text">
              <span className="tt-title" dir="auto">
                {t.title}
              </span>
              <span className="tt-artist" dir="auto">
                {t.artist}
              </span>
            </span>
            <span className="tt-dur">{t.seconds ? formatClock(t.seconds) : ""}</span>
          </div>
        );
      })}
    </div>
  );
}

function PlayGlyph() {
  return (
    <svg width="14" height="14" viewBox="0 0 16 16" fill="currentColor" aria-hidden>
      <path d="M3 1.7v12.6a.7.7 0 0 0 1.05.6l10.9-6.3a.7.7 0 0 0 0-1.2L4.05 1.1A.7.7 0 0 0 3 1.7z" />
    </svg>
  );
}

export function SearchView() {
  const { searchQuery } = usePulse();
  const [tab, setTab] = useState<Tab>("all");
  const [results, setResults] = useState<Results | null>(null);
  const [loading, setLoading] = useState(false);
  const q = searchQuery.trim();

  useEffect(() => {
    if (!q) {
      setResults(null);
      return;
    }
    const key = q.toLowerCase();
    const hit = resultCache.get(key);
    if (hit) {
      setResults(hit);
      setLoading(false);
      return;
    }
    setLoading(true);
    let alive = true;
    const timer = window.setTimeout(() => {
      void Promise.allSettled([searchSongs(q, "songs"), searchArtists(q), searchPlaylists(q), searchSongs(q, "videos", 20)]).then(([s, a, pl, v]) => {
        if (!alive) return;
        const r: Results = {
          songs: s.status === "fulfilled" ? s.value : [],
          artists: a.status === "fulfilled" ? a.value : [],
          playlists: pl.status === "fulfilled" ? pl.value : [],
          videos: v.status === "fulfilled" ? v.value : [],
        };
        resultCache.set(key, r);
        setResults(r);
        setLoading(false);
      });
    }, 320);
    return () => {
      alive = false;
      window.clearTimeout(timer);
    };
  }, [q]);

  if (!q) return <BrowseAll />;

  const tabs: Array<[Tab, string]> = [
    ["all", "All"],
    ["songs", "Songs"],
    ["artists", "Artists"],
    ["playlists", "Playlists"],
    ["videos", "Videos"],
  ];

  return (
    <div className="main-scroll">
      <div className="search-chips">
        {tabs.map(([k, label]) => (
          <button key={k} className={`chip ${tab === k ? "active" : ""}`} onClick={() => setTab(k)}>
            {label}
          </button>
        ))}
      </div>
      <div className="search-body">
        {loading || !results ? (
          <>
            <div className="search-top">
              <div className="sk" style={{ height: 238, borderRadius: 8 }} />
              <SkeletonRows count={4} />
            </div>
            <SkeletonShelf round />
          </>
        ) : !results.songs.length && !results.artists.length && !results.playlists.length ? (
          <EmptyState icon={<SearchIcon size={40} />} title={`No results found for "${q}"`} body="Check the spelling, or try fewer or different keywords." />
        ) : tab === "all" ? (
          <>
            {results.songs.length > 0 && (
              <div className="search-top">
                <section>
                  <h2 className="section-h2">Top result</h2>
                  <TopResult t={results.songs[0]} list={results.songs} />
                </section>
                <section>
                  <h2 className="section-h2">Songs</h2>
                  <CompactSongs tracks={results.songs.slice(0, 4)} />
                </section>
              </div>
            )}
            {results.artists.length > 0 && (
              <Shelf title="Artists" onShowAll={() => setTab("artists")}>
                {results.artists.map((c) => (
                  <CollCard key={c.id} c={c} />
                ))}
              </Shelf>
            )}
            {results.playlists.length > 0 && (
              <Shelf title="Playlists" onShowAll={() => setTab("playlists")}>
                {results.playlists.map((c) => (
                  <CollCard key={c.id} c={c} />
                ))}
              </Shelf>
            )}
            {results.videos.length > 0 && (
              <section style={{ marginTop: 16 }}>
                <h2 className="section-h2">Videos</h2>
                <CompactSongs tracks={results.videos.slice(0, 5)} />
              </section>
            )}
          </>
        ) : tab === "songs" ? (
          <TrackTable tracks={results.songs} />
        ) : tab === "videos" ? (
          <TrackTable tracks={results.videos} showAlbum={false} />
        ) : (
          <CardGrid>
            {(tab === "artists" ? results.artists : results.playlists).map((c) => (
              <CollCard key={c.id} c={c} />
            ))}
          </CardGrid>
        )}
      </div>
    </div>
  );
}

export function MoodView({ title, params }: { title: string; params: string }) {
  const [items, setItems] = useState<Coll[] | null>(null);
  const tint = TILE_COLORS[Math.abs([...params].reduce((a, c) => a + c.charCodeAt(0), 0)) % TILE_COLORS.length];
  useEffect(() => {
    setItems(null);
    void fetchMood(params)
      .then(setItems)
      .catch(() => setItems([]));
  }, [params]);
  return (
    <Page tint={tint} title={title}>
      <Hero tint={tint} label="Genre & mood" title={title} meta={items ? `${items.length} playlists` : "Loading…"} />
      <PageBody tint={tint}>
        {!items ? (
          <SkeletonShelf />
        ) : (
          <CardGrid>
            {items.map((c) => (
              <CollCard key={c.id} c={c} />
            ))}
          </CardGrid>
        )}
      </PageBody>
    </Page>
  );
}
