// The places of the app, in the order they have everywhere: in the bar, and under ⌘1, ⌘2, ⌘3.
import type { Sign } from "../design/icons.ts";
import type { Place as Lights } from "../design/lights.ts";

export type Place = {
  /** The first part of its address: "" is where the app opens. */
  at: string;
  name: string;
  sign: Sign;
  /** The lights of its sky. */
  sky: Lights;
};

export const places: readonly Place[] = [
  { at: "", name: "Personal Agent", sign: "talk", sky: "fen" },
  { at: "work", name: "Work", sign: "work", sky: "work" },
  { at: "files", name: "Files", sign: "files", sky: "files" },
];

export const settings: Place = { at: "settings", name: "Settings", sign: "settings", sky: "files" };

export function placeAt(at: string): Place {
  return [...places, settings].find((place) => place.at === at) ?? (places[0] as Place);
}
