// Checks the plans page: `node e2e/plans.ts [folder]`. The scratch server has to run on this
// computer, with a model that plans what it is told.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { Clock } from "../src/kit/clock.ts";
import { scenario } from "../tests/scenario.ts";
import { owner, quiet } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const [folder] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });
const show = async (from: typeof page, name: string) => void (folder && (await picture(from, folder, `plans-${name}`)));

const s = scenario();
type Plan = { title: string; task: string; cron: string | null; on: boolean; next: number | null };
type Personal = { automations: Record<string, Plan> };
const fen = () => owner<Personal>("GET", "/v1/models/personal");
const plans = async () => Object.entries((await fen()).automations);
const plan = async (title: string) => (await plans()).find(([, one]) => one.title === title)?.[1];
const change = (automations: unknown) => owner("POST", "/v1/models/personal", { automations });
const clean = async () => void (await change(Object.fromEntries((await plans()).map(([id]) => [id, null]))));
async function until(what: string, holds: () => boolean | Promise<boolean>): Promise<void> {
  for (let turn = 0; turn < 300; turn++) {
    if (await holds()) return;
    await new Promise((done) => setTimeout(done, 50));
  }
  assert.fail(`It never came to this: ${what}`);
}

const now = Clock.here();
const later = (days: number, hour: string) => `${new Date(now.now + days * 86_400_000).toISOString().slice(0, 10)} ${hour}`;
const [news, tidy, tea, hotel] = [s("plans.news"), s("plans.tidy_title"), s("plans.make_tea"), "Call the hotel"];
const all = [
  { title: news, task: `${s("plans.news")} Tell it in three lines at most.`, cron: "30 7 * * 1-5" },
  { title: tidy, task: s("plans.tidy"), cron: "30 4 * * *" },
  { title: tea, task: s("plans.remind"), at: later(3, "16:00") },
  { title: hotel, task: "Remind them to call the hotel about the balcony.", cron: "0 9 1 * *" },
  { title: "Look at the mail", task: "See whether there is something from the hotel.", cron: "*/20 * * * *" },
];
await clean();
await owner("POST", "/v1/responses", { model: "personal", conversation: await quiet(), input: `Please plan this: ${JSON.stringify(all)}`, background: true });
await until("all of it is planned", async () => (await plans()).length === all.length);
// Whether it came meanwhile is nothing that this check can know.
await change(Object.fromEntries((await plans()).filter(([, one]) => one.title === tidy).map(([id]) => [id, { on: false }])));

