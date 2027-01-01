// Checks what the built page does beyond the open one: it opens while the server is away, and tells
// the user while it is behind others. `STARFEN_WEB=http://127.0.0.1:<port> node e2e/away.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });

// One page of it is looked at while nothing was given to anybody.
for (const { id } of (await owner<{ data: { id: string }[] }>("GET", "/v1/files?limit=1000")).data) await owner("DELETE", `/v1/files/${id}`);

const { page, close } = await scene({ size: "phone", worker: true });
const context = page.context();
try {
  const refused: string[] = [];
  page.on("console", (line) => line.text().includes("Content Security Policy") && refused.push(line.text()));
  await page.goto(`${origin}/`);
  await page.locator(".composer").first().waitFor();
  await page.waitForFunction(() => navigator.serviceWorker.ready.then(() => navigator.serviceWorker.controller !== null));
  // The files of the first visit came before the worker was there, so it keeps them from the second on.
  await page.reload();
  await page.locator(".composer").first().waitFor();
  await page.waitForTimeout(1200);

  await context.setOffline(true);
  await page.reload();
  await page.getByText("Starfen doesn’t answer").first().waitFor();
  await page.waitForTimeout(700);
  const broken = await page.evaluate(() => [...document.images].filter((one) => one.complete && one.naturalWidth === 0).map((one) => one.src));
  assert.deepEqual(broken, [], "Every picture of the page is there.");
  if (folder) await picture(page, folder, "away-1-no-server");
  await context.setOffline(false);
  await page.locator(".composer").first().waitFor({ timeout: 40_000 });

  // What was opened without the server is told once that is back, and nobody has to load the page again.
  for (const [at, told] of [["mind/models", "Who answers"], ["mind/memory", "About you"], ["files/given", "Nothing given yet"]] as const) {
    await page.goto(`${origin}/settings/appearance`);
    await page.getByRole("heading", { name: "Appearance" }).waitFor();
    await page.waitForTimeout(1200);
    await context.setOffline(true);
    await page.evaluate((path) => (history.pushState(null, "", path), dispatchEvent(new PopStateEvent("popstate"))), new URL(`${origin}/${at}`).pathname);
    await page.locator(".problem").waitFor();
    assert.equal(await page.getByText(told).filter({ visible: true }).count(), 0, `${at} says nothing that it can't know.`);
    await context.setOffline(false);
    await page.getByText(told).filter({ visible: true }).first().waitFor({ timeout: 15_000 });
  }
  assert.deepEqual(refused, [], "Nothing of the page is refused by the server's own rules.");

  const kept = await page.evaluate(async () => (await (await caches.open("page")).keys()).map((one) => new URL(one.url).pathname));
  assert.ok(kept.length > 1 && kept.every((path) => /^\/(assets\/.*|[^/]*\.\w+)?$/.test(path)), `Only the page itself is kept: ${kept.join(", ")}`);
} finally {
  await close();
}
console.log("The built page works while the server is away.");
