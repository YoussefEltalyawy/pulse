import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from "react";
import { warmEngine, resolveTrackStream } from "./engine";
import { mergeDocs } from "./merge";
import { routeKey, type NavRoute } from "./nav";
import { player } from "./player";
import { notify } from "./toast";
import { loginAccount, logoutAccount, registerAccount } from "./sync";
import { Syncer, type SyncStatus } from "./syncer";
import {
  deleteDownloadedFile,
  downloadTrackFile,
  listDownloadedFiles,
  readDataFile,
  writeDataFile,
} from "./tauriBridge";
import {
  emptySyncDoc,
  type Coll,
  type DownloadEntry,
  type PlayEvent,
  type Playlist,
  type Preferences,
  type SyncDocument,
  type SyncSession,
  type Track,
} from "./types";

const DEFAULT_PREFS: Preferences = {
  userName: "",
  theme: "dark",
  accent: "#00c7d9",
  quality: "high",
  autoplay: true,
  ytVideos: true,
  sponsorBlock: false,
  liveLyrics: true,
};

export type { NavRoute } from "./nav";
export type RightPanelKind = "none" | "nowplaying" | "queue";

interface PulseContextValue {
  route: NavRoute;
  setRoute: (r: NavRoute) => void;
  goBack: () => void;
  goForward: () => void;
  canGoBack: boolean;
  canGoForward: boolean;
  searchQuery: string;
  setSearchQuery: (q: string) => void;
  // Library derived lists
  likes: Track[];
  likedIds: Set<string>;
  history: Track[];
  playlists: Playlist[];
  saved: Coll[];
  plays: PlayEvent[];
  downloads: DownloadEntry[];
  // Library actions
  isLiked: (id: string) => boolean;
  toggleLike: (t: Track) => void;
  isSaved: (c: Coll) => boolean;
  toggleSaved: (c: Coll) => void;
  createPlaylist: (name: string, track?: Track) => Playlist;
  renamePlaylist: (id: string, name: string) => void;
  deletePlaylist: (id: string) => void;
  addToPlaylist: (playlistId: string, t: Track) => boolean;
  removeFromPlaylist: (playlistId: string, trackId: string) => void;
  downloadTrack: (t: Track) => Promise<void>;
  downloadMany: (t: Track[]) => Promise<void>;
  removeDownload: (id: string) => Promise<void>;
  clearHistory: () => void;
  /** When each liked song was liked. */
  likedAt: Map<string, number>;
  downloading: Set<string>;
  addManyToPlaylist: (playlistId: string, tracks: Track[]) => void;
  // Preferences
  prefs: Preferences;
  updatePrefs: (patch: Partial<Preferences>) => void;
  // Sync & Account
  session: SyncSession | null;
  syncStatus: SyncStatus;
  syncError: string | null;
  accountModalOpen: boolean;
  setAccountModalOpen: (open: boolean) => void;
  login: (serverURL: string, email: string, password: string) => Promise<void>;
  register: (serverURL: string, email: string, password: string, displayName: string) => Promise<void>;
  logout: () => Promise<void>;
  syncNow: () => Promise<void>;
  // Right panel
  notify: (msg: string) => void;
  rightPanel: RightPanelKind;
  setRightPanel: (p: RightPanelKind) => void;
}

const PulseContext = createContext<PulseContextValue | null>(null);

export function usePulse(): PulseContextValue {
  const ctx = useContext(PulseContext);
  if (!ctx) throw new Error("usePulse must be used inside PulseProvider");
  return ctx;
}

