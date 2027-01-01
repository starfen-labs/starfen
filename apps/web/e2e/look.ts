// Checks the look at a file right over the page, and what came of a turn: `node e2e/look.ts [folder]`.
// The stand-in for an agent writes no files, so its steps are made up here. The files they name are there.
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, statSync, utimesSync, writeFileSync } from "node:fs";

import type { Item } from "../src/api/wire.ts";
import { scenario } from "../tests/scenario.ts";
import { finger } from "./finger.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene, type Size } from "./scene.ts";

const [folder] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });

const s = scenario();
const { shared } = await owner<{ shared: string }>("GET", "/v1/machine");
const place = `${shared}/trip`;
const { id } = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title: s("work.title") } });

const at = Math.trunc(Date.now() / 1000) - 3000;
const said = (one: string, text: string, minute: number): Item => ({ id: one, type: "message", role: "user", status: "completed", at: at + minute * 60, content: [{ type: "input_text", text }] });
const answer = (one: string, text: string): Item => ({ id: one, type: "message", role: "assistant", status: "completed", content: [{ type: "output_text", text }] });
const did = (one: string, type: "read" | "edit", file: string): Item => {
  const path = `${place}/${file}`;
  return { id: one, type: "mcp_call", status: "completed", name: type, action: { type, about: path, paths: [path], changes: type === "edit" ? [{ type: "create_file", path, diff: "+one\n+two" }] : [] } };
};
const items: Item[] = [
  said("u1", "Make a page for the trip", 0),
  did("c1", "read", "gone.txt"), did("c2", "edit", "site/map.html"), did("c3", "edit", "notes.md"), did("c4", "edit", "rooms.csv"), did("c5", "edit", "photos/cliffs.jpg"), did("c6", "edit", "photos/beach.jpg"),
  answer("a1", "It is there: [the page](site/map.html:12), as [the plan](plan.txt#L1) says."),
  said("u2", "Now a picture of the sea", 20), did("c7", "edit", "photos/beach.jpg"), answer("a2", "Here it is."),
];

/** Writes a file anew for as long as something is checked, and puts it back as it was. */
async function changed(name: string, how: (text: string) => string, checks: () => Promise<void>): Promise<void> {
  const file = `${place}/${name}`;
  const [text, { atime, mtime }] = [readFileSync(file, "utf8"), statSync(file)];
  writeFileSync(file, how(text));
  try {
    await checks();
  } finally {
    writeFileSync(file, text);
    utimesSync(file, atime, mtime);
  }
}

async function talk(size: Size) {
  const made = await scene({ size });
  await made.page.route(`**/v1/conversations/${id}`, async (route) => {
    const answered = await route.fetch();
    const told = (await answered.json()) as { agent?: object };
    await route.fulfill({ json: { ...told, agent: { ...told.agent, status: "idle", workspace: place } } });
  });
  await made.page.route(`**/v1/conversations/${id}/items?*`, (route) => route.fulfill({ json: { object: "list", data: [...items].reverse(), has_more: false, last_id: items[0]?.id ?? null } }));
  await made.page.goto(`${origin}/work/${id}`);
  const { page } = made;
  const files = page.locator(".made");
  // Each file shows how it looks once it was asked for.
  await files.last().locator("img").waitFor();
  await page.waitForTimeout(600);
  return { ...made, files, look: page.getByRole("dialog"), show: async (name: string) => void (folder && (await picture(page, folder, `look-${size}-${name}`))) };
}

