// The way to what waits for the user, one after the other. The keys go to its card, whose buttons
// are the next stops from there.
import { into } from "../sky/ways.ts";
import { fen, talks } from "../state/home.ts";
import { note } from "../state/notes.ts";
import { callsCard } from "../state/wants.ts";
import { waiting } from "../state/works.ts";
import { route } from "./router.ts";

/** Goes to the next one, or the one before, and around the ends. */
export function nextNeed(by: 1 | -1): void {
  const own = fen.get()?.conversation;
  const waits = own !== undefined && talks.get().some((one) => one.id === own && one.agent?.status === "waiting");
  const all = [...(waits ? [own] : []), ...waiting.get()];
  if (all.length === 0) return note("Nobody needs you right now.");
  const { place, rest } = route.get();
  const at = all.indexOf((place === "work" ? rest[0] : place === "" ? own : undefined) ?? "");
  const id = all[at < 0 ? (by > 0 ? 0 : all.length - 1) : (at + by + all.length) % all.length] ?? "";
  callsCard.set(id);
  setTimeout(() => callsCard.set((now) => (now === id ? undefined : now)), 5000);
  into(id === own ? { place: "" } : { place: "work", rest: [id] });
}
