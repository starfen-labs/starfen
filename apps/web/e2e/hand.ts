// Work that the Personal Agent hands over, in a browser: the card that asks for it, the folder that
// the user chooses, and the line that tells how it goes: `node e2e/hand.ts [folder for pictures]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";
import type { Locator, Page } from "playwright";

import { scenario } from "../tests/scenario.ts";
import { owner, quiet } from "./owner.ts";
import { picture, scene, type Size } from "./scene.ts";

const s = scenario();
const folder = process.argv[2];
type Here = { home: string; folders: string[] };
type Talk = { id: string; metadata: Record<string, string> };

const { home, folders: before } = await owner<Here>("GET", "/v1/machine");
const [open, closed] = [`${home}/${s("folders.site")}`, `${home}/${s("folders.photos")}`];
for (const one of [open, closed]) mkdirSync(one, { recursive: true });
await owner("POST", "/v1/machine", { folders: [open] });
const level = (to: string) => owner("POST", "/v1/models/personal", { settings: { scopes: { agents: { level: to } } } });
const asks = async () => (await owner<{ scopes: { id: string; level: string }[] }>("GET", "/v1/models/personal")).scopes.find((one) => one.id === "agents")?.level;
/** The newest work that the Personal Agent gave. */
const given = async () => (await owner<{ data: Talk[] }>("GET", "/v1/conversations?limit=20")).data.find((one) => one.metadata["given_by"]);

const shot = async (page: Page, name: string) => {
  if (!folder) return;
  await page.waitForTimeout(900);
  await picture(page, folder, name);
};

async function asked(page: Page, words: string, asks = "Hand this to Claude Code?"): Promise<Locator> {
  await page.locator(".talk-foot textarea").first().fill(words);
  await page.getByRole("button", { name: "Send", exact: true }).click();
  const card = page.locator(".card.asks").last();
  await card.getByRole("heading", { name: asks }).waitFor();
  return card;
}

/** Says yes by one of the card's buttons, and gives the line of the work that comes of it. Earlier ones stay in the talk. */
async function handed(page: Page, card: Locator, yes: string): Promise<Locator> {
  const all = page.locator("a.handed");
  const before = await all.count();
  await card.getByRole("button", { name: yes, exact: true }).click();
  const row = all.nth(before);
  await row.getByText("Claude Code is done").waitFor();
  assert.equal(await page.locator(".card.asks").count(), 0);
  return row;
}

async function hands(size: Size): Promise<void> {
  await quiet();
  await level("ask");
  const { page, close } = await scene({ size });
  // A new folder is what the agent wants. The user has it work in one of theirs instead.
  let card = await asked(page, "hand");
  await card.locator("strong").first().waitFor();
  await shot(page, `${size}-1-asks`);
  await card.getByRole("button", { name: "Temporary folder" }).click();
  await page.getByRole("menuitemcheckbox", { name: open.split("/").at(-1) ?? "", exact: true }).click();
  assert.equal(await card.locator('.folds[data-open="true"]').count(), 0, "That one is open for work.");
  const row = await handed(page, card, "Hand it over");
  assert.equal((await given())?.metadata["workspace"], open);
  await shot(page, `${size}-2-done`);
  await row.click();
  await page.waitForURL(/\/work\/conv_/);
  await page.getByRole("region", { name: s("work.title") }).waitFor();
  await page.goBack();
  await page.getByRole("region", { name: s("work.title") }).waitFor({ state: "hidden" });

  // More about that work, and then that it should stop.
  const work = (await given())?.id ?? "";
  card = await asked(page, `tell ${work}: ${s("work.about")}`, "Tell Claude Code this?");
  await shot(page, `${size}-3-tells`);
  await handed(page, card, "Tell it");
  card = await asked(page, `stop ${work}`, "Have Claude Code stop?");
  await card.getByRole("button", { name: "Stop it" }).click();
  await page.getByText("wanted to stop the work").last().waitFor();
  // How it came to that isn't shown.
  assert.equal(await page.locator(".act, .turn-fold").filter({ visible: true }).count(), 0);

  // One that isn't open for such work says so, and "always" is then about that folder alone.
  card = await asked(page, `hand into ${closed}`);
  await card.getByText("You haven’t opened this folder").waitFor();
  await shot(page, `${size}-4-closed`);
  await handed(page, card, "Always here");
  assert.equal((await given())?.metadata["workspace"], closed);
  assert.deepEqual((await owner<Here>("GET", "/v1/machine")).folders, [open, closed]);
  assert.equal(await asks(), "ask");
  await owner("POST", "/v1/machine", { folders: [open] });

  // Any other folder of the computer, by the way there.
  card = await asked(page, "hand");
  await card.getByRole("button", { name: "Temporary folder" }).click();
  await page.getByText("Another folder…").click();
  const all = page.getByRole("dialog", { name: "Where it works" });
  await all.waitFor();
  await all.getByRole("button", { name: "Back" }).click();
  await all.waitFor({ state: "detached" });
  await card.getByRole("button", { name: "Not now" }).click();
  await page.getByText("Not now", { exact: true }).last().waitFor();
  await close();
}

try {
  for (const size of ["desktop", "phone"] as const) await hands(size);
} finally {
  await owner("POST", "/v1/machine", { folders: before });
  await level("ask");
}
console.log("Work is handed over where the user wants it.");
