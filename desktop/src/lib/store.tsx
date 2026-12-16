import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from "react";
import { fetchLyrics, fetchRadioQueue, resolveTrackStream, type Lyrics } from "./engine";
import {
  checkSyncVersion,
  loginAccount,
  logoutAccount,
  pullSyncState,
  pushSyncState,
  registerAccount,
} from "./sync";
import {
  assetFileUrl,
  deleteDownloadedFile,
  downloadTrackFile,
  listDownloadedFiles,
  readDataFile,
  writeDataFile,
  playableStreamUrl,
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
};

export type NavRoute =
  | { kind: "home" }
  | { kind: "search" }
  | { kind: "mix" }
  | { kind: "stats" }
  | { kind: "settings" }
  | { kind: "liked" }
  | { kind: "history" }
  | { kind: "saved" }
  | { kind: "downloads" }
  | { kind: "playlist"; id: string }
  | { kind: "collection"; coll: Coll }
  | { kind: "mood"; title: string; params: string };

export type RightPanelKind = "none" | "nowplaying" | "queue" | "lyrics";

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
  removeDownload: (id: string) => Promise<void>;
  clearHistory: () => void;
  // Player state & actions (Spotify-style user queue ahead of autoplay)
  currentTrack: Track | null;
  userQueue: Track[];
  autoplayQueue: Track[];
  isPlaying: boolean;
  isLoadingTrack: boolean;
  elapsed: number;
  duration: number;
  volume: number;
  muted: boolean;
  shuffle: boolean;
  repeatMode: 0 | 1 | 2;
  lyrics: Lyrics | null;
  lyricsLoading: boolean;
  playTrack: (t: Track, contextTracks?: Track[]) => void;
  addToQueue: (t: Track) => void;
  playNext: (t: Track) => void;
  removeFromUserQueue: (index: number) => void;
  clearUserQueue: () => void;
  togglePlayPause: () => void;
  nextTrack: () => void;
  prevTrack: () => void;
  seek: (secs: number) => void;
  setVolume: (v: number) => void;
  toggleMute: () => void;
  toggleShuffle: () => void;
  cycleRepeat: () => void;
  // Preferences
  prefs: Preferences;
  updatePrefs: (patch: Partial<Preferences>) => void;
  // Sync & Account
  session: SyncSession | null;
  syncStatus: "idle" | "syncing" | "synced" | "error";
  syncError: string | null;
  accountModalOpen: boolean;
  setAccountModalOpen: (open: boolean) => void;
  login: (serverURL: string, email: string, password: string) => Promise<void>;
  register: (serverURL: string, email: string, password: string, displayName: string) => Promise<void>;
  logout: () => Promise<void>;
  syncNow: () => Promise<void>;
  // Toast & Right panel
  toast: string | null;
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
      const cur = prev.stack[prev.index];
      if (JSON.stringify(cur) === JSON.stringify(r)) return prev;
      const stack = [...prev.stack.slice(0, prev.index + 1), r].slice(-60);
      return { stack, index: stack.length - 1 };
    });
    document.querySelector(".main-scroll")?.scrollTo({ top: 0 });
  }, []);
  const goBack = useCallback(() => setNav((p) => ({ ...p, index: Math.max(0, p.index - 1) })), []);
  const goForward = useCallback(() => setNav((p) => ({ ...p, index: Math.min(p.stack.length - 1, p.index + 1) })), []);
  const [searchQuery, setSearchQuery] = useState("");
  const [doc, setDoc] = useState<SyncDocument>(emptySyncDoc);
  const [prefs, setPrefs] = useState<Preferences>(DEFAULT_PREFS);
  const [session, setSession] = useState<SyncSession | null>(null);
  const [syncStatus, setSyncStatus] = useState<"idle" | "syncing" | "synced" | "error">("idle");
  const [syncError, setSyncError] = useState<string | null>(null);
  const [accountModalOpen, setAccountModalOpen] = useState(false);
  const [downloads, setDownloads] = useState<DownloadEntry[]>([]);
  const [toast, setToast] = useState<string | null>(null);
  const [rightPanel, setRightPanel] = useState<RightPanelKind>("none");

  // Player state
  const audioRef = useRef<HTMLAudioElement | null>(null);
  const [currentTrack, setCurrentTrack] = useState<Track | null>(null);
  const [userQueue, setUserQueue] = useState<Track[]>([]);
  const [autoplayQueue, setAutoplayQueue] = useState<Track[]>([]);
  const [playedStack, setPlayedStack] = useState<Track[]>([]);
  const [isPlaying, setIsPlaying] = useState(false);
  const [isLoadingTrack, setIsLoadingTrack] = useState(false);
  const [elapsed, setElapsed] = useState(0);
  const [duration, setDuration] = useState(0);
  const [volume, setVolumeState] = useState(0.85);
  const [muted, setMuted] = useState(false);
  const [shuffle, setShuffle] = useState(false);
  const [repeatMode, setRepeatMode] = useState<0 | 1 | 2>(0);
  const [lyrics, setLyrics] = useState<Lyrics | null>(null);
  const [lyricsLoading, setLyricsLoading] = useState(false);

  const docRef = useRef(doc);
  docRef.current = doc;
  const sessionRef = useRef(session);
  sessionRef.current = session;
  const prefsRef = useRef(prefs);
  prefsRef.current = prefs;
  const pushTimerRef = useRef<number | null>(null);
  const rightPanelTouchedRef = useRef(false);
  const toastTimerRef = useRef<number | null>(null);
  const listenedSecondsRef = useRef(0);
  const lastTimeRef = useRef(0);

  const notify = useCallback((msg: string) => {
    setToast(msg);
    if (toastTimerRef.current) window.clearTimeout(toastTimerRef.current);
    toastTimerRef.current = window.setTimeout(() => setToast(null), 2600);
  }, []);

  // Apply theme + accent CSS variables
  useEffect(() => {
    document.documentElement.setAttribute("data-theme", prefs.theme);
    document.documentElement.style.setProperty("--accent", prefs.accent);
  }, [prefs.theme, prefs.accent]);

  // Initial load from disk
  useEffect(() => {
    (async () => {
      const [rawDoc, rawPrefs, rawSession, dls] = await Promise.all([
        readDataFile("sync_doc.json"),
        readDataFile("prefs.json"),
        readDataFile("sync_session.json"),
        listDownloadedFiles(),
      ]);
      if (rawDoc) {
        try {
          setDoc({ ...emptySyncDoc(), ...JSON.parse(rawDoc) });
        } catch {
          // ignore corrupted file
        }
      }
      if (rawPrefs) {
        try {
          setPrefs({ ...DEFAULT_PREFS, ...JSON.parse(rawPrefs) });
        } catch {
          // ignore
        }
      }
      if (rawSession) {
        try {
          setSession(JSON.parse(rawSession));
        } catch {
          // ignore
        }
      }
      setDownloads(dls);
    })();
  }, []);

  const persistSession = useCallback((next: SyncSession | null) => {
    setSession(next);
    sessionRef.current = next;
    void writeDataFile("sync_session.json", next ? JSON.stringify(next) : "");
  }, []);

  const applyRemoteDoc = useCallback((remote: SyncDocument) => {
    setDoc(remote);
    docRef.current = remote;
    void writeDataFile("sync_doc.json", JSON.stringify(remote));

    // Apply synced preferences (userName, theme, accent, sponsorBlock)
    const p = remote.preferences ?? {};
    const patch: Partial<Preferences> = {};
    if (p.userName?.value !== undefined) patch.userName = p.userName.value;
    if (p.accent?.value?.startsWith("#")) patch.accent = p.accent.value;
    if (p.theme?.value === "1") patch.theme = "light";
    else if (p.theme?.value === "0") patch.theme = "dark";
    if (p.sponsorBlock?.value !== undefined) patch.sponsorBlock = p.sponsorBlock.value === "true";

    if (Object.keys(patch).length > 0) {
      setPrefs((prev) => {
        const merged = { ...prev, ...patch };
        void writeDataFile("prefs.json", JSON.stringify(merged));
        return merged;
      });
    }
  }, []);

  const syncNow = useCallback(async () => {
    const s = sessionRef.current;
    if (!s) return;
    setSyncStatus("syncing");
    setSyncError(null);
    try {
      const resp = await pushSyncState(s, docRef.current, persistSession);
      applyRemoteDoc(resp.state);
      persistSession({
        ...(sessionRef.current ?? s),
        revision: resp.revision,
        lastSyncedAt: Date.now(),
      });
      setSyncStatus("synced");
    } catch (err) {
      setSyncStatus("error");
      setSyncError(err instanceof Error ? err.message : "Sync failed");
    }
  }, [applyRemoteDoc, persistSession]);

  const schedulePush = useCallback(() => {
    if (!sessionRef.current) return;
    if (pushTimerRef.current) window.clearTimeout(pushTimerRef.current);
    pushTimerRef.current = window.setTimeout(() => {
      void syncNow();
    }, 1000);
  }, [syncNow]);

  const mutateDoc = useCallback(
    (updater: (prev: SyncDocument) => SyncDocument) => {
      setDoc((prev) => {
        const next = updater(prev);
        docRef.current = next;
        void writeDataFile("sync_doc.json", JSON.stringify(next));
        return next;
      });
      schedulePush();
    },
    [schedulePush]
  );

  // 15s lightweight version poll while active & signed in
  useEffect(() => {
    if (!session) return;
    let active = true;
    const check = async () => {
      const s = sessionRef.current;
      if (!s || !active) return;
      try {
        const ver = await checkSyncVersion(s, persistSession);
        if (ver.revision > s.revision) {
          setSyncStatus("syncing");
          const pulled = await pullSyncState(sessionRef.current ?? s, persistSession);
          applyRemoteDoc(pulled.state);
          persistSession({
            ...(sessionRef.current ?? s),
            revision: pulled.revision,
            lastSyncedAt: Date.now(),
          });
          setSyncStatus("synced");
        }
      } catch {
        // silent background poll
      }
    };
    void check();
    const id = window.setInterval(() => {
      if (document.visibilityState === "visible") void check();
    }, 15_000);
    const onFocus = () => void check();
    window.addEventListener("focus", onFocus);
    return () => {
      active = false;
      window.clearInterval(id);
      window.removeEventListener("focus", onFocus);
    };
  }, [session?.user.id, applyRemoteDoc, persistSession]);

  // Derived library lists
  const likes = useMemo(
    () =>
      Object.values(doc.likes)
        .filter((e) => !e.deleted)
        .sort((a, b) => b.updatedAt - a.updatedAt)
        .map((e) => e.track),
    [doc.likes]
  );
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
    () => [...doc.history].sort((a, b) => b.playedAt - a.playedAt).map((h) => h.track),
    [doc.history]
  );

  const plays = doc.plays;

  // Library mutations
  const isLiked = useCallback((id: string) => likedIds.has(id), [likedIds]);

  const toggleLike = useCallback(
    (t: Track) => {
      const now = Date.now();
      const already = likedIds.has(t.id);
      mutateDoc((prev) => ({
        ...prev,
        likes: {
          ...prev.likes,
          [t.id]: already ? { track: t, updatedAt: now, deleted: true } : { track: t, updatedAt: now },
        },
      }));
      notify(already ? "Removed from Liked Songs" : "Added to Liked Songs");
    },
    [likedIds, mutateDoc, notify]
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
    [isSaved, mutateDoc, notify]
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
    [mutateDoc, notify]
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
    [mutateDoc, notify]
  );

  const addToPlaylist = useCallback(
    (playlistId: string, t: Track): boolean => {
      const cur = docRef.current.playlists[playlistId];
      if (!cur || cur.tracks.some((x) => x.id === t.id)) return false;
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
    [mutateDoc, notify]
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
    mutateDoc((prev) => ({ ...prev, history: [] }));
    notify("Listening history cleared");
  }, [mutateDoc, notify]);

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
      setPrefs((prev) => {
        const next = { ...prev, ...patch };
        void writeDataFile("prefs.json", JSON.stringify(next));
        return next;
      });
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

  // Audio playback engine + Windows SMTC MediaSession
  const startAudioForTrack = useCallback(
    async (t: Track) => {
      if (currentTrack && listenedSecondsRef.current >= 10) {
        recordPlay(currentTrack, listenedSecondsRef.current);
      }
      listenedSecondsRef.current = 0;
      lastTimeRef.current = 0;
      setCurrentTrack(t);
      setRightPanel((p) => (p === "none" && !rightPanelTouchedRef.current ? "nowplaying" : p));
      setIsLoadingTrack(true);
      setElapsed(0);
      setDuration(t.seconds || 0);
      setLyrics(null);
      setLyricsLoading(true);

      // Add to listening history
      mutateDoc((prev) => ({
        ...prev,
        history: [{ track: t, playedAt: Date.now() }, ...prev.history.filter((h) => h.track.id !== t.id)].slice(0, 200),
      }));

      // Fetch lyrics in parallel
      void fetchLyrics(t.id, t.title, t.artist, t.seconds).then((l) => {
        setLyrics(l);
        setLyricsLoading(false);
      });

      // Update Windows SMTC / MediaSession
      if ("mediaSession" in navigator) {
        navigator.mediaSession.metadata = new MediaMetadata({
          title: t.title,
          artist: t.artist,
          album: t.album ?? "Pulse",
          artwork: t.thumbnail ? [{ src: t.thumbnail, sizes: "400x400", type: "image/jpeg" }] : [],
        });
      }

      try {
        // Check offline download first
        const dl = downloads.find((d) => d.id === t.id);
        const srcUrl = dl ? await assetFileUrl(dl.path) : await playableStreamUrl(await resolveTrackStream(t.id, prefsRef.current.quality));
        const audio = audioRef.current;
        if (!audio) return;
        audio.src = srcUrl;
        audio.volume = muted ? 0 : volume;
        await audio.play();
        setIsPlaying(true);
      } catch (err) {
        setIsPlaying(false);
        notify(err instanceof Error ? err.message : "Could not start playback");
      } finally {
        setIsLoadingTrack(false);
      }
    },
    [currentTrack, downloads, mutateDoc, muted, notify, recordPlay, volume]
  );

  const playTrack = useCallback(
    (t: Track, contextTracks?: Track[]) => {
      if (currentTrack) setPlayedStack((prev) => [currentTrack, ...prev].slice(0, 50));
      if (contextTracks && contextTracks.length > 0) {
        const idx = contextTracks.findIndex((x) => x.id === t.id);
        const rest = idx >= 0 ? contextTracks.slice(idx + 1) : contextTracks.filter((x) => x.id !== t.id);
        setAutoplayQueue(rest);
      } else if (prefsRef.current.autoplay) {
        void fetchRadioQueue(t.id).then((radio) => {
          setAutoplayQueue(radio.filter((r) => r.id !== t.id));
        });
      }
      void startAudioForTrack(t);
    },
    [currentTrack, startAudioForTrack]
  );

  const addToQueue = useCallback(
    (t: Track) => {
      setUserQueue((prev) => [...prev, t]);
      notify(`Added "${t.title}" to queue`);
    },
    [notify]
  );

  const playNext = useCallback(
    (t: Track) => {
      setUserQueue((prev) => [t, ...prev]);
      notify(`Playing "${t.title}" next`);
    },
    [notify]
  );

  const removeFromUserQueue = useCallback((index: number) => {
    setUserQueue((prev) => prev.filter((_, i) => i !== index));
  }, []);
  const clearUserQueue = useCallback(() => setUserQueue([]), []);

  const nextTrack = useCallback(() => {
    if (repeatMode === 2 && currentTrack && audioRef.current) {
      audioRef.current.currentTime = 0;
      void audioRef.current.play();
      return;
    }
    if (userQueue.length > 0) {
      const [next, ...rest] = userQueue;
      setUserQueue(rest);
      if (currentTrack) setPlayedStack((p) => [currentTrack, ...p].slice(0, 50));
      void startAudioForTrack(next);
      return;
    }
    if (autoplayQueue.length > 0) {
      const pickIdx = shuffle ? Math.floor(Math.random() * autoplayQueue.length) : 0;
      const next = autoplayQueue[pickIdx];
      setAutoplayQueue((prev) => prev.filter((_, i) => i !== pickIdx));
      if (currentTrack) setPlayedStack((p) => [currentTrack, ...p].slice(0, 50));
      void startAudioForTrack(next);
      return;
    }
    setIsPlaying(false);
  }, [autoplayQueue, currentTrack, repeatMode, shuffle, startAudioForTrack, userQueue]);

  const prevTrack = useCallback(() => {
    if (audioRef.current && audioRef.current.currentTime > 3) {
      audioRef.current.currentTime = 0;
      return;
    }
    if (playedStack.length > 0) {
      const [prev, ...rest] = playedStack;
      setPlayedStack(rest);
      if (currentTrack) setUserQueue((q) => [currentTrack, ...q]);
      void startAudioForTrack(prev);
    }
  }, [currentTrack, playedStack, startAudioForTrack]);

  const togglePlayPause = useCallback(() => {
    const audio = audioRef.current;
    if (!audio || !currentTrack) return;
    if (audio.paused) {
      void audio.play();
      setIsPlaying(true);
    } else {
      audio.pause();
      setIsPlaying(false);
    }
  }, [currentTrack]);

  const seek = useCallback((secs: number) => {
    const audio = audioRef.current;
    if (!audio) return;
    audio.currentTime = secs;
    setElapsed(secs);
  }, []);

  const setVolume = useCallback((v: number) => {
    const clamped = Math.max(0, Math.min(1, v));
    setVolumeState(clamped);
    setMuted(clamped === 0);
    if (audioRef.current) audioRef.current.volume = clamped;
  }, []);

  const toggleMute = useCallback(() => {
    setMuted((prev) => {
      const next = !prev;
      if (audioRef.current) audioRef.current.volume = next ? 0 : volume;
      return next;
    });
  }, [volume]);

  const toggleShuffle = useCallback(() => setShuffle((s) => !s), []);
  const cycleRepeat = useCallback(() => setRepeatMode((r) => ((r + 1) % 3) as 0 | 1 | 2), []);

  // Wire Windows MediaSession action handlers (hardware media keys)
  useEffect(() => {
    if (!("mediaSession" in navigator)) return;
    navigator.mediaSession.setActionHandler("play", () => togglePlayPause());
    navigator.mediaSession.setActionHandler("pause", () => togglePlayPause());
    navigator.mediaSession.setActionHandler("nexttrack", () => nextTrack());
    navigator.mediaSession.setActionHandler("previoustrack", () => prevTrack());
  }, [nextTrack, prevTrack, togglePlayPause]);

  // Downloads
  const downloadTrack = useCallback(
    async (t: Track) => {
      notify(`Downloading "${t.title}"…`);
      try {
        const url = await resolveTrackStream(t.id, prefsRef.current.quality);
        const entry = await downloadTrackFile(t.id, url);
        setDownloads((prev) => [entry, ...prev.filter((d) => d.id !== entry.id)]);
        notify(`Saved "${t.title}" for offline`);
      } catch (err) {
        notify(err instanceof Error ? err.message : "Download failed");
      }
    },
    [notify]
  );

  const removeDownload = useCallback(
    async (id: string) => {
      await deleteDownloadedFile(id);
      setDownloads((prev) => prev.filter((d) => d.id !== id));
      notify("Removed offline download");
    },
    [notify]
  );

  // Auth actions
  const login = useCallback(
    async (serverURL: string, email: string, password: string) => {
      const s = await loginAccount(serverURL, email, password);
      persistSession(s);
      await syncNow();
      notify("Signed in & synced");
    },
    [notify, persistSession, syncNow]
  );

  const register = useCallback(
    async (serverURL: string, email: string, password: string, displayName: string) => {
      const s = await registerAccount(serverURL, email, password, displayName);
      persistSession(s);
      if (displayName.trim() && !prefsRef.current.userName) {
        updatePrefs({ userName: displayName.trim() });
      }
      await syncNow();
      notify("Account created & synced");
    },
    [notify, persistSession, syncNow, updatePrefs]
  );

  const logout = useCallback(async () => {
    if (sessionRef.current) await logoutAccount(sessionRef.current);
    persistSession(null);
    setSyncStatus("idle");
    setSyncError(null);
    notify("Signed out");
  }, [notify, persistSession]);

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
        currentTrack,
        userQueue,
        autoplayQueue,
        isPlaying,
        isLoadingTrack,
        elapsed,
        duration,
        volume,
        muted,
        shuffle,
        repeatMode,
        lyrics,
        lyricsLoading,
        playTrack,
        addToQueue,
        playNext,
        removeFromUserQueue,
        clearUserQueue,
        togglePlayPause,
        nextTrack,
        prevTrack,
        seek,
        setVolume,
        toggleMute,
        toggleShuffle,
        cycleRepeat,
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
        toast,
        notify,
        rightPanel,
        setRightPanel: (p: RightPanelKind) => {
          rightPanelTouchedRef.current = true;
          setRightPanel(p);
        },
      }}
    >
      {children}
      <audio
        ref={audioRef}
        onTimeUpdate={(e) => {
          const cur = e.currentTarget.currentTime;
          const delta = cur - lastTimeRef.current;
          if (delta > 0 && delta < 2) listenedSecondsRef.current += delta;
          lastTimeRef.current = cur;
          setElapsed(cur);
        }}
        onLoadedMetadata={(e) => {
          if (Number.isFinite(e.currentTarget.duration)) setDuration(e.currentTarget.duration);
        }}
        onEnded={() => nextTrack()}
        onPlay={() => setIsPlaying(true)}
        onPause={() => setIsPlaying(false)}
      />
    </PulseContext.Provider>
  );
}
