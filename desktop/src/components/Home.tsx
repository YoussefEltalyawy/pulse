import { useEffect, useMemo, useState } from "react";
import { artistIdOf, firstArtist, useArtistPhoto } from "../lib/artists";
import { fetchArtistMix, fetchCharts, fetchCollectionPage, fetchExplore, fetchQuickPicks, fetchRadioQueue } from "../lib/engine";
import { artworkColor } from "../lib/color";
import type { NavRoute } from "../lib/nav";
import type { PlaySource } from "../lib/player";
import { usePulse } from "../lib/store";
import type { Coll, Track } from "../lib/types";
import { useTalyo } from "../lib/look";
import { ClockIcon } from "./icons";
import { TalyoHomeTop } from "./TalyoHome";
import { Card, Chips, CollCard, collSource, Cover, EmptyState, Equalizer, LikedCover, Mosaic, PlayCircle, Shelf, SkeletonShelf, TrackCard, usePlaySource } from "./ui";
import { CloudOff } from "./glyphs";

interface HomeData {
  quick?: Track[];
  newReleases?: Coll[];
  charts?: Coll[];
  artists?: Coll[];
}

const SAVED = "pulse_home";
const FRESH = 30 * 60e3;
let fetchedAt = 0;
let data: HomeData = (() => {
  try {
    return JSON.parse(localStorage.getItem(SAVED) ?? "{}");
  } catch {
    return {};
  }
})();

/** What was on the home page last time shows at once; each part is replaced as soon as its new version arrives. */
function useHome(seed: Track | undefined, known: Set<string>) {
  const [home, setHome] = useState(data);
  const [pending, setPending] = useState(fetchedAt === 0);
  const [failed, setFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    if (Date.now() - fetchedAt < FRESH) return;
    let alive = true;
    let ok = 0;
    const put = (patch: HomeData) => {
      const filled = Object.fromEntries(Object.entries(patch).filter(([, v]) => v?.length));
      if (!Object.keys(filled).length) return;
      ok += 1;
      data = { ...data, ...filled };
      localStorage.setItem(SAVED, JSON.stringify(data));
      if (alive) setHome(data);
    };
    setPending(true);
    setFailed(false);
    void (async () => {
      // songs like the one played last; worldwide hits before anything has been played
      const picks = seed ? fetchRadioQueue(seed.id).then((r) => r.filter((t) => !known.has(t.id)).slice(0, 24)) : Promise.resolve([]);
      await Promise.allSettled([
        fetchExplore().then((e) => put({ newReleases: e.newReleases })),
        fetchCharts().then((c) => put({ charts: c.playlists, artists: c.artists })),
      ]);
      const near = await picks;
      if (near.length >= 6) put({ quick: near });
      else await fetchQuickPicks().then((quick) => put({ quick }), () => {});
      if (ok) fetchedAt = Date.now();
      if (!alive) return;
      setPending(false);
      setFailed(!ok);
    })();
    return () => {
      alive = false;
    };
  }, [attempt]);
  return { home, pending, failed, retry: () => setAttempt((a) => a + 1) };
}

interface Tile {
  source: PlaySource;
  title: string;
  art: React.ReactNode;
  image?: string | null;
  load: () => Promise<Track[]>;
}

function QuickTile({ t, onHover }: { t: Tile; onHover: (image?: string | null) => void }) {
  const { setRoute } = usePulse();
  const { playing, toggle } = usePlaySource(t.source);
  return (
    <div
      className="quick-tile"
      role="button"
      tabIndex={0}
      onMouseEnter={() => onHover(t.image)}
      onClick={() => setRoute(t.source.route!)}
      onKeyDown={(e) => e.key === "Enter" && setRoute(t.source.route!)}
    >
      <span className="quick-art">{t.art}</span>
      <span className="quick-title" dir="auto">
        {t.title}
      </span>
      {playing && <Equalizer />}
      <PlayCircle size={32} className="quick-play" playing={playing} onClick={() => toggle(t.load)} label={`Play ${t.title}`} />
    </div>
  );
}

interface Mix {
  name: string;
  artists: Array<{ id: string; name: string; thumb?: string | null }>;
}
const MIX_COLORS = ["#56e0d8", "#f5a3c7", "#ffd24a", "#a6e36e", "#ff9a62", "#b8a5ff"];

function MixCard({ m, i }: { m: Mix; i: number }) {
  const source = { key: `mix:${m.name}`, title: m.name };
  const { playing, toggle } = usePlaySource(source);
  const photo = useArtistPhoto(m.artists[0]?.name ?? "");
  const play = () => toggle(() => fetchArtistMix(m.artists.map((a) => a.id)));
  return (
    <Card
      title={`${m.artists.map((a) => a.name).join(", ")} and more`}
      art={
        <div className="mix-art">
          <Cover src={photo ?? m.artists[0]?.thumb} px={360} />
          <span className="mix-label">
            Daily Mix <b style={{ background: MIX_COLORS[i % MIX_COLORS.length] }}>{String(i + 1).padStart(2, "0")}</b>
          </span>
          <span className="mix-bar" style={{ background: MIX_COLORS[i % MIX_COLORS.length] }} />
        </div>
      }
      playing={playing}
      onOpen={play}
      onPlay={play}
    />
  );
}

type Filter = "all" | "you" | "new" | "charts";
const BASE = "#1f4650";

