// On-device music engine: the same endpoints the Python backend offers, answered straight from YouTube Music.
// It knows nothing about where it runs: the caller injects the InnerTube client (youtubei.js) and a `fetch`
// (native HTTP in the app, the dev proxy in a browser, plain fetch in Node tests).
//
//   const engine = createEngine({ Innertube, fetch });
//   await engine.handle("/api/search?q=yellow&filter=songs");   // → same JSON the server returns
//   await engine.resolveStream("9qnqYL0eNNI", "high");          // → { url, expires, mime, bitrate }
import { COUNTRIES } from "./countries.js";
import { guarded, restful } from "./guard.js";

const T = (x) => (typeof x === "string" ? x : x?.text ?? "");
const last = (a) => (Array.isArray(a) && a.length ? a[a.length - 1]?.url ?? null : null);
const dedupe = (arr, key) => { const seen = new Set(); return arr.filter((x) => x && !seen.has(x[key]) && seen.add(x[key])); };
const rawText = (o) => o?.runs?.map((r) => r.text).join("") ?? o?.simpleText ?? "";
const stripVL = (id) => (id && id.startsWith("VL") ? id.slice(2) : id);

/** Every value stored under `key`, anywhere in a raw JSON tree. */
function collect(node, key, out = []) {
  if (node && typeof node === "object") {
    if (Array.isArray(node)) { for (const x of node) collect(x, key, out); }
    else for (const [k, v] of Object.entries(node)) { if (k === key) out.push(v); else collect(v, key, out); }
  }
  return out;
}

/**
 * store: { get(key): string | null, set(key, string) }, optional: remembers which song belongs to a music video between launches.
 */
