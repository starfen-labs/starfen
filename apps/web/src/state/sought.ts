// What the search found among all that was said, and the way to its very line: the talk reads back
// that far, shows it, and marks the words.
import type { Hit } from "../api/wire.ts";
import type { Route } from "../app/routes.ts";
import { fen } from "./home.ts";
import { store } from "./store.ts";
import { rows } from "./works.ts";

export type Sought = { talk: string; item: string; words: string };

/** The line that a talk is to show, until it did. */
export const sought = store<Sought | undefined>(undefined);

/** Where something that was said can be read. A talk that another app had with the agent has no page here. */
export function placeOf(hit: Hit): Partial<Route> | undefined {
  if (hit.conversation === fen.get()?.conversation) return { place: "" };
  return rows.get().has(hit.conversation) ? { place: "work", rest: [hit.conversation] } : undefined;
}

/** Has its talk show the line, once the user is there. */
export const seek = (hit: Hit, words: string): void => sought.set({ talk: hit.conversation, item: hit.id, words });
