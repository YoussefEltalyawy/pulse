import { resizeCover } from "./engine";
import { isTauri, nativeHttpRequest } from "./tauriBridge";

const cache = new Map<string, Promise<string>>();
const FALLBACK = "#2a3a40";

async function imageBlob(url: string): Promise<Blob> {
  if (isTauri()) {
    const res = await nativeHttpRequest({ url, binary: true });
    const bin = atob(res.data);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return new Blob([bytes]);
  }
  const r = await fetch(`/dev/fetch?url=${encodeURIComponent(url)}`);
  return r.blob();
}

function toHex(r: number, g: number, b: number): string {
  return `#${[r, g, b].map((v) => Math.round(Math.max(0, Math.min(255, v))).toString(16).padStart(2, "0")).join("")}`;
}

/** A saturated, darkened dominant colour of an artwork, like Spotify's page/header tint. */
async function extract(url: string): Promise<string> {
  const bmp = await createImageBitmap(await imageBlob(url));
  const size = 32;
  const canvas = new OffscreenCanvas(size, size);
  const ctx = canvas.getContext("2d");
  if (!ctx) return FALLBACK;
  ctx.drawImage(bmp, 0, 0, size, size);
  const { data } = ctx.getImageData(0, 0, size, size);
  let r = 0, g = 0, b = 0, w = 0;
  for (let i = 0; i < data.length; i += 4) {
    const pr = data[i], pg = data[i + 1], pb = data[i + 2];
    const max = Math.max(pr, pg, pb), min = Math.min(pr, pg, pb);
    const sat = max === 0 ? 0 : (max - min) / max;
    const lum = (max + min) / 510;
    const weight = 0.08 + sat * sat * (lum > 0.08 && lum < 0.92 ? 1 : 0.2);
    r += pr * weight; g += pg * weight; b += pb * weight; w += weight;
  }
  r /= w; g /= w; b /= w;
  const max = Math.max(r, g, b);
  const scale = max > 0 ? Math.min(1, 150 / max) : 1;
  return toHex(r * scale, g * scale, b * scale);
}

export function artworkColor(url?: string | null): Promise<string> {
  if (!url) return Promise.resolve(FALLBACK);
  let p = cache.get(url);
  if (!p) {
    // a 60-pixel copy is plenty for a colour
    p = extract(resizeCover(url, 60)).catch(() => {
      cache.delete(url);
      return FALLBACK;
    });
    cache.set(url, p);
  }
  return p;
}

export { FALLBACK as FALLBACK_TINT };
