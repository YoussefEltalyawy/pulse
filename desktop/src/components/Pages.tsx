import { useEffect, useMemo, useState } from "react";
import { Check, Cloud, RefreshCw, Sparkles } from "./glyphs";
import { artistIdOf, firstArtist, useArtistPhoto } from "../lib/artists";
import { fetchArtistMix, fetchGenre } from "../lib/engine";
import { reveal, setLook, useLook, type Look } from "../lib/look";
import { artistRoute } from "../lib/nav";
import { player } from "../lib/player";
import { usePulse } from "../lib/store";
import { version } from "../../package.json";
import { ACCENT_CHOICES, formatTotal, type Coll, type Track } from "../lib/types";
import { Hero, Page, PageBody } from "./page";
import { Card, Chips, CollCard, EmptyState, PlayCircle, Shelf, SkeletonRows, TrackTable, usePlaySource } from "./ui";

const GENRES = ["Pop", "Hip-Hop", "Arabic", "Rock", "R&B", "Chill", "Workout", "Focus", "Indie", "Electronic", "Jazz", "Classical", "Afrobeats", "K-Pop", "Latin", "Sleep"];
const genreCache = new Map<string, { songs: Track[]; playlists: Coll[] }>();

function StatArtist({ a, onOpen }: { a: { name: string; count: number; thumb?: string | null }; onOpen: () => void }) {
  const photo = useArtistPhoto(a.name);
  // the song's cover only stands in when there is no photo, so the picture never changes in front of you
  return <Card title={a.name} subtitle={`${a.count} plays`} image={photo === undefined ? null : photo ?? a.thumb} round onOpen={onOpen} />;
}

export function MixView() {
  const { likes, history } = usePulse();
  const [genre, setGenre] = useState<string>("Pop");
  const [data, setData] = useState<{ songs: Track[]; playlists: Coll[] } | null>(genreCache.get("Pop") ?? null);
  const tint = "#0f5662";

  const artistIds = useMemo(() => {
    const counts = new Map<string, number>();
    const ids = new Map([...likes, ...history].filter((t) => t.artistId).map((t) => [firstArtist(t), t.artistId!]));
    for (const t of [...likes, ...history]) {
      const id = ids.get(firstArtist(t)) ?? artistIdOf(t);
      if (id) counts.set(id, (counts.get(id) ?? 0) + 1);
    }
    return Array.from(counts.entries())
      .sort((a, b) => b[1] - a[1])
      .slice(0, 6)
      .map(([id]) => id);
  }, [likes, history]);

  useEffect(() => {
    const hit = genreCache.get(genre);
    if (hit) {
      setData(hit);
      return;
    }
    setData(null);
    let alive = true;
    void fetchGenre(genre)
      .then((d) => {
        genreCache.set(genre, d);
        if (alive) setData(d);
      })
      .catch(() => alive && setData({ songs: [], playlists: [] }));
    return () => {
      alive = false;
    };
  }, [genre]);

  const mine = usePlaySource({ key: "pulse-mix", title: "Pulse Mix", route: { kind: "mix" } });
  const genreSource = { key: `genre:${genre}`, title: `${genre} mix`, route: { kind: "mix" } as const };
  const ofGenre = usePlaySource(genreSource);

  return (
    <Page tint={tint} title="Mix">
      <Hero tint={tint} art={<div className="mix-hero-art"><Sparkles size={96} /></div>} label="Made for you" title="Mix" meta={<span>Endless mixes from your taste and any genre you pick.</span>} />
      <PageBody tint={tint}>
        <div className="mix-feature">
          <div>
            <div className="shelf-kicker">Your taste</div>
            <h2 className="mix-feature-title">Pulse Mix</h2>
            <p className="muted">{artistIds.length ? "Built from the artists you like and play most." : "Like a few songs and your mix gets personal."}</p>
          </div>
          <PlayCircle size={56} onClick={() => mine.toggle(() => (artistIds.length ? fetchArtistMix(artistIds) : Promise.resolve(likes)))} playing={mine.playing} />
        </div>

        <div className="wrap-chips">
          <Chips options={GENRES.map((g) => [g, g])} value={genre} onChange={setGenre} />
        </div>

        <div className="mix-genre-head">
          <PlayCircle size={48} playing={ofGenre.playing} onClick={() => data?.songs.length && ofGenre.toggle(data.songs)} />
          <h2 className="section-h2" style={{ margin: 0 }}>
            {genre} mix
          </h2>
        </div>
        {!data ? <SkeletonRows count={8} /> : <TrackTable tracks={data.songs.slice(0, 25)} source={genreSource} />}
        {data && data.playlists.length > 0 && (
          <Shelf title={`${genre} playlists`}>
            {data.playlists.map((c) => (
              <CollCard key={c.id} c={c} />
            ))}
          </Shelf>
        )}
      </PageBody>
    </Page>
  );
}

