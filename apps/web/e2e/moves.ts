// Checks several files at once: selecting them, taking them to a folder with the pointer or by a menu,
// and taking that back, against a scratch server: `node e2e/moves.ts [folder]`.
import assert from "node:assert/strict";
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from "node:fs";

import type { Page } from "playwright";

import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });
const { shared } = await owner<{ shared: string }>("GET", "/v1/machine");
const place = `${shared}/moves`;
const files = ["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"];
const inside = (name = "") => readdirSync(`${place}/${name}`).sort();

function begin(): void {
  rmSync(place, { recursive: true, force: true });
  mkdirSync(`${place}/later`, { recursive: true });
  for (const name of files) writeFileSync(`${place}/${name}`, `${name}\n`);
  writeFileSync(`${place}/later/b.txt`, "It was there before.\n");
}

/** A row of the folder that is open, and not of the one that is just going. */
const row = (page: Page, name: string) => page.locator(`.file-row[data-name="${name}"]:not([data-leaves] *)`);
const notes = (page: Page, text: string) => page.locator(".note", { hasText: text });
/** The list lies still: what glides to its place can't be taken there yet. */
const still = (page: Page) => page.waitForFunction(() => document.querySelector(".kept:not([inert]) .file-rows")?.getAnimations({ subtree: true }).length === 0);

