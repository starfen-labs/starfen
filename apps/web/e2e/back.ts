// Checks the greeting for who was away for a while: what was over and what waits is told once, and a
// line leads to it. Who comes for something, or finds nothing new, isn't greeted: `node e2e/back.ts [folder] [size]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import type { Conversation } from "../src/api/wire.ts";
import { scenario } from "../tests/scenario.ts";
import { owner, quiet } from "./owner.ts";
import { base, origin, picture, scene, type Size } from "./scene.ts";

const [folder, size = "desktop"] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });
const s = scenario();
const talk = await quiet();
const { name } = await owner<{ name: string }>("GET", "/v1/models/personal");
const made: string[] = [];
// What an earlier check left would be told too.
const before = await owner<{ data: Conversation[] }>("GET", "/v1/conversations?limit=100");
for (const one of before.data) if (one.metadata["agent"] !== "personal") await owner("DELETE", `/v1/conversations/${one.id}`);

/** Asks for something, and waits until it is over or needs a yes. Gives its conversation. */
async function begin(says: string, title?: string): Promise<string> {
  const id = title === undefined ? talk : (await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title } })).id;
  if (title !== undefined) made.push(id);
  await owner("POST", "/v1/responses", { model: title === undefined ? "personal" : "claude-code", conversation: id, background: true, input: says });
  for (let tries = 0; tries < 100; tries += 1) {
    const { agent } = await owner<Conversation>("GET", `/v1/conversations/${id}`);
    if (agent?.response && agent.status !== "working") return id;
    await new Promise((done) => setTimeout(done, 100));
  }
  throw new Error("It didn't come to an end.");
}

const { page, close } = await scene({ size: size as Size });
const show = async (what: string) => void (folder && (await page.waitForTimeout(900), await picture(page, folder, `back-${size}-${what}`)));
const greeting = page.locator(".welcome:not([data-leaves] *)");
const at = () => new URL(page.url()).pathname.replace(base, "");
/** Has the page believe that it was in sight last so many minutes ago. */
const away = (minutes: number) => page.evaluate((ago) => sessionStorage.setItem("away", String(ago)), minutes);
const nobody = async (why: string) => (await page.waitForTimeout(2500), assert.equal(await greeting.count(), 0, why));

try {
  await page.addInitScript(() => {
    const ago = sessionStorage.getItem("away");
    sessionStorage.removeItem("away");
    if (ago) localStorage.setItem("starfen.left", JSON.stringify({ at: Date.now() - Number(ago) * 60_000, waited: [] }));
  });
  await page.goto(`${origin}/files`);
  await page.waitForFunction(() => localStorage.getItem("starfen.work.looked"));
  await nobody("Who was never here isn't back");

  const [over, asks] = [await begin("say hello", s("work.helper")), await begin("run ls", s("work.title"))];
  await begin(s("chat.aside"));
  await away(80);
  await page.reload();
  await greeting.getByText("You were away 1 h 20 min").waitFor();
  const kind = (says: string) => greeting.locator(".welcome-kind", { hasText: says });
  await kind("Done").locator(".welcome-line", { hasText: s("work.helper") }).getByText("hello").waitFor();
  await kind("Waits for you").locator(".welcome-line", { hasText: s("work.title") }).getByText("ls").waitFor();
  await kind(`${name} wrote`).locator(".welcome-words:not(:empty)").waitFor();
  await show("1-all");
  await page.keyboard.press("Escape");
  await greeting.waitFor({ state: "detached" });

  // A line leads to what it is about, and what was looked at is no news the next time.
  await away(80);
  await page.reload();
  await greeting.locator(".welcome-line", { hasText: s("work.helper") }).click();
  await greeting.waitFor({ state: "detached" });
  assert.equal(at(), `/work/${over}`);
  await away(80);
  await page.reload();
  await kind("Waits for you").waitFor();
  assert.equal(await kind("Done").count(), 0);
  // A press beside it folds it away.
  await page.mouse.click(8, 400);
  await greeting.waitFor({ state: "detached" });

  // Who comes for something gets that.
  await away(80);
  await page.goto(`${origin}/work/${asks}`);
  await nobody("Who follows a link isn't greeted");
  await owner("DELETE", `/v1/conversations/${asks}`);
  await away(80);
  await page.goto(`${origin}/`);
  await nobody("Nothing is new");

  // The same page in sight again, after others were before it.
  await begin("say hello", s("work.subtask"));
  await page.evaluate(() => {
    localStorage.setItem("starfen.left", JSON.stringify({ at: Date.now() - 25 * 60_000, waited: [] }));
    dispatchEvent(new StorageEvent("storage", { key: "starfen.left" }));
    document.dispatchEvent(new Event("visibilitychange"));
  });
  await greeting.getByText("You were away 25 min").waitFor();
  assert.deepEqual(await greeting.locator(".welcome-kind h3").allTextContents(), ["Done"], "The talk is in sight, and what it says isn't told twice");
  await show("2-one");
  console.log("Who comes back is told what is new.");
} finally {
  await close();
  for (const id of made) await owner("DELETE", `/v1/conversations/${id}`).catch(() => undefined);
}
