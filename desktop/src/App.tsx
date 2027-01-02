import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { AccountModal } from "./components/AccountModal";
import { CollectionView, DiscographyView, LibraryDetailView } from "./components/Collection";
import { HomeView } from "./components/Home";
import { LyricsView } from "./components/LyricsView";
import { MixView, SettingsView, StatsView } from "./components/Pages";
import { PlayerBar } from "./components/PlayerBar";
import { RightPanel } from "./components/RightPanel";
import { MoodView, SearchView } from "./components/Search";
import { Sidebar } from "./components/Sidebar";
import { TalyoSidebar } from "./components/TalyoSidebar";
import { TopBar } from "./components/TopBar";
import { MenuProvider, Tooltips } from "./components/ui";
import { useLight } from "./lib/light";
import { useTalyo } from "./lib/look";
import { routeKey } from "./lib/nav";
import { usePlayer } from "./lib/player";
import { PulseProvider, usePulse } from "./lib/store";
import { FloatingScrollbar } from "./components/FloatingScrollbar";
import { useToast } from "./lib/toast";
import { useArtworkColor } from "./lib/useArtworkColor";

const scrolls = new Map<string, number>();

function Main() {
  const { route } = usePulse();
  const key = routeKey(route);
  const box = useRef<HTMLElement>(null);

  // going back lands where the page was left
  useLayoutEffect(() => {
    const top = scrolls.get(key) ?? 0;
    const el = box.current?.querySelector(".main-scroll");
    if (!el) return;
    if (top) el.scrollTop = top;
    const save = () => scrolls.set(key, el.scrollTop);
    el.addEventListener("scroll", save, { passive: true });
    return () => el.removeEventListener("scroll", save);
  }, [key]);

  return (
    <main className="main panel" key={key} ref={box}>
      {route.kind === "home" && <HomeView />}
      {route.kind === "search" && <SearchView />}
      {route.kind === "mix" && <MixView />}
      {route.kind === "stats" && <StatsView />}
      {route.kind === "settings" && <SettingsView />}
      {route.kind === "lyrics" && <LyricsView />}
      {(route.kind === "liked" || route.kind === "history" || route.kind === "downloads") && <LibraryDetailView kind={route.kind} />}
      {route.kind === "playlist" && <LibraryDetailView kind="playlist" playlistId={route.id} />}
      {route.kind === "collection" && <CollectionView coll={route.coll} />}
      {route.kind === "discography" && <DiscographyView coll={route.coll} />}
      {route.kind === "mood" && <MoodView title={route.title} params={route.params} />}
      <FloatingScrollbar within={box} />
    </main>
  );
}

function Toast() {
  const toast = useToast();
  return toast ? (
    <div className="toast" key={toast.id} role="status">
      {toast.text}
    </div>
  ) : null;
}

/** The window's name is the song, as in the taskbar. */
function Title() {
  const text = usePlayer((s) => (s.current && s.playing ? `${s.current.title} · ${s.current.artist}` : "Pulse"));
  useEffect(() => {
    document.title = text;
  }, [text]);
  return null;
}

/** Talyo's theme: one surface, with the sidebar beside everything and the player floating over the page. */
function TalyoShell() {
  const t = usePlayer((s) => s.current);
  const playing = usePlayer((s) => s.playing);
  const tint = useArtworkColor(t?.thumbnail, "#0b5f68");
  useLight();
  return (
    <div className={`app ty ${playing ? "playing" : ""}`} style={{ "--song": tint } as React.CSSProperties} onContextMenu={(e) => e.preventDefault()}>
      <div className="ty-aura" aria-hidden>
        <i />
        <i />
      </div>
      <TalyoSidebar />
      <div className="ty-stage">
        <TopBar />
        <div className="body">
          <Main />
          <RightPanel />
        </div>
        <PlayerBar />
      </div>
      <AccountModal />
      <Toast />
      <Tooltips />
      <Title />
    </div>
  );
}

function Shell() {
  const [side, setSide] = useState(() => Number(localStorage.getItem("pulse_sidebar")) || 300);
  useEffect(() => localStorage.setItem("pulse_sidebar", String(side)), [side]);
  useEffect(() => document.getElementById("splash")?.remove(), []);
  const talyo = useTalyo();
  if (talyo) return <TalyoShell />;
  return (
    <div className="app" style={{ "--side": `${side}px` } as React.CSSProperties} onContextMenu={(e) => e.preventDefault()}>
      <TopBar />
      <div className="body">
        <Sidebar width={side} setWidth={setSide} />
        <Main />
        <RightPanel />
      </div>
      <PlayerBar />
      <AccountModal />
      <Toast />
      <Tooltips />
      <Title />
    </div>
  );
}

export function App() {
  return (
    <PulseProvider>
      <MenuProvider>
        <Shell />
      </MenuProvider>
    </PulseProvider>
  );
}
