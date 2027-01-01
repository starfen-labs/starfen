// Something goes to the side along with a finger. It is thrown, or let go when much of it is gone, or else
// it springs back. The style sheets move it by `--gone`, which grows to the left, and see how it stands in `data-swiped`.
import { knock } from "./knocks.ts";

type How = {
  /** What letting go of it does, by the side that it went to. It goes nowhere that nothing is done. */
  left?: (() => void) | undefined;
  right?: (() => void) | undefined;
  /** Whether it goes all the way first. Else whoever does it sees to that. */
  goesFirst?: boolean;
};

/** How much of its width has to be gone. */
const enough = 0.36;
/** At the edges of the screen a finger that goes to the side means the browser's own way back or on. */
const edge = 22;

/** Has it go the rest of the way by itself. */
function moves(part: HTMLElement, how: "goes" | "back", to: number, then: () => void): void {
  part.dataset["swiped"] = how;
  part.style.setProperty("--gone", `${to}px`);
  const over = part.getAnimations().map((one) => one.finished);
  // If a finger took it again meanwhile, this no longer counts.
  void Promise.allSettled(over).then(() => part.dataset["swiped"] === how && then());
}

const rests = (part: HTMLElement) => moves(part, "back", 0, () => delete part.dataset["swiped"]);

export function swipes(down: PointerEvent, part: HTMLElement, { left, right, goesFirst = false }: How): void {
  // A page that two fingers made larger is moved about by one.
  const isLarger = document.documentElement.hasAttribute("data-larger");
  if (down.pointerType !== "touch" || !down.isPrimary || isLarger || down.clientX < edge || down.clientX > innerWidth - edge) return;
  const stop = new AbortController();
  const how = { signal: stop.signal };
  let [isHeld, isFar, at, by] = [false, false, 0, 0];
  /** The last places of the finger, which tell how fast it was. */
  let track: { x: number; time: number }[] = [];

  const lets = (does: (() => void) | undefined) => {
    stop.abort();
    if (!isHeld) return;
    // Lifting the finger isn't a press then.
    const click = (event: Event) => (event.preventDefault(), event.stopPropagation());
    addEventListener("click", click, { capture: true, once: true });
    setTimeout(() => removeEventListener("click", click, { capture: true }), 60);
    if (!does) return rests(part);
    const over = () => {
      does();
      // It can still be there, such as while the user is asked something first.
      requestAnimationFrame(() => part.isConnected && !part.closest("[data-leaves]") && rests(part));
    };
    if (goesFirst) moves(part, "goes", Math.sign(by) * (part.offsetWidth + 24), over);
    else over();
  };

  addEventListener("pointermove", (event) => {
    if (event.pointerId !== down.pointerId) return;
    const [x, y] = [event.clientX - down.clientX, event.clientY - down.clientY];
    if (!isHeld) {
      if (Math.hypot(x, y) < 8) return;
      if (Math.abs(y) > Math.abs(x) || !(x < 0 ? left : right)) return stop.abort();
      isHeld = true;
      // It may still be on its way back. From there on it is the finger's.
      at = (Number.parseFloat(getComputedStyle(part).getPropertyValue("--gone")) || 0) + Math.sign(x) * 8;
      part.dataset["swiped"] = "";
    }
    track = [...track.slice(-5), { x: event.clientX, time: event.timeStamp }];
    by = Math.min(left ? Infinity : 0, Math.max(right ? -Infinity : 0, at - x));
    // It is felt where letting go begins to count, and where it no longer does.
    if (isFar !== (isFar = Math.abs(by) > enough * part.offsetWidth)) {
      knock(isFar ? 0.3 : 0);
      part.dataset["swiped"] = isFar ? "far" : "";
    }
    part.style.setProperty("--gone", `${by}px`);
  }, how);
  addEventListener("pointerup", (event) => {
    if (event.pointerId !== down.pointerId) return;
    const [first, last] = [track[0], track.at(-1)];
    // How fast it went away from where it stood.
    const speed = first && last && last.time > first.time && event.timeStamp - last.time < 80 ? (Math.sign(by) * (first.x - last.x)) / (last.time - first.time) : 0;
    const isAway = (speed > 0.45 && Math.abs(by) > 32) || (isFar && speed > -0.2);
    lets(isAway ? (by > 0 ? left : right) : undefined);
  }, how);
  addEventListener("pointercancel", (event) => event.pointerId === down.pointerId && lets(undefined), how);
}
