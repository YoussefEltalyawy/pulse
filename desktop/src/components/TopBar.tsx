import { useEffect, useRef, useState } from "react";
import { BarChart3, ChevronLeft, ChevronRight, Cloud, CloudOff, Home, LayoutGrid, LogOut, RefreshCw, Search, Settings, Sparkles, User, X } from "lucide-react";
import { usePulse } from "../lib/store";
import { useMenu } from "./ui";

export function TopBar() {
  const {
    route,
    setRoute,
    goBack,
    goForward,
    canGoBack,
    canGoForward,
    searchQuery,
    setSearchQuery,
    session,
    syncStatus,
    syncNow,
    logout,
    setAccountModalOpen,
    prefs,
  } = usePulse();
  const input = useRef<HTMLInputElement>(null);
  const [focused, setFocused] = useState(false);
  const openMenu = useMenu();

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") {
        e.preventDefault();
        input.current?.focus();
        input.current?.select();
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, []);

  const name = session?.user.displayName || prefs.userName || session?.user.email || "";
  const initial = (name || "P").slice(0, 1).toUpperCase();

  const accountMenu = (e: React.MouseEvent) => {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
    openMenu({ clientX: r.right - 220, clientY: r.bottom + 8 }, [
      { label: session ? "Account & sync" : "Sign in to Pulse", icon: <User size={16} />, onClick: () => setAccountModalOpen(true) },
      ...(session ? [{ label: "Sync now", icon: <RefreshCw size={16} />, onClick: () => void syncNow() }] : []),
      { label: "Settings", icon: <Settings size={16} />, onClick: () => setRoute({ kind: "settings" }) },
      ...(session ? [{ label: "d", divider: true }, { label: "Log out", icon: <LogOut size={16} />, onClick: () => void logout() }] : []),
    ]);
  };

  return (
    <header className="topbar">
      <div className="topbar-left">
        <button className="brand" onClick={() => setRoute({ kind: "home" })} aria-label="Pulse home">
          <img src="/icon.png" alt="" />
        </button>
        <button className="nav-arrow" disabled={!canGoBack} onClick={goBack} aria-label="Go back">
          <ChevronLeft size={22} />
        </button>
        <button className="nav-arrow" disabled={!canGoForward} onClick={goForward} aria-label="Go forward">
          <ChevronRight size={22} />
        </button>
      </div>

      <div className="topbar-center">
        <button
          className={`home-btn ${route.kind === "home" ? "active" : ""}`}
          onClick={() => setRoute({ kind: "home" })}
          aria-label="Home"
          title="Home"
        >
          <Home size={22} fill={route.kind === "home" ? "currentColor" : "none"} />
        </button>
        <div className={`search-pill ${focused ? "focused" : ""}`} onClick={() => input.current?.focus()}>
          <Search size={22} className="search-icon" />
          <input
            ref={input}
            value={searchQuery}
            placeholder="What do you want to play?"
            onFocus={() => {
              setFocused(true);
              if (route.kind !== "search") setRoute({ kind: "search" });
            }}
            onBlur={() => setFocused(false)}
            onChange={(e) => {
              setSearchQuery(e.target.value);
              if (route.kind !== "search") setRoute({ kind: "search" });
            }}
            onKeyDown={(e) => e.key === "Escape" && (setSearchQuery(""), input.current?.blur())}
          />
          {searchQuery ? (
            <button className="search-clear" onClick={() => setSearchQuery("")} aria-label="Clear search">
              <X size={20} />
            </button>
          ) : (
            <span className="kbd">Ctrl K</span>
          )}
          <span className="search-divider" />
          <button
            className={`browse-btn ${route.kind === "search" && !searchQuery ? "active" : ""}`}
            aria-label="Browse"
            title="Browse"
            onClick={(e) => {
              e.stopPropagation();
              setSearchQuery("");
              setRoute({ kind: "search" });
            }}
          >
            <LayoutGrid size={20} />
          </button>
        </div>
      </div>

      <div className="topbar-right">
        <button className={`top-pill ${route.kind === "mix" ? "active" : ""}`} onClick={() => setRoute({ kind: "mix" })}>
          <Sparkles size={16} /> Mix
        </button>
        <button className={`top-icon ${route.kind === "stats" ? "active" : ""}`} onClick={() => setRoute({ kind: "stats" })} title="Your stats" aria-label="Your stats">
          <BarChart3 size={18} />
        </button>
        <button
          className={`top-icon sync-${session ? syncStatus : "off"}`}
          onClick={() => (session ? void syncNow() : setAccountModalOpen(true))}
          title={session ? (syncStatus === "error" ? "Sync error — click to retry" : syncStatus === "syncing" ? "Syncing…" : "Synced with your iPhone") : "Sign in to sync with iPhone"}
          aria-label="Sync status"
        >
          {session ? <Cloud size={18} className={syncStatus === "syncing" ? "pulse-anim" : ""} /> : <CloudOff size={18} />}
        </button>
        <button className="avatar-btn" onClick={accountMenu} aria-label="Account menu" title={name || "Account"}>
          <span className="avatar">{initial}</span>
        </button>
      </div>
    </header>
  );
}
