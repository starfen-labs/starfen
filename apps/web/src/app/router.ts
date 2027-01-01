// The address bar and the app, kept the same: Back and Forward work, and any page can be opened by
// its address.
import { store, useStore } from "../state/store.ts";
import { equal, read, write, type Route } from "./routes.ts";

const base = import.meta.env.BASE_URL;

const here = () => read(location.pathname, location.search, base);

export const route = store<Route>(here());

/** Has all that begins to move with this change be there at once. What goes round for good goes on. */
function still(): void {
  requestAnimationFrame(() => {
    for (const motion of document.getAnimations()) if (motion.effect?.getComputedTiming().endTime !== Infinity) motion.finish();
  });
}

addEventListener("popstate", (event) => {
  // The browser moved the page itself, as under a finger from the edge of a phone. Once is enough.
  if (event.hasUAVisualTransition) still();
  route.set(here());
});

/** The address of a place in the app, for a link. */
export function href(to: Partial<Route>): string {
  return write(to, base);
}

export function go(to: Partial<Route>, how: { replace?: boolean } = {}): void {
  const there = new URL(href(to), location.origin);
  const next = read(there.pathname, there.search, base);
  if (equal(next, route.get())) return;
  history[how.replace ? "replaceState" : "pushState"](null, "", href(to));
  route.set(next);
}

/** Goes to an address of the app, such as one that a notice carries. */
export function goTo(address: string): void {
  const there = new URL(address, location.origin);
  go(read(there.pathname, there.search, base));
}

export function useRoute(): Route {
  return useStore(route);
}

/** Whether a press on a link asks for no tab or window of its own. */
export const isPlain = (event: React.MouseEvent) =>
  !(event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey);

/** A press on a link that stays in the app, unless it asks for a new tab. */
export function follows(event: React.MouseEvent<HTMLAnchorElement>, to: Partial<Route>): void {
  if (!isPlain(event)) return;
  event.preventDefault();
  go(to);
}
