// What the browser says of the window and the hand, for a view that is laid out by it.
import { useSyncExternalStore } from "react";

/** Whether a media query is true right now. */
export function useMedia(query: string): boolean {
  return useSyncExternalStore(
    (heard) => {
      const asked = matchMedia(query);
      asked.addEventListener("change", heard);
      return () => asked.removeEventListener("change", heard);
    },
    () => matchMedia(query).matches,
  );
}

/** Where a place has no room for its list beside the page, the list comes over it. */
export const listIsOver = "(width < 900px)";

/** Where one thing fills the page at a time, and the bar is at the thumb. */
export const isNarrow = "(width < 640px)";

/** Something held in one hand and used with fingers, upright or lying. */
export const isHandheld = "(pointer: coarse) and ((width < 640px) or (height < 500px))";

/** Whether the user asked for less motion. */
export const isCalm = () => matchMedia("(prefers-reduced-motion: reduce)").matches;
