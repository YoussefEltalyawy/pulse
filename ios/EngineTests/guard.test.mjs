// The layer that keeps YouTube answering: refused requests are asked again as a new visitor, and background work can't hold up a search.
import test from "node:test";
import assert from "node:assert/strict";
import { guarded, limiter, newVisitor, restful } from "../Engine/js/engine/guard.js";

const URL_ = "https://www.youtube.com/youtubei/v1/search?prettyPrint=false";
const ask = (f) => f(new Request(URL_, { method: "POST", headers: { "x-goog-visitor-id": "old" }, body: JSON.stringify({ query: "tommy", context: { client: { visitorData: "old" } } }) }));
const answer = (status, text = "{}") => new Response(text, { status });
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

test("a refused search is asked again as a new visitor", async () => {
  const seen = [];
  const f = guarded(async (url, o) => { const v = JSON.parse(o.body).context.client.visitorData; seen.push(v); assert.equal(o.headers["x-goog-visitor-id"], v); return answer(v === "old" ? 403 : 200); });
  assert.equal((await ask(f)).status, 200);
  assert.equal(seen.length, 2);
  assert.notEqual(seen[1], "old");
});

test("the third try goes to the other address, and a lasting refusal is passed on", async () => {
  const hosts = [];
  const f = guarded(async (url) => { hosts.push(new URL(url).host); return answer(429); });
  assert.equal((await ask(f)).status, 429);
  assert.deepEqual(hosts, ["www.youtube.com", "www.youtube.com", "youtubei.googleapis.com"]);
});

test("a dropped connection is tried again, and being offline is still an error", async () => {
  let n = 0;
  assert.equal((await ask(guarded(async () => { if (n++ === 0) throw new Error("connection lost"); return answer(200); }))).status, 200);
  await assert.rejects(ask(guarded(async () => { throw new Error("offline"); })), /offline/);
});

test("no answer for a while: somebody else asks, and the first answer wins", async () => {
  let n = 0;
  const f = guarded(async () => { if (n++ === 0) { await wait(400); return answer(403); } return answer(200, "second"); }, { hedge: 20 });
  const t = Date.now();
  assert.equal(await (await ask(f)).text(), "second");
  assert.ok(Date.now() - t < 300);
});

test("song addresses and signed-in requests are left alone", async () => {
  let n = 0;
  const f = guarded(async () => { n++; return answer(403); });
  await f("https://www.youtube.com/youtubei/v1/player", { method: "POST", body: "{}" });
  await f(URL_, { method: "POST", headers: { authorization: "Bearer x" }, body: "{}" });
  assert.equal(n, 2);
});

test("only so many run at once, and a failure frees its place", async () => {
  const slot = limiter(2);
  let busy = 0, most = 0;
  const job = async (fail) => slot(async () => { most = Math.max(most, ++busy); await wait(5); busy--; if (fail) throw new Error("x"); });
  await Promise.all([1, 0, 1, 0, 0, 0].map((x) => job(x).catch(() => {})));
  assert.equal(most, 2);
});

test("a made-up visitor id has the shape YouTube uses", () => {
  const b = Buffer.from(decodeURIComponent(newVisitor(1798848010)), "base64url");
  assert.equal(b.length, 19);
  assert.deepEqual([b[0], b[1], b[13]], [0x0a, 11, 0x28]);
  let n = 0;
  for (let i = 18; i >= 14; i--) n = n * 128 + (b[i] & 127);
  assert.equal(n, 1798848010);
});

test("after a refusal searches are asked once each, and background ones not at all", async () => {
  let n = 0, t = 0;
  const rest = restful(() => t), f = guarded(async () => { n++; return answer(403); }, { rest }), bg = guarded(async () => { n++; return answer(200); }, { rest, background: true });
  await ask(f); assert.equal(n, 3);
  await ask(f); assert.equal(n, 4);
  await assert.rejects(ask(bg)); assert.equal(n, 4);
  t = 31e3;
  assert.equal((await ask(bg)).status, 200);
});

test("nobody searches for long: a new visitor after 25", async () => {
  const seen = new Set();
  const f = guarded(async (url, o) => { seen.add(o.headers["x-goog-visitor-id"]); return answer(200); });
  for (let i = 0; i < 30; i++) await ask(f);
  assert.equal(seen.size, 2);
});

test("searches that hang don't hold up anything else", async () => {
  const f = guarded(async (url) => { if (/search\?/.test(url)) await wait(300); return answer(200); }, { parallel: 2 });
  const slow = [1, 2, 3].map(() => ask(f)), t = Date.now();
  await f("https://www.youtube.com/youtubei/v1/browse", { method: "POST", body: "{}" });
  assert.ok(Date.now() - t < 150);
  await Promise.all(slow);
});
