// Checks the search and the list of keys in a browser: what the page knows, what was said, and that
// both are reached by keys alone. `node e2e/search.ts [folder for pictures]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });

const { page, close } = await scene({ size: "desktop" });
try {
  await page.goto(`${origin}/`);
  await page.locator(".composer").first().waitFor();
  await page.keyboard.press("Meta+k");
  const field = page.getByRole("combobox", { name: "Search, or do something" });
  await field.waitFor();
  if (folder) await picture(page, folder, "search-1-first");
  await field.fill("lim");
  await page.getByRole("option", { name: /^Limits/ }).waitFor();
  await page.keyboard.press("Enter");
  await page.waitForURL(/\/mind\/limits$/);
  assert.equal(await page.getByRole("dialog").count(), 0, "It closes once it led somewhere.");

  // What was said is found too, and leads to its talk.
  await page.goto(`${origin}/`);
  const line = `Which way to the cliffs? ${Date.now()}`;
  await page.locator(".composer textarea").first().fill(line);
  await page.keyboard.press("Enter");
  await page.getByText(line).first().waitFor();
  await page.waitForTimeout(1500);
  // What was said just now and the oldest that is told, however far back that is, each lead to their very line.
  for (const which of ["first", "last"] as const) {
    await page.keyboard.press("Meta+k");
    await field.fill("cliffs");
    const found = page.locator(".search-row", { hasText: "Which way to the cliffs?" });
    await found.first().waitFor();
    if (folder) await picture(page, folder, `search-2-said-${which}`);
    const words = (await found[which]().locator("span").first().textContent())!;
    await found[which]().click();
    await page.waitForFunction((said) => {
      const [line, box] = [document.querySelector(".line[data-sought]"), document.querySelector(".kept:not([inert]) .talk, .talk")?.getBoundingClientRect()];
      const at = line?.querySelector(".bubble")?.getBoundingClientRect();
      return at && box && line!.textContent!.includes(said) && at.top > box.top && at.bottom < box.bottom;
    }, words);
    assert.ok(await page.evaluate(() => (CSS.highlights.get("sought")?.size ?? 0) > 0), "The word that was looked for is marked");
    if (folder) await picture(page, folder, `search-2b-line-${which}`);
    await page.keyboard.press("Shift");
    assert.equal(await page.evaluate(() => CSS.highlights.has("sought")), false, "The next press takes the marks away");
  }
  await page.evaluate(() => (document.activeElement as HTMLElement | null)?.blur());
  await page.keyboard.press("?");
  await page.getByRole("dialog", { name: "Keyboard shortcuts" }).waitFor();
  if (folder) await picture(page, folder, "search-3-keys");
} finally {
  await close();
}

const phone = await scene({ size: "phone" });
try {
  await phone.page.goto(`${origin}/`);
  await phone.page.getByRole("button", { name: "Search everything" }).click();
  await phone.page.locator(".search-row").first().waitFor();
  await phone.page.waitForTimeout(500);
  if (folder) await picture(phone.page, folder, "search-4-phone");
  await phone.page.locator(".search-row", { hasText: "Files" }).first().click();
  await phone.page.waitForURL(/\/files$/);
} finally {
  await phone.close();
}
console.log("The search works.");
