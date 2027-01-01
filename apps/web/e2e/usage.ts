// Checks what is told of the user's plans: under the list, in the panel, and over the box of a piece
// of work that can't go on. `node e2e/usage.ts [folder]`. The stand-ins have no plan, so it is made up here.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const [folder] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });
const s = scenario();
const soon = (hours: number) => Math.trunc(Date.now() / 1000) + hours * 3600;
const habit = { share: 64, advice: s("usage.habit"), detail: s("usage.habit_detail") };
const other = { share: 31, advice: s("usage.other_habit"), detail: s("usage.other_habit_detail") };
const quota = (session: number, week: number) => ({
  plan: "max", cost: 0, day: [habit], week: [habit, other],
  limits: [{ window: "session", model: null, used: session, resets_at: soon(2) }, { window: "week", model: null, used: week, resets_at: soon(70) }, { window: "week", model: "Opus", used: 71, resets_at: soon(70) }],
});
const quotas: Record<string, object> = { "claude-code": quota(38, 62), codex: quota(88, 41) };
const asked: string[] = [];

const { id } = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title: s("work.title") } });
const { page, close } = await scene({ size: "desktop" });
const show = async (name: string) => void (folder && (await page.waitForTimeout(700), await picture(page, folder, `usage-${name}`)));
const nothing = { plan: "", cost: 0, day: [], week: [], limits: [] };
await page.route(/\/v1\/models\/[a-z0-9-]+\?include=quota$/, async (route) => {
  const agent = new URL(route.request().url()).pathname.split("/").at(-1) ?? "";
  asked.push(agent);
  await route.fulfill({ json: { id: agent, object: "model", quota: quotas[agent] ?? nothing } });
});
// One that is awake is asked where it runs.
await page.route(/\/v1\/conversations\/[^/]+\?include=agent\.quota$/, async (route) => {
  const told = (await (await route.fetch()).json()) as { metadata: Record<string, string>; agent: object };
  const agent = told.metadata["agent"] ?? "";
  asked.push(agent);
  await route.fulfill({ json: { ...told, agent: { ...told.agent, quota: quotas[agent] ?? nothing } } });
});

try {
  await page.goto(`${origin}/work/${id}`);
  const glance = (name: RegExp) => page.locator(".glances").getByRole("button", { name });
  await glance(/Claude Code, Max plan Current session: 62% left/).waitFor();
  assert.equal(await glance(/Codex/).innerText(), "12%", "The limit with the least left counts.");
  assert.equal(await glance(/Codex/).getAttribute("data-level"), "high");
  await show("1-glance");

  // The whole of it, and on to the next agent: it is asked too, and the panel stays as large.
  await glance(/Claude Code/).click();
  const panel = page.getByRole("dialog", { name: "Usage" });
  await panel.getByText("Current week, Opus").waitFor();
  const size = () => panel.locator(".panel-card").evaluate((one: HTMLElement) => [one.offsetWidth, one.offsetHeight]);
  const large = await size();
  await panel.getByText(s("usage.habit"), { exact: false }).first().waitFor();
  assert.equal(await panel.getByText(s("usage.other_habit")).count(), 0);
  await panel.getByRole("button", { name: "7 days" }).click();
  await panel.getByText(s("usage.other_habit"), { exact: false }).first().waitFor();
  await show("2-panel");
  const before = asked.filter((one) => one === "codex").length;
  await panel.getByRole("button", { name: "Codex" }).click();
  await panel.getByText("12% left").waitFor();
  assert.equal(asked.filter((one) => one === "codex").length, before + 1);
  assert.deepEqual(await size(), large);
  await page.keyboard.press("Escape");
  await panel.waitFor({ state: "detached" });

  // `/usage` tells only of this work's agent. With nothing left, that stands over the box.
  quotas["claude-code"] = quota(100, 62);
  const field = page.locator(".seat:not([inert]) textarea");
  await field.fill("/usage");
  await field.press("Enter");
  await panel.getByText("This conversation").waitFor();
  assert.equal(await panel.getByRole("button", { name: "Codex" }).count(), 0);
  await panel.getByText("0% left").waitFor();
  await show("3-work");
  await page.keyboard.press("Escape");
  const spent = page.getByRole("button", { name: /This session’s limit is used up/ });
  await spent.getByText(/Claude Code is back in (2 h 0|1 h 59) min/).waitFor();
  await show("4-spent");

  await page.setViewportSize({ width: 390, height: 844 });
  await spent.click();
  await panel.getByText("0% left").waitFor();
  await show("5-phone");
} finally {
  await owner("DELETE", `/v1/conversations/${id}`);
  await close();
}
console.log("Every plan tells what is left of it.");
