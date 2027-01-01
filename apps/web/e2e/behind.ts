// Checks what runs behind a piece of work: a sub-agent that goes on and then is done, and a command
// that stopped with an error. Both are made up here, since no stand-in has any: `node e2e/behind.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import type { Conversation, Listed, Task } from "../src/api/wire.ts";
import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene, type Size } from "./scene.ts";

const [folder, size = "desktop"] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });
const s = scenario();
const { shared } = await owner<{ shared: string }>("GET", "/v1/machine");
const { id } = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title: s("work.title") } });

const since = Math.trunc(Date.now() / 1000) - 75;
const helper: Task = { id: "task_1", description: s("work.helper"), kind: "agent", status: "in_progress", started_at: since };
const serving: Task = { id: "task_3", description: "npm run watch", command: "npm run watch", kind: "command", status: "in_progress", started_at: since };
const broken: Task = { id: "task_2", description: "npm run dev", command: "cd site && npm run dev", kind: "command", status: "failed", started_at: since };
const step = (type: string, about: string, status = "completed") => ({ type, about, paths: [`${shared}/trip/${about}`], status });
const told: Record<string, object> = {
  task_1: { ...helper, asked: "Find all the hotels by the sea in the sheet.\nSay how many there are, and what each of them costs.\nLeave out those that are closed in winter.", steps: [step("read", "plan.txt"), step("read", "rooms.csv", "in_progress")], output: s("work.helper_says") },
  task_3: { ...serving, output: "> watch\n\nWaits for changes.\n" },
  task_2: { ...broken, output: `> dev\n> vite\n\nError: port 5173 is in use at /srv/site/server.js:12\n    at listen\n` },
};
let tasks = [helper, broken, serving];

const { page, close } = await scene({ size: size as Size });
const show = async (name: string) => void (folder && (await picture(page, folder, `behind-${size}-${name}`)));
const behind = page.getByRole("dialog", { name: "Background" });
const withTasks = (one: Conversation): Conversation =>
  one.id === id ? { ...one, metadata: { ...one.metadata, session: "8f3k2m" }, agent: { ...one.agent!, workspace: `${shared}/trip`, background: tasks } } : one;

try {
  await page.route(/\/v1\/conversations(\?|$)/, async (route) => {
    if (route.request().method() !== "GET") return route.continue();
    const answered = await route.fetch({ headers: { ...route.request().headers(), "if-none-match": "" } }).catch(() => undefined);
    if (!answered) return route.abort();
    if (answered.status() !== 200) return route.fulfill({ response: answered });
    const all = (await answered.json()) as Listed<Conversation>;
    await route.fulfill({ json: { ...all, data: all.data.map(withTasks) } });
  });
  await page.route(`**/v1/conversations/${id}`, async (route) => {
    const answered = await route.fetch();
    await route.fulfill({ json: withTasks((await answered.json()) as Conversation) });
  });
  await page.route(`**/v1/conversations/${id}/background/*`, (route) => {
    const task = route.request().url().split("/").at(-1)!;
    if (route.request().method() === "DELETE") {
      tasks = tasks.filter((one) => one.id !== task);
      return route.fulfill({ json: { id: task, object: "background_task.deleted", deleted: true } });
    }
    return told[task] ? route.fulfill({ json: told[task] }) : route.fulfill({ status: 404, json: { error: { message: "Gone." } } });
  });
  await page.goto(`${origin}/work/${id}`);
  await page.locator(".behind-sign").click();

  // Each says what it is at, or why it stopped, before it is opened.
  await behind.locator(".behind-doing", { hasText: "Reading rooms.csv" }).waitFor();
  await behind.locator(".behind-doing", { hasText: "Error: port 5173 is in use" }).waitFor();
  await page.waitForTimeout(700);
  await show("1-both");
  const card = (await behind.locator(".panel-card").boundingBox())!;
  assert.ok(Math.abs(card.x + card.width / 2 - page.viewportSize()!.width / 2) < 2, "A panel stands in the middle of the window.");

  // A sub-agent tells what it was asked, and what it does.
  await behind.getByRole("button", { name: s("work.helper") }).click();
  await behind.locator(".behind-asked", { hasText: "Find all the hotels" }).waitFor();
  assert.equal(await behind.locator(".act").count(), 2);
  await page.waitForTimeout(700);
  await show("2-goes-on");

  // It is done while somebody looks: it leaves the server's list, and its report stays to be read.
  told["task_1"] = { ...told["task_1"], steps: [step("read", "plan.txt"), step("read", "rooms.csv")], status: "completed", output: `**${s("work.helper_found")}**` };
  tasks = [broken, serving];
  await behind.locator(".behind-words strong", { hasText: s("work.helper_found") }).waitFor();
  await behind.getByRole("button", { name: "Worked in 2 steps" }).click();
  await behind.locator(".value", { hasText: "Done" }).waitFor();
  await page.waitForTimeout(700);
  await show("3-done");

  // What goes on is stopped by a press, and then it's gone.
  await behind.getByRole("button", { name: /^npm run watch/ }).click();
  await behind.getByRole("button", { name: "Stop it" }).click();
  await behind.getByRole("button", { name: "One moment…" }).waitFor();
  await behind.locator(".behind-name", { hasText: "npm run watch" }).and(behind.locator(":not([data-leaves] *)")).waitFor({ state: "detached" });

  // Its agent can be asked to mend what stopped. That waits in the box, and isn't sent by itself.
  await behind.getByRole("button", { name: /npm run dev/ }).click();
  await behind.locator(".behind-output .log-bad").first().waitFor();
  await page.waitForTimeout(700);
  await show("4-stopped");

  // It goes on in a terminal too. What is copied stays in this page: the clipboard is the user's.
  await page.evaluate(() => Object.defineProperty(navigator.clipboard, "writeText", { value: async (text: string) => void (document.body.dataset["copied"] = text) }));
  await behind.getByRole("button", { name: "Continue in a terminal" }).click();
  await page.waitForFunction(() => document.body.dataset["copied"]);
  assert.match((await page.evaluate(() => document.body.dataset["copied"])) ?? "", /^cd \S+\/trip && claude --resume 8f3k2m$/);
  await behind.getByRole("button", { name: "Ask Claude Code to fix it" }).click();
  await behind.waitFor({ state: "detached" });
  const box = page.locator(".seat:not([inert]) textarea");
  assert.match(await box.inputValue(), /^“cd site && npm run dev” stopped in the background with an error\. It said: Error: port 5173 .* Please find out why, and fix it\.$/);
  if (size === "desktop") assert.equal(await page.evaluate(() => document.activeElement?.tagName), "TEXTAREA");
  assert.equal(await page.locator(".line.mine").count(), 0, "Nothing is sent by itself.");
  await box.fill("");

  // Once the user knows of it, it needn't stand there any longer.
  await page.locator(".behind-sign").click();
  const stopped = behind.getByRole("button", { name: /npm run dev/ });
  if ((await stopped.getAttribute("aria-expanded")) !== "true") await stopped.click();
  await behind.getByRole("button", { name: "Dismiss" }).click();
  await behind.getByText("Nothing runs in the background.").waitFor();
  await page.locator(".behind-sign").waitFor({ state: "detached" });
  console.log("What runs behind is told.");
} finally {
  await close();
  await owner("DELETE", `/v1/conversations/${id}`).catch(() => undefined);
}
