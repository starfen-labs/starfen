// Checks the keys: to the card of the next that needs the user, what a letter opens, the pages of a
// place one after the other, and that none counts among words that are written: `node e2e/keys.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { scenario } from "../tests/scenario.ts";
import { owner, quiet } from "./owner.ts";
import { base, origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });
const s = scenario();

// It begins without any work: what an earlier run left is deleted, and the list forgotten.
await quiet();
const before = await owner<{ data: { id: string; metadata: Record<string, string> }[] }>("GET", "/v1/conversations?limit=100");
for (const one of before.data) if (one.metadata["agent"] !== "personal") await owner("DELETE", `/v1/conversations/${one.id}`);
await owner("DELETE", "/v1/states/work.list").catch(() => undefined);

/** A piece of work, and one that asks for a yes where that is wanted. */
async function begin(title: string, says?: string): Promise<string> {
  const { id } = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title } });
  if (says) await owner("POST", "/v1/responses", { model: "claude-code", conversation: id, background: true, input: says });
  return id;
}
const quietly = await begin(s("work.helper"), "say hello");
const [first, second] = [await begin(`${s("work.title")} 1`, "run ls"), await begin(`${s("work.title")} 2`, "run ls")];
const waits = [second, first];

const { page, close } = await scene({ size: "desktop" });
const show = async (name: string) => void (folder && (await picture(page, folder, `keys-${name}`)));
const at = () => new URL(page.url()).pathname.replace(base, "");
const goes = (path: string) => page.waitForFunction((end) => location.pathname.endsWith(end), path);
const next = () => page.keyboard.press("Alt+ArrowDown");
/** Pastes this while no field has the keys. The browser's own clipboard stays out of it, as it is the user's. */
const pastes = (words: string, file = "") =>
  page.evaluate(
    ({ words, file }) => {
      (document.activeElement as HTMLElement | null)?.blur();
      const clipboardData = new DataTransfer();
      if (file) clipboardData.items.add(new File([words], file, { type: "text/plain" }));
      else clipboardData.setData("text/plain", words);
      document.body.dispatchEvent(new ClipboardEvent("paste", { clipboardData, bubbles: true, cancelable: true }));
    },
    { words, file },
  );
/** What has the keys, in a word. */
const has = () => page.evaluate(() => document.activeElement?.className ?? "");

