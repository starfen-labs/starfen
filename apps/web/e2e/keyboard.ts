// A phone's keyboard comes up over the page, and only what stands over it moves: `node e2e/keyboard.ts [folder for pictures]`.
// No browser here has one, so it is made up: it takes its time, and the page is told of it late, as on an iPhone.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import type { Page } from "playwright";

import { scenario } from "../tests/scenario.ts";
import { finger } from "./finger.ts";
import { origin, picture, scene } from "./scene.ts";

if (process.env["STARFEN_ENGINE"] === "webkit") process.exit(0);
const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });
const s = scenario();
const tall = 336;

/** Runs in the page: a keyboard that comes up for a field and goes with it. The page hears of it 380 ms later. */
function makes(tall: number): void {
  const it = window as unknown as { covers: number; asks: (boolean | undefined)[] };
  [it.covers, it.asks] = [0, []];
  const isReal = () => sessionStorage.getItem("keys") === "real";
  Object.defineProperty(VisualViewport.prototype, "height", { get: () => innerHeight - it.covers });
  const says = (covers: number) => setTimeout(() => ((it.covers = covers), visualViewport?.dispatchEvent(new Event("resize"))), 380);
  const writes = () => document.activeElement?.matches("textarea, input:not([type=range])") === true;
  addEventListener("focusin", () => writes() && !isReal() && it.covers === 0 && says(tall));
  addEventListener("focusout", () => setTimeout(() => writes() || says(0)));
  // An iPhone, as far as the page can tell. What it is asked on a focus is written down.
  const supports = CSS.supports.bind(CSS);
  CSS.supports = (...asked: [string, string?]) => asked[0] === "-webkit-touch-callout" || (supports as (...all: unknown[]) => boolean)(...asked);
  const focus = HTMLElement.prototype.focus;
  HTMLElement.prototype.focus = function (how) {
    if (this.matches("textarea, input")) it.asks.push(how?.preventScroll);
    focus.call(this, how);
  };
}

type Seen = { foot: number; line: number; head: number; bar: number };

/** Does something, and looks at every picture for a while: where the foot stands, the newest line, the head and the bar. */
async function follows(page: Page, act: () => Promise<unknown>, during = 1100): Promise<Seen[]> {
  const seen = page.evaluate(async (during) => {
    const part = (name: string) => [...document.querySelectorAll(name)].filter((one) => one.checkVisibility() && !one.closest("[inert]")).at(-1);
    const all: { foot: number; line: number; head: number; bar: number }[] = [];
    for (const ends = performance.now() + during; performance.now() < ends; await new Promise((next) => requestAnimationFrame(next))) {
      const top = (name: string) => part(name)?.getBoundingClientRect().top ?? 0;
      all.push({ foot: top(".talk-foot"), line: part(".talk .line")?.getBoundingClientRect().bottom ?? 0, head: top(".page-head"), bar: top(".bar") });
    }
    return all;
  }, during);
  await act();
  return seen;
}

/** Whether it goes one way without a jump, and all that was said goes along. A guess may be put right, a little at a time. */
function glides(seen: readonly Seen[], way: "up" | "down", what: string, back = 1.5): void {
  const [first, last] = [seen[0], seen.at(-1)];
  assert.ok(first && last && Math.abs(first.foot - last.foot) > 100, `${what}: it moves.`);
  seen.forEach((now, at) => {
    const before = seen[at - 1] ?? now;
    const by = (now.foot - before.foot) * (way === "up" ? -1 : 1);
    assert.ok(by > -back && by < 90, `${what}: a step of ${by} in picture ${at} of ${seen.map((one) => Math.round(one.foot)).join(" ")}`);
    assert.ok(Math.abs(now.foot - now.line - (first.foot - first.line)) < 2, `${what}: the talk stays at the foot in picture ${at}, ${now.foot - now.line} for ${first.foot - first.line}.`);
    assert.ok(Math.abs(now.head - first.head) < 0.5 && Math.abs(now.bar - first.bar) < 0.5, `${what}: the head and the bar stay.`);
  });
}

