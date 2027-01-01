// What opens at the lower edge of its page comes into sight while it opens, for as long as its head
// stays there. The page is the user's again as soon as they move it.
import { isCalm } from "./media.ts";
import { milliseconds } from "./times.ts";

const room = 16;
const hands = ["wheel", "touchmove", "pointerdown", "keydown"];

export function comesIntoSight(one: Element | null): void {
  if (!one) return;
  /** All that it is scrolled in, and how much of that something lies over, such as the bar. */
  const boxes: { box: Element; head: number; foot: number }[] = [];
  for (let up = one.parentElement; up; up = up.parentElement) {
    const { overflowY, scrollPaddingTop, scrollPaddingBottom } = getComputedStyle(up);
    if (/auto|scroll/.test(overflowY)) boxes.push({ box: up, head: Number.parseFloat(scrollPaddingTop) || 0, foot: Number.parseFloat(scrollPaddingBottom) || 0 });
  }
  const left = new AbortController();
  for (const hand of hands) addEventListener(hand, () => left.abort(), { passive: true, signal: left.signal });

  /** Where a page would stand if a screen had parts of a pixel: a small step counts for the next one. */
  const exact = new Map<Element, number>();
  let last = performance.now();
  const ends = last + 200 + milliseconds(getComputedStyle(document.documentElement).getPropertyValue("--fold-time"));
  const follow = (now: number) => {
    if (left.signal.aborted) return;
    /** It goes half of the way in every 40 ms, and all of it in the end. */
    const part = now < ends && !isCalm() ? 1 - 0.5 ** (Math.max(0, now - last) / 40) : 1;
    last = now;
    for (const { box, head, foot } of boxes) {
      const [it, seen] = [one.getBoundingClientRect(), box.getBoundingClientRect()];
      const [above, below] = [it.top - seen.top - head - room, it.bottom - seen.bottom + foot + room];
      const away = above < 0 ? above : Math.max(0, Math.min(above, below));
      // The last part of a step would come late, on its own.
      if (Math.abs(away) < 1) continue;
      const [stands, meant = NaN] = [box.scrollTop, exact.get(box)];
      const from = Math.abs(meant - stands) < 1 ? meant : stands;
      exact.set(box, from + (stands + away - from) * part);
      box.scrollTop = exact.get(box) ?? stands;
    }
    if (now < ends) requestAnimationFrame(follow);
    else left.abort();
  };
  requestAnimationFrame(follow);
}
