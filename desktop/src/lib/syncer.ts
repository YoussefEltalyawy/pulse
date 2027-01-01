import { mergeDocs } from "./merge";
import { checkSyncVersion, pullSyncState, pushSyncState } from "./sync";
import type { SyncDocument, SyncSession } from "./types";

export type SyncStatus = "idle" | "syncing" | "synced" | "offline" | "expired" | "error";

interface Library {
  doc: () => SyncDocument;
  session: () => SyncSession | null;
  saveSession: (s: SyncSession | null) => void;
  apply: (merged: SyncDocument) => void;
  status: (s: SyncStatus, message?: string) => void;
}

const UNSENT = "pulse_unsent";

/**
 * Keeps this computer and the server the same.
 *  - one exchange at a time: two at once could both renew the sign-in, and the second would be turned away
 *  - what arrives is merged into the library as it is then, so nothing changed meanwhile is lost
 *  - changes that could not be sent are remembered, also across restarts, and go out with the next exchange
 */
export class Syncer {
  private running: Promise<void> | null = null;
  private again = false;
  private timer: number | null = null;
  private changes = 0;

  constructor(private lib: Library) {}

  changed() {
    this.changes += 1;
    localStorage.setItem(UNSENT, "1");
    if (!this.lib.session()) return;
    if (this.timer) window.clearTimeout(this.timer);
    this.timer = window.setTimeout(() => void this.run(), 1500);
  }

  /** Sends and fetches now. */
  async run(): Promise<void> {
    if (this.running) {
      this.again = true;
      return this.running;
    }
    this.running = this.exchange(true).finally(() => {
      this.running = null;
      if (this.again) {
        this.again = false;
        void this.run();
      }
    });
    return this.running;
  }

  /** A light check every few seconds: only talks more when there is something new on either side. */
  async poll(): Promise<void> {
    if (this.running || !this.lib.session()) return;
    if (localStorage.getItem(UNSENT)) return this.run();
    this.running = this.exchange(false).finally(() => {
      this.running = null;
    });
    return this.running;
  }

  private async exchange(send: boolean): Promise<void> {
    const s = this.lib.session();
    if (!s) return;
    const user = s.user.id;
    const current = () => this.lib.session() ?? s;
    const save = (next: SyncSession) => this.lib.session()?.user.id === user && this.lib.saveSession(next);
    try {
      if (!send) {
        const v = await checkSyncVersion(s, save);
        if (v.revision === current().revision) {
          this.lib.status("synced");
          return;
        }
      }
      this.lib.status("syncing");
      const before = this.changes;
      const got = send ? await pushSyncState(current(), this.lib.doc(), save) : await pullSyncState(current(), save);
      if (this.lib.session()?.user.id !== user) return;               // signed out meanwhile
      this.lib.apply(mergeDocs(got.state, this.lib.doc()));
      if (send && before === this.changes) localStorage.removeItem(UNSENT);
      save({ ...current(), revision: got.revision, lastSyncedAt: Date.now() });
      this.lib.status("synced");
    } catch (e) {
      const m = e instanceof Error ? e.message : String(e);
      if (m === "UNAUTHORIZED" || /session expired/i.test(m)) this.lib.status("expired", "Your sign-in ran out. Log in again to keep syncing.");
      else if (!navigator.onLine || /error sending request|failed to fetch|timed? ?out|dns|connect/i.test(m)) this.lib.status("offline", "Can't reach the sync server. Changes are kept and sent later.");
      else this.lib.status("error", m);
    }
  }
}
