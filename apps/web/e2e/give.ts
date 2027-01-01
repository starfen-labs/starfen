// Gives files on to agents, against a scratch server whose shared folder has the trip in it: from the
// list, from a file that is open, and to new work. Pictures arrive at a size that agents take: `node e2e/give.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });
const s = scenario();
const title = s("work.title");
const { id } = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title } });
const kept = async () => (await owner<{ data: { id: string; filename: string; bytes: number }[] }>("GET", "/v1/files?limit=1000")).data;

const { page, close } = await scene({ size: "desktop" });
const show = async (name: string) => void (folder && (await picture(page, folder, `give-${name}`)));
const who = page.getByRole("dialog", { name: "Who gets it" });
const seat = page.locator(".seat:not([inert]), .kept:not([inert]) .talk-place").last();
const chips = page.locator(".kept:not([inert]) .given-chip");
/** Waits until all in the box is at the server. */
const arrived = () => page.waitForFunction(() => document.querySelectorAll(".given-chip").length > 0 && !document.querySelector(".given-chip .turning"));
const emptied = async () => {
  for (let left = await chips.count(); left > 0; left -= 1) await chips.first().getByRole("button").click();
};

try {
  // A file that is open is given to the Personal Agent. It waits in the box there, and nothing is sent.
  await page.goto(`${origin}/files/shared/trip/photos?file=beach.jpg`);
  const beach = page.locator(".shown-picture[data-there] img");
  await beach.waitFor();
  const pixels = (one: HTMLImageElement) => one.naturalWidth;
  const was = await beach.evaluate(pixels);
  await page.waitForTimeout(800);
  await show("1-open");
  await page.getByRole("button", { name: "Give to an agent" }).click();
  await who.waitFor();
  await page.waitForTimeout(500);
  await show("2-who");
  const before = (await kept()).length;
  await who.getByRole("menuitem").first().click();
  await page.waitForURL(`${origin}/`);
  await chips.first().waitFor();
  await arrived();
  assert.equal(await page.evaluate(() => document.activeElement?.tagName), "TEXTAREA", "The box has the keys.");
  assert.equal(await chips.first().locator("img").evaluate(pixels), was, "Agents take this size, so it stays as it is.");
  await show("3-waits");
  await emptied();

  // From the list, to work that goes on. What was given before isn't kept twice.
  assert.equal((await kept()).length, before + 1);
  await page.goto(`${origin}/files/given`);
  await page.locator(".file-row", { hasText: "beach.jpg" }).first().click({ button: "right" });
  await page.getByRole("menuitem", { name: "Give to an agent…" }).click();
  await who.getByRole("menuitem", { name: title }).first().click();
  await page.waitForURL(`${origin}/work/${id}`);
  await chips.first().waitFor();
  await arrived();
  assert.equal((await kept()).length, before + 1, "It is there already.");
  await emptied();

  // To new work: the panel for it opens with the file, and with the agent that was chosen.
  await page.goto(`${origin}/files/shared/trip`);
  await page.locator('.file-row[data-name="notes.md"]').hover();
  await page.getByRole("button", { name: "More about notes.md" }).click();
  await page.getByRole("menuitem", { name: "Give to an agent…" }).click();
  await who.getByRole("menuitem", { name: "Codex" }).last().click();
  const fresh = page.getByRole("dialog", { name: "New work" });
  await fresh.locator(".given-chip", { hasText: "notes.md" }).waitFor();
  assert.ok(await fresh.getByRole("radio", { name: "Codex" }).isChecked());
  await page.waitForTimeout(600);
  await show("4-new-work");
  await fresh.locator(".given-chip").getByRole("button").click();
  await page.keyboard.press("Escape");
  await fresh.waitFor({ state: "detached" });

  // A photo that is far larger than agents look at becomes smaller on its way. A drawing goes as a file.
  await page.goto(`${origin}/work/${id}`);
  await seat.locator("textarea").waitFor();
  const wide = await page.evaluate(() => {
    const canvas = Object.assign(document.createElement("canvas"), { width: 3000, height: 1200 });
    const pen = canvas.getContext("2d")!;
    pen.fillStyle = "#3af";
    pen.fillRect(0, 0, 3000, 1200);
    return canvas.toDataURL("image/jpeg").split(",")[1]!;
  });
  const drawing = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><circle cx="5" cy="5" r="4"/></svg>';
  await page.locator('.seat:not([inert]) input[type="file"]').setInputFiles([
    { name: "wide.jpeg", mimeType: "image/jpeg", buffer: Buffer.from(wide, "base64") },
    { name: "sun.svg", mimeType: "image/svg+xml", buffer: Buffer.from(drawing) },
  ]);
  await chips.nth(1).waitFor();
  await arrived();
  assert.equal(await chips.first().locator("img").evaluate((one: HTMLImageElement) => `${one.naturalWidth} × ${one.naturalHeight}`), "2000 × 800");
  assert.deepEqual((await kept()).slice(0, 2).map((one) => one.filename).sort(), ["sun.svg", "wide.jpg"]);
  await seat.locator("textarea").fill("say thanks for both");
  await seat.locator("textarea").press("Enter");
  await page.locator(".line.theirs .bubble", { hasText: "thanks for both" }).waitFor();

  // Several of those at once: both are taken along, given on together, and deleted after a question.
  await page.goto(`${origin}/files/given`);
  const [drawn, photo] = ["sun.svg", "wide.jpg"].map((name) => page.locator(`.file-row[data-name="${name}"]`).first());
  const picks = async () => {
    await drawn!.locator("a").click({ modifiers: ["ControlOrMeta"] });
    await photo!.locator("a").click({ modifiers: ["ControlOrMeta"] });
    await page.getByRole("heading", { name: "2 selected" }).waitFor();
  };
  await picks();
  const taken: string[] = [];
  page.on("download", (one) => taken.push(one.suggestedFilename()));
  await page.getByRole("button", { name: "Download" }).click();
  while (taken.length < 2) await page.waitForEvent("download");
  assert.deepEqual(taken.sort(), ["sun.svg", "wide.jpg"]);
  await page.getByRole("button", { name: "Give to an agent" }).click();
  await page.getByRole("dialog", { name: "Who gets them" }).getByRole("menuitem").first().click();
  await page.waitForURL(`${origin}/`);
  await chips.nth(1).waitFor();
  await arrived();
  await emptied();
  const all = (await kept()).length;
  await page.goto(`${origin}/files/given`);
  await picks();
  await page.getByRole("button", { name: "Delete" }).click();
  const sure = page.getByRole("dialog", { name: "Delete" });
  await sure.getByRole("heading", { name: "Delete 2 files?" }).waitFor();
  await sure.getByRole("button", { name: "Delete" }).click();
  await page.getByText("Deleted 2 files").waitFor();
  assert.equal((await kept()).length, all - 2);
  console.log("Files are given on.");
} finally {
  await close();
  await owner("DELETE", `/v1/conversations/${id}`).catch(() => undefined);
}
