// A bent line, and a light that runs along it: where it is after a part of its way, in steps that
// the browser moves something by without asking the page again.

export type Point = { x: number; y: number };

/** A line, and the two handles that it is bent by. */
export type Line = { from: Point; to: Point; first: Point; second: Point };

/** Bent to one side by a part of its length, as what falls into a whirl comes in. */
export function whirled(from: Point, to: Point, part = 0.24): Line {
  const [x, y] = [to.x - from.x, to.y - from.y];
  const handle = { x: from.x + x / 2 - y * part, y: from.y + y / 2 + x * part };
  const near = (end: Point): Point => ({ x: end.x + ((handle.x - end.x) * 2) / 3, y: end.y + ((handle.y - end.y) * 2) / 3 });
  return { from, to, first: near(from), second: near(to) };
}

/** The line as a picture draws it. */
export function pathOf({ from, first, second, to }: Line): string {
  const at = ({ x, y }: Point) => `${x.toFixed(1)} ${y.toFixed(1)}`;
  return `M${at(from)}C${at(first)} ${at(second)} ${at(to)}`;
}

/** Where a line is after a part of its way. */
export function pointAt({ from, first, second, to }: Line, part: number): Point {
  const rest = 1 - part;
  const [a, b, c, d] = [rest ** 3, 3 * rest ** 2 * part, 3 * rest * part ** 2, part ** 3];
  return { x: a * from.x + b * first.x + c * second.x + d * to.x, y: a * from.y + b * first.y + c * second.y + d * to.y };
}

export type Step = Point & { /** The way that the line goes there, in radians. */ turn: number };

/** The way along a line in steps that are all as long, and how long the whole way is. */
export function course(line: Line, steps = 32): { steps: Step[]; length: number } {
  const fine = 200;
  const points = Array.from({ length: fine + 1 }, (_, at) => pointAt(line, at / fine));
  const lengths = [0];
  for (let at = 1; at <= fine; at += 1) {
    const [before, now] = [points[at - 1] as Point, points[at] as Point];
    lengths.push((lengths[at - 1] as number) + Math.hypot(now.x - before.x, now.y - before.y));
  }
  const length = lengths[fine] as number;
  let [at, turned] = [0, 0];
  const made = Array.from({ length: steps + 1 }, (_, step): Step => {
    const wanted = (length * step) / steps;
    while (at < fine - 1 && (lengths[at + 1] as number) < wanted) at += 1;
    const [before, next] = [points[at] as Point, points[at + 1] as Point];
    const [here, there] = [lengths[at] as number, lengths[at + 1] as number];
    const part = there > here ? Math.min(1, (wanted - here) / (there - here)) : 0;
    let turn = Math.atan2(next.y - before.y, next.x - before.x);
    // It turns on from where it was: never the long way round.
    while (turn - turned > Math.PI) turn -= 2 * Math.PI;
    while (turned - turn > Math.PI) turn += 2 * Math.PI;
    turned = turn;
    return { x: before.x + (next.x - before.x) * part, y: before.y + (next.y - before.y) * part, turn };
  });
  return { steps: made, length };
}

/** The light and its tail are so many pieces that follow each other, each fainter than the one before it. */
export const pieces = 7;

/** How long a piece is: the tail is a tenth to a third of the way, and best 110 points. */
export const pieceOf = (length: number): number => (Math.min(0.34, Math.max(0.1, 110 / Math.max(1, length))) * length) / pieces;

/** How a piece goes along its line. It comes and goes softly at the ends. */
export function runs({ steps }: { steps: readonly Step[] }): Keyframe[] {
  return steps.map(({ x, y, turn }, at) => {
    const part = at / (steps.length - 1);
    return {
      offset: part,
      transform: `translate(${x.toFixed(1)}px, ${y.toFixed(1)}px) rotate(${turn.toFixed(3)}rad)`,
      opacity: Math.min(1, part / 0.12, (1 - part) / 0.12).toFixed(2),
    };
  });
}
