// Parts that change their places glide there: each is laid out where it belongs at once, and only
// its picture comes from where it was. Nothing is laid out for the places on the way.
import { useEffect, useLayoutEffect, useRef, type RefObject } from "react";

import { isCalm } from "../platform/media.ts";
import { milliseconds } from "../platform/times.ts";
import { keys } from "../platform/viewport.ts";
import type { Told } from "../state/store.ts";

export type Spring = "spring" | "glide" | "quick" | "fold" | "arrive";

type Motion = { duration: number; easing: string };
const known = new Map<Spring, Motion>();

/** How long a spring takes, and its curve, as motion.css tells them. To ask for that lays the page out, so it is asked once. */
export function motion(spring: Spring): Motion {
  const told = known.get(spring);
  if (told && !isCalm()) return told;
  const style = getComputedStyle(document.documentElement);
  const now = { duration: milliseconds(style.getPropertyValue(`--${spring}-time`)), easing: style.getPropertyValue(`--${spring}`) || "ease" };
  if (!isCalm() && now.duration > 0) known.set(spring, now);
  return now;
}

/** Has a part come from that far. A glide that is still on its way goes on under the new one. */
export function glide(part: Element, x: number, y: number, spring: Spring = "fold"): Animation | undefined {
  if (isCalm() || Math.abs(x) + Math.abs(y) < 0.5) return undefined;
  return part.animate([{ transform: `translate(${x}px, ${y}px)` }, { transform: "translate(0, 0)" }], { ...motion(spring), composite: "add" });
}

type Place = { x: number; y: number; left: number; width: number; height: number };

/** Where a part is among its neighbours, whatever glides right now: its middle, or where a line of a list begins.
    One in another that glides too goes along with that. */
function place(part: HTMLElement, around: HTMLElement, parts: string, isList: boolean): Place {
  const isInner = around.contains(part.parentElement?.closest(parts) ?? null);
  const [left, width] = [part.offsetLeft - (isInner ? 0 : around.scrollLeft), part.offsetWidth];
  return { x: isList ? left : left + width / 2, y: part.offsetTop - (isInner ? 0 : around.scrollTop), left, width, height: part.offsetHeight };
}

/** Whether a part of a long list is in sight, or soon will be. */
export function isNear(part: HTMLElement, around: HTMLElement): boolean {
  const [one, box] = [part.getBoundingClientRect(), around.getBoundingClientRect()];
  return one.bottom > box.top - 160 && one.top < box.bottom + 160;
}

type Way = { was: Place; now: Place };

/** How far the edge went that a part stands next to: what comes or goes there is pushed along by it.
    One in the middle of others isn't, since they come from both sides. */
function push({ left, width }: Place, at: "was" | "now", stay: readonly Way[]): number {
  const before = stay.filter((one) => one[at].left < left).sort((a, b) => b[at].left - a[at].left)[0];
  const behind = stay.filter((one) => one[at].left >= left + width).sort((a, b) => a[at].left - b[at].left)[0];
  if (before && behind) return 0;
  if (before) return before.now.left + before.now.width - before.was.left - before.was.width;
  return behind ? behind.now.left - behind.was.left : 0;
}

/** A part that stands no more goes out where it was. It is out of the way already: `inert`, and out of sight. */
function goes(part: HTMLElement, { left, y, width, height }: Place, by: number, spring: Spring): void {
  if (isCalm()) return;
  const there = { left: `${left}px`, top: `${y}px`, width: `${width}px`, height: `${height}px`, visibility: "visible", contentVisibility: "visible" };
  part.animate([{ ...there, opacity: 1 }, { ...there, opacity: 0 }], { duration: 180, easing: "ease-out" });
  if (by !== 0) part.animate([{ transform: "translate(0, 0)" }, { transform: `translate(${by}px, 0)` }], motion(spring));
}

function comes(part: HTMLElement, isLine: boolean, by: number, spring: Spring): void {
  if (isCalm()) return;
  part.animate([{ opacity: 0 }, { opacity: 1 }], { duration: isLine ? 320 : 180, easing: "ease-out" });
  if (!isLine) glide(part, Math.abs(by) > 28 ? -by : 28, 0, Math.abs(by) > 28 ? spring : "arrive");
}

