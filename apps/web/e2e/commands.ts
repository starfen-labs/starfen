// Checks what the page does itself after a slash, against a scratch server whose agents and model
// are stand-ins: `node e2e/commands.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { scenario } from "../tests/scenario.ts";
import { owner, quiet } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const [folder] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });
const s = scenario();
const talk = await quiet();
const { home } = await owner<{ home: string }>("GET", "/v1/machine");
const photos = `${home}/photos`;
mkdirSync(photos, { recursive: true });
const { page, close } = await scene({ size: "desktop" });
const show = async (name: string) => void (folder && (await page.waitForTimeout(700), await picture(page, folder, `commands-${name}`)));
const count = async () => (await owner<{ data: object[] }>("GET", `/v1/conversations/${talk}/items?limit=100`)).data.length;
const metadata = async (id: string) => (await owner<{ metadata: Record<string, string> }>("GET", `/v1/conversations/${id}`)).metadata;
let work = "";

try {
  // On the side: the words after the command go into a bubble of their own, which takes the keys.
  const box = page.locator(".composer textarea").first();
  await box.waitFor();
  const before = await count();
  await box.pressSequentially("/btw say ");
  const bubble = page.getByRole("region", { name: "On the side" });
  await bubble.waitFor();
  assert.equal(await box.inputValue(), "");
  const field = bubble.getByRole("textbox");
  await page.keyboard.type("sea days");
  assert.equal(await field.inputValue(), "say sea days");
  await show("1-bubble");
  await field.press("Enter");
  await bubble.locator(".md").waitFor();
  await field.fill("say and more");
  await field.press("Enter");
  await bubble.locator(".md").nth(1).waitFor();
  await show("2-answers");
  await field.press("Escape");
  await page.waitForTimeout(150);
  await show("3-bursts");
  await bubble.waitFor({ state: "detached" });
  assert.ok(await box.evaluate((one) => one === document.activeElement), "The box has the keys again.");
  assert.equal(await count(), before, "The talk remembers none of it.");

  // Chosen from the list, it opens as well. `/help` is that list.
  await box.fill("/help");
  await box.press("Enter");
  await page.getByRole("option", { name: /\/btw/ }).click();
  await bubble.waitFor();
  await bubble.getByRole("button", { name: "Close" }).click();
  await bubble.waitFor({ state: "detached" });

  // A piece of work: one more folder, a plan first, its files, and a fresh start.
  const made = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title: s("work.title"), workspace: home } });
  work = made.id;
  await page.goto(`${origin}/work/${work}`);
  const here = page.locator(".work-part .composer textarea");
  const run = async (words: string) => (await here.fill(words), await here.press("Enter"));
  await here.waitFor();
  await run("say hello");
  await page.locator(".line.theirs .bubble", { hasText: "hello" }).waitFor();
  await page.locator(".working").waitFor({ state: "detached" });
  await run(`/add-dir ${photos}`);
  await page.waitForTimeout(400);
  assert.equal((await metadata(work))["folders"], `${photos}`);
  await run("/status");
  const sheet = page.getByRole("dialog", { name: "How this one goes on" });
  await sheet.getByText("~/photos").waitFor();
  await show("4-goes-on");
  await sheet.getByRole("button", { name: "Take ~/photos out" }).click();
  await sheet.getByText("~/photos").waitFor({ state: "detached" });
  assert.equal((await metadata(work))["folders"], undefined);
  await page.keyboard.press("Escape");

  await run("/plan say the plan");
  await page.locator(".line.theirs .bubble", { hasText: "the plan" }).waitFor();
  await page.locator(".working").waitFor({ state: "detached" });
  assert.equal((await metadata(work))["permissions"], "plan");
  await run("/files");
  await page.waitForURL(`**/files/host/**`);
  await page.goBack();

  await run("/clear");
  await page.getByText("Started afresh").waitFor();
  assert.equal(await page.locator(".line.theirs .bubble", { hasText: "hello" }).count(), 0);
  await page.waitForTimeout(2500);
  assert.equal(await page.locator(".work-part .line").count(), 0, "Nothing of the old talk comes back.");
  await show("5-afresh");
  await run("say good morning");
  await page.locator(".line.theirs .bubble", { hasText: "good morning" }).waitFor();
  await page.getByText("Started afresh").waitFor();
} finally {
  if (work !== "") await owner("DELETE", `/v1/conversations/${work}`);
  await close();
}
console.log("What the page does after a slash works.");
