// Checks the Personal Agent's mind against a scratch server: who answers, how much it thinks, where
// its models come from, and how far it may go. `node e2e/mind.ts <its provider> <another one> [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import type { Provider } from "../src/api/wire.ts";
import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const [known = "", address = "", folder] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });

const s = scenario();
type Mind = { models: { id: string }[]; settings: { strong: string[]; fast: string[]; effort: string; patience: number }; scopes: { id: string; on: boolean; level: string }[] };
const mind = () => owner<Mind>("GET", "/v1/models/personal");
async function until(what: string, holds: (now: Mind) => boolean): Promise<void> {
  for (let turn = 0; turn < 60; turn++) {
    if (holds(await mind())) return;
    await new Promise((done) => setTimeout(done, 100));
  }
  assert.fail(`The server never had it: ${what}`);
}

const { page, context, close } = await scene({ size: "desktop" });
try {
  await page.goto(`${origin}/mind/models`);
  await page.locator(".chain-row").first().waitFor();
  const before = await mind();

  await page.locator(".foot-words .as-link").first().click();
  await page.getByRole("menuitemcheckbox", { name: "5 minutes", exact: true }).click();
  await until("how long a model may be silent", (now) => now.settings.patience === 5);

  // The light is carried from level to level, and what it is let go at counts.
  const effort = page.getByRole("slider", { name: "How much it thinks" });
  await page.locator(".effort-window > canvas[data-painted]").waitFor();
  await effort.press("End");
  await until("how much it thinks", (now) => now.settings.effort === "high");
  assert.match((await effort.getAttribute("aria-valuetext")) ?? "", /^High\. /);
  const window = (await effort.boundingBox())!;
  await page.mouse.move(window.x + window.width - 66, window.y + 50);
  await page.mouse.down();
  await page.mouse.move(window.x + 40, window.y + 60, { steps: 12 });
  assert.match((await effort.getAttribute("aria-valuetext")) ?? "", /^Low\. /);
  assert.equal((await mind()).settings.effort, "high");
  await page.mouse.up();
  await until("the least it can think", (now) => now.settings.effort === "low");
  const name = (await page.locator(".effort-names > button", { hasText: "Medium" }).boundingBox())!;
  await page.mouse.click(name.x + name.width / 2, name.y + name.height / 2);
  await until("something in between", (now) => now.settings.effort === "medium");

  // In Safari it is an unseen switch under the hand that knocks. Turned four times, on the way to the next level and back, it is as it
  // was, and says nothing once it is let go. One that wasn't turned at all takes that for a press.
  const unseen = page.locator(".effort-ticks input");
  if ((await unseen.count()) > 0) {
    const turned = async (...way: number[]) => {
      const says = unseen.evaluate((input) => new Promise<boolean>((done) => (input.addEventListener("change", () => done(true), { once: true }), setTimeout(done, 900, false))));
      const [middle, y] = [window.x + (window.width - 42) / 2, window.y + 50];
      await page.mouse.move(middle, y);
      await page.mouse.down();
      for (const by of way) await page.mouse.move(middle + by, y, { steps: 12 });
      await page.mouse.up();
      return says;
    };
    assert.equal(await turned(40, 0), true, "Nothing is felt within a level.");
    assert.equal(await turned(-(window.width - 90) / 2, 0), false, "The next level is felt, and so is this one again.");
    assert.equal(await effort.evaluate((one) => one === document.activeElement), true, "The keys stay with the slider.");
  }

  // Another provider brings models, and one of them takes a place behind the first.
  await page.getByRole("button", { name: "Add a provider" }).click();
  await page.getByRole("radio", { name: "OpenAI-compatible API" }).click();
  // The one it has already is refused, and the page says so where it was typed.
  await page.getByLabel("Address").fill(known);
  await page.getByRole("button", { name: "Add", exact: true }).click();
  await page.locator(".add-provider .wrong-words").waitFor();
  await page.getByLabel("Address").fill(address);
  if (folder) await picture(page, folder, "mind-1-add");
  await page.getByRole("button", { name: "Add", exact: true }).click();
  await page.locator(".add-provider").waitFor({ state: "detached", timeout: 30_000 });
  await page.getByRole("button", { name: "Pick a model for when you ask" }).click();
  await page.locator(".picker .pick").first().waitFor();
  if (folder) await picture(page, folder, "mind-2-pick");
  await page.locator(".picker .pick").first().click();
  await until("a second one who answers", (now) => now.settings.strong.length === before.settings.strong.length + 1);
  if (folder) await picture(page, folder, "mind-3-models");
  await page.locator(".chain-row").first().locator(".chip-model").nth(1).click();
  await page.getByRole("menuitem", { name: "Take it out" }).click();
  await until("only the first again", (now) => now.settings.strong.length === before.settings.strong.length);

  // Where there is only one, a press on it leads to the list, and who is picked there takes its place.
  await page.locator(".chain-row").nth(1).locator(".chip-model").first().click();
  await page.locator('.picker .pick[aria-checked="true"]').waitFor();
  await page.locator('.picker .pick[aria-checked="false"]').last().click();
  await until("another one on its own", (now) => now.settings.fast.length === 1 && now.settings.fast[0] !== before.settings.fast[0]);

  // Of a provider the agent may use several models. The list stays for that, and each can be taken out again.
  const added = page.locator(".fold-row").last();
  await added.getByRole("button").first().click();
  await added.getByRole("button", { name: /^Pick models of/ }).click();
  const offered = page.locator(".picker").getByRole("checkbox");
  await offered.first().waitFor();
  const count = await offered.count();
  for (let at = 0; at < count; at++) if ((await offered.nth(at).getAttribute("aria-checked")) === "false") await offered.nth(at).click();
  await until("all of its models", (now) => now.models.length === before.models.length + count);
  if (folder) await picture(page, folder, "mind-4-provider");
  await page.keyboard.press("Escape");
  await added.getByRole("button", { name: /^Take .* out$/ }).last().click();
  await until("one of them less", (now) => now.models.length === before.models.length + count - 1);
  // It goes by any name.
  await added.getByRole("button", { name: "Rename" }).click();
  await added.getByRole("textbox", { name: "Its name" }).fill(s("service.name"));
  await page.keyboard.press("Enter");
  await added.getByText(s("service.name"), { exact: true }).waitFor();
  await added.getByRole("button", { name: "Remove…" }).click();
  await added.getByRole("button", { name: "Remove", exact: true }).click();
  await until("only what it began with", (now) => now.models.length === before.models.length && now.settings.fast[0] === before.settings.fast[0]);

  // An OpenAI subscription is signed in to on a page of theirs, in another tab. How it went the server knows.
  type Told = { data: Provider[]; problem: string | null };
  let told = (all: Told): Told => all;
  const theirs = "https://chatgpt.example/";
  await context.route(`${theirs}**`, (route) => route.fulfill({ contentType: "text/html", body: "<title>Sign in</title>" }));
  await page.route("**/v1/providers/chatgpt/sign-in", (route) => route.fulfill({ json: { object: "provider.sign_in", url: theirs } }));
  await page.route("**/v1/providers", async (route) => {
    const { "if-none-match": _, ...headers } = route.request().headers();
    const answer = await route.fetch({ headers });
    await route.fulfill(answer.status() === 200 ? { json: told((await answer.json()) as Told) } : { response: answer });
  });
  await page.getByRole("button", { name: "Add a provider" }).click();
  await page.getByRole("radio", { name: "OpenAI subscription" }).click();
  const begins = async () => {
    const [tab] = await Promise.all([
      context.waitForEvent("page"),
      page.waitForResponse((answer) => answer.url().endsWith("/v1/providers")),
      page.getByRole("button", { name: "Continue with ChatGPT" }).click(),
    ]);
    await tab.waitForURL(theirs);
    await page.getByText("Go on in the other tab.").waitFor();
    return tab;
  };
  const first = await begins();
  told = (all) => ({ ...all, problem: "That sign-in is too old. Try again." });
  await page.getByText("That sign-in is too old. Try again.").waitFor();
  if (folder) await picture(page, folder, "mind-5-sign-in");
  await first.close();
  told = (all) => all;
  const second = await begins();
  const plan: Provider = { id: "chatgpt", name: "ChatGPT", kind: "chatgpt", status: "ready", problem: null, account: s("owner.email"), models: [] };
  told = (all) => ({ ...all, data: [...all.data, plan] });
  await page.locator(".add-provider").waitFor({ state: "detached" });
  await second.close();
  await added.getByText(s("owner.email")).waitFor();
  await added.getByRole("button").first().click();
  assert.match((await added.getByRole("link", { name: "Manage usage" }).getAttribute("href")) ?? "", /^https:\/\/chatgpt\.com\//);
  await page.unrouteAll({ behavior: "ignoreErrors" });

  await page.getByRole("button", { name: "Limits" }).click();
  await page.locator(".fold-row").getByRole("button", { name: /^Memory/ }).click();
  const far = page.getByRole("group", { name: "How far it may go: Memory" });
  await far.getByRole("button", { name: "Ask first" }).click();
  await until("how far it may go", (now) => now.scopes.find((one) => one.id === "memory")?.level === "ask");
  if (folder) await picture(page, folder, "mind-6-limits");
  await far.getByRole("button", { name: "Decide" }).click();
  await until("how far it may go, back again", (now) => now.scopes.find((one) => one.id === "memory")?.level === "free");
} finally {
  await close();
}

const phone = await scene({ size: "phone" });
try {
  await phone.page.goto(`${origin}/mind/models`);
  await phone.page.locator(".chain-row").first().waitFor();
  await phone.page.waitForTimeout(600);
  // Only light goes on beyond the edge.
  const wide = await phone.page.evaluate(() => Math.max(...[...document.querySelectorAll(".kept:not([inert]) *:not(canvas)")].map((one) => one.getBoundingClientRect().right)));
  assert.ok(wide <= 391, `Nothing stands out at the side of a phone: ${wide}`);
  if (folder) await picture(phone.page, folder, "mind-7-phone");
} finally {
  await phone.close();
}
console.log("The mind works.");
