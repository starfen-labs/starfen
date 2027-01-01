// The ways from page to page: what comes is there at once, and what goes is seen until it has gone.
import assert from "node:assert/strict";

import { base, origin, scene } from "./scene.ts";

const { page, close } = await scene({ size: "desktop" });
try {
  const place = (name: string) => page.locator(".bar").getByRole("link", { name }).first();
  const row = (name: string) => page.locator(".kept:not([inert]) .side-row", { hasText: name }).first();
  /** What is seen of these a few frames after a press. */
  const soon = (link: ReturnType<typeof row>, seen: string[]) =>
    link.evaluate(async (pressed: HTMLElement, wanted) => {
      pressed.click();
      for (let frame = 0; frame < 4; frame += 1) await new Promise((next) => requestAnimationFrame(next));
      return wanted.map((one) => {
        const part = document.querySelector(one);
        return part ? Number(getComputedStyle(part).opacity) > 0 && getComputedStyle(part).visibility === "visible" : false;
      });
    }, seen);

  // What was read ahead is drawn at the first visit, while the last place fades.
  await page.locator(".talk").waitFor();
  await page.waitForTimeout(2500);
  assert.deepEqual(await soon(place("Files"), ['.kept[data-at="files"] .side-title', '.kept[data-at=""]']), [true, true]);
  await page.waitForFunction(() => getComputedStyle(document.querySelector('.kept[data-at=""]')!).visibility === "hidden");

  // A folder goes out of sight in the page, under the bar, and leaves nothing behind.
  const trip = page.locator('[data-name="trip"] a').first();
  await trip.waitFor();
  assert.deepEqual(await soon(trip, [".page > .leaving > .files-main", '.files[data-turned] [data-name="photos"]']), [true, true]);
  await page.waitForFunction(() => document.querySelector(".leaving") === null);

  // The talk stays where the reader left it while another page of the agent is shown.
  await place("Starfen").or(place("Personal Agent")).first().click();
  await page.waitForTimeout(600);
  await page.locator(".talk").evaluate((talk) => talk.scrollTo({ top: 40, behavior: "instant" }));
  // Older lines are put above what is read, for as long as there are some near.
  await page.waitForTimeout(1200);
  const was = await page.locator(".talk").evaluate((talk) => ((talk as HTMLElement).dataset["same"] = "yes", talk.scrollTop));
  assert.deepEqual(await soon(row("Mind"), [".mind-title", ".talk"]), [true, true]);
  await row("Today").click();
  await page.waitForTimeout(600);
  assert.deepEqual(await page.locator(".talk").evaluate((talk) => [(talk as HTMLElement).dataset["same"], talk.scrollTop]), ["yes", was]);

  // A place is as it was left, and one more press leads to where it begins. One press is one step back.
  const at = () => new URL(page.url()).pathname.replace(base, "");
  await page.goto(`${origin}/files/shared/trip`);
  await page.locator('[data-name="plan.txt"]').first().waitFor();
  const steps = await page.evaluate(() => history.length);
  await place("Work").click();
  await page.waitForTimeout(500);
  assert.equal(await page.evaluate(() => history.length), steps + 1);
  await place("Files").click();
  assert.equal(at(), "/files/shared/trip");
  await place("Files").click();
  assert.equal(at(), "/files");
  await page.goBack();
  await page.goBack();
  assert.match(at(), /^\/work/);

  // On a phone the page goes back as it was, and nothing else comes up in it on the way.
  const phone = await scene({ size: "phone" });
  await phone.page.goto(`${origin}/settings`);
  await phone.page.locator(".side-row", { hasText: "Devices" }).click();
  await phone.page.getByRole("heading", { name: "Devices" }).waitFor();
  await phone.page.waitForTimeout(700);
  const back = phone.page.locator(".kept:not([inert]) .page-head .back");
  await back.click();
  await phone.page.locator(".side-row", { hasText: "Agents" }).waitFor();
  await phone.page.waitForTimeout(700);
  assert.deepEqual(await phone.page.locator(".page h1, .leaving").allTextContents(), ["Devices"]);
  await phone.close();
  console.log("Every way leads there at once, and nothing vanishes.");
} finally {
  await close();
}
