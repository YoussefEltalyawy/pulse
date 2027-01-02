import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { GearSixIcon, MoonIcon, PlusIcon, SidebarSimpleIcon, SunIcon, type Icon as PhosphorIcon, CaretDownIcon, ChartBarIcon, SparkleIcon, HouseIcon, SquaresFourIcon, HeartIcon, ClockCounterClockwiseIcon, ArrowCircleDownIcon, MagnifyingGlassIcon } from "@phosphor-icons/react";
import { reveal } from "../lib/look";
import { routeKey, type NavRoute } from "../lib/nav";
import { usePulse } from "../lib/store";
import { PauseIcon, PlayIcon } from "./icons";
import { useLibrary, type Row } from "./Sidebar";
import { useAccount } from "./TopBar";
import { Equalizer, useMenu } from "./ui";

const WIDE = "pulse_ty_wide";
const FOLDED = "pulse_ty_folded";

const PAGES: Array<[NavRoute["kind"], string, PhosphorIcon]> = [
  ["home", "Home", HouseIcon],
  ["search", "Browse", SquaresFourIcon],
  ["mix", "Mix", SparkleIcon],
  ["stats", "Your stats", ChartBarIcon],
];
const OWN: Partial<Record<string, PhosphorIcon>> = { liked: HeartIcon, history: ClockCounterClockwiseIcon, downloads: ArrowCircleDownIcon };

/** The selected row's background: it flows to the next row, the edge facing it first. */
function Glide({ at, watch }: { at: string; watch: unknown }) {
  const el = useRef<HTMLDivElement>(null);
  const was = useRef<number | null>(null);
  useLayoutEffect(() => {
    const pill = el.current!;
    const place = () => {
      const row = pill.parentElement!.querySelector<HTMLElement>("[data-on]");
      if (!row) {
        pill.style.opacity = "0";
        was.current = null;
        return;
      }
      const top = row.offsetTop;
      if (was.current === top) return;
      const down = was.current !== null && top > was.current;
      pill.style.transitionDuration = was.current === null ? "0s, 0s, .15s" : down ? ".36s, .22s, .15s" : ".22s, .36s, .15s";
      pill.style.opacity = "1";
      pill.style.top = `${top}px`;
      pill.style.bottom = `${pill.parentElement!.offsetHeight - top - row.offsetHeight}px`;
      was.current = top;
    };
    place();
    // the list below it growing or folding moves the distance to the bottom
    const size = new ResizeObserver(() => {
      was.current = null;
      place();
    });
    size.observe(pill.parentElement!);
    return () => size.disconnect();
  }, [at, watch]);
  return <div ref={el} className="ty-glide" aria-hidden />;
}

