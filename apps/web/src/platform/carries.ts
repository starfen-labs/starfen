// Something that is taken with the pointer and put down elsewhere. It is in the hand once the
// pointer went a little way with it: until then a press is a press.

import { knock } from "./knocks.ts";

export type Carry = {
  /** Whether it can be carried from here. */
  lifts: (x: number, y: number) => boolean;
  moves: (x: number, y: number) => void;
  /** The hand let go of it. If it was given up, it goes back to where it was. */
  ends: (isGivenUp: boolean) => void;
  /** For each picture while it is in the hand, with the time since the last one, so that a list can go on near its edge. */
  passes?: (x: number, y: number, time: number) => void;
};

const far = 5;

export function carries(down: PointerEvent, { lifts, moves, ends, passes }: Carry): void {
  if (down.button !== 0 || !down.isPrimary) return;
  const stop = new AbortController();
  const how = { signal: stop.signal, capture: true };
  let [x, y, isHeld, last] = [down.clientX, down.clientY, false, 0];

  const picture = (now: number) => {
    if (stop.signal.aborted) return;
    passes?.(x, y, last === 0 ? 0 : Math.min(50, now - last));
    last = now;
    requestAnimationFrame(picture);
  };
  const over = (isGivenUp: boolean) => {
    stop.abort();
    if (!isHeld) return;
    delete document.documentElement.dataset["carries"];
    // The click that ends with this isn't one.
    const click = (event: Event) => (event.preventDefault(), event.stopPropagation());
    addEventListener("click", click, { capture: true, once: true });
    setTimeout(() => removeEventListener("click", click, { capture: true }));
    ends(isGivenUp);
  };

  addEventListener("pointermove", (event) => {
    if (event.pointerId !== down.pointerId) return;
    [x, y] = [event.clientX, event.clientY];
    if (!isHeld) {
      if (Math.hypot(x - down.clientX, y - down.clientY) < far) return;
      if (!lifts(down.clientX, down.clientY)) return stop.abort();
      isHeld = true;
      knock();
      document.documentElement.dataset["carries"] = "";
      if (passes) requestAnimationFrame(picture);
    }
    moves(x, y);
  }, how);
  addEventListener("pointerup", (event) => event.pointerId === down.pointerId && over(false), how);
  addEventListener("pointercancel", (event) => event.pointerId === down.pointerId && over(true), how);
  addEventListener("keydown", (event) => {
    if (!isHeld || event.key !== "Escape") return;
    event.preventDefault();
    event.stopPropagation();
    over(true);
  }, how);
}