const { page, close } = await scene({ size: "desktop" });
const row = (title: string) => page.locator(".plan").filter({ hasText: title });
try {
  await page.goto(`${origin}/`);
  await page.locator(".composer").first().waitFor();
  await page.getByRole("link", { name: "Plans" }).click();
  await row(news).waitFor();
  assert.equal(await page.locator(".plan").count(), all.length);
  assert.match(await row(news).innerText(), /07:30\s+.*\s+on weekdays/);
  assert.match(await row(tidy).innerText(), /off, else every day/);
  // Today has what comes every few minutes in three lines at most, and every day of the month its marks.
  await until("the days that are ahead have their marks", async () => (await page.locator(".day-marks i").count()) > 8);
  await page.waitForTimeout(600);
  await show(page, "1-page");
  assert.ok((await page.locator(".day-things li").count()) <= 4);

  // The arrows go from day to day, and the month turns with them.
  const said = () => page.locator(".day-sheet").getAttribute("aria-label");
  const today = Clock.day(now, now.now);
  assert.equal(await said(), today);
  await page.locator('.month-sheet [aria-pressed="true"]').focus();
  for (let step = 0; step < 5; step++) await page.keyboard.press("ArrowDown");
  const there = Clock.dayOf(now, now.now, 35).start;
  await until("five weeks on", async () => (await said()) === Clock.day(now, there));
  assert.equal(await page.locator(".month-sheet .month-name").innerText(), Clock.month(now, there));
  await until("the other month was asked about", async () => (await page.locator(".day-marks i").count()) > 30);
  await page.locator(".month-sheet").getByRole("button", { name: "Today" }).click();
  assert.equal(await said(), today);

  // A plan comes on other days: only that is sent, and the row says it at once.
  await row(news).getByRole("button").first().click();
  await page.waitForTimeout(700);
  await show(page, "2-open");
  await row(news).getByRole("button", { name: "Weekends" }).click();
  await row(news).getByText("on weekends at 07:30").waitFor();
  // The time is typed: a 9 is an hour of its own, and the minutes come after it.
  await row(news).locator(".sky-digits").click({ position: { x: 14, y: 16 } });
  await page.keyboard.type("915");
  await row(news).getByText("on weekends at 09:15").waitFor();
  await page.keyboard.press("Enter");
  // And it is pulled along the ring, here to six in the evening on its right.
  const ring = await row(news).locator(".sky-clock").boundingBox();
  assert.ok(ring);
  const [x, y] = [ring.x + ring.width / 2, ring.y + ring.height / 2];
  const at = (degrees: number, far = 80) => [x + Math.sin((degrees * Math.PI) / 180) * far, y - Math.cos((degrees * Math.PI) / 180) * far] as const;
  await page.mouse.move(...at(318.75));
  await page.mouse.down();
  for (let degrees = 318.75; degrees <= 450; degrees += 10) await page.mouse.move(...at(degrees));
  await page.mouse.move(...at(90));
  await row(news).getByText("on weekends at 18:00").waitFor();
  await page.mouse.up();
  await page.waitForTimeout(800);
  await show(page, "3-changed");
  await row(news).getByRole("button", { name: "Save" }).click();
  await row(news).getByText("on weekends", { exact: true }).waitFor();
  await until("the server has it", async () => (await plan(news))?.cron === "0 18 * * 0,6");
  assert.match(await row(news).innerText(), /^18:00/);
  assert.equal((await plan(news))?.task, all[0]?.task, "What wasn't changed stays.");

  // One that comes once: another day, on a calendar where what is over can't be chosen.
  await row(tea).getByRole("button").first().click();
  await page.waitForTimeout(600);
  const month = row(tea).locator(".plan-days");
  const before = month.getByRole("button", { name: "The month before" });
  if (await before.isEnabled()) await before.click();
  assert.ok(await before.isDisabled(), "There is no way back from this month.");
  await month.getByRole("button", { name: "The month after" }).click();
  await month.getByRole("button", { name: / 15$/ }).click();
  await row(tea).getByText(/^once, on \w+ 15 at 16:00$/).waitFor();
  await show(page, "4-once");
  const kinds = row(tea).getByRole("group", { name: "How it comes" });
  await kinds.getByRole("button", { name: "Monthly" }).click();
  await row(tea).getByRole("button", { name: "Day 31" }).click();
  await row(tea).getByText("on day 31 of each month that has it, at 16:00").waitFor();
  await kinds.getByRole("button", { name: "Weekly" }).click();
  await kinds.getByRole("button", { name: "Once" }).click();
  await row(tea).getByText(/^once, on \w+ 15 at 16:00$/).waitFor();
  await row(tea).getByRole("textbox", { name: "Its name" }).fill(s("plans.tea_ready"));
  await page.keyboard.press("Enter");
  await until("it has its new name and day", async () => new Date(((await plan(s("plans.tea_ready")))?.next ?? 0) * 1000).getDate() === 15);

  // What only cron can say stays as it is written, and nothing else offers that.
  await row("Look at the mail").getByRole("button").first().click();
  assert.equal(await row("Look at the mail").getByRole("textbox", { name: "When it comes, as cron writes it" }).inputValue(), "*/20 * * * *");
  await row("Look at the mail").getByRole("switch").click();
  await until("it is switched off", async () => (await plan("Look at the mail"))?.on === false);
  await row("Look at the mail").getByRole("button", { name: "Delete" }).click();
  await page.getByText("It won’t come again.").waitFor();
  await row("Look at the mail").getByRole("button", { name: "Delete" }).click();
  await until("it is gone", async () => (await plan("Look at the mail")) === undefined);
  await page.waitForFunction(() => document.querySelectorAll(".plan").length === 4);

  // A new one is asked for in the talk: the words are begun, and nothing was said yet.
  await page.getByRole("button", { name: "New plan" }).click();
  await page.waitForFunction(() => document.querySelector<HTMLTextAreaElement>(".composer textarea")?.value === "Remind me ");
  await page.locator(".composer textarea").first().fill("");
} finally {
  await close();
}

const phone = await scene({ size: "phone", sky: "day" });
try {
  await phone.page.goto(`${origin}/plans`);
  await phone.page.locator(".plan").first().waitFor();
  await phone.page.waitForTimeout(700);
  await show(phone.page, "5-phone");
  await phone.page.locator(".plan-opens").nth(1).tap();
  await phone.page.waitForTimeout(700);
  await phone.page.locator(".plan-form .sky-clock").first().scrollIntoViewIfNeeded();
  await show(phone.page, "6-phone-open");
  const wide = await phone.page.evaluate(() => Math.max(...[...document.querySelectorAll(".kept:not([inert]) *")].map((one) => one.getBoundingClientRect().right)));
  assert.ok(wide <= 391, `Nothing stands out at the side of a phone: ${wide}`);
} finally {
  await phone.close();
  await clean();
}
console.log("It shows what is planned, and changes it.");
