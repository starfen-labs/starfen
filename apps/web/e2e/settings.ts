// Checks Settings against a scratch server: what is changed there is changed on the server, and the
// pages fit a phone. `node e2e/settings.ts [folder]`.
import assert from "node:assert/strict";
import { existsSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const s = scenario();
const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });

type Machine = { shared: string | null; at_once: number; agents: Record<string, { on: boolean; led: boolean; permissions: string }>; workspaces: { on: boolean; keep_days: number } };
const machine = () => owner<Machine>("GET", "/v1/machine");
/** The page shows a change before the server has it, so the server is asked until it does. */
async function until(what: string, holds: (now: Machine) => boolean): Promise<void> {
  for (let turn = 0; turn < 40; turn++) {
    if (holds(await machine())) return;
    await new Promise((done) => setTimeout(done, 100));
  }
  assert.fail(`The server never had it: ${what}`);
}

const before = await machine();
const { page, close } = await scene({ size: "desktop" });
try {
  await page.goto(`${origin}/settings/agents`);
  const mark = page.getByRole("switch", { name: "Starfen may give Claude Code work" });
  await mark.waitFor();
  const led = before.agents["claude-code"]?.led ?? false;
  await mark.click();
  await until("who may give it work", (now) => now.agents["claude-code"]?.led === !led);
  await mark.click();
  await until("who may give it work, back again", (now) => now.agents["claude-code"]?.led === led);

  // One that is off gets no work from anybody, so new work doesn't offer it either.
  const isOn = page.getByRole("switch", { name: "OpenCode is on" });
  await isOn.click();
  await until("that an agent is off", (now) => now.agents["opencode"]?.on === false);
  assert.ok(await page.getByRole("switch", { name: "Starfen may give OpenCode work" }).isDisabled(), "Nobody gives work to one that is off");
  await page.keyboard.press("Meta+2");
  await page.keyboard.press("n");
  await page.getByRole("radio", { name: "Codex" }).waitFor();
  assert.equal(await page.getByRole("radio", { name: "OpenCode" }).count(), 0, "One that is off isn’t offered");
  await page.keyboard.press("Escape");
  await page.goBack();
  await isOn.click();
  await until("that it is on again", (now) => now.agents["opencode"]?.on === true);

  const card = page.locator(".agent-card", { hasText: "Claude Code" });
  await card.getByRole("button", { name: /^How far Claude Code may go/ }).click();
  await page.getByRole("menuitemcheckbox", { name: /Edit freely/ }).click();
  await until("how far it may go", (now) => now.agents["claude-code"]?.permissions === "auto-accept-edits");
  if (folder) await picture(page, folder, "settings-1-agents");
  await card.getByRole("button", { name: /^How far Claude Code may go/ }).click();
  await page.getByRole("menuitemcheckbox", { name: /Ask first/ }).click();

  await page.getByRole("button", { name: "More", exact: true }).click();
  await until("how many at once", (now) => now.at_once === before.at_once + 1);
  await page.getByRole("button", { name: "Fewer" }).click();
  await until("how many at once, back again", (now) => now.at_once === before.at_once);

  // Work that begins without a folder gets one of its own. It can stay for good, and comes back from the Trash.
  const work = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title: s("work.title") } });
  const own = join(dirname(process.env["STARFEN_SOCKET"] ?? ""), "workspaces", work.id);
  mkdirSync(own, { recursive: true });
  writeFileSync(join(own, s("files.note")), s("chat.note_this"));
  try {
    await page.goto(`${origin}/settings/agents`);
    const row = page.locator(".temporary").first();
    await row.getByRole("link", { name: s("work.title") }).waitFor();
    await row.getByRole("button", { name: /^Keep the folder/ }).click();
    await row.getByText(/, stays$/).waitFor();
    await row.getByRole("button", { name: /^Keep the folder/, pressed: true }).click();
    await row.getByText(/, goes on /).waitFor();
    if (folder) await picture(page, folder, "settings-temporary");
    await row.getByRole("button", { name: /to the Trash$/ }).click();
    await row.getByText("In the Trash since today").waitFor();
    await row.getByRole("button", { name: "Put back" }).click();
    await row.getByRole("button", { name: /to the Trash$/ }).waitFor();
    for (let turn = 0; turn < 40 && !existsSync(join(own, s("files.note"))); turn++) await page.waitForTimeout(100);
    assert.ok(existsSync(join(own, s("files.note"))), "It is back with all that was in it.");
  } finally {
    await owner("DELETE", `/v1/conversations/${work.id}`);
    rmSync(own, { recursive: true, force: true });
  }

  await page.goto(`${origin}/settings/computer`);
  await page.locator(".version b").waitFor();
  await page.waitForTimeout(500);
  if (folder) await picture(page, folder, "settings-2-computer");
  await page.getByRole("button", { name: /^(Change|Choose)…$/ }).click();
  await page.locator(".far-folders").waitFor();
  await page.getByRole("button", { name: "Back", exact: true }).last().click();
} finally {
  await close();
}

