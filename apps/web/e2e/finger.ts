// A finger on the screen, as Chromium can be told of one. Safari's engine can't.
import type { Page } from "playwright";

export type Place = { x: number; y: number };
type Drags = (from: Place, to: Place, how?: { steps?: number; then?: () => Promise<void> }) => Promise<void>;

export async function finger(page: Page): Promise<{ tell: (type: "touchStart" | "touchMove" | "touchEnd", points: Place[]) => Promise<unknown>; drags: Drags }> {
  const line = await page.context().newCDPSession(page);
  const tell = (type: "touchStart" | "touchMove" | "touchEnd", points: Place[]) => line.send("Input.dispatchTouchEvent", { type, touchPoints: points });
  return {
    tell,
    /** Puts a finger down and takes it somewhere, in about a frame for each step. `then` looks while it is still there. */
    async drags(from, to, { steps = 12, then } = {}) {
      await tell("touchStart", [from]);
      for (let at = 1; at <= steps; at += 1) {
        await tell("touchMove", [{ x: from.x + ((to.x - from.x) * at) / steps, y: from.y + ((to.y - from.y) * at) / steps }]);
        await page.waitForTimeout(16);
      }
      if (then) {
        // One that rests before it lets go doesn't throw anything.
        await page.waitForTimeout(140);
        await then();
      }
      await tell("touchEnd", []);
    },
  };
}
