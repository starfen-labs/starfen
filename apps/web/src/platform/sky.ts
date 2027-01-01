// Day or night. The sky follows the device unless the user chose one, as it does in the Mac app.
import { kept } from "../state/kept.ts";
import { turns } from "./turns.ts";
import { derived, store } from "../state/store.ts";

export type Choice = "system" | "day" | "night";
export type Sky = "day" | "night";

export const choice = kept<Choice>("sky", "system");

const bright = globalThis.matchMedia?.("(prefers-color-scheme: light)");
const device = store<Sky>(bright?.matches ? "day" : "night");
bright?.addEventListener("change", (event) => device.set(event.matches ? "day" : "night"));

/** The sky that shows now. */
export const sky = derived<Sky>([choice, device], () => {
  const chosen = choice.get();
  return chosen === "system" ? device.get() : chosen;
});

/** Where the hand was that turned the sky: the new one grows from there. */
let from: { x: number; y: number } | undefined;

/** Chooses a sky. The new one opens as a circle from where it was chosen. */
export function choose(next: Choice, at?: { x: number; y: number }): void {
  from = at;
  choice.set(next);
}

/** Puts the sky on the page, and the colour of the browser's own bars with it. */
export function follow(): void {
  const root = document.documentElement;
  const put = () => {
    root.dataset["sky"] = sky.get();
    const colour = getComputedStyle(root).getPropertyValue("--sky-window").trim();
    for (const meta of document.querySelectorAll('meta[name="theme-color"]')) {
      meta.removeAttribute("media");
      meta.setAttribute("content", colour);
    }
  };
  const turn = () => {
    if (root.dataset["sky"] === sky.get()) return;
    // A picture of the page stays in front while a circle of the new sky grows over it.
    const [x, y] = [from?.x ?? innerWidth / 2, from?.y ?? innerHeight];
    root.style.setProperty("--turn-x", `${x}px`);
    root.style.setProperty("--turn-y", `${y}px`);
    root.style.setProperty("--turn-far", `${Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y))}px`);
    turns("sky", put);
  };
  sky.subscribe(turn);
  put();
  // Paper is white, whatever the sky is.
  addEventListener("beforeprint", () => (root.dataset["sky"] = "day"));
  addEventListener("afterprint", put);
}
