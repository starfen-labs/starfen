// A phone's keyboard lies over the page, as it does over an app. The page keeps its size under it, and
// `keys` tells how much of it is covered. Browsers tell that late, so the height it had last goes ahead.
import { kept } from "../state/kept.ts";
import { store } from "../state/store.ts";

/** How much of the page the keyboard covers from below, in pixels. */
export const keys = store(0);

/** Less than this is a bar of the browser, or room that it forgot to give back. */
const least = 100;
/** How long it can take a browser to tell of the keyboard, once the finger was on a field. */
const patience = 1000;

const fields = "textarea, [contenteditable=true], input:not([type=range], [type=checkbox], [type=radio], [type=file])";
const isField = (one: EventTarget | null): one is HTMLInputElement | HTMLTextAreaElement => one instanceof Element && one.matches(fields);

/** How tall it was last, by the way the device is held. Nothing at all where the keys are real ones. */
const known = kept<Record<string, number>>("keyboard", {});
const held = () => (innerWidth < innerHeight ? "upright" : "lying");

/** What it will be. The first time that is a guess, which only a phone's own size allows. */
function expected(): number {
  const isPhone = Math.min(innerWidth, innerHeight) < 500;
  return known.get()[held()] ?? (isPhone ? Math.round(innerHeight * (innerWidth < innerHeight ? 0.42 : 0.55)) : 0);
}

/** The nearest box around a part that has more in it than it shows, and lets a finger go to that. */
export function scroller(part: Element | null, ways: "up and down" | "any" = "up and down"): Element | undefined {
  for (let box = part; box; box = box.parentElement) {
    const { overflowX, overflowY } = getComputedStyle(box);
    if (box.scrollHeight > box.clientHeight + 1 && /auto|scroll/.test(overflowY)) return box;
    if (ways === "any" && box.scrollWidth > box.clientWidth + 1 && /auto|scroll/.test(overflowX)) return box;
  }
  return undefined;
}

export function fit(): void {
  const view = globalThis.visualViewport;
  if (!view) return;
  const hasFingers = matchMedia("(hover: none) and (pointer: coarse)");
  let [guess, rest, pressed]: [guess?: number, rest?: number, pressed?: EventTarget | null] = [];
  let isTouched = false;
  /** A label, or a button with `data-types`, brings the keyboard up as the field itself does. */
  const isPressed = (field: Element) => pressed === field || (pressed instanceof Element && (pressed.closest("label")?.contains(field) === true || pressed.closest("[data-types]") !== null));

  /** Two fingers make the page larger, and less of it is seen then. That is no keyboard. */
  const covered = () => {
    const tall = Math.round(innerHeight - view.height * view.scale);
    return tall > least && isField(document.activeElement) ? tall : 0;
  };
  const settles = () => {
    const tall = covered();
    // Where a finger was on the field and nothing came up, the keys are real ones.
    if (tall > 0 || (guess !== undefined && isField(document.activeElement))) known.set({ ...known.get(), [held()]: tall });
    clearTimeout(guess);
    guess = undefined;
    keys.set(tall);
  };
  const hears = () => {
    const isLarger = view.scale > 1.01;
    document.documentElement.toggleAttribute("data-larger", isLarger);
    // The page has no place to go to, so what a browser moves of it by itself is put back. Against a finger that would shake it.
    if (view.offsetTop > 0 && !isLarger && !isTouched) scrollTo(0, 0);
    const tall = covered();
    if (guess !== undefined && tall === 0) return;
    clearTimeout(rest);
    // On its way up it can be told of step by step.
    if (guess !== undefined && tall < keys.get()) rest = setTimeout(settles, 150);
    else settles();
  };
  view.addEventListener("resize", hears);
  view.addEventListener("scroll", hears);

  for (const kind of ["touchstart", "touchend", "touchcancel"] as const) {
    addEventListener(kind, ({ touches }) => ((isTouched = touches.length > 0) || view.offsetTop === 0 || hears()), { capture: true, passive: true });
  }
  holds();

  addEventListener("pointerdown", (event) => (pressed = event.target), { capture: true, passive: true });
  addEventListener("focusin", (event) => {
    const tall = isField(event.target) ? expected() : 0;
    // Only a press for the field is sure to bring it up, and once it is there the next field changes nothing.
    if (tall === 0 || keys.get() > 0 || !hasFingers.matches || !isPressed(event.target as Element)) return;
    guess = setTimeout(settles, patience);
    keys.set(tall);
  });
  addEventListener("focusout", () =>
    // The next field can take over from this one.
    setTimeout(() => {
      if (isField(document.activeElement)) return;
      clearTimeout(guess);
      clearTimeout(rest);
      guess = undefined;
      keys.set(0);
    }),
  );

  if (CSS.supports("-webkit-touch-callout", "none")) {
    // An iPhone moves the whole page to have a field in the middle of what is left. It doesn't where the
    // focus is asked for without that, which a tap can't do by itself.
    addEventListener("mousedown", takes, { capture: true });
    // Once files were picked it brings the keyboard back by itself and tells the page nothing of it. So the field lets go of it first.
    addEventListener("click", ({ target }) => target instanceof HTMLInputElement && target.type === "file" && isField(document.activeElement) && document.activeElement.blur(), { capture: true });
  }
  hears();
}

/** While the keyboard is up a finger could push the whole page about, wherever nothing under it scrolls. There it is held. */
function holds(): void {
  let stays = false;
  const down = ({ touches, target }: TouchEvent) => {
    const part = target instanceof Element ? target : null;
    stays = touches.length === 1 && !part?.closest("input, textarea, select, [contenteditable=true]") && !scroller(part, "any");
  };
  const moves = (event: TouchEvent) => void (stays && event.touches.length === 1 && event.cancelable && event.preventDefault());
  // Whoever listens like this has every finger wait for the page, so it is done only for as long as it must.
  keys.subscribe(() => {
    const change = keys.get() > 0 ? addEventListener : removeEventListener;
    change("touchstart", down as EventListener, { capture: true, passive: true } as EventListenerOptions);
    change("touchmove", moves as EventListener, { capture: true, passive: false } as EventListenerOptions);
  });
}

function takes(event: MouseEvent): void {
  const field = event.target;
  if (!isField(field) || field === document.activeElement || field.disabled) return;
  const at = document.caretPositionFromPoint?.(event.clientX, event.clientY);
  event.preventDefault();
  field.focus({ preventScroll: true });
  if (at?.offsetNode === field && field.selectionStart !== null) field.setSelectionRange(at.offset, at.offset);
}
