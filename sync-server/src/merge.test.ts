import { describe, expect, it } from "vitest";
import { hashPassword, signJwt, verifyJwt, verifyPassword } from "./crypto";
import { emptySyncDocument, mergeSyncDocuments } from "./merge";

describe("sync-server crypto", () => {
  it("hashes and verifies passwords with PBKDF2", async () => {
    const { hash, salt } = await hashPassword("supersecret123");
    expect(await verifyPassword("supersecret123", hash, salt)).toBe(true);
    expect(await verifyPassword("wrongpassword", hash, salt)).toBe(false);
  });

  it("signs and verifies JWT tokens", async () => {
    const token = await signJwt({ sub: "user-1", email: "test@example.com" }, "secret-key", 60);
    const decoded = await verifyJwt(token, "secret-key");
    expect(decoded?.sub).toBe("user-1");
    expect(decoded?.email).toBe("test@example.com");
    expect(await verifyJwt(token, "wrong-secret")).toBeNull();
  });
});

describe("sync-server merge", () => {
  it("merges likes with tombstones using LWW timestamps", () => {
    const base = emptySyncDocument();
    base.likes["abc123"] = {
      track: { id: "abc123", title: "Song A", artist: "Artist", seconds: 200 },
      updatedAt: 1000,
    };

    const merged = mergeSyncDocuments(base, {
      likes: {
        abc123: {
          track: { id: "abc123", title: "Song A", artist: "Artist", seconds: 200 },
          updatedAt: 2000,
          deleted: true,
        },
        def456: {
          track: { id: "def456", title: "Song B", artist: "Artist 2", seconds: 180 },
          updatedAt: 1500,
        },
      },
    });

    expect(merged.likes["abc123"].deleted).toBe(true);
    expect(merged.likes["def456"].deleted).toBeUndefined();
  });

  it("deduplicates history and plays and keeps max playlistUses", () => {
    const base = emptySyncDocument();
    base.history = [{ track: { id: "v1", title: "One", artist: "A", seconds: 100 }, playedAt: 1000 }];
    base.plays = [{ id: "v1", title: "One", artist: "A", at: 5000, secs: 60 }];
    base.playlistUses = { p1: 3 };

    const merged = mergeSyncDocuments(base, {
      history: [
        { track: { id: "v1", title: "One", artist: "A", seconds: 100 }, playedAt: 3000 },
        { track: { id: "v2", title: "Two", artist: "B", seconds: 120 }, playedAt: 2000 },
      ],
      plays: [
        { id: "v1", title: "One", artist: "A", at: 5200, secs: 95 },
        { id: "v2", title: "Two", artist: "B", at: 9000, secs: 120 },
      ],
      playlistUses: { p1: 1, p2: 4 },
    });

    expect(merged.history.map((h) => h.track.id)).toEqual(["v1", "v2"]);
    expect(merged.history[0].playedAt).toBe(3000);
    expect(merged.plays).toHaveLength(2);
    expect(merged.plays[0].secs).toBe(95);
    expect(merged.playlistUses).toEqual({ p1: 3, p2: 4 });
  });
});
