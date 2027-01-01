import type { PlayEvent, SyncDocument, SyncHistoryItem } from "./types";

// The same rules the sync server uses (sync-server/src/merge.ts): the newest change to each item wins. Used when the
// server's copy arrives, so a change made on this computer meanwhile is kept.

function newest<T extends { updatedAt: number }>(a: Record<string, T> = {}, b: Record<string, T> = {}): Record<string, T> {
  const out = { ...a };
  for (const [k, v] of Object.entries(b)) if (!out[k] || v.updatedAt >= out[k].updatedAt) out[k] = v;
  return out;
}

export function mergeDocs(base: SyncDocument, incoming: Partial<SyncDocument>): SyncDocument {
  const history = new Map<string, SyncHistoryItem>();
  for (const h of [...(base.history ?? []), ...(incoming.history ?? [])]) {
    if (!h?.track?.id) continue;
    const had = history.get(h.track.id);
    if (!had || h.playedAt > had.playedAt) history.set(h.track.id, h);
  }
  const plays = new Map<string, PlayEvent>();
  for (const p of [...(base.plays ?? []), ...(incoming.plays ?? [])]) {
    if (!p?.id) continue;
    const key = `${p.id}|${Math.floor(p.at / 1000)}`;
    const had = plays.get(key);
    if (!had || p.secs > had.secs) plays.set(key, p);
  }
  const uses = { ...(base.playlistUses ?? {}) };
  for (const [id, n] of Object.entries(incoming.playlistUses ?? {})) uses[id] = Math.max(uses[id] ?? 0, n);
  return {
    likes: newest(base.likes, incoming.likes),
    dislikes: newest(base.dislikes, incoming.dislikes),
    saved: newest(base.saved, incoming.saved),
    playlists: newest(base.playlists, incoming.playlists),
    preferences: newest(base.preferences, incoming.preferences),
    history: [...history.values()].sort((a, b) => b.playedAt - a.playedAt).slice(0, 200),
    plays: [...plays.values()].sort((a, b) => a.at - b.at).slice(-5000),
    playlistUses: uses,
  };
}