/** A sheet around lines gets as tall as they are, at the pace at which they come nearer to each other. */
function fits(sheet: HTMLElement, from: number, spring: Spring, whole: Keyframe = {}): Animation | undefined {
  const to = sheet.offsetHeight;
  if (isCalm() || Math.abs(from - to) < 0.5) return undefined;
  return sheet.animate([{ height: `${from}px`, ...whole }, { height: `${to}px`, ...whole }], motion(spring));
}

/** The two edges of a sheet glide as well, when something beside it takes a part of the room or gives it back.
    What the sheet gives up lies under all that is in `within`, and goes out as the far edge passes. */
function reaches(sheet: HTMLElement, was: DOMRect, within: Element | null | undefined, spring: Spring): void {
  const now = sheet.getBoundingClientRect();
  const more = now.width - was.width;
  if (isCalm() || Math.abs(more) < 8) return;
  glide(sheet, was.left - now.left, 0, spring);
  const round = getComputedStyle(sheet).borderTopLeftRadius;
  const shows = (left: number, right: number, near = round) => ({ clipPath: `inset(0 ${right}px 0 ${left}px round ${near} ${round} ${round} ${near})` });
  if (more > 0) return void sheet.animate([shows(0, more), shows(0, 0)], motion(spring));
  if (!within) return;
  const box = within.getBoundingClientRect();
  const rest = sheet.cloneNode() as HTMLElement;
  rest.style.cssText = `position:absolute;left:${was.left - box.left}px;top:${was.top - box.top}px;width:${was.width}px;height:${was.height}px;margin:0`;
  Object.assign(rest, { inert: true, ariaHidden: "true" });
  within.prepend(rest);
  rest.animate([{ opacity: 1 }, { opacity: 0, offset: 0.4 }, { opacity: 0 }], { duration: motion(spring).duration });
  const passes = [shows(now.width, 0, "0px"), shows(now.right - was.left, was.right - now.right, "0px")];
  rest.animate(passes, motion(spring)).finished.finally(() => rest.remove());
}

/** Has a plate become as tall as what is in it now, whenever its view is drawn anew, instead of being so at once.
    With `only`, just when that became something else. */
export function useFits(plate: RefObject<HTMLElement | null>, only?: unknown): void {
  const tall = useRef<number>(undefined);
  const going = useRef<Animation>(undefined);
  const last = useRef(only);
  useLayoutEffect(() => {
    const element = plate.current;
    if (!element) return;
    if (only !== undefined && only === last.current) {
      if (going.current?.playState !== "running") tall.current = element.offsetHeight;
      return;
    }
    last.current = only;
    const from = going.current?.playState === "running" ? element.offsetHeight : tall.current;
    going.current?.cancel();
    tall.current = element.offsetHeight;
    // Neither what doesn't fit yet nor a bar to scroll with shows on the way.
    const overflowY = getComputedStyle(element).overflowY === "visible" ? "clip" : "hidden";
    going.current = from === undefined ? undefined : fits(element, from, "quick", { overflowY });
  });
}

const bends = ["height", "maxHeight", "gridTemplateRows"];

/** Whether something in a plate gets taller or shorter step by step right now. */
const isBending = (plate: HTMLElement) =>
  plate.getAnimations({ subtree: true }).some((one) => one.playState === "running" && one.effect instanceof KeyframeEffect && one.effect.getKeyframes().some((step) => bends.some((name) => name in step)));

/** The same for a plate that doesn't hear when something in it is drawn anew. It grows at once with what is written. */
export function useFitsAlways(plate: RefObject<HTMLElement | null>): void {
  useLayoutEffect(() => {
    const element = plate.current;
    if (!element || typeof ResizeObserver !== "function") return;
    let tall = element.offsetHeight;
    let room = innerHeight - keys.get();
    let written = -Infinity;
    const watcher = new ResizeObserver(() => {
      const [from, had] = [tall, room];
      [tall, room] = [element.offsetHeight, innerHeight - keys.get()];
      if (room !== had || performance.now() - written < 100 || isBending(element)) return;
      const going = fits(element, from, "quick", { overflowY: "hidden" });
      if (!going) return;
      watcher.unobserve(element);
      const over = () => void (element.isConnected && watcher.observe(element));
      going.finished.then(over, over);
    });
    const writes = (event: Event) => void (event.target instanceof HTMLTextAreaElement && (written = performance.now()));
    element.addEventListener("input", writes);
    watcher.observe(element);
    return () => {
      element.removeEventListener("input", writes);
      watcher.disconnect();
    };
  }, [plate]);
}

