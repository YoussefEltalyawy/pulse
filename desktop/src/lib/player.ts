import { useSyncExternalStore } from "react";
import { fetchRadioQueue, fetchSkipSegments, resolveTrackStream } from "./engine";
import { assetFileUrl, playableStreamUrl } from "./tauriBridge";
import type { NavRoute } from "./nav";
import type { DownloadEntry, Track } from "./types";

/** Where a list of songs was started from, so its page can show the playing state and the queue can name it. */
export interface PlaySource {
  key: string;
  title: string;
  route?: NavRoute;
}

export interface PlayerState {
  current: Track | null;
  source: PlaySource | null;
  /** Songs the listener queued by hand; they come before the rest of the list. */
  queue: Track[];
  /** What follows in the list being played. */
  upcoming: Track[];
  /** True from the moment the listener presses play, also while the song is still loading. */
  playing: boolean;
  loading: boolean;
  duration: number;
  volume: number;
  muted: boolean;
  shuffle: boolean;
  repeat: 0 | 1 | 2; // off, the list, the song
}

export interface PlayerHost {
  quality: () => "high" | "low";
  autoplay: () => boolean;
  skipSegments: () => boolean;
  download: (id: string) => DownloadEntry | undefined;
  started: (t: Track) => void;
  listened: (t: Track, seconds: number) => void;
  notify: (message: string) => void;
}

/** A place among the songs to come: in the hand-made queue, or in the rest of the list. */
export interface Place {
  queued: boolean;
  index: number;
}

const SAVED = "pulse_player";
const ADDRESS_LIFE = 3600_000;
const STALL_MS = 9000;

class Player {
  private state: PlayerState = {
    current: null,
    source: null,
    queue: [],
    upcoming: [],
    playing: false,
    loading: false,
    duration: 0,
    volume: 0.8,
    muted: false,
    shuffle: false,
    repeat: 0,
  };
  private listeners = new Set<() => void>();
  private clock = new Set<() => void>();
  private position = 0;
  private host: PlayerHost | null = null;

  // the list being played, its play order and the place in it
  private list: Track[] = [];
  private order: number[] = [];
  private at = -1;
  /** The current song came from the hand-made queue, so "previous" returns to the list. */
  private detour = false;
  private listId = 0;

  private audio: HTMLAudioElement | null = null;
  private spare: HTMLAudioElement | null = null;
  private spareFor: string | null = null;
  private ticket = 0;
  private attempts = 0;
  private failuresInARow = 0;
  private resumeAt = 0;
  private addresses = new Map<string, { at: number; url: Promise<string> }>();
  private segments: Array<[number, number]> = [];
  private heard = 0;
  private lastTime = 0;
  private movedAt = 0;
  private savedAt = 0;

  // ---------------------------------------------------------------- reading the state

  subscribe = (fn: () => void) => {
    this.listeners.add(fn);
    return () => void this.listeners.delete(fn);
  };
  subscribeClock = (fn: () => void) => {
    this.clock.add(fn);
    return () => void this.clock.delete(fn);
  };
  get = () => this.state;
  time = () => this.position;
  /** The sound itself, for what moves with it. */
  element = () => this.audio;

  private set(patch: Partial<PlayerState>) {
    this.state = { ...this.state, ...patch };
    this.listeners.forEach((f) => f());
  }
  private tick(seconds: number) {
    this.position = seconds;
    this.clock.forEach((f) => f());
  }

  // ---------------------------------------------------------------- set-up

  attach(host: PlayerHost) {
    this.host = host;
    if (this.audio) return;
    this.audio = this.makeAudio();
    this.spare = this.makeAudio();
    this.restore();
    window.setInterval(() => this.watch(), 1000);
    window.addEventListener("beforeunload", () => this.save());
    window.addEventListener("online", () => this.addresses.clear());
    const ms = navigator.mediaSession;
    if (ms) {
      ms.setActionHandler("play", () => this.resume());
      ms.setActionHandler("pause", () => this.pause());
      ms.setActionHandler("nexttrack", () => this.next());
      ms.setActionHandler("previoustrack", () => this.previous());
      ms.setActionHandler("seekto", (d) => d.seekTime !== undefined && this.seek(d.seekTime));
    }
  }

