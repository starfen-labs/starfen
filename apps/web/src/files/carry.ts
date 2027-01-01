// Carries files of a list with the pointer into a folder: one of the list, or one that the head names.
// Where they would go lights up. Let go of anywhere else, they go back.
import { motion } from "../design/glides.ts";
import { carries } from "../platform/carries.ts";
import { knock } from "../platform/knocks.ts";
import { isCalm } from "../platform/media.ts";
import { store } from "../state/store.ts";
import type { Kind } from "./kinds.ts";

/** What was taken: its names, and what the first of them is. `isAway` once it left the hand for good. */
export type Held = { names: readonly string[]; kind: Kind; isAway?: boolean };
export const held = store<Held | undefined>(undefined);

const hand = { element: null as HTMLElement | null, x: 0, y: 0 };
const put = () => hand.element && (hand.element.style.translate = `${hand.x}px ${hand.y}px`);

export function inHand(element: HTMLElement | null): void {
  hand.element = element;
  put();
}

/** Its picture goes the rest of the way by itself: back, or into the folder. */
function lands(x: number, y: number, goesIn: boolean): Promise<unknown> {
  const element = hand.element;
  if (!element || isCalm()) return Promise.resolve();
  const from = { translate: `${hand.x}px ${hand.y}px`, scale: 1, opacity: 1 };
  const to = { translate: `${x}px ${y}px`, scale: goesIn ? 0.3 : 1, opacity: goesIn ? 0 : 1 };
  return element.animate([from, to], { ...motion("quick"), fill: "both" }).finished.catch(() => undefined);
}

const holds = (box: DOMRect, x: number, y: number) => x >= box.left && x <= box.right && y >= box.top && y <= box.bottom;

/** `goes` puts them into the folder of that address, and is done when they are there. */
export function carryFiles(down: React.PointerEvent<HTMLElement>, from: string, what: Held, goes: (into: string) => Promise<unknown>): void {
  const row = down.currentTarget.closest<HTMLElement>(".file-row");
  const [scroller, page] = [row?.closest<HTMLElement>(".files-scroll"), row?.closest<HTMLElement>(".files")];
  if (!row || !scroller || !page || down.pointerType === "touch" || held.get()) return;
  const own = what.names.map((name) => `${from}/${encodeURIComponent(name)}`);
  let lit: HTMLElement | undefined;

  /** The folder under the pointer that they can go into. */
  function under(x: number, y: number): HTMLElement | undefined {
    const inList = holds(scroller!.getBoundingClientRect(), x, y);
    return [...page!.querySelectorAll<HTMLElement>("[data-into]")].find((one) => {
      const into = one.dataset["into"] ?? from;
      return into !== from && !own.includes(into) && (inList || !scroller!.contains(one)) && holds(one.getBoundingClientRect(), x, y);
    });
  }
  function lights(next: HTMLElement | undefined): void {
    if (next === lit) return;
    lit?.removeAttribute("data-over");
    next?.setAttribute("data-over", "");
    if (next) knock();
    lit = next;
  }

  carries(down.nativeEvent, {
    lifts: () => (held.set(what), true),
    moves(x, y) {
      [hand.x, hand.y] = [x + 10, y + 6];
      put();
      lights(under(x, y));
    },
    passes(x, y, time) {
      const box = scroller.getBoundingClientRect();
      const near = y < box.top + 34 ? -1 : y > box.bottom - 34 ? 1 : 0;
      if (near === 0 || x < box.left || x > box.right) return;
      scroller.scrollTop += near * 0.36 * time;
      lights(under(x, y));
    },
    ends(isGivenUp) {
      const goal = isGivenUp ? undefined : lit;
      const into = goal?.dataset["into"];
      const box = (goal?.querySelector(".thumb") ?? goal ?? row).getBoundingClientRect();
      lights(undefined);
      if (into === undefined) return void lands(box.left, box.top, false).then(() => held.set(undefined));
      // They stay faint in the list until they are where they went.
      const there = goes(into);
      void lands(box.left, box.top, true)
        .then(() => held.set((now) => now && { ...now, isAway: true }))
        .then(() => there)
        .finally(() => held.set(undefined));
    },
  });
}
