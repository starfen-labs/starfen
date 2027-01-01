// What the computer tells about itself and its agents, kept as it was heard last. The page shows
// this, and `live.ts` keeps it true.

import { device } from "../api/here.ts";
import type { Conversation, Machine, Model, Personal } from "../api/wire.ts";
import type { Look } from "../kit/look.ts";
import { whole } from "../text/bind.ts";
import { kept } from "./kept.ts";
import { derived, store } from "./store.ts";

export const machine = store<Machine | undefined>(undefined);
/** Every agent of this computer, the Personal Agent first. */
export const models = store<readonly Model[]>([]);
export const fen = store<Personal | undefined>(undefined);
/** The picture that the Personal Agent drew of itself, if it did. */
export const look = store<Look | undefined>(undefined);
/** Every conversation, the newest first, each with what its agent does right now. */
export const talks = store<readonly Conversation[]>([]);
/** Whether the server answers. What is shown while it doesn't is how things were. */
export const reach = store<"fine" | "away">("fine");
/** How often the server came back after it was away. What a view asked for only once is asked for again then. */
export const returns = store(0);
reach.subscribe(() => reach.get() === "fine" && returns.set((count) => count + 1));
/** Whether the first look at everything is over, so that nothing is taken for empty too early. */
export const known = store(false);

const homeBefore = kept("home", "");
/** The user's home on that computer, from which folders are named. Until that is told, it is where it was last time. */
export const homePath = derived([machine], () => machine.get()?.home ?? homeBefore.get());
homePath.subscribe(() => homeBefore.set(homePath.get()));

/** What the Personal Agent is called: the name it was given, or Starfen until then. The first is as it is
 * written, for what isn't only read. */
export const ownName = (): string => fen.get()?.called || fen.get()?.name || "Starfen";
export const fenName = derived([fen], () => whole(ownName()));

/** The conversations that are work for a Working Agent: all but the Personal Agent's own. */
export const works = derived([talks, fen], () => {
  const own = fen.get()?.conversation;
  return talks.get().filter((talk) => talk.id !== own && talk.metadata["agent"] !== "personal");
});

/** The clock of the computer that Starfen runs on: times are told as they are there. */
export function clock(now: number = Date.now()): { timeZone: string; now: number } {
  const there = machine.get();
  const timeZone = there?.time_zone || there?.host_time_zone || new Intl.DateTimeFormat().resolvedOptions().timeZone;
  return { timeZone, now };
}

/** What the computer is called, as the one who let this browser in called it. */
export const homeName = derived([device], () => {
  const named = device.get().server?.name;
  if (named) return whole(named);
  return location.hostname === "127.0.0.1" ? "This computer" : location.hostname;
});