  private makeAudio(): HTMLAudioElement {
    const a = new Audio();
    a.preload = "auto";
    const mine = (fn: () => void) => () => {
      if (a === this.audio && a.src) fn();
    };
    a.addEventListener("timeupdate", mine(() => this.progressed(a.currentTime)));
    a.addEventListener("seeking", mine(() => (this.movedAt = Date.now())));
    a.addEventListener("loadedmetadata", mine(() => this.setLength(a.duration)));
    a.addEventListener("durationchange", mine(() => this.setLength(a.duration)));
    a.addEventListener("playing", mine(() => {
      this.movedAt = Date.now();
      this.failuresInARow = 0;
      this.set({ loading: false });
      this.prepareNext();
    }));
    a.addEventListener("waiting", mine(() => this.state.playing && this.set({ loading: true })));
    a.addEventListener("ended", mine(() => this.ended()));
    a.addEventListener("error", mine(() => this.failed()));
    // paused from outside (headphones unplugged, another app): follow it, but not while a new song loads
    a.addEventListener("pause", mine(() => !a.ended && !this.state.loading && this.state.playing && this.setPlaying(false)));
    return a;
  }

  /** YouTube's files sometimes claim twice their real length. */
  private setLength(d: number) {
    const known = this.state.current?.seconds ?? 0;
    if (!Number.isFinite(d) || d <= 0) return;
    this.set({ duration: known > 0 && d > known * 1.5 ? known : d });
    this.updatePositionState();
  }

  // ---------------------------------------------------------------- starting songs

  /** Plays a song inside the list it was clicked in. Without a list, similar songs follow. */
  play(t: Track, list?: Track[], source?: PlaySource) {
    const songs = list?.length ? list : [t];
    this.list = songs;
    this.listId += 1;
    const i = Math.max(0, songs.findIndex((x) => x === t) >= 0 ? songs.indexOf(t) : songs.findIndex((x) => x.id === t.id));
    this.arrange(i);
    this.detour = false;
    this.set({ source: source ?? null });
    this.start(this.list[i]);
    if (!list?.length || songs.length === 1) this.extend();
  }

  /** Plays a whole list from the top, or from a random song when shuffle is on. */
  playList(songs: Track[], source: PlaySource, shuffled = this.state.shuffle) {
    if (!songs.length) return;
    if (shuffled !== this.state.shuffle) this.set({ shuffle: shuffled });
    this.play(songs[shuffled ? Math.floor(Math.random() * songs.length) : 0], songs, source);
  }

  private arrange(first: number) {
    const all = this.list.map((_, i) => i);
    if (this.state.shuffle) {
      const rest = all.filter((i) => i !== first);
      for (let i = rest.length - 1; i > 0; i--) {
        const j = Math.floor(Math.random() * (i + 1));
        [rest[i], rest[j]] = [rest[j], rest[i]];
      }
      this.order = [first, ...rest];
      this.at = 0;
    } else {
      this.order = all;
      this.at = first;
    }
  }

  private refreshUpcoming() {
    this.set({ upcoming: this.order.slice(this.at + 1, this.at + 101).map((i) => this.list[i]) });
  }

  private start(t: Track, from = 0, play = true) {
    this.reportListening();
    this.attempts = 0;
    this.resumeAt = from;
    this.segments = [];
    this.heard = 0;
    this.lastTime = from;
    this.set({ current: t, duration: t.seconds || 0, loading: play, playing: play });
    this.refreshUpcoming();
    this.tick(from);
    this.showOnSystem(t);
    this.save();
    if (!play) return;
    this.host?.started(t);
    if (this.host?.skipSegments()) {
      void fetchSkipSegments(t.id).then((s) => {
        if (this.state.current?.id === t.id) this.segments = s;
      });
    }
    void this.load(t);
  }

  /** Gets the sound going for `t`. Only the newest request counts, however late an older one answers. */
  private async load(t: Track) {
    const ticket = ++this.ticket;
    const old = this.audio!;
    old.pause();
    this.movedAt = Date.now();
    this.set({ loading: true });

    // the next song was made ready while the last one played
    if (this.spareFor === t.id && this.attempts === 0 && this.spare?.src) {
      [this.audio, this.spare] = [this.spare, old];
      this.spareFor = null;
      this.clear(this.spare!);
      if (this.audio!.readyState >= 1) this.setLength(this.audio!.duration);
      this.begin(ticket);
      return;
    }
    this.clear(old);
    // asked for openly, so the lyrics page may listen along; a retry does without, in case that was the trouble
    old.crossOrigin = this.attempts ? null : "anonymous";
    try {
      const src = await this.address(t, this.attempts);
      if (ticket !== this.ticket) return;
      this.audio!.src = src;
      this.begin(ticket);
    } catch (e) {
      if (ticket === this.ticket) this.failed(e);
    }
  }

