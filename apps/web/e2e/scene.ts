// A browser of one size that is let in to the scratch server, for the checks and pictures here.
import { join } from "node:path";

import { chromium, webkit } from "playwright";
import type { BrowserContext, Page } from "playwright";

import { code } from "./owner.ts";

export const sizes = {
  phone: { viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true },
  tablet: { viewport: { width: 834, height: 1194 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true },
  desktop: { viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2, isMobile: false, hasTouch: false },
} as const;

export type Size = keyof typeof sizes;
export type Scene = { page: Page; context: BrowserContext; close(): Promise<void> };

/** Where the page stands, without the slash at its end. */
export const origin = process.env["STARFEN_WEB"] ?? "http://127.0.0.1:7830";
/** What the address of a page has before its own part: nothing, unless the page shares its server. */
export const base = new URL(origin).pathname.replace(/\/$/, "");

type Asked = { size?: Size; sky?: "day" | "night"; engine?: "chromium" | "webkit"; joins?: boolean; worker?: boolean };

/** Opens a browser. With `joins`, it is let in first, by a code that needs nobody's yes. Its own `worker` is only
 * there for who asks for it: in Safari's engine no answer can be made up behind one. */
export async function scene({ size = "desktop", sky = process.env["STARFEN_SKY"] === "day" ? "day" : "night", engine = process.env["STARFEN_ENGINE"] === "webkit" ? "webkit" : "chromium", joins = true, worker = false }: Asked = {}): Promise<Scene> {
  // The whole browser and not its small stand-in, which draws the glass wrong. Its graphics run
  // inside its own process: a separate one doesn't start in every sandbox.
  const browser = await (engine === "webkit" ? webkit.launch() : chromium.launch({ channel: "chromium", args: ["--in-process-gpu"] }));
  // WebKit takes no phone's ways as an option: there the size alone has to do.
  const made = engine === "webkit" ? { viewport: sizes[size].viewport, deviceScaleFactor: sizes[size].deviceScaleFactor, hasTouch: sizes[size].hasTouch } : sizes[size];
  const context = await browser.newContext({ ...made, colorScheme: sky === "day" ? "light" : "dark", serviceWorkers: worker ? "allow" : "block" });
  const page = await context.newPage();
  // What the page finds wrong with itself fails the check. That the server said no to something doesn't,
  // nor that the small look of a page runs nothing.
  const says = (text: string) => {
    if (text.startsWith("Blocked script execution in")) return;
    console.log(`[${size}] ${text}`);
    // Safari's engine tells too when a computer that is turned off cuts the line to its screen, and when a page
    // is left while a part of it still loads.
    if (!/^(Failed to load resource|Refused to apply a stylesheet|WebSocket connection to .* The network connection was lost|TypeError: Importing a module script failed)/.test(text)) process.exitCode = 1;
  };
  page.on("console", (said) => said.type() === "error" && says(said.text()));
  page.on("pageerror", (error) => says(error.message));
  if (joins) {
    await page.goto(`${origin}/#pair=${await code()}`);
    // Where nobody was introduced yet, the first pages are what comes.
    await page.waitForSelector(".bar, .arrival", { timeout: 15_000 });
    // Nothing that is pressed arrives in Safari's engine while the display of the Mac sleeps.
    if (engine === "webkit") await page.locator(".bar a, .arrival button").first().click({ trial: true, timeout: 4000 }).catch(() => Promise.reject(new Error("The display sleeps: Safari’s engine hears no presses then.")));
  }
  return { page, context, close: () => browser.close() };
}

/** Does something that brings a part of the page, and looks at every picture of it: it comes once, and never pales again. */
export async function comesOnce(page: Page, part: string, act: () => Promise<unknown>): Promise<void> {
  const seen = page.evaluate(async (part) => {
    const all: number[] = [];
    for (let ends = Infinity; performance.now() < ends; await new Promise((next) => requestAnimationFrame(next))) {
      const one = document.querySelector(part);
      if (!one) continue;
      if (all.length === 0) ends = performance.now() + 1600;
      all.push(Number(getComputedStyle(one).opacity));
    }
    return all;
  }, part);
  await act();
  const all = await seen;
  const falls = all.findIndex((now, at) => now < (all[at - 1] ?? 0) - 0.02);
  if (falls >= 0 || all.at(-1) !== 1) throw new Error(`${part} came and paled again: ${all.slice(Math.max(0, falls - 3), falls + 6).join(" ")}`);
}

/** Takes a picture of the page as it is, and says where it is. */
export async function picture(page: Page, folder: string, name: string): Promise<string> {
  const file = join(folder, `${name}.png`);
  await page.screenshot({ path: file });
  console.log(file);
  return file;
}
