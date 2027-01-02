// Drives the built Windows app through WebView2's debugging port: real engine, real network, real windows.
// Takes screenshots and measures how long things take. Run by .github/workflows/windows.yml after the build.
import { spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import { createRequire } from "node:module";

const [exe, out] = process.argv.slice(2);
const { chromium } = createRequire(process.env.PW_DIR + "/")("playwright-core");
fs.mkdirSync(out, { recursive: true });
const args = "--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection --autoplay-policy=no-user-gesture-required --disable-background-timer-throttling --disable-renderer-backgrounding --disable-backgrounding-occluded-windows --remote-debugging-port=9222";
const started = Date.now();
// saved songs to play: quiet hum, since YouTube's own can't be fetched from a data centre
const songs = `${process.env.LOCALAPPDATA}/youssef/Pulse/data/downloads`;
fs.mkdirSync(songs, { recursive: true });
const library = JSON.parse(fs.readFileSync(new URL("./demo-library.json", import.meta.url), "utf8"));
for (const id of Object.keys(library.likes).slice(0, 6)) {
  const n = 8000 * 180, b = Buffer.alloc(44 + n, 128);
  b.write("RIFF", 0); b.writeUInt32LE(36 + n, 4); b.write("WAVEfmt ", 8); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22);
  b.writeUInt32LE(8000, 24); b.writeUInt32LE(8000, 28); b.writeUInt16LE(1, 32); b.writeUInt16LE(8, 34); b.write("data", 36); b.writeUInt32LE(n, 40);
  for (let i = 0; i < n; i++) b[44 + i] = 128 + Math.round(6 * Math.sin(i / 6) + 60 * Math.exp(-(i % 4000) / 700) * Math.sin(i / 14)); // with a beat
  fs.writeFileSync(`${songs}/${id}.m4a`, b);
}
const app = spawn(exe, [], { env: { ...process.env, WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS: args }, stdio: "inherit" });
app.on("exit", (c) => console.log("PULSE app ended with", c));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

let browser, page, why;
for (let i = 0; i < 60 && !page; i++) {
  await sleep(500);
  try {
    browser ??= await chromium.connectOverCDP("http://127.0.0.1:9222");
    page = browser.contexts()[0]?.pages()[0];
  } catch (e) { why = e; /* not up yet */ }
}
if (!page) {
  console.log("PULSE BAD could not reach the window:", String(why?.message ?? "no page").split("\n")[0], "| app running:", app.exitCode === null);
  const ps = spawnSync("powershell", ["-Command", "Get-CimInstance Win32_Process | ? { $_.Name -match 'pulse|msedgewebview2' } | % { $_.Name + ' ' + $_.CommandLine }; Get-Process pulse-desktop | select MainWindowTitle, Responding | fl"], { encoding: "utf8" });
  for (const l of (ps.stdout + ps.stderr).split("\n").filter((x) => x.trim())) console.log("PULSE   ", l.trim().slice(0, 700));
  app.kill();
  process.exit(1);
}
page.on("pageerror", (e) => console.log("PULSE page error:", String(e).slice(0, 200)));
page.on("console", (m) => {
  const s = m.text();
  if (!s.startsWith("[player]")) return;
  console.log("PULSE   ", s.replace(/https?%3A\S+|http\S+/g, "<address>").slice(0, 400));
});
const say = (...a) => console.log("PULSE", ...a);
const since = (t) => `${((Date.now() - t) / 1000).toFixed(2)}s`;
const cdp = await page.context().newCDPSession(page);
const shot = async (name) => {
  const { data } = await cdp.send("Page.captureScreenshot", { format: "jpeg", quality: 82 });
  fs.writeFileSync(`${out}/${name}.jpg`, Buffer.from(data, "base64"));
  for (let i = 0; i < data.length; i += 4000) console.log(`SHOT ${name} ${data.slice(i, i + 4000)}`);      // readable from the log as well
};
const step = async (name, fn) => { const t = Date.now(); try { await fn(); say("ok ", name, since(t)); } catch (e) { say("BAD", name, since(t), String(e.message).split("\n")[0]); } };
await cdp.send("Emulation.setDeviceMetricsOverride", { width: 1440, height: 900, deviceScaleFactor: 1.5, mobile: false });
const seconds = () => page.evaluate(() => { const [m, s] = (document.querySelector(".player .time")?.textContent ?? "").split(":"); return Number(m) * 60 + Number(s) || 0; });
const heard = async (limit = 25000) => { const from = Date.now(); for (;;) { const a = await seconds(); await sleep(150); const b = await seconds(); if (b > 0 && b >= a && b >= 1) return; if (Date.now() - from > limit) throw new Error("no sound"); } };

