// Where the user was last in each place. A press on it leads back there, and one more to where it
// begins, as the row at the foot of a phone does it.
import { listIsOver } from "../platform/media.ts";
import { placeAt } from "./places.ts";
import { route } from "./router.ts";
import type { Route } from "./routes.ts";

const were = new Map<string, Route>();

function keeps(): void {
  const now = route.get();
  if (now.place !== "sky" && now.place !== "welcome") were.set(placeAt(now.place).at, now);
}
keeps();
route.subscribe(keeps);

/** Where a press on a place leads. */
export function toPlace(at: string): Partial<Route> {
  const was = were.get(at);
  if (was === undefined || placeAt(route.get().place).at !== at || route.get().place === "sky") return was ?? { place: at };
  // Beside the list of work there is nothing to begin with: what is open stays.
  return at === "work" && !matchMedia(listIsOver).matches ? was : { place: at };
}
