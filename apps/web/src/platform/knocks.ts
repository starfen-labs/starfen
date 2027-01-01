// What a finger feels. A phone with Android shakes when a page asks for it, and the more, the longer it does.
// Safari never does by itself, but it ticks each time a finger pushes one of its own switches over.
import { scroller } from "./viewport.ts";

/** Whether this browser has such a switch, and nothing better. */
export const hasTicks = typeof HTMLInputElement !== "undefined" && "switch" in HTMLInputElement.prototype && typeof navigator.vibrate !== "function";

/** Safari goes along with a finger only once that has been on the switch for a moment. */
const wait = 210;
/** How many ticks are still to come, from when on they can, and when it is too late for them. */
let [left, from, until] = [0, 0, 0];

/** One knock. The stronger it is, from 0 to 1, the longer it lasts, or the more ticks it is made of. */
export function knock(strength = 0): void {
  const far = Math.min(1, Math.max(0, strength));
  navigator.vibrate?.(Math.round(8 + 22 * far));
  [left, until] = [1 + Math.round(4 * far), Math.max(performance.now(), from) + 120];
}

/** A switch is felt where it turns, whichever page it is on. */
export function feelSwitches(): void {
  addEventListener("click", ({ target }) => target instanceof Element && target.closest("[role=switch]:not(:disabled)") && knock());
}

/** Lets an unseen switch tick for `knock` while a finger is on it: its middle is put to the other side of the finger for each. */
export function ticks(input: HTMLInputElement | null): (() => void) | undefined {
  if (!input) return undefined;
  /** Much longer than it is tall, so that it is turned at its middle, however a finger came to it. */
  const long = 800;
  const stop = new AbortController();
  const how = { signal: stop.signal, passive: true };
  let isOver = false;
  let page: { box: Element | undefined; x: number; y: number; at: number; speed: number; goes: boolean | undefined } | undefined;

  const lies = (x: number) => {
    input.style.left = `${x - input.parentElement!.getBoundingClientRect().left - long * (isOver ? 0.75 : 0.25)}px`;
    // Safari looks where it lies right after this, and has to find it there.
    input.getBoundingClientRect();
  };
  const down = (x: number, after: number) => {
    [isOver, left, from] = [false, 0, performance.now() + after];
    input.style.width = `${long}px`;
    lies(x);
  };
  const moved = (x: number) => {
    const now = performance.now();
    if (left > 0 && now >= from && now < until) [isOver, left] = [!isOver, left - 1];
    lies(x);
  };
  const up = () =>
    setTimeout(() => {
      // Once it can't be used it forgets the finger, whatever became of it.
      input.disabled = true;
      input.checked = false;
      input.removeAttribute("style");
      input.disabled = false;
    });

  // Safari keeps the page from going along with a finger that is on a switch, so one that goes up or down moves it here.
  const goes = ({ clientX, clientY }: Touch) => {
    if (!page) return;
    const [by, now] = [page.y - clientY, performance.now()];
    page.goes ??= Math.hypot(page.x - clientX, by) < 8 ? undefined : Math.abs(by) > Math.abs(page.x - clientX);
    if (!page.goes) return;
    page.box?.scrollBy(0, by);
    page = { ...page, y: clientY, at: now, speed: 0.6 * (by / Math.max(1, now - page.at)) + 0.4 * page.speed };
  };

  input.addEventListener("touchstart", ({ targetTouches: [touch] }) => {
    if (!touch) return;
    page = { box: scroller(input), x: touch.clientX, y: touch.clientY, at: performance.now(), speed: 0, goes: undefined };
    down(touch.clientX, wait);
  }, how);
  input.addEventListener("touchmove", ({ targetTouches: [touch] }) => touch && (goes(touch), moved(touch.clientX)), how);
  input.addEventListener("touchend", () => {
    if (page?.goes && Math.abs(page.speed) > 0.2) page.box?.scrollBy({ top: page.speed * 400, behavior: "smooth" });
    up();
  }, how);
  input.addEventListener("touchcancel", up, how);
  // On a Mac it is the trackpad that ticks.
  input.addEventListener("mousedown", (event) => event.button === 0 && down(event.clientX, 0), how);
  input.addEventListener("mousemove", (event) => event.buttons === 1 && moved(event.clientX), how);
  input.addEventListener("mouseup", up, how);
  input.addEventListener("click", (event) => event.stopPropagation(), how);
  // The keys belong to what it lies in.
  input.addEventListener("focus", () => input.closest<HTMLElement>("[tabindex='0']")?.focus({ preventScroll: true }), how);
  return () => stop.abort();
}