const { page, close } = await scene({ size: "phone" });
await page.addInitScript(makes, tall);
const show = async (name: string) => void (folder && (await picture(page, folder, `keyboard-${name}`)));

try {
  await page.goto(`${origin}/`);
  const field = page.locator(".composer textarea").first();
  await page.locator(".talk .line").first().waitFor();
  await page.waitForTimeout(900);
  const rests = (await field.boundingBox())!.y;
  const height = 844;

  // The first time its height is a guess, which is put right once the page is told.
  glides(await follows(page, () => field.tap()), "up", "the first time", 6);
  await show("1-up");
  const box = async () => (await page.locator(".composer-line").first().boundingBox())!;
  const up = await box();
  assert.ok(Math.abs(up.y + up.height - (height - tall - 8)) < 1, `The box to write in stands on it, at ${up.y + up.height}.`);
  assert.deepEqual(await page.evaluate(() => (window as unknown as { asks: unknown[] }).asks), [true]);
  assert.equal(await page.evaluate(() => scrollY + (visualViewport?.offsetTop ?? 0)), 0);

  // What is sent leaves the keys with the field, and the newest stays over the foot.
  await field.fill(s("chat.question"));
  await page.getByRole("button", { name: "Send" }).tap();
  await page.locator(".line.theirs.last .bubble").last().waitFor();
  await page.locator(".working").waitFor({ state: "detached" });
  await page.waitForTimeout(700);
  assert.ok(await field.evaluate((one) => one === document.activeElement));
  assert.deepEqual(await box(), up);
  await page.getByRole("button", { name: "Commands, files and photos" }).tap();
  await page.getByRole("listbox", { name: "Commands" }).waitFor();
  assert.ok(await field.evaluate((one) => one === document.activeElement));
  // A row is taller for a finger, and its words stand in the middle of it, beside the sign of the first one.
  const off = await page.locator(".slash-row").evaluateAll((rows) => rows.map((row) => {
    const [box, name] = [row.getBoundingClientRect(), row.querySelector(".name")!.getBoundingClientRect()];
    return Math.abs(name.top + name.height / 2 - box.top - box.height / 2);
  }));
  assert.ok(off.length > 1 && off.every((far) => far < 1.5), `the words of the commands stand ${off.join(", ")}px off the middle of their rows`);
  await show("2-commands");

  // Over a keyboard a finger could push the whole page about. Where nothing under it scrolls the page holds still, and else it lets go.
  await page.evaluate(() => {
    const it = window as unknown as { held: Set<boolean> };
    addEventListener("touchmove", (event) => it.held.add(event.defaultPrevented));
    it.held = new Set();
  });
  const hand = await finger(page);
  const isHeld = async (part: string) => {
    const { x, y, width, height } = (await page.locator(part).last().boundingBox())!;
    const from = { x: x + width / 2, y: y + height / 2 };
    await page.evaluate(() => void ((window as unknown as { held: Set<boolean> }).held = new Set()));
    await hand.drags(from, { x: from.x, y: from.y - 60 }, { steps: 6 });
    return page.evaluate(() => [...(window as unknown as { held: Set<boolean> }).held]);
  };
  assert.deepEqual(await isHeld(".slash-row"), [true], "The page holds still under the list of commands.");
  assert.deepEqual(await isHeld(".composer textarea"), [false], "A field keeps its own ways with a finger.");

  // An iPhone brings the keyboard back by itself once files were picked, and tells the page nothing. So it goes before that.
  const choosing = page.waitForEvent("filechooser");
  await page.getByRole("option", { name: "Add files or photos…" }).tap();
  const chooser = await choosing;
  assert.equal(await field.evaluate((one) => one === document.activeElement), false);
  await chooser.setFiles({ name: s("files.plan"), mimeType: "text/plain", buffer: Buffer.from(s("chat.note_this")) });
  await page.locator(".given-chip").waitFor();
  await page.waitForTimeout(900);
  assert.ok(Math.abs((await field.boundingBox())!.y - rests) < 1, "The box is at the foot again.");
  glides(await follows(page, () => field.tap()), "up", "after files were picked");
  assert.deepEqual(await box(), up);
  await page.getByRole("button", { name: `Leave ${s("files.plan")} out` }).tap();
  await page.locator(".given-chip").waitFor({ state: "detached" });
  assert.deepEqual(await isHeld(".line.theirs .bubble"), [false], "A talk that is longer than the page goes along.");
  await page.waitForTimeout(500);

  // A tap on what was said puts it away, and does nothing else. The next time the page knows how tall it gets.
  const down = await follows(page, () => page.locator(".line.theirs .bubble").last().tap({ position: { x: 14, y: 14 } }));
  glides(down, "down", "away");
  assert.equal(await page.getByRole("button", { name: "Copy what it said" }).count(), 0);
  assert.ok(Math.abs((await field.boundingBox())!.y - rests) < 1);
  const again = await follows(page, () => field.tap());
  glides(again, "up", "the second time");
  const [arrived] = [again.findIndex((now) => Math.abs(now.foot - again.at(-1)!.foot) < 1)];
  assert.ok(again.slice(arrived).every((now) => Math.abs(now.foot - again.at(-1)!.foot) < 1), "It goes there once.");

  // Someone who reads further up stays there.
  await page.locator(".line.theirs .bubble").last().tap({ position: { x: 14, y: 14 } });
  await page.waitForTimeout(700);
  await page.locator(".talk").first().evaluate((talk) => talk.scrollBy({ top: -500, behavior: "instant" }));
  await page.waitForTimeout(300);
  const reads = () => page.locator(".talk").first().evaluate((talk) => talk.scrollTop);
  const at = await reads();
  await field.tap();
  await page.waitForTimeout(900);
  assert.equal(await reads(), at);
  await page.locator(".talk .bubble").nth(1).evaluate(() => (document.activeElement as HTMLElement).blur());
  await page.waitForTimeout(900);
  assert.equal(await reads(), at);

  // A sheet at the bottom rises with it, and its field is seen.
  await page.getByRole("link", { name: "Work" }).last().click();
  await page.getByRole("button", { name: "New work" }).first().click();
  const sheet = page.getByRole("dialog", { name: "New work" });
  const words = sheet.locator("textarea").first();
  await words.waitFor();
  await page.waitForTimeout(900);
  await words.tap();
  await page.waitForTimeout(900);
  await show("3-sheet");
  const seen = (await words.boundingBox())!;
  assert.ok(seen.y > 40 && seen.y + seen.height < height - tall, `The field is seen, at ${seen.y}.`);
  await page.keyboard.press("Escape");
  await sheet.waitFor({ state: "detached" });
  await page.waitForFunction(() => document.documentElement.dataset["keys"] !== "up");

  // Where the keys are real ones none comes up. The page finds that out once, and makes no room for it again.
  await page.evaluate(() => sessionStorage.setItem("keys", "real"));
  await page.goto(`${origin}/`);
  await field.waitFor();
  await page.waitForTimeout(900);
  await field.tap();
  await page.waitForFunction(() => document.documentElement.dataset["keys"] === "up");
  await page.waitForFunction(() => document.documentElement.dataset["keys"] === "down");
  await page.waitForTimeout(600);
  await page.locator(".line.theirs .bubble").last().tap({ position: { x: 14, y: 14 } });
  await page.waitForTimeout(300);
  const still = await follows(page, () => field.tap(), 600);
  assert.ok(still.every((now) => now.foot === still[0]!.foot), "Nothing moves for real keys.");
} finally {
  await close();
}
console.log("The keyboard comes up, and nothing jumps.");
