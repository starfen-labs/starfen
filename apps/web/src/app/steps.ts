// Keys to the next of the pages that a place has beside it, and around the ends.
import { useEffect } from "react";

import { shortcuts, writes } from "../platform/keys.ts";
import { go } from "./router.ts";
import type { Route } from "./routes.ts";

/** `group` is the place that the keys are listed under. */
export function useSteps(inSight: boolean, group: string, pages: readonly Partial<Route>[], chosen: number): void {
  useEffect(() => {
    if (!inSight || pages.length < 2) return;
    const step = (by: number) => (writes() ? false : go(pages[(Math.max(0, chosen) + by + pages.length) % pages.length] ?? {}));
    return shortcuts([
      { keys: "alt+arrowdown", says: "The next page", group, inFields: true, does: () => step(1) },
      { keys: "alt+arrowup", says: "The one before", group, inFields: true, does: () => step(-1) },
    ]);
  });
}
