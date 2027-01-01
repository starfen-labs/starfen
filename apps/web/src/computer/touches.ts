// What fingers do on a screen that was made for a mouse: they tap, slide, rest and then drag, and two of them tap,
// go together, or part. What each of that means there, the deeds say. Places are those of the page.

export type Deeds = {
  click(x: number, y: number, isRight: boolean): void;
  /** The left button is held there, and is pulled along. */
  hold(x: number, y: number): void;
  pull(x: number, y: number, dx: number, dy: number): void;
  /** A finger that rested or pulled does so no longer, and nothing is held. */
  drop(): void;
  /** So many fingers went so far together, or were so fast when they left, in pixels of a second. */
  roll(x: number, y: number, dx: number, dy: number, fingers: 1 | 2): void;
  fling(x: number, y: number, vx: number, vy: number, fingers: 1 | 2): void;
  /** Two fingers are so much farther apart around this point, and went so far together. */
  zoom(by: number, x: number, y: number, dx: number, dy: number): void;
  /** A finger rested long enough for something else than a tap. */
  rests(x: number, y: number): void;
};

type Point = { x: number; y: number };
/** Two fingers are at nothing yet, until they go somewhere together or apart. */
type Mode = "none" | "tap" | "roll" | "rest" | "pull" | "two" | "both" | "zoom";

/** How far a finger trembles, how long one rests until it means it, and what makes two taps one double click. */
const [still, long, again, near] = [9, 420, 380, 26];
/** How much two fingers part until they look closer, and how long they are down at most for a click. */
const [parted, short] = [14, 350];

const middle = (one: Point, other: Point): Point => ({ x: (one.x + other.x) / 2, y: (one.y + other.y) / 2 });
const apart = (one: Point, other: Point) => Math.hypot(one.x - other.x, one.y - other.y);

export class Touches {
  /** Whether a finger that comes back right after a tap drags, as it does on a trackpad. */
  isPad = false;
  readonly #deeds: Deeds;
  readonly #later: (then: () => void, time: number) => () => void;
  readonly #fingers = new Map<number, Point>();
  #mode: Mode = "none";
  /** Where one finger began, or the middle of two and how far they were apart. */
  #start: Point & { time: number; apart: number } = { x: 0, y: 0, time: 0, apart: 0 };
  #speed: Point = { x: 0, y: 0 };
  #time = 0;
  #tapped: (Point & { time: number }) | undefined;
  #forget: () => void = () => undefined;

  constructor(deeds: Deeds, later: (then: () => void, time: number) => () => void) {
    this.#deeds = deeds;
    this.#later = later;
  }

  down(id: number, x: number, y: number, time: number): void {
    this.#fingers.set(id, { x, y });
    this.#forget();
    [this.#speed, this.#time] = [{ x: 0, y: 0 }, time];
    if (this.#fingers.size > 1) {
      if (this.#mode === "pull" || this.#mode === "rest") this.#deeds.drop();
      const [one, other] = [...this.#fingers.values()] as [Point, Point];
      this.#mode = this.#fingers.size === 2 ? "two" : "none";
      this.#start = { ...middle(one, other), time, apart: apart(one, other) };
      return;
    }
    this.#mode = "tap";
    this.#start = { x, y, time, apart: 0 };
    this.#forget = this.#later(() => {
      if (this.#mode !== "tap") return;
      this.#mode = "rest";
      this.#deeds.rests(x, y);
    }, long);
  }

  move(id: number, x: number, y: number, time: number): void {
    const was = this.#fingers.get(id);
    if (!was) return;
    this.#fingers.set(id, { x, y });
    if (this.#mode === "two" || this.#mode === "both" || this.#mode === "zoom") return this.#two(id, was, { x, y }, time);
    const isAway = apart(this.#start, { x, y }) > still;
    if (isAway && (this.#mode === "tap" || this.#mode === "rest")) {
      this.#forget();
      const isHeld = this.#mode === "rest" || (this.isPad && this.#isAgain(this.#start.time));
      this.#mode = isHeld ? "pull" : "roll";
      this.#tapped = undefined;
      if (isHeld) this.#deeds.hold(this.#start.x, this.#start.y);
    }
    if (this.#mode === "pull") this.#deeds.pull(x, y, x - was.x, y - was.y);
    if (this.#mode !== "roll") return;
    this.#hurries(x - was.x, y - was.y, time);
    this.#deeds.roll(this.#start.x, this.#start.y, x - was.x, y - was.y, 1);
  }

  up(id: number, time: number): void {
    const at = this.#fingers.get(id);
    this.#fingers.delete(id);
    this.#forget();
    const [mode, start, speed] = [this.#mode, this.#start, this.#speed];
    // After two fingers, the one that is left does nothing more.
    this.#mode = "none";
    if (!at) return;
    if (mode === "tap") this.#tap(time);
    else if (mode === "rest" || (mode === "two" && time - start.time < short)) this.#deeds.click(start.x, start.y, true);
    else if (mode === "pull") this.#deeds.drop();
    else if ((mode === "roll" || mode === "both") && time - this.#time < 60) this.#deeds.fling(start.x, start.y, speed.x, speed.y, mode === "roll" ? 1 : 2);
  }

  cancel(): void {
    this.#forget();
    if (this.#mode === "pull" || this.#mode === "rest") this.#deeds.drop();
    this.#fingers.clear();
    this.#mode = "none";
  }

  #two(id: number, was: Point, now: Point, time: number): void {
    const other = [...this.#fingers].find(([one]) => one !== id)?.[1];
    if (!other) return;
    const [before, at] = [middle(was, other), middle(now, other)];
    if (this.#mode === "two") {
      if (Math.abs(apart(now, other) - this.#start.apart) > parted) this.#mode = "zoom";
      else if (apart(at, this.#start) > still) this.#mode = "both";
    }
    const [dx, dy] = [at.x - before.x, at.y - before.y];
    if (this.#mode === "zoom") this.#deeds.zoom(apart(now, other) / Math.max(1, apart(was, other)), at.x, at.y, dx, dy);
    if (this.#mode !== "both") return;
    this.#hurries(dx, dy, time);
    this.#deeds.roll(this.#start.x, this.#start.y, dx, dy, 2);
  }

  /** The last moves count the most, so that a finger that stopped before it left flings nothing. */
  #hurries(dx: number, dy: number, time: number): void {
    const passed = Math.max(1, time - this.#time) / 1000;
    this.#time = time;
    this.#speed = { x: this.#speed.x * 0.4 + (dx / passed) * 0.6, y: this.#speed.y * 0.4 + (dy / passed) * 0.6 };
  }

  #isAgain(time: number): boolean {
    return this.#tapped !== undefined && time - this.#tapped.time < again && apart(this.#tapped, this.#start) < near;
  }

  /** Two taps close to each other are at the very same place, as the other computer takes only that for a double click. */
  #tap(time: number): void {
    const isAgain = this.#isAgain(time);
    const { x, y } = (isAgain && this.#tapped) || this.#start;
    this.#tapped = isAgain ? undefined : { x, y, time };
    this.#deeds.click(x, y, false);
  }
}
