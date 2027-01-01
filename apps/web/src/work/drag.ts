// What is in the hand: a line of the list on its way to another place of its folder or onto the
// page, or a folder or a column among the others. The views show it where it would go.
import { knock } from "../platform/knocks.ts";
import { store } from "../state/store.ts";

/** Where it would go: back, to a place among the lines of its folder or among the folders, or to one among the columns. */
export type Aim = { at: "home" | "line" | "column"; place: number };

export type Drag = {
  id: string;
  /** What is held. A column is carried by its head, and stays among the columns, as a folder does among the folders. */
  is: "line" | "folder" | "column";
  aim: Aim;
  /** Whether it was let go of, and is on its way to where it stays. */
  isLanding: boolean;
};

export const home: Aim = { at: "home", place: 0 };

export const drag = store<Drag | undefined>(undefined);

export function aims(aim: Aim): void {
  const now = drag.get();
  if (!now || (now.aim.at === aim.at && now.aim.place === aim.place)) return;
  knock();
  drag.set({ ...now, aim });
}

/** The page as what is in the hand knows it: the columns, or the one that is alone there. */
export type Page = {
  /** The place that something held there comes to. Undefined while it isn't over the page. */
  aim: (x: number, y: number, id: string) => Aim | undefined;
  /** Goes on to the left or right while something is held near its edge. */
  passes: (x: number, time: number) => void;
  /** Where the head of a column is. */
  head: (id: string) => { x: number; y: number } | undefined;
};

export const page: { now?: Page | undefined } = {};