const { page, close, files, look, show } = await talk("desktop");
try {
  // What came of a turn stands under its last words, the newest first. A picture that is all of it is larger.
  await show("1-made");
  assert.deepEqual(await files.first().locator("button").evaluateAll((all) => all.map((one) => one.getAttribute("aria-label"))), ["Look at beach.jpg", "Look at cliffs.jpg", "Look at rooms.csv", "Look at 2 more"]);
  const alone = (await files.last().locator("img").boundingBox())!;
  assert.ok(Math.abs(alone.width - 300) < 1 && Math.abs(alone.height - 300) < 1, `It is ${alone.width} × ${alone.height}.`);
  await files.first().locator("td", { hasText: "Sea view" }).waitFor();

  // A picture grows out of its small one into a look of its own shape, and goes back into it.
  const flies = () => page.waitForFunction(() => document.querySelector(".flying img") !== null);
  const isLarge = page.waitForFunction(() => {
    const [flying, small] = [document.querySelector(".flying img"), document.querySelector(".made img")];
    return flying && small && flying.getBoundingClientRect().width > small.getBoundingClientRect().width * 2;
  });
  await files.first().getByRole("button", { name: "Look at beach.jpg" }).click();
  await isLarge;
  await page.locator(".flying").waitFor({ state: "detached" });
  await page.waitForFunction(() => document.querySelector(".look .file-pane")?.getAnimations().length === 0);
  await show("2-picture");
  const box = (await look.locator(".file-pane").boundingBox())!;
  assert.ok(Math.abs(box.width - 536) < 2 && Math.abs(box.height - 632) < 2, `The look is ${box.width} × ${box.height}.`);

  // The arrow keys lead to the others that came of the same turn, and around.
  const name = look.locator("h2");
  assert.deepEqual([await name.textContent(), await look.locator(".position").textContent()], ["beach.jpg", "1 of 5"]);
  for (const [key, next] of [["ArrowRight", "cliffs.jpg"], ["ArrowRight", "rooms.csv"], ["ArrowRight", "notes.md"], ["ArrowRight", "map.html"], ["ArrowRight", "beach.jpg"], ["ArrowLeft", "map.html"], ["ArrowRight", "beach.jpg"]] as const) {
    await page.keyboard.press(key);
    await look.locator("h2", { hasText: next }).waitFor();
    if (next === "notes.md") (await look.getByText("Book the train").waitFor(), await page.waitForTimeout(700), await show("3-notes"));
  }
  await look.locator(".shown-picture[data-there] img").waitFor();
  const goesBack = flies();
  await page.keyboard.press("Escape");
  await goesBack;
  await look.waitFor({ state: "detached" });
  assert.ok(page.url().endsWith(`/work/${id}`), "The page under it is the same.");
  await page.waitForFunction(() => document.querySelector(".flying") === null);

  // What a link in its words names is a press away too, and has an address of its own.
  const link = page.getByRole("link", { name: "the page" });
  assert.match((await link.getAttribute("href")) ?? "", /\/files\/host\/.*\/trip\/site\?file=map\.html$/);
  await link.click();
  await look.frameLocator("iframe").getByText("2 beaches").waitFor();
  assert.equal(await look.locator(".position").count(), 0, "It stands there alone.");
  // An agent that goes on with it is watched: the next version takes the place of the last one.
  await changed("site/map.html", (text) => text.replace(`"cliffs"]`, `"cliffs", "harbor"]`), async () => {
    await look.frameLocator("iframe").getByText("3 beaches").waitFor({ timeout: 10_000 });
    assert.equal(await look.locator("iframe").count(), 1, "Only the newest is there.");
  });
  await look.frameLocator("iframe").getByText("2 beaches").waitFor({ timeout: 10_000 });
  // A press beside it closes it.
  await page.mouse.click(30, 450);
  await look.waitFor({ state: "detached" });

  // From there it can be given on, to the very work it came of too. It waits in the box under the look.
  await files.first().getByRole("button", { name: "Look at rooms.csv" }).click();
  await look.getByRole("button", { name: "Give to an agent" }).click();
  await page.getByRole("dialog", { name: "Who gets it" }).getByRole("menuitem", { name: s("work.title") }).first().click();
  const waiting = page.locator(".seat:not([inert]) .given-chip", { hasText: "rooms.csv" });
  await waiting.waitFor();
  assert.equal(await page.locator("dialog[open]").count(), 0, "The look went.");
  await waiting.getByRole("button").click();
  await waiting.waitFor({ state: "detached" });

  // The same goes for a step. One whose file is gone says so.
  await page.getByRole("button", { name: /Worked in 6 steps/ }).click();
  await page.getByRole("button", { name: /^Read gone\.txt/ }).click();
  await page.getByText("“gone.txt” isn’t there anymore.").waitFor();
  await page.getByRole("button", { name: /^Made notes\.md/ }).click();
  await look.getByText("Book the train").waitFor();
  await changed("notes.md", (text) => `${text}\n${s("chat.note_this")}\n`, () => look.getByText(s("chat.note_this")).waitFor({ timeout: 10_000 }));
  // From there it leads to the folder that the file is in.
  await look.getByRole("button", { name: "More" }).click();
  await page.getByRole("menuitem", { name: "Show in Files" }).click();
  await page.waitForURL(/\/files\/host\/.*\/trip\?file=notes\.md$/);
  await look.waitFor({ state: "detached" });
  await page.goBack();

  // Beside the lines that changed stands the way to the file as it is now.
  await page.locator(".changes-sign").click();
  await page.getByRole("button", { name: "Look at photos/beach.jpg" }).click();
  await look.locator(".shown-picture[data-there] img").waitFor();
  await page.keyboard.press("Escape");
  await look.waitFor({ state: "detached" });
  assert.ok(page.url().endsWith("/changes"), "Escape closed only the look.");
} finally {
  await close();
}

