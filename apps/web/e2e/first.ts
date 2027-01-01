// The first pages in a browser, against a server that nobody has met yet:
//   node e2e/first.ts [folder for pictures] [address of a provider with models]
import assert from "node:assert/strict";
import type { Page } from "playwright";

import { owner } from "./owner.ts";
import { comesOnce, picture, scene, type Size } from "./scene.ts";

const [folder, model = "http://127.0.0.1:7962/v1"] = process.argv.slice(2);
type Met = { met: boolean };
type Agents = { agents: Record<string, { led: boolean }> };

const shot = async (page: Page, name: string) => {
  if (!folder) return;
  await page.waitForTimeout(1500);
  await picture(page, folder, name);
};
const title = (page: Page, words: string | RegExp) => page.getByRole("heading", { level: 1, name: words }).waitFor();
/** Nothing of a page is out of the window, and no name is out of its tile. */
const fits = async (page: Page, what: string) => {
  const over = await page.evaluate(() => {
    const all = [...document.querySelectorAll(".arrival h1, .arrival p, .arrival button, .arrival a, .arrival .mark-column")];
    return all.filter((one) => {
      const { left, right, width } = one.getBoundingClientRect();
      return width > 0 && (left < 0 || right > innerWidth + 0.5 || (one.matches(".provider-tile") && one.scrollWidth > one.clientWidth));
    }).map((one) => one.textContent);
  });
  assert.deepEqual(over, [], what);
};

assert.equal((await owner<Met>("GET", "/v1/introduction")).met, false, "This needs a server that nobody has met.");

/** Goes through the pages up to the one that says what it found out. */
async function walk(size: Size): Promise<{ page: Page; close(): Promise<void> }> {
  const { page, close } = await scene({ size });
  await title(page, "Your agents are here already");
  await page.locator(".mark-column .came").first().waitFor();
  assert.equal(await page.getByRole("switch").count(), 3);
  await fits(page, `${size}: who is here`);
  await shot(page, `${size}-1-agents`);

  await page.getByRole("button", { name: "Continue" }).click();
  await title(page, "Meet your Personal Agent");
  if ((await owner<{ data: unknown[] }>("GET", "/v1/providers")).data.length === 0) {
    assert.equal(await page.locator(".arrival-main button").count(), 0, "Without a model nothing leads on but to put it off.");
    await page.getByRole("button", { name: "Later" }).waitFor();
    await fits(page, `${size}: no model`);
    await shot(page, `${size}-2-no-model`);
    await page.getByRole("radio", { name: "OpenAI-compatible API" }).click();
    await page.getByLabel("Address").fill(model);
    await page.getByRole("button", { name: "Add", exact: true }).click();
    // Nobody said which one comes first, so the list is open.
    const list = page.getByRole("dialog", { name: "Pick a model" });
    await list.waitFor();
    await shot(page, `${size}-3-pick`);
    await list.locator(".pick").first().click();
  }
  await page.getByText("It’s awake.").waitFor();
  await fits(page, `${size}: its mind`);
  await shot(page, `${size}-4-awake`);
  if (size === "phone") {
    // What opens at the lower edge of the sheet comes into sight by itself.
    const more = page.getByRole("button", { name: /^Add another provider/ });
    await more.click();
    await page.waitForFunction(() => {
      const [sheet, last] = [document.querySelector(".arrival-sheet > .sheet"), [...document.querySelectorAll(".arrival-sheet .provider-tile")].at(-1)].map((one) => one?.getBoundingClientRect());
      return sheet && last && last.height > 0 && last.bottom <= sheet.bottom;
    });
    await more.click();
  }

  await page.getByRole("button", { name: "Continue" }).click();
  await title(page, "Let it get to know you");
  assert.match(page.url(), /\/welcome\/sources$/);
  await page.getByRole("switch", { name: "Read what Codex knows" }).waitFor();
  await fits(page, `${size}: what it may read`);
  await shot(page, `${size}-5-sources`);
  return { page, close };
}