export function PulseProvider({ children }: { children: React.ReactNode }) {
  const [nav, setNav] = useState<{ stack: NavRoute[]; index: number }>({ stack: [{ kind: "home" }], index: 0 });
  const route = nav.stack[nav.index];
  const setRoute = useCallback((r: NavRoute) => {
    setNav((prev) => {
      if (routeKey(prev.stack[prev.index]) === routeKey(r)) return prev;
      const stack = [...prev.stack.slice(0, prev.index + 1), r].slice(-60);
      return { stack, index: stack.length - 1 };
    });
  }, []);
  if (import.meta.env.DEV) (window as unknown as Record<string, unknown>).__go = setRoute;
  const goBack = useCallback(() => setNav((p) => ({ ...p, index: Math.max(0, p.index - 1) })), []);
  const goForward = useCallback(() => setNav((p) => ({ ...p, index: Math.min(p.stack.length - 1, p.index + 1) })), []);
  const [searchQuery, setSearchQuery] = useState("");
  const [doc, setDoc] = useState<SyncDocument>(emptySyncDoc);
  const [prefs, setPrefs] = useState<Preferences>(() => ({ ...DEFAULT_PREFS, theme: localStorage.getItem("pulse_theme") === "light" ? "light" : "dark" }));
  const [session, setSession] = useState<SyncSession | null>(null);
  const [syncStatus, setSyncStatus] = useState<SyncStatus>("idle");
  const [syncError, setSyncError] = useState<string | null>(null);
  const [accountModalOpen, setAccountModalOpen] = useState(false);
  const [downloads, setDownloads] = useState<DownloadEntry[]>([]);
  const [rightPanel, setRightPanel] = useState<RightPanelKind>(() => (localStorage.getItem("pulse_panel") as RightPanelKind) || "none");

  const [ready, setReady] = useState(false);
  const [downloading, setDownloading] = useState<Set<string>>(new Set());

  const docRef = useRef(doc);
  docRef.current = doc;
  const sessionRef = useRef(session);
  sessionRef.current = session;
  const prefsRef = useRef(prefs);
  prefsRef.current = prefs;
  const loadedRef = useRef(false);
  const downloadsRef = useRef(downloads);
  downloadsRef.current = downloads;

  // Apply theme + accent CSS variables
  useEffect(() => {
    document.documentElement.setAttribute("data-theme", prefs.theme);
    localStorage.setItem("pulse_theme", prefs.theme); // for index.html, before the settings file has been read
    document.documentElement.style.setProperty("--accent", prefs.accent);
  }, [prefs.theme, prefs.accent]);

  // Initial load from disk
  useEffect(() => {
    (async () => {
      const [rawDoc, rawPrefs, rawSession, files, rawNames] = await Promise.all([
        readDataFile("sync_doc.json"),
        readDataFile("prefs.json"),
        readDataFile("sync_session.json"),
        listDownloadedFiles().catch(() => [] as DownloadEntry[]),
        readDataFile("downloads.json").catch(() => null),
      ]);
      let names: Record<string, Track> = {};
      try {
        names = JSON.parse(rawNames ?? "{}");
      } catch {
        // the songs still play without their names
      }
      const dls = files.map((d) => ({ ...d, track: names[d.id] }));
      if (rawDoc) {
        try {
          const merged = mergeDocs({ ...emptySyncDoc(), ...JSON.parse(rawDoc) }, docRef.current);
          docRef.current = merged;
          setDoc(merged);
        } catch {
          // ignore corrupted file
        }
      }
      if (rawPrefs) {
        try {
          const p = { ...DEFAULT_PREFS, ...JSON.parse(rawPrefs) };
          prefsRef.current = p;
          setPrefs(p);
        } catch {
          // ignore
        }
      }
      if (rawSession) {
        try {
          const s = JSON.parse(rawSession);
          sessionRef.current = s;
          setSession(s);
        } catch {
          // ignore
        }
      }
      downloadsRef.current = dls;
      setDownloads(dls);
      loadedRef.current = true;
      setReady(true);
    })();
    void warmEngine().catch(() => {});
  }, []);

  const persistSession = useCallback((next: SyncSession | null) => {
    setSession(next);
    sessionRef.current = next;
    void writeDataFile("sync_session.json", next ? JSON.stringify(next) : "");
  }, []);

  const saveDoc = useCallback((next: SyncDocument) => {
    docRef.current = next;
    setDoc(next);
    if (loadedRef.current) void writeDataFile("sync_doc.json", JSON.stringify(next));
  }, []);

  const applyRemoteDoc = useCallback(
    (merged: SyncDocument) => {
      saveDoc(merged);
      // preferences shared with the iPhone app
      const p = merged.preferences ?? {};
      const patch: Partial<Preferences> = {};
      if (p.userName?.value !== undefined) patch.userName = p.userName.value;
      if (p.accent?.value?.startsWith("#")) patch.accent = p.accent.value;
      if (p.theme?.value === "1") patch.theme = "light";
      else if (p.theme?.value === "0") patch.theme = "dark";
      if (p.sponsorBlock?.value !== undefined) patch.sponsorBlock = p.sponsorBlock.value === "true";
      const next = { ...prefsRef.current, ...patch };
      if (JSON.stringify(next) === JSON.stringify(prefsRef.current)) return;
      prefsRef.current = next;
      setPrefs(next);
      void writeDataFile("prefs.json", JSON.stringify(next));
    },
    [saveDoc]
  );

  const syncerRef = useRef<Syncer | null>(null);
  syncerRef.current ??= new Syncer({
    doc: () => docRef.current,
    session: () => sessionRef.current,
    saveSession: (s) => persistSession(s),
    apply: (d) => applyRemoteDoc(d),
    status: (s, message) => {
      setSyncStatus(s);
      setSyncError(message ?? null);
    },
  });
  const syncer = syncerRef.current;
  const syncNow = useCallback(() => syncer.run(), [syncer]);

  const mutateDoc = useCallback(
    (updater: (prev: SyncDocument) => SyncDocument) => {
      const next = updater(docRef.current);
      if (next === docRef.current) return;
      saveDoc(next);
      syncer.changed();
    },
    [saveDoc, syncer]
  );

  // look for changes from the other devices while signed in
  useEffect(() => {
    if (!session || !ready) return;
    const check = () => void syncer.poll();
    check();
    const id = window.setInterval(() => document.visibilityState === "visible" && check(), 12_000);
    window.addEventListener("focus", check);
    window.addEventListener("online", check);
    return () => {
      window.clearInterval(id);
      window.removeEventListener("focus", check);
      window.removeEventListener("online", check);
    };
  }, [session?.user.id, ready, syncer]);

  // Derived library lists
  const likes = useMemo(
    () =>
      Object.values(doc.likes)
        .filter((e) => !e.deleted)
        .sort((a, b) => b.updatedAt - a.updatedAt)
        .map((e) => e.track),
    [doc.likes]
  );
  const likedAt = useMemo(() => new Map(Object.values(doc.likes).map((e) => [e.track.id, e.updatedAt])), [doc.likes]);
  const likedIds = useMemo(() => new Set(likes.map((t) => t.id)), [likes]);

  const saved = useMemo(
    () =>
      Object.values(doc.saved)
        .filter((e) => !e.deleted)
        .sort((a, b) => b.updatedAt - a.updatedAt)
        .map((e) => e.coll),
    [doc.saved]
  );

  const playlists = useMemo(
    () =>
      Object.values(doc.playlists)
        .filter((e) => !e.deleted)
        .sort((a, b) => b.updatedAt - a.updatedAt)
        .map((e) => ({ id: e.id, name: e.name, tracks: e.tracks })),
    [doc.playlists]
  );

  const history = useMemo(
    () => {
      const cleared = Number(doc.preferences.historyClearedAt?.value ?? 0);
      return doc.history.filter((h) => h.playedAt > cleared).sort((a, b) => b.playedAt - a.playedAt).map((h) => h.track);
    },
    [doc.history, doc.preferences.historyClearedAt]
  );

  const plays = doc.plays;

  // Library mutations
  const isLiked = useCallback((id: string) => likedIds.has(id), [likedIds]);

  const toggleLike = useCallback(
    (t: Track) => {
      const now = Date.now();
      const was = docRef.current.likes[t.id];
      const already = !!was && !was.deleted;
      mutateDoc((prev) => ({
        ...prev,
        likes: {
          ...prev.likes,
          [t.id]: already ? { track: t, updatedAt: now, deleted: true } : { track: t, updatedAt: now },
        },
      }));
      notify(already ? "Removed from Liked Songs" : "Added to Liked Songs");
    },
    [mutateDoc]
  );

  const isSaved = useCallback(
    (c: Coll) => saved.some((s) => s.kind === c.kind && s.id === c.id),
    [saved]
  );

  const toggleSaved = useCallback(
    (c: Coll) => {
      const now = Date.now();
      const k = `${c.kind}:${c.id}`;
      const already = isSaved(c);
      mutateDoc((prev) => ({
        ...prev,
        saved: {
          ...prev.saved,
          [k]: already ? { coll: c, updatedAt: now, deleted: true } : { coll: c, updatedAt: now },
        },
      }));
      notify(already ? "Removed from Library" : "Saved to Library");
    },
    [isSaved, mutateDoc]
  );

  const createPlaylist = useCallback(
    (name: string, track?: Track): Playlist => {
      const clean = name.trim() || "New playlist";
      const id = crypto.randomUUID().toUpperCase();
      const tracks = track ? [track] : [];
      mutateDoc((prev) => ({
        ...prev,
        playlists: {
          ...prev.playlists,
          [id]: { id, name: clean, tracks, updatedAt: Date.now() },
        },
      }));
      notify(`Created "${clean}"`);
      return { id, name: clean, tracks };
    },
    [mutateDoc]
  );

  const renamePlaylist = useCallback(
    (id: string, name: string) => {
      const clean = name.trim();
      if (!clean) return;
      mutateDoc((prev) => {
        const cur = prev.playlists[id];
        if (!cur) return prev;
        return {
          ...prev,
          playlists: { ...prev.playlists, [id]: { ...cur, name: clean, updatedAt: Date.now() } },
        };
      });
    },
    [mutateDoc]
  );

  const deletePlaylist = useCallback(
    (id: string) => {
      mutateDoc((prev) => {
        const cur = prev.playlists[id];
        if (!cur) return prev;
        return {
          ...prev,
          playlists: { ...prev.playlists, [id]: { ...cur, updatedAt: Date.now(), deleted: true } },
        };
      });
      notify("Playlist deleted");
    },
    [mutateDoc]
  );

  const addToPlaylist = useCallback(
    (playlistId: string, t: Track): boolean => {
      const cur = docRef.current.playlists[playlistId];
      if (!cur) return false;
      if (cur.tracks.some((x) => x.id === t.id)) {
        notify(`Already in "${cur.name}"`);
        return false;
      }
      mutateDoc((prev) => {
        const p = prev.playlists[playlistId];
        if (!p) return prev;
        return {
          ...prev,
          playlists: {
            ...prev.playlists,
            [playlistId]: { ...p, tracks: [...p.tracks, t], updatedAt: Date.now() },
          },
        };
      });
      notify(`Added to "${cur.name}"`);
      return true;
    },
    [mutateDoc]
  );

  const addManyToPlaylist = useCallback(
    (playlistId: string, tracks: Track[]) => {
      mutateDoc((prev) => {
        const p = prev.playlists[playlistId];
        if (!p) return prev;
        const have = new Set(p.tracks.map((t) => t.id));
        const add = tracks.filter((t) => !have.has(t.id) && have.add(t.id));
        if (!add.length) return prev;
        return { ...prev, playlists: { ...prev.playlists, [playlistId]: { ...p, tracks: [...p.tracks, ...add], updatedAt: Date.now() } } };
      });
    },
    [mutateDoc]
  );

  const removeFromPlaylist = useCallback(
    (playlistId: string, trackId: string) => {
      mutateDoc((prev) => {
        const p = prev.playlists[playlistId];
        if (!p) return prev;
        return {
          ...prev,
          playlists: {
            ...prev.playlists,
            [playlistId]: { ...p, tracks: p.tracks.filter((x) => x.id !== trackId), updatedAt: Date.now() },
          },
        };
      });
    },
    [mutateDoc]
  );

  const clearHistory = useCallback(() => {
    // the server keeps every play it has seen, so the moment of clearing is shared instead
    const now = Date.now();
    mutateDoc((prev) => ({
      ...prev,
      history: [],
      preferences: { ...prev.preferences, historyClearedAt: { value: String(now), updatedAt: now } },
    }));
    notify("Recently played cleared");
  }, [mutateDoc]);

  const recordPlay = useCallback(
    (t: Track, secs: number) => {
      if (secs < 10) return;
      mutateDoc((prev) => ({
        ...prev,
        plays: [...prev.plays, { id: t.id, title: t.title, artist: t.artist, at: Date.now(), secs }].slice(-5000),
      }));
    },
    [mutateDoc]
  );

  const updatePrefs = useCallback(
    (patch: Partial<Preferences>) => {
      const next = { ...prefsRef.current, ...patch };
      prefsRef.current = next;
      setPrefs(next);
      void writeDataFile("prefs.json", JSON.stringify(next));
      const now = Date.now();
      const syncPatch: Record<string, { value: string; updatedAt: number }> = {};
      if (patch.userName !== undefined) syncPatch.userName = { value: patch.userName, updatedAt: now };
      if (patch.accent !== undefined) syncPatch.accent = { value: patch.accent, updatedAt: now };
      if (patch.theme !== undefined) syncPatch.theme = { value: patch.theme === "light" ? "1" : "0", updatedAt: now };
      if (patch.sponsorBlock !== undefined) syncPatch.sponsorBlock = { value: String(patch.sponsorBlock), updatedAt: now };
      if (Object.keys(syncPatch).length > 0) {
        mutateDoc((prev) => ({ ...prev, preferences: { ...prev.preferences, ...syncPatch } }));
      }
    },
    [mutateDoc]
  );

  // The player lives outside React; this is what it needs from the library
  useEffect(() => {
    if (!ready) return;
    player.attach({
      quality: () => prefsRef.current.quality,
      autoplay: () => prefsRef.current.autoplay,
      skipSegments: () => prefsRef.current.sponsorBlock,
      download: (id) => downloadsRef.current.find((d) => d.id === id),
      started: (t) =>
        mutateDoc((prev) => ({
          ...prev,
          history: [{ track: t, playedAt: Date.now() }, ...prev.history.filter((h) => h.track.id !== t.id)].slice(0, 200),
        })),
      listened: (t, secs) => recordPlay(t, secs),
      notify,
    });
  }, [ready, mutateDoc, notify, recordPlay]);

  // Downloads
  const downloadTrack = useCallback(
    async (t: Track) => {
      if (downloadsRef.current.some((d) => d.id === t.id)) return;
      setDownloading((p) => new Set(p).add(t.id));
      try {
        const save = async (fresh: number) => downloadTrackFile(t.id, await resolveTrackStream(t.id, prefsRef.current.quality, fresh));
        const file = await save(0).catch(() => save(1));
        const entry = { ...file, track: t };
        downloadsRef.current = [entry, ...downloadsRef.current.filter((d) => d.id !== entry.id)];
        setDownloads(downloadsRef.current);
        // file names only carry the song's id, so its title and cover are kept here
        const names = Object.fromEntries(downloadsRef.current.filter((d) => d.track).map((d) => [d.id, d.track]));
        void writeDataFile("downloads.json", JSON.stringify(names));
      } catch (err) {
        notify(err instanceof Error && err.message.startsWith("Offline") ? err.message : `Couldn't download "${t.title}"`);
      } finally {
        setDownloading((p) => {
          const n = new Set(p);
          n.delete(t.id);
          return n;
        });
      }
    },
    []
  );

  /** Three at a time: more only makes YouTube slow them all down. */
  const downloadMany = useCallback(
    async (tracks: Track[]) => {
      const todo = tracks.filter((t) => !downloadsRef.current.some((d) => d.id === t.id));
      if (!todo.length) return notify("Already downloaded");
      notify(`Downloading ${todo.length} ${todo.length === 1 ? "song" : "songs"}`);
      const worker = async () => {
        for (let t = todo.shift(); t; t = todo.shift()) await downloadTrack(t);
      };
      await Promise.all([worker(), worker(), worker()]);
    },
    [downloadTrack]
  );

  const removeDownload = useCallback(
    async (id: string) => {
      await deleteDownloadedFile(id);
      downloadsRef.current = downloadsRef.current.filter((d) => d.id !== id);
      setDownloads(downloadsRef.current);
      notify("Removed offline download");
    },
    []
  );

  // Auth actions
  const login = useCallback(
    async (serverURL: string, email: string, password: string) => {
      const s = await loginAccount(serverURL, email, password);
      persistSession(s);
      await syncNow();
      notify("Signed in");
    },
    [persistSession, syncNow]
  );

  const register = useCallback(
    async (serverURL: string, email: string, password: string, displayName: string) => {
      const s = await registerAccount(serverURL, email, password, displayName);
      persistSession(s);
      if (displayName.trim() && !prefsRef.current.userName) {
        updatePrefs({ userName: displayName.trim() });
      }
      await syncNow();
      notify("Account created");
    },
    [persistSession, syncNow, updatePrefs]
  );

  const logout = useCallback(async () => {
    if (sessionRef.current) await logoutAccount(sessionRef.current);
    persistSession(null);
    setSyncStatus("idle");
    setSyncError(null);
    notify("Signed out");
  }, [persistSession]);

  return (
    <PulseContext.Provider
      value={{
        route,
        setRoute,
        goBack,
        goForward,
        canGoBack: nav.index > 0,
        canGoForward: nav.index < nav.stack.length - 1,
        searchQuery,
        setSearchQuery,
        likes,
        likedIds,
        history,
        playlists,
        saved,
        plays,
        downloads,
        isLiked,
        toggleLike,
        isSaved,
        toggleSaved,
        createPlaylist,
        renamePlaylist,
        deletePlaylist,
        addToPlaylist,
        removeFromPlaylist,
        downloadTrack,
        removeDownload,
        clearHistory,
        likedAt,
        downloading,
        downloadMany,
        addManyToPlaylist,
        prefs,
        updatePrefs,
        session,
        syncStatus,
        syncError,
        accountModalOpen,
        setAccountModalOpen,
        login,
        register,
        logout,
        syncNow,
        notify,
        rightPanel,
        setRightPanel: (p: RightPanelKind) => {
          localStorage.setItem("pulse_panel", p);
          setRightPanel(p);
        },
      }}
    >
      {children}
    </PulseContext.Provider>
  );
}
