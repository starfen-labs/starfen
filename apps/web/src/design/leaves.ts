// What is taken off the page goes out of sight the way it came. It moves on a stage of its own, over
// everything or in the page itself, so nothing waits for it: the page is whole and hears every press.
import { useLayoutEffect, useRef, type RefObject } from "react";

import { isCalm } from "../platform/media.ts";

const canLeave = () => !isCalm() && "showPopover" in HTMLElement.prototype;

/** Where a part of the page stood, and what of the page stays around it. Without that it is seen over everything. */
type Stood = { place: DOMRect; within?: HTMLElement | undefined };

/** Has something leave as soon as React took it off the page: what stands on a stage, or a part of the
 * page from where it `stood`. How it moves, the style sheets say under `data-leaves`. Asked while it is there. */
function leaves(taken: HTMLElement, stood?: Stood): void {
  if (!canLeave()) return;
  const scrolled = [...taken.querySelectorAll("*")].filter((one) => one.scrollTop > 0 || one.scrollLeft > 0).map((one) => ({ one, left: one.scrollLeft, top: one.scrollTop }));
  queueMicrotask(() => {
    // It can be there again at once, as in development, where everything begins twice. Or all around it went too.
    if (taken.isConnected || stood?.within?.isConnected === false) return;
    const last = document.createElement("div");
    const within = stood?.within;
    const box = within?.getBoundingClientRect() ?? { left: 0, top: 0 };
    last.className = stood ? "leaving" : taken.className;
    last.style.cssText = stood ? `left:${stood.place.left - box.left}px;top:${stood.place.top - box.top}px;width:${stood.place.width}px;height:${stood.place.height}px` : taken.style.cssText;
    Object.assign(last.dataset, stood ? {} : taken.dataset, { leaves: "" });
    last.inert = true;
    last.ariaHidden = "true";
    last.append(...(stood ? [taken] : taken.childNodes));
    (within ?? document.body).append(last);
    if (!within) {
      last.popover = "manual";
      last.showPopover();
    }
    for (const { one, left, top } of scrolled) one.scrollTo({ left, top, behavior: "instant" });
    void rests(last).then(() => last.remove());
  });
}

/** Waits until nothing moves in it anymore. What goes round for as long as it is there, such as a sign that waits, never ends. */
async function rests(stage: HTMLElement): Promise<void> {
  const moves = stage.getAnimations({ subtree: true }).filter((one) => one.playState !== "finished" && one.effect?.getComputedTiming().endTime !== Infinity);
  if (moves.length === 0) return;
  await Promise.allSettled(moves.map((one) => one.finished));
  // Another motion can have taken the place of one meanwhile.
  return rests(stage);
}

/** Has a part of the page leave from where it was seen. It stays `within` what this selector names, which has to be placed. */
export function useLeaves(part: RefObject<HTMLElement | null>, within?: string): void {
  useLayoutEffect(() => {
    const element = part.current;
    return () => {
      if (element?.checkVisibility({ visibilityProperty: true })) leaves(element, { place: element.getBoundingClientRect(), within: within === undefined ? undefined : (element.closest<HTMLElement>(within) ?? undefined) });
    };
  }, [part, within]);
}

/** A part of the page that something comes out of: itself, or the one whose `data-opens` says this. */
export type Part = HTMLElement | string | undefined;

/** Has the card on a stage come out of a part of the page, or go back into it. */
function joins(stage: HTMLElement, part: Part): void {
  const card = stage.firstElementChild as HTMLElement | null;
  const from = (typeof part === "string" ? [...document.querySelectorAll<HTMLElement>(`[data-opens="${part}"]`)] : part ? [part] : []).find((one) => one.checkVisibility());
  if (!card || !from) return void delete stage.dataset["from"];
  const box = from.getBoundingClientRect();
  // Where the card is laid out, whatever moves it right now.
  const [x, y] = [box.left + box.width / 2 - card.offsetLeft - card.offsetWidth / 2, box.top + box.height / 2 - card.offsetTop - card.offsetHeight / 2];
  stage.dataset["from"] = "";
  stage.style.setProperty("--from-x", `${x}px`);
  stage.style.setProperty("--from-y", `${y}px`);
  stage.style.setProperty("--from-scale", String(Math.max(box.width / card.offsetWidth, box.height / card.offsetHeight)));
}

/** Opens a dialog over the page as long as it stands there, and has it leave after that. */
export function useStage(dialog: RefObject<HTMLDialogElement | null>, part?: Part): void {
  const from = useRef(part);
  from.current = part;
  // It opens before anything in it can ask for the keys.
  useLayoutEffect(() => {
    const element = dialog.current;
    if (!element) return;
    if (!element.open) element.showModal();
    // The browser gives the keys to the first button, and lights it. The one that closes isn't what it was opened for.
    if (document.activeElement?.matches("[aria-label=Close]")) (element.tabIndex = -1), element.focus();
    joins(element, from.current);
    void rests(element).then(() => (element.dataset["stands"] = ""));
    return () => {
      joins(element, from.current);
      leaves(element);
      if (element.open) element.close();
    };
  }, [dialog]);
}
