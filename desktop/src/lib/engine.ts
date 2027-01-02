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
  explicit?: boolean;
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
  resolveStream: (id: string, quality: string, fresh?: number, quick?: boolean) => Promise<{ url: string; bitrate?: number }>;
  warm: () => Promise<void>;
  forgetStreams: () => Promise<void>;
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
    ...(r.explicit ? { explicit: true } : {}),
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
  if (/=w\d+-h\d+/.test(url)) {
    // "-p" is YouTube's own square crop around the face; without it an artist's photo is framed differently at each size
    const crop = /=w\d+-h\d+-p(-|$)/.test(url) ? "-p" : "";
    return url.replace(/=w\d+-h\d+.*$/, `=w${px}-h${px}${crop}-l90-rj`);
  }
  if (/=s\d+/.test(url)) return url.replace(/=s\d+.*$/, `=s${px}`);
  return url;
}

export async function engineApi<T = unknown>(path: string): Promise<T> {
  const eng = await getEngine();
  return (await eng.handle(path)) as T;
}

/** Opens the connection to YouTube Music ahead of the first click. */
export async function warmEngine(): Promise<void> {
  const eng = await getEngine();
  await eng.warm();
}

/** `fresh`: 0 may reuse a known address, 1 gets a checked new one, 2 also starts a new session. */
export async function resolveTrackStream(videoId: string, quality: "high" | "low", fresh = 0, quick = false): Promise<string> {
  const eng = await getEngine();
  const res = await eng.resolveStream(videoId, quality, fresh, quick);
  if (!res?.url) throw new Error("No stream URL returned");
  return res.url;
}

export interface SearchResults {
  top: Coll | null;
  songs: Track[];
  artists: Coll[];
  albums: Coll[];
  playlists: Coll[];
  /** Found without YouTube's own search, which was refusing: fine to show, not to keep. */
  partial?: boolean;
}

/** Everything for one search in a single call, best match first. */
export async function findAll(query: string): Promise<SearchResults> {
  const res = await engineApi<{ partial?: boolean; top?: RawColl | null; songs?: RawTrack[]; artists?: RawColl[]; albums?: RawColl[]; playlists?: RawColl[] }>(
    `/api/find?q=${encodeURIComponent(query.trim())}`
  );
  return {
    top: res?.top ? toColl(res.top) : null,
    songs: toTracks(res?.songs),
    artists: toColls(res?.artists, "artist"),
    albums: toColls(res?.albums, "album"),
    playlists: toColls(res?.playlists, "playlist"),
    partial: res?.partial,
  };
}

export async function searchSongs(query: string, filter: "songs" | "videos" = "songs", limit = 30): Promise<Track[]> {
  const q = encodeURIComponent(query.trim());
  return toTracks(await engineApi(`/api/search?q=${q}&filter=${filter}&limit=${limit}`));
}

/** Non-music parts of a music video, from SponsorBlock: [start, end] in seconds. */
export async function fetchSkipSegments(videoId: string): Promise<Array<[number, number]>> {
  const cats = encodeURIComponent(JSON.stringify(["music_offtopic", "intro", "outro", "selfpromo", "sponsor", "interaction"]));
  try {
    const r = await nativeHttpRequest({ url: `https://sponsor.ajay.app/api/skipSegments?videoID=${videoId}&categories=${cats}&actionTypes=%5B%22skip%22%5D` });
    if (r.status !== 200) return [];
    return (JSON.parse(r.data) as Array<{ segment: [number, number] }>).map((x) => x.segment).filter((x) => x?.length === 2);
  } catch {
    return [];
  }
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
  /** An artist's real id, when the page was opened by name. */
  id?: string;
  kind: string;
  title: string;
  subtitle?: string;
  meta?: string;
  thumbnail?: string;
  tracks: Track[];
  albums: Coll[];
  singles: Coll[];
}

const pages = new Map<string, { at: number; page: CollectionPage }>();

/** A page seen in the last half hour, so going back to it is immediate. */
export function peekCollection(kind: string, id: string): CollectionPage | null {
  const hit = pages.get(`${kind}:${id}`);
  return hit && Date.now() - hit.at < 1800_000 ? hit.page : null;
}

export async function fetchCollectionPage(kind: string, id: string): Promise<CollectionPage> {
  const known = peekCollection(kind, id);
  if (known) return known;
  const page = await loadCollectionPage(kind, id);
  pages.set(`${kind}:${id}`, { at: Date.now(), page });
  if (pages.size > 60) pages.delete(pages.keys().next().value!);
  return page;
}

async function loadCollectionPage(kind: string, id: string): Promise<CollectionPage> {
  const res = await engineApi<{
    id?: string;
    kind?: string;
    title?: string;
    subtitle?: string;
    meta?: string;
    thumbnail?: string;
    tracks?: RawTrack[];
    albums?: RawColl[];
    singles?: RawColl[];
  }>(`/api/${encodeURIComponent(kind)}/${encodeURIComponent(id)}`);
  return {
    id: res.id,
    kind: res.kind ?? kind,
    title: res.title ?? "Collection",
    subtitle: res.subtitle || undefined,
    meta: res.meta || undefined,
    thumbnail: res.thumbnail ? resizeCover(res.thumbnail, 640) : undefined,
    tracks: toTracks(res.tracks),
    albums: toColls(res.albums, "album"),
    singles: toColls(res.singles, "album"),
  };
}

/** Every album, single and EP of an artist; the artist page itself only carries the first ten of each. */
export async function fetchDiscography(artistId: string): Promise<{ albums: Coll[]; singles: Coll[] }> {
  const res = await engineApi<{ albums?: RawColl[]; singles?: RawColl[] }>(`/api/discography/${encodeURIComponent(artistId)}`);
  return { albums: toColls(res?.albums, "album"), singles: toColls(res?.singles, "album") };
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