begin();
const { page, close } = await scene({ size: "desktop" });
try {
  await page.goto(`${origin}/files/shared/moves`);
  await row(page, "a.txt").waitFor();

  // The round check under the pointer selects one, and a click with Shift all up to another.
  await row(page, "b.txt").hover();
  await page.getByRole("checkbox", { name: "Select b.txt" }).click();
  await row(page, "d.txt").locator("a").click({ modifiers: ["Shift"] });
  await page.getByRole("heading", { name: "3 selected" }).waitFor();
  assert.equal(new URL(page.url()).search, "", "Selecting opens nothing.");
  await row(page, "c.txt").locator("a").click();
  await page.getByRole("heading", { name: "2 selected" }).waitFor();
  if (folder) await picture(page, folder, "moves-1-selected");

  // One that is held takes along all that is selected. One whose name is taken there gets a number.
  const from = (await row(page, "d.txt").locator("a").boundingBox())!;
  const to = (await row(page, "later").locator("a").boundingBox())!;
  await page.mouse.move(from.x + 80, from.y + 20);
  await page.mouse.down();
  await page.mouse.move(from.x + 90, from.y, { steps: 3 });
  await page.mouse.move(to.x + 100, to.y + 20, { steps: 6 });
  await page.locator('.file-row[data-name="later"][data-over]').waitFor();
  assert.equal(await page.locator(".files-hand b").textContent(), "2");
  if (folder) await picture(page, folder, "moves-2-held");
  await page.mouse.up();
  await notes(page, "Moved 2 files to “later”").waitFor();
  assert.deepEqual([inside(), inside("later")], [["a.txt", "c.txt", "e.txt", "later"], ["b 2.txt", "b.txt", "d.txt"]]);
  await page.locator(".files-hand").waitFor({ state: "detached" });
  await notes(page, "Moved 2 files").getByRole("button", { name: /Undo/ }).click();
  await row(page, "d.txt").waitFor();
  assert.deepEqual([inside(), inside("later")], [[...files, "later"], ["b.txt"]]);
  await still(page);

  // Let go of beside a folder it goes back, and Escape gives it up.
  for (const ends of [() => page.mouse.up(), () => page.keyboard.press("Escape")]) {
    await page.mouse.move(from.x + 80, from.y + 20);
    await page.mouse.down();
    await page.mouse.move(from.x + 90, from.y + 240, { steps: 4 });
    await page.locator(".files-hand").waitFor();
    await ends();
    await page.locator(".files-hand").waitFor({ state: "detached" });
    await page.mouse.up();
  }
  assert.deepEqual(inside(), [...files, "later"]);
  assert.equal(new URL(page.url()).search, "", "What was carried isn't opened.");

  // A new folder is made around a file, and taking that back leaves none.
  await row(page, "a.txt").locator("a").click({ button: "right" });
  await page.getByRole("menuitem", { name: "New folder with it" }).click();
  await page.getByRole("textbox", { name: "Name" }).fill("first");
  await page.getByRole("button", { name: "Make it" }).click();
  await notes(page, "Moved “a.txt” to “first”").waitFor();
  assert.deepEqual(inside("first"), ["a.txt"]);
  await notes(page, "Moved “a.txt”").getByRole("button", { name: /Undo/ }).click();
  await row(page, "first").waitFor({ state: "detached" });
  assert.deepEqual(inside(), [...files, "later"]);

  // A folder around this one takes them too, from the line over the list.
  await row(page, "later").locator("a").click();
  await page.getByRole("heading", { name: "later" }).waitFor();
  await row(page, "b.txt").waitFor();
  await page.waitForTimeout(700);
  await still(page);
  const [own, up] = [(await row(page, "b.txt").locator("a").boundingBox())!, (await page.locator(".crumbs a:not([data-leaves] *)", { hasText: "moves" }).boundingBox())!];
  await page.mouse.move(own.x + 80, own.y + 20);
  await page.mouse.down();
  await page.mouse.move(up.x + 6, up.y + 6, { steps: 6 });
  await page.mouse.up();
  await notes(page, "Moved “b.txt” to “moves”").waitFor();
  assert.deepEqual(inside(), ["a.txt", "b 2.txt", ...files.slice(1), "later"]);
  assert.equal(new URL(page.url()).pathname.endsWith("/moves/later"), true, "It stays in its folder.");

  // The keys: Space selects, one more key all of them, and one deletes them after a question.
  await page.goBack();
  await row(page, "b 2.txt").locator("a").focus();
  await page.keyboard.press("Space");
  await page.getByRole("heading", { name: "1 selected" }).waitFor();
  await page.keyboard.press("Escape");
  await page.getByRole("heading", { name: "moves" }).waitFor();
  await page.keyboard.press("ControlOrMeta+a");
  await page.getByRole("heading", { name: "7 selected" }).waitFor();
  await row(page, "later").locator("a").click();
  await row(page, "e.txt").locator("a").focus();
  await page.keyboard.press("Delete");
  const asks = page.getByRole("dialog", { name: "Delete" });
  await asks.getByRole("heading", { name: "Delete 6 files?" }).waitFor();
  await asks.getByRole("button", { name: "Delete" }).click();
  await notes(page, "Deleted 6 files").waitFor();
  assert.deepEqual(inside(), ["later"]);
} finally {
  await close();
}

begin();
const phone = await scene({ size: "phone" });
try {
  const { page } = phone;
  await page.goto(`${origin}/files/shared/moves`);
  // On a phone the menu of a row begins it, and a tap on more of them goes on.
  await page.getByRole("button", { name: "More about c.txt" }).tap();
  await page.getByRole("menuitem", { name: "Select" }).tap();
  await row(page, "e.txt").locator("a").tap();
  await page.getByRole("heading", { name: "2 selected" }).waitFor();
  await page.getByRole("button", { name: "Move to…" }).tap();
  const where = page.getByRole("dialog", { name: "Move to" });
  assert.ok(await where.getByRole("button", { name: "Move here" }).isDisabled(), "They are here already.");
  await where.getByRole("button", { name: "later" }).tap();
  await where.getByText("There are no folders in here.").waitFor();
  await where.getByRole("button", { name: "Move here" }).tap();
  await notes(page, "Moved 2 files to “later”").waitFor();
  assert.deepEqual([inside(), inside("later")], [["a.txt", "b.txt", "d.txt", "later"], ["b.txt", "c.txt", "e.txt"]]);
} finally {
  await phone.close();
  rmSync(place, { recursive: true, force: true });
}
assert.ok(!existsSync(place));
console.log("Files go where they are taken.");
