export interface SyncTrack {
  id: string;
  title: string;
  artist: string;
  seconds: number;
  thumbnail?: string | null;
  album?: string | null;
  video?: boolean | null;
}

export interface SyncColl {
  kind: string;
  id: string;
  title: string;
  subtitle?: string | null;
  thumbnail?: string | null;
}

export interface SyncTrackEntry {
  track: SyncTrack;
  updatedAt: number;
  deleted?: boolean;
}

export interface SyncCollEntry {
  coll: SyncColl;
  updatedAt: number;
  deleted?: boolean;
}

export interface SyncPlaylistEntry {
  id: string;
  name: string;
  tracks: SyncTrack[];
  updatedAt: number;
  deleted?: boolean;
}

export interface SyncHistoryItem {
  track: SyncTrack;
  playedAt: number;
}

export interface SyncPlayEvent {
  id: string;
  title: string;
  artist: string;
  at: number;
  secs: number;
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
  plays: SyncPlayEvent[];
  playlistUses: Record<string, number>;
  preferences: Record<string, SyncPrefEntry>;
}

export function emptySyncDocument(): SyncDocument {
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

function mergeRecord<T extends { updatedAt: number }>(
  a: Record<string, T> | undefined,
  b: Record<string, T> | undefined
): Record<string, T> {
  const out: Record<string, T> = { ...(a ?? {}) };
  for (const [key, item] of Object.entries(b ?? {})) {
    const prev = out[key];
    if (!prev || item.updatedAt >= prev.updatedAt) {
      out[key] = item;
    }
  }
  return out;
}

export function mergeSyncDocuments(base: SyncDocument, incoming: Partial<SyncDocument>): SyncDocument {
  const likes = mergeRecord(base.likes, incoming.likes);
  const dislikes = mergeRecord(base.dislikes, incoming.dislikes);
  const saved = mergeRecord(base.saved, incoming.saved);
  const playlists = mergeRecord(base.playlists, incoming.playlists);
  const preferences = mergeRecord(base.preferences, incoming.preferences);

  // History: keep latest playedAt per video id, sort newest first, cap at 200
  const histMap = new Map<string, SyncHistoryItem>();
  for (const h of [...(base.history ?? []), ...(incoming.history ?? [])]) {
    if (!h?.track?.id) continue;
    const prev = histMap.get(h.track.id);
    if (!prev || h.playedAt > prev.playedAt) {
      histMap.set(h.track.id, h);
    }
  }
  const history = Array.from(histMap.values())
    .sort((x, y) => y.playedAt - x.playedAt)
    .slice(0, 200);

  // Play events: dedupe by (id, second), sort oldest to newest, cap at 5000
  const playMap = new Map<string, SyncPlayEvent>();
  for (const p of [...(base.plays ?? []), ...(incoming.plays ?? [])]) {
    if (!p?.id) continue;
    const key = `${p.id}|${Math.floor(p.at / 1000)}`;
    const prev = playMap.get(key);
    if (!prev || p.secs > prev.secs) {
      playMap.set(key, p);
    }
  }
  const plays = Array.from(playMap.values())
    .sort((x, y) => x.at - y.at)
    .slice(-5000);

  // Playlist uses: monotonic max
  const playlistUses: Record<string, number> = { ...(base.playlistUses ?? {}) };
  for (const [id, count] of Object.entries(incoming.playlistUses ?? {})) {
    playlistUses[id] = Math.max(playlistUses[id] ?? 0, count);
  }

  return {
    likes,
    dislikes,
    saved,
    playlists,
    history,
    plays,
    playlistUses,
    preferences,
  };
}
