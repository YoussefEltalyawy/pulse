import { hashPassword, randomToken, sha256Hex, signJwt, verifyJwt, verifyPassword } from "./crypto";
import { emptySyncDocument, mergeSyncDocuments, type SyncDocument } from "./merge";

export interface Env {
  DB: D1Database;
  JWT_SECRET: string;
}

const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PATCH, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization",
};

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", ...CORS_HEADERS },
  });
}

function errorJson(message: string, status = 400): Response {
  return json({ error: message }, status);
}

function normalizeEmail(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const email = raw.trim().toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) return null;
  return email;
}

async function issueTokens(env: Env, user: { id: string; email: string; displayName: string }) {
  const token = await signJwt({ sub: user.id, email: user.email }, env.JWT_SECRET, 3600 * 24 * 7);
  const refreshToken = randomToken(32);
  const refreshHash = await sha256Hex(refreshToken);
  const now = Date.now();
  const expiresAt = now + 1000 * 60 * 60 * 24 * 90; // 90 days
  await env.DB.prepare(
    "INSERT INTO refresh_tokens (token_hash, user_id, expires_at, created_at) VALUES (?, ?, ?, ?)"
  )
    .bind(refreshHash, user.id, expiresAt, now)
    .run();
  return { token, refreshToken, user };
}