  private begin(ticket: number) {
    const a = this.audio!;
    a.volume = this.state.muted ? 0 : this.state.volume ** 2;
    if (this.resumeAt > 0) a.currentTime = this.resumeAt;
    this.resumeAt = 0;
    if (!this.state.playing) {
      this.set({ loading: false });                     // paused while it was loading
      return;
    }
    a.play().catch((e: DOMException) => {
      if (ticket !== this.ticket || e.name === "AbortError") return;
      if (e.name === "NotAllowedError") {
        this.setPlaying(false);
        this.set({ loading: false });
      } else if (!a.error) this.failed(e);              // a media error also arrives as an event
    });
  }

  private clear(a: HTMLAudioElement) {
    a.pause();
    if (a.src) {
      a.removeAttribute("src");
      a.load();
    }
  }

  /** The address to play a song from: the saved copy, or YouTube's, remembered for an hour. */
  private async address(t: Track, attempt: number): Promise<string> {
    const saved = this.host?.download(t.id);
    if (saved && attempt === 0) return assetFileUrl(saved.path);
    const quality = this.host?.quality() ?? "high";
    const key = `${t.id}:${quality}`;
    const known = this.addresses.get(key);
    if (known && attempt === 0 && Date.now() - known.at < ADDRESS_LIFE) return known.url;
    // first try: the quick, unchecked lookup; then a checked new address; then one from another YouTube client
    const fresh = Math.max(0, attempt - (saved ? 1 : 0));
    const url = resolveTrackStream(t.id, quality, fresh, fresh === 0).then(playableStreamUrl);
    this.addresses.set(key, { at: Date.now(), url });
    url.catch(() => this.addresses.get(key)?.url === url && this.addresses.delete(key));
    if (this.addresses.size > 200) this.addresses.delete(this.addresses.keys().next().value!);
    return url;
  }

  /** Looks up songs that are likely to be clicked next, so the click itself only has to fetch sound. */
  prepare(list: Track[]) {
    for (const t of list.slice(0, 2)) if (t) void this.address(t, 0).catch(() => {});
  }

  /** Loads the opening of the next song while this one plays. */
  private prepareNext() {
    const t = this.upNext();
    if (!t || !this.spare || this.spareFor === t.id || t.id === this.state.current?.id) return;
    this.spareFor = t.id;
    const spare = this.spare;
    this.clear(spare);                                  // never a song that was next before the queue changed
    spare.crossOrigin = "anonymous";
    void this.address(t, 0)
      .then((src) => {
        if (this.spareFor !== t.id || this.spare !== spare) return;
        spare.src = src;
        spare.load();
      })
      .catch(() => {
        if (this.spareFor === t.id) this.spareFor = null;
      });
  }

  // ---------------------------------------------------------------- when things go wrong

  /** A song that will not start is tried again with a new address, twice, and then skipped. */
  private failed(reason?: unknown) {
    const t = this.state.current;
    if (!t) return;
    const a = this.audio!;
    console.warn("[player]", t.id, "try", this.attempts + 1, "|", String((reason as Error)?.message ?? reason ?? ""), "|", a.error ? `${a.error.code} ${a.error.message}` : "no media error", "| ready", a.readyState, "net", a.networkState, "|", a.src);
    this.addresses.delete(`${t.id}:${this.host?.quality() ?? "high"}`);
    if (!this.state.playing) {
      this.set({ loading: false });
      this.resumeAt = this.position;
      this.clear(this.audio!);
      return;
    }
    this.resumeAt = this.position;
    this.attempts += 1;
    if (this.attempts <= 2) {
      const ticket = this.ticket;
      window.setTimeout(() => ticket === this.ticket && void this.load(t), this.attempts === 1 ? 0 : 600);
      return;
    }
    this.failuresInARow += 1;
    const offline = !navigator.onLine;
    // YouTube turning down this whole connection is not the song's fault: the next ones would be refused as well
    const refused = reason instanceof Error && /not a bot/i.test(reason.message);
    const why = reason instanceof Error && /unavailable|not available|region|country|private/i.test(reason.message) ? "isn't available" : "couldn't be played";
    if (!offline && !refused && this.failuresInARow < 4 && this.upNext()) {
      this.host?.notify(`"${t.title}" ${why}. Skipping it.`);
      this.next(true);
      return;
    }
    this.host?.notify(offline ? "You're offline" : refused ? "YouTube isn't playing songs on this connection right now. Try again in a few minutes." : `"${t.title}" ${why}`);
    this.failuresInARow = 0;
    this.attempts = 0;
    this.ticket += 1;
    this.clear(this.audio!);
    this.set({ loading: false, playing: false });
  }