export function TalyoSidebar() {
  const { route, setRoute, prefs, updatePrefs, likes, history, downloads } = usePulse();
  const { rows, create, play, playingKey, sourceKey } = useLibrary();
  const { name, trouble, accountMenu, status } = useAccount();
  const openMenu = useMenu();
  const [wide, setWide] = useState(() => localStorage.getItem(WIDE) !== "0");
  const [folded, setFolded] = useState<string[]>(() => JSON.parse(localStorage.getItem(FOLDED) ?? "[]"));
  const [finding, setFinding] = useState(false);
  const [query, setQuery] = useState("");
  useEffect(() => localStorage.setItem(WIDE, wide ? "1" : "0"), [wide]);
  useEffect(() => localStorage.setItem(FOLDED, JSON.stringify(folded)), [folded]);

  const here = routeKey(route);
  const light = prefs.theme === "light";
  const q = query.trim().toLowerCase();
  const match = (r: Row) => !q || r.title.toLowerCase().includes(q);
  const own = rows.filter((r) => OWN[r.key]);
  const count: Record<string, number> = { liked: likes.length, history: history.length, downloads: downloads.length };
  const groups: Array<[string, Row[]]> = [
    ["Playlists", rows.filter((r) => !OWN[r.key] && r.kind === "playlists" && match(r))],
    ["Albums", rows.filter((r) => r.kind === "albums" && match(r))],
    ["Artists", rows.filter((r) => r.kind === "artists" && match(r))],
  ];

  const menu = (e: React.MouseEvent, r: Row) => {
    e.preventDefault();
    const live = playingKey === r.key;
    openMenu(e, [{ label: live ? "Pause" : "Play", icon: live ? <PauseIcon size={16} /> : <PlayIcon size={16} />, onClick: () => play(r) }, ...(r.menu?.() ?? [])]);
  };
  const line = (r: Row) => {
    const OwnIcon = OWN[r.key];
    const live = playingKey === r.key;
    return (
      <div
        key={r.key}
        role="button"
        tabIndex={0}
        className={`ty-row ${OwnIcon ? "" : "pic"} ${sourceKey === r.key ? "source" : ""}`}
        data-on={here === r.key || undefined}
        data-tip={wide ? undefined : r.title}
        data-tip-side="right"
        onClick={() => setRoute(r.route)}
        onDoubleClick={() => sourceKey !== r.key && play(r)}
        onKeyDown={(e) => e.key === "Enter" && setRoute(r.route)}
        onContextMenu={(e) => menu(e, r)}
      >
        <span className={`ty-row-art ${r.kind === "artists" ? "round" : ""}`}>{OwnIcon ? <OwnIcon size={17} weight={here === r.key ? "fill" : "regular"} /> : r.art}</span>
        <span className="ty-row-name" dir="auto">
          {r.title}
        </span>
        <span className="ty-row-end">
          {live ? <Equalizer /> : OwnIcon && <small>{count[r.key]}</small>}
          <button
            aria-label={live ? "Pause" : `Play ${r.title}`}
            onClick={(e) => {
              e.stopPropagation();
              play(r);
            }}
          >
            {live ? <PauseIcon size={12} /> : <PlayIcon size={12} />}
          </button>
        </span>
      </div>
    );
  };

  return (
    <aside className={`ty-side ${wide ? "" : "slim"}`}>
      <div className="ty-side-top" data-tauri-drag-region>
        <button className="ty-tool" onClick={() => setWide(!wide)} data-tip={wide ? "Hide the sidebar" : "Show the sidebar"} data-tip-side="right" aria-label="Sidebar">
          <SidebarSimpleIcon size={17} />
        </button>
        <span className="ty-brand" data-tauri-drag-region>
          <img src="/icon.png" alt="" draggable={false} /> Pulse
        </span>
      </div>

      <div className="ty-list scroll">
        <nav>
          <Glide at={here} watch={`${wide}${folded}${q}`} />
          {PAGES.map(([kind, label, Icon]) => (
            <div
              key={kind}
              role="button"
              tabIndex={0}
              className="ty-row"
              data-on={route.kind === kind || undefined}
              data-tip={wide ? undefined : label}
              data-tip-side="right"
              aria-label={label}
              onClick={() => setRoute({ kind } as NavRoute)}
              onKeyDown={(e) => e.key === "Enter" && setRoute({ kind } as NavRoute)}
            >
              <span className="ty-row-art">
                <Icon size={17} weight={route.kind === kind ? "fill" : "regular"} />
              </span>
              <span className="ty-row-name">{label}</span>
            </div>
          ))}

          <div className="ty-group">
            {finding ? (
              <input
                autoFocus
                placeholder="Find in your library"
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                onBlur={() => !query && setFinding(false)}
                onKeyDown={(e) => e.key === "Escape" && (setQuery(""), setFinding(false))}
              />
            ) : (
              <>
                <span>Library</span>
                <button onClick={() => setFinding(true)} data-tip="Find in your library" aria-label="Find in your library">
                  <MagnifyingGlassIcon size={13} />
                </button>
              </>
            )}
          </div>
          {own.filter(match).map(line)}

          {groups.map(([label, list]) =>
            list.length || (label === "Playlists" && !q) ? (
              <div key={label} className={`ty-fold ${folded.includes(label) && !q ? "shut" : ""}`}>
                <div className="ty-group">
                  <button className="ty-group-name" onClick={() => setFolded((f) => (f.includes(label) ? f.filter((x) => x !== label) : [...f, label]))} aria-expanded={!folded.includes(label)}>
                    {label} <CaretDownIcon size={10} weight="bold" />
                  </button>
                  {label === "Playlists" && (
                    <button onClick={create} data-tip="New playlist" aria-label="Create a playlist">
                      <PlusIcon size={13} weight="bold" />
                    </button>
                  )}
                </div>
                <div className="ty-fold-body">
                  <div>{(!folded.includes(label) || q) && list.map(line)}</div>
                </div>
              </div>
            ) : null
          )}
        </nav>
      </div>

      <div className="ty-side-foot">
        <button className="ty-me" onClick={(e) => accountMenu(e, true)} aria-label="Account" data-tip={wide ? undefined : name || "Account"} data-tip-side="right">
          <span className="avatar">{(name || "P").slice(0, 1).toUpperCase()}</span>
          <span className="ty-me-text">
            <strong dir="auto">{name || "Account"}</strong>
            <small className={trouble ? "bad" : ""}>{status}</small>
          </span>
        </button>
        <button className="ty-tool ty-sun" onClick={(e) => reveal(() => updatePrefs({ theme: light ? "dark" : "light" }), e)} data-tip={light ? "Dark" : "Light"} aria-label={light ? "Use the dark appearance" : "Use the light appearance"}>
          {light ? <MoonIcon key="m" size={17} /> : <SunIcon key="s" size={17} />}
        </button>
        <button className="ty-tool ty-gear" onClick={() => setRoute({ kind: "settings" })} data-on={route.kind === "settings" || undefined} data-tip="Settings" aria-label="Settings">
          <GearSixIcon size={17} weight={route.kind === "settings" ? "fill" : "regular"} />
        </button>
      </div>
    </aside>
  );
}
