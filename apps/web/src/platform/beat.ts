// The beat of all that moves all the time, such as the sky and the agent's face. What is drawn anew at the
// same moment costs the browser one picture of the page, however much of it there is.
import { still } from "./resting.ts";

const RATE = 20;
const all = new Set<(stamp: number) => void>();
let frame = 0;
let last = 0;

function tick(stamp: number): void {
  // Half a picture of the screen early is in time: they don't come to the millisecond.
  if (stamp - last >= 1000 / RATE - 8) {
    last = stamp;
    for (const one of [...all]) one(stamp);
  }
  frame = all.size > 0 ? requestAnimationFrame(tick) : 0;
}

/** Is called on each beat, twenty times a second, until the returned function is called. */
export function onBeat(does: (stamp: number) => void): () => void {
  all.add(does);
  if (frame === 0) frame = requestAnimationFrame(tick);
  return () => void all.delete(does);
}

/** What says that one has to wait, or goes a long way: its steps would be seen, so it has the pace of the screen. */
const quick = new Set(["turns", "film-turns", "runs-along", "ripples"]);

/** Keeps the lights that a style sheet moves without an end on the beat, and still while nothing is to move.
 * Each of them would have the page drawn for every picture of the screen. */
export function paceLights(): void {
  /** How far each one is ahead of the time that they all have. */
  const lights = new Map<CSSAnimation, number>();
  let [time, before] = [0, 0];
  let leaves: (() => void) | undefined;
  const goOn = () => {
    if (lights.size > 0 && !still.get()) leaves ??= onBeat(moves);
    else {
      leaves?.();
      leaves = undefined;
      before = 0;
    }
  };
  const moves = (stamp: number) => {
    time += before === 0 ? 0 : stamp - before;
    before = stamp;
    for (const [light, ahead] of lights) {
      if (light.playState === "idle") lights.delete(light);
      else light.currentTime = time + ahead;
    }
    goOn();
  };
  document.addEventListener("animationstart", ({ target, pseudoElement }) => {
    for (const one of (target as Element).getAnimations({ subtree: pseudoElement !== "" })) {
      if (!(one instanceof CSSAnimation) || lights.has(one) || quick.has(one.animationName) || one.effect?.getComputedTiming().iterations !== Infinity) continue;
      one.pause();
      lights.set(one, Number(one.currentTime) - time);
    }
    goOn();
  });
  still.subscribe(goOn);
}
