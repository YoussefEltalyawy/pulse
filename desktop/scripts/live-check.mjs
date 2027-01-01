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
let refused = null;
page.on("console", (m) => {
  const s = m.text();
  if (!s.startsWith("[player]")) return;
  refused = s.split("| ").at(-1).trim() || refused;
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
const heard = async () => { const from = Date.now(); for (;;) { const a = await seconds(); await sleep(150); const b = await seconds(); if (b > 0 && b >= a && b >= 1) return; if (Date.now() - from > 25000) throw new Error("no sound"); } };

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
await step("play to first second of sound", async () => { await page.dblclick(".popular .tt-row:nth-child(2)"); await heard(); });
await shot("3-artist");
// tells a machine that can't play anything, and an address YouTube refuses, from a fault in the app
say("this machine plays sound:", await page.evaluate(() => new Promise((done) => {
  const n = 8000 * 3, b = new DataView(new ArrayBuffer(44 + n)), w = (o, s) => [...s].forEach((c, i) => b.setUint8(o + i, c.charCodeAt(0)));
  w(0, "RIFF"); b.setUint32(4, 36 + n, true); w(8, "WAVEfmt "); b.setUint32(16, 16, true); b.setUint16(20, 1, true); b.setUint16(22, 1, true); b.setUint32(24, 8000, true); b.setUint32(28, 8000, true); b.setUint16(32, 1, true); b.setUint16(34, 8, true); w(36, "data"); b.setUint32(40, n, true);
  for (let i = 0; i < n; i++) b.setUint8(44 + i, 128);
  const a = new Audio(URL.createObjectURL(new Blob([b.buffer], { type: "audio/wav" })));
  a.play().catch((e) => done(`no: ${e.name} ${e.message}`));
  setTimeout(() => done(a.currentTime > 0.5 ? "yes" : `no: stuck at ${a.currentTime}, error ${a.error?.message}`), 2000);
})));
if (refused) say("the last address answers:", await page.evaluate(async (u) => { try { const r = await fetch(u, { headers: { Range: "bytes=0-" } }); const b = await r.arrayBuffer(); return `${r.status} ${r.headers.get("content-type")} ${b.byteLength} bytes ${b.byteLength < 300 ? new TextDecoder().decode(b) : ""} client ${decodeURIComponent(u).match(/[?&]c=(\w+)/)?.[1]}`; } catch (e) { return String(e); } }, refused));
await step("next song to first second of sound", async () => { const t = () => page.textContent(".player-title"); const was = await t(); await page.click('[aria-label="Next"]'); await page.waitForFunction((w) => document.querySelector(".player-title")?.textContent !== w, was, { timeout: 10000 }); await sleep(300); await heard(); });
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
app.kill();
process.exit(0);
