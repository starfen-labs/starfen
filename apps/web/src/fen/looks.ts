// The Personal Agent as it looks right now: what it drew of itself, in the mood that it is in. What moves in a
// drawing is made into a round of small pictures once for each mood, when it is in that mood first.
import type { Drawn } from "../design/Face.tsx";
import type { Frames } from "../design/frames.ts";
import { Look } from "../kit/look.ts";
import { still } from "../platform/resting.ts";
import { look } from "../state/home.ts";
import { mood } from "../state/mood.ts";
import { derived, store } from "../state/store.ts";
import { address, dressed, held } from "./drawn.ts";

/** The pictures of one mood. `null` stands for a round that couldn't be made: the drawing moves by itself then. */
type Shot = { id: string; address: string; still: string; frames?: Frames | null };

const shots = store<{ of?: Look; made: ReadonlyMap<string, Shot> }>({ made: new Map() });

function shot(of: Look, shown: string): Shot {
  const known = shots.get();
  const found = known.of === of ? known.made.get(shown) : undefined;
  if (found) return found;
  const svg = dressed(of.svg, shown);
  return { id: `${of.drawnAt} ${shown}`, address: address(svg), still: address(held(svg)), ...(!Look.moves(of) && { frames: null }) };
}

/** A round takes some megabytes, so only those of its last moods are kept. */
const keep = (of: Look, shown: string, made: Shot) =>
  shots.set((now) => ({ of, made: new Map([...(now.of === of ? now.made : []), [shown, made] as const].slice(-6)) }));

let last: Drawn | undefined;

/** What it looks like now. Nothing until it drew itself. */
export const picture = derived([look, mood, shots, still], (): Drawn | undefined => {
  const of = look.get();
  if (!of) return (last = undefined);
  const shown = Look.shows(of, mood.get());
  const { frames, ...rest } = shot(of, shown);
  // It stays as it was until the round of the next is made. That takes a moment, once.
  if (last && frames === undefined && !still.get()) return last;
  // In what it said before, it holds still and tells no mood.
  const before = shot(of, Look.shows(of, "resting")).still;
  return (last = { ...rest, before, isDim: mood.get() === "asleep" && shown !== "asleep", ...(frames !== undefined && { frames }) });
});

/** Begins to make the rounds that are missing, one after the other, and none while everything holds still. */
export function playLooks(): void {
  let isBusy = false;
  const next = async () => {
    const of = look.get();
    if (isBusy || !of || still.get()) return;
    const shown = Look.shows(of, mood.get());
    const now = shot(of, shown);
    if (now.frames !== undefined) return;
    isBusy = true;
    // Without a line to fetch the maker, this one moves by itself too, and the next mood asks again.
    const frames = await import("./darkroom.ts").then(({ develop }) => develop(dressed(of.svg, shown), of.seconds)).catch(() => undefined);
    if (look.get() === of) keep(of, shown, { ...now, frames: frames ?? null });
    isBusy = false;
    void next();
  };
  for (const one of [look, mood, still]) one.subscribe(() => void next());
  void next();
}
