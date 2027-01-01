// Checks the sky against a scratch server whose agents are stand-ins: what lies where, a yes that is
// given on a card, a pile that is laid out, and the ways in and out. `node e2e/sky.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";
import type { Locator, Page } from "playwright";

import { scenario } from "../tests/scenario.ts";
import { owner, quiet } from "./owner.ts";
import { comesOnce, origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });
const s = scenario();

// It begins without any work: what an earlier run left is deleted, and the list forgotten.
await quiet();
const before = await owner<{ data: { id: string; metadata: Record<string, string> }[] }>("GET", "/v1/conversations?limit=100");
for (const one of before.data) if (one.metadata["agent"] !== "personal") await owner("DELETE", `/v1/conversations/${one.id}`);
await owner("DELETE", "/v1/states/work.list").catch(() => undefined);

// The Personal Agent has a computer of its own: only a folder, with the stand-in for Lima.
const its = async () => (await owner<{ data: { id: string }[] }>("GET", "/v1/computers")).data[0];
if (!(await its())) await owner("POST", "/v1/computers", { agent: "personal" });

const { home } = await owner<{ home: string }>("GET", "/v1/machine");
const workspace = `${home}/trip`;
mkdirSync(workspace, { recursive: true });
/** Gives an agent something to do. Gives back the piece of work. */
async function begins(agent: string, title: string, input: string): Promise<string> {
  const { id } = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent, title, workspace } });
  await owner("POST", "/v1/responses", { model: agent, conversation: id, input, background: true });
  return id;
}
const standing = async (id: string) => (await owner<{ agent: { status: string } }>("GET", `/v1/conversations/${id}`)).agent.status;
async function until(what: string, is: () => Promise<boolean>): Promise<void> {
  for (let tries = 0; tries < 80; tries += 1) {
    if (await is()) return;
    await new Promise((done) => setTimeout(done, 250));
  }
  assert.fail(`This never came: ${what}`);
}

const [site, hotels] = [s("work.title"), s("page.title")];
const over = [await begins("claude-code", `${site} 1`, `say ${s("work.both_done")}`), await begins("codex", `${site} 2`, "say hello"), await begins("claude-code", `${site} 3`, `say ${s("work.about")}`)];
await until("three are done", async () => (await Promise.all(over.map(standing))).every((one) => one !== "working"));
const working = await begins("claude-code", hotels, "wait");
const asks = [await begins("claude-code", s("choice.question"), "run ls"), await begins("claude-code", s("chat.question"), "run ls")];
await until("two wait for a yes", async () => (await Promise.all(asks.map(standing))).every((one) => one === "waiting"));


const { page, close } = await scene({ size: "desktop" });
const show = async (name: string, on: Page = page) => void (folder && (await on.waitForTimeout(900), await picture(on, folder, `sky-${name}`)));
const seat = (slot: string) => page.locator(`.sky-seat[data-slot="${slot}"]`);
const settled = () => page.waitForTimeout(700);
/** What floats never stands still for long enough, as a check would have it. */
const press = (part: Locator) => part.click({ force: true });
const isHere = (path: string) => page.waitForURL((url) => url.pathname.endsWith(path));

