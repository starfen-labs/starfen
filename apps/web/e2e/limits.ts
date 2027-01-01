// Checks who the Personal Agent is, when it comes by itself, how far it may go, and its services:
// `node e2e/limits.ts [folder]`. The scratch server has to run on this computer.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";

import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const [folder] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });
const show = async (from: typeof page, name: string) => void (folder && (await picture(from, folder, `limits-${name}`)));

const s = scenario();
type Scope = { id: string; on: boolean; level: string; tools: { id: string; on: boolean; always?: boolean }[] };
type Personal = { settings: { wake: { min: number; max: number }; looks_around: boolean }; scopes: Scope[] };
const fen = () => owner<Personal>("GET", "/v1/models/personal");
const set = (settings: unknown) => owner("POST", "/v1/models/personal", { settings });
const services = async () => (await owner<{ data: { id: string }[] }>("GET", "/v1/connections")).data;
async function until(what: string, holds: () => boolean | Promise<boolean>): Promise<void> {
  for (let turn = 0; turn < 200; turn++) {
    if (await holds()) return;
    await new Promise((done) => setTimeout(done, 50));
  }
  assert.fail(`It never came to this: ${what}`);
}

/** A service with one tool that only looks, and one that changes something. */
const service = createServer((asked, answer) => {
  let body = "";
  asked.on("data", (piece) => (body += piece));
  asked.on("end", () => {
    const call = body === "" ? {} : (JSON.parse(body) as { id?: number; method?: string });
    const say = (what: object) => {
      answer.writeHead(200, { "content-type": "application/json" });
      answer.end(JSON.stringify({ jsonrpc: "2.0", id: call.id, ...what }));
    };
    if (call.id === undefined) return void answer.writeHead(asked.method === "POST" ? 202 : 405).end();
    if (call.method === "initialize") return say({ result: { protocolVersion: "2025-06-18", capabilities: { tools: {} }, serverInfo: { name: s("service.name"), version: "1.0" } } });
    if (call.method === "tools/list") {
      const inputSchema = { type: "object" };
      const look = { name: "look", title: s("service.find"), description: s("service.find"), inputSchema, annotations: { readOnlyHint: true } };
      return say({ result: { tools: [look, { name: "write", title: s("service.write_title"), description: s("service.write"), inputSchema }] } });
    }
    say({ error: { code: -32601, message: "Method not found" } });
  });
});
await new Promise<void>((done) => void service.listen(0, "127.0.0.1", done));
const lines = { mcpServers: { [s("service.name")]: { type: "http", url: `http://127.0.0.1:${(service.address() as AddressInfo).port}/mcp` } } };

