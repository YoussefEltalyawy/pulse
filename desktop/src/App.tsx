import { AccountModal } from "./components/AccountModal";
import { CollectionView, LibraryDetailView } from "./components/Collection";
import { HomeView } from "./components/Home";
import { MixView, SettingsView, StatsView } from "./components/Pages";
import { PlayerBar } from "./components/PlayerBar";
import { RightPanel } from "./components/RightPanel";
import { MoodView, SearchView } from "./components/Search";
import { Sidebar } from "./components/Sidebar";
import { TopBar } from "./components/TopBar";
import { MenuProvider } from "./components/ui";
import { PulseProvider, usePulse } from "./lib/store";

function Main() {
  const { route } = usePulse();
  const key = JSON.stringify(route);
  return (
    <main className="main panel" key={key}>
      {route.kind === "home" && <HomeView />}
      {route.kind === "search" && <SearchView />}
      {route.kind === "mix" && <MixView />}
      {route.kind === "stats" && <StatsView />}
      {route.kind === "settings" && <SettingsView />}
      {route.kind === "liked" && <LibraryDetailView kind="liked" />}
      {route.kind === "history" && <LibraryDetailView kind="history" />}
      {route.kind === "saved" && <LibraryDetailView kind="saved" />}
      {route.kind === "downloads" && <LibraryDetailView kind="downloads" />}
      {route.kind === "playlist" && <LibraryDetailView kind="playlist" playlistId={route.id} />}
      {route.kind === "collection" && <CollectionView coll={route.coll} />}
      {route.kind === "mood" && <MoodView title={route.title} params={route.params} />}
    </main>
  );
}

function Shell() {
  const { rightPanel, toast } = usePulse();
  return (
    <div className={`app ${rightPanel !== "none" ? "has-right" : ""}`} onContextMenu={(e) => e.preventDefault()}>
      <TopBar />
      <div className="body">
        <Sidebar />
        <Main />
        <RightPanel />
      </div>
      <PlayerBar />
      <AccountModal />
      {toast && (
        <div className="toast" key={toast}>
          {toast}
        </div>
      )}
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
