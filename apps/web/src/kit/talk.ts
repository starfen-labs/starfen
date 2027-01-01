// How what was said is laid out as a talk: which lines belong together, and where the time stands.

import { Clock } from "./clock.ts";
import { two } from "./swift.ts";

/** Who a line is from. `between` is for what neither said: a step, a card, a note. */
export type TalkSide = "you" | "them" | "between";

/** Where a line stands among the others. */
type TalkPlace = {
  /** Whether it is the first and the last of what one side said in a row. The last one carries the face. */
  isFirst: boolean;
  isLast: boolean;
  /** The time that stands above it, if one does, and whether the day is named with it. */
  above?: number;
  namesDay: boolean;
};

/** Seconds to count with: none below zero, no more than a hundred days, and none for what isn't a number. */
function whole(seconds: number): number {
  return Number.isFinite(seconds) ? Math.trunc(Math.min(Math.max(0, seconds), 8_640_000)) : 0;
}

export const Talk = {
  /** For how many seconds nobody says anything before the time stands in the talk again. */
  pause: 10 * 60,

  /** The place of every line. A time stands above the first line that has one, after a pause, and on a new day.
   * What one side says in a row belongs together, until the other speaks, something stands between, or a time does. */
  places(lines: readonly { side: TalkSide; time?: number }[], clock: Clock): TalkPlace[] {
    const places: TalkPlace[] = lines.map(() => ({ isFirst: true, isLast: true, namesDay: false }));
    let last: number | undefined;
    lines.forEach((line, index) => {
      const [time, place] = [line.time, places[index]];
      if (time === undefined || !place) return;
      const isNewDay = last === undefined || !Clock.isSameDay(clock, last, time);
      if (isNewDay || (time - (last ?? time)) / 1000 >= Talk.pause) {
        place.above = time;
        place.namesDay = isNewDay;
      }
      last = time;
    });
    lines.forEach((line, index) => {
      const place = places[index];
      if (line.side === "between" || !place) return;
      const before = lines[index - 1]?.side ?? "between";
      const after = lines[index + 1]?.side ?? "between";
      place.isFirst = before !== line.side || place.above !== undefined;
      place.isLast = after !== line.side || places[index + 1]?.above !== undefined;
    });
    return places;
  },

  /** The day as it stands in a talk: Today, Yesterday, or the day by its name. */
  day(date: number, clock: Clock): string {
    const days = Clock.daysFromNow(clock, date);
    if (days === 0) return "Today";
    return days === -1 ? "Yesterday" : Clock.shortDay(clock, date);
  },

  /** How long something has taken so far, as a stopwatch shows it: 0:42, 12:05, 1:02:03. */
  stopwatch(seconds: number): string {
    const all = whole(seconds);
    const [hours, minutes, rest] = [Math.trunc(all / 3600), Math.trunc(all / 60) % 60, all % 60];
    return hours > 0 ? `${hours}:${two(minutes)}:${two(rest)}` : `${minutes}:${two(rest)}`;
  },
};

