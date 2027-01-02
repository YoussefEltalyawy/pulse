import { useEffect, useRef, useState } from "react";
import { BarChart3, LogOut, RefreshCw, Settings, Sparkles, User } from "./glyphs";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { useTalyo } from "../lib/look";
import { usePulse } from "../lib/store";
import { isTauri } from "../lib/tauriBridge";
import { recentSearches, forgetSearch } from "../lib/searches";
import { BrowseIcon, ClockIcon, CloseIcon, HomeFilledIcon, HomeIcon, LeftIcon, RightIcon, SearchIcon } from "./icons";
import { useMenu } from "./ui";

function WindowButtons() {
  const win = getCurrentWindow();
  return (
    <div className="win-buttons">
      <button onClick={() => void win.minimize()} aria-label="Minimize">
        <svg width="10" height="10" viewBox="0 0 10 10" stroke="currentColor">
          <path d="M0 5.500h10" />
        </svg>
      </button>
      <button onClick={() => void win.toggleMaximize()} aria-label="Maximize">
        <svg width="10" height="10" viewBox="0 0 10 10" stroke="currentColor" fill="none">
          <rect x=".5" y=".5" width="9" height="9" rx="1" />
        </svg>
      </button>
      <button className="close" onClick={() => void win.close()} aria-label="Close">
        <svg width="10" height="10" viewBox="0 0 10 10" stroke="currentColor">
          <path d="M.5.5l9 9M9.500.5l-9 9" />
        </svg>
      </button>
    </div>
  );
}

const SYNC_TEXT = { idle: "Synced", synced: "Synced with your iPhone", syncing: "Syncing…", offline: "Offline. Changes are sent later", expired: "Log in again to sync", error: "Sync problem. Click to try again" };

/** The account's name, whether its sync needs attention, and its menu. */
export function useAccount() {
  const { setRoute, session, syncStatus, syncNow, logout, setAccountModalOpen, prefs } = usePulse();
  const openMenu = useMenu();
  const name = session?.user.displayName || prefs.userName || session?.user.email || "";
  const accountMenu = (e: React.MouseEvent, above = false) => {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
    openMenu(above ? { clientX: r.left, clientY: r.top - (session ? 246 : 148) } : { clientX: r.right - 220, clientY: r.bottom + 8 }, [
      { label: session ? "Account and sync" : "Log in", icon: <User size={16} />, onClick: () => setAccountModalOpen(true) },
      ...(session ? [{ label: "Sync now", icon: <RefreshCw size={16} />, onClick: () => void syncNow() }] : []),
      { label: "Your stats", icon: <BarChart3 size={16} />, onClick: () => setRoute({ kind: "stats" }) },
      { label: "Settings", icon: <Settings size={16} />, onClick: () => setRoute({ kind: "settings" }) },
      ...(session ? [{ label: "d", divider: true }, { label: "Log out", icon: <LogOut size={16} />, onClick: () => void logout() }] : []),
    ]);
  };
  const trouble = session && (syncStatus === "error" || syncStatus === "expired" || syncStatus === "offline");
  return { name, trouble, accountMenu, status: session ? SYNC_TEXT[syncStatus] : "Not signed in" };
}

