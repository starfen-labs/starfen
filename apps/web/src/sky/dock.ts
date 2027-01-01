// The devices in a row of glass under the horizon: it bends along the horizon, with the user in its
// middle. Near the pointer the marks grow, as in the Mac's Dock.
import type { Point } from "../design/paths.ts";
import { ground, type Frame } from "./frame.ts";

export type Mark = Point & { id: string; size: number };

export type Dock = {
  /** The devices that have a place, those first that are here now, and how many have none. */
  shown: readonly string[];
  more: number;
  /** Whether there is a place that adds a device. */
  adds: boolean;
  /** How large a mark is at rest, how far the user's own words reach from the middle, and how high the glass is. */
  size: number;
  core: number;
  high: number;
};

const gapOf = (size: number) => size * 0.26;
const inset = 11;
/** The more devices, the smaller their marks. */
const share = (count: number) => (count <= 4 ? 1 : count <= 8 ? 0.92 : 0.8);

/** The middle of the glass at a place of the window: it keeps its distance from the horizon. */
const line = (frame: Frame, high: number, x: number) => ground(frame, x) + frame.you.size * 0.56 + high / 2;

/** How many marks a side holds before the row leaves the window, with room for them to grow. */
function room(frame: Frame, size: number, core: number): number {
  const high = size + 14;
  let count = 0;
  while (count < 40) {
    const end = frame.width / 2 + core + inset + (count + 1) * (size + gapOf(size)) + (frame.isSmall ? 0 : size);
    if (end > frame.width - 8 || line(frame, high, end) + high / 2 > frame.height + 4) break;
    count += 1;
  }
  return count;
}

/** `words` is how wide the user's own words are. */
export function dockOf(frame: Frame, devices: readonly string[], words: number, adds: boolean): Dock {
  const core = Math.min(Math.max(34, words / 2 + 6), frame.isSmall ? 58 : 110);
  const places = devices.length + (adds ? 1 : 0);
  const wanted = frame.mark * share(devices.length);
  if (places <= 2 * room(frame, wanted, core)) return { shown: devices, more: 0, adds, size: wanted, core, high: wanted + 14 };
  // If they don't all fit, one mark more says how many there are besides.
  const least = frame.mark * share(Infinity);
  const shown = devices.slice(0, Math.max(0, 2 * room(frame, least, core) - (adds ? 2 : 1)));
  return { shown, more: devices.length - shown.length, adds, size: least, core, high: least + 14 };
}

/** How much the marks grow for a pointer: all the way on the glass, and less the farther it is above or below. */
function nearness(frame: Frame, { high }: Dock, pointer: Point): number {
  const far = Math.max(0, Math.abs(pointer.y - line(frame, high, pointer.x)) - high / 2 - 8);
  const part = Math.max(0, 1 - far / 46);
  return part * part * (3 - 2 * part);
}

/** The marks from the middle outwards, by turns to the left and to the right. */
export function marksOf(frame: Frame, dock: Dock, pointer?: Point): Mark[] {
  const sides: [string[], string[]] = [[], []];
  dock.shown.forEach((id, index) => (sides[index % 2] as string[]).push(id));
  if (dock.more > 0) sides[0].push("more");
  if (dock.adds) sides[1].push("add");
  const [middle, gap] = [frame.width / 2, gapOf(dock.size)];
  const pull = pointer ? nearness(frame, dock, pointer) : 0;
  return sides.flatMap((side, index) => {
    const way = index === 0 ? -1 : 1;
    let edge = middle + way * (dock.core + inset);
    return side.map((id, at): Mark => {
      const rest = middle + way * (dock.core + inset + at * (dock.size + gap) + dock.size / 2);
      const size = pointer && pull > 0 ? dock.size * (1 + 0.6 * pull * Math.exp(-(((rest - pointer.x) / 54) ** 2))) : dock.size;
      const x = edge + (way * size) / 2;
      edge += way * (size + gap);
      // They stand on the same line, and grow upwards from it.
      return { id, x, y: line(frame, dock.high, x) + dock.size / 2 - size / 2, size };
    });
  });
}

/** The glass around these marks: as high everywhere, round at its ends, and bent as the horizon is. */
export function band(frame: Frame, dock: Dock, marks: readonly Mark[]): string {
  const [middle, half, gap] = [frame.width / 2, dock.high / 2, gapOf(dock.size)];
  const left = Math.min(middle - dock.core, ...marks.map((mark) => mark.x - mark.size / 2)) - gap + half;
  const right = Math.max(middle + dock.core, ...marks.map((mark) => mark.x + mark.size / 2)) + gap - half;
  const steps = 24;
  const points = Array.from({ length: steps + 1 }, (_, step) => {
    const x = left + ((Math.max(right, left + 1) - left) * step) / steps;
    return { x, y: line(frame, dock.high, x) };
  });
  const edge = (all: readonly Point[], off: number) => all.map(({ x, y }) => `${x.toFixed(1)} ${(y + off).toFixed(1)}`).join("L");
  return `M${edge(points, -half)}A${half} ${half} 0 0 1 ${edge([points[steps] as Point], half)}L${edge(points.toReversed(), half)}A${half} ${half} 0 0 1 ${edge([points[0] as Point], -half)}Z`;
}
