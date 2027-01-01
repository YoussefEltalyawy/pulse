import type { Coll } from "./types";

export type NavRoute =
  | { kind: "home" }
  | { kind: "search" }
  | { kind: "mix" }
  | { kind: "stats" }
  | { kind: "settings" }
  | { kind: "lyrics" }
  | { kind: "liked" }
  | { kind: "history" }
  | { kind: "downloads" }
  | { kind: "playlist"; id: string }
  | { kind: "collection"; coll: Coll }
  | { kind: "discography"; coll: Coll }
  | { kind: "mood"; title: string; params: string };

/** One name per page, so it can be told whether two routes show the same thing. */
export function routeKey(r: NavRoute): string {
  switch (r.kind) {
    case "playlist":
      return `playlist:${r.id}`;
    case "collection":
    case "discography":
      return `${r.kind}:${r.coll.kind}:${r.coll.id}`;
    case "mood":
      return `mood:${r.params}`;
    default:
      return r.kind;
  }
}

export const artistRoute = (id: string, name: string): NavRoute => ({ kind: "collection", coll: { kind: "artist", id, title: name } });
