// How hard an agent thinks. Each level is another world, and the way from the first to the last is
// one flight: what a level is called, how far the flight is there, and the light that flies.
import { Thinking } from "./thinking.ts";

/** One of the levels that a model can think at. */
export type EffortLevel = {
  id: string;
  title: string;
  /** What it means. */
  about: string;
  /** How far the flight is there. The least that really thinks sets off at 0, and the most there is
   * has come to the end, at 4. What thinks next to nothing is still before dawn. */
  stage: number;
};

const words: Record<string, readonly [title: string, about: string]> = {
  none: ["None", "Answers right away, without thinking."],
  minimal: ["Minimal", "A quick thought, if any."],
  low: ["Low", "Quick answers."],
  medium: ["Medium", "For most things."],
  high: ["High", "Thinks it through first."],
  xhigh: ["X-high", "Digs deep. Takes a while."],
  max: ["Max", "All it has. Takes longest, uses the most."],
};

const before: Record<string, number> = { none: -2, minimal: -1 };

export const EffortLevel = {
  /** What one is called. A name that nobody knows here stays the server's. */
  title(id: string): string {
    return words[id]?.[0] ?? id;
  },

  /** The levels that there are, by the names that servers have for them, the least first. Names that nobody knows are left out. */
  levels(ids: readonly string[]): EffortLevel[] {
    const known = Thinking.allEfforts.filter((id) => ids.includes(id));
    const last = known.filter((id) => before[id] === undefined).length - 1;
    let place = 0;
    return known.map((id) => {
      const [title, about] = words[id] ?? [id, ""];
      // Each of them is at one of the worlds on the way, also where there are fewer than those.
      const stage = before[id] ?? (last > 0 ? Math.round((place++ * 4) / last) : 4);
      return { id, title, about, stage };
    });
  },
};

/** The light that flies from level to level: a spring carries it, and holds it tighter while it is in a hand. */
export class EffortFlight {
  static readonly longAgo = 9;

  /** How far it is between the first level, at 0, and the last one, at 1. */
  place: number;
  /** How fast it flies: 1 is all the way in a second. */
  speed = 0;
  /** How many seconds ago it came to the end. Long ago, if it isn't there. */
  arrived = EffortFlight.longAgo;

  constructor(place: number) {
    this.place = place;
  }

  /** Whether nothing of it moves anymore, but for what always does. */
  isThere(goal: number): boolean {
    return Math.abs(goal - this.place) < 0.0004 && Math.abs(this.speed) < 0.004;
  }

  /** Flies on for a moment. True if it came to the end in it. */
  fly(goal: number, isHeld: boolean, seconds: number): boolean {
    const from = this.place;
    const [pull, drag] = isHeld ? [700, 52] : [150, 23];
    // In small steps, as a spring this tight would fling it off in one that is late.
    const steps = Math.max(4, Math.ceil(seconds / 0.0045));
    const step = seconds / steps;
    for (let count = 0; count < steps; count += 1) {
      this.speed += ((goal - this.place) * pull - this.speed * drag) * step;
      this.place += this.speed * step;
    }
    if (this.isThere(goal)) [this.place, this.speed] = [goal, 0];
    if (this.place < 0.9) this.arrived = EffortFlight.longAgo;
    const arrives = from < 0.985 && this.place >= 0.985 && goal > 0.9;
    if (arrives) this.arrived = 0;
    else this.arrived = Math.min(EffortFlight.longAgo, this.arrived + seconds);
    return arrives;
  }

  /** How far the flight is where the light is now, among the stages of the levels. */
  static stage(place: number, stages: readonly number[]): number {
    const way = Math.min(1, Math.max(0, place)) * (stages.length - 1);
    const from = Math.floor(way);
    const [here, next] = [stages[from], stages[from + 1]];
    if (here === undefined) return 0;
    return next === undefined ? here : here + (next - here) * (way - from);
  }
}
