// Checks the Work place against a scratch server whose agents are stand-ins: new work, an answer,
// a card that asks for a yes, renaming, how it goes on, the archive and History. `node e2e/work.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });

// It begins without any work: what an earlier run left is deleted, and the list forgotten.
const before = (await owner("GET", "/v1/conversations?limit=100")) as { data: { id: string; metadata: Record<string, string> }[] };
for (const one of before.data) if (one.metadata["agent"] !== "personal") await owner("DELETE", `/v1/conversations/${one.id}`);
await owner("DELETE", "/v1/states/work.list").catch(() => undefined);

const { page, close } = await scene({ size: "desktop" });
const box = page.locator(".seat:not([inert]) textarea");
const idle = () => page.locator(".working").waitFor({ state: "detached", timeout: 30_000 });

try {
  await page.goto(`${origin}/work`);
  await page.getByRole("button", { name: /New work/ }).first().click();
  const what = page.getByRole("textbox", { name: "What should it do?" });
  await what.fill("say hello");
  if (folder) await picture(page, folder, "work-1-new");
  await what.press("Enter");
  await page.waitForURL(/\/work\/conv_/);
  await page.locator(".line.mine .bubble", { hasText: "say hello" }).waitFor();
  await page.locator(".line.theirs .bubble").first().waitFor({ timeout: 30_000 });
  await idle();
  await page.locator(".work-row", { hasText: "say hello" }).waitFor();

  // Something that needs a yes comes as a card, and goes on once its button was pressed.
  await box.fill("run ls");
  await box.press("Enter");
  const card = page.locator(".card.asks");
  await card.waitFor({ timeout: 30_000 });
  await page.locator(".needs-you").waitFor();
  if (folder) await picture(page, folder, "work-2-card");
  await card.getByRole("button", { name: "Allow", exact: true }).click();
  await page.locator(".asked", { hasText: "Allowed" }).waitFor({ timeout: 30_000 });
  await idle();

  // What it leaves running has a sign in the head, and shows what it wrote.
  await box.fill("serve");
  await box.press("Enter");
  await page.locator(".behind-sign").click();
  const behind = page.getByRole("dialog", { name: "Background" });
  await behind.getByRole("button", { name: /Serves/ }).click();
  await behind.locator(".behind-output", { hasText: "ready" }).waitFor();
  if (folder) await picture(page, folder, "work-5-behind");
  await page.keyboard.press("Escape");
  await behind.waitFor({ state: "detached" });
  await idle();

  // Renaming from the menu shows in the head and in the list, where a long name ends in dots.
  const renames = async (title: string) => {
    await page.getByRole("button", { name: /^More about/ }).click();
    await page.getByRole("menuitem", { name: "Rename…" }).click();
    const name = page.getByRole("textbox", { name: "Name of this work" });
    await name.fill(title);
    await name.press("Enter");
    await page.locator(".work-row").getByText(title, { exact: true }).waitFor();
    await page.locator(".work-head h1").and(page.getByText(title, { exact: true })).waitFor();
  };
  await renames(Array(4).fill("The trip site").join(", "));
  assert.equal(await page.locator(".work-list").evaluate((list) => list.scrollWidth - list.clientWidth), 0, "No line is wider than the list.");
  await renames("The trip site");

  // How far it may go is chosen among what its agent offers.
  await page.getByRole("button", { name: /^Its model/ }).click();
  const row = page.getByRole("button", { name: /^How far it may go/ });
  assert.ok(await page.locator("dialog.panel").evaluate((sheet) => sheet === document.activeElement), "The button that closes it doesn't light up by itself.");
  // On a phone what can be chosen stays beside its row, and is no second sheet from the bottom.
  const size = page.viewportSize() ?? { width: 1180, height: 760 };
  await page.setViewportSize({ width: 402, height: 874 });
  await row.click();
  const modes = page.getByRole("menuitemcheckbox");
  assert.ok((await modes.count()) > 1, "The agent's own modes are offered.");
  await page.waitForTimeout(700);
  const [own, list] = [await row.boundingBox(), await page.getByRole("menu").boundingBox()];
  assert.ok(own && list && list.width < 360 && list.x >= 8 && list.x + list.width <= 394, "It is a small plate.");
  assert.ok(Math.abs(list.y - (own.y + own.height)) < 10 || Math.abs(own.y - (list.y + list.height)) < 10, "It stands beside its row.");
  assert.ok(list.y >= 8 && list.y + list.height <= 866, "All of it is in the window.");
  if (folder) await picture(page, folder, "work-3-goes-on");
  const last = (await modes.last().locator(".one-line").textContent()) ?? "";
  await modes.last().click();
  await page.getByRole("button", { name: `How far it may go: ${last}` }).waitFor();
  await page.setViewportSize(size);
  await page.getByRole("button", { name: "Close" }).click();

  // What is archived is in History, and comes back from there.
  await page.getByRole("button", { name: /^More about/ }).click();
  await page.getByRole("menuitem", { name: "Archive" }).click();
  await page.locator(".work-row", { hasText: "The trip site" }).waitFor({ state: "detached" });
  await page.locator(".side-foot a", { hasText: "History" }).click();
  await page.locator(".history-row", { hasText: "The trip site" }).waitFor();
  if (folder) await picture(page, folder, "work-4-history");
  await page.locator(".history-row", { hasText: "The trip site" }).getByRole("button", { name: "Open" }).click();
  await page.locator(".work-row", { hasText: "The trip site" }).waitFor();
} finally {
  await close();
}

const phone = await scene({ size: "phone" });
try {
  await phone.page.goto(`${origin}/work`);
  await phone.page.locator(".work-row").first().waitFor();
  if (folder) await picture(phone.page, folder, "work-5-phone-list");
  await phone.page.locator(".work-row").first().click();
  // The stand-in keeps no history of its own, so a page that was loaded anew has only the head to show.
  await phone.page.locator(".work-head").waitFor();
  await phone.page.waitForTimeout(700);
  if (folder) await picture(phone.page, folder, "work-6-phone-work");

  // All of what is in History goes at once, or what was looked for, and only with a yes.
  await phone.page.getByRole("button", { name: /^More about/ }).click();
  await phone.page.getByRole("menuitem", { name: "Archive" }).click();
  await phone.page.goto(`${origin}/work/history`);
  const row = phone.page.locator(".history-row", { hasText: "The trip site" });
  await row.waitFor();
  await phone.page.getByRole("button", { name: "Delete all…" }).waitFor();
  await phone.page.getByRole("searchbox", { name: "Search History" }).fill("ferry");
  assert.ok(await phone.page.getByRole("button", { name: "Delete these…" }).isDisabled(), "Nothing was found, so nothing can be deleted");
  await phone.page.getByRole("searchbox", { name: "Search History" }).fill("trip");
  if (folder) await picture(phone.page, folder, "work-7-phone-history");
  await phone.page.getByRole("button", { name: "Delete these…" }).click();
  await phone.page.getByRole("dialog").getByRole("button", { name: "Delete", exact: true }).click();
  await row.waitFor({ state: "detached" });
  await phone.page.getByText("Nothing here.").waitFor();
} finally {
  await phone.close();
}
console.log("Work works.");