await step("home tiles", () => page.waitForSelector(".quick-tile", { timeout: 20000 }));
say("launch to home", since(started));
await step("home shelves", () => page.waitForSelector("text=Featured Charts", { timeout: 25000 }));
await sleep(5000);
await shot("1-home");
await step("search", async () => { await page.fill(".search-pill input", "the weeknd"); await page.waitForSelector(".search-top .top-result", { timeout: 25000 }); });
await sleep(3000);
await shot("2-search");
await step("artist page", async () => { await page.click(".search-top .top-result"); await page.waitForSelector(".popular .tt-row", { timeout: 25000 }); });
await sleep(4000);
await shot("3-artist");
// YouTube gives a data centre no audio ("confirm you're not a bot"), so that is only reported; sound is checked with saved songs below
await page.dblclick(".popular .tt-row:nth-child(2)");
say("streaming from here:", await heard(9000).then(() => "plays", (e) => e.message));
say("stream address reaches the app and YouTube's servers:", await page.evaluate(async () => {
  const r = await fetch(window.__TAURI_INTERNALS__.convertFileSrc("https://redirector.googlevideo.com/report_mapping", "pulsestream"), { headers: { Range: "bytes=0-" } }).catch(String);
  return typeof r === "string" ? r : `${r.status}, ${(await r.text()).length} bytes`;
}));
await page.click(".lib-row:nth-child(1)");
const title = () => page.textContent(".player-title");
await step("saved song: click to first second of sound", async () => { await page.dblclick(".tt-row >> nth=0"); await heard(); });
await step("next: to first second of sound", async () => { const was = await title(); await page.click('[aria-label="Next"]'); await page.waitForFunction((w) => document.querySelector(".player-title")?.textContent !== w, was, { timeout: 10000 }); await sleep(200); await heard(); });
await step("pause holds, play goes on", async () => {
  await page.click('.main-play[aria-label="Pause"]'); await sleep(400); const at = await seconds(); await sleep(1500);
  if (Math.abs(await seconds() - at) > 0) throw new Error("kept going while paused");
  await page.click('.main-play[aria-label="Play"]'); await sleep(2200); if (await seconds() <= at) throw new Error("did not go on");
});
await step("previous", async () => { const was = await title(); await page.click('[aria-label="Previous"]'); await sleep(300); if (await title() === was && await seconds() > 1) await page.click('[aria-label="Previous"]'); await heard(); });
await step("lyrics", async () => { await page.click('[aria-label="Lyrics"]'); await page.waitForSelector(".lyric-line.active", { timeout: 15000 }); });
await sleep(2500);
await shot("4-lyrics");
await page.click(".lib-row:nth-child(1)");
await step("queue", async () => { await page.click('[aria-label="Queue"]'); await sleep(2500); });
await shot("5-liked-and-queue");
await step("album", async () => { await page.click('[aria-label="Now playing view"]'); await page.click(".lib-row:has-text('Album')"); await page.waitForSelector(".tt-row", { timeout: 20000 }); });
await sleep(3500);
await shot("6-album");
await page.click('[aria-label="Home"]').catch(() => {});
await step("Talyo's theme", async () => {
  await page.evaluate(() => { localStorage.pulse_look = "talyo"; location.reload(); });
  await page.waitForSelector(".ty-row", { timeout: 20000 });
  await page.click('.ty-row:has-text("Home")');
  await page.waitForSelector(".ty-now", { timeout: 20000 });
});
await sleep(5000);
await shot("7-talyo-home");
await step("tooltips stay small and leave the page alone", async () => {
  await page.hover('[aria-label="Sidebar"]');
  await page.waitForSelector(".tooltip", { timeout: 3000 });
  const [h, x] = await page.evaluate(() => [document.querySelector(".tooltip").offsetHeight, document.querySelector(".app").getBoundingClientRect().x + document.body.scrollLeft]);
  if (h > 60 || x !== 0) throw new Error(`tooltip ${h}px high, page moved ${x}px`);
});
await step("search suggestions lie on top of the page", async () => {
  await page.evaluate(() => localStorage.setItem("pulse_searches", JSON.stringify(["hases beik", "12:00", "awl kol"])));
  await page.click(".search-pill input");
  await page.waitForSelector(".recent", { timeout: 3000 });
  await sleep(500);
  const covered = await page.evaluate(() => {
    const d = document.querySelector(".recent"), q = d.getBoundingClientRect();
    let n = 0;
    for (let x = q.left + 8; x < q.right - 8; x += 20) for (let y = q.top + 8; y < q.bottom - 8; y += 10) if (!d.contains(document.elementFromPoint(x, y))) n++;
    return n;
  });
  await shot("7b-talyo-search");
  await page.keyboard.press("Escape");
  if (covered) throw new Error(`the page covers it in ${covered} places`);
});
await step("playlist menu opens beside the menu", async () => {
  await page.click('.ty-row:has-text("Liked Songs")');
  await page.dblclick(".tt-row >> nth=0");
  await heard();
  await page.click(".tt-row >> nth=2", { button: "right" });
  await page.hover('.menu-item:has-text("Add to playlist")');
  await page.waitForSelector(".menu.sub", { timeout: 3000 });
  await sleep(400);
  await shot("8-talyo-menu");
  await page.keyboard.press("Escape");
});
await step("dragging a song in the queue", async () => {
  await page.click('[aria-label="Queue"]');
  const rows = page.locator(".q-row[data-move]");
  const names = () => page.$$eval(".q-row[data-move] .q-title", (e) => e.slice(0, 5).map((x) => x.textContent));
  await rows.nth(3).waitFor({ timeout: 5000 });
  await sleep(600);
  const was = await names(), a = await rows.nth(0).boundingBox(), b = await rows.nth(2).boundingBox();
  await page.mouse.move(a.x + 120, a.y + 26);
  await page.mouse.down();
  await page.mouse.move(a.x + 120, b.y + 36, { steps: 12 });
  await sleep(300);
  await shot("9-talyo-queue");
  await page.mouse.up();
  await sleep(500);
  const is = await names();
  if (is[2] !== was[0] || is[0] !== was[1]) throw new Error(`${was} became ${is}`);
});
await step("the lyrics' background moves with the sound", async () => {
  await page.click('[aria-label="Lyrics"]');
  await page.waitForSelector(".tl-back canvas.ready", { timeout: 10000 });
  await sleep(2500);
  await shot("10-talyo-lyrics");
  const [low, high] = await page.evaluate(async () => {
    const c = document.querySelector(".tl-back canvas"), o = [];
    for (let i = 0; i < 60; i++) { o.push(Number(c.style.opacity)); await new Promise((r) => setTimeout(r, 50)); }
    return [Math.min(...o), Math.max(...o)];
  });
  if (high - low < 0.02) throw new Error(`between ${low} and ${high}: it hears nothing`);
  await heard(8000);
});
app.kill();
process.exit(0);