  /** Notices sound that stopped without any error. */
  private watch() {
    if (!this.state.playing || !this.audio?.src || this.audio.seeking) return;
    if (Date.now() - this.movedAt > STALL_MS) {
      this.movedAt = Date.now();
      this.failed(new Error("stalled"));
    }
  }

  private progressed(now: number) {
    const step = now - this.lastTime;
    if (step !== 0) this.movedAt = Date.now();
    if (step > 0 && step < 2) this.heard += step;
    this.lastTime = now;
    this.tick(now);
    const skip = this.segments.find(([a, b]) => now >= a && now < b - 0.6);
    if (skip) this.seek(Math.min(skip[1], this.state.duration || skip[1]));
    if (this.state.duration > 0 && this.audio!.duration > this.state.duration * 1.5 && now >= this.state.duration - 0.2) this.ended();
    if (Date.now() - this.savedAt > 5000) this.save();
  }

  private reportListening() {
    const t = this.state.current;
    if (t && this.heard >= 10) this.host?.listened(t, Math.round(this.heard));
    this.heard = 0;
  }

  // ---------------------------------------------------------------- next and previous

  private upNext(): Track | undefined {
    if (this.state.queue.length) return this.state.queue[0];
    const i = this.order[this.at + 1];
    if (i !== undefined) return this.list[i];
    return this.state.repeat === 1 ? this.list[this.order[0]] : undefined;
  }

  private ended() {
    if (this.state.repeat === 2) {
      this.reportListening();
      this.seek(0);
      void this.audio?.play().catch(() => {});
      return;
    }
    this.next(true);
  }

  next(auto = false) {
    if (!this.state.current) return;
    if (this.state.queue.length) {
      const [t, ...rest] = this.state.queue;
      this.set({ queue: rest });
      this.detour = true;
      this.start(t);
      return;
    }
    this.detour = false;
    if (this.at + 1 < this.order.length) {
      this.at += 1;
      this.start(this.list[this.order[this.at]]);
      if (this.at >= this.order.length - 2) this.extend();
      return;
    }
    if (this.state.repeat === 1 && this.list.length) {
      this.arrange(this.state.shuffle ? Math.floor(Math.random() * this.list.length) : 0);
      this.start(this.list[this.order[this.at]]);
      return;
    }
    if (this.host?.autoplay()) {
      const ticket = this.ticket;
      void this.extend().then((more) => {
        if (ticket !== this.ticket) return;
        if (more) this.next(auto);
        else this.stopAtEnd();
      });
      this.set({ loading: true });
      return;
    }
    this.stopAtEnd();
  }

  private stopAtEnd() {
    this.audio?.pause();
    if (this.audio?.src) this.seek(0);
    this.setPlaying(false);
    this.set({ loading: false });
  }

  previous() {
    if (!this.state.current) return;
    if (this.position > 3 || (this.at <= 0 && !this.detour)) return this.seek(0);
    if (!this.detour) this.at -= 1;
    this.detour = false;
    this.start(this.list[this.order[this.at]]);
  }

