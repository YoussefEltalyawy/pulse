import { nativeHttpRequest } from "./tauriBridge";
import type { PulseUser, SyncDocument, SyncSession } from "./types";

export function cleanServerUrl(raw: string): string {
  let s = raw.trim().replace(/\/+$/, "");
  if (s && !s.startsWith("http://") && !s.startsWith("https://")) {
    s = "https://" + s;
  }
  return s;
}

async function apiJson<T>(
  baseUrl: string,
  path: string,
  opts: { method?: string; body?: unknown; token?: string } = {}
): Promise<T> {
  const url = `${cleanServerUrl(baseUrl)}${path}`;
  const headers: Record<string, string> = { "Content-Type": "application/json" };
  if (opts.token) headers["Authorization"] = `Bearer ${opts.token}`;
  const resp = await nativeHttpRequest({
    url,
    method: opts.method ?? "GET",
    headers,
    body: opts.body !== undefined ? JSON.stringify(opts.body) : undefined,
  });
  let parsed: Record<string, unknown> = {};
  try {
    parsed = JSON.parse(resp.data);
  } catch {
    // non-json response
  }
  if (resp.status === 401) {
    throw new Error("UNAUTHORIZED");
  }
  if (resp.status < 200 || resp.status >= 300) {
    throw new Error((parsed.error as string) || `Server error (${resp.status})`);
  }
  return parsed as T;
}

export async function testSyncHealth(serverUrl: string): Promise<boolean> {
  try {
    const res = await apiJson<{ ok?: boolean }>(serverUrl, "/health");
    return Boolean(res.ok);
  } catch {
    return false;
  }
}

export async function registerAccount(
  serverURL: string,
  email: string,
  password: string,
  displayName: string
): Promise<SyncSession> {
  const clean = cleanServerUrl(serverURL);
  const res = await apiJson<{ token: string; refreshToken: string; user: PulseUser }>(clean, "/auth/register", {
    method: "POST",
    body: { email: email.trim(), password, displayName: displayName.trim() },
  });
  return {
    serverURL: clean,
    accessToken: res.token,
    refreshToken: res.refreshToken,
    user: res.user,
    revision: 0,
    lastSyncedAt: null,
  };
}

export async function loginAccount(serverURL: string, email: string, password: string): Promise<SyncSession> {
  const clean = cleanServerUrl(serverURL);
  const res = await apiJson<{ token: string; refreshToken: string; user: PulseUser }>(clean, "/auth/login", {
    method: "POST",
    body: { email: email.trim(), password },
  });
  return {
    serverURL: clean,
    accessToken: res.token,
    refreshToken: res.refreshToken,
    user: res.user,
    revision: 0,
    lastSyncedAt: null,
  };
}

export async function logoutAccount(session: SyncSession): Promise<void> {
  try {
    await apiJson(session.serverURL, "/auth/logout", {
      method: "POST",
      body: { refreshToken: session.refreshToken },
    });
  } catch {
    // best effort
  }
}

async function withRefresh<T>(
  session: SyncSession,
  onSessionUpdate: (s: SyncSession) => void,
  fn: (token: string) => Promise<T>
): Promise<T> {
  try {
    return await fn(session.accessToken);
  } catch (err) {
    if (err instanceof Error && err.message === "UNAUTHORIZED") {
      const refreshed = await apiJson<{ token: string; refreshToken: string; user: PulseUser }>(
        session.serverURL,
        "/auth/refresh",
        { method: "POST", body: { refreshToken: session.refreshToken } }
      );
      const next: SyncSession = {
        ...session,
        accessToken: refreshed.token,
        refreshToken: refreshed.refreshToken,
        user: refreshed.user,
      };
      onSessionUpdate(next);
      return fn(next.accessToken);
    }
    throw err;
  }
}

export async function checkSyncVersion(
  session: SyncSession,
  onSessionUpdate: (s: SyncSession) => void
): Promise<{ revision: number; updatedAt: number }> {
  return withRefresh(session, onSessionUpdate, (token) =>
    apiJson<{ revision: number; updatedAt: number }>(session.serverURL, "/sync/version", { token })
  );
}

export async function pullSyncState(
  session: SyncSession,
  onSessionUpdate: (s: SyncSession) => void
): Promise<{ revision: number; updatedAt: number; state: SyncDocument }> {
  return withRefresh(session, onSessionUpdate, (token) =>
    apiJson<{ revision: number; updatedAt: number; state: SyncDocument }>(session.serverURL, "/sync/state", { token })
  );
}

export async function pushSyncState(
  session: SyncSession,
  state: SyncDocument,
  onSessionUpdate: (s: SyncSession) => void
): Promise<{ revision: number; updatedAt: number; state: SyncDocument }> {
  return withRefresh(session, onSessionUpdate, (token) =>
    apiJson<{ revision: number; updatedAt: number; state: SyncDocument }>(session.serverURL, "/sync/push", {
      method: "POST",
      body: { state },
      token,
    })
  );
}
