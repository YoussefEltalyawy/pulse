import { convertFileSrc, invoke } from "@tauri-apps/api/core";
import type { DownloadEntry } from "./types";

export function isTauri(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
}

const tauriInvoke = <T,>(cmd: string, args?: Record<string, unknown>): Promise<T> => invoke<T>(cmd, args);

export async function nativeHttpRequest(opts: {
  url: string;
  method?: string;
  headers?: Record<string, string>;
  body?: string;
  binary?: boolean;
}): Promise<{ status: number; headers: Record<string, string>; data: string }> {
  if (isTauri()) {
    return tauriInvoke("http_request", { args: opts });
  }
  const resp = await fetch(opts.url, {
    method: opts.method ?? "GET",
    headers: opts.headers,
    body: opts.body,
  });
  const headers: Record<string, string> = {};
  resp.headers.forEach((v, k) => {
    headers[k] = v;
  });
  const data = await resp.text();
  return { status: resp.status, headers, data };
}

export async function readDataFile(name: string): Promise<string | null> {
  if (isTauri()) {
    return tauriInvoke<string | null>("read_data_file", { name });
  }
  return localStorage.getItem(`pulse_file_${name}`);
}

const writing = new Map<string, { next: string | null }>();

/** Saves a file. Saves of the same file run one after another, and only the newest contents of a burst are written. */
export async function writeDataFile(name: string, contents: string): Promise<void> {
  if (!isTauri()) {
    localStorage.setItem(`pulse_file_${name}`, contents);
    return;
  }
  const busy = writing.get(name);
  if (busy) {
    busy.next = contents;
    return;
  }
  const job = { next: contents as string | null };
  writing.set(name, job);
  try {
    while (job.next !== null) {
      const now = job.next;
      job.next = null;
      await tauriInvoke("write_data_file", { name, contents: now });
    }
  } finally {
    writing.delete(name);
  }
}

export async function downloadTrackFile(id: string, url: string): Promise<DownloadEntry> {
  if (!isTauri()) {
    throw new Error("Offline downloads require the Pulse Windows desktop app");
  }
  return tauriInvoke<DownloadEntry>("download_track", { id, url });
}

export async function listDownloadedFiles(): Promise<DownloadEntry[]> {
  if (!isTauri()) return [];
  return tauriInvoke<DownloadEntry[]>("list_downloads");
}

export async function deleteDownloadedFile(id: string): Promise<void> {
  if (!isTauri()) return;
  await tauriInvoke("delete_download", { id });
}

export async function assetFileUrl(path: string): Promise<string> {
  if (!isTauri()) return path;
  return convertFileSrc(path);
}

/** URL the <audio> element can play: googlevideo URLs are bound to the client's user agent, so route them through a proxy. */
export async function playableStreamUrl(url: string): Promise<string> {
  if (isTauri()) {
    return convertFileSrc(url, "pulsestream");
  }
  if (import.meta.env.DEV) return `/dev/stream?url=${encodeURIComponent(url)}`;
  return url;
}
