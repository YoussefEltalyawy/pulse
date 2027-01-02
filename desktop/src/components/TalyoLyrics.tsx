import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { artistIdOf, firstArtist } from "../lib/artists";
import type { LyricLine } from "../lib/engine";
import { useLyrics } from "../lib/lyrics";
import { artistRoute } from "../lib/nav";
import { player, usePlayer, usePosition } from "../lib/player";
import { usePulse } from "../lib/store";
import { Cover } from "./ui";

const still = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const EARLY = 0.25; // a line starts moving just before it is sung

/** The lines as sung, with a rest put in before a late first line and nothing said twice for silence. */
function withRests(lines: LyricLine[]): LyricLine[] {
  const out: LyricLine[] = [];
  if (lines[0]?.start > 4) out.push({ text: "", start: 0 });
  for (const l of lines) {
    const text = l.text.replace(/^[\s♪♫]+$/, "").trim();
    if (!text && out.at(-1)?.text === "") continue;
    out.push({ ...l, text });
  }
  while (out.at(-1)?.text === "") out.pop();
  return out;
}

/** Three dots that fill while nobody sings. */
function Rest({ from, to }: { from: number; to: number }) {
  const now = usePosition();
  const part = Math.max(0, Math.min(1, (now - from) / Math.max(0.1, to - from)));
  return (
    <span className="tl-dots" aria-label="Instrumental">
      {[0, 1, 2].map((n) => (
        <i key={n} style={{ opacity: 0.25 + 0.75 * Math.max(0, Math.min(1, part * 3 - n)) }} />
      ))}
    </span>
  );
}

function Synced({ lines: raw, source }: { lines: LyricLine[]; source?: string | null }) {
  const lines = useMemo(() => withRests(raw), [raw]);
  const now = usePosition();
  const active = lines.findLastIndex((l) => l.start <= now + EARLY);
  const box = useRef<HTMLDivElement>(null);
  const [free, setFree] = useState(false); // the listener is scrolling
  const wait = useRef(0);
  const seen = useRef<Map<Element, number>>(new Map());

  const roam = () => {
    setFree(true);
    window.clearTimeout(wait.current);
    wait.current = window.setTimeout(() => setFree(false), 3500);
  };
  useEffect(() => () => window.clearTimeout(wait.current), []);

  const middle = (el: Element) => {
    const r = el.getBoundingClientRect();
    return r.top + r.height / 2;
  };
  // Where each line stood before the change, so it can travel from there, each a moment after the one above it.
  const follow = (smooth: boolean) => {
    const el = box.current;
    if (!el) return;
    const rows = [...el.querySelectorAll<HTMLElement>(".tl-line")];
    const was = seen.current;
    const target = rows[Math.max(0, active)];
    if (!target) return;
    for (const r of rows) r.getAnimations().forEach((a) => a.id === "travel" && a.cancel());
    el.scrollTop = target.offsetTop - el.clientHeight * 0.3;
    if (!smooth || still()) return;
    const view = el.getBoundingClientRect();
    rows.forEach((r, i) => {
      const from = was.get(r);
      if (from === undefined) return;
      const to = middle(r);
      const by = from - to;
      if (Math.abs(by) < 1 || Math.min(from, to) > view.bottom + 200 || Math.max(from, to) < view.top - 200) return;
      const a = r.animate([{ translate: `0 ${by}px` }, { translate: "0 0" }], { duration: 720, delay: Math.max(0, Math.min(9, i - active + 1)) * 38, easing: "cubic-bezier(0.3, 1.02, 0.3, 1)", fill: "backwards" });
      a.id = "travel";
    });
  };
  const settle = useRef(follow);
  settle.current = follow;
  const first = useRef(true);
  useLayoutEffect(() => {
    if (free) return;
    follow(!first.current);
    first.current = false;
  }, [active, free]);
  useEffect(() => {
    const el = box.current;
    if (!el) return;
    const o = new ResizeObserver(() => settle.current(false));
    o.observe(el);
    return () => o.disconnect();
  }, []);
  // measured while rendering the next state, before the page changes
  if (box.current) seen.current = new Map([...box.current.querySelectorAll(".tl-line")].map((r) => [r, middle(r)]));

  return (
    <div className={`tl-lines ${free ? "free" : ""}`} ref={box} onWheel={roam} onTouchMove={roam}>
      {lines.map((l, i) => {
        const away = Math.abs(i - active);
        const on = i === active;
        return (
          <p
            key={i}
            dir="auto"
            className={`tl-line ${on ? "on" : ""} ${l.text ? "" : "rest"}`}
            aria-current={on || undefined}
            style={{ "--away": Math.min(away, 6) } as React.CSSProperties}
            onClick={() => {
              player.seek(l.start);
              window.clearTimeout(wait.current);
              setFree(false);
            }}
          >
            <span>{l.text || (on && <Rest from={l.start} to={lines[i + 1]?.start ?? l.start + 5} />)}</span>
          </p>
        );
      })}
      {source && <p className="tl-source">{source}</p>}
    </div>
  );
}

/** Lyrics in Talyo's theme, after Apple Music: one bright line in heavy type, the others stepping back from it. */
export function TalyoLyrics() {
  const { setRoute } = usePulse();
  const t = usePlayer((s) => s.current);
  const lyrics = useLyrics(t);
  const say = (text: string) => <div className="tl-lines tl-say"><p>{text}</p></div>;
  return (
    <div className="tl">
      <div className="tl-back" key={t?.thumbnail ?? ""} aria-hidden>
        {t && <Cover src={t.thumbnail} px={96} />}
      </div>
      {t && (
        <div className="tl-song">
          <Cover src={t.thumbnail} px={640} />
          <h2 dir="auto">{t.title}</h2>
          <a dir="auto" className={artistIdOf(t) ? "" : "plain"} onClick={() => artistIdOf(t) && setRoute(artistRoute(artistIdOf(t)!, firstArtist(t)))}>
            {t.artist}
          </a>
        </div>
      )}
      {!t ? (
        say("Play a song to see its lyrics.")
      ) : lyrics === undefined ? (
        <div className="tl-lines tl-say"><span className="tl-dots busy" aria-label="Loading the lyrics"><i /><i /><i /></span></div>
      ) : !lyrics ? (
        say("No lyrics for this song yet.")
      ) : lyrics.lines?.length ? (
        <Synced key={t.id} lines={lyrics.lines} source={lyrics.source} />
      ) : (
        <div className="tl-lines tl-plain" key={t.id}>
          {lyrics.text.split("\n").map((l, i) => (
            <p key={i} dir="auto">{l || "\u00a0"}</p>
          ))}
          {lyrics.source && <p className="tl-source">{lyrics.source}</p>}
        </div>
      )}
    </div>
  );
}
