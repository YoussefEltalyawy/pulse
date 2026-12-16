import React, { useEffect, useState } from "react";
import { CheckCircle2, Cloud, Laptop, RefreshCw, Smartphone, X, XCircle } from "lucide-react";
import { usePulse } from "../lib/store";
import { testSyncHealth } from "../lib/sync";

export function AccountModal() {
  const { accountModalOpen, setAccountModalOpen, session, syncStatus, syncError, login, register, logout, syncNow, likes, playlists, saved, plays } = usePulse();

  const [mode, setMode] = useState<"login" | "register">("login");
  const [serverURL, setServerURL] = useState(session?.serverURL ?? "");
  const [displayName, setDisplayName] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [health, setHealth] = useState<boolean | null>(null);

  useEffect(() => {
    if (!accountModalOpen) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setAccountModalOpen(false);
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [accountModalOpen, setAccountModalOpen]);

  if (!accountModalOpen) return null;

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      if (mode === "login") await login(serverURL, email, password);
      else await register(serverURL, email, password, displayName);
      setPassword("");
    } catch (err) {
      setError(err instanceof Error ? err.message : "Authentication failed");
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="modal-backdrop" onPointerDown={() => setAccountModalOpen(false)}>
      <div className="modal" onPointerDown={(e) => e.stopPropagation()} role="dialog" aria-modal="true" aria-label="Pulse account">
        <button className="icon-btn modal-close" onClick={() => setAccountModalOpen(false)} aria-label="Close">
          <X size={20} />
        </button>
        <div className="modal-brand">
          <img src="/icon.png" alt="" />
        </div>

        {session ? (
          <>
            <h2 className="modal-title">You're synced</h2>
            <div className="sync-devices">
              <span>
                <Smartphone size={22} />
              </span>
              <span className={`sync-line ${syncStatus}`} />
              <span className="sync-cloud">
                <Cloud size={22} />
              </span>
              <span className={`sync-line ${syncStatus}`} />
              <span>
                <Laptop size={22} />
              </span>
            </div>
            <div className="modal-user">
              <div className="account-avatar">{(session.user.displayName || session.user.email).slice(0, 1).toUpperCase()}</div>
              <div style={{ minWidth: 0 }}>
                <div className="set-title">{session.user.displayName || "Pulse listener"}</div>
                <div className="set-desc">{session.user.email}</div>
              </div>
            </div>
            <div className="modal-stats">
              {[
                ["Liked", likes.length],
                ["Playlists", playlists.length],
                ["Saved", saved.length],
                ["Plays", plays.length],
              ].map(([label, val]) => (
                <div key={String(label)}>
                  <strong>{val}</strong>
                  <span>{label}</span>
                </div>
              ))}
            </div>
            <p className="modal-note">
              {syncStatus === "syncing" ? "Syncing…" : session.lastSyncedAt ? `Last synced ${new Date(session.lastSyncedAt).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}` : "Not synced yet"} · revision {session.revision}
            </p>
            {syncError && <p className="form-error">{syncError}</p>}
            <button className="btn-accent block" disabled={syncStatus === "syncing"} onClick={() => void syncNow()}>
              <RefreshCw size={16} className={syncStatus === "syncing" ? "spin" : ""} /> Sync now
            </button>
            <button className="btn-ghost block" onClick={() => void logout()}>
              Log out
            </button>
          </>
        ) : (
          <form onSubmit={submit} className="modal-form">
            <h2 className="modal-title">{mode === "login" ? "Log in to Pulse" : "Sign up to start syncing"}</h2>
            <p className="modal-sub">Your likes, playlists and stats — on your iPhone and PC.</p>

            <label className="field">
              <span>Sync server</span>
              <div className="field-row">
                <input
                  placeholder="https://pulse-sync.yourname.workers.dev"
                  value={serverURL}
                  onChange={(e) => {
                    setServerURL(e.target.value);
                    setHealth(null);
                  }}
                />
                <button type="button" className="btn-ghost sm" onClick={async () => setHealth(await testSyncHealth(serverURL))} disabled={!serverURL.trim()}>
                  Test
                </button>
              </div>
              {health !== null && (
                <span className={`field-hint ${health ? "ok" : "bad"}`}>
                  {health ? <CheckCircle2 size={14} /> : <XCircle size={14} />}
                  {health ? "Server reachable" : "Couldn't reach this server"}
                </span>
              )}
            </label>

            {mode === "register" && (
              <label className="field">
                <span>Name</span>
                <input placeholder="What should we call you?" value={displayName} onChange={(e) => setDisplayName(e.target.value)} />
              </label>
            )}
            <label className="field">
              <span>Email</span>
              <input type="email" placeholder="name@domain.com" value={email} onChange={(e) => setEmail(e.target.value)} required />
            </label>
            <label className="field">
              <span>Password</span>
              <input type="password" placeholder={mode === "register" ? "At least 8 characters" : "Password"} value={password} onChange={(e) => setPassword(e.target.value)} required minLength={8} />
            </label>

            {error && <p className="form-error">{error}</p>}

            <button className="btn-accent block" disabled={busy || !serverURL.trim()}>
              {busy ? "Please wait…" : mode === "login" ? "Log in" : "Sign up"}
            </button>
            <div className="modal-divider" />
            <p className="modal-switch">
              {mode === "login" ? "Don't have an account?" : "Already have an account?"}{" "}
              <button type="button" onClick={() => setMode(mode === "login" ? "register" : "login")}>
                {mode === "login" ? "Sign up for Pulse" : "Log in here"}
              </button>
            </p>
          </form>
        )}
      </div>
    </div>
  );
}