export function HomeView() {
  const { prefs, likes, playlists, history, saved, plays, setRoute, session } = usePulse();
  const { home, pending, failed, retry } = useHome(history[0] ?? likes[0], useMemo(() => new Set(likes.map((t) => t.id)), [likes]));
  const talyo = useTalyo();
  const [filter, setFilter] = useState<Filter>("all");
  const [tint, setTint] = useState(BASE);

  const tiles: Tile[] = useMemo(() => {
    const coll = (c: Coll): Tile => ({
      source: collSource(c),
      title: c.title,
      art: <Cover src={c.thumbnail} px={120} />,
      image: c.thumbnail,
      load: () => fetchCollectionPage(c.kind, c.id).then((p) => p.tracks),
    });
    const list = (key: string, title: string, route: NavRoute, art: React.ReactNode, tracks: Track[]): Tile => ({
      source: { key, title, route },
      title,
      art,
      image: key === "liked" ? "liked" : tracks[0]?.thumbnail,
      load: async () => tracks,
    });
    const t: Tile[] = [list("liked", "Liked Songs", { kind: "liked" }, <LikedCover />, likes)];
    if (history.length)
      t.push(
        list("history", "Recently Played", { kind: "history" }, <div className="tile-icon"><ClockIcon size={20} /></div>, history)
      );
    for (const pl of playlists.slice(0, 4)) t.push(list(`playlist:${pl.id}`, pl.name, { kind: "playlist", id: pl.id }, <Mosaic tracks={pl.tracks} />, pl.tracks));
    for (const c of [...saved.slice(0, 4), ...(home.charts ?? []), ...(home.newReleases ?? [])]) {
      if (t.length >= 8) break;
      if (!t.some((x) => x.source.key === collSource(c).key)) t.push(coll(c));
    }
    return t.slice(0, 8);
  }, [likes, playlists, saved, history, home.charts, home.newReleases]);

  const mixes = useMemo(() => {
    const by = new Map<string, { id: string; name: string; count: number; thumb?: string | null }>();
    const known = new Map([...likes, ...history].map((t) => [t.id, t]));
    for (const t of [...likes, ...history]) {
      const id = artistIdOf(t);
      if (!id) continue;
      const name = firstArtist(t);
      const cur = by.get(name) ?? { id, name, count: 0, thumb: t.thumbnail };
      if (t.artistId) cur.id = t.artistId;
      cur.count += 1;
      by.set(name, cur);
    }
    for (const p of plays) {
      const a = by.get(firstArtist(known.get(p.id) ?? p));
      if (a) a.count += 1;
    }
    const top = [...by.values()].sort((a, b) => b.count - a.count).slice(0, 18);
    const out: Mix[] = [];
    for (let i = 0; i < top.length; i += 3) out.push({ name: `Daily Mix ${out.length + 1}`, artists: top.slice(i, i + 3) });
    return out;
  }, [likes, history, plays]);

  const hover = (image?: string | null) => {
    if (image === "liked") setTint("#4a3aa8");
    else if (image) void artworkColor(image).then(setTint);
    else setTint(BASE);
  };
  const show = (f: Filter) => filter === "all" || filter === f;
  const empty = !home.newReleases && !home.charts && !home.quick;
  const name = (prefs.userName || session?.user.displayName || "").trim().split(" ")[0];
  const quickSource = { key: "quick", title: "Quick picks" };

  return (
    <div className="main-scroll scroll home">
      <div className="home-tint" style={{ backgroundColor: tint }} />
      {talyo && <TalyoHomeTop name={name} />}
      <div className="home-chips">
        <Chips options={[["all", "All"], ["you", "For you"], ["new", "New releases"], ["charts", "Charts"]]} value={filter} onChange={setFilter} />
      </div>
      <div className="home-inner">
        {(filter === "all" || filter === "you") && (
          <div className="quick-grid" onMouseLeave={() => hover()}>
            {tiles.map((t) => (
              <QuickTile key={t.source.key} t={t} onHover={hover} />
            ))}
          </div>
        )}
        {show("you") && mixes.length > 0 && (
          <Shelf title={`Made For ${name || "You"}`}>
            {mixes.map((m, i) => (
              <MixCard key={m.name} m={m} i={i} />
            ))}
          </Shelf>
        )}
        {show("you") && history.length > 0 && (
          <Shelf title="Recently played" onShowAll={() => setRoute({ kind: "history" })}>
            {history.slice(0, 16).map((t) => (
              <TrackCard key={t.id} t={t} list={history} source={{ key: "history", title: "Recently Played", route: { kind: "history" } }} />
            ))}
          </Shelf>
        )}
        {show("new") && home.newReleases && (
          <Shelf title="New releases">
            {home.newReleases.map((c) => (
              <CollCard key={c.id} c={c} />
            ))}
          </Shelf>
        )}
        {show("charts") && home.charts && (
          <Shelf title="Featured Charts">
            {home.charts.map((c) => (
              <CollCard key={c.id} c={c} />
            ))}
          </Shelf>
        )}
        {show("charts") && home.artists && (
          <Shelf title="Popular artists">
            {home.artists.map((c) => (
              <CollCard key={c.id} c={c} />
            ))}
          </Shelf>
        )}
        {show("you") && home.quick && (
          <Shelf title="Quick picks">
            {home.quick.map((t) => (
              <TrackCard key={t.id} t={t} list={home.quick!} source={quickSource} />
            ))}
          </Shelf>
        )}
        {empty && pending && (
          <>
            <SkeletonShelf />
            <SkeletonShelf />
          </>
        )}
        {empty && failed && (
          <EmptyState
            icon={<CloudOff size={40} />}
            title="Couldn't reach YouTube Music"
            body="Check your internet connection. Downloaded songs still play."
            action={
              <button className="btn-white" onClick={retry}>
                Try again
              </button>
            }
          />
        )}
        {filter === "you" && !mixes.length && !history.length && !home.quick && !pending && <p className="muted">Play and like a few songs, and this page becomes yours.</p>}
      </div>
    </div>
  );
}

