// Offline checks of the engine's search ranking, discography and stream lookup, against small made-up YouTube replies.
// Run with: node --test ios/EngineTests/*.mjs
import test from "node:test";
import assert from "node:assert/strict";
import { createEngine } from "../Engine/js/engine/engine.js";

const col = (...runs) => ({ musicResponsiveListItemFlexColumnRenderer: { text: { runs: runs.map((r) => (typeof r === "string" ? { text: r } : r)) } } });
const to = (text, browseId) => ({ text, navigationEndpoint: { browseEndpoint: { browseId } } });
const explicitBadge = [{ musicInlineBadgeRenderer: { icon: { iconType: "MUSIC_EXPLICIT_BADGE" } } }];
const song = (id, title, artist, plays, { explicit, time = "3:00", video } = {}) => ({ musicResponsiveListItemRenderer: {
  playlistItemData: { videoId: id }, ...(explicit ? { badges: explicitBadge } : {}),
  overlay: { watchEndpoint: { videoId: id, watchEndpointMusicSupportedConfigs: { watchEndpointMusicConfig: { musicVideoType: video ? "MUSIC_VIDEO_TYPE_OMV" : "MUSIC_VIDEO_TYPE_ATV" } } } },
  flexColumns: [col(title), col(to(artist, "UC" + artist), " • ", time), col(`${plays} plays`)],
} });
const card = (id, title, artist, info) => ({ musicCardShelfRenderer: {
  title: { runs: [{ text: title, navigationEndpoint: { watchEndpoint: { videoId: id, watchEndpointMusicSupportedConfigs: { watchEndpointMusicConfig: { musicVideoType: "MUSIC_VIDEO_TYPE_OMV" } } } } }] },
  subtitle: { runs: [{ text: "Video" }, { text: " • " }, to(artist, "UC" + artist), { text: " • " + info }] },
} });
const release = (id, title, sub) => ({ musicTwoRowItemRenderer: { title: { runs: [{ text: title }] }, subtitle: { runs: [{ text: sub }] }, navigationEndpoint: { browseEndpoint: { browseId: id } } } });

function engine(reply, extra = {}) {
  const yt = { actions: { execute: async (path, body) => ({ data: await reply(path, body) }) }, ...extra };
  return createEngine({ Innertube: { create: async () => yt }, fetch: async () => { throw new Error("no network"); }, probe: extra.probe });
}
const searchReply = (mixed, songs) => (path, body) => (path === "/search" ? (body.params ? (body.params.startsWith("EgWKAQII") ? songs : []) : mixed) : {});

test("a famous original that is only a video beats small covers", async () => {
  const e = engine(searchReply([card("orig", "Hotline Bling", "Drake", "2.1B views • 4:56")], [song("c1", "Hotline Bling", "Piano", "3.1K"), song("c2", "Hotline Bling (Cover)", "Leo", "40K")]));
  const r = await e.handle("/api/find?q=hotline%20bling");
  assert.equal(r.songs[0].videoId, "orig");
  assert.equal(r.songs[0].duration, "4:56");
});

test("typos still put the song people mean first", async () => {
  const e = engine(searchReply([], [song("x", "Not Like Me", "Lil Wayne", "1M"), song("y", "Not Like Us", "Kendrick Lamar", "1.4B", { explicit: true })]));
  const r = await e.handle("/api/find?q=kendrik%20not%20like%20us");
  assert.equal(r.songs[0].videoId, "y");
  assert.equal(r.songs[0].explicit, true);
});

test("a version that was asked for is not pushed down", async () => {
  const songs = [song("plain", "Sicko Mode", "Travis Scott", "10M"), song("inst", "Sicko Mode (Instrumental)", "Travis Scott", "5M")];
  const e = engine(searchReply([], songs));
  assert.equal((await e.handle("/api/find?q=sicko%20mode")).songs[0].videoId, "plain");
  assert.equal((await e.handle("/api/find?q=sicko%20mode%20instrumental")).songs[0].videoId, "inst");
});

