// Checks several pieces of work side by side: `node e2e/columns.ts [folder]`. What stands beside what,
// carrying a column by its head and a line from the list, and archiving work that isn't done.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });
const s = scenario();

// It begins without any work: what an earlier run left is deleted, and the list forgotten.
const before = await owner<{ data: { id: string; metadata: Record<string, string> }[] }>("GET", "/v1/conversations?limit=100");
for (const one of before.data) if (one.metadata["agent"] !== "personal") await owner("DELETE", `/v1/conversations/${one.id}`);
await owner("DELETE", "/v1/states/work.list").catch(() => undefined);

const { home } = await owner<{ home: string }>("GET", "/v1/machine");
const agents = ["claude-code", "codex", "claude-code", "opencode", "claude-code", "codex"];
const works: string[] = [];
for (const [index, agent] of agents.entries()) {
  const workspace = `${home}/${index < 4 ? "trip" : "photos"}`;
  mkdirSync(workspace, { recursive: true });
  const { id } = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent, title: `${s("work.title")} ${index + 1}`, workspace } });
  works.push(id);
}
const [one, two, three, four, five, six] = works as [string, string, string, string, string, string];

const { page, close } = await scene({ size: "desktop" });
const show = async (name: string) => void (folder && (await picture(page, folder, `columns-${name}`)));
const seat = (id: string) => page.locator(`.seat[data-seat="${id}"]:not([inert])`);
const line = (id: string) => page.locator(`.work-line[data-work="${id}"]`);
const settled = () => page.waitForTimeout(650);
/** Those that stand on the page, from the left to the right. */
const stand = async () => {
  const all = await page.locator(".seats > .seat:not([inert])").evaluateAll((seats) => seats.map((one) => ({ id: (one as HTMLElement).dataset["seat"], x: (one as HTMLElement).offsetLeft })));
  return all.sort((a, b) => a.x - b.x).map(({ id }) => works.indexOf(id ?? "") + 1).join(" ");
};
const middle = async (part: ReturnType<typeof line>) => {
  const box = await part.boundingBox();
  assert.ok(box);
  return { x: box.x + box.width / 2, y: box.y + box.height / 2 };
};
/** Where the plates of the columns are in every picture for a while, from the left to the right. It goes on beside what is done meanwhile. */
const plates = () =>
  page.evaluate(async () => {
    const all: { left: number; right: number }[][] = [];
    for (const began = performance.now(); performance.now() - began < 900; await new Promise(requestAnimationFrame)) {
      const seats = [...document.querySelectorAll(".seats > .seat:not([inert]) > .seat-plate")].map((plate) => plate.getBoundingClientRect());
      all.push(seats.map(({ left, right }) => ({ left, right })).sort((a, b) => a.left - b.left));
    }
    return all;
  });
/** Takes something with the pointer, and brings it there in small steps. */
async function carry(from: { x: number; y: number }, to: { x: number; y: number }, look?: () => Promise<void>): Promise<void> {
  await page.mouse.move(from.x, from.y);
  await page.mouse.down();
  await page.mouse.move(to.x, to.y, { steps: 14 });
  await settled();
  await look?.();
  await page.mouse.up();
  await settled();
}

