// Checks what happens around an answer, against a scratch server whose agents are stand-ins: stopping
// it, saying more while it works, and a file that goes with a message. `node e2e/turn.ts`.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import { owner } from "./owner.ts";
import { origin, scene } from "./scene.ts";

const { page, close } = await scene({ size: "desktop" });
const box = page.locator(".seat:not([inert]) textarea");
const mine = (text: string) => page.locator(".line.mine .bubble", { hasText: text });
const theirs = (text: string) => page.locator(".line.theirs .bubble", { hasText: text });
const idle = () => page.locator(".working").waitFor({ state: "detached", timeout: 30_000 });

try {
  await page.goto(`${origin}/work`);
  await page.getByRole("button", { name: /New work/ }).first().click();
  const what = page.getByRole("textbox", { name: "What should it do?" });
  await what.fill("wait");
  await what.press("Enter");
  await page.waitForURL(/\/work\/conv_/);

  // It works until it is stopped, and can be told something new right after.
  await theirs("Working").waitFor();
  // Its lights share the beat of the sky. One that went by itself would have the page drawn sixty times a second.
  const goes = () => document.getAnimations().filter((one) => one.playState === "running" && one.effect?.getComputedTiming().iterations === Infinity).map((one) => (one as CSSAnimation).animationName);
  await page.waitForTimeout(300);
  assert.deepEqual(await page.evaluate(goes), []);
  await page.getByRole("button", { name: "Stop it" }).click();
  await idle();
  await box.fill("say hello again");
  await box.press("Enter");
  await theirs("hello again").waitFor();
  await idle();

  // What is said while it works reaches it, and stands once in the talk.
  await box.fill("listen");
  await box.press("Enter");
  await page.locator(".working").waitFor();
  await box.fill("say to the sea");
  await box.press("Enter");
  await theirs("to the sea").waitFor();
  await idle();
  assert.equal(await mine("say to the sea").count(), 1, "It was said once.");

  // Files wait at the box, and go with the next message.
  const { shared } = await owner<{ shared: string }>("GET", "/v1/machine");
  await page.locator('.seat:not([inert]) input[type="file"]').setInputFiles([
    { name: "notes.md", mimeType: "text/markdown", buffer: Buffer.from("# Notes\n") },
    { name: "beach.jpg", mimeType: "image/jpeg", buffer: readFileSync(`${shared}/trip/photos/beach.jpg`) },
  ]);
  await page.locator(".given-chip", { hasText: "notes.md" }).waitFor();
  assert.equal(await page.locator(".line.mine", { hasText: "notes.md" }).count(), 0, "Nothing is sent before the user sends it.");
  await box.fill("say thanks for the file");
  await box.press("Enter");
  await theirs("thanks for the file").waitFor();
  await page.locator(".line.mine", { hasText: "notes.md" }).waitFor();
  await page.locator(".given-chip").first().waitFor({ state: "detached" });
  await idle();
  // Both can be looked at right there, one after the other.
  await page.locator(".sent-picture img").waitFor();
  await page.getByRole("button", { name: "Look at beach.jpg" }).click();
  const look = page.getByRole("dialog");
  await look.locator(".shown-picture[data-there] img").waitFor();
  await page.keyboard.press("ArrowRight");
  await look.locator(".shown-reading").getByText("Notes").waitFor();
  await page.keyboard.press("Escape");
  await look.waitFor({ state: "detached" });

  const id = page.url().split("/").at(-1) ?? "";
  await owner("DELETE", `/v1/conversations/${id}`);
} finally {
  await close();
}
console.log("Turns work.");