test("a music video is dropped when its song is listed, and kept out when videos are off", async () => {
  const songs = [song("s", "Halo", "Beyonce", "1B"), song("v", "Halo", "Beyonce", "2B", { video: true }), song("w", "Halo (Live)", "Fan", "2K", { video: true })];
  const e = engine(searchReply([], songs));
  assert.deepEqual((await e.handle("/api/find?q=halo")).songs.map((t) => t.videoId), ["s", "w"]);
  assert.deepEqual((await e.handle("/api/find?q=halo&videos=0")).songs.map((t) => t.videoId), ["s"]);
});

test("search still answers when one of its requests fails, and fails when they all do", async () => {
  const half = engine((p, b) => { if (!b.params) throw new Error("down"); return p === "/search" && b.params.startsWith("EgWKAQII") ? [song("a", "Halo", "Beyonce", "1B")] : []; }, { music: { search: async () => ({ contents: [] }) } });
  assert.equal((await half.handle("/api/find?q=halo")).songs.length, 1);
  await assert.rejects(engine(() => { throw new Error("offline"); }).handle("/api/find?q=halo"), /offline/);
});

test("a discography follows the More buttons and adds releases the page leaves out", async () => {
  const shelf = (title, items, params) => ({ musicCarouselShelfRenderer: { header: { musicCarouselShelfBasicHeaderRenderer: { title: { runs: [{ text: title }] }, moreContentButton: { buttonRenderer: { navigationEndpoint: { browseEndpoint: { browseId: "MPAD", params } } } } } }, contents: items } });
  const albums = [release("MPREb_1", "First", "Album • 2020"), release("MPREb_2", "Second", "Album • 2018")];
  const e = engine((path, b) => {
    if (path === "/search") return [["MPREb_3", "Lost", "UCa"], ["MPREb_9", "Someone else's", "UCz"]].map(([id, t, by]) => ({ musicResponsiveListItemRenderer: { navigationEndpoint: { browseEndpoint: { browseId: id } }, flexColumns: [col(t), col("Album", " • ", to("A", by), " • ", "2019")] } }));
    if (b.browseId === "UCa") return { header: { title: { runs: [{ text: "A" }] } }, c: [shelf("Albums", albums.slice(0, 1), "al"), shelf("Singles & EPs", [release("MPREb_4", "One", "Single • 2021")], "si")] };
    if (b.params === "al") return albums;
    throw new Error("down");                                   // the singles page fails: the shelf's own items are kept
  });
  const d = await e.handle("/api/discography/UCa");
  assert.deepEqual(d.albums.map((c) => c.title), ["First", "Lost", "Second"]);
  assert.deepEqual(d.singles.map((c) => c.title), ["One"]);
});

test("a cover with the same title and length is not taken for the song of a video", async () => {
  const row = { item_type: "song", id: "cover", title: "Hotline Bling", artists: [{ name: "Someone" }], duration: { text: "4:56" } };
  const e = engine(() => ({}), { music: { search: async () => ({ contents: [{ contents: [row] }] }) } });
  assert.equal(await e.handle("/api/counterpart/v?title=Hotline%20Bling&artist=Drake&dur=4:56"), null);
});

test("a quick stream lookup skips the checks, and a second tap joins the first", async () => {
  let asked = 0, probes = 0;
  const getBasicInfo = async () => { asked++; return { playability_status: { status: "OK" }, streaming_data: { adaptive_formats: [{ has_audio: true, mime_type: "audio/mp4", bitrate: 128000, content_length: 3000000, url: "https://a.googlevideo.com/x?expire=9999999999" }] } }; };
  const e = engine(() => ({}), { getBasicInfo, probe: async () => { probes++; return 206; } });
  const [a, b] = await Promise.all([e.resolveStream("id", "high", false, true), e.resolveStream("id", "high", false, true)]);
  assert.equal(a.url, b.url);
  assert.deepEqual([asked, probes], [1, 0]);
  await e.resolveStream("id");                                 // a checked lookup does not settle for the unchecked address
  assert.deepEqual([asked, probes], [2, 2]);
  e.forgetStreams();
  await e.resolveStream("id", "high", false, true);
  assert.equal(asked, 3);
});

