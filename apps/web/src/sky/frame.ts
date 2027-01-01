// Where everything is in the sky, for a window of any size. A wide one has the work at the left and
// right of the Personal Agent, as in the Mac app. A tall one has it between the agent and the user.
import type { Point } from "../design/paths.ts";
import { isRight, isUpper, type Slot } from "./map.ts";

export type Seat = {
  x: number;
  y: number;
  width: number;
  /** How high it is where that is set, so that a thread knows its edges. Else it is as high as what it says. */
  height?: number;
  /** How far down a thread meets the side of the card that faces the middle. */
  meets: number;
  /** How it is turned in space, how much it goes with the pointer, and how slowly it floats. */
  turn: number;
  tilt: number;
  depth: number;
  floats: number;
};

export type Frame = {
  width: number;
  height: number;
  shape: "wide" | "tall";
  /** Whether a card has room for its title and how it stands, and no more. */
  isSmall: boolean;
  /** How large the design is drawn. Letters keep their size. */
  scale: number;
  fen: Point & { size: number };
  you: Point & { size: number };
  /** The dock: how large a mark is with few devices, and how far below the horizon the glass begins. */
  mark: number;
  seats: Record<Slot, Seat>;
};

const clamp = (value: number, least: number, most: number) => Math.min(most, Math.max(least, value));

/** The Mac app's design, 1400 by 830. */
const design = { width: 1400, height: 830 };
const wideSeats: Record<Slot, Omit<Seat, "height">> = {
  upperLeft: { x: 64, y: 124, width: 300, meets: 104, turn: 10, tilt: 2, depth: 30, floats: 7.5 },
  lowerLeft: { x: 104, y: 484, width: 268, meets: 90, turn: 10, tilt: -2, depth: 14, floats: 9 },
  upperRight: { x: 1040, y: 112, width: 296, meets: 104, turn: -10, tilt: 2, depth: 24, floats: 8.2 },
  lowerRight: { x: 1010, y: 458, width: 304, meets: 100, turn: -10, tilt: -2, depth: 36, floats: 6.4 },
};

/** How high a small card is, and how much room the user's devices need under the user. */
const small = 104;
const below = { small: 88, large: 94 };

function wide(width: number, height: number): Frame {
  const scale = clamp(Math.min(width / design.width, height / design.height), 0.74, 1.2);
  const [x, y] = [width / design.width, height / design.height];
  const seats = {} as Record<Slot, Seat>;
  for (const [slot, seat] of Object.entries(wideSeats) as [Slot, Seat][]) {
    const wanted = Math.max(248, seat.width * scale);
    seats[slot] = { ...seat, width: wanted, y: seat.y * y, x: isRight(slot) ? (seat.x + seat.width) * x - wanted : seat.x * x };
  }
  const size = 128 * scale;
  return {
    width, height, shape: "wide", isSmall: false, scale, seats, mark: 36,
    fen: { x: width / 2, y: 308 * y + size / 2, size },
    you: { x: width / 2, y: 676 * y + 25 * scale, size: 50 * scale },
  };
}

/** A low window, such as a phone that lies on its side: the same places, with small cards. */
function low(width: number, height: number): Frame {
  const [head, you] = [54, 36];
  const spare = Math.max(6, height - below.small - you - head - 2 * small);
  const seats = {} as Record<Slot, Seat>;
  for (const [slot, seat] of Object.entries(wideSeats) as [Slot, Seat][]) {
    const wanted = clamp(width * 0.27, 170, 250);
    const row = isUpper(slot) ? 0 : small + Math.min(spare, 28);
    seats[slot] = { ...seat, turn: 0, tilt: 0, width: wanted, height: small, meets: small / 2, y: head + row, x: isRight(slot) ? width * 0.96 - wanted : width * 0.04 };
  }
  const size = clamp(height * 0.2, 52, 90);
  return {
    width, height, shape: "wide", isSmall: true, scale: 0.8, seats, mark: 36,
    fen: { x: width / 2, y: head + size / 2, size },
    you: { x: width / 2, y: height - below.small - you / 2, size: you },
  };
}