// Whoever puts it off sees in the talk what is missing. What was written stays, and once there is a model
// the pages come back.
{
  const { page, close } = await scene({ size: "phone" });
  await title(page, "Your agents are here already");
  await page.getByRole("button", { name: "Continue" }).click();
  await page.getByRole("button", { name: "Later" }).click();
  await page.getByRole("heading", { name: /needs a model to think with$/ }).waitFor();
  await shot(page, "phone-0-later");
  const box = page.locator(".composer textarea").first();
  await box.fill("What should I pack?");
  await page.getByRole("button", { name: "Send", exact: true }).click();
  await page.locator(".needs-model[role=alert] .was-asked").waitFor({ state: "attached" });
  if (folder) await picture(page, folder, "phone-0-asked");
  assert.equal(await box.inputValue(), "What should I pack?");
  // In a browser of the computer itself the user can sign in right there.
  await page.getByRole("button", { name: "Continue with ChatGPT" }).waitFor();
  await page.getByRole("link", { name: "Another way" }).click();
  await page.getByRole("radio", { name: "OpenAI-compatible API" }).click();
  await shot(page, "phone-0-models");
  await page.getByLabel("Address").fill(model);
  await page.getByRole("button", { name: "Add", exact: true }).click();
  await page.getByRole("dialog", { name: "Pick a model" }).locator(".pick").first().click();
  await title(page, "Let it get to know you");
  await close();
  const { data } = await owner<{ data: { id: string }[] }>("GET", "/v1/providers");
  for (const one of data) await owner("DELETE", `/v1/providers/${one.id}`);
}

for (const size of ["phone", "tablet"] as const) {
  const { page, close } = await walk(size);
  await page.getByRole("button", { name: "Get to know me" }).click();
  await title(page, /^Nice to meet you/);
  await page.getByRole("button", { name: "Add something" }).waitFor();
  await fits(page, `${size}: what it found out`);
  await shot(page, `${size}-7-you`);
  await close();
}

const { page, close } = await walk("desktop");

// The browser's own way back leads to the question before, and what was decided there counts.
await page.goBack();
await title(page, "Meet your Personal Agent");
await page.getByRole("button", { name: "Back" }).click();
await title(page, "Your agents are here already");
const codex = page.getByRole("switch", { name: /may give Codex work/ });
await codex.click();
await page.getByText("Only you give it work").waitFor();
assert.equal(await codex.getAttribute("aria-checked"), "false");
await page.waitForTimeout(300);
assert.equal((await owner<Agents>("GET", "/v1/machine")).agents["codex"]?.led, false);
await codex.click();
await page.getByText("Only you give it work").waitFor({ state: "detached" });
// Return leads on, unless a button has the keys.
await page.getByRole("heading", { level: 1 }).focus();
await page.keyboard.press("Enter");
await title(page, "Meet your Personal Agent");
await page.getByRole("button", { name: "Continue" }).click();
await title(page, "Let it get to know you");

// What it may read is told by name, and one that is left out isn't read.
await page.getByRole("button", { name: /What is read of Codex/ }).click();
await page.locator(".know-kind").first().waitFor();
await shot(page, "desktop-6-kinds");
await page.getByRole("switch", { name: "Read what Claude Code knows" }).click();
await page.getByRole("button", { name: "Get to know me" }).click();
await title(page, "Getting to know you");
assert.equal(await page.locator(".know-spot .mark-tile").count(), 1, "Only the one that is read is there.");
await page.goBack();
await title(page, "Let it get to know you");
await page.getByRole("switch", { name: "Read what Claude Code knows" }).click();
await page.getByRole("button", { name: "Get to know me" }).click();
await page.locator('.know-stream[data-on="true"]').first().waitFor({ timeout: 5000 });
if (folder) await picture(page, folder, "desktop-6-reading");
await title(page, /^Nice to meet you/);
await page.getByRole("button", { name: "Add something" }).waitFor();
await shot(page, "desktop-7-you");
const name = page.getByRole("textbox", { name: "Your name" });
await name.fill("Leo");
await title(page, "Nice to meet you, Leo");
await page.getByRole("button", { name: "That’s me" }).click();

// Its computer is the last question. Whoever says later is with the Personal Agent at once.
await title(page, "A computer of its own");
assert.equal(await page.getByRole("button", { name: "Back" }).count(), 0, "The two have met: that isn't taken back.");
await fits(page, "its computer");
await shot(page, "desktop-8-computer");
await comesOnce(page, ".kept:not([inert])", () => page.getByRole("button", { name: "Later" }).click());
await page.locator(".bar").waitFor();
await page.getByText("Leo", { exact: false }).first().waitFor();
assert.ok(!page.url().includes("welcome"));
await shot(page, "desktop-9-talk");
assert.equal((await owner<Met>("GET", "/v1/introduction")).met, true);

// From then on nobody is asked again.
await page.reload();
await page.locator(".bar").waitFor();
assert.equal(await page.locator(".arrival").count(), 0);
await close();
console.log("first: all of it works");
