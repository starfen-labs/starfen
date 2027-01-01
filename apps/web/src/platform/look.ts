// How the app looks in this browser: how clear the glass is, how strong the aurora, and whether
// it moves. The sky itself, night or day, is in sky.ts.
import { kept } from "../state/kept.ts";
import { choice } from "./sky.ts";

export const usual = { clear: 0.6, aurora: 0.85, moves: true } as const;

export const clear = kept<number>("glass", usual.clear);
export const aurora = kept<number>("aurora", usual.aurora);
export const moves = kept<boolean>("moves", usual.moves);

/** Puts the look on the page, and keeps it there as it is set. */
export function wear(): void {
  const root = document.documentElement;
  const show = () => {
    root.style.setProperty("--asked-clear", String(clear.get()));
    root.style.setProperty("--aurora", String(aurora.get()));
    root.toggleAttribute("data-still", !moves.get());
  };
  for (const one of [clear, aurora, moves]) one.subscribe(show);
  show();
}

export function backToUsual(): void {
  clear.set(usual.clear);
  aurora.set(usual.aurora);
  moves.set(usual.moves);
  choice.set("system");
}