export function createEngine({ Innertube, fetch: doFetch, probe = null, auth = null, store = null, now = () => Date.now() }) {
  // Each kind of work is its own visitor to YouTube, so a lot of it can never get the search you are waiting for refused.
  const LANES = { main: {}, search: { hedge: 2000 }, photos: { parallel: 6, background: true }, swap: { parallel: 3, hedge: 6000, background: true } };
  const rest = restful();
  const lanes = Object.fromEntries(Object.entries(LANES).map(([k, o]) => [k, guarded(doFetch, { ...o, rest })]));
  // auth: { get(): credentials | null, set(credentials | null) }. Optional Google sign-in (the TV "device code" flow),
  // used for the account's own pages and as an extra way to get audio when YouTube asks anonymous clients to sign in.
  const authStore = auth || { get: () => null, set: () => {} };
  const notSignedIn = () => Object.assign(new Error("not signed in"), { status: 401 });

  /* ---------- sessions (one per country, created lazily) ---------- */
  const sessions = new Map(), signedSessions = new Map();
  const cleanLoc = (loc) => { const key = String(loc || "").toUpperCase(); return key && !COUNTRIES.includes(key) ? "" : key; };
  const getYT = (loc, lane = "main") => {
    const country = cleanLoc(loc), key = lane === "main" ? country : `${country}|${lane}`;
    if (!sessions.has(key)) {
      // The extra "config" request only matters to the WEB client, which is never used here; skipping it halves the cold start.
      const p = Innertube.create({ fetch: lanes[lane], location: country || undefined, lang: "en", retrieve_player: false, retrieve_innertube_config: false, generate_session_locally: lane !== "main" })
        .catch((e) => { sessions.delete(key); throw e; });
      sessions.set(key, p);
    }
    return sessions.get(key);
  };
  /** A session carrying the signed-in account's tokens (refreshed tokens are saved back through authStore). */
  const getSignedYT = (loc) => {
    const creds = authStore.get();
    if (!creds) return Promise.reject(notSignedIn());
    const key = cleanLoc(loc);
    if (!signedSessions.has(key)) {
      const p = (async () => {
        const yt = await Innertube.create({ fetch: doFetch, location: key || undefined, lang: "en", retrieve_player: false });
        yt.session.on("update-credentials", ({ credentials }) => authStore.set(credentials));
        await yt.session.signIn(creds);
        return yt;
      })().catch((e) => { signedSessions.delete(key); throw e; });
      signedSessions.set(key, p);
    }
    return signedSessions.get(key);
  };

  /* ---------- small TTL cache ---------- */
  const cache = new Map();
  const PARTIAL = Symbol("partial");                          // an answer with something missing is shown, but not kept
  async function cached(key, ttlMs, fn) {
    const hit = cache.get(key);
    if (hit && hit.exp > now()) return hit.val;
    if (hit?.job) return hit.job;                            // asked for twice at once: one answer for both
    const job = (async () => fn())();
    cache.set(key, { exp: 0, job });
    try {
      const val = await job;
      if (val?.[PARTIAL]) cache.delete(key); else cache.set(key, { exp: now() + ttlMs, val });
      return val;
    } catch (e) { cache.delete(key); throw e; }
  }

  /* ---------- shaping (mirrors backend/main.py) ---------- */
  const coll = (kind, id, title, subtitle, thumbnail, explicit) => ({ kind, id, title, subtitle: subtitle || "", thumbnail: thumbnail || null, ...(explicit ? { explicit: true } : {}) });
  const hasExplicit = (badges) => (badges || []).some((b) => b.icon_type === "MUSIC_EXPLICIT_BADGE" || /explicit/i.test(b.accessibility?.accessibility_data?.label || b.label || ""));

  /** A song or video from a search / playlist / album row (MusicResponsiveListItem). */
  /** Albums carry the length in a column of its own, which the library overlooks. */
  const lengthOf = (it) => [...(it.fixed_columns || []), ...(it.flex_columns || []).slice(1)].map((c) => T(c?.title).trim()).find((x) => /^(\d+:)?\d{1,2}:\d{2}$/.test(x)) ?? null;
  function trackFromList(it, fb = {}) {
    const id = it?.id || it?.video_id || it?.endpoint?.payload?.videoId;
    if (!id) return null;
    let artists = (it.artists || []).map((a) => a.name).filter(Boolean);
    let artistIds = (it.artists || []).map((a) => a.channel_id).filter(Boolean);
    if (!artists.length) {                                   // videos: "Artist, Artist • 10M views"
      const col = it.flex_columns?.[1]?.title;
      const runs = col?.runs || [];
      const linked = runs.filter((r) => String(r.endpoint?.payload?.browseId || "").startsWith("UC"));
      if (linked.length) { artists = linked.map((r) => r.text); artistIds = linked.map((r) => r.endpoint.payload.browseId); }
      else {
        const first = T(col).split(" • ")[0];
        const author = T(it.author?.name ?? it.author);
        artists = (author ? [author] : first && !/views?$/i.test(first) ? first.split(/,\s*|\s+&\s+/) : []).filter(Boolean);
      }
    }
    if (!artists.length && fb.artists) { artists = fb.artists; artistIds = fb.artistIds || []; }
    const explicit = hasExplicit(it.badges);
    return {
      videoId: id,
      title: T(it.title) || T(it.flex_columns?.[0]?.title),
      artists, artistIds,
      album: it.album?.name ?? fb.album ?? null,
      albumId: it.album?.id ?? fb.albumId ?? null,
      duration: it.duration?.text ?? lengthOf(it),
      thumbnail: last(it.thumbnails) ?? last(it.thumbnail?.contents) ?? fb.thumbnail ?? null,
      ...(it.item_type === "video" ? { video: true } : {}),
      ...(explicit ? { explicit: true } : {}),
    };
  }
  /** A row from the up-next / radio panel (PlaylistPanelVideo). */
  function trackFromPanel(v) {
    if (!v?.video_id) return null;
    return {
      videoId: v.video_id, title: T(v.title),
      artists: (v.artists || []).map((a) => a.name).filter(Boolean),
      artistIds: (v.artists || []).map((a) => a.channel_id).filter(Boolean),
      album: v.album?.name ?? null, albumId: v.album?.id ?? null,
      duration: v.duration?.text ?? null, thumbnail: last(v.thumbnail),
      ...(/_(OMV|UGC)$/.test(v.endpoint?.payload?.watchEndpointMusicSupportedConfigs?.watchEndpointMusicConfig?.musicVideoType || "") ? { video: true } : {}),
      ...(hasExplicit(v.badges) ? { explicit: true } : {}),
    };
  }
  const cleanSubtitle = (s) => (s || "").split(" • ").filter((p, i) => !(i === 0 && /^(single|album|ep|playlist|song|video|artist)$/i.test(p))).join(", ");
  const collFromTwoRow = (it, kind) => {
    const k = kind || it.item_type || "album";
    const id = it.id || it.endpoint?.payload?.browseId;
    if (!id) return null;
    return coll(k, k === "playlist" ? stripVL(id) : id, T(it.title), cleanSubtitle(T(it.subtitle)), last(it.thumbnail));
  };
  async function rawBrowse(yt, body) {
    const r = await yt.actions.execute("/browse", { ...body, client: "YTMUSIC", parse: false });
    return r.data;
  }
  // first page: shelves of rows; later pages (SearchContinuation): one shelf object holding the rows
  const flatSearch = (res) => (Array.isArray(res.contents) ? res.contents.flatMap((sh) => sh.contents || []) : res.contents?.contents || []);

  /* ---------- handlers ---------- */
  const H = {};

  H.search = async ({ q, filter = "songs", limit = 40, loc, lane }) => {
    const yt = await getYT(loc, lane);
    let res = await yt.music.search(q, { type: filter === "videos" ? "video" : "song" });
    let items = flatSearch(res);
    for (let i = 0; i < 2 && items.length < limit && res.has_continuation; i++) {
      try { res = await res.getContinuation(); items = items.concat(flatSearch(res)); } catch { break; }
    }
    return dedupe(items.map((it) => (["song", "video"].includes(it.item_type) ? trackFromList(it) : null)).filter(Boolean), "videoId").slice(0, limit);
  };

  /* ---------- the search page: one call, everything on it, best match first ---------- */
  const STAND_IN_AFTER = 600;                                 // ms without an answer
  const PARAMS = { songs: "EgWKAQIIAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D", videos: "EgWKAQIQAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D", albums: "EgWKAQIYAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D" };
  const rawSearch = async (yt, query, params) => (await yt.actions.execute("/search", { query, ...(params ? { params: decodeURIComponent(params) } : {}), client: "YTMUSIC", parse: false })).data;
  const rawExplicit = (badges) => (badges || []).some((b) => b.musicInlineBadgeRenderer?.icon?.iconType === "MUSIC_EXPLICIT_BADGE");
  /** Lower case, no accents or Arabic vowel marks, one spelling for alef / ya / ta marbuta, words only. */
  const fold = (x) => String(x || "").toLowerCase().normalize("NFKD").replace(/[\u0300-\u036f\u064b-\u065f\u0670\u0640]/g, "")
    .replace(/[أإآٱ]/g, "ا").replace(/ى/g, "ي").replace(/ة/g, "ه").replace(/['’`]/g, "").replace(/[^\p{L}\p{N}]+/gu, " ").trim();
  const words = (x) => fold(x).split(" ").filter(Boolean);
  /** "2.1B views" → 2100000000 */
  const countOf = (x) => { const m = /([\d.,]+)\s*([KMB])?\s*(?:plays|views)/i.exec(x || ""); return m ? Number(m[1].replace(/,/g, "")) * ({ K: 1e3, M: 1e6, B: 1e9 }[(m[2] || "").toUpperCase()] || 1) : 0; };

  /** One raw search row: { type, track | coll, artistIds, plays, year }. */
  function rawRow(x) {
    const cols = (x.flexColumns || []).map((c) => c.musicResponsiveListItemFlexColumnRenderer?.text);
    const title = rawText(cols[0]), runs = cols[1]?.runs || [];
    const parts = rawText(cols[1]).split(" • ").map((p) => p.trim()).filter(Boolean);
    const bid = x.navigationEndpoint?.browseEndpoint?.browseId || "";
    const watch = collect(x.overlay, "watchEndpoint")[0] || cols[0]?.runs?.[0]?.navigationEndpoint?.watchEndpoint;
    const vid = x.playlistItemData?.videoId || watch?.videoId;
    const thumb = last(x.thumbnail?.musicThumbnailRenderer?.thumbnail?.thumbnails);
    const linked = (pre) => runs.filter((r) => String(r.navigationEndpoint?.browseEndpoint?.browseId || "").startsWith(pre));
    const people = linked("UC"), artistIds = people.map((r) => r.navigationEndpoint.browseEndpoint.browseId);
    const kindWord = /^(song|video|artist|album|single|ep|playlist|episode|podcast|profile)$/i.test(parts[0] || "") ? parts[0].toLowerCase() : "";
    const rest = kindWord ? parts.slice(1) : parts;
    const year = rest.find((p) => /^\d{4}$/.test(p)) || "";
    const explicit = rawExplicit(x.badges);
    if (!title) return null;
    if (bid.startsWith("MPREb")) {
      const type = ["single", "ep"].includes(kindWord) ? kindWord : "album";
      return { type, artistIds, year, coll: coll("album", bid, title, rest.filter((p) => p !== year).concat(year || []).join(" · "), thumb, explicit) };
    }
    if (bid.startsWith("UC")) return kindWord === "artist" ? { type: "artist", artistIds, coll: coll("artist", bid, title, "", thumb) } : null;
    if (bid.startsWith("VL")) return { type: "playlist", artistIds, coll: coll("playlist", stripVL(bid), title, rest[0] || "", thumb) };
    if (!vid || bid || ["episode", "podcast"].includes(kindWord)) return null;
    const mvt = watch?.watchEndpointMusicSupportedConfigs?.watchEndpointMusicConfig?.musicVideoType || "";
    if (/PODCAST/.test(mvt) || (!kindWord && /^[A-Z][a-z]{2} \d{1,2}, \d{4}$/.test(rest[0] || ""))) return null;       // a podcast episode
    const isNumber = (p) => /^(\d+:)?\d+:\d{2}$/.test(p) || countOf(p) > 0;
    const named = rest.find((p) => !isNumber(p)) || "";
    const album = linked("MPREb")[0];
    return {
      type: "track", artistIds, plays: Math.max(countOf(rawText(cols[2])), ...rest.map(countOf), 0),
      track: {
        videoId: vid, title, artists: people.length ? people.map((r) => r.text) : named ? named.split(/,\s*|\s+&\s+/) : [], artistIds,
        album: album?.text ?? null, albumId: album?.navigationEndpoint?.browseEndpoint?.browseId ?? null,
        duration: rest.find((p) => /^(\d+:)?\d+:\d{2}$/.test(p)) ?? null, thumbnail: thumb,
        ...(mvt ? (/_ATV$/.test(mvt) ? {} : { video: true }) : kindWord === "video" ? { video: true } : {}), ...(explicit ? { explicit: true } : {}),
      },
    };
  }

  /** YouTube Music's "Top result" card, in the same shape as a row. */
  function topCard(data) {
    const c = collect(data, "musicCardShelfRenderer")[0], run = c?.title?.runs?.[0];
    if (!run) return null;
    const nav = run.navigationEndpoint || {}, runs = c.subtitle?.runs || [];
    return rawRow({
      flexColumns: [{ musicResponsiveListItemFlexColumnRenderer: { text: { runs: [run] } } }, { musicResponsiveListItemFlexColumnRenderer: { text: { runs } } }],
      navigationEndpoint: nav.browseEndpoint ? nav : undefined, thumbnail: c.thumbnail, badges: c.subtitleBadges,
    });
  }

  /** How well one typed word fits one word of a title: 1 exact, less for an unfinished word or a typo. */
  function wordFit(q, w) {
    if (q === w) return 1;
    if (q.length >= 2 && w.startsWith(q)) return 0.9;
    const slack = Math.min(q.length, w.length) >= 8 ? 2 : Math.min(q.length, w.length) >= 4 ? 1 : 0;
    if (!slack || Math.abs(q.length - w.length) > slack) return 0;
    let row = Array.from({ length: w.length + 1 }, (_, i) => i);
    for (let i = 1; i <= q.length; i++) {
      const next = [i];
      for (let j = 1; j <= w.length; j++) next[j] = Math.min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (q[i - 1] === w[j - 1] ? 0 : 1));
      row = next;
    }
    return row[w.length] <= slack ? 0.8 : 0;
  }
  const best = (q, list) => list.reduce((m, w) => Math.max(m, wordFit(q, w)), 0);
  const arabic = (x) => /[\u0600-\u06ff]/.test(x);
  const VARIANT = /\b(remix|cover|karaoke|slowed|sped|speed|reverb|instrumental|parody|8d|nightcore|tribute|lofi|lo fi|mashup|reaction|reacts|live|acoustic|clean|edit|edits|ringtone|lyrics?|piano|originally performed|in the style of|made famous)\b/;
  const bareTitle = (x) => fold(String(x).replace(/[\(\[][^\)\]]*[\)\]]/g, " "));
  const sameSong = (a, b) => bareTitle(a.title) === bareTitle(b.title) && a.artists.some((x) => b.artists.some((y) => fold(x) === fold(y)));

  /**
   * Orders songs by what was typed. YouTube's own order often puts small covers above the famous original, so its order is
   * only one signal: the words typed (in the title or the artist), how often a song is played, and whether it is a remix,
   * cover or karaoke version nobody asked for count as well.
   */
  function rankTracks(q, rows, top) {
    const qw = words(q), fq = fold(q);
    const score = (r) => {
      const t = r.track, tw = words(t.title), aw = words(t.artists.join(" ")), bw = words(bareTitle(t.title));
      const fits = qw.map((w) => Math.max(best(w, tw), best(w, aw)));
      let cover = fits.reduce((a, b) => a + b, 0) / Math.max(1, qw.length);
      // "تملي معاك" finds "Tamally Maak": the letters can't be compared, so trust YouTube's order instead
      if (arabic(q) !== arabic(t.title + t.artists.join(""))) cover = Math.max(cover, 0.9 - 0.03 * r.pos);
      const left = bw.filter((w) => !qw.some((x) => wordFit(x, w))).length;            // title words nobody typed
      const inTitle = qw.some((w) => best(w, bw));
      let s = 2.4 * cover + (inTitle && bw.length ? 0.7 * (1 - left / bw.length) : 0) + 1.5 * Math.log10(1 + (r.plays || 0)) / 9.5 + 0.6 / (1 + 0.2 * r.pos);
      const extra = VARIANT.exec(fold(t.title));
      if (extra && !fq.includes(extra[1])) s -= 0.6;
      if (t.video) s -= 0.35;
      if (t.video && /^(\d+:\d+:\d+|[2-9]\d:\d+)$/.test(t.duration || "")) s -= 0.5;      // hour-long compilations
      if (top?.track && (t.videoId === top.track.videoId || sameSong(t, top.track))) s += 0.7;
      if (top?.type === "artist" && r.artistIds.includes(top.coll.id)) s += 0.5;
      return s;
    };
    return rows.map((r, i) => ({ r, i, s: score(r) })).sort((a, b) => b.s - a.s || a.i - b.i).map((x) => x.r);
  }

  /** Rows from the mixed search carry no length or album; one batch request fills them in. */
  async function fillIn(yt, rows) {
    const missing = rows.filter((r) => !r.track.duration).slice(0, 24);
    if (!missing.length) return;
    const d = (await yt.actions.execute("/music/get_queue", { videoIds: missing.map((r) => r.track.videoId), client: "YTMUSIC", parse: false })).data;
    const byId = new Map(collect(d, "playlistPanelVideoRenderer").map((v) => [v.videoId, v]));
    for (const { track: t } of missing) {
      const v = byId.get(t.videoId);
      if (!v) continue;
      t.duration = rawText(v.lengthText) || null;
      const al = (v.longBylineText?.runs || []).find((r) => String(r.navigationEndpoint?.browseEndpoint?.browseId || "").startsWith("MPREb"));
      if (al && !t.album) { t.album = al.text; t.albumId = al.navigationEndpoint.browseEndpoint.browseId; }
      if (rawExplicit(v.badges)) t.explicit = true;
    }
  }

  const rowsOf = (d) => collect(d, "musicResponsiveListItemRenderer").map(rawRow).filter(Boolean);

  /** What YouTube Music shows under its search field while typing: artists, songs and albums, and texts to search for. */
  async function hints(yt, input) {
    const d = (await yt.actions.execute("/music/get_search_suggestions", { input, client: "YTMUSIC", parse: false })).data;
    const rows = collect(d, "musicResponsiveListItemRenderer").map((x) => {
      const bid = x.navigationEndpoint?.browseEndpoint?.browseId || "";
      const [title, info] = (x.flexColumns || []).map((c) => rawText(c.musicResponsiveListItemFlexColumnRenderer?.text));
      if (bid.startsWith("UC") && title && /monthly|subscriber/i.test(info || "")) return { type: "artist", artistIds: [], coll: coll("artist", bid, title, "", last(x.thumbnail?.musicThumbnailRenderer?.thumbnail?.thumbnails)) };
      return rawRow(x);
    }).filter(Boolean);
    return { rows, texts: collect(d, "searchSuggestionRenderer").map((x) => rawText(x.suggestion)).filter(Boolean) };
  }
  /** Every word typed is in the name. */
  const covers = (q, name) => { const w = words(name), t = words(q); return t.length > 0 && (arabic(q) !== arabic(name) || t.every((x) => best(x, w) > 0)); };

  /** Search results without YouTube's search: what it suggests for the text, with the songs and albums of the artist it is about. */
  async function standIn(yt, q, videos) {
    const first = await hints(yt, q), rows = first.rows;
    const isArtist = (r) => r.type === "artist";
    const named = rows.find((r) => isArtist(r) && covers(q, r.coll.title))?.coll.id;
    const who = named ?? rows.find((r) => r.track)?.artistIds[0] ?? rows.find(isArtist)?.coll.id;
    const top = rows[0]?.coll && covers(q, rows[0].coll.title) ? rows[0] : null;
    const theirs = async () => {
      const page = await rawBrowse(yt, { browseId: who });
      const name = rawText(Object.values(page.header || {})[0]?.title), shelf = collect(page, "musicShelfRenderer")[0];
      const more = shelf?.bottomEndpoint?.browseEndpoint;
      let songs = rowsOf(shelf);
      if (more?.browseId) { const all = await rawBrowse(yt, { browseId: more.browseId, params: more.params }).then(rowsOf).catch(() => []); if (all.length) songs = all; }
      songs = songs.filter((r) => r.track).slice(0, named ? 30 : 15);
      for (const r of songs) if (!r.track.artists.length && name) { r.track.artists = [name]; r.track.artistIds = r.artistIds = [who]; }
      const albums = !named ? [] : collect(page, "musicCarouselShelfRenderer").filter((s) => /^albums/i.test(rawText(s.header?.musicCarouselShelfBasicHeaderRenderer?.title)))
        .flatMap((s) => collect(s, "musicTwoRowItemRenderer")).filter((x) => String(x.navigationEndpoint?.browseEndpoint?.browseId).startsWith("MPREb"))
        .map((x) => coll("album", x.navigationEndpoint.browseEndpoint.browseId, rawText(x.title), rawText(x.subtitle).split(" • ").filter((p) => !/^album$/i.test(p)).join(" · "), last(x.thumbnailRenderer?.musicThumbnailRenderer?.thumbnail?.thumbnails), rawExplicit(x.subtitleBadges)));
      return { songs, albums };
    };
    const soon = (job, none) => Promise.race([job.catch(() => none), new Promise((go) => setTimeout(() => go(none), 2000))]);
    const [page, others] = await Promise.all([
      who ? soon(theirs(), null) : null,
      Promise.all(first.texts.filter((t) => fold(t) !== fold(q)).slice(0, 4).map((t) => soon(hints(yt, t).then((h) => h.rows), []))),
    ]);
    const out = await arrange(yt, q, { top, mixed: rows.concat(...others), songs: page?.songs ?? [], clips: [], videos });
    out.albums = dedupe(out.albums.concat(page?.albums ?? []), "id").slice(0, 12);
    if (!out.songs.length && !out.artists.length && !out.albums.length) throw new Error("nothing suggested");
    out.partial = true;
    return Object.defineProperty(out, PARTIAL, { value: true });
  }

  /**
   * Everything for the search page. YouTube's search is asked first; when it is slow or refuses, `standIn` answers, so there
   * are always results. When both are on their way the real answer is given a moment longer, as it knows more.
   */
  H.find = async ({ q, videos = true, loc }) => cached(`find:${fold(q)}:${videos}:${loc}`, 10 * 60e3, async () => {
    const yt = await getYT(loc, "search"), pause = (ms) => new Promise((go) => setTimeout(go, ms));
    let over = false;
    const real = searched(yt, q, videos, loc);
    real.then(() => { over = true; }, () => {});
    const stood = (async () => {
      if (!rest.resting) await Promise.race([pause(STAND_IN_AFTER), real.catch(() => {})]);
      if (over) return null;
      const r = await standIn(yt, q, videos);
      await Promise.race([pause(rest.resting ? 0 : 1200), real.catch(() => {})]);
      return r;
    })();
    return Promise.race([real, stood.then((r) => r ?? real)]).catch(() => real.catch((why) => stood.then((r) => { if (r) return r; throw why; }, () => { throw why; })));
  });

  async function searched(yt, q, videos, loc) {
    const jobs = await Promise.allSettled([rawSearch(yt, q), rawSearch(yt, q, PARAMS.songs), videos && !rest.resting ? rawSearch(yt, q, PARAMS.videos) : null]);
    if (jobs.every((j) => j.status === "rejected" || !j.value)) throw jobs[1].reason || jobs[0].reason;
    const [mixedData, songData, videoData] = jobs.map((j) => (j.status === "fulfilled" ? j.value : null));
    const top = mixedData ? topCard(mixedData) : null;
    const mixed = mixedData ? rowsOf(mixedData) : [];
    const out = await arrange(yt, q, { top, mixed, songs: songData ? rowsOf(songData) : [], clips: videoData ? rowsOf(videoData) : [], videos });
    if (!out.artists.length) out.artists = (await H.artistsSearch({ q, loc, lane: "search" }).catch(() => [])).slice(0, 10);
    if (jobs.some((j) => j.status === "rejected")) Object.defineProperty(out, PARTIAL, { value: true });
    return out;
  }

  /** The rows that were found, as one page: songs in order, and the artists, albums and playlists among them. */
  async function arrange(yt, q, { top, mixed, songs: songRows, clips, videos }) {
    if (top?.coll?.kind === "artist") for (const r of mixed) if (r.track && !r.track.artists.length) { r.track.artists = [top.coll.title]; r.artistIds.push(top.coll.id); }

    const rows = new Map();
    const add = (list) => list.filter((r) => r.track).forEach((r, pos) => {
      const had = rows.get(r.track.videoId);
      if (!had) { rows.set(r.track.videoId, { ...r, pos }); return; }
      had.pos = Math.min(had.pos, pos); had.plays = Math.max(had.plays, r.plays);
      for (const k of ["duration", "album", "albumId", "explicit"]) had.track[k] ??= r.track[k];
    });
    add(songRows);
    if (top?.track) add([top]);
    add(mixed);
    add(clips.slice(0, 10));

    let list = [...rows.values()].filter((r) => r.track.artists.length);
    if (!videos) list = list.filter((r) => !r.track.video || r.track.videoId === top?.track?.videoId);
    const ranked = rankTracks(q, list, top);
    // a music video is left out when its song is in the list as well
    const songs = ranked.filter((r) => !r.track.video || !ranked.some((o) => !o.track.video && sameSong(o.track, r.track))).slice(0, 40);
    await Promise.race([fillIn(yt, songs).catch(() => {}), new Promise((go) => setTimeout(go, 2000))]);

    const kind = (k) => dedupe([top, ...mixed].filter((r) => r?.coll?.kind === k).map((r) => r.coll), "id");
    const close = (c) => words(q).some((w) => best(w, words(c.title)));
    let artists = kind("artist");
    // the artist behind the best song belongs here too, ahead of strangers who share a word of the name
    const weight = (c) => (c.id === top?.coll?.id ? 3 : songs[0]?.artistIds.includes(c.id) ? 2 : close(c) ? 1 : 0);
    artists = artists.map((c, i) => ({ c, i })).sort((a, b) => weight(b.c) - weight(a.c) || a.i - b.i).map((x) => x.c);
    return { top: top?.coll ?? null, songs: songs.map((r) => r.track), artists: artists.slice(0, 10), albums: kind("album").slice(0, 12), playlists: kind("playlist").slice(0, 10) };
  }

  /** A genre / mood / style by name: its songs and playlists, found with two searches (for the Mix tab). */
  H.genre = async ({ q, loc }) => cached(`genre:${q.toLowerCase()}:${loc}`, 20 * 60e3, async () => {
    const yt = await getYT(loc);
    const [songs, found] = await Promise.all([
      H.search({ q, filter: "songs", limit: 25, loc }).catch(() => []),
      yt.music.search(q, { type: "playlist" }).then(flatSearch).catch(() => []),
    ]);
    const playlists = dedupe(found.filter((i) => i.item_type === "playlist" && i.id)
      .map((i) => coll("playlist", stripVL(i.id), T(i.title), T(i.author?.name ?? i.author), last(i.thumbnails))), "id").slice(0, 16);
    return { songs, playlists };
  });

  /**
   * The "song" version of a music video, as YouTube Music itself plays it: the album art and clean title instead of the
   * video's thumbnail. Found by searching songs and matching the title, an artist and the length. null when none matches.
   */
  const swaps = (() => { try { return new Map(JSON.parse(store?.get("swaps") || "[]")); } catch { return new Map(); } })();
  let savingSwaps = null;
  function keepSwap(id, song) {
    swaps.delete(id);
    swaps.set(id, song);
    while (swaps.size > 800) swaps.delete(swaps.keys().next().value);
    if (store) savingSwaps ??= setTimeout(() => { savingSwaps = null; try { store.set("swaps", JSON.stringify([...swaps])); } catch { /* no room: looked up again next time */ } }, 1500);
  }
  H.counterpart = async (o) => {
    if (swaps.has(o.id)) return swaps.get(o.id);
    const song = await findCounterpart(o);
    keepSwap(o.id, song);
    return song;
  };
  const findCounterpart = ({ id, title = "", artist = "", dur = "", loc, lane = "main" }) => cached(`cp:${id}`, 24 * 3600e3, async () => {
    const clean = (x) => String(x).replace(/[\(\[][^\)\]]*(official|video|audio|lyric|visuali[sz]er|music video|hd|4k)[^\)\]]*[\)\]]/gi, " ").replace(/\s*[|\-–]\s*(official.*|lyric.*|video.*)$/i, "").replace(/\s+/g, " ").trim();
    const norm = (x) => clean(x).toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
    const secs = (d) => { const m = /^(?:(\d+):)?(\d+):(\d{2})$/.exec(String(d || "")); return m ? Number(m[1] || 0) * 3600 + Number(m[2]) * 60 + Number(m[3]) : Number(d) || 0; };
    const want = norm(title), wa = norm(String(artist).split(",")[0]), wd = secs(dur);
    if (!want) return null;
    const found = await H.search({ q: `${clean(title)} ${String(artist).split(",")[0]}`.trim(), filter: "songs", limit: 6, loc, lane });
    let best = null, top = 0;
    for (const t of found) {
      const nt = norm(t.title);
      const titleScore = nt === want ? 3 : nt && (nt.includes(want) || want.includes(nt)) ? 1 : 0;
      const artistFits = t.artists.some((a) => { const na = norm(a); return na && wa && (na.includes(wa) || wa.includes(na)); });
      if (wa && !artistFits) continue;                       // a cover can share the title and the length
      const score = titleScore
        + (artistFits ? 2 : 0)
        + (wd && t.duration && Math.abs(secs(t.duration) - wd) <= 6 ? 2 : 0);
      // Artist + length alone is not enough: two different songs by one artist can share both,
      // which made some chosen videos silently turn into another song.
      if (titleScore > 0 && score > top) { top = score; best = t; }
    }
    return top >= 4 ? best : null;
  });

  H.suggest = async ({ q, loc }) => {
    const yt = await getYT(loc, "search");
    const s = await yt.music.getSearchSuggestions(q);
    return s.flatMap((sec) => (sec.contents || []).map((c) => T(c.suggestion))).filter(Boolean).slice(0, 8);
  };

  H.radio = async ({ id, limit = 25, loc }) => {
    const yt = await getYT(loc);
    let panel = await yt.music.getUpNext(id);
    let list = dedupe((panel.contents || []).map(trackFromPanel).filter(Boolean), "videoId");
    if (list[0]?.video && list[0].videoId === id) {        // started from a music video: radio from its song version instead, so the queue is songs
      const c = await H.counterpart({ id, title: list[0].title, artist: list[0].artists.join(", "), dur: list[0].duration, loc }).catch(() => null);
      if (c) { try { panel = await yt.music.getUpNext(c.videoId); list = dedupe((panel.contents || []).map(trackFromPanel).filter(Boolean), "videoId"); } catch { /* keep the video radio */ } }
    }
    return await songify(list.slice(0, Math.max(limit, 50)), loc, 8);
  };

  /** Swap music videos in a list for their YouTube Music song versions (album art, clean titles). Songs are swapped again when they are
   *  played, so a long list only has its first rows looked up. */
  async function songify(tracks, loc, most = 30) {
    let left = most;
    const out = new Array(tracks.length);
    let i = 0;
    const worker = async () => {
      while (i < tracks.length) {
        const k = i++, t = tracks[k];
        if (!t.video || (!swaps.has(t.videoId) && left-- <= 0)) { out[k] = t; continue; }
        const c = await H.counterpart({ id: t.videoId, title: t.title, artist: t.artists.join(", "), dur: t.duration, loc, lane: "swap" }).catch(() => null);
        out[k] = c ? { ...c, swapped: true } : t;
      }
    };
    await Promise.all([worker(), worker(), worker()]);
    return dedupe(out, "videoId");
  }
  /** Songs only, when enough of them are left (a video with no song version is dropped from these shelves). */
  const songsOnly = (list) => { const s = list.filter((t) => !t.video); return s.length >= 8 ? s : list; };

  /** "Quick picks": the Explore page's Trending list (songs and videos with ids). */
  H.home = async ({ loc }) => cached(`home:${loc}`, 30 * 60e3, async () => {
    if (!loc) {                                              // Global content: the worldwide chart, as songs
      const top = await H.trending({ country: "ZZ", loc }).catch(() => []);
      if (top.length >= 8) return [{ title: "Quick picks", items: top.slice(0, 20) }];
    }
    const yt = await getYT(loc);
    const ex = await yt.music.getExplore();
    const pick = (title) => (ex.sections || []).find((s) => T(s.header?.title) === title);
    const items = [...(pick("Trending")?.contents || []), ...(pick("New music videos")?.contents || [])]
      .map((it) => trackFromList(it)).filter(Boolean);
    const tracks = songsOnly(await songify(dedupe(items, "videoId").slice(0, 24), loc)).slice(0, 20);
    return tracks.length ? [{ title: "Quick picks", items: tracks }] : [];
  });

  H.countries = async () => COUNTRIES.slice();

  async function chartsRaw(country, loc) {
    return cached(`chartsraw:${country}:${loc}`, 30 * 60e3, async () => {
      const yt = await getYT(loc || (country !== "ZZ" ? country : ""));
      const body = { browseId: "FEmusic_charts" };
      body.formData = { selectedValues: [country || "ZZ"] };
      return rawBrowse(yt, body);
    });
  }
  H.charts = async ({ country = "ZZ", loc }) => {
    const data = await chartsRaw(country, loc);
    const shelves = collect(data, "musicCarouselShelfRenderer");
    const titleOf = (s) => rawText(s.header?.musicCarouselShelfBasicHeaderRenderer?.title);
    const videoShelf = shelves.find((s) => /video charts/i.test(titleOf(s))) || shelves.find((s) => collect(s, "musicTwoRowItemRenderer").length);
    const playlists = collect(videoShelf, "musicTwoRowItemRenderer").map((x) => {
      const id = x.navigationEndpoint?.browseEndpoint?.browseId;
      return id ? coll("playlist", stripVL(id), rawText(x.title), "Chart", last(x.thumbnailRenderer?.musicThumbnailRenderer?.thumbnail?.thumbnails)) : null;
    }).filter(Boolean);
    const artistShelf = shelves.find((s) => /top artists/i.test(titleOf(s)));
    const artists = collect(artistShelf, "musicResponsiveListItemRenderer").map((x) => {
      const id = x.navigationEndpoint?.browseEndpoint?.browseId;
      const cols = x.flexColumns || [];
      const col = (i) => rawText(cols[i]?.musicResponsiveListItemFlexColumnRenderer?.text);
      return id?.startsWith("UC") ? coll("artist", id, col(0), col(1).replace(/\s*subscribers?$/i, ""), last(x.thumbnail?.musicThumbnailRenderer?.thumbnail?.thumbnails)) : null;
    }).filter(Boolean);
    return { playlists, artists };
  };

  H.trending = async ({ country = "IN", loc }) => cached(`trending:${country}`, 30 * 60e3, async () => {
    const { playlists } = await H.charts({ country, loc });
    for (const p of playlists.slice(0, 2)) {
      try { const pg = await H.playlist({ id: p.id, loc }); if (pg.tracks.length) return songsOnly(await songify(pg.tracks.slice(0, 30), loc)).slice(0, 25); } catch {}
    }
    return [];
  });

  H.explore = async ({ loc }) => cached(`explore:${loc}`, 30 * 60e3, async () => {
    const yt = await getYT(loc);
    const [ex, moodData] = await Promise.all([yt.music.getExplore(), rawBrowse(yt, { browseId: "FEmusic_moods_and_genres" })]);
    const rel = (ex.sections || []).find((s) => /^New albums/i.test(T(s.header?.title)));
    const newReleases = (rel?.contents || []).map((it) => collFromTwoRow(it, "album")).filter(Boolean);
    const moods = collect(moodData, "gridRenderer").map((g) => ({
      section: rawText(g.header?.gridHeaderRenderer?.title),
      items: (g.items || []).map((i) => i.musicNavigationButtonRenderer).filter(Boolean).map((b) => ({
        title: rawText(b.buttonText), params: b.clickCommand?.browseEndpoint?.params,
      })).filter((m) => m.title && m.params),
    })).filter((s) => s.section && s.items.length);
    return { newReleases, moods };
  });

  H.mood = async ({ params, loc }) => cached(`mood:${params}:${loc}`, 30 * 60e3, async () => {
    const yt = await getYT(loc);
    const data = await rawBrowse(yt, { browseId: "FEmusic_moods_and_genres_category", params });
    const out = [];
    for (const x of collect(data, "musicTwoRowItemRenderer")) {
      const id = x.navigationEndpoint?.browseEndpoint?.browseId;
      if (id?.startsWith("VL")) out.push(coll("playlist", stripVL(id), rawText(x.title), "", last(x.thumbnailRenderer?.musicThumbnailRenderer?.thumbnail?.thumbnails)));
      if (out.length >= 40) break;
    }
    return out;
  });

  H.album = async ({ id, loc }) => {
    const yt = await getYT(loc);
    const a = await yt.music.getAlbum(id);
    const h = a.header, thumb = last(h?.thumbnail?.contents);
    const runs = h?.strapline_text_one?.runs || [];
    const artistRuns = runs.filter((r) => String(r.endpoint?.payload?.browseId || "").startsWith("UC"));
    const artists = (artistRuns.length ? artistRuns.map((r) => r.text) : [T(h?.strapline_text_one)]).filter(Boolean);
    const artistIds = artistRuns.map((r) => r.endpoint.payload.browseId);
    const year = (h?.subtitle?.runs || []).map((r) => r.text).find((t) => /^\d{4}$/.test(t));
    const title = T(h?.title);
    return {
      kind: "album", title, thumbnail: thumb, subtitle: artists.join(", "),
      meta: [year, ...T(h?.second_subtitle).split(" • ")].filter(Boolean).join(" · "),
      tracks: (a.contents || []).map((it) => trackFromList(it, { artists, artistIds, album: title, albumId: id, thumbnail: thumb })).filter(Boolean),
    };
  };

  H.playlist = async ({ id, loc }) => cached(`pl:${id}:${loc}`, 15 * 60e3, async () => {
    const yt = await getYT(loc);
    const p = await yt.music.getPlaylist(id);
    const h = p.header, thumb = last(h?.thumbnail?.contents);
    return {
      kind: "playlist", title: T(h?.title), thumbnail: thumb,
      subtitle: T(h?.strapline_text_one), meta: T(h?.second_subtitle).split(" • ")[0] || "",
      tracks: (p.contents || []).map((it) => trackFromList(it, { thumbnail: thumb })).filter(Boolean),
    };
  });

  /** The page of an artist known only by name ("name:Wegz"), for songs saved without one. Better none than a stranger's. */
  async function artistId(id, loc) {
    if (!String(id).startsWith("name:")) return id;
    const name = id.slice(5), want = fold(name), found = await H.artistsSearch({ q: name, loc });
    const near = (k) => k.length >= 4 && want.length >= 4 && (k.includes(want) || want.includes(k));
    const c = found.find((x) => fold(x.title) === want) || found.find((x) => near(fold(x.title)));
    if (!c) throw Object.assign(new Error(`No artist called ${name}`), { status: 404 });
    return c.id;
  }

  H.artist = async ({ id: asked, loc }) => {
    const id = await artistId(asked, loc);
    const yt = await getYT(loc);
    const a = await yt.music.getArtist(id);
    const h = a.header, name = T(h?.title), thumb = last(h?.thumbnail?.contents);
    const sec = (re) => (a.sections || []).find((s) => re.test(T(s.header?.title ?? s.title)));
    const songs = (sec(/top songs/i)?.contents || []).map((it) => trackFromList(it, { artists: [name], artistIds: [id], thumbnail: thumb })).filter(Boolean);
    const shelf = (re) => (sec(re)?.contents || []).map((it) => collFromTwoRow(it, "album")).filter(Boolean);
    return { kind: "artist", id, title: name, thumbnail: thumb, subtitle: "", meta: "", tracks: songs, albums: shelf(/^albums$/i), singles: shelf(/^singles/i), radioVideoId: songs[0]?.videoId ?? null };
  };

  /**
   * Everything an artist has released. The artist page itself only carries the first ten albums and ten singles; the rest
   * are behind each shelf's "More" button. An album search by name adds releases credited to the same artist id that
   * YouTube leaves off the page.
   */
  H.discography = async ({ id: asked, loc }) => cached(`disco:${asked}:${loc}`, 30 * 60e3, async () => {
    const id = await artistId(asked, loc);
    const yt = await getYT(loc);
    const page = await rawBrowse(yt, { browseId: id });
    const name = rawText(collect(page.header, "title")[0]);
    const shelves = collect(page, "musicCarouselShelfRenderer").map((s) => ({ head: s.header?.musicCarouselShelfBasicHeaderRenderer, s }));
    const release = (x) => {
      const bid = x.navigationEndpoint?.browseEndpoint?.browseId;
      if (!bid?.startsWith("MPREb")) return null;
      const parts = rawText(x.subtitle).split(" • ").map((p) => p.trim()).filter(Boolean);
      return { type: parts.find((p) => /^(album|single|ep)$/i.test(p))?.toLowerCase() || "", c: coll("album", bid, rawText(x.title), parts.filter((p) => !/^album$/i.test(p)).join(" · "), last(x.thumbnailRenderer?.musicThumbnailRenderer?.thumbnail?.thumbnails), rawExplicit(x.subtitleBadges)) };
    };
    async function whole(re) {
      const sh = shelves.find((x) => re.test(rawText(x.head?.title)));
      if (!sh) return [];
      const first = collect(sh.s, "musicTwoRowItemRenderer").map(release).filter(Boolean);
      const more = sh.head?.moreContentButton?.buttonRenderer?.navigationEndpoint?.browseEndpoint;
      if (!more?.browseId) return first;
      try {
        const all = collect(await rawBrowse(yt, { browseId: more.browseId, params: more.params }), "musicTwoRowItemRenderer").map(release).filter(Boolean);
        return all.length >= first.length ? all : first.concat(all);
      } catch { return first; }
    }
    const searched = async () => {
      const found = collect(await rawSearch(yt, name, PARAMS.albums), "musicResponsiveListItemRenderer");
      return found.map(rawRow).filter((r) => r?.coll?.kind === "album" && r.artistIds.includes(id))
        .map((r) => ({ type: r.type, c: { ...r.coll, subtitle: [r.type === "album" ? "" : r.type === "ep" ? "EP" : "Single", r.year].filter(Boolean).join(" · ") } }));
    };
    // the full "Top songs" list names the album of every song
    const fromSongs = async () => {
      const more = collect(page, "musicShelfRenderer")[0]?.bottomEndpoint?.browseEndpoint;
      if (!more?.browseId) return [];
      const rows = collect(await rawBrowse(yt, { browseId: more.browseId, params: more.params }), "musicResponsiveListItemRenderer");
      return rows.map((x) => {
        const runs = (x.flexColumns || []).map((c) => c.musicResponsiveListItemFlexColumnRenderer?.text?.runs || []), to = (r) => String(r?.navigationEndpoint?.browseEndpoint?.browseId || "");
        const album = runs.flat().find((r) => to(r).startsWith("MPREb")), by = runs.flat().find((r) => to(r).startsWith("UC"));
        if (!album || to(by) !== id) return null;
        const single = bareTitle(album.text) === bareTitle(rawText(x.flexColumns[0].musicResponsiveListItemFlexColumnRenderer?.text));
        return { type: single ? "single" : "album", c: coll("album", to(album), album.text, single ? "Single" : "", last(x.thumbnail?.musicThumbnailRenderer?.thumbnail?.thumbnails)) };
      }).filter(Boolean);
    };
    const [a, s, found, linked] = await Promise.all([whole(/^albums$/i), whole(/^singles/i), searched().catch(() => []), fromSongs().catch(() => [])]);
    const plain = (r) => fold(r.c.title.replace(/[\(\[]feat[^\)\]]*[\)\]]/gi, " "));
    const known = new Set([...a, ...s, ...found].map(plain));
    const extra = found.concat(linked.filter((r) => !known.has(plain(r)) && known.add(plain(r))));
    const year = (r) => Number(/\b(19|20)\d{2}\b/.exec(r.c.subtitle)?.[0]) || 0;
    const seen = new Set([...a, ...s].map((r) => r.c.id)), names = new Set([...a, ...s].map((r) => fold(r.c.title) + year(r)));
    const late = extra.filter((r) => !seen.has(r.c.id) && !names.has(fold(r.c.title) + year(r)));
    const tidy = (list, add) => {
      const all = add.length ? list.concat(add).map((r, i) => ({ r, i })).sort((x, y) => year(y.r) - year(x.r) || x.i - y.i).map((x) => x.r) : list;
      return dedupe(all.map((r) => r.c), "id");
    };
    return { albums: tidy(a, late.filter((r) => r.type === "album")), singles: tidy(s, late.filter((r) => r.type !== "album")) };
  });

  H.artistsSearch = async ({ q, loc, lane = "photos" }) => cached(`artists:${fold(q)}:${loc}`, 6 * 3600e3, async () => {
    const yt = await getYT(loc, lane);
    try {
      const res = await yt.music.search(q, { type: "artist" });
      return flatSearch(res).filter((it) => it.item_type === "artist" && it.id).slice(0, 15)
        .map((it) => coll("artist", it.id, T(it.name), "", last(it.thumbnails)));
    } catch (why) {
      const list = dedupe((await hints(yt, q).catch(() => ({ rows: [] }))).rows.filter((r) => r.type === "artist").map((r) => r.coll), "id");
      if (!list.length) throw why;
      return Object.defineProperty(list, PARTIAL, { value: true });
    }
  });

  /** Songs from the user's picked artists and languages, interleaved. */
  H.mix = async ({ artists = "", langs = "", loc }) => {
    const aids = artists.split(",").filter(Boolean).slice(0, 6), lgs = langs.split(",").filter(Boolean).slice(0, 3);
    return cached(`mix:${aids.sort()}:${lgs.sort()}:${loc}`, 20 * 60e3, async () => {
      const jobs = [
        ...aids.map(async (id) => {
          const pg = await H.artist({ id, loc });
          let out = pg.tracks.slice();
          if (pg.radioVideoId) { try { out = out.concat((await H.radio({ id: pg.radioVideoId, limit: 15, loc })).slice(0, 15)); } catch {} }
          return out;
        }),
        ...lgs.map((l) => H.search({ q: `new ${l} songs`, filter: "songs", limit: 20, loc })),
      ];
      const lists = (await Promise.allSettled(jobs)).filter((r) => r.status === "fulfilled").map((r) => r.value);
      const seen = new Set(), out = [];
      for (let i = 0; i < Math.max(0, ...lists.map((l) => l.length)); i++) {
        for (const l of lists) if (i < l.length && !seen.has(l[i].videoId)) { seen.add(l[i].videoId); out.push(l[i]); }
      }
      const head = out.slice(0, 6), tail = out.slice(6);
      for (let i = tail.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1)); [tail[i], tail[j]] = [tail[j], tail[i]]; }
      return head.concat(tail).slice(0, 40);
    });
  };

  /** Lyrics: time-synced when the song has them (the Android Music client exposes the timings), otherwise plain text. */
  /** "[01:23.45] line" text to [{text, start, end}], each line ending where the next begins. */
  const parseLrc = (text, duration = 0) => {
    const rows = [];
    for (const raw of String(text || "").split(/\r?\n/)) {
      const m = /^\s*((?:\[\d+:\d+(?:\.\d+)?\])+)\s*(.*)$/.exec(raw);
      if (!m) continue;
      for (const t of m[1].matchAll(/\[(\d+):(\d+(?:\.\d+)?)\]/g)) rows.push([Number(t[1]) * 60 + Number(t[2]), m[2].trim()]);
    }
    rows.sort((a, b) => a[0] - b[0]);
    return rows.map(([start, line], i) => ({ text: line, start, end: i + 1 < rows.length ? rows[i + 1][0] : duration || start + 5 })).filter((l) => l.text);
  };
  /** Fallback lyrics from LRCLIB (free, community): synced when it has them, otherwise plain. */
  async function lrclib({ title, artist, dur }) {
    if (!title) return null;
    try {
      const get = async (url) => { const r = await doFetch(url, { headers: { "user-agent": "Pulse/1 (personal app)" } }); return r.ok ? r.json() : null; };
      const q = new URLSearchParams({ track_name: title, artist_name: artist || "" });
      if (dur) q.set("duration", String(Math.round(dur)));
      // community entries can be junk (a one-line test record, say), so only accept real-looking lyrics
      const good = (x) => x && ((x.syncedLyrics && parseLrc(x.syncedLyrics).length >= 3) || (x.plainLyrics || "").length >= 40);
      let j = await get(`https://lrclib.net/api/get?${q}`);
      if (!good(j)) {
        const arr = ((await get(`https://lrclib.net/api/search?q=${encodeURIComponent(`${title} ${artist || ""}`.trim())}`)) || []).filter(good);
        const near = (x) => !dur || !x.duration || Math.abs(x.duration - dur) <= 6;
        j = arr.find((x) => x.syncedLyrics && near(x)) || arr.find((x) => x.syncedLyrics) || arr[0] || null;
      }
      if (!j) return null;
      if (j.syncedLyrics) {
        const lines = parseLrc(j.syncedLyrics, j.duration || 0);
        if (lines.length >= 3) return { lyrics: lines.map((l) => l.text).join("\n"), lines, source: "Lyrics from LRCLIB", hasTimestamps: true };
      }
      if ((j.plainLyrics || "").length >= 40) return { lyrics: j.plainLyrics, lines: null, source: "Lyrics from LRCLIB", hasTimestamps: false };
    } catch { /* offline or blocked: no fallback */ }
    return null;
  }

  H.lyrics = async ({ id, loc, title = "", artist = "", dur = 0 }) => {
    const yt = await getYT(loc);
    try {
      const next = (await yt.actions.execute("/next", { videoId: id, client: "YTMUSIC", parse: false })).data;
      const tab = collect(next, "tabRenderer").find((t) =>
        t.endpoint?.browseEndpoint?.browseEndpointContextSupportedConfigs?.browseEndpointContextMusicConfig?.pageType === "MUSIC_PAGE_TYPE_TRACK_LYRICS");
      const browseId = tab?.endpoint?.browseEndpoint?.browseId;
      if (browseId) {
        // the timings only come from the Android Music client; the library's own config for it is rejected, so send the request directly
        const res = await doFetch("https://music.youtube.com/youtubei/v1/browse?alt=json", {
          method: "POST",
          headers: { "content-type": "application/json", origin: "https://music.youtube.com", "user-agent": "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/130.0 Mobile Safari/537.36" },
          body: JSON.stringify({ context: { client: { clientName: "ANDROID_MUSIC", clientVersion: "7.21.50", hl: "en", gl: (loc || "US").toUpperCase() }, user: {} }, browseId }),
        });
        const page = await res.json();
        const data = collect(page, "timedLyricsModel")[0]?.lyricsData;
        const raw = data?.timedLyricsData;
        if (raw?.length && raw.every((l) => l.cueRange)) {
          const lines = raw.map((l) => ({ text: l.lyricLine, start: Number(l.cueRange.startTimeMilliseconds) / 1000, end: Number(l.cueRange.endTimeMilliseconds) / 1000 }));
          return { lyrics: lines.map((l) => l.text).join("\n"), lines, source: data.sourceMessage || null, hasTimestamps: true };
        }
      }
    } catch { /* fall back to LRCLIB, then to plain lyrics */ }
    const lr = await lrclib({ title, artist, dur });
    if (lr?.hasTimestamps) return lr;                          // synced lines beat plain text
    let text = "", footer = null;
    try { const l = await yt.music.getLyrics(id); text = T(l?.description); footer = T(l?.footer) || null; } catch { /* none */ }
    if (text) return { lyrics: text, lines: null, source: footer, hasTimestamps: false };
    if (lr) return lr;
    const e = new Error("no lyrics"); e.status = 404; throw e;
  };

  /* ---------- the signed-in account (all of these need Settings → Account → Sign in) ---------- */
  H.account = async () => {
    if (!authStore.get()) return { signedIn: false };
    try {
      const info = await (await getSignedYT("")).account.getInfo(), c = info.contents;
      return { signedIn: true, name: T(c?.account_name), handle: T(c?.channel_handle), photo: c?.account_photo?.[0]?.url || null };
    } catch (e) { return { signedIn: true, error: String(e?.message || e).slice(0, 140) }; }
  };

  /** YouTube Music's own, personalised Home: shelves of songs or of albums / playlists. */
  H.ytHome = async () => cached("ythome", 10 * 60e3, async () => {
    const feed = await (await getSignedYT("")).music.getHomeFeed(), out = [];
    for (const s of feed.sections || []) {
      const title = T(s.header?.title), items = s.contents || [];
      const tracks = items.filter((it) => it.type === "MusicResponsiveListItem" && ["song", "video"].includes(it.item_type)).map((it) => trackFromList(it)).filter(Boolean);
      if (tracks.length >= 3) { out.push({ title, kind: "tracks", items: tracks }); continue; }
      const colls = items.filter((it) => it.type === "MusicTwoRowItem").map((it) => collFromTwoRow(it)).filter(Boolean);
      if (colls.length >= 2) out.push({ title, kind: "colls", items: colls });
    }
    return out;
  });

  /** The account's liked songs ("Liked music" on YouTube Music), shaped like a playlist page. */
  H.liked = async () => cached("liked", 5 * 60e3, async () => {
    const p = await (await getSignedYT("")).music.getPlaylist("LM");
    const thumb = last(p.header?.thumbnail?.contents);
    return { kind: "playlist", title: "Liked music", thumbnail: thumb, subtitle: "YouTube Music", meta: "", tracks: (p.contents || []).map((it) => trackFromList(it, { thumbnail: thumb })).filter(Boolean) };
  });

  /** Starts Google's device sign-in: resolves with the code to type at google.com/device, and `done` settles when approved. */
  async function startSignIn() {
    const yt = await Innertube.create({ fetch: doFetch, lang: "en", retrieve_player: false });
    return new Promise((resolve, reject) => {
      const done = new Promise((ok, no) => {
        yt.session.on("auth", ({ credentials }) => { authStore.set(credentials); signedSessions.clear(); cache.delete("ythome"); cache.delete("liked"); ok(); });
        yt.session.on("auth-error", (e) => no(e));
      });
      done.catch(() => {});                                  // the caller handles it; avoid an unhandled rejection if nobody does
      yt.session.on("auth-pending", (d) => resolve({ url: d.verification_url, code: d.user_code, expiresIn: d.expires_in, done }));
      yt.session.signIn().catch(reject);
    });
  }
  async function signOut() {
    const creds = authStore.get();
    authStore.set(null); signedSessions.clear(); cache.delete("ythome"); cache.delete("liked");
    if (creds?.access_token) { try { await doFetch(`https://www.youtube.com/o/oauth2/revoke?token=${encodeURIComponent(creds.access_token)}`, { method: "POST" }); } catch { /* the tokens are gone locally either way */ } }
  }

  /* ---------- the router: same paths as the server ---------- */
  async function handle(path) {
    const u = new URL(path, "http://engine.local");
    const p = u.searchParams, seg = u.pathname.split("/").filter(Boolean);   // ["api", "search"]
    const loc = p.get("loc") || "";
    if (seg[0] !== "api") throw Object.assign(new Error("unsupported path " + u.pathname), { status: 404 });
    const [, name] = seg, arg = seg[2] == null ? undefined : decodeURIComponent(seg[2]);
    switch (name) {
      case "search": return H.search({ q: p.get("q") || "", filter: p.get("filter") || "songs", limit: Number(p.get("limit")) || 40, loc });
      case "find": return H.find({ q: p.get("q") || "", videos: p.get("videos") !== "0", loc });
      case "discography": return H.discography({ id: arg, loc });
      case "suggest": return H.suggest({ q: p.get("q") || "", loc });
      case "genre": return H.genre({ q: p.get("q") || "", loc });
      case "counterpart": return H.counterpart({ id: arg, title: p.get("title") || "", artist: p.get("artist") || "", dur: p.get("dur") || "", loc });
      case "radio": return H.radio({ id: arg, limit: Number(p.get("limit")) || 25, loc });
      case "home": return H.home({ loc });
      case "trending": return H.trending({ country: p.get("country") || "IN", loc });
      case "explore": return H.explore({ loc });
      case "charts": return H.charts({ country: p.get("country") || "ZZ", loc });
      case "mood": return H.mood({ params: p.get("params") || "", loc });
      case "album": return H.album({ id: arg, loc });
      case "playlist": return H.playlist({ id: arg, loc });
      case "artist": return H.artist({ id: arg, loc });
      case "artists": if (arg === "search") return H.artistsSearch({ q: p.get("q") || "", loc }); break;
      case "mix": return H.mix({ artists: p.get("artists") || "", langs: p.get("langs") || "", loc });
      case "countries": return H.countries();
      case "account": return H.account();
      case "ythome": return H.ytHome();
      case "liked": return H.liked();
      case "lyrics": return H.lyrics({ id: arg, loc, title: p.get("title") || "", artist: p.get("artist") || "", dur: Number(p.get("dur")) || 0 });
    }
    throw Object.assign(new Error("unsupported endpoint " + u.pathname), { status: 404 });
  }

  /* ---------- audio: a direct, phone-bound stream address ---------- */
  const streams = new Map();
  const aacFormats = (info) => (info.streaming_data?.adaptive_formats || [])
    .filter((f) => f.has_audio && !f.has_video && /audio\/mp4/.test(f.mime_type || "") && f.bitrate)
    .sort((a, b) => a.bitrate - b.bitrate);
  // VISIONOS returns full-length plain addresses with no signature or token (checked: any range, open-ended, seeks).
  // IOS and ANDROID_VR also return plain addresses but only serve the first ~1 MiB (about a minute) without a
  // proof-of-origin token, so they are a degraded last resort.
  // Each address is checked with a tiny range request before it is handed out: googlevideo sometimes answers 403 for a
  // fresh address (it is tied to the session and network it was issued to). When VISIONOS is refused, it is retried
  // once with a brand-new session before falling back to the degraded clients. fresh >= 2 also starts a new session.
  // (Signed-in tokens are not tried here: YouTube answers HTTP 400 when the TV sign-in tokens are used with these clients.)
  // The check reads the first bytes AND the last ones: the degraded clients serve the start and then refuse everything
  // past ~1 MiB, so a start-only check handed out addresses that died a minute in (or when downloading). A refused
  // VISIONOS address is retried with a brand-new session twice, a moment apart, before the degraded clients are tried.
  const ATTEMPTS = [["VISIONOS", "anon"], ["VISIONOS", "renew"], ["VISIONOS", "renew"], ["IOS", "anon"], ["ANDROID_VR", "anon"]];
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  async function serves(url, size) {
    // Start and end checks are independent; run them together so a healthy address is validated in one
    // network round trip instead of two serial ones. The end check catches degraded clients that only serve ~1 MiB.
    const end = size > 1200000 ? probe(url, size - 2, size - 1) : Promise.resolve(200);
    const [st, endSt] = await Promise.all([probe(url, 0, 1), end]);
    if (st !== 200 && st !== 206) return st;
    return endSt;
  }
  const pending = new Map();                                  // lookups under way, so tapping a song that is being warmed up joins in
  /**
   * quick: hand out VISIONOS's address without checking it first. The player finds out just as fast whether it works, and
   * a healthy address (nearly always) starts one round of connections sooner. Call again with fresh = 1 when it is refused.
   */
  function resolveStream(id, quality = "high", fresh = false, quick = false) {
    const key = `${id}:${quality}:${quick}`;
    if (!fresh && pending.has(key)) return pending.get(key);
    const job = findStream(id, quality, fresh, quick);
    if (fresh) return job;
    pending.set(key, job);
    const done = () => pending.delete(key);
    job.then(done, done);
    return job;
  }
  /** Addresses belong to the network they were issued on; forget them when the phone changes network. */
  const forgetStreams = () => streams.clear();
  /** Opens the sessions ahead of the first search and the first song. */
  const warm = async (loc) => { await Promise.all([getYT(""), getYT(loc), getYT(loc, "search")]); };
  async function findStream(id, quality, fresh, quick) {
    const key = `${id}:${quality}`, hit = streams.get(key);
    if (!fresh && hit && hit.expires > now() + 60e3 && (quick || !hit.unchecked)) return hit;
    streams.delete(key);
    if (fresh >= 2) sessions.delete("");
    let lastErr = null, refused = false;
    const errs = [];
    let renewals = 0;
    for (const [client, mode] of ATTEMPTS) {
      if (mode === "renew" && !refused) continue;            // only retry with a new session when the first address was refused
      if (mode === "auth" && !authStore.get()) continue;
      const renew = mode === "renew";
      try {
        if (renew) { sessions.delete(""); if (renewals++) await sleep(1500); }
        const yt = mode === "auth" ? await getSignedYT("") : await getYT("");
        const info = await yt.getBasicInfo(id, { client });
        const status = info.playability_status?.status;
        const tag = mode === "auth" ? `${client} (signed in)` : client;
        if (status && status !== "OK") { lastErr = new Error(`${tag}: ${status} ${String(info.playability_status?.reason || "").slice(0, 50)}`); errs.push(lastErr.message); continue; }
        const fmts = aacFormats(info);
        if (!fmts.length) { lastErr = new Error(`${tag}: no AAC audio formats`); errs.push(lastErr.message); continue; }
        const pick = quality === "low" ? fmts[0] : fmts[fmts.length - 1];
        const url = pick.url || (await pick.decipher?.(yt.session.player));
        if (!url) { lastErr = new Error(`${tag}: no direct url`); errs.push(lastErr.message); continue; }
        const q = new URL(url).searchParams, exp = Number(q.get("expire"));
        const unchecked = quick && client === "VISIONOS";
        if (probe && !unchecked) {
          const st = await serves(url, Number(pick.content_length) || 0);
          if (st !== 200 && st !== 206) {
            if (client === "VISIONOS") refused = true;
            const ip = String(q.get("ip") || "").slice(0, 24);
            lastErr = new Error(`${tag}${renew ? " (new session)" : ""}: audio ${st}${ip ? ", address for " + ip : ""}`);
            errs.push(lastErr.message); continue;
          }
        }
        const out = { url, expires: exp ? exp * 1000 : now() + 3600e3, mime: "audio/mp4", itag: pick.itag, bitrate: pick.bitrate, approxMs: Number(pick.approx_duration_ms) || 0, size: Number(pick.content_length) || 0, client, signed: mode === "auth", degraded: client !== "VISIONOS", unchecked };
        streams.set(key, out);
        return out;
      } catch (e) { lastErr = e; errs.push(String(e.message || e).slice(0, 80)); }
    }
    throw errs.length > 1 ? new Error(errs.join(" | ")) : lastErr || new Error("could not resolve audio");
  }

  /** For the Connection check: what each client returns for one song, and whether its address serves the start and a spot 3 MB in. */
  async function probeClients(id) {
    const out = [];
    const rows = ["VISIONOS", "IOS", "ANDROID_VR"].map((c) => [c, false]);
    for (const [client, signed] of rows) {
      const label = signed ? `${client} (signed in)` : client;
      try {
        const yt = signed ? await getSignedYT("") : await getYT("");
        const info = await yt.getBasicInfo(id, { client });
        const st = info.playability_status?.status;
        if (st && st !== "OK") { out.push(`${label}: ${st} (${String(info.playability_status?.reason || "").slice(0, 60)})`); continue; }
        const fmts = aacFormats(info);
        if (!fmts.length) { out.push(`${label}: no AAC formats`); continue; }
        const pick = fmts[fmts.length - 1], url = pick.url || (await pick.decipher?.(yt.session.player));
        if (!url) { out.push(`${label}: no direct address`); continue; }
        out.push(`${label}: start ${probe ? await probe(url, 0, 1) : "?"}, 3 MB in ${probe ? await probe(url, 3000000, 3000001) : "?"}`);
      } catch (e) { out.push(`${label}: ${String(e?.message || e).replace(/https?:\/\/\S+/g, "").slice(0, 90)}`); }
    }
    return out;
  }

  /** What YouTube thinks this session is (for the Connection check): the address it sees and the start of the visitor id. */
  async function sessionInfo() {
    const c = (await getYT("")).session.context.client;
    return { remoteHost: c.remoteHost || "?", visitor: String(c.visitorData || "").slice(0, 10) };
  }

  return { handle, resolveStream, forgetStreams, warm, probeClients, sessionInfo, startSignIn, signOut, isSignedIn: () => !!authStore.get(), _internals: { H, getYT, trackFromList, trackFromPanel } };
}