async function requireAuth(request: Request, env: Env): Promise<{ userId: string; email: string } | null> {
  const auth = request.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return null;
  const payload = await verifyJwt(auth.slice(7).trim(), env.JWT_SECRET);
  if (!payload) return null;
  return { userId: payload.sub, email: payload.email };
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    if (!env.JWT_SECRET) {
      return errorJson("Server misconfigured: JWT_SECRET is not set", 500);
    }

    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";

    try {
      if (request.method === "GET" && path === "/health") {
        return json({ ok: true, service: "pulse-sync", version: 1 });
      }

      if (request.method === "POST" && path === "/auth/register") {
        const body = (await request.json().catch(() => null)) as Record<string, unknown> | null;
        const email = normalizeEmail(body?.email);
        const password = typeof body?.password === "string" ? body.password : "";
        const displayName = typeof body?.displayName === "string" ? body.displayName.trim().slice(0, 64) : "";

        if (!email) return errorJson("Enter a valid email address", 400);
        if (password.length < 8) return errorJson("Password must be at least 8 characters", 400);

        const existing = await env.DB.prepare("SELECT id FROM users WHERE email = ?").bind(email).first();
        if (existing) return errorJson("An account with this email already exists", 409);

        const id = crypto.randomUUID();
        const { hash, salt } = await hashPassword(password);
        const now = Date.now();

        await env.DB.batch([
          env.DB.prepare(
            "INSERT INTO users (id, email, display_name, password_hash, password_salt, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)"
          ).bind(id, email, displayName, hash, salt, now, now),
          env.DB.prepare(
            "INSERT INTO user_sync_state (user_id, revision, updated_at, state_json) VALUES (?, 0, ?, ?)"
          ).bind(id, now, JSON.stringify(emptySyncDocument())),
        ]);

        return json(await issueTokens(env, { id, email, displayName }), 201);
      }

      if (request.method === "POST" && path === "/auth/login") {
        const body = (await request.json().catch(() => null)) as Record<string, unknown> | null;
        const email = normalizeEmail(body?.email);
        const password = typeof body?.password === "string" ? body.password : "";
        if (!email || !password) return errorJson("Email and password are required", 400);

        const row = await env.DB.prepare(
          "SELECT id, email, display_name, password_hash, password_salt FROM users WHERE email = ?"
        )
          .bind(email)
          .first<{ id: string; email: string; display_name: string; password_hash: string; password_salt: string }>();

        if (!row || !(await verifyPassword(password, row.password_hash, row.password_salt))) {
          return errorJson("Incorrect email or password", 401);
        }

        return json(await issueTokens(env, { id: row.id, email: row.email, displayName: row.display_name }));
      }

      if (request.method === "POST" && path === "/auth/refresh") {
        const body = (await request.json().catch(() => null)) as Record<string, unknown> | null;
        const refreshToken = typeof body?.refreshToken === "string" ? body.refreshToken : "";
        if (!refreshToken) return errorJson("Missing refreshToken", 400);

        const hash = await sha256Hex(refreshToken);
        const row = await env.DB.prepare(
          "SELECT rt.user_id, rt.expires_at, u.email, u.display_name FROM refresh_tokens rt JOIN users u ON u.id = rt.user_id WHERE rt.token_hash = ?"
        )
          .bind(hash)
          .first<{ user_id: string; expires_at: number; email: string; display_name: string }>();

        if (!row || row.expires_at < Date.now()) {
          return errorJson("Session expired, please sign in again", 401);
        }

        await env.DB.prepare("DELETE FROM refresh_tokens WHERE token_hash = ?").bind(hash).run();
        return json(await issueTokens(env, { id: row.user_id, email: row.email, displayName: row.display_name }));
      }

      if (request.method === "POST" && path === "/auth/logout") {
        const body = (await request.json().catch(() => null)) as Record<string, unknown> | null;
        const refreshToken = typeof body?.refreshToken === "string" ? body.refreshToken : "";
        if (refreshToken) {
          const hash = await sha256Hex(refreshToken);
          await env.DB.prepare("DELETE FROM refresh_tokens WHERE token_hash = ?").bind(hash).run();
        }
        return json({ ok: true });
      }

      // Authenticated routes
      const session = await requireAuth(request, env);
      if (!session) return errorJson("Unauthorized", 401);

      if (request.method === "GET" && path === "/auth/me") {
        const user = await env.DB.prepare("SELECT id, email, display_name FROM users WHERE id = ?")
          .bind(session.userId)
          .first<{ id: string; email: string; display_name: string }>();
        if (!user) return errorJson("User not found", 404);
        return json({ user: { id: user.id, email: user.email, displayName: user.display_name } });
      }

      if (request.method === "PATCH" && path === "/auth/me") {
        const body = (await request.json().catch(() => null)) as Record<string, unknown> | null;
        const displayName = typeof body?.displayName === "string" ? body.displayName.trim().slice(0, 64) : "";
        await env.DB.prepare("UPDATE users SET display_name = ?, updated_at = ? WHERE id = ?")
          .bind(displayName, Date.now(), session.userId)
          .run();
        return json({ user: { id: session.userId, email: session.email, displayName } });
      }

      if (request.method === "GET" && path === "/sync/version") {
        const row = await env.DB.prepare("SELECT revision, updated_at FROM user_sync_state WHERE user_id = ?")
          .bind(session.userId)
          .first<{ revision: number; updated_at: number }>();
        return json({ revision: row?.revision ?? 0, updatedAt: row?.updated_at ?? 0 });
      }

      if (request.method === "GET" && path === "/sync/state") {
        const row = await env.DB.prepare("SELECT revision, updated_at, state_json FROM user_sync_state WHERE user_id = ?")
          .bind(session.userId)
          .first<{ revision: number; updated_at: number; state_json: string }>();
        const state: SyncDocument = row ? (JSON.parse(row.state_json) as SyncDocument) : emptySyncDocument();
        return json({ revision: row?.revision ?? 0, updatedAt: row?.updated_at ?? 0, state });
      }

      if (request.method === "POST" && path === "/sync/push") {
        const body = (await request.json().catch(() => null)) as { state?: Partial<SyncDocument> } | null;
        if (!body?.state || typeof body.state !== "object") {
          return errorJson("Missing state payload", 400);
        }

        const existing = await env.DB.prepare(
          "SELECT revision, state_json FROM user_sync_state WHERE user_id = ?"
        )
          .bind(session.userId)
          .first<{ revision: number; state_json: string }>();

        const base = existing ? (JSON.parse(existing.state_json) as SyncDocument) : emptySyncDocument();
        const merged = mergeSyncDocuments(base, body.state);
        const nextRevision = (existing?.revision ?? 0) + 1;
        const now = Date.now();

        await env.DB.prepare(
          "INSERT INTO user_sync_state (user_id, revision, updated_at, state_json) VALUES (?, ?, ?, ?) ON CONFLICT(user_id) DO UPDATE SET revision = excluded.revision, updated_at = excluded.updated_at, state_json = excluded.state_json"
        )
          .bind(session.userId, nextRevision, now, JSON.stringify(merged))
          .run();

        return json({ revision: nextRevision, updatedAt: now, state: merged });
      }

      return errorJson("Not found", 404);
    } catch (err) {
      return errorJson(err instanceof Error ? err.message : "Internal error", 500);
    }
  },
};
