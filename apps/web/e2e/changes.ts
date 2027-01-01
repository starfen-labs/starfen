// Checks what a piece of work changed, and the ways back: `node e2e/changes.ts [folder]`. The
// stand-in for an agent changes no files, so what it did is made up here, and what the server is asked for is looked at.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import type { Item } from "../src/api/wire.ts";
import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const [folder] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });
const show = async (name: string) => void (folder && (await picture(page, folder, `changes-${name}`)));

const s = scenario();
const { home } = await owner<{ home: string }>("GET", "/v1/machine");
const place = `${home}/trip`;
const { id } = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title: s("work.title") } });

const at = Math.trunc(Date.now() / 1000) - 3000;
const said = (one: string, text: string, minute: number): Item => ({ id: one, type: "message", role: "user", status: "completed", at: at + minute * 60, content: [{ type: "input_text", text }] });
const answer = (one: string, text: string): Item => ({ id: one, type: "message", role: "assistant", status: "completed", content: [{ type: "output_text", text }] });
const edit = (one: string, file: string, diff: string, type = "update_file"): Item => ({
  id: one, type: "mcp_call", status: "completed", name: "Edit", action: { type: "edit", about: `${place}/${file}`, paths: [`${place}/${file}`], changes: [{ type, path: `${place}/${file}`, diff }] },
});
const page1 = `@@ -1,3 +1,4 @@\n <main>\n-  <h1>Trip</h1>\n+  <h1>By the sea</h1>\n+  <p class="note">Three days in June</p>\n </main>\n@@ -20,2 +21,3 @@\n   <footer>\n+    <a href="/map">Map</a>\n   </footer>`;
const made = Array.from({ length: 60 }, (_, index) => `+export const day${index + 1} = "${"a long day at the sea, ".repeat(index % 7 === 0 ? 8 : 1)}";`).join("\n");
let items: Item[] = [
  said("u1", "Make a page for the trip", 0), edit("c1", s("files.page"), "+<main>\n+  <h1>Trip</h1>\n+</main>", "create_file"), answer("a1", "It is there."),
  said("u2", "Say where it goes", 20), edit("c2", s("files.page"), page1), edit("c3", "days.ts", made, "create_file"), answer("a2", "It says so now."),
];
/** What the server says differs, by the point that it is asked about. */
let different: string[] = [`${place}/${s("files.page")}`, `${place}/days.ts`];
const did: string[] = [];

const { page, close } = await scene({ size: "desktop" });
await page.route(`**/v1/conversations/${id}`, async (route) => {
  const answered = await route.fetch();
  const told = (await answered.json()) as { agent?: object };
  await route.fulfill({ json: { ...told, agent: { ...told.agent, status: "idle", workspace: place } } });
});
await page.route(`**/v1/conversations/${id}/items?*`, (route) => route.fulfill({ json: { object: "list", data: [...items].reverse(), has_more: false, last_id: items[0]?.id ?? null } }));
await page.route(`**/v1/conversations/${id}/items/*/changes`, async (route) => {
  const point = new URL(route.request().url()).pathname.split("/").at(-2) ?? "";
  if (route.request().method() === "DELETE") (did.push(`back ${point}`), (different = []));
  await route.fulfill({ json: { object: "conversation.item.changes", files: different } });
});
await page.route(`**/v1/conversations/${id}/items/*`, async (route) => {
  if (route.request().method() !== "DELETE") return route.fallback();
  const point = new URL(route.request().url()).pathname.split("/").at(-1) ?? "";
  did.push(`rewind ${point}`);
  items = items.slice(0, items.findIndex((item) => item.id === point));
  await route.fulfill({ json: await owner("GET", `/v1/conversations/${id}`) });
});
const copies: string[] = [];
await page.route("**/v1/conversations", async (route) => {
  if (route.request().method() !== "POST") return route.fallback();
  const { metadata } = route.request().postDataJSON() as { metadata: Record<string, string> };
  did.push(`fork ${metadata["fork"]} ${metadata["rewind"]} ${metadata["title"]}`);
  const copy = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title: metadata["title"] ?? "" } });
  copies.push(copy.id);
  await route.fulfill({ json: copy });
});

