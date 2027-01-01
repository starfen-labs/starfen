// What a finger does on a phone: it pulls a sheet down, takes a line of the list to the side, and goes
// back from the edge of the screen: `node e2e/touch.ts [folder for pictures]`. Only Chromium can be told of one.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { scenario } from "../tests/scenario.ts";
import { finger } from "./finger.ts";
import { owner } from "./owner.ts";
import { base, origin, picture, scene } from "./scene.ts";

if (process.env["STARFEN_ENGINE"] === "webkit") process.exit(0);
const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });
const s = scenario();
const { id } = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title: s("work.title") } });
const { page, close } = await scene({ size: "phone" });

const { drags, tell } = await finger(page);
const show = async (name: string) => void (folder && (await picture(page, folder, `touch-${name}`)));

try {
  // What the finger feels is written down.
  const feels = () => page.evaluate(() => Object.assign(window, { knocks: [], vibrate: Object.assign(navigator, { vibrate: (time: number) => (window as unknown as { knocks: number[] }).knocks.push(time) > 0 }) }));
  await feels();
  const knocks = () => page.evaluate(() => (window as unknown as { knocks: number[] }).knocks.splice(0));
  await page.getByRole("link", { name: "Work" }).last().click();

  // A sheet that is pulled a little springs back to where it was.
  const card = page.locator(".panel-card");
  const sheet = page.getByRole("dialog", { name: "New work" });
  /** Where the card stands once it rests. */
  const rests = async () => {
    await page.waitForFunction(() => document.querySelector(".panel-card")?.getAnimations().length === 0);
    return (await card.boundingBox())!;
  };
  const opens = async () => {
    await page.getByRole("button", { name: "New work" }).first().click();
    await sheet.waitFor();
    return rests();
  };
  const place = await opens();
  const top = place.y + 14;
  let low = 0;
  await drags({ x: 200, y: top }, { x: 200, y: top + 40 }, { then: async () => (await show("1-pulled"), void (low = (await card.boundingBox())!.y)) });
  // The browser keeps the first few steps to itself, until it is sure that the finger moves.
  assert.ok(low > place.y + 20 && low < place.y + 41, `It went along with the finger, by ${low - place.y}.`);
  await page.waitForFunction((y) => Math.abs((document.querySelector(".panel-card")?.getBoundingClientRect().y ?? 0) - y) < 1, place.y);
  assert.equal(await sheet.count(), 1);
  assert.deepEqual(await knocks(), []);
  // Far enough, and a short throw, both close it. The finger feels where it is far enough.
  await drags({ x: 200, y: top }, { x: 200, y: top + place.height * 0.6 }, { then: async () => undefined });
  assert.equal((await knocks()).length, 1);
  await sheet.waitFor({ state: "detached" });
  await opens();
  await drags({ x: 200, y: top }, { x: 200, y: top + 100 }, { steps: 2 });
  await sheet.waitFor({ state: "detached" });
  await page.waitForFunction(() => document.querySelector("[data-leaves]") === null);

  // The lit piece of the bar is a drop in the hand: it is carried over the places, each of which is felt,
  // and the one where it is let go opens. A press alone opens the one under it, once.
  const tab = async (name: string) => {
    const box = (await page.locator(".bar .segments a", { hasText: name }).boundingBox())!;
    return { x: box.x + box.width / 2, y: box.y + box.height / 2 };
  };
  const lies = () => page.locator(".bar .segments").evaluate((part) => Number(getComputedStyle(part).getPropertyValue("--at")));
  const steps = () => page.evaluate(() => history.length);
  await knocks();
  await drags(await tab("Work"), await tab("Files"), { then: async () => (await show("2-drop"), assert.ok(Math.abs((await lies()) - 2) < 0.1), assert.match(page.url(), /work/)) });
  await page.waitForURL(/\/files/);
  assert.equal((await knocks()).length, 1);
  const before = await steps();
  await drags(await tab("Files"), { x: (await tab("Files")).x - 20, y: (await tab("Files")).y });
  await page.waitForTimeout(400);
  assert.deepEqual([await lies(), await steps()], [2, before], "It falls back to where it was.");
  await page.touchscreen.tap((await tab("Work")).x, (await tab("Work")).y);
  await page.waitForURL(/\/work/);
  await page.waitForTimeout(400);
  assert.deepEqual([await lies(), await steps()], [1, before + 1]);

  // The search hangs at the top. Nothing pulls that down.
  await page.getByRole("button", { name: "Search" }).click();
  const search = page.getByRole("dialog", { name: "Search" });
  await search.waitFor();
  const field = await rests();
  await drags({ x: 200, y: field.y + field.height - 12 }, { x: 200, y: field.y + field.height + 200 }, { then: async () => void (low = (await card.boundingBox())!.y) });
  assert.equal(low, field.y);
  assert.equal(await search.count(), 1);
  await page.keyboard.press("Escape");

  // A line of the list goes along to the left. Let go early, it springs back, and nothing opens.
  const row = page.locator(`.work-row[data-id="${id}"]`);
  await row.waitFor();
  await row.evaluate((one) => one.scrollIntoView({ block: "center", behavior: "instant" }));
  await knocks();
  const at = (await row.boundingBox())!;
  /** Where a finger comes down on it, wherever the list is by now. */
  const onRow = async () => {
    await page.waitForTimeout(500);
    const now = (await row.boundingBox())!;
    return { x: now.x + now.width * 0.8, y: now.y + now.height / 2 };
  };
  let from = await onRow();
  await drags(from, { x: from.x - 70, y: from.y + 6 }, { then: async () => (await show("2-line"), void (low = (await row.boundingBox())!.x)) });
  assert.ok(low < at.x - 40, `It went along with the finger, to ${low} from ${at.x}.`);
  await page.waitForFunction(([id, x]) => document.querySelector(`.work-row[data-id="${id}"]`)?.getBoundingClientRect().x === x, [id, at.x] as const);
  assert.deepEqual(await knocks(), []);
  assert.equal(new URL(page.url()).pathname, `${base}/work`);
  // Up and down, the finger moves the list and not the line.
  await drags(from, { x: from.x - 12, y: from.y - 90 }, { then: async () => void (low = (await row.boundingBox())!.x) });
  assert.equal(low, at.x);
  // Far enough, it is archived, and can be had back.
  from = await onRow();
  await drags(from, { x: from.x - at.width * 0.55, y: from.y }, { then: () => show("3-line-far") });
  assert.equal((await knocks()).length, 1);
  await row.waitFor({ state: "detached" });
  await page.getByRole("button", { name: "Undo" }).click();
  await row.waitFor();
  // Thrown, it needs no long way.
  from = await onRow();
  await drags(from, { x: from.x - 90, y: from.y }, { steps: 3 });
  await row.waitFor({ state: "detached" });
  await page.getByRole("button", { name: "Undo" }).click();

  // A tap on what the agent said tells when it was, and what can be done with it.
  await page.addInitScript(() => Object.defineProperty(Navigator.prototype, "share", { configurable: true, value: async (what: { text: string }) => sessionStorage.setItem("shared", what.text) }));
  await page.goto(`${origin}/`);
  const said = page.locator(".line.theirs.last .bubble").last();
  await said.waitFor();
  await page.waitForTimeout(700);
  const copies = page.getByRole("button", { name: "Copy what it said" });
  assert.equal(await copies.count(), 0);
  await said.tap({ position: { x: 14, y: 14 } });
  await copies.waitFor();
  await page.waitForTimeout(500);
  await show("4-line-told");
  await page.getByRole("button", { name: "Share what it said" }).tap();
  assert.equal(await page.evaluate(() => sessionStorage.getItem("shared")?.replaceAll("`", "")), (await said.innerText()).trim());
  const mine = page.locator(".line.mine .bubble").last();
  await mine.tap({ position: { x: 14, y: 14 } });
  await copies.waitFor({ state: "detached" });
  await page.waitForTimeout(500);
  assert.ok(await page.locator(".line.mine .said-at").last().isVisible());
  await mine.tap({ position: { x: 14, y: 14 } });
  await page.waitForTimeout(500);
  assert.ok(!(await page.locator(".line.mine .said-at").last().isVisible()));

  // A picture goes along to both sides, for the one that lies there.
  await page.goto(`${origin}/files/shared/trip/photos?file=beach.jpg`);
  const shown = async (name: string) => {
    await page.getByRole("heading", { name }).waitFor();
    await page.locator(".pane-body > .shown-picture[data-there]").waitFor();
    await page.waitForTimeout(600);
  };
  await shown("beach.jpg");
  await drags({ x: 300, y: 420 }, { x: 260, y: 424 }, { then: () => show("5-picture") });
  await page.waitForFunction(() => document.querySelector<HTMLElement>(".pane-body > .shown-picture")!.dataset["swiped"] === undefined);
  await shown("beach.jpg");
  await drags({ x: 330, y: 420 }, { x: 90, y: 420 }, { then: () => show("6-picture-far") });
  await shown("cliffs.jpg");
  await drags({ x: 100, y: 420 }, { x: 260, y: 420 }, { steps: 3 });
  await shown("beach.jpg");
  // Before the first comes the last.
  await drags({ x: 100, y: 420 }, { x: 260, y: 420 }, { steps: 3 });
  await shown("Sea 09.10.png");

  // A finger that rests on a file asks what can be done with it. Lifted, it opens nothing, and the menu stays.
  await page.goto(`${origin}/files/shared/trip/photos`);
  const tile = (await page.locator('.file-row[data-name="cliffs.jpg"]').boundingBox())!;
  await feels();
  await tell("touchStart", [{ x: tile.x + 60, y: tile.y + tile.height / 2 }]);
  const opensIt = page.getByRole("menuitem", { name: "Open" });
  await opensIt.waitFor();
  await page.waitForTimeout(900);
  await tell("touchEnd", []);
  await page.waitForTimeout(300);
  assert.equal(await opensIt.count(), 1);
  assert.equal(new URL(page.url()).searchParams.get("file"), null);
  assert.equal((await knocks()).length, 1);
  await page.keyboard.press("Escape");
  await page.goto(`${origin}/work`);

  // A phone shows the way back under the finger by itself. Then the page doesn't glide there a second time.
  await row.click();
  await page.waitForURL(`**/work/${id}`);
  await page.waitForTimeout(900);
  const moved = await page.evaluate(async () => {
    Object.defineProperty(PopStateEvent.prototype, "hasUAVisualTransition", { get: () => true });
    const gone = new Promise((heard) => addEventListener("popstate", heard, { once: true }));
    history.back();
    await gone;
    await new Promise((next) => requestAnimationFrame(() => requestAnimationFrame(next)));
    return document.querySelector(".kept:not([inert]) .page")!.getAnimations().length + document.querySelector(".kept:not([inert]) .side")!.getAnimations().length;
  });
  assert.equal(moved, 0);
  await row.waitFor();

  // Whoever turns the phone stays at what was said last, and has one head less above it.
  await page.goto(`${origin}/`);
  const talk = page.locator(".talk").first();
  const isLow = () => talk.evaluate((box) => box.scrollHeight > box.clientHeight + 200 && box.scrollHeight - box.scrollTop - box.clientHeight < 2);
  const turned = async (width: number, height: number) => {
    await page.setViewportSize({ width, height });
    await page.waitForTimeout(500);
    assert.ok(await isLow(), `${width} by ${height}`);
  };
  await page.locator(".line").first().waitFor();
  await page.waitForTimeout(600);
  assert.ok(await isLow());
  await turned(844, 390);
  // The bar is full there, and still no sign in it is smaller than it is drawn.
  const small = await page.locator(".bar svg").evaluateAll((all) => all.filter((one) => one.checkVisibility() && one.getBoundingClientRect().width < Number(one.getAttribute("width"))).length);
  assert.equal(small, 0);
  await show("7-turned");
  await turned(390, 844);
} finally {
  await close();
  await owner("DELETE", `/v1/conversations/${id}`);
}
console.log("A finger does what it should.");
