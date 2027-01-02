import { useEffect, useMemo, useState } from "react";
import { artistIdOf, firstArtist } from "../lib/artists";
import { useLyrics } from "../lib/lyrics";
import { artistRoute } from "../lib/nav";
import { player, usePlayer, usePosition } from "../lib/player";
import { usePulse } from "../lib/store";
import { formatClock, type PlayEvent, type Track } from "../lib/types";
import { PauseIcon, PlayIcon } from "./icons";
import { Cover, LikeButton } from "./ui";

/** Digits that roll to their new value instead of jumping. */
export function Odometer({ value, className = "" }: { value: string; className?: string }) {
  return (
    <span className={`ty-odo ${className}`} aria-label={value}>
      {value.split("").map((ch, i) => (
        <span key={i} aria-hidden>
          <i key={ch}>{ch}</i>
        </span>
      ))}
    </span>
  );
}

function useNow(every: number) {
  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const t = window.setInterval(() => setNow(new Date()), every);
    return () => window.clearInterval(t);
  }, [every]);
  return now;
}

const greeting = (h: number) => (h < 5 ? "Still up" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening");

function Clock() {
  const now = useNow(5000);
  const [time, half] = now.toLocaleTimeString("en", { hour: "numeric", minute: "2-digit" }).split(/\s/);
  return (
    <span className="ty-clock">
      <Odometer value={time} />
      {half && <small>{half}</small>}
    </span>
  );
}

/** The line being sung with the next one under it, or what the song is from. */
function Lines({ t, playing }: { t: Track; playing: boolean }) {
  const lyrics = useLyrics(t, playing);
  const now = usePosition();
  const source = usePlayer((s) => s.source?.title);
  const lines = lyrics?.lines?.filter((l) => l.text.trim());
  const at = lines?.length ? lines.findLastIndex((l) => l.start <= now + 0.2) : -1;
  if (!lines?.length) {
    const from = t.album || source;
    return <p className="ty-line from" dir="auto">{from ? `From ${from}` : "\u00a0"}</p>;
  }
  return (
    <div className="ty-lines" key={at}>
      <p className="ty-line" dir="auto">{lines[at]?.text ?? "\u266a"}</p>
      <p className="ty-line next" dir="auto">{lines[at + 1]?.text ?? "\u00a0"}</p>
    </div>
  );
}

/** The next few songs, a click away. */
function NextUp() {
  const queue = usePlayer((s) => s.queue);
  const upcoming = usePlayer((s) => s.upcoming);
  const next = [...queue.map((t, i) => ({ t, go: () => player.jumpToQueued(i) })), ...upcoming.slice(0, 4).map((t, i) => ({ t, go: () => player.jumpToUpcoming(i) }))].slice(0, 4);
  if (!next.length) return null;
  return (
    <div className="ty-next">
      <div className="ty-kicker">Up next</div>
      {next.map(({ t, go }, i) => (
        <button key={`${t.id}-${i}`} onClick={go} aria-label={`Play ${t.title}`}>
          <span className="ty-next-art">
            <Cover src={t.thumbnail} px={96} />
            <PlayIcon size={14} />
          </span>
          <span className="ty-next-text">
            <b dir="auto">{t.title}</b>
            <small dir="auto">{t.artist}</small>
          </span>
        </button>
      ))}
    </div>
  );
}

/** The song as a road, with a light travelling along it. */
function Road() {
  const now = usePosition();
  const duration = usePlayer((s) => s.duration);
  const part = duration > 0 ? Math.min(1, now / duration) : 0;
  return (
    <div className="ty-road">
      <div
        className="ty-road-track"
        onPointerDown={(e) => {
          const r = e.currentTarget.getBoundingClientRect();
          if (duration) player.seek(((e.clientX - r.left) / r.width) * duration);
        }}
      >
        <span className="ty-road-fill" style={{ width: `${part * 100}%` }} />
        <span className="ty-road-dot" style={{ left: `${part * 100}%` }} />
      </div>
      <div className="ty-road-times">
        <span>{formatClock(now)}</span>
        <span>{duration ? `${formatClock(Math.max(0, duration - now))} left` : ""}</span>
      </div>
    </div>
  );
}

function NowCard() {
  const { likes, setRoute } = usePulse();
  const t = usePlayer((s) => s.current);
  const playing = usePlayer((s) => s.playing);
  const start = () => (t ? player.toggle() : likes.length && player.playList(likes, { key: "liked", title: "Liked Songs", route: { kind: "liked" } }));
  return (
    <section className="ty-now ty-card rim" aria-label="Now playing">
      {t && (
        <button className="ty-now-art" key={t.id} onClick={() => setRoute({ kind: "lyrics" })} aria-label="Show the lyrics">
          <Cover src={t.thumbnail} px={480} />
        </button>
      )}
      <div className="ty-now-main">
        <div className="ty-kicker">
          {playing && <span className="ty-pulse" />}
          {t ? (playing ? "Now playing" : "Where you left off") : "Ready when you are"}
        </div>
        <h2 key={t?.id} dir="auto" title={t?.title}>
          {t ? t.title : "Nothing playing yet"}
        </h2>
        {t ? (
          <a className={`ty-now-artist ${artistIdOf(t) ? "" : "plain"}`} dir="auto" onClick={() => artistIdOf(t) && setRoute(artistRoute(artistIdOf(t)!, firstArtist(t)))}>
            {t.artist}
          </a>
        ) : (
          <span className="ty-now-artist">{likes.length ? "Start with the songs you love" : "Search for a song to begin"}</span>
        )}
        {t && <Lines t={t} playing={playing} />}
        <div className="ty-now-foot">
          <button className="ty-solid glint" onClick={start} disabled={!t && !likes.length}>
            {playing ? <PauseIcon size={14} /> : <PlayIcon size={14} />}
            <span>{playing ? "Pause" : t ? "Resume" : "Play Liked Songs"}</span>
          </button>
          {t && <LikeButton t={t} size={18} />}
          {t && <Road />}
        </div>
      </div>
      {t && <NextUp />}
    </section>
  );
}

const DAY = 86400e3;
const midnight = (at: number) => new Date(at).setHours(0, 0, 0, 0);

function week(plays: PlayEvent[]) {
  const today = midnight(Date.now());
  const days = Array.from({ length: 7 }, (_, i) => ({ at: midnight(today - (6 - i) * DAY + DAY / 2), secs: 0 }));
  const artists = new Map<string, number>();
  const on = new Set<number>();
  for (const p of plays) {
    const d = midnight(p.at);
    on.add(d);
    const day = days.find((x) => x.at === d);
    if (!day) continue;
    day.secs += p.secs;
    const name = p.artist.split(",")[0].trim();
    artists.set(name, (artists.get(name) ?? 0) + p.secs);
  }
  // today still counts as open, so a run isn't lost in the morning
  let run = 0;
  for (let d = on.has(today) ? today : midnight(today - DAY / 2); on.has(d); d = midnight(d - DAY / 2)) run += 1;
  const top = [...artists].sort((a, b) => b[1] - a[1])[0]?.[0];
  return { days, total: days.reduce((s, d) => s + d.secs, 0), run, top };
}

function WeekCard() {
  const { plays, setRoute } = usePulse();
  const { days, total, run, top } = useMemo(() => week(plays), [plays]);
  const most = Math.max(...days.map((d) => d.secs), 1);
  const mins = Math.round(total / 60);
  const length = (secs: number) => {
    const m = Math.round(secs / 60);
    return m < 60 ? `${m} min` : `${Math.floor(m / 60)} h ${m % 60} min`;
  };
  return (
    <section className="ty-week ty-card rim" role="button" tabIndex={0} onClick={() => setRoute({ kind: "stats" })} onKeyDown={(e) => e.key === "Enter" && setRoute({ kind: "stats" })}>
      <div className="ty-kicker">This week</div>
      <div className="ty-week-total">
        {mins >= 60 && (
          <>
            <Odometer value={String(Math.floor(mins / 60))} />
            <small>h</small>
          </>
        )}
        <Odometer value={String(mins % 60)} />
        <small>min</small>
      </div>
      <p className="ty-week-note">
        {mins ? (
          <>
            Mostly <b dir="auto">{top}</b>
            {run > 1 && <span>{run} days in a row</span>}
          </>
        ) : (
          "Your week begins with the first song."
        )}
      </p>
      <div className="ty-bars">
        {days.map((d, i) => (
          <div key={d.at} className={i === 6 ? "today" : ""} data-tip={`${new Date(d.at).toLocaleDateString("en", { weekday: "long" })}: ${length(d.secs)}`}>
            <span style={{ height: `${Math.max(5, (d.secs / most) * 100)}%`, animationDelay: `${120 + i * 45}ms` }} />
            <small>{new Date(d.at).toLocaleDateString("en", { weekday: "narrow" })}</small>
          </div>
        ))}
      </div>
    </section>
  );
}

/** The top of Home in Talyo's theme: a greeting, the song playing now and the week. */
export function TalyoHomeTop({ name }: { name: string }) {
  const now = useNow(60e3);
  return (
    <div className="ty-home-top">
      <header className="ty-greet">
        <div>
          <h1>
            {greeting(now.getHours())}
            {name && <>, <span dir="auto">{name}</span></>}
          </h1>
          <p>{now.toLocaleDateString("en", { weekday: "long", month: "long", day: "numeric" })}</p>
        </div>
        <Clock />
      </header>
      <div className="ty-hero-row">
        <NowCard />
        <WeekCard />
      </div>
    </div>
  );
}
