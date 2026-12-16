import { useEffect, useMemo, useState } from "react";
import { Clock } from "lucide-react";
import { fetchArtistMix, fetchCharts, fetchExplore, fetchQuickPicks } from "../lib/engine";
import { usePulse, type NavRoute } from "../lib/store";
import type { Coll, Track } from "../lib/types";
import { artworkColor } from "../lib/color";
import { Card, CollCard, Cover, LikedCover, Mosaic, PlayCircle, Shelf, SkeletonShelf, TrackCard, usePlayCollection } from "./ui";

interface HomeData {
  quick: Track[];
  newReleases: Coll[];
  charts: Coll[];
  artists: Coll[];
}

let homeCache: HomeData | null = null;

function greeting(name: string): string {
  const h = new Date().getHours();
  const base = h < 5 ? "Good evening" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening";
  return name.trim() ? `${base}, ${name.trim().split(" ")[0]}` : base;
}

interface Tile {
  key: string;
  title: string;
  art: React.ReactNode;
  image?: string | null;
  route?: NavRoute;
  play: () => void;
}

export function HomeView() {
  const p = usePulse();
  const { prefs, likes, playlists, history, saved, plays, setRoute, playTrack } = p;
  const [data, setData] = useState<HomeData | null>(homeCache);
  const [failed, setFailed] = useState(false);
  const [tint, setTint] = useState("#1e3b44");
  const playColl = usePlayCollection();

  useEffect(() => {
    if (homeCache) return;
    let alive = true;
    void Promise.allSettled([fetchQuickPicks(), fetchExplore(), fetchCharts()]).then(([q, ex, ch]) => {
      if (!alive) return;
      const d: HomeData = {
        quick: q.status === "fulfilled" ? q.value : [],
        newReleases: ex.status === "fulfilled" ? ex.value.newReleases : [],
        charts: ch.status === "fulfilled" ? ch.value.playlists : [],
        artists: ch.status === "fulfilled" ? ch.value.artists : [],
      };
      if (!d.quick.length && !d.newReleases.length && !d.charts.length) setFailed(true);
      else homeCache = d;
      setData(d);
    });
    return () => {
      alive = false;
    };
  }, []);

  const tiles: Tile[] = useMemo(() => {
    const t: Tile[] = [
      { key: "liked", title: "Liked Songs", art: <LikedCover size={64} />, route: { kind: "liked" }, play: () => likes[0] && playTrack(likes[0], likes) },
    ];
    for (const pl of playlists.slice(0, 4))
      t.push({ key: pl.id, title: pl.name, art: <Mosaic tracks={pl.tracks} size={64} />, image: pl.tracks[0]?.thumbnail, route: { kind: "playlist", id: pl.id }, play: () => pl.tracks[0] && playTrack(pl.tracks[0], pl.tracks) });
    for (const c of saved.slice(0, 3))
      t.push({ key: c.id, title: c.title, art: <Cover src={c.thumbnail} round={c.kind === "artist"} />, image: c.thumbnail, route: { kind: "collection", coll: c }, play: () => void playColl(c) });
    if (history.length)
      t.push({
        key: "recent",
        title: "Recently Played",
        art: (
          <div className="tile-icon recent big">
            <Clock size={26} />
          </div>
        ),
        route: { kind: "history" },
        play: () => playTrack(history[0], history),
      });
    for (const c of data?.charts ?? []) {
      if (t.length >= 8) break;
      t.push({ key: c.id, title: c.title, art: <Cover src={c.thumbnail} />, image: c.thumbnail, route: { kind: "collection", coll: c }, play: () => void playColl(c) });
    }
    for (const tr of data?.quick ?? []) {
      if (t.length >= 8) break;
      t.push({ key: tr.id, title: tr.title, art: <Cover src={tr.thumbnail} />, image: tr.thumbnail, play: () => playTrack(tr, data!.quick) });
    }
    return t.slice(0, 8);
  }, [likes, playlists, saved, history, data, playTrack, playColl]);

  const mixes = useMemo(() => {
    const byArtist = new Map<string, { id: string; name: string; count: number; thumb?: string | null }>();
    const known = new Map<string, Track>();
    for (const tr of [...likes, ...history]) known.set(tr.id, tr);
    for (const tr of [...likes, ...history]) {
      if (!tr.artistId) continue;
      const cur = byArtist.get(tr.artistId) ?? { id: tr.artistId, name: tr.artist.split(",")[0], count: 0, thumb: tr.thumbnail };
      cur.count += 1;
      byArtist.set(tr.artistId, cur);
    }
    for (const pe of plays) {
      const tr = known.get(pe.id);
      if (tr?.artistId && byArtist.has(tr.artistId)) byArtist.get(tr.artistId)!.count += 1;
    }
    const top = Array.from(byArtist.values()).sort((a, b) => b.count - a.count).slice(0, 18);
    const out: Array<{ name: string; artists: typeof top }> = [];
    for (let i = 0; i < top.length && out.length < 6; i += 3) out.push({ name: `Daily Mix ${out.length + 1}`, artists: top.slice(i, i + 3) });
    return out;
  }, [likes, history, plays]);

  const onTileHover = (img?: string | null) => {
    if (img) void artworkColor(img).then(setTint);
    else setTint("#1e3b44");
  };

  return (
    <div className="main-scroll home">
      <div className="home-tint" style={{ backgroundColor: tint }} />
      <div className="home-inner">
        <h1 className="greeting">{greeting(prefs.userName)}</h1>
        <div className="quick-grid">
          {tiles.map((t) => (
            <div
              key={t.key}
              className="quick-tile"
              role="button"
              tabIndex={0}
              onMouseEnter={() => onTileHover(t.image)}
              onMouseLeave={() => onTileHover(null)}
              onClick={() => (t.route ? setRoute(t.route) : t.play())}
            >
              <span className="quick-art">{t.art}</span>
              <span className="quick-title" dir="auto">
                {t.title}
              </span>
              <PlayCircle size={40} className="quick-play" onClick={t.play} />
            </div>
          ))}
        </div>

        {!data ? (
          <>
            <SkeletonShelf />
            <SkeletonShelf />
            <SkeletonShelf round />
          </>
        ) : (
          <>
            {failed && <p className="muted" style={{ margin: "24px 0" }}>Couldn't reach YouTube Music. Check your connection.</p>}
            {mixes.length > 0 && (
              <Shelf title={`Made for ${prefs.userName.trim().split(" ")[0] || "you"}`}>
                {mixes.map((m, i) => (
                  <Card
                    key={m.name}
                    title={m.name}
                    subtitle={`${m.artists.map((a) => a.name).join(", ")} and more`}
                    image={m.artists[0]?.thumb}
                    icon={<span className="mix-num">{i + 1}</span>}
                    onOpen={() => void fetchArtistMix(m.artists.map((a) => a.id)).then((t) => t[0] && playTrack(t[0], t))}
                    onPlay={() => void fetchArtistMix(m.artists.map((a) => a.id)).then((t) => t[0] && playTrack(t[0], t))}
                  />
                ))}
              </Shelf>
            )}
            {history.length > 0 && (
              <Shelf title="Jump back in" onShowAll={() => setRoute({ kind: "history" })}>
                {history.slice(0, 14).map((t) => (
                  <TrackCard key={t.id} t={t} list={history} />
                ))}
              </Shelf>
            )}
            {data.quick.length > 0 && (
              <Shelf title="Quick picks" subtitle="Trending worldwide">
                {data.quick.map((t) => (
                  <TrackCard key={t.id} t={t} list={data.quick} />
                ))}
              </Shelf>
            )}
            {data.newReleases.length > 0 && (
              <Shelf title="New releases">
                {data.newReleases.map((c) => (
                  <CollCard key={c.id} c={c} />
                ))}
              </Shelf>
            )}
            {data.charts.length > 0 && (
              <Shelf title="Top charts">
                {data.charts.map((c) => (
                  <CollCard key={c.id} c={c} />
                ))}
              </Shelf>
            )}
            {data.artists.length > 0 && (
              <Shelf title="Popular artists">
                {data.artists.map((c) => (
                  <CollCard key={c.id} c={c} />
                ))}
              </Shelf>
            )}
          </>
        )}
      </div>
    </div>
  );
}