  /** Similar songs at the end of the list, when autoplay is on. */
  private extending: Promise<boolean> | null = null;
  private extend(): Promise<boolean> {
    if (!this.host?.autoplay() || this.state.repeat === 1) return Promise.resolve(false);
    if (this.extending) return this.extending;
    const listId = this.listId;
    const seed = this.list[this.order[this.order.length - 1]] ?? this.state.current;
    if (!seed) return Promise.resolve(false);
    const run = (async () => {
      const radio = await fetchRadioQueue(seed.id);
      if (listId !== this.listId) return false;         // another list took over meanwhile
      const have = new Set(this.list.map((t) => t.id));
      const more = radio.filter((t) => !have.has(t.id));
      if (!more.length) return false;
      const from = this.list.length;
      this.list = [...this.list, ...more];
      this.order = [...this.order, ...more.map((_, i) => from + i)];
      this.refreshUpcoming();
      this.prepareNextSoon();
      return true;
    })().finally(() => {
      if (this.extending === run) this.extending = null;
    });
    this.extending = run;
    window.setTimeout(() => this.extending === run && (this.extending = null), 15_000);
    return run;
  }

  private prepareNextSoon() {
    if (this.state.playing && !this.state.loading) this.prepareNext();
  }

  // ---------------------------------------------------------------- controls

  private setPlaying(on: boolean) {
    this.set({ playing: on });
    if (navigator.mediaSession) navigator.mediaSession.playbackState = on ? "playing" : "paused";
    this.save();
  }

  toggle() {
    if (this.state.playing) this.pause();
    else this.resume();
  }
  pause() {
    this.setPlaying(false);
    this.set({ loading: false });
    this.audio?.pause();
  }
  resume() {
    const t = this.state.current;
    if (!t || !this.audio) return;
    this.movedAt = Date.now();
    this.setPlaying(true);
    if (this.audio.src && !this.audio.error) {
      const ticket = this.ticket;
      this.audio.play().catch((e: DOMException) => {
        if (ticket === this.ticket && e.name !== "AbortError" && !this.audio?.error) this.failed(e);
      });
      return;
    }
    // restored from the last session, or its address ran out
    this.attempts = 0;
    this.resumeAt = this.position;
    void this.load(t);
  }

  seek(seconds: number) {
    const s = Math.max(0, seconds);
    this.movedAt = Date.now();
    this.lastTime = s;
    if (this.audio?.src && this.audio.readyState > 0) this.audio.currentTime = s;
    else this.resumeAt = s;
    this.tick(s);
    this.updatePositionState();
  }

  setVolume(v: number) {
    const volume = Math.max(0, Math.min(1, v));
    this.set({ volume, muted: volume === 0 });
    this.applyVolume();
  }
  toggleMute() {
    const muted = !this.state.muted;
    this.set({ muted, volume: !muted && this.state.volume === 0 ? 0.5 : this.state.volume });
    this.applyVolume();
  }
  /** Loudness is heard on a curve, so the lower half of the slider stays usable. */
  private applyVolume() {
    if (this.audio) this.audio.volume = this.state.muted ? 0 : this.state.volume ** 2;
    this.save();
  }

  toggleShuffle() {
    this.set({ shuffle: !this.state.shuffle });
    const now = this.order[this.at];
    if (now !== undefined) this.arrange(now);
    this.refreshUpcoming();
    this.spareFor = null;
    this.prepareNextSoon();
    this.save();
  }
  cycleRepeat() {
    this.set({ repeat: ((this.state.repeat + 1) % 3) as 0 | 1 | 2 });
    this.save();
  }

  // ---------------------------------------------------------------- the queue

