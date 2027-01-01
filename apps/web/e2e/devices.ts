// Checks how one browser lets another one in, against a scratch server: the code, the number on both
// screens, the yes, and taking the key away again. `node e2e/devices.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { alone } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });

await alone();
const { page, close } = await scene({ size: "desktop" });
const phone = await scene({ size: "phone", joins: false });
try {
  await page.goto(`${origin}/settings/devices`);
  await page.locator(".window-pane.own").waitFor();
  const before = await page.locator("button.window-pane").count();
  await page.getByRole("button", { name: "Add a device" }).click();
  await page.locator(".qr path").waitFor();
  const first = (await page.locator(".code-words").textContent())?.trim() ?? "";
  if (folder) await picture(page, folder, "devices-1-code");

  // Another way to come in is another code: the one before opens nothing any more.
  await page.getByRole("radio", { name: /Files only/ }).click();
  await page.waitForFunction((was) => !document.querySelector("[data-new]") && document.querySelector(".code-words")?.textContent?.trim() !== was, first);
  const second = (await page.locator(".code-words").textContent())?.trim() ?? "";
  assert.match(second, /^[0-9A-Z]{4}(-[0-9A-Z]{4}){3}$/);

  await phone.page.goto(`${origin}/`);
  await phone.page.getByLabel("Code").fill(second);
  await phone.page.getByRole("button", { name: "Join it" }).click();
  await phone.page.locator(".join-check span").first().waitFor();
  await page.locator(".device-sheet .join-check").waitFor({ timeout: 30_000 });
  const [here, there] = await Promise.all([page, phone.page].map(async (one) => (await one.locator(".join-check span").allTextContents()).join("")));
  assert.equal(here, there, "Both screens show the same number.");
  if (folder) await picture(page, folder, "devices-2-number");
  await page.getByRole("button", { name: "Allow" }).click();

  // Who may only have the files gets only the files.
  await phone.page.waitForURL(/\/files/, { timeout: 40_000 });
  await page.waitForFunction((count) => document.querySelectorAll("button.window-pane").length > count, before);
  if (folder) await picture(page, folder, "devices-3-wall");
  if (folder) await picture(phone.page, folder, "devices-4-files-only");

  // Taking its key away puts it out.
  await page.locator("button.window-pane:not(.own)").first().click();
  await page.getByRole("button", { name: "Remove…" }).click();
  await page.getByRole("button", { name: "Remove", exact: true }).click();
  await phone.page.getByRole("heading", { name: "Join this Starfen" }).waitFor({ timeout: 40_000 });
  console.log("Devices work.");
} finally {
  await phone.close();
  await close();
}
