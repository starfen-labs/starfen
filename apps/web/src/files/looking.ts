// What is looked at right over the page: one of some files that belong together, such as those that
// came with a message, or that an agent worked with in one step.
import { go, href } from "../app/router.ts";
import { Live } from "../kit/live.ts";
import { homePath } from "../state/home.ts";
import { note } from "../state/notes.ts";
import { may } from "../state/session.ts";
import { store } from "../state/store.ts";
import type { FileLink } from "../text/links.ts";
import type { Route } from "../app/routes.ts";
import { kindOf } from "./kinds.ts";
import { atPath, partsOf, type Source } from "./sources.ts";

export type Looking = {
  all: readonly Source[];
  at: number;
  /** What was pressed for it. The look comes out of there, and goes back. */
  from: HTMLElement | undefined;
  /** How large the first one is, if it is a picture that was seen already. */
  shape?: Shape | undefined;
};

export type Shape = { width: number; height: number };

export const looking = store<Looking | undefined>(undefined);

const shapeOf = (picture: HTMLImageElement | null | undefined): Shape | undefined => (picture?.naturalHeight ? { width: picture.naturalWidth, height: picture.naturalHeight } : undefined);

export function lookAt(all: readonly Source[], at: number, from?: HTMLElement, shape = shapeOf(from?.querySelector("img"))): void {
  if (all[at]) looking.set({ all, at, from, shape });
}

export const lookAway = (): void => looking.set(undefined);

/** How long a picture is waited for, so that the look opens in its shape. */
const patience = 600;

async function shapeAhead(source: Source): Promise<Shape | undefined> {
  if (kindOf(source.name) !== "image") return undefined;
  const picture = new Image();
  picture.src = await source.address();
  await Promise.race([picture.decode(), new Promise((done) => setTimeout(done, patience))]);
  return shapeOf(picture);
}

/** Finds what links in a text lead to that name files: those of this folder, or any by their whole paths. */
export const linksIn =
  (folder: string) =>
  (link: string): FileLink | undefined => {
    const path = may("host:read") ? Live.linked(link, folder, homePath.get()) : undefined;
    return path === undefined ? undefined : { to: href(fileAt(path)), look: (from) => void lookAtPath(path, [], from) };
  };

/** Where a file of the computer stands in Files. */
export function fileAt(path: string): Partial<Route> {
  const names = partsOf(path);
  return { place: "files", rest: ["host", ...names.slice(0, -1)], query: { file: names.at(-1) ?? "" } };
}

let latest = 0;

/** Looks at a file that an agent told by its whole path. The others that it was told with stand beside it. */
export async function lookAtPath(path: string, among: readonly string[] = [], from?: HTMLElement): Promise<void> {
  const mine = ++latest;
  try {
    const all = among.includes(path) ? among : [path, ...among];
    // What was only named, and is gone since, isn't among them.
    const [found, ...others] = await Promise.all([atPath(path), ...all.map((one) => (one === path ? undefined : atPath(one).catch(() => undefined)))]);
    if (mine !== latest) return;
    if (!found) return note(`“${partsOf(path).at(-1) ?? path}” isn’t there anymore.`);
    if (found.isFolder) return go({ place: "files", rest: ["host", ...partsOf(path)] });
    const there = all.flatMap((one, index) => {
      const it = one === path ? found : others[index];
      return it && !it.isFolder ? [it.source] : [];
    });
    const shape = await shapeAhead(found.source).catch(() => undefined);
    if (mine === latest) lookAt(there, there.indexOf(found.source), from, shape);
  } catch (error) {
    note(error instanceof Error ? error.message : "It can’t be opened right now.", { wrong: true });
  }
}