try {
  await page.goto(`${origin}/work/${one}`);
  await seat(one).waitFor();
  assert.equal(await stand(), "1");

  // One beside the other, from the line in the list. Both have the same room, and the new one is looked at.
  await line(two).hover();
  await show("1-line");
  const whole = await seat(one).boundingBox();
  const ways = plates();
  await page.getByRole("button", { name: `Open ${s("work.title")} 2 beside` }).click();
  await seat(two).waitFor();
  // The first makes room as fast as the second comes, so that neither lies on the other on the way.
  const both = (await ways).filter((all) => all.length === 2) as [{ left: number; right: number }, { left: number; right: number }][];
  assert.ok(whole && both[0] && both[0][0].right > whole.x + whole.width * 0.7, "the first column was narrow at once");
  // Safari's engine tells of an edge that is laid out up to two milliseconds later than of one that glides.
  const off = process.env["STARFEN_ENGINE"] === "webkit" ? 10 : 3;
  assert.ok(both.every(([first, second]) => Math.abs(second.left - first.right - 10) < off), "one column lay on the other");
  await settled();
  assert.equal(await stand(), "1 2");
  const [left, right] = [await seat(one).boundingBox(), await seat(two).boundingBox()];
  assert.ok(left && right && Math.abs(left.width - right.width) < 1 && Math.abs(right.x - left.x - left.width - 10) < 1);
  assert.ok(page.url().endsWith(two));
  assert.equal(await page.locator(".columns-map").count(), 0, "both have room, so nothing shows where they are");

  // Each has all of its talk.
  for (const [id, words] of [[one, "say hello"], [two, "say more"]] as const) {
    const box = seat(id).locator("textarea");
    await box.fill(words);
    await box.press("Enter");
    await seat(id).locator(".line.theirs .bubble").first().waitFor({ timeout: 30_000 });
  }
  await seat(one).locator(".working").waitFor({ state: "detached", timeout: 30_000 });
  await show("2-two");

  // Alone and back again, by the head, the button and the key.
  await seat(two).locator(".work-head-names").dblclick();
  await settled();
  assert.equal(await stand(), "2");
  await show("3-alone");
  await page.getByRole("button", { name: "2 columns" }).click();
  await settled();
  assert.equal(await stand(), "1 2");
  await page.locator("body").press("b");
  assert.equal(await stand(), "2");
  await page.locator("body").press("b");
  await settled();
  assert.equal(await stand(), "1 2");

  // More than two go on to the right, and the bar shows all of them.
  await line(three).click({ button: "right" });
  await page.getByRole("menuitem", { name: "Open beside" }).click();
  await seat(three).waitFor();
  await line(five).hover();
  await page.getByRole("button", { name: `Open ${s("work.title")} 5 beside` }).click();
  await seat(five).waitFor();
  await settled();
  assert.equal(await stand(), "1 2 3 5");
  assert.equal(await page.locator(".columns-map button").count(), 4);
  await show("4-four");

  // The one that is chosen comes whole into sight: by the map, by a press, and by the keys.
  await page.locator(".columns-map button").first().click();
  await settled();
  assert.ok(page.url().endsWith(one) && ((await seat(one).boundingBox())?.x ?? 0) > 232);
  await seat(two).locator(".talk").click();
  assert.ok(page.url().endsWith(two));
  await page.locator("body").press(process.platform === "darwin" ? "Alt+ArrowRight" : "]");
  await settled();
  assert.ok(page.url().endsWith(three));

  // A column is carried by its head, and the others make way.
  const head = await middle(seat(two).locator(".work-head-names"));
  await page.locator(".columns-map button").first().click();
  await settled();
  const from = await middle(seat(two).locator(".work-head-names"));
  await carry(from, { x: from.x - 420, y: head.y + 30 }, () => show("5-carried"));
  assert.equal(await stand(), "2 1 3 5");
  // Given up, it goes back.
  const again = await middle(seat(two).locator(".work-head-names"));
  await page.mouse.move(again.x, again.y);
  await page.mouse.down();
  await page.mouse.move(again.x + 420, again.y, { steps: 10 });
  await settled();
  await page.keyboard.press("Escape");
  await page.mouse.up();
  await settled();
  assert.equal(await stand(), "2 1 3 5");

  // A line of the list is carried onto the page, to where there is room for it.
  await carry(await middle(line(four)), { x: 700, y: 420 }, () => show("6-over"));
  assert.equal(await stand(), "2 4 1 3 5");
  assert.ok(page.url().endsWith(four));

  // Closing one goes to its neighbour, and the work stays in the list.
  await seat(four).getByRole("button", { name: /^Close the column/ }).click();
  await settled();
  assert.equal(await stand(), "2 1 3 5");
  assert.ok(page.url().endsWith(one));
  await line(four).waitFor();

  // In the list, a line is carried to another place of its folder. The order is kept for every device.
  const first = await page.locator(".work-lines").first().locator(".work-line").evaluateAll((all) => all.map((one) => (one as HTMLElement).dataset["work"]));
  const [top, last] = [page.locator(`.work-line[data-work="${first[0]}"]`), page.locator(`.work-line[data-work="${first.at(-1)}"]`)];
  await carry(await middle(top), await middle(last), () => show("7-line"));
  const after = await page.locator(".work-lines").first().locator(".work-line").evaluateAll((all) => all.map((one) => (one as HTMLElement).dataset["work"]));
  assert.deepEqual(after, [...first.slice(1), first[0]]);

  // A folder is carried by its head: all of them are folded meanwhile. Given up, everything is as it was.
  const names = () => page.locator(".work-folder-name").allTextContents();
  const heads = page.locator(".work-folder-name");
  const [above, below] = await names();
  assert.equal(await heads.count(), 2);
  const second = await middle(heads.nth(1));
  await page.mouse.move(second.x, second.y);
  await page.mouse.down();
  await page.mouse.move(second.x, second.y - 8, { steps: 4 });
  await settled();
  assert.equal(await page.locator('.work-folder-name[aria-expanded="true"]').count(), 0);
  await page.mouse.move(second.x, second.y - 46, { steps: 8 });
  await settled();
  await show("8-folder");
  assert.deepEqual(await names(), [below, above, below]);
  await page.keyboard.press("Escape");
  await page.mouse.up();
  await page.waitForTimeout(1100);
  assert.deepEqual(await names(), [above, below]);
  assert.equal(await page.locator('.work-folder-name[aria-expanded="true"]').count(), 2);
  await carry(await middle(heads.nth(1)), { x: second.x, y: second.y - 60 });
  await settled();
  assert.deepEqual(await names(), [below, above]);
  const order = await owner<{ value: { folders: string[] } }>("GET", "/v1/states/work.list");
  assert.deepEqual(order.value.folders.map((one) => one.split("/").at(-1)), [below, above]);
  // One that is folded is so on the next visit too, and a press that didn't carry anything folds.
  await heads.first().click();
  assert.equal(await heads.first().getAttribute("aria-expanded"), "false");

  // What isn't done is stopped before it is archived, once the user says so.
  const box = seat(one).locator("textarea");
  await box.fill("wait");
  await box.press("Enter");
  await seat(one).locator(".working").waitFor({ timeout: 30_000 });
  await seat(one).getByRole("button", { name: /^More about/ }).click();
  await page.getByRole("menuitem", { name: "Archive" }).click();
  await show("9-sure");
  await page.getByRole("button", { name: "Stop and archive" }).click();
  await line(one).waitFor({ state: "detached", timeout: 3000 });
  await settled();
  assert.equal(await stand(), "2 3 5");
  await page.getByRole("button", { name: "Undo" }).click();
  // Its folder is folded.
  await line(one).waitFor({ state: "attached" });
  await settled();
  assert.equal(await stand(), "2 1 3 5");

  // How they stand is still there on the next visit.
  await page.reload();
  await seat(three).waitFor();
  await settled();
  assert.equal(await stand(), "2 1 3 5");
  assert.deepEqual(await heads.evaluateAll((all) => all.map((one) => one.getAttribute("aria-expanded"))), ["false", "true"]);
} finally {
  await close();
}

// Two have room on a tablet that is held upright. A phone shows one, and keeps how the others stand.
const kept = JSON.stringify({ works: [one, six], isBeside: true });
for (const [size, shows] of [["tablet", 2], ["phone", 1]] as const) {
  const small = await scene({ size });
  try {
    await small.page.evaluate((now) => localStorage.setItem("starfen.work.columns", now), kept);
    await small.page.goto(`${origin}/work/${six}`);
    await small.page.locator(`.seat[data-seat="${six}"]`).waitFor();
    await small.page.waitForTimeout(700);
    assert.equal(await small.page.locator(".seats > .seat:not([inert])").count(), shows);
    if (folder) await picture(small.page, folder, `columns-10-${size}`);
    assert.deepEqual(await small.page.evaluate(() => JSON.parse(localStorage.getItem("starfen.work.columns") ?? "{}").works), [one, six]);
  } finally {
    await small.close();
  }
}
console.log("Side by side works.");