// Where the browser can make Starfen an app of its own the page says so, and has it ask. In Safari the user does that.
for (const size of process.env["STARFEN_ENGINE"] === "webkit" ? [] : (["desktop", "phone"] as const)) {
  const { page, close } = await scene({ size });
  await page.goto(`${origin}/settings/appearance`);
  await page.getByRole("heading", { name: "On this device" }).waitFor();
  const row = page.getByText("Starfen as an app");
  assert.equal(await row.count(), 0, "Nothing is offered that this browser can’t do.");
  await page.evaluate(() => {
    const seen = window as { asks?: (answer: unknown) => void };
    dispatchEvent(Object.assign(new Event("beforeinstallprompt", { cancelable: true }), { prompt: () => new Promise((answer) => (seen.asks = answer)) }));
  });
  await row.scrollIntoViewIfNeeded();
  await page.waitForTimeout(500);
  if (folder) await picture(page, folder, `settings-app-${size}`);
  await page.getByRole("button", { name: "Install…" }).click();
  await page.waitForFunction(() => "asks" in window);
  assert.equal(await row.count(), 1, "It stays while the user is asked.");
  await page.evaluate(() => (window as { asks?: (answer: unknown) => void }).asks?.({ outcome: "accepted" }));
  await row.waitFor({ state: "detached" });
  await close();
}

// A device that asks for less transparency gets solid glass, whatever was set here before.
if (process.env["STARFEN_ENGINE"] !== "webkit") {
  const { page, context, close } = await scene({ size: "desktop" });
  const clear = () => page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue("--clear").trim());
  await page.goto(`${origin}/settings/appearance`);
  await page.getByRole("slider", { name: "How clear the glass is" }).fill("0.9");
  assert.equal(await clear(), "0.9");
  const device = await context.newCDPSession(page);
  await device.send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-reduced-transparency", value: "reduce" }] });
  await page.getByText("This device asks for less transparency").waitFor();
  assert.equal(await clear(), "0");
  await close();
}

const phone = await scene({ size: "phone" });
try {
  for (const [at, name] of ["agents", "computer", "devices"].map((one, index) => [one, `settings-${3 + index}-phone-${one}`] as const)) {
    await phone.page.goto(`${origin}/settings/${at}`);
    await phone.page.locator(".page-title h1").waitFor();
    await phone.page.waitForTimeout(700);
    const wide = await phone.page.evaluate(() => Math.max(...[...document.querySelectorAll(".kept:not([inert]) *")].map((one) => one.getBoundingClientRect().right)));
    assert.ok(wide <= 391, `Nothing of ${at} stands out at the side of a phone: ${wide}`);
    if (folder) await picture(phone.page, folder, name);
  }
} finally {
  await phone.close();
}
console.log("Settings work.");
