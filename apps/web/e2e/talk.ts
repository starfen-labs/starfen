// Checks the talk with the Personal Agent against a scratch server and its made-up model: an
// answer that streams, a question on a card, and the same on a phone. `node e2e/talk.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { owner, quiet } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });

const { page, close } = await scene({ size: "desktop" });
const box = page.getByRole("textbox", { name: /^Message / });
const answers = page.locator(".line.theirs .bubble");

try {
  await page.goto(`${origin}/`);
  await box.waitFor();
  const before = await answers.count();

  // What is said stands at the right at once, and the answer comes at the left.
  await box.fill("What should I pack for the sea?");
  await box.press("Enter");
  await page.locator(".line.mine .bubble", { hasText: "What should I pack for the sea?" }).last().waitFor();
  await assert.doesNotReject(page.waitForFunction((count) => document.querySelectorAll(".line.theirs .bubble").length > count, before, { timeout: 30_000 }));
  await page.locator(".working").waitFor({ state: "detached", timeout: 30_000 });
  assert.equal(await box.inputValue(), "", "The box is empty once the words went.");
  if (folder) await picture(page, folder, "talk-1-answer");

  // A question comes as a card, and only a press on it answers.
  await box.fill("Let me choose a beach");
  await box.press("Enter");
  const card = page.locator(".card.asks");
  await card.waitFor({ timeout: 30_000 });
  if (folder) await picture(page, folder, "talk-2-card");
  // Before a press the browser scrolls to what is to be pressed, and to where it is seen while it still glides.
  await page.waitForFunction(() => document.querySelector(".card.asks")?.closest(".lines > *")?.getAnimations().length === 0);
  await card.locator(".option").first().click();
  await page.locator(".asked").last().waitFor({ timeout: 30_000 });
  await card.waitFor({ state: "detached" });
  await page.locator(".working").waitFor({ state: "detached", timeout: 30_000 });
  if (folder) await picture(page, folder, "talk-3-decided");

  // The box takes its room by the line, and the newest lines stay in sight above it while one goes on.
  await box.fill(Array.from({ length: 8 }, (_, at) => `${at}`).join("\n"));
  await box.press("End");
  await box.pressSequentially("and");
  await page.waitForTimeout(700);
  const rest = await page.locator(".kept:not([inert]) .talk").evaluate((talk) => talk.scrollHeight - talk.scrollTop - talk.clientHeight);
  assert.ok(rest < 1, `The talk stays at its newest: ${rest}px are left.`);
  await box.fill("");

  // It is all there again after the page was loaded anew.
  await page.reload();
  await page.locator(".line.mine .bubble", { hasText: "Let me choose a beach" }).last().waitFor();
  await page.locator(".asked").last().waitFor();

  // Only the newest messages are there at first. The rest comes when the talk is scrolled up.
  const conversation = await quiet();
  for (let number = 0; number < 30; number += 1) await owner("POST", "/v1/responses", { model: "personal", conversation, input: "What should I pack for the sea?" });
  await page.reload();
  await answers.first().waitFor();
  await page.waitForTimeout(500);
  const newest = await answers.count();
  await page.locator(".kept:not([inert]) .talk").evaluate((talk) => talk.scrollTo({ top: 0 }));
  await page.waitForFunction((count) => document.querySelectorAll(".line.theirs .bubble").length > count, newest, { timeout: 10_000 });
} finally {
  await close();
}

const phone = await scene({ size: "phone" });
try {
  await phone.page.goto(`${origin}/`);
  await phone.page.locator(".line.mine .bubble").first().waitFor();
  if (folder) await picture(phone.page, folder, "talk-4-phone");
} finally {
  await phone.close();
}
console.log("The talk works.");