export function StatsView() {
  const { plays, likes, history, playlists, prefs } = usePulse();
  const tint = "#3b2a66";
  const known = useMemo(() => {
    const m = new Map<string, Track>();
    for (const t of [...history, ...likes, ...playlists.flatMap((p) => p.tracks)]) m.set(t.id, t);
    return m;
  }, [history, likes, playlists]);

  const totalSecs = plays.reduce((s, p) => s + p.secs, 0);
  const monthAgo = Date.now() - 30 * 86400e3;
  const monthSecs = plays.filter((p) => p.at >= monthAgo).reduce((s, p) => s + p.secs, 0);

  const topArtists = useMemo(() => {
    const counts = new Map<string, { name: string; count: number; thumb?: string | null; id?: string | null }>();
    for (const p of plays) {
      const name = p.artist.split(",")[0]?.trim() || "Unknown";
      const t = known.get(p.id);
      const cur = counts.get(name) ?? { name, count: 0, thumb: t?.thumbnail, id: t?.artistId };
      cur.count += 1;
      if (!cur.thumb && t?.thumbnail) cur.thumb = t.thumbnail;
      if (!cur.id && t?.artistId) cur.id = t.artistId;
      counts.set(name, cur);
    }
    return Array.from(counts.values()).sort((a, b) => b.count - a.count).slice(0, 10);
  }, [plays, known]);

  const topSongs = useMemo(() => {
    const map = new Map<string, { t: Track; count: number }>();
    for (const p of plays) {
      const t = known.get(p.id) ?? { id: p.id, title: p.title, artist: p.artist, seconds: 0 };
      const cur = map.get(p.id) ?? { t, count: 0 };
      cur.count += 1;
      map.set(p.id, cur);
    }
    return Array.from(map.values()).sort((a, b) => b.count - a.count).slice(0, 20);
  }, [plays, known]);
  const countFor = new Map(topSongs.map((s) => [s.t.id, s.count]));
  const { setRoute } = usePulse();
  const topSource = { key: "top-songs", title: "Your top songs", route: { kind: "stats" } as const };

  return (
    <Page tint={tint} title="Your stats">
      <Hero tint={tint} label="Profile" title={prefs.userName.trim() || "Your stats"} meta={<span>{plays.length} plays synced across your devices</span>} />
      <PageBody tint={tint}>
        <div className="stat-tiles">
          {[
            [formatTotal(totalSecs), "Listening time"],
            [formatTotal(monthSecs), "Last 30 days"],
            [String(plays.length), "Plays"],
            [String(likes.length), "Liked songs"],
          ].map(([v, l]) => (
            <div key={l} className="stat-tile">
              <div className="stat-value">{v}</div>
              <div className="stat-label">{l}</div>
            </div>
          ))}
        </div>
        {plays.length === 0 ? (
          <EmptyState icon={<Sparkles size={40} />} title="No listening yet" body="Play music on your iPhone or PC and your stats show up here." />
        ) : (
          <>
            <Shelf title="Top artists">
              {topArtists.map((a) => (
                <StatArtist key={a.name} a={a} onOpen={() => setRoute(artistRoute(a.id || `name:${a.name}`, a.name))} />
              ))}
            </Shelf>
            <h2 className="section-h2" style={{ marginTop: 24 }}>
              Top songs
            </h2>
            <TrackTable
              tracks={topSongs.map((s) => s.t)}
              source={topSource}
              extra={(t) => <span className="play-count">{countFor.get(t.id)} plays</span>}
            />
            <button className="see-more" onClick={() => player.playList(topSongs.map((s) => s.t), topSource)}>
              Play your top songs
            </button>
          </>
        )}
      </PageBody>
    </Page>
  );
}

function Toggle({ on, onChange, label }: { on: boolean; onChange: (v: boolean) => void; label: string }) {
  return (
    <button className={`switch ${on ? "on" : ""}`} role="switch" aria-checked={on} aria-label={label} onClick={() => onChange(!on)}>
      <span />
    </button>
  );
}

function Row({ title, desc, children }: { title: string; desc?: string; children: React.ReactNode }) {
  return (
    <div className="set-row">
      <div>
        <div className="set-title">{title}</div>
        {desc && <div className="set-desc">{desc}</div>}
      </div>
      <div className="set-control">{children}</div>
    </div>
  );
}

const LOOKS: Array<[Look, string, string]> = [
  ["spotify", "Spotify", "Dark panels, covers up front"],
  ["talyo", "Talyo's", "Soft glass, cream and serif titles"],
];

/** Each design as a small drawing of itself. */
function LookPicker() {
  const look = useLook();
  return (
    <div className="looks" role="radiogroup" aria-label="Theme">
      {LOOKS.map(([id, name, about]) => (
        <button key={id} role="radio" aria-checked={look === id} className={`look ${id} ${look === id ? "on" : ""}`} onClick={(e) => look !== id && reveal(() => setLook(id), e)}>
          <span className="look-art" aria-hidden>
            <span className="look-side">
              <i /><i /><i /><i />
            </span>
            <span className="look-main">
              <b />
              <span>
                <i /><i /><i />
              </span>
            </span>
            <span className="look-bar">
              <i />
            </span>
          </span>
          <span className="look-name">
            {name}
            {look === id && <Check size={14} strokeWidth={3} />}
          </span>
          <span className="set-desc">{about}</span>
        </button>
      ))}
    </div>
  );
}