/** A tall window from top to bottom: the agent, up to two rows of work, the user, and their devices. */
function tall(width: number, height: number, taken: readonly Slot[]): Frame {
  const isSmall = width < 700;
  const [head, gap] = isSmall ? [54, 12] : [76, 24];
  const high = isSmall ? small : 208;
  const rows = [taken.some(isUpper), taken.some((slot) => !isUpper(slot))];
  const size = clamp(height * 0.115, 58, 124);
  const words = isSmall ? 54 : 66;
  const you = isSmall ? 42 : 50;
  const under = isSmall ? below.small : below.large;
  const count = rows.filter(Boolean).length;
  const rest = Math.max(0, height - head - size - words - count * high - you - under);
  // The room that is left over lies above, between and below the rows, and most of it near the user.
  const parts = [1, ...Array<number>(Math.max(0, count - 1)).fill(0.6), 1.3];
  const share = rest / parts.reduce((sum, part) => sum + part, 0);
  const spans = parts.map((part) => Math.min(part * share, isSmall ? 96 : 150));
  const loose = rest - spans.reduce((sum, span) => sum + span, 0);
  const fen = head + loose * 0.4;
  let y = fen + size + words + (spans[0] ?? 0);
  const tops = rows.map((isThere, row) => {
    const top = y;
    if (isThere) y += high + (spans[row === 0 && rows[1] ? 1 : spans.length - 1] ?? 0);
    return top;
  });
  const wanted = Math.min(isSmall ? 240 : 330, (width - 3 * gap) / 2);
  const seats = {} as Record<Slot, Seat>;
  for (const [slot, seat] of Object.entries(wideSeats) as [Slot, Seat][]) {
    const row = isUpper(slot) ? 0 : 1;
    // Alone in its row it stands in the middle.
    const isAlone = taken.filter((one) => isUpper(one) === isUpper(slot)).length < 2;
    const middle = isAlone ? width / 2 : width / 2 + ((wanted + gap) / 2) * (isRight(slot) ? 1 : -1);
    seats[slot] = {
      ...seat, x: middle - wanted / 2, y: tops[row] ?? 0, width: wanted, height: high, meets: high / 2,
      turn: isAlone ? 0 : seat.turn * (isSmall ? 0 : 0.4), tilt: 0, depth: seat.depth * 0.4,
    };
  }
  return {
    width, height, shape: "tall", isSmall, scale: isSmall ? 0.92 : 1, seats, mark: isSmall ? 40 : 38,
    fen: { x: width / 2, y: fen + size / 2, size },
    you: { x: width / 2, y: height - under - you / 2, size: you },
  };
}

/** `taken` are the places that something is at: a tall window leaves no room for those that nothing is at. */
export function frameOf(width: number, height: number, taken: readonly Slot[]): Frame {
  if (width >= 880 && height >= 520 && width > height * 0.95) return wide(width, height);
  return width > height * 1.25 ? low(width, height) : tall(width, height, taken);
}

/** The horizon is the top of a wide circle: how much deeper it is at a place than in its middle. */
function drops({ width, height, shape }: Frame, x: number): number {
  const drop = shape === "wide" ? (188 / design.height) * height : width * 0.07;
  const radius = ((width / 2) ** 2 + drop ** 2) / (2 * drop);
  return radius - Math.sqrt(Math.max(0, radius ** 2 - (x - width / 2) ** 2));
}

/** How high the ground is at a place. The user stands on it, a little behind the line. */
export const ground = (frame: Frame, x: number): number => frame.you.y + frame.you.size * 0.18 + drops(frame, x);

/** The horizon as a line, from the one edge of the window to the other and a little beyond. */
export function horizon(frame: Frame, beyond = 24): string {
  const steps = 48;
  const [from, across] = [-beyond, frame.width + 2 * beyond];
  return Array.from({ length: steps + 1 }, (_, step) => {
    const x = from + (across * step) / steps;
    return `${step === 0 ? "M" : "L"}${x.toFixed(1)} ${ground(frame, x).toFixed(1)}`;
  }).join("");
}
