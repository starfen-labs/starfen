// The lines between the things in the sky: who gave what to whom, and who waits for whom. Along
// those where something goes on a light runs.
import type { Line, Point } from "../design/paths.ts";
import type { Frame } from "./frame.ts";
import { isRight, isUpper, type Place, type Slot, type Standing } from "./map.ts";

/** `plain` is as it is. `quiet` tells of something by the way, and fades towards both ends. Along `live` a light runs. */
export type ThreadKind = "plain" | "quiet" | "live";
export type Tone = "ink" | "green" | "violet" | "ember";

export type Thread = Line & {
  id: string;
  kind: ThreadKind;
  /** Its colour at the beginning, and at the end. */
  begins: Tone;
  ends: Tone;
  label: string;
  standing?: Standing;
};

type Bend = readonly [number, number, number, number];

/** A line that is bent by parts of the way across and down. */
function bent(from: Point, to: Point, [a, b, c, d]: Bend): Line {
  const [x, y] = [to.x - from.x, to.y - from.y];
  return { from, to, first: { x: from.x + x * a, y: from.y + y * b }, second: { x: from.x + x * c, y: from.y + y * d } };
}

/** In a tall window lines hang: they leave straight up or down, and come the same way. */
const hangs = (from: Point, to: Point) => bent(from, to, [0, 0.55, 1, 0.42]);

/** Where a line meets the card of a place: at its side, or at its edge where the line comes from. */
function meets({ shape, seats }: Frame, slot: Slot, from: "above" | "below"): Point {
  const seat = seats[slot];
  if (shape === "wide") return { x: isRight(slot) ? seat.x - 2 : seat.x + seat.width + 2, y: seat.y + seat.meets };
  return { x: seat.x + seat.width / 2, y: from === "above" ? seat.y - 2 : seat.y + (seat.height ?? 0) + 2 };
}

export function threadsOf(frame: Frame, places: readonly Place[], words: { asked?: string; given?: (place: Place) => string }): Thread[] {
  const { fen, you, scale, shape } = frame;
  const isWide = shape === "wide";
  const under = { x: fen.x, y: fen.y + fen.size / 2 + (isWide ? 70 * scale : frame.isSmall ? 56 : 66) };
  const above = { x: you.x, y: you.y - you.size * 0.66 };
  const threads: Thread[] = [];
  // The one between the user and the agent goes straight up, unless a card stands in its way.
  const isFree = places.every(({ slot }) => frame.seats[slot].x > fen.x || frame.seats[slot].x + frame.seats[slot].width < fen.x);
  if (isFree) threads.push({ id: "asked", kind: "quiet", ...bent(above, under, [0, 0.33, 0, 0.66]), begins: "ink", ends: "ink", label: words.asked ? `“${words.asked}”` : "" });
  for (const { slot, standing, isLed, pile } of places) {
    const side = isRight(slot) ? 1 : -1;
    const id = slot;
    const isHigh = isUpper(slot);
    const fromFen = isWide ? { x: fen.x + side * fen.size * 0.45, y: fen.y + (isHigh ? -20 : 34) * scale } : { x: under.x + side * 16, y: under.y };
    const fromYou = isWide ? { x: you.x + side * you.size * 0.72, y: you.y - 7 * scale } : { x: you.x + side * you.size * 0.62, y: you.y - you.size * 0.3 };
    const [top, bottom] = [meets(frame, slot, "above"), meets(frame, slot, "below")];
    const toUser = (from: Point, to: Point, bend: Bend) => (isWide ? bent(from, to, bend) : hangs(from, to));
    if (pile.length === 0) {
      threads.push({ id, kind: "plain", ...(isWide ? bent(fromFen, top, [0.3, 0.18, 0.62, 0.85]) : hangs(fromFen, top)), begins: "violet", ends: "violet", label: "its own computer", standing });
    } else if (standing === "needsYou") {
      threads.push({ id, kind: "live", ...toUser(bottom, fromYou, isHigh ? [0.4, 0.2, 0.9, 0.6] : [0.29, 0.44, 0.62, 0.91]), begins: "ember", ends: "ember", label: "needs you", standing });
    } else {
      const isLive = standing === "working";
      const bend: Bend = isLed ? [0.3, isHigh ? 0.18 : 0.2, isHigh ? 0.62 : 0.6, isHigh ? 0.85 : 0.9] : isHigh ? [0.1, 0.4, 0.6, 0.8] : [0.07, 0.48, 0.45, 0.73];
      threads.push({
        id, kind: isLive ? "live" : "plain", ...(isLed ? (isWide ? bent(fromFen, top, bend) : hangs(fromFen, top)) : toUser(fromYou, bottom, bend)),
        begins: isLive && isLed ? "violet" : "ink", ends: isLive ? "green" : "ink",
        label: isLive && isLed ? (words.given?.({ slot, standing, isLed, pile }) ?? "") : "", standing,
      });
    }
  }
  return threads;
}
