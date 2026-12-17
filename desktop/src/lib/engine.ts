import { isTauri, nativeHttpRequest } from "./tauriBridge";
import type { Coll, Track } from "./types";

interface RawTrack {
  videoId: string;
  title?: string;
  artists?: string[];
  artistIds?: string[];
  album?: string | null;
  albumId?: string | null;
  video?: boolean;
  duration?: string | null;
  thumbnail?: string | null;
}

interface RawColl {
  kind?: string;
  id: string;
  title: string;
  subtitle?: string | null;
  thumbnail?: string | null;
}

interface EngineModule {
  handle: (path: string) => Promise<unknown>;
  resolveStream: (id: string, quality: string, fresh?: boolean) => Promise<{ url: string; bitrate?: number }>;
  configure: (env: Record<string, unknown>) => void;
}

export interface LyricLine {
  text: string;
  start: number;
  end?: number;
}

export interface Lyrics {
  text: string;
  lines?: LyricLine[] | null;
  source?: string | null;
}

let enginePromise: Promise<EngineModule> | null = null;

function installCapacitorBridge() {
  const w = window as unknown as Record<string, unknown>;
  if (w.Capacitor) return;
  type Opts = { url: string; method?: string; headers?: Record<string, string>; body?: string; binary?: boolean };
  const plugins = {
    Ipv4Http: { request: (opts: Opts) => nativeHttpRequest(opts) },
    CapacitorHttp: { request: (opts: Opts) => nativeHttpRequest(opts) },
    CapacitorCookies: { clearAllCookies: async () => {} },
  };
  w.Capacitor = {
    isNativePlatform: () => true,
    Plugins: plugins,
    registerPlugin: (name: keyof typeof plugins) => plugins[name],
  };
}

export function engineAvailable(): boolean {
  return isTauri() || import.meta.env.DEV;
}

async function getEngine(): Promise<EngineModule> {
  if (!engineAvailable()) {
    throw new Error("The YouTube Music engine runs inside the Pulse desktop app");
  }
  if (!enginePromise) {
    if (isTauri()) installCapacitorBridge();
    const engineUrl = "/engine-js/engine/index.js";
    // Vite's dev server refuses to transform files in /public, so bypass its import analysis there.
    const load = import.meta.env.DEV
      ? (new Function("u", "return import(u)") as (u: string) => Promise<EngineModule>)
      : (u: string) => import(/* @vite-ignore */ u) as Promise<EngineModule>;
    enginePromise = load(engineUrl).then((m) => {
      if (!isTauri()) m.configure({ devBase: window.location.origin });
      return m;
    });
  }
  return enginePromise;
}

function parseDuration(d?: string | null): number {
  let secs = 0;
  for (const part of (d ?? "").split(":")) {
    const n = parseInt(part, 10);
    if (!Number.isNaN(n)) secs = secs * 60 + n;
  }
  return secs;
}

export function parseRawTrack(r: RawTrack): Track | null {
  if (!r?.videoId || !r.title) return null;
  const secs = parseDuration(r.duration);
  return {
    id: r.videoId,
    title: r.title,
    artist: (r.artists ?? []).join(", ") || "Unknown artist",
    seconds: secs > 0 ? secs : 0,
    thumbnail: r.thumbnail ? resizeCover(r.thumbnail, 400) : null,
    album: r.album ?? null,
    video: r.video ?? null,
    artistId: r.artistIds?.[0] ?? null,
    albumId: r.albumId ?? null,
  };
}

const toTracks = (raw: unknown): Track[] =>
  (Array.isArray(raw) ? (raw as RawTrack[]) : []).map(parseRawTrack).filter((t): t is Track => t !== null);

function toColl(c: RawColl, fallbackKind = "playlist"): Coll {
  return {
    kind: c.kind || fallbackKind,
    id: c.id,
    title: c.title,
    subtitle: c.subtitle || null,
    thumbnail: c.thumbnail ? resizeCover(c.thumbnail, 480) : null,
  };
}

const toColls = (raw: unknown, kind?: string): Coll[] =>
  (Array.isArray(raw) ? (raw as RawColl[]) : []).filter((c) => c?.id && c.title).map((c) => toColl(c, kind));

export function resizeCover(url: string, px = 400): string {
  if (url.includes("ytimg.com")) return url;
  if (/=w\d+-h\d+/.test(url)) return url.replace(/=w\d+-h\d+.*$/, `=w${px}-h${px}-l90-rj`);
  if (/=s\d+/.test(url)) return url.replace(/=s\d+.*$/, `=s${px}`);
  return url;
}

export async function engineApi<T = unknown>(path: string): Promise<T> {
  const eng = await getEngine();
  return (await eng.handle(path)) as T;
}

