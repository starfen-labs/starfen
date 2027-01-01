// What lies over the page, in a browser: it leaves the way it came without holding up the page:
// `node e2e/sheets.ts [folder for pictures]`. What a finger does with it is in `touch.ts`.
import assert from "node:assert/strict";

import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
const s = scenario();

// A note stands over the box to write in, and over the bar of a phone. While the pointer is on it, it stays.
const other = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title: s("work.subtask") } });
const { id } = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title: s("work.title") } });
for (const size of ["desktop", "phone"] as const) {
  const { page, close } = await scene({ size });
  await page.goto(`${origin}/work${size === "desktop" ? `/${id}` : ""}`);
  const row = page.locator(`.work-row[data-id="${id}"]`);
  await row.waitFor();
  if (size === "desktop") await row.click({ button: "right" });
  else await row.dispatchEvent("contextmenu");
  await page.getByRole("menuitem", { name: "Archive" }).click();
  const line = page.locator(".notes > .note");
  await line.waitFor();
  await page.waitForFunction(() => document.querySelector(".note")?.getAnimations().length === 0);
  const [note, foot] = [(await line.boundingBox())!, (await page.locator(size === "desktop" ? ".seat:not([inert]) .composer" : ".bar").boundingBox())!];
  assert.ok(note.y + note.height < foot.y, `${size}: the note ends at ${note.y + note.height}, and what stands under it begins at ${foot.y}.`);
  if (folder) await picture(page, folder, `note-${size}`);
  await page.getByRole("button", { name: "Undo" }).click();
  await row.waitFor();
  assert.equal(await line.count(), 0);
  await close();
}
await owner("DELETE", `/v1/conversations/${id}`);
await owner("DELETE", `/v1/conversations/${other.id}`);

{
  const { page, close } = await scene({ size: "desktop" });
  await page.keyboard.press("ControlOrMeta+k");
  await page.getByRole("dialog", { name: "Search" }).waitFor();
  await page.keyboard.press("Escape");
  // It is still on its way out, and the page hears the keys already.
  assert.equal(await page.getByRole("dialog").count(), 0);
  await page.keyboard.press("ControlOrMeta+k");
  await page.getByRole("dialog", { name: "Search" }).waitFor();
  await page.keyboard.press("Escape");
  await page.waitForFunction(() => document.querySelector("[data-leaves]") === null);
  await close();
}

console.log("What lies over the page comes and goes.");
