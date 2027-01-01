// What a device sees that may do less than everything: one that only handles files, and one that manages nothing.
// STARFEN_SOCKET=… node e2e/less.ts
import assert from "node:assert/strict";

import { ways } from "../src/api/scopes.ts";
import { owner } from "./owner.ts";
import { origin, scene } from "./scene.ts";

/** Lets a browser in that may do no more than this. */
async function joins(scopes: readonly string[]) {
  const { code } = await owner<{ code: string }>("POST", "/v1/pairings", { trusted: true, scopes });
  const opened = await scene({ joins: false });
  await opened.page.goto(`${origin}/#pair=${code}`);
  await opened.page.locator(".bar").waitFor();
  const at = async (place: string, title: string) => {
    await opened.page.goto(`${origin}/${place}`);
    await opened.page.getByRole("heading", { level: 1, name: title }).waitFor();
  };
  return { ...opened, at };
}

const files = await joins(ways.filesOnly);
try {
  const { page, at } = files;
  // Whatever address it opens, it gets to what it may see.
  for (const place of ["", "plans", "work", "sky"]) {
    await page.goto(`${origin}/${place}`);
    await page.waitForURL(`${origin}/files`);
  }
  assert.deepEqual((await page.locator(".bar .segments .name").allTextContents()).map((name) => name.trim()), ["Files"]);
  await at("settings/agents", "Appearance");
  assert.equal(await page.getByText("Tell me when an agent needs me").count(), 0);
  await at("settings/devices", "Devices");
  await page.getByText("This browser may only see itself.").waitFor();
} finally {
  await files.close();
}

const helper = await joins(ways.noManaging);
try {
  const { page, at } = helper;
  await at("settings/agents", "Agents");
  await page.getByText("This device may only look here.").waitFor();
  assert.ok(await page.getByRole("switch", { name: "Claude Code is on" }).isDisabled());
  await at("mind/limits", "Mind");
  await page.getByText("This device may only look here.").waitFor();
  await page.getByRole("button", { name: /^Working Agents/ }).click();
  await page.getByText("It gives them work").waitFor();
  assert.equal(await page.getByRole("group", { name: "How far it may go: Working Agents" }).count(), 0);
  // It sees the others, and can only put itself out.
  await at("settings/devices", "Devices");
  assert.equal(await page.getByRole("button", { name: "Add a device" }).count(), 0);
  await page.locator("button.window-pane", { hasNotText: "this browser" }).first().click();
  await page.getByRole("dialog").getByText("Added by").waitFor();
  assert.equal(await page.getByRole("dialog").getByRole("button", { name: "Remove…" }).count(), 0);
  await page.keyboard.press("Escape");
  await page.locator("button.window-pane", { hasText: "this browser" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Remove…" }).waitFor();
  // What it is there for works: it talks to agents, and gives them work.
  await page.goto(`${origin}/work`);
  await page.getByRole("button", { name: /^New work/ }).first().waitFor();
} finally {
  await helper.close();
}
console.log("A device that may do less sees what it may do.");
