// Which lights a sky has. Each band is two colours, how far down it hangs, and how strong it is:
// the same lights as in the Mac app, so that a place looks the same in both.
import type { Sky } from "../platform/sky.ts";

/** The places that have a sky of their own. */
export type Place = "sky" | "work" | "fen" | "files" | "ask" | "all";
export type Light = "green" | "glacier" | "violet" | "pink" | "ember";
export type Band = { low: Light; high: Light; y: number; strength: number };

/** Red, green and blue between 0 and 1, for drawing light by hand. */
export const parts: Record<Light, readonly [number, number, number]> = {
  green: [26 / 255, 1, 155 / 255],
  glacier: [73 / 255, 234 / 255, 242 / 255],
  violet: [146 / 255, 131 / 255, 1],
  pink: [1, 127 / 255, 192 / 255],
  ember: [1, 189 / 255, 74 / 255],
};

const band = (low: Light, high: Light, y: number, strength: number): Band => ({ low, high, y, strength });

// By day the light is pale, and what tells one place from another is its colour alone.
const all: Record<Place, Record<Sky, Band[]>> = {
  sky: both([band("green", "glacier", 0.5, 1), band("violet", "pink", 0.34, 0.75), band("glacier", "violet", 0.66, 0.6)]),
  work: {
    night: [band("green", "glacier", 0.3, 0.9), band("glacier", "green", 0.52, 0.5), band("violet", "glacier", 0.16, 0.35)],
    day: [band("green", "green", 0.32, 1), band("green", "glacier", 0.54, 0.75), band("glacier", "green", 0.16, 0.5)],
  },
  fen: {
    night: [band("violet", "pink", 0.3, 0.95), band("pink", "violet", 0.52, 0.5), band("glacier", "violet", 0.16, 0.4)],
    day: [band("violet", "pink", 0.32, 1), band("pink", "violet", 0.54, 0.75), band("pink", "pink", 0.16, 0.5)],
  },
  files: {
    night: [band("glacier", "violet", 0.3, 0.9), band("green", "glacier", 0.54, 0.45), band("violet", "glacier", 0.16, 0.4)],
    day: [band("glacier", "glacier", 0.32, 1), band("glacier", "violet", 0.54, 0.7), band("glacier", "glacier", 0.16, 0.6)],
  },
  ask: both([band("ember", "pink", 0.3, 0.8), band("violet", "ember", 0.5, 0.4)]),
  all: both([
    band("green", "glacier", 0.62, 0.9),
    band("violet", "pink", 0.4, 0.8),
    band("glacier", "violet", 0.22, 0.6),
    band("pink", "violet", 0.8, 0.45),
  ]),
};

function both(bands: Band[]): Record<Sky, Band[]> {
  return { night: bands, day: bands };
}

export function bands(place: Place, sky: Sky): Band[] {
  return all[place][sky];
}

/** How strong the aurora is on a sky, for what the user set between 0 and 1. */
export function strength(sky: Sky, set: number): number {
  return Math.min(1, (sky === "night" ? 1.12 : 0.59) * set);
}