try {
  await page.goto(`${origin}/work/${over[0]}`);
  await page.locator(".seat:not([inert]) textarea").waitFor();

  // One key leads there. Work that stands alike lies on each other, and what was open waits behind it.
  await page.locator("body").press("0");
  await page.waitForFunction(() => document.documentElement.hasAttribute("data-turned"));
  const twice = await page.locator(".kept[inert]").evaluateAll((all) => all.filter((one) => one.checkVisibility({ visibilityProperty: true })).length);
  assert.equal(twice, 0, "What goes is a picture that draws back, and isn't drawn a second time under it.");
  await page.waitForURL(/\/sky$/);
  await seat("upperLeft").getByRole("button", { name: hotels }).waitFor();
  await seat("lowerRight").getByRole("button", { name: "All 2 need you" }).waitFor();
  await seat("lowerLeft").getByRole("button", { name: "All 3 done today" }).waitFor();
  await seat("upperRight").getByRole("button").first().waitFor();
  assert.equal(await page.locator(".kept:not([inert])").count(), 0);
  assert.equal(await page.locator(".bar").count(), 0);
  await show("1-all");

  // What stays lit is chosen at the top. The rest steps back, and nothing goes away.
  await page.getByRole("group", { name: "What stays lit" }).getByRole("button", { name: /^Needs you/ }).click();
  assert.equal(await page.locator(".sky-seat[data-dim]").count(), 3);
  await show("2-needs-you");
  await page.getByRole("group", { name: "What stays lit" }).getByRole("button", { name: /^All/ }).click();
  assert.equal(await page.locator(".sky-seat[data-dim]").count(), 0);

  // A yes is given on the card. The work goes on, and once it is over it lies with the others.
  await press(seat("lowerRight").getByRole("button", { name: "Allow" }));
  await seat("lowerLeft").getByRole("button", { name: "All 4 done today" }).waitFor({ timeout: 20_000 });
  assert.equal(await seat("lowerRight").getByRole("button", { name: /^All \d/ }).count(), 0);

  // A pile is laid out where it was. Escape folds it, and once more leads back to where the user was.
  await press(seat("lowerLeft").getByRole("button", { name: "All 4 done today" }));
  const laid = page.getByRole("region", { name: "Done today" });
  assert.equal(await laid.getByRole("listitem").count(), 4);
  await show("3-laid");
  await page.keyboard.press("Escape");
  await laid.waitFor({ state: "detached" });
  await comesOnce(page, ".kept:not([inert])", () => page.keyboard.press("Escape"));
  await isHere(over[0] as string);
  assert.equal(await page.locator(".kept:not([inert])").count(), 1);
  await settled();

  // Every card leads into what it stands for, and the way back leads to the sky.
  const leads = async (part: Locator, path: string) => {
    await page.getByRole("button", { name: "Sky: everything at once" }).click();
    await isHere("/sky");
    await settled();
    await press(part);
    await isHere(path);
    await settled();
    assert.equal(await page.locator(".sky-place").count(), 0);
  };
  await leads(seat("upperLeft").getByRole("button", { name: hotels }), working);
  await page.goBack();
  await isHere("/sky");
  await page.keyboard.press("Escape");
  await isHere(over[0] as string);
  await leads(seat("upperRight").getByRole("button").first(), "/computer");
  await leads(page.locator(".sky-fen"), "/");
  await leads(page.getByRole("group", { name: "Devices" }).getByRole("button", { name: /runs Starfen/ }), "/settings/devices");
} finally {
  await close();
}

// Whoever wants nothing to move sees all of it at once.
const still = await scene();
try {
  await still.page.goto(`${origin}/settings/appearance`);
  await still.page.getByRole("switch", { name: "The aurora moves" }).click();
  await still.page.goto(`${origin}/sky`);
  await still.page.waitForFunction(() => {
    const all = [...document.querySelectorAll(".sky-seat, .sky-fen, .sky-top")];
    return all.length > 3 && all.every((one) => one.checkVisibility({ opacityProperty: true }) && !one.getAnimations().some(({ playState }) => playState === "paused"));
  });
} finally {
  await still.close();
}

// On a phone everything has its place on the screen as well, and a pile comes as a sheet.
for (const size of ["phone", "tablet"] as const) {
  const small = await scene({ size });
  const { page: on } = small;
  try {
    await on.goto(`${origin}/work`);
    await on.getByRole("button", { name: "Sky: everything at once" }).first().tap();
    await on.locator(".sky-seat").nth(3).waitFor();
    await on.waitForTimeout(900);
    const outside = await on.locator(".sky-seat, .sky-fen, .sky-mark, .sky-top").evaluateAll((all) =>
      all.map((one) => one.getBoundingClientRect()).filter((box) => box.left < 0 || box.top < 0 || box.right > innerWidth || box.bottom > innerHeight).length);
    assert.equal(outside, 0);
    await show(`4-${size}`, on);
    await on.locator('.sky-seat[data-slot="lowerLeft"]').getByRole("button", { name: /^All 4/ }).tap({ force: true });
    const sheet = on.getByRole("dialog", { name: "Done today" });
    assert.equal(await sheet.getByRole("listitem").count(), 4);
    await show(`5-${size}-laid`, on);
    await sheet.getByRole("button", { name: `${site} 2` }).tap();
    await on.waitForURL((url) => url.pathname.endsWith(over[1] as string));
    assert.equal(await on.locator(".sky-place").count(), 0);
  } finally {
    await small.close();
  }
}
await owner("DELETE", `/v1/computers/${(await its())?.id}`);
console.log("The sky works.");
