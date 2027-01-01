// Checks work that is open in another app: `node e2e/elsewhere.ts [folder]`. The scratch server has
// none, so what it would tell of it is made up here. What goes on from there is the server's own.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import type { Item, Session } from "../src/api/wire.ts";
import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const [folder] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });
const show = async (from: typeof page, name: string) => void (folder && (await picture(from, folder, `elsewhere-${name}`)));

const s = scenario();
const { home } = await owner<{ home: string }>("GET", "/v1/machine");
const title = s("work.title");
const at = Math.trunc(Date.now() / 1000);

let version = 1;
let sessions: Session[] = [];
const session = (status: Session["agent"]["status"]): Session => ({
  id: "sess_s1", object: "session", created_at: at - 600, updated_at: at, version: version++,
  metadata: { agent: "claude-code", session: "s1", title, workspace: `${home}/trip` },
  agent: { name: "claude-code", status, background: [], workspace: `${home}/trip`, app: "Terminal", process: 4242 },
});
const said = (id: string, role: "user" | "assistant", text: string): Item => ({ id, type: "message", role, status: "completed", content: [{ type: role === "user" ? "input_text" : "output_text", text }] });
const step = (id: string, about: string, status = "completed"): Item => ({ id, type: "mcp_call", status, action: { type: "execute", about } });
const plan: Item = { id: "c0", type: "mcp_call", status: "completed", action: { type: "todo", about: "- [x] The map\n- [ ] The hotels\n- [ ] The pier" } };
let items: Item[] = [said("m1", "user", s("chat.question")), plan, step("c1", "ls"), said("m2", "assistant", "The page has **three hotels** now.")];

const { page, close } = await scene({ size: "desktop" });
const list = (data: readonly unknown[]) => ({ json: { object: "list", data, has_more: false } });
/** What new conversations were asked for with. */
const begun: Record<string, string>[] = [];
await page.route("**/v1/sessions", (route) => route.fulfill(list(sessions)));
await page.route("**/v1/sessions/sess_s1/items*", (route) => route.fulfill(list([...items].reverse())));
await page.route("**/v1/models/claude-code?workspace=*trip", (route) => route.fulfill({ json: { id: "claude-code", object: "model", sessions: [{ id: "s0", title: "Book the ferry", updated_at: at - 7200 }] } }));
await page.route("**/v1/conversations", async (route) => {
  if (route.request().method() !== "POST") return route.fallback();
  const { metadata } = route.request().postDataJSON() as { metadata: Record<string, string> };
  begun.push(metadata);
  // The stand-in for the agent has no such session, so the server makes one that begins afresh.
  await route.continue({ postData: JSON.stringify({ metadata: { agent: metadata["agent"], title: metadata["title"] } }) });
});

const row = page.locator(".work-row[data-id='sess_s1']");
const bar = page.locator(".there-bar");
const mine: string[] = [];
const made = async () => {
  await page.waitForFunction(() => location.pathname.includes("/work/conv_"));
  mine.push(new URL(page.url()).pathname.split("/").at(-1) ?? "");
  await page.locator(".composer").last().waitFor();
};
try {
  // It stands in the list by its folder, and what is said there can be read, but not answered.
  sessions = [session("working")];
  items.push(step("c2", "npm test", "in_progress"));
  await page.goto(`${origin}/work/history`);
  await row.waitFor();
  assert.match(await row.innerText(), /Working/);
  await row.click();
  await bar.getByText("Runs in Terminal").waitFor();
  await page.getByText("three hotels").waitFor();
  assert.equal(await page.locator(".place:visible .composer").count(), 0, "Nothing can be said in it.");
  await page.getByText("Running npm test").first().waitFor();
  assert.equal(await page.getByRole("progressbar", { name: "How far it is" }).getAttribute("aria-valuenow"), "33");
  await page.waitForTimeout(700);
  await show(page, "1-runs");

  // What happens there shows here as it goes.
  items = [...items.slice(0, -1), step("c2", "npm test"), said("m3", "assistant", "All of the tests pass.")];
  sessions = [session("working")];
  await page.getByText("All of the tests pass.").waitFor({ timeout: 5000 });

  // What it asks there is told once the user had a moment to answer it.
  items.push(step("c3", "npm publish", "in_progress"));
  sessions = [session("waiting")];
  await page.waitForTimeout(2500);
  assert.equal(await bar.getByText("Waits for you in Terminal").count(), 0);
  await bar.getByText("Waits for you in Terminal").waitFor({ timeout: 8000 });
  await page.locator(".needs-line").getByText("Waits for you in Terminal").waitFor();
  await page.waitForTimeout(500);
  await show(page, "2-waits");

  // It goes on here in a copy, and the one there stays as it is.
  await bar.getByRole("button", { name: "Go on here" }).click();
  await made();
  assert.deepEqual(begun.at(-1), { agent: "claude-code", session: "s1", title, workspace: `${home}/trip`, fork: "true" });

  // Once it is closed there, what was read of it stays in sight, and it goes on here itself.
  await page.goBack();
  await bar.getByText("Waits for you in Terminal").waitFor();
  sessions = [];
  await bar.getByText("Closed in Terminal").waitFor();
  await page.getByText("All of the tests pass.").waitFor();
  await row.waitFor({ state: "detached" });
  await bar.getByRole("button", { name: "Go on here" }).click();
  await made();
  assert.equal(begun.at(-1)?.["fork"], undefined);

  // What was done in other apps before is in History, and goes on here too.
  await page.locator(".side-foot a").click();
  const past = page.locator(".history-row").filter({ hasText: "Book the ferry" });
  await past.getByText("In another app, 2 h ago").waitFor();
  await page.waitForTimeout(400);
  await show(page, "3-history");
  await past.getByRole("button", { name: "Open Book the ferry" }).click();
  await made();
  assert.deepEqual([begun.at(-1)?.["session"], begun.at(-1)?.["title"]], ["s0", "Book the ferry"]);

  // On a phone the words stand above each other, and nothing stands out at the side.
  sessions = [session("working")];
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${origin}/work/sess_s1`);
  await bar.getByText("Runs in Terminal").waitFor();
  await page.waitForTimeout(700);
  await show(page, "4-phone");
  const wide = await page.evaluate(() => Math.max(...[...document.querySelectorAll(".there-bar, .there-bar *")].map((one) => one.getBoundingClientRect().right)));
  assert.ok(wide <= 391, `Nothing stands out at the side of a phone: ${wide}`);
} finally {
  await close();
  for (const id of mine) await owner("DELETE", `/v1/conversations/${id}`);
}
console.log("What is open in another app is told, and goes on here.");