export async function resolveTrackStream(videoId: string, quality: "high" | "low", fresh = false): Promise<string> {
  const eng = await getEngine();
  const res = await eng.resolveStream(videoId, quality, fresh);
  if (!res?.url) throw new Error("No stream URL returned");
  return res.url;
}

export async function searchSongs(query: string, filter: "songs" | "videos" = "songs", limit = 30): Promise<Track[]> {
  const q = encodeURIComponent(query.trim());
  return toTracks(await engineApi(`/api/search?q=${q}&filter=${filter}&limit=${limit}`));
}

export async function searchArtists(query: string): Promise<Coll[]> {
  return toColls(await engineApi(`/api/artists/search?q=${encodeURIComponent(query.trim())}`), "artist");
}

export async function searchPlaylists(query: string): Promise<Coll[]> {
  const res = await engineApi<{ playlists?: RawColl[] }>(`/api/genre?q=${encodeURIComponent(query.trim())}`);
  return toColls(res?.playlists, "playlist");
}

export async function fetchLyrics(videoId: string, title: string, artist: string, seconds = 0): Promise<Lyrics | null> {
  try {
    const q = `/api/lyrics/${encodeURIComponent(videoId)}?title=${encodeURIComponent(title)}&artist=${encodeURIComponent(artist)}&dur=${Math.round(seconds)}`;
    const res = await engineApi<{ lyrics?: string; lines?: LyricLine[] | null; source?: string | null } | null>(q);
    if (!res?.lyrics && !res?.lines?.length) return null;
    return { text: res.lyrics ?? res.lines!.map((l) => l.text).join("\n"), lines: res.lines, source: res.source };
  } catch {
    return null;
  }
}

export async function fetchRadioQueue(videoId: string): Promise<Track[]> {
  try {
    return toTracks(await engineApi(`/api/radio/${encodeURIComponent(videoId)}`));
  } catch {
    return [];
  }
}

export interface CollectionPage {
  kind: string;
  title: string;
  subtitle?: string;
  meta?: string;
  thumbnail?: string;
  tracks: Track[];
  albums: Coll[];
}

export async function fetchCollectionPage(kind: string, id: string): Promise<CollectionPage> {
  const res = await engineApi<{
    kind?: string;
    title?: string;
    subtitle?: string;
    meta?: string;
    thumbnail?: string;
    tracks?: RawTrack[];
    albums?: RawColl[];
  }>(`/api/${encodeURIComponent(kind)}/${encodeURIComponent(id)}`);
  return {
    kind: res.kind ?? kind,
    title: res.title ?? "Collection",
    subtitle: res.subtitle || undefined,
    meta: res.meta || undefined,
    thumbnail: res.thumbnail ? resizeCover(res.thumbnail, 640) : undefined,
    tracks: toTracks(res.tracks),
    albums: toColls(res.albums, "album"),
  };
}

export interface Mood {
  title: string;
  params: string;
}

export async function fetchQuickPicks(): Promise<Track[]> {
  const res = await engineApi<Array<{ title: string; items: RawTrack[] }>>("/api/home");
  return toTracks(res?.[0]?.items);
}

export async function fetchExplore(): Promise<{ newReleases: Coll[]; moods: Array<{ section: string; items: Mood[] }> }> {
  const res = await engineApi<{ newReleases?: RawColl[]; moods?: Array<{ section: string; items: Mood[] }> }>("/api/explore");
  return { newReleases: toColls(res?.newReleases, "album"), moods: res?.moods ?? [] };
}

export async function fetchCharts(): Promise<{ playlists: Coll[]; artists: Coll[] }> {
  const res = await engineApi<{ playlists?: RawColl[]; artists?: RawColl[] }>("/api/charts?country=ZZ");
  return { playlists: toColls(res?.playlists, "playlist"), artists: toColls(res?.artists, "artist") };
}

export async function fetchMood(params: string): Promise<Coll[]> {
  return toColls(await engineApi(`/api/mood?params=${encodeURIComponent(params)}`), "playlist");
}

export async function fetchGenre(q: string): Promise<{ songs: Track[]; playlists: Coll[] }> {
  const res = await engineApi<{ songs?: RawTrack[]; playlists?: RawColl[] }>(`/api/genre?q=${encodeURIComponent(q)}`);
  return { songs: toTracks(res?.songs), playlists: toColls(res?.playlists, "playlist") };
}

export async function fetchArtistMix(artistIds: string[]): Promise<Track[]> {
  if (artistIds.length === 0) return [];
  return toTracks(await engineApi(`/api/mix?artists=${artistIds.map(encodeURIComponent).join(",")}`));
}