  addToQueue(...tracks: Track[]) {
    if (!this.state.current) {
      const [first, ...rest] = tracks;
      if (!first) return;
      this.play(first);
      this.set({ queue: rest });
      return;
    }
    this.set({ queue: [...this.state.queue, ...tracks] });
    this.prepareNextSoon();
    this.save();
  }
  playNext(t: Track) {
    if (!this.state.current) return this.play(t);
    this.set({ queue: [t, ...this.state.queue] });
    this.prepareNextSoon();
    this.save();
  }
  removeFromQueue(index: number) {
    this.set({ queue: this.state.queue.filter((_, i) => i !== index) });
    this.prepareNextSoon();
    this.save();
  }
  clearQueue() {
    this.set({ queue: [] });
    this.prepareNextSoon();
    this.save();
  }
  /** Moves a song to another place among those to come, also between the hand-made queue and the list. */
  move(from: Place, to: Place) {
    const queue = [...this.state.queue];
    const order = [...this.order];
    const next = this.at + 1;
    let n: number | undefined;
    let t: Track | undefined;
    if (from.queued) [t] = queue.splice(from.index, 1);
    else {
      [n] = order.splice(next + from.index, 1);
      t = this.list[n];
    }
    if (!t) return;
    if (to.queued) queue.splice(to.index, 0, t);
    else {
      if (n === undefined) {
        this.list = [...this.list, t];
        n = this.list.length - 1;
      }
      order.splice(next + to.index, 0, n);
    }
    this.order = order;
    if (!this.state.shuffle) {                          // the new order is the list's own from now on
      this.list = order.map((i) => this.list[i]);
      this.order = order.map((_, i) => i);
    }
    this.set({ queue });
    this.refreshUpcoming();
    this.prepareNextSoon();
    if (this.at >= this.order.length - 2) void this.extend();
    this.save();
  }
  /** Jumps to a song further down; the songs before it are passed over. */
  jumpToQueued(index: number) {
    const t = this.state.queue[index];
    if (!t) return;
    this.set({ queue: this.state.queue.slice(index + 1) });
    this.detour = true;
    this.start(t);
  }
  jumpToUpcoming(index: number) {
    const at = this.at + 1 + index;
    if (this.order[at] === undefined) return;
    this.at = at;
    this.detour = false;
    this.start(this.list[this.order[at]]);
    if (this.at >= this.order.length - 2) void this.extend();
  }

  // ---------------------------------------------------------------- the system's media controls

  private showOnSystem(t: Track) {
    if (!navigator.mediaSession) return;
    navigator.mediaSession.metadata = new MediaMetadata({
      title: t.title,
      artist: t.artist,
      album: t.album ?? "",
      artwork: t.thumbnail ? [{ src: t.thumbnail, sizes: "400x400", type: "image/jpeg" }] : [],
    });
    navigator.mediaSession.playbackState = this.state.playing ? "playing" : "paused";
  }
  private updatePositionState() {
    const d = this.state.duration;
    if (!navigator.mediaSession?.setPositionState || d <= 0) return;
    try {
      navigator.mediaSession.setPositionState({ duration: d, position: Math.min(d, this.position), playbackRate: 1 });
    } catch {
      // the position can briefly be past the end
    }
  }

  // ---------------------------------------------------------------- remembering the last session

  private save() {
    this.savedAt = Date.now();
    const s = this.state;
    const window_ = this.order.slice(Math.max(0, this.at - 20), this.at + 100);
    try {
      localStorage.setItem(
        SAVED,
        JSON.stringify({
          current: s.current,
          source: s.source,
          queue: s.queue.slice(0, 100),
          list: window_.map((i) => this.list[i]),
          at: Math.min(this.at, 20),
          position: this.position,
          volume: s.volume,
          muted: s.muted,
          shuffle: s.shuffle,
          repeat: s.repeat,
        })
      );
    } catch {
      // storage full: nothing worth stopping the music for
    }
  }
  private restore() {
    try {
      const d = JSON.parse(localStorage.getItem(SAVED) ?? "null");
      if (!d) return;
      this.set({ volume: d.volume ?? 0.8, muted: !!d.muted, shuffle: !!d.shuffle, repeat: d.repeat ?? 0, queue: d.queue ?? [] });
      if (!d.current) return;
      this.list = d.list?.length ? d.list : [d.current];
      this.order = this.list.map((_: Track, i: number) => i);
      this.at = Math.max(0, Math.min(d.at ?? 0, this.list.length - 1));
      this.detour = this.list[this.at]?.id !== d.current.id;
      this.set({ source: d.source ?? null });
      this.start(d.current, d.position ?? 0, false);
      void this.address(d.current, 0).catch(() => {});  // ready for the play button
    } catch {
      // an unreadable save is the same as none
    }
  }
}

export const player = new Player();
if (import.meta.env.DEV) (window as unknown as Record<string, unknown>).__player = player;

/** A piece of the player's state; the component only redraws when that piece changes. */
export function usePlayer<T>(pick: (s: PlayerState) => T): T {
  return useSyncExternalStore(player.subscribe, () => pick(player.get()));
}
/** The playing position, four times a second. Only for the few things that show it. */
export function usePosition(): number {
  return useSyncExternalStore(player.subscribeClock, player.time);
}
