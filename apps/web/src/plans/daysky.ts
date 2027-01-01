// The light of the sky through a day, for the ring that a time is chosen on. Its colours around
// that ring are in skyclock.css.

/** The light that falls into a room then, by the hour. */
const lights: readonly (readonly [hour: number, colour: string])[] = [
  [0, "#6a55d8"], [5, "#7c68e6"], [6.5, "#f284bc"], [8, "#ff9e7a"], [9.5, "#49eaf2"], [15, "#49eaf2"], [17, "#ff9e7a"], [19, "#f07dbe"], [21, "#7c68e6"], [24, "#6a55d8"],
];

const within = (share: number) => Math.min(1, Math.max(0, share));

export function lightAt(minute: number): string {
  const hour = minute / 60;
  const next = Math.max(1, lights.findIndex(([at]) => at > hour));
  const [one, other] = [lights[next - 1], lights[next]];
  if (!one || !other) return lights[0]?.[1] ?? "";
  const share = (hour - one[0]) / (other[0] - one[0]);
  return `color-mix(in oklab, ${other[1]} ${(share * 100).toFixed(1)}%, ${one[1]})`;
}

/** How much of a day it is: 1 while the sun is up, and 0 at night. */
export function dayAt(minute: number): number {
  const hour = minute / 60;
  return within(Math.min((hour - 5.2) / 0.8, (19.6 - hour) / 0.8));
}

/** How close the sun is to the horizon: 1 as it goes up or down. */
export function lowAt(minute: number): number {
  const hour = minute / 60;
  return within(Math.max((8 - hour) / 1.6, (hour - 16.8) / 1.6));
}