export function TopBar() {
  const talyo = useTalyo();
  const { route, setRoute, goBack, goForward, canGoBack, canGoForward, searchQuery, setSearchQuery, session, syncStatus, setAccountModalOpen } = usePulse();
  const input = useRef<HTMLInputElement>(null);
  const [focused, setFocused] = useState(false);
  const [recent, setRecent] = useState(recentSearches);
  const home = route.kind === "home";

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const typing = /INPUT|TEXTAREA/.test((e.target as HTMLElement)?.tagName);
      if ((e.ctrlKey || e.metaKey) && /^[kl]$/i.test(e.key)) {
        e.preventDefault();
        input.current?.focus();
        input.current?.select();
      } else if (e.altKey && e.key === "ArrowLeft") goBack();
      else if (e.altKey && e.key === "ArrowRight") goForward();
      else if (e.key === "/" && !typing) {
        e.preventDefault();
        input.current?.focus();
      }
    };
    const onMouse = (e: MouseEvent) => (e.button === 3 ? goBack() : e.button === 4 && goForward());
    window.addEventListener("keydown", onKey);
    window.addEventListener("mouseup", onMouse);
    return () => {
      window.removeEventListener("keydown", onKey);
      window.removeEventListener("mouseup", onMouse);
    };
  }, [goBack, goForward]);

  const { name, trouble, accountMenu } = useAccount();
  const showRecent = focused && !searchQuery && recent.length > 0;

  return (
    <header className="topbar" data-tauri-drag-region>
      <div className="topbar-left" data-tauri-drag-region>
        <button className="nav-arrow" disabled={!canGoBack} onClick={goBack} data-tip="Go back" aria-label="Go back">
          <LeftIcon size={18} />
        </button>
        <button className="nav-arrow" disabled={!canGoForward} onClick={goForward} data-tip="Go forward" aria-label="Go forward">
          <RightIcon size={18} />
        </button>
      </div>

      <div className="topbar-center" data-tauri-drag-region>
        {!talyo && (
          <button className={`home-btn ${home ? "active" : ""}`} onClick={() => setRoute({ kind: "home" })} aria-label="Home" data-tip="Home">
            {home ? <HomeFilledIcon size={24} /> : <HomeIcon size={24} />}
          </button>
        )}
        <div className={`search-pill ${focused ? "focused" : ""}`} onClick={() => input.current?.focus()}>
          <SearchIcon size={talyo ? 16 : 24} className="search-icon" />
          <input
            ref={input}
            value={searchQuery}
            spellCheck={false}
            dir="auto"
            placeholder={talyo ? "Search songs, artists, albums…" : "What do you want to play?"}
            aria-label="Search"
            onFocus={() => {
              setFocused(true);
              setRecent(recentSearches());
            }}
            onBlur={() => setFocused(false)}
            onChange={(e) => {
              setSearchQuery(e.target.value);
              setRoute({ kind: "search" });
            }}
            onKeyDown={(e) => {
              if (e.key === "Escape") {
                setSearchQuery("");
                input.current?.blur();
              } else if (e.key === "Enter") {
                setRoute({ kind: "search" });
                input.current?.blur();
              }
            }}
          />
          {searchQuery ? (
            <button className="search-clear" onClick={() => setSearchQuery("")} aria-label="Clear search">
              <CloseIcon size={talyo ? 14 : 18} />
            </button>
          ) : (
            <span className="kbd">Ctrl K</span>
          )}
          {!talyo && (
            <>
              <span className="search-divider" />
              <button
                className={`browse-btn ${route.kind === "search" && !searchQuery ? "active" : ""}`}
                aria-label="Browse"
                data-tip="Browse"
                onClick={(e) => {
                  e.stopPropagation();
                  setSearchQuery("");
                  setRoute({ kind: "search" });
                }}
              >
                <BrowseIcon size={24} />
              </button>
            </>
          )}
          {showRecent && (
            <div className="recent" onPointerDown={(e) => e.preventDefault()}>
              <div className="recent-head">Recent searches</div>
              {recent.slice(0, 7).map((q) => (
                <div
                  key={q}
                  className="recent-row"
                  onClick={(e) => {
                    e.stopPropagation();
                    setSearchQuery(q);
                    setRoute({ kind: "search" });
                    input.current?.blur();
                  }}
                >
                  <ClockIcon size={18} />
                  <span dir="auto">{q}</span>
                  <button
                    className="icon-btn"
                    aria-label={`Remove ${q}`}
                    onClick={(e) => {
                      e.stopPropagation();
                      setRecent(forgetSearch(q));
                    }}
                  >
                    <CloseIcon size={14} />
                  </button>
                </div>
              ))}
            </div>
          )}
        </div>
      </div>

      <div className="topbar-right" data-tauri-drag-region>
        {!talyo && (
          <button className={`top-link ${route.kind === "mix" ? "active" : ""}`} onClick={() => setRoute({ kind: "mix" })}>
            <Sparkles size={16} /> Mix
          </button>
        )}
        {!session && (
          <button className="btn-white sm" onClick={() => setAccountModalOpen(true)}>
            Log in
          </button>
        )}
        {!talyo && (
          <button className="avatar-btn" onClick={accountMenu} aria-label="Account" data-tip={session ? `${name}\n${SYNC_TEXT[syncStatus]}` : name || "Account"}>
            <span className="avatar">{(name || "P").slice(0, 1).toUpperCase()}</span>
            {trouble && <span className="avatar-dot" />}
          </button>
        )}
        {isTauri() && <WindowButtons />}
      </div>
    </header>
  );
}
