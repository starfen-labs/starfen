// The ways into the sky and out of it. The page draws back until the sky is around it, and what is
// pressed there comes near until it is the page.
import { flushSync } from "react-dom";

import { ahead } from "../app/Ahead.tsx";
import { go, route } from "../app/router.ts";
import type { Route } from "../app/routes.ts";
import { turns } from "../platform/turns.ts";

export const SkyPlace = ahead(() => import("./SkyPlace.tsx").then((all) => all.SkyPlace));

const isThere = () => route.get().place === "sky";

/** Whether the page before the sky is one of this app: then the browser's own way back leads there. */
let isFromHere = false;

export function toSky(): void {
  if (isThere()) return;
  turns("to-sky", async () => {
    await SkyPlace.read().catch(() => undefined);
    flushSync(() => go({ place: "sky" }));
  });
  isFromHere = true;
}

/** Back to where the user was. */
export function backFromSky(): void {
  if (!isFromHere) return turns("from-sky", () => flushSync(() => go({ place: "" }, { replace: true })));
  isFromHere = false;
  turns("from-sky", () => new Promise((done) => {
    addEventListener("popstate", () => done(), { once: true });
    history.back();
  }));
}

/** Goes into something of the sky: it becomes what the window shows. From elsewhere it just goes there. */
export function into(to: Partial<Route>, card?: HTMLElement | null): void {
  if (!isThere()) return go(to);
  card?.style.setProperty("view-transition-name", "sky-card");
  turns(card ? "into-card" : "from-sky", () => flushSync(() => go(to)));
}
