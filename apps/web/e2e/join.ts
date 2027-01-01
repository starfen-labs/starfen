// Checks the way in, against a scratch server: a stranger sees the page that asks for a code, types
// one, compares the number, and is in once the owner allowed it. `node e2e/join.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });

const { page, close } = await scene({ size: "phone", joins: false });
try {
  await page.goto(`${origin}/`);
  await page.getByRole("heading", { name: "Join this Starfen" }).waitFor();
  const join = page.getByRole("button", { name: "Join it" });
  assert.ok(await join.isDisabled(), "Nothing can be sent before a whole code is there.");
  if (folder) await picture(page, folder, "join-1-code");

  const offer = await owner<{ id: string; code: string }>("POST", "/v1/pairings", {});
  await page.getByLabel("Code").fill(offer.code.toLowerCase().replaceAll("-", " "));
  assert.equal(await page.getByLabel("Code").inputValue(), offer.code, "The code stands in groups of four, in capitals.");
  await join.click();

  await page.getByText("Waiting for a yes…").waitFor();
  const shown = (await page.locator(".join-check span").allTextContents()).join("");
  const claimed = await owner<{ status: string; check: string; device: { name: string; platform: string } }>("GET", `/v1/pairings/${offer.id}`);
  assert.equal(claimed.status, "claimed");
  assert.equal(shown, claimed.check, "Both screens show the same number.");
  assert.equal(claimed.device.platform, "web");
  if (folder) await picture(page, folder, "join-2-number");

  await owner("POST", `/v1/pairings/${offer.id}/approve`);
  await page.waitForSelector(".bar", { timeout: 40_000 });
  assert.equal(new URL(page.url()).hash, "", "No code stays in the address.");

  // The key is kept: the same browser is still in after the page was loaded again.
  await page.reload();
  await page.waitForSelector(".bar", { timeout: 15_000 });
  if (folder) await picture(page, folder, "join-3-in");

  // A wrong code is told in words, and the page asks again.
  const stranger = await scene({ size: "phone", joins: false });
  await stranger.page.goto(`${origin}/`);
  await stranger.page.getByLabel("Code").fill("AAAA-BBBB-CCCC-DDDD");
  await stranger.page.getByRole("button", { name: "Join it" }).click();
  await stranger.page.getByRole("alert").waitFor();
  assert.match((await stranger.page.getByRole("alert").textContent()) ?? "", /code/i);
  if (folder) await picture(stranger.page, folder, "join-4-wrong");
  await stranger.close();
  console.log("The way in works.");
} finally {
  await close();
}