try {
  await page.goto(`${origin}/work/${id}`);
  // The sign in the head counts what changed since the user last spoke.
  const sign = page.locator(".changes-sign");
  await sign.waitFor();
  assert.match(await sign.innerText(), /Changes\s*2/);
  await page.waitForTimeout(500);
  await show("1-sign");
  await sign.click();
  await page.waitForURL(`**/work/${id}/changes`);
  const changed = page.locator(".seat > .changed");
  await changed.getByText("2 files since “Say where it goes”").waitFor();
  assert.deepEqual(await changed.locator(".changed-file").allTextContents(), [`${s("files.page")}+3−1`, "days.tsnew+60"]);
  // The lines have the numbers that they have now, and what was left out between them shows.
  const lines = changed.locator(".diff-lines .l");
  assert.deepEqual(await lines.evaluateAll((all) => all.map((one) => (one as HTMLElement).dataset["number"])), ["1", "", "2", "3", "4", "21", "22", "23"]);
  assert.equal(await changed.locator(".diff-lines [data-apart]").count(), 1);
  await page.waitForTimeout(500);
  await show("2-lines");
  await changed.locator(".changed-file").nth(1).click();
  await changed.getByText("day60").waitFor();
  await page.waitForTimeout(300);
  await show("3-new-file");

  // An earlier point has more to put back, and only the server knows what still differs.
  different = [`${place}/${s("files.page")}`];
  await changed.getByRole("radio").first().click();
  await changed.getByText("1 file since “Make a page for the trip”").waitFor();
  assert.deepEqual(await changed.locator(".changed-file").allTextContents(), [`${s("files.page")}new+6−1`]);

  // A copy goes on from that point.
  await changed.getByRole("button", { name: "Fork from here" }).click();
  await page.waitForURL((url) => copies.some((copy) => url.pathname.endsWith(copy)));
  assert.match(did.at(-1) ?? "", /^fork true u1 /);

  // Put back, nothing differs any more. The talk stays.
  different = [`${place}/${s("files.page")}`, `${place}/days.ts`];
  await page.goBack();
  await changed.getByRole("button", { name: "Put all 2 back" }).click();
  await changed.getByRole("button", { name: "Put all 2 back" }).click();
  await changed.getByText("No file is different since “Say where it goes”").waitFor();
  assert.equal(did.at(-1), "back u2");
  await page.waitForTimeout(300);
  await show("4-none");

  // Esc leads back to the talk, and D to the changes.
  await page.keyboard.press("Escape");
  await page.waitForURL(`**/work/${id}`);
  await page.getByText("It says so now.").waitFor();
  assert.equal(await sign.count(), 0, "Nothing is counted that was put back.");
  await page.locator(".talk").first().focus();
  await page.keyboard.press("d");
  await changed.waitFor();

  // Going back forgets what came after, and the words that were said there wait in the box.
  await changed.getByRole("button", { name: "Rewind here" }).click();
  await page.waitForURL(`**/work/${id}`);
  assert.equal(did.at(-1), "rewind u2");
  await page.getByText("It says so now.").waitFor({ state: "detached" });
  await page.getByText("It is there.").waitFor();
  assert.equal(await page.locator(".seat:not([inert]) textarea").inputValue(), "Say where it goes");

  // On a phone nothing stands out at the side.
  different = [`${place}/${s("files.page")}`];
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(`${origin}/work/${id}/changes`);
  await changed.locator(".diff-lines").waitFor();
  await page.waitForTimeout(600);
  await show("5-phone");
  const wide = await page.evaluate(() => Math.max(...[...document.querySelectorAll(".changed-page, .points, .changed-ways *, .work-head *")].map((one) => one.getBoundingClientRect().right)));
  assert.ok(wide <= 391, `Nothing stands out at the side of a phone: ${wide}`);
} finally {
  await close();
  for (const one of [id, ...copies]) await owner("DELETE", `/v1/conversations/${one}`);
}
console.log("What changed is told line by line, and can be taken back.");
