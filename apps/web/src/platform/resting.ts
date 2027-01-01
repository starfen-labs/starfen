// Whether nobody has touched this device for a while. What moves all the time holds still then, as it
// does for whoever wants less motion.
import { derived, store } from "../state/store.ts";
import { moves } from "./look.ts";

const ALONE = 120_000;

export const resting = store(false);

const less = globalThis.matchMedia?.("(prefers-reduced-motion: reduce)");
const calm = store(less?.matches ?? false);
less?.addEventListener("change", () => calm.set(less.matches));

/** Whether what moves all the time is to hold still. */
export const still = derived([resting, moves, calm], () => resting.get() || !moves.get() || calm.get());

let timer = 0;
const heard = ["pointerdown", "pointermove", "keydown", "wheel", "touchstart"] as const;

function touched(): void {
  clearTimeout(timer);
  timer = window.setTimeout(() => resting.set(true), ALONE);
  resting.set(false);
}

/** Begins to look for hands. */
export function watchHands(): void {
  for (const kind of heard) addEventListener(kind, touched, { passive: true });
  touched();
}