for (const one of await services()) await owner("DELETE", `/v1/connections/${one.id}`);
await set({ wake: { min: 30, max: 240 }, looks_around: true, scopes: { contact: { on: true, level: "free" } } });
const { page, close } = await scene({ size: "desktop" });
const row = (name: string) => page.locator(".fold-row").filter({ has: page.locator(".title", { hasText: name }) }).first();
try {
  // How long it sleeps: a handle goes with the pointer, stops short of the other one, and with a key goes one further.
  await page.goto(`${origin}/mind/general`);
  await row("Sleeps in between").getByText("30 min – 4 h").waitFor();
  await row("Sleeps in between").getByRole("button").first().click();
  await page.waitForTimeout(700);
  await show(page, "1-general");
  const [low, high] = [page.getByRole("slider", { name: "At least" }).first(), page.getByRole("slider", { name: "At most" }).first()];
  const [from, to] = [await low.boundingBox(), await high.boundingBox()];
  assert.ok(from && to);
  await page.mouse.move(from.x + 13, from.y + 9);
  await page.mouse.down();
  await page.mouse.move(to.x + 300, to.y + 9, { steps: 12 });
  await row("Sleeps in between").getByText("3 h – 4 h").waitFor();
  const held = await low.boundingBox();
  assert.ok(held && held.x < to.x, "One handle never passes the other.");
  await page.mouse.up();
  await until("the server knows the new time", async () => (await fen()).settings.wake.min === 180);
  await high.focus();
  await page.keyboard.press("ArrowRight");
  await until("a key moved the other one", async () => (await fen()).settings.wake.max === 360);
  await page.getByRole("switch", { name: "Look around" }).click();
  await until("it no longer looks around", async () => !(await fen()).settings.looks_around);

  // How it looks is asked for in the talk: the words are in the box, and nothing was said yet.
  await page.getByRole("button", { name: "Ask for a new look" }).click();
  await page.waitForFunction(() => document.querySelector<HTMLTextAreaElement>(".composer textarea")?.value === "Draw yourself a new look.");
  await page.locator(".composer textarea").first().fill("");

  // An area at each of its levels.
  await page.goto(`${origin}/mind/limits/contact`);
  await page.getByText("It does what it thinks is right, without asking.").waitFor();
  await row("Reaching you").getByRole("button", { name: "Look", exact: true }).click();
  await until("it may only look", async () => (await fen()).scopes.find((one) => one.id === "contact")?.level === "look");
  await page.getByText("It can look, and change nothing.").waitFor();
  await row("Reaching you").getByRole("button", { name: "Off", exact: true }).click();
  await until("it is off", async () => (await fen()).scopes.find((one) => one.id === "contact")?.on === false);

  // A service: lines that aren't whole say so, and whole ones bring it with its tools.
  await page.getByRole("button", { name: "Add a service" }).click();
  await page.getByRole("textbox", { name: "The lines of the service" }).fill('{ "mcpServers": {');
  await page.getByRole("button", { name: "Add", exact: true }).click();
  await page.getByText("These lines aren’t whole.").waitFor();
  await page.getByRole("textbox", { name: "The lines of the service" }).fill(JSON.stringify(lines, null, 2));
  await page.waitForTimeout(500);
  await show(page, "2-add");
  await page.getByRole("button", { name: "Add", exact: true }).click();
  await row(s("service.name")).getByText("Connected", { exact: true }).waitFor({ timeout: 20_000 });
  await row(s("service.name")).getByRole("button").first().click();
  await page.waitForTimeout(700);
  await show(page, "3-limits");
  const write = row(s("service.name")).locator(".tool-row").filter({ hasText: s("service.write_title") });
  await write.locator(".segments .name").first().waitFor();
  assert.deepEqual(await write.locator(".segments .name").allTextContents(), ["Off", "Ask first"]);
  const tool = async (id: string) => (await fen()).scopes.find((one) => one.id.startsWith("mcp_"))?.tools.find((one) => one.id.endsWith(id));
  await write.getByRole("button", { name: "Off" }).click();
  await until("one tool is off", async () => (await tool("write"))?.on === false && (await tool("look"))?.on === true);
  await write.getByRole("button", { name: "Ask first" }).click();
  await until("it is on again", async () => (await tool("write"))?.on === true);
  await row(s("service.name")).getByRole("button", { name: "Disconnect" }).click();
  await page.getByText("Its keys are forgotten too.").waitFor();
  await row(s("service.name")).getByRole("button", { name: "Disconnect" }).click();
  await page.getByText("None is connected.").waitFor();
  assert.deepEqual(await services(), []);
} finally {
  await close();
  for (const one of await services()) await owner("DELETE", `/v1/connections/${one.id}`);
  await set({ wake: { min: 10, max: 1440 }, looks_around: true, scopes: { contact: { on: true, level: "free" } } });
  service.close();
}

const phone = await scene({ size: "phone", sky: "day" });
try {
  await phone.page.goto(`${origin}/mind/general`);
  await phone.page.getByRole("button", { name: /^Sleeps in between/ }).click();
  await phone.page.waitForTimeout(700);
  await show(phone.page, "4-phone");
  const wide = await phone.page.evaluate(() => Math.max(...[...document.querySelectorAll(".kept:not([inert]) *")].map((one) => one.getBoundingClientRect().right)));
  assert.ok(wide <= 391, `Nothing stands out at the side of a phone: ${wide}`);
} finally {
  await phone.close();
}
console.log("It is told how long to sleep, how far to go, and what to use.");