const phone = await talk("phone");
try {
  // On a phone four stand two by two, and a look is a sheet nearly as high as the screen.
  await phone.files.first().scrollIntoViewIfNeeded();
  await phone.show("1-made");
  const boxes = await phone.files.first().locator(".made-look").evaluateAll((all) => all.map((one) => one.getBoundingClientRect()).map(({ left, top }) => [Math.round(left), Math.round(top)]));
  assert.ok(boxes.length === 4 && boxes[0]?.[0] === boxes[2]?.[0] && boxes[1]?.[0] === boxes[3]?.[0] && boxes[0]?.[1] === boxes[1]?.[1], JSON.stringify(boxes));
  // It comes up from the foot of the screen, whatever in it gets the keys.
  const comes = phone.page.waitForFunction(() => (document.querySelector(".look .file-pane")?.getBoundingClientRect().top ?? 0) > innerHeight / 2);
  await phone.files.first().getByRole("button", { name: "Look at rooms.csv" }).click();
  await comes;
  await phone.look.getByText("Attic, small").waitFor();
  await phone.page.waitForFunction(() => document.querySelector(".look .file-pane")?.getAnimations().length === 0);
  await phone.show("2-table");
  const sheet = (await phone.look.locator(".file-pane").boundingBox())!;
  assert.ok(sheet.width === 374 && sheet.y + sheet.height === 836 && sheet.y <= 20, JSON.stringify(sheet));
  await phone.look.getByRole("button", { name: "Close" }).click();
  await phone.look.waitFor({ state: "detached" });
  // A finger takes a picture to the side for the next one, and pulls the sheet down to be done.
  if (process.env["STARFEN_ENGINE"] !== "webkit") {
    const { drags } = await finger(phone.page);
    await phone.files.first().getByRole("button", { name: "Look at beach.jpg" }).click();
    await phone.look.locator(".shown-picture[data-there] img").waitFor();
    await phone.page.waitForTimeout(800);
    await drags({ x: 330, y: 420 }, { x: 120, y: 420 }, { steps: 6 });
    await phone.look.locator("h2", { hasText: "cliffs.jpg" }).waitFor();
    await phone.page.waitForTimeout(500);
    await drags({ x: 160, y: 40 }, { x: 160, y: 520 }, { then: () => phone.show("3-pulled") });
    await phone.look.waitFor({ state: "detached" });
    // From the words of a file it is pulled down only where they begin.
    await phone.files.first().getByRole("button", { name: "Look at rooms.csv" }).click();
    await phone.look.getByText("Attic, small").waitFor();
    await phone.page.waitForTimeout(800);
    await drags({ x: 160, y: 300 }, { x: 160, y: 760 }, { then: async () => undefined });
    await phone.look.waitFor({ state: "detached" });
  }
} finally {
  await phone.close();
  await owner("DELETE", `/v1/conversations/${id}`);
}
console.log("Looks work.");