test("search still answers when one of its requests is refused, and does not keep the half answer", async () => {
  let refuse = true;
  const e = engine((path, body) => { if (path === "/search" && !body.params && refuse) throw new Error("403"); return path === "/search" ? [song("a", "Tommy", "Nettspend", "1M")] : {}; });
  assert.equal((await e.handle("/api/find?q=tommy")).songs[0].videoId, "a");
  refuse = false;
  let asked = 0;
  const e2 = engine((path, body) => { asked++; if (path === "/search" && !body.params && asked < 4) throw new Error("403"); return path === "/search" ? [song("a", "Tommy", "Nettspend", "1M")] : {}; });
  await e2.handle("/api/find?q=tommy"); const before = asked;
  await e2.handle("/api/find?q=tommy"); assert.ok(asked > before);
  const after = asked; await e2.handle("/api/find?q=tommy"); assert.equal(asked, after);
});

test("search fails only when nothing could be reached", async () => {
  const e = engine(() => { throw new Error("offline"); });
  await assert.rejects(e.handle("/api/find?q=tommy&videos=0"), /offline/);
});

test("an artist known only by name opens the right page, and never a stranger's", async () => {
  const row = (name, id) => ({ item_type: "artist", id, name, thumbnails: [{ url: "https://x/" + id }] });
  let asked = null;
  const e = engine(() => ({}), { music: {
    search: async () => ({ contents: [{ contents: [row("Wegzz Fans", "UCfan"), row("Wegz", "UCwegz")] }] }),
    getArtist: async (id) => { asked = id; return { header: { title: "Wegz" }, sections: [] }; },
  } });
  assert.equal((await e.handle("/api/artist/name%3AWegz")).id, "UCwegz");
  assert.equal(asked, "UCwegz");
  await assert.rejects(e.handle("/api/artist/name%3AUmm%20Kulthum"), /No artist/);
});

const person = (id, name) => ({ musicResponsiveListItemRenderer: { navigationEndpoint: { browseEndpoint: { browseId: id } }, flexColumns: [col(name), col("12M monthly audience")] } });
const standing = (path, body) => {
  if (path === "/music/get_search_suggestions") return [{ searchSuggestionRenderer: { suggestion: { runs: [{ text: "loom songs" }] } } }, person("UCLoom", "Loom"), song("s1", "Loom", "Loom", "")];
  if (path === "/browse") return { header: { h: { title: { runs: [{ text: "Loom" }] } } }, c: [{ musicShelfRenderer: { contents: [song("s2", "Another One", "Loom", "4M")] } },
    { musicCarouselShelfRenderer: { header: { musicCarouselShelfBasicHeaderRenderer: { title: { runs: [{ text: "Albums" }] } } }, contents: [release("MPREb_1", "First", "Album • 2020")] } }] };
  return {};
};

test("search has results while YouTube refuses every search, at once or after a long wait", async () => {
  for (const wait of [0, 4000]) {
    const e = engine(async (path, body) => { if (path === "/search") { await new Promise((r) => setTimeout(r, wait)); throw new Error("403"); } return standing(path, body); });
    const t = Date.now(), r = await e.handle("/api/find?q=loom");
    assert.ok(Date.now() - t < 2500);
    assert.equal(r.top.id, "UCLoom");
    assert.deepEqual(r.songs.map((x) => x.videoId).sort(), ["s1", "s2"]);
    assert.deepEqual(r.albums.map((x) => x.id), ["MPREb_1"]);
  }
});

test("YouTube's own search is used when it answers, and the other way isn't asked", async () => {
  let other = 0;
  const e = engine((path, body) => { if (path === "/music/get_search_suggestions") other++; return path === "/search" ? [song("real", "Loom", "Someone", "1M")] : {}; }, { music: { search: async () => ({ contents: [] }) } });
  assert.equal((await e.handle("/api/find?q=loom")).songs[0].videoId, "real");
  await new Promise((r) => setTimeout(r, 700));
  assert.equal(other, 0);
});