const inSight = (part: HTMLElement) => part.offsetParent !== null && !part.inert;

type How = {
  spring?: Spring;
  /** Whether parts that come and go do that softly. */
  isFading?: boolean;
  /** Whether they are the lines of a list, which can be a very long one: then only those that are seen glide.
      The sheets that they lie on, if there are any, change their height along with them. */
  isList?: boolean;
  sheets?: string;
  /** What the list shares with what opens beside it. */
  within?: string;
  /** For parts that get wider or narrower with all that is in them: how one looks before a change. What comes back
      is asked once it is laid out anew, and tells what sets off then. */
  shape?: (part: HTMLElement) => (spring: Spring) => (() => void) | undefined;
};

/** Has parts glide to their new places when one of these stores, which the view is drawn by, changed where they belong.
    What has `data-held` doesn't: it is in the hand. */
export function useGlides(around: RefObject<HTMLElement | null>, parts: string, from: readonly Told[], { spring = "fold", isFading = false, isList = false, sheets, within, shape }: How = {}): void {
  const before = useRef<{ places: Map<HTMLElement, Place>; shapes: Map<HTMLElement, ReturnType<NonNullable<typeof shape>>>; laid: Map<HTMLElement, DOMRect>; until: number }>(undefined);
  useLayoutEffect(() => {
    const [was, box] = [before.current, around.current];
    if (!was || !box) return;
    let isMoved = false;
    // All is measured before anything sets off: else the browser would lay the page out for each of them.
    const moves: (() => void)[] = [];
    const stay: Way[] = [];
    for (const part of box.querySelectorAll<HTMLElement>(parts)) {
      const old = was.places.get(part);
      if (!old && !isFading) continue;
      const isThere = inSight(part);
      if (!old && (!isThere || (isList && !isNear(part, box)))) continue;
      const now = place(part, box, parts, isList);
      if (old && isThere) stay.push({ was: old, now });
      if (old && isThere && Math.abs(old.x - now.x) + Math.abs(old.y - now.y) + (shape ? Math.abs(old.width - now.width) : 0) < 0.5) continue;
      isMoved = true;
      if (part.dataset["held"] !== undefined) continue;
      if (old && isThere) moves.push(was.shapes.get(part)?.(spring) ?? (() => glide(part, old.x - now.x, old.y - now.y, spring)));
      else if (isFading && old) moves.push(() => goes(part, old, push(old, "was", stay), spring));
      else if (isFading && was.places.size > 0) moves.push(() => comes(part, isList, push(now, "now", stay), spring));
    }
    if (isMoved) {
      for (const [sheet, old] of was.laid) {
        if (!sheet.isConnected) continue;
        fits(sheet, old.height, spring);
        if (within !== undefined) reaches(sheet, old, box.closest(within), spring);
      }
    }
    for (const move of moves) move();
    if (isMoved || performance.now() > was.until) before.current = undefined;
  });
  useEffect(() => {
    // The store tells before anything is drawn anew, so this is still how it was.
    const changes = () => {
      const box = around.current;
      if (!box) return;
      const all = [...box.querySelectorAll<HTMLElement>(parts)].filter((part) => inSight(part) && (!isList || isNear(part, box)));
      const laid = sheets === undefined ? [] : [...box.querySelectorAll<HTMLElement>(sheets)];
      before.current = {
        places: new Map(all.map((part) => [part, place(part, box, parts, isList)])),
        shapes: new Map(shape && !isCalm() ? all.map((part) => [part, shape(part)]) : []),
        laid: new Map(laid.map((sheet) => [sheet, sheet.getBoundingClientRect()])),
        until: performance.now() + 400,
      };
    };
    const stops = from.map((one) => one.subscribe(changes));
    return () => stops.forEach((stop) => stop());
  }, [around, parts, from, isList, sheets, shape]);
}
