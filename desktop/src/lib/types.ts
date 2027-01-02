export interface Track {
  id: string;
  title: string;
  artist: string;
  seconds: number;
  thumbnail?: string | null;
  album?: string | null;
  video?: boolean | null;
  artistId?: string | null;
  albumId?: string | null;
  explicit?: boolean | null;
}

export interface Coll {
  kind: string; // "album" | "playlist" | "artist"
  id: string;
  title: string;
  subtitle?: string | null;
  thumbnail?: string | null;
}

export interface Playlist {
  id: string;
  name: string;
  tracks: Track[];
}

export interface PlayEvent {
  id: string;
  title: string;
  artist: string;
  at: number; // epoch ms
  secs: number;
}

export interface SyncTrackEntry {
  track: Track;
  updatedAt: number;
  deleted?: boolean;
}

export interface SyncCollEntry {
  coll: Coll;
  updatedAt: number;
  deleted?: boolean;
}

export interface SyncPlaylistEntry {
  id: string;
  name: string;
  tracks: Track[];
  updatedAt: number;
  deleted?: boolean;
}

export interface SyncHistoryItem {
  track: Track;
  playedAt: number;
}

export interface SyncPrefEntry {
  value: string;
  updatedAt: number;
}

export interface SyncDocument {
  likes: Record<string, SyncTrackEntry>;
  dislikes: Record<string, SyncTrackEntry>;
  saved: Record<string, SyncCollEntry>;
  playlists: Record<string, SyncPlaylistEntry>;
  history: SyncHistoryItem[];
  plays: PlayEvent[];
  playlistUses: Record<string, number>;
  preferences: Record<string, SyncPrefEntry>;
}

export interface PulseUser {
  id: string;
  email: string;
  displayName: string;
}

export interface SyncSession {
  serverURL: string;
  accessToken: string;
  refreshToken: string;
  user: PulseUser;
  revision: number;
  lastSyncedAt: number | null;
}

export interface Preferences {
  userName: string;
  theme: "dark" | "light";
  accent: string;
  quality: "high" | "low";
  autoplay: boolean;
  ytVideos: boolean;
  sponsorBlock: boolean;
  /** The background of the lyrics moves with the song. Kept on this PC. */
  liveLyrics: boolean;
}

export interface DownloadEntry {
  id: string;
  path: string;
  bytes: number;
  track?: Track;
}

export const ACCENT_CHOICES: Array<{ name: string; hex: string }> = [
  { name: "Pulse", hex: "#00c7d9" },
  { name: "Green", hex: "#1ed760" },
  { name: "Deep Teal", hex: "#008994" },
  { name: "Ice", hex: "#80f2ff" },
  { name: "Periwinkle", hex: "#7c8cff" },
  { name: "Mint", hex: "#2dd4a7" },
  { name: "Rose", hex: "#ff5c8a" },
  { name: "Violet", hex: "#a78bfa" },
  { name: "Amber", hex: "#f5c542" },
];

export function formatClock(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds < 0) return "0:00";
  const s = Math.floor(seconds);
  const two = (n: number) => n.toString().padStart(2, "0");
  const h = Math.floor(s / 3600);
  return h ? `${h}:${two(Math.floor((s % 3600) / 60))}:${two(s % 60)}` : `${Math.floor(s / 60)}:${two(s % 60)}`;
}

export function emptySyncDoc(): SyncDocument {
  return {
    likes: {},
    dislikes: {},
    saved: {},
    playlists: {},
    history: [],
    plays: [],
    playlistUses: {},
    preferences: {},
  };
}

export function formatTotal(seconds: number): string {
  const mins = Math.round(seconds / 60);
  if (mins < 60) return `${mins} min`;
  return mins % 60 ? `${Math.floor(mins / 60)} hr ${mins % 60} min` : `${Math.floor(mins / 60)} hr`;
}
