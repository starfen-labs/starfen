// Where in the app an address leads, and the address of a place. The app may be served under a
// folder of the server, so every address begins with that base.

export type Route = {
  /** The first part of the path: "work", "files", "settings"… and "" for the Personal Agent. */
  place: string;
  /** What comes after the place, such as the id of a piece of work. */
  rest: string[];
  query: Record<string, string>;
};

const clean = (base: string) => base.replace(/\/+$/, "");

export function read(pathname: string, search = "", base = ""): Route {
  const inside = pathname.startsWith(clean(base)) ? pathname.slice(clean(base).length) : pathname;
  const [place = "", ...rest] = inside.split("/").filter(Boolean).map(decodeURIComponent);
  return { place, rest, query: Object.fromEntries(new URLSearchParams(search)) };
}

export function write(route: Partial<Route>, base = ""): string {
  const parts = [route.place ?? "", ...(route.rest ?? [])].filter(Boolean).map(encodeURIComponent);
  const query = new URLSearchParams(route.query ?? {}).toString();
  return `${clean(base)}/${parts.join("/")}${query ? `?${query}` : ""}`;
}

export function equal(one: Route, other: Route): boolean {
  return write(one) === write(other);
}