export function SettingsView() {
  const { prefs, updatePrefs, session, setAccountModalOpen, clearHistory, downloads, syncNow, syncStatus, syncError } = usePulse();
  const talyo = useLook() === "talyo";
  const appear = (theme: "dark" | "light", e: React.MouseEvent) => {
    if (theme === prefs.theme) return;
    talyo ? reveal(() => updatePrefs({ theme }), e) : updatePrefs({ theme });
  };
  const totalBytes = downloads.reduce((s, d) => s + d.bytes, 0);

  return (
    <div className="main-scroll scroll">
      <div className="settings">
        <h1 className="page-h1">Settings</h1>

        <section className="set-section">
          <h2>Account</h2>
          <div className="account-card">
            <div className="account-avatar">{(session?.user.displayName || prefs.userName || "P").slice(0, 1).toUpperCase()}</div>
            <div style={{ flex: 1, minWidth: 0 }}>
              <div className="set-title">{session ? session.user.displayName || session.user.email : "Not signed in"}</div>
              <div className="set-desc">
                {session ? (
                  <>
                    <Cloud size={13} style={{ verticalAlign: -2 }} /> {session.user.email} · {syncStatus === "syncing" ? "Syncing…" : session.lastSyncedAt ? `Synced ${new Date(session.lastSyncedAt).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}` : "Waiting to sync"}
                    {syncError && <div>{syncError}</div>}
                  </>
                ) : (
                  "Sign in to keep likes, playlists and stats in sync with your iPhone."
                )}
              </div>
            </div>
            {session && (
              <button className="btn-outline" onClick={() => void syncNow()}>
                <RefreshCw size={14} className={syncStatus === "syncing" ? "spin" : ""} /> Sync now
              </button>
            )}
            <button className="btn-white" onClick={() => setAccountModalOpen(true)}>
              {session ? "Manage" : "Sign in"}
            </button>
          </div>
          <Row title="Display name" desc="Shown in your greeting and synced to your iPhone.">
            <input className="set-input" placeholder="Your name" value={prefs.userName} onChange={(e) => updatePrefs({ userName: e.target.value })} />
          </Row>
        </section>

        <section className="set-section">
          <h2>Display</h2>
          <div className="set-title">Theme</div>
          <LookPicker />
          <Row title="Appearance" desc="Synced across devices.">
            <div className="seg">
              <button className={prefs.theme === "dark" ? "on" : ""} onClick={(e) => appear("dark", e)}>
                Dark
              </button>
              <button className={prefs.theme === "light" ? "on" : ""} onClick={(e) => appear("light", e)}>
                Light
              </button>
            </div>
          </Row>
          <Row title="Accent colour" desc="Used for highlights and the play button.">
            <div className="swatches">
              {ACCENT_CHOICES.map((c) => (
                <button key={c.hex} className="swatch" title={c.name} aria-label={c.name} style={{ background: c.hex }} onClick={() => updatePrefs({ accent: c.hex })}>
                  {prefs.accent.toLowerCase() === c.hex.toLowerCase() && <Check size={14} strokeWidth={3} />}
                </button>
              ))}
            </div>
          </Row>
          {talyo && (
            <Row title="Lyrics background" desc="Dynamic moves with the song, in the colours of its cover.">
              <div className="seg">
                <button className={prefs.liveLyrics ? "on" : ""} onClick={() => updatePrefs({ liveLyrics: true })}>
                  Dynamic
                </button>
                <button className={prefs.liveLyrics ? "" : "on"} onClick={() => updatePrefs({ liveLyrics: false })}>
                  Static
                </button>
              </div>
            </Row>
          )}
        </section>

        <section className="set-section">
          <h2>Playback</h2>
          <Row title="Streaming quality" desc="High uses the best available audio.">
            <div className="seg">
              <button className={prefs.quality === "high" ? "on" : ""} onClick={() => updatePrefs({ quality: "high" })}>
                High
              </button>
              <button className={prefs.quality === "low" ? "on" : ""} onClick={() => updatePrefs({ quality: "low" })}>
                Data saver
              </button>
            </div>
          </Row>
          <Row title="Autoplay" desc="Keep playing similar songs when your queue ends.">
            <Toggle label="Autoplay" on={prefs.autoplay} onChange={(v) => updatePrefs({ autoplay: v })} />
          </Row>
          <Row title="Skip sponsor segments" desc="SponsorBlock for music videos. Synced across devices.">
            <Toggle label="SponsorBlock" on={prefs.sponsorBlock} onChange={(v) => updatePrefs({ sponsorBlock: v })} />
          </Row>
        </section>

        <section className="set-section">
          <h2>Storage</h2>
          <Row title="Offline downloads" desc={`${downloads.length} songs · ${(totalBytes / (1024 * 1024)).toFixed(1)} MB on this PC`}>
            <span />
          </Row>
          <Row title="Listening history" desc="Clears Recently Played on this PC and on your other PCs.">
            <button className="btn-outline" onClick={clearHistory}>
              Clear
            </button>
          </Row>
        </section>

        <p className="set-foot">Pulse for Windows · v{version}</p>
      </div>
    </div>
  );
}