try {
  await page.goto(`${origin}/settings/appearance`);
  await page.locator(".needs-dot, .bar").first().waitFor();
  await page.waitForFunction(() => /^\(2\)/.test(document.title), undefined, { timeout: 15_000 });

  // From wherever the user is to the card of the next one that waits, whose buttons come after it.
  for (const id of waits) {
    await page.keyboard.press("g");
    await goes(`/work/${id}`);
    await page.waitForFunction(() => document.activeElement?.classList.contains("asks"), undefined, { timeout: 5000 });
  }
  await page.waitForTimeout(500);
  await show("1-card");
  // In Safari a tab alone goes from field to field.
  await page.keyboard.press(process.env["STARFEN_ENGINE"] === "webkit" ? "Alt+Tab" : "Tab");
  assert.equal(await page.evaluate(() => document.activeElement?.textContent), "Deny", "The first stop in a card allows nothing");
  await page.keyboard.press("Shift+G");
  await goes(`/work/${waits[0]}`);

  // The letters of the piece of work that is open.
  await page.keyboard.press("i");
  await page.getByRole("dialog", { name: "How this one goes on" }).waitFor();
  await page.keyboard.press("Escape");
  await page.keyboard.press("d");
  await goes("/changes");
  await page.keyboard.press("d");
  await goes(`/work/${waits[0]}`);
  await page.keyboard.press("j");
  const background = page.getByRole("dialog", { name: "Background" });
  await background.getByText("Nothing runs in the background.").waitFor();
  await background.getByRole("button", { name: "Continue in a terminal" }).waitFor();
  await page.keyboard.press("Escape");
  await background.waitFor({ state: "detached" });
  await page.keyboard.press("l");
  await page.waitForFunction(() => document.activeElement instanceof HTMLTextAreaElement);
  // Now they are words, and go nowhere.
  await page.keyboard.type("dig yarn");
  assert.equal(at(), `/work/${waits[0]}`);
  assert.equal(await page.locator(".seat:not([inert]) textarea").inputValue(), "dig yarn");
  await page.keyboard.press("Alt+ArrowDown");
  assert.equal(at(), `/work/${waits[0]}`, "Among words an arrow stays with them");
  await page.locator(".seat:not([inert]) textarea").fill("");

  // What is pasted beside the box goes into it, and so do the keys.
  await pastes(s("chat.note_this"));
  await page.waitForFunction((words) => (document.activeElement as HTMLTextAreaElement).value === words, s("chat.note_this"));
  await pastes(s("chat.note_this"), s("files.plan"));
  await page.locator(".seat:not([inert]) .given-chip", { hasText: s("files.plan") }).getByRole("button").click();
  await page.locator(".seat:not([inert]) .given-chip").waitFor({ state: "detached" });
  // Browsers call each picture that was copied the same. Here it goes by the time.
  await page.evaluate(async () => {
    const drawn = new OffscreenCanvas(8, 8);
    drawn.getContext("2d");
    const clipboardData = new DataTransfer();
    clipboardData.items.add(new File([await drawn.convertToBlob()], "image.png", { type: "image/png" }));
    document.body.dispatchEvent(new ClipboardEvent("paste", { clipboardData, bubbles: true, cancelable: true }));
  });
  const chip = page.locator(".seat:not([inert]) .given-chip");
  await chip.getByRole("button", { name: /Picture \d\d\.\d\d\.png/ }).click();
  await chip.waitFor({ state: "detached" });
  await page.locator(".seat:not([inert]) textarea").fill("");
  await page.locator(".seat:not([inert]) .work-head h1").click();

  // What is done goes away with two keys, and History is one letter away.
  await page.locator(`.work-line[data-work="${quietly}"] a`).first().click();
  await goes(`/work/${quietly}`);
  await page.keyboard.press("Meta+Backspace");
  await page.locator(`.work-line[data-work="${quietly}"]`).waitFor({ state: "detached" });
  await page.keyboard.press("y");
  await goes("/work/history");
  await page.locator(".history-row", { hasText: s("work.helper") }).waitFor();
  await page.keyboard.press("y");
  await goes(`/work/${second}`);

  // The pages of a place, one after the other and around the end.
  await page.keyboard.press("Meta+,");
  await goes("/settings/appearance");
  for (const one of ["agents", "devices", "computer", "appearance"]) {
    await next();
    await goes(`/settings/${one}`);
  }
  await page.keyboard.press("Meta+3");
  await goes("/files");
  await page.getByRole("button", { name: "New folder" }).waitFor();
  await page.keyboard.press("n");
  await page.getByRole("dialog", { name: "New folder" }).waitFor();
  await page.keyboard.press("Escape");
  await page.getByRole("dialog", { name: "New folder" }).waitFor({ state: "detached" });
  await page.keyboard.press("Alt+ArrowUp");
  await goes("/files/given");
  await next();
  await goes("/files");
  await page.keyboard.press("Meta+1");
  await page.locator(".composer textarea").first().waitFor();
  await next();
  await goes("/plans");
  await page.keyboard.press("Alt+ArrowUp");
  await page.waitForFunction(() => !location.pathname.endsWith("/plans"));

  // The list tells all that count right now.
  await page.keyboard.press("?");
  await page.getByRole("dialog", { name: "Keyboard shortcuts" }).getByText("The next that needs you").waitFor();
  await page.waitForTimeout(400);
  await show("2-list");
  assert.ok(!(await has()).includes("asks"));
} finally {
  await close();
}
console.log("Keys work.");
