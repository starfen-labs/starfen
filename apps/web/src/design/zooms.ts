// A picture that is opened grows out of the small one that stands for it, and goes back into that. On
// its way it is on a stage over everything, so that no edge of a list or a pane cuts it.
import { isCalm } from "../platform/media.ts";
import { motion } from "./glides.ts";

/** A part of the window, and how round its corners are. */
type Box = { left: number; top: number; width: number; height: number; round: number };

const roundOf = (part: Element) => Number.parseFloat(getComputedStyle(part).borderTopLeftRadius) || 0;

function seen(part: Element): Box {
  const { left, top, width, height } = part.getBoundingClientRect();
  return { left, top, width, height, round: roundOf(part) };
}

/** Where a part is laid out in the window, whatever moves it right now. */
function rests(part: HTMLElement): Box {
  let [left, top] = [0, 0];
  for (let one: HTMLElement | null = part; one; one = one.offsetParent as HTMLElement | null) {
    left += one.offsetLeft + (one === part ? 0 : one.clientLeft);
    top += one.offsetTop + (one === part ? 0 : one.clientTop);
  }
  for (let around = part.parentElement; around; around = around.parentElement) {
    left -= around.scrollLeft;
    top -= around.scrollTop;
  }
  return { left, top, width: part.offsetWidth, height: part.offsetHeight, round: roundOf(part) };
}

/** The small one that was pressed last, and where it was then: what is around it can move as the large one opens. */
let pressed: { file: string; box: Box; at: number } | undefined;
let flying: { file: string; way: Animation; isBack: boolean } | undefined;

/** Has the large picture of a file come out of this part of the page, if it shows a small one. */
export function opensFrom(small: Element | null | undefined, file: string): void {
  const picture = small?.querySelector("img");
  pressed = picture?.complete && picture.naturalWidth > 0 ? { file, box: seen(picture.parentElement ?? picture), at: performance.now() } : undefined;
}

/** Whether the picture of a file will come out of a small one. */
export const willGrow = (file: string): boolean => !isCalm() && pressed?.file === file && performance.now() - pressed.at < 2000;

function flies(large: HTMLImageElement, file: string, small: Box, whole: Box, isBack: boolean): void {
  const stage = document.createElement("div");
  const picture = large.cloneNode() as HTMLImageElement;
  Object.assign(picture, { alt: "", decoding: "sync", draggable: false });
  picture.style.visibility = "";
  Object.assign(stage, { className: "flying", popover: "manual", inert: true, ariaHidden: "true" });
  stage.style.cssText = `left:${whole.left}px;top:${whole.top}px;width:${whole.width}px;height:${whole.height}px`;
  stage.append(picture);
  document.body.append(stage);
  stage.showPopover();
  // A small one shows the middle of the picture, as much of it as fills its own shape.
  const scale = Math.max(small.width / whole.width, small.height / whole.height);
  const [x, y] = [small.left + small.width / 2 - whole.left - whole.width / 2, small.top + small.height / 2 - whole.top - whole.height / 2];
  const [beside, over] = [(whole.width - small.width / scale) / 2, (whole.height - small.height / scale) / 2];
  const near = { translate: `${x}px ${y}px`, scale: String(scale), clipPath: `inset(${over}px ${beside}px round ${small.round / scale}px)` };
  const far = { translate: "0px 0px", scale: "1", clipPath: `inset(0px 0px round ${whole.round}px)` };
  const way = picture.animate(isBack ? [far, near] : [near, far], { ...motion("glide"), fill: "both" });
  const mine = (flying = { file, way, isBack });
  large.style.visibility = "hidden";
  void way.finished.catch(() => undefined).then(() => {
    if (!mine.isBack) large.style.visibility = "";
    if (flying === mine) flying = undefined;
    stage.remove();
  });
}

/** Has a large picture that is there now come out of the small one that was pressed for it. */
export function grows(large: HTMLImageElement, file: string): void {
  if (!willGrow(file) || !pressed) return;
  flies(large, file, pressed.box, rests(large), false);
  pressed = undefined;
}

/** Whether all of a small picture's middle is in sight: in the window, and in what is scrolled around it. */
function isInSight(box: Box, small: Element): boolean {
  const [x, y] = [box.left + box.width / 2, box.top + box.height / 2];
  const isIn = (around: { left: number; top: number; right: number; bottom: number }) => x > around.left && x < around.right && y > around.top && y < around.bottom;
  for (let around = small.parentElement; around; around = around.parentElement) {
    if (around.scrollHeight > around.clientHeight && getComputedStyle(around).overflowY !== "visible" && !isIn(around.getBoundingClientRect())) return false;
  }
  return box.width > 0 && isIn({ left: 0, top: 0, right: innerWidth, bottom: innerHeight });
}

/** Has the large picture in a pane that is taken off the page go back into the small one, if that is in sight. Asked while it is there. */
export function shrinks(pane: HTMLElement, file: string): void {
  const large = pane.querySelector<HTMLImageElement>("[data-there] > img");
  if (isCalm() || !large || large.naturalWidth === 0) return;
  const whole = seen(large);
  queueMicrotask(() => {
    // It can be there again at once, as in development, where everything begins twice.
    if (pane.isConnected && !pane.closest("[data-leaves]")) return;
    const small = [...document.querySelectorAll<HTMLElement>("[data-small]")].find((one) => one.dataset["small"] === file && one.querySelector("img") && one.checkVisibility());
    const box = small && rests(small);
    delete pane.dataset["zooms"];
    if (!box || !isInSight(box, small)) return;
    pane.dataset["zooms"] = "";
    if (flying?.file !== file) return flies(large, file, box, whole, true);
    flying.isBack = true;
    flying.way.reverse();
  });
}
