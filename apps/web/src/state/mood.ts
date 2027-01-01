// How the Personal Agent is right now, by a name that its picture can have a look for: what goes on in its
// talk, or else what it said of itself.
import { Look, type Feeling } from "../kit/look.ts";
import { WorkState } from "../kit/work.ts";
import { phase } from "../talk/rows.ts";
import { fen, talks } from "./home.ts";
import { derived, store } from "./store.ts";
import { talkOf } from "./talk.ts";

/** A state of its own that it is in while it has nothing to do. */
export const feeling = store<Feeling | undefined>(undefined);
let ends: ReturnType<typeof setTimeout> | undefined;

/** Takes what it said of itself, until that is over. */
export function feel(now: Feeling | undefined): void {
  clearTimeout(ends);
  feeling.set(now);
  if (now) ends = setTimeout(() => feeling.set(undefined), now.until - Date.now());
}

/** What its own talk tells while something goes on in it. That is more than its status says, and sooner. */
const act = store("");
let [followed, stops] = ["", (): void => undefined];

function follow(): void {
  const id = fen.get()?.conversation ?? "";
  if (id === followed) return;
  stops();
  followed = id;
  const talk = talkOf(id);
  const hears = () => {
    const { work } = talk.get();
    const now = phase(work);
    act.set(!WorkState.isWorking(work.state) ? "" : now === "thinking" || now === "talking" ? now : "working");
  };
  stops = talk.subscribe(hears);
  hears();
}

fen.subscribe(follow);

export const mood = derived([talks, fen, feeling, act], () => {
  const own = talks.get().find((talk) => talk.id === fen.get()?.conversation);
  const now = Look.mood(own?.agent?.status ?? "", act.get());
  return now === "resting" ? (feeling.get()?.mood ?? now) : now;
});
