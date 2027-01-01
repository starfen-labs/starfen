// Checks the Personal Agent's own computer: `node e2e/computer.ts [folder]`. The scratch server needs
// the stand-in for Lima beside its program, so that the computer is only a folder.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import type { BrowserContext, Page } from "playwright";

import { scenario } from "../tests/scenario.ts";
import { farScreen, type Desktop } from "./farscreen.ts";
import { finger } from "./finger.ts";
import { owner, quiet } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const [folder] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });
const s = scenario();
type Told = { id: string; name: string; status: string; controlled_by: string; request: string | null; size: { cpus: number }; folders: { path: string; writable: boolean }[] };
const own = async () => (await owner<{ computer: string | null }>("GET", "/v1/models/personal")).computer;
const told = async () => await owner<Told>("GET", `/v1/computers/${await own()}`);

/** What the far screen shows: a page about the sea, drawn by the browser itself. */
async function drawn(context: BrowserContext): Promise<Desktop> {
  const [width, height] = [1280, 800];
  const page = await context.newPage();
  await page.setViewportSize({ width, height });
  await page.setContent(`<body style="margin:0;height:100vh;background:linear-gradient(160deg,#27406b,#0d2238 60%,#3f6f73);font:16px system-ui;color:#16202c">
    <main style="position:absolute;inset:44px 70px 60px;background:#fbfaf6;border-radius:10px;overflow:hidden;box-shadow:0 30px 80px #0008">
    <p style="margin:0;padding:12px 18px;background:#e7e9ee;font-size:14px">${s("page.url")}</p>
    <h1 style="margin:40px 56px 8px;font-size:44px">${s("page.title")}</h1><p style="margin:0 56px;font-size:20px">${s("choice.question")}</p></main></body>`);
  const jpeg = await page.screenshot({ type: "jpeg", quality: 88, scale: "css" });
  const pixels = await page.evaluate(async (from) => {
    const picture = await createImageBitmap(await (await fetch(from)).blob());
    const canvas = new OffscreenCanvas(picture.width, picture.height).getContext("2d") as OffscreenCanvasRenderingContext2D;
    canvas.drawImage(picture, 0, 0);
    const { data } = canvas.getImageData(0, 0, picture.width, picture.height);
    let text = "";
    for (let at = 0; at < data.length; at += 0x8000) text += String.fromCharCode(...data.subarray(at, at + 0x8000));
    return btoa(text);
  }, `data:image/jpeg;base64,${jpeg.toString("base64")}`);
  await page.close();
  return { width, height, jpeg, pixels: Buffer.from(pixels, "base64") };
}

// Every run begins without one, and with the size that a new one has on its own.
await quiet();
const before = await own();
if (before) await owner("DELETE", `/v1/computers/${before}`);
await owner("POST", "/v1/models/personal", { settings: { scopes: { computer: { on: true } } } });
await owner("POST", "/v1/machine", { computers: { size: { cpus: 4, memory_gb: 4, disk_gb: 40 } } });

const { page, context, close } = await scene({ size: "desktop" });
const show = async (on: Page, name: string) => void (folder && (await on.waitForTimeout(700), await picture(on, folder, `computer-${name}`)));
const far = await farScreen(join(dirname(process.env["STARFEN_SOCKET"] ?? ""), "computers", "screen.sock"), await drawn(context));
/** What it was told, once that is what was wanted. */
async function hears(wanted: (string | RegExp)[], why: string): Promise<void> {
  const all: string[] = [];
  for (let tries = 0; tries < 40; tries += 1) {
    all.push(...far.did());
    if (wanted.every((one) => all.some((told) => (typeof one === "string" ? one === told : one.test(told))))) return;
    await new Promise((done) => setTimeout(done, 100));
  }
  assert.fail(`${why} Wanted ${wanted.join(", ")}, and heard ${all.join(", ")}.`);
}

/** A press there. Safari tells a page only whole pixels of where it was, and one here is up to two there. */
const press = (button: 0 | 1, x: number, y: number) => new RegExp(`^mouse ${button} at ${x} (${[-2, -1, 0, 1, 2].map((by) => y + by).join("|")})$`);

/** The next press of the button there. */
async function tapped(): Promise<string[]> {
  for (let tries = 0; tries < 20; tries += 1) {
    const all = far.did().filter((one) => one.startsWith("mouse 1"));
    if (all.length > 0) return all;
    await new Promise((done) => setTimeout(done, 100));
  }
  return [];
}

/** Two fingers around the middle of something go apart until they are so many times as far. */
async function pinch(on: Page, { x, y, width, height }: { x: number; y: number; width: number; height: number }, times: number): Promise<void> {
  await on.locator(".stage canvas:not(.still)").evaluate(
    (canvas, { midX, midY, times }) => {
      const tell = (name: string, pointerId: number, clientX: number) => canvas.dispatchEvent(new PointerEvent(name, { pointerId, pointerType: "touch", clientX, clientY: midY, bubbles: true, cancelable: true }));
      canvas.setPointerCapture = () => undefined;
      for (const [id, side] of [[91, -1], [92, 1]] as const) tell("pointerdown", id, midX + side * 30);
      for (let step = 1; step <= 10; step += 1) for (const [id, side] of [[91, -1], [92, 1]] as const) tell("pointermove", id, midX + side * 30 * (1 + ((times - 1) * step) / 10));
      for (const id of [91, 92]) tell("pointerup", id, midX);
    },
    { midX: x + width / 2, midY: y + height / 2, times },
  );
}

/** How many things keep the screen of this device on. No browser of a check has one, so it only counts. */
const awake = () => page.evaluate(() => (window as { awake?: number }).awake ?? 0);
await page.addInitScript(() => {
  const counts = window as { awake?: number };
  const lock = () => ((counts.awake = (counts.awake ?? 0) + 1), Promise.resolve({ release: () => Promise.resolve(void (counts.awake! -= 1)) }));
  Object.defineProperty(navigator, "wakeLock", { value: { request: lock } });
});

try {
  // It has none. The user chooses how large one is, and has it made.
  await page.goto(`${origin}/computer`);
  await page.getByRole("heading", { name: "No computer of its own yet" }).waitFor();
  await page.getByRole("button", { name: /^Your own/ }).click();
  await page.getByRole("slider", { name: "Cores" }).fill("2");
  await show(page, "1-none");
  assert.match((await page.getByRole("button", { name: /^Your own/ }).innerText()).replace(/\s+/g, " "), /3 cores, 4 GB/);
  await page.getByRole("button", { name: /^Light/ }).click();
  await page.getByRole("button", { name: "Set it up" }).click();
  await page.locator(".power-look").waitFor();
  await show(page, "2-making");
  const stage = page.locator(".stage");
  await page.locator('.stage[data-live="true"]').waitFor({ timeout: 60_000 });
  assert.equal((await told()).size.cpus, 2, "It is as large as the user chose.");
  await show(page, "3-screen");
  assert.equal(await awake(), 1, "Whoever looks at it doesn't touch anything, and this screen stays on.");
  await page.getByRole("link", { name: "Plans" }).click();
  await page.waitForFunction(() => (window as { awake?: number }).awake === 0);
  await page.locator("[data-leaves] .stage").waitFor({ state: "detached" });
  await page.getByRole("link", { name: "Its computer" }).click();
  await page.locator('.stage[data-live="true"]').waitFor();

  // A click takes over, and is no click there. Then the mouse and the keys are the user's.
  await stage.hover();
  await stage.click();
  await page.getByText("You have the pointer.").waitFor();
  await page.locator('.stage[data-mine="true"]').waitFor();
  assert.deepEqual(far.did().filter((one) => one.startsWith("mouse 1")), [], "Taking over clicks nothing.");
  const box = await stage.boundingBox();
  assert.ok(box);
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 4);
  await hears([press(1, 640, 200), press(0, 640, 200)], "A click arrives where it was.");
  await page.keyboard.type("sea");
  await hears(["key 73", "key 65", "key 61"], "Letters are keys.");
  await page.keyboard.press("Escape");
  await page.keyboard.press("ArrowLeft");
  await hears(["key ff1b", "key ff51"], "Escape is a key of that computer now.");
  await page.keyboard.press("ControlOrMeta+a");
  await hears(["key ffe3", "key 61"], "⌘A is Control and A there.");
  await page.keyboard.insertText("é");
  await hears(["key ffe1", "key ff63"], "What no key writes is copied there, and put in with Shift and Insert.");
  await page.mouse.wheel(0, 160);
  await hears([/^mouse 16 at 640 20\d$/], "A page rolls there.");
  await show(page, "4-mine");
  await page.keyboard.press("ControlOrMeta+.");
  await page.locator('.stage[data-mine="false"]').waitFor();
  far.did();
  await page.keyboard.type("x");
  await page.waitForTimeout(300);
  assert.deepEqual(far.did(), [], "In the agent's turn nothing goes there.");

  // How it is set: its size, what it sees, its copies, its name.
  await page.getByRole("button", { name: "Settings of this computer" }).click();
  const sheet = page.getByRole("dialog", { name: /^Settings of/ });
  await sheet.getByRole("button", { name: /^Large/ }).click();
  await show(page, "5-size");
  await sheet.getByRole("button", { name: "Folders" }).click();
  await sheet.getByRole("button", { name: /^What it may do there/ }).first().click();
  await page.getByRole("menuitemcheckbox", { name: "Can change" }).click();
  await show(page, "6-folders");
  await sheet.getByRole("button", { name: "Copies" }).click();
  await sheet.getByText("There is none yet").waitFor();
  await show(page, "7-copies");
  await sheet.getByRole("button", { name: "System" }).click();
  await sheet.getByRole("textbox", { name: "Its name" }).fill(s("service.name"));
  await sheet.getByRole("textbox", { name: "Its name" }).press("Enter");
  await show(page, "8-system");
  await page.getByRole("button", { name: "Close" }).click();
  await page.getByRole("heading", { name: s("service.name") }).waitFor();
  const now = await told();
  assert.deepEqual([now.name, now.size.cpus, now.folders[0]?.writable], [s("service.name"), 6, true]);

  // In the talk, a drop of glass leads to the screen, and a key does. A photo of the screen shows as well.
  far.sendsPhotos(true);
  await page.getByRole("link", { name: "Today" }).click();
  await page.waitForTimeout(700);
  assert.equal(far.lines(), 0, "Nobody looks, so no line is open.");
  await page.locator(".drop").hover();
  await show(page, "9-drop");
  await page.locator(".drop").click();
  const screen = page.getByRole("dialog", { name: /^The screen of/ });
  await screen.locator('.stage[data-live="true"]').waitFor();
  await show(page, "10-sheet");
  await page.keyboard.press("Escape");
  await screen.waitFor({ state: "detached" });
  await page.locator(".talk").first().click({ position: { x: 5, y: 5 } }).catch(() => undefined);
  await page.keyboard.press("t");
  await screen.locator('.stage[data-mine="true"][data-live="true"]').waitFor();
  await page.keyboard.press("Escape");
  await hears(["key ff1b"], "Escape doesn't close it while the pointer is the user's.");
  await screen.getByText("You have the pointer.").waitFor();
  await show(page, "11-sheet-mine");
  await screen.getByRole("button", { name: "Fill the screen" }).click();
  await page.waitForTimeout(500);
  await show(page, "12-whole");
  await screen.getByRole("button", { name: "Smaller" }).click();
  await screen.getByRole("button", { name: "Give it back" }).click();
  await screen.locator('.stage[data-mine="false"]').waitFor();
  await screen.getByRole("button", { name: "Close" }).click();

  // While the agent is at it, the talk says so. Then it asks the user in, and a card leads there.
  const say = async (words: string) => {
    await page.locator("textarea.composer-field, .composer textarea").first().fill(words);
    await page.keyboard.press("Enter");
  };
  // The stand-in is done with it in a few frames, so the page itself looks out for that.
  const used = page.waitForFunction(() => document.querySelector(".drop.violet") && document.querySelector("button.working"));
  await say("Scroll down there");
  await used;
  await page.locator(".drop.violet").waitFor({ state: "detached", timeout: 30_000 });
  await say("Sign in for me");
  await page.locator(".drop.ember").waitFor();
  await show(page, "12c-asks");
  await page.getByRole("button", { name: "Go to its computer" }).click();
  await screen.locator('.stage[data-mine="true"][data-live="true"]').waitFor();
  assert.equal((await told()).controlled_by, "user");
  await screen.getByText((await told()).request ?? "").waitFor();
  await show(page, "12d-asks-there");
  await screen.getByRole("button", { name: "I’m done" }).click();
  await screen.getByRole("button", { name: "Close" }).click();
  await page.getByText("Go to its computer").waitFor({ state: "detached" });

  // A phone that is only at hand while the user is at another device leaves the screen as it is.
  const phone = await scene({ size: "phone" });
  const { drags } = await finger(phone.page);
  const turn = async (by: "agent" | "user") => void (await owner("POST", `/v1/computers/${await own()}/control`, { by }));
  await phone.page.goto(`${origin}/computer`);
  await phone.page.locator('.stage[data-live="true"]').waitFor();
  await show(phone.page, "13-phone");
  far.did();
  await turn("user");
  await phone.page.getByText("Tap to go on there").waitFor();
  await turn("agent");
  await phone.page.getByText("Tap to take over").waitFor();
  assert.deepEqual(far.did(), []);

  // Once it is used there, the screen has the shape of the phone, and nearly all of the room.
  await phone.page.getByRole("button", { name: "Your turn" }).tap();
  const mine = phone.page.locator('.screen-panel .stage[data-mine="true"][data-live="true"]');
  await mine.waitFor();
  await hears([/^1000 by 1[789]\d\d$/], "It has the shape of the phone.");
  // Its frame glides to that.
  await phone.page.waitForTimeout(1300);
  const small = await mine.boundingBox();
  assert.ok(small && small.height > 700, `It has the room: ${JSON.stringify(small)}`);
  await phone.page.touchscreen.tap(small.x + small.width / 2, small.y + small.height / 4);
  const middle = Math.floor((1000 / small.width) * (small.height / 4));
  await hears([press(1, 500, middle), press(0, 500, middle)], "A tap clicks.");
  await phone.page.getByRole("button", { name: "Esc", exact: true }).tap();
  await hears(["key ff1b"], "A key that a phone has none for.");
  await phone.page.getByRole("button", { name: "Ctrl" }).tap();
  await phone.page.getByRole("button", { name: "Tab" }).tap();
  await phone.page.getByRole("button", { name: "Tab" }).tap();
  await hears(["key ffe3", "key ff09", "key ff09"], "One that is held goes with the next key.");
  assert.deepEqual(await phone.page.getByRole("button", { name: "Ctrl" }).getAttribute("aria-pressed"), "false");
  await show(phone.page, "14-phone-mine");

  // As a trackpad, a finger moves the pointer from where it was, and a tap clicks wherever that is.
  await phone.page.getByRole("button", { name: "Trackpad" }).tap();
  far.did();
  await drags({ x: 60, y: 600 }, { x: 60, y: 660 });
  const [there = ""] = far.did().filter((one) => one.startsWith("mouse 0")).slice(-1);
  const [, x, y] = /at (\d+) (\d+)$/.exec(there) ?? [];
  assert.ok(Number(x) === 500 && Number(y) > middle + 60 && Number(y) < middle + 480, `The pointer went along: ${there}.`);
  await phone.page.touchscreen.tap(300, 200);
  await hears([`mouse 1 at ${x} ${y}`, `mouse 0 at ${x} ${y}`], "It clicks where the pointer is.");
  await show(phone.page, "14b-phone-pad");
  await phone.page.getByRole("button", { name: "Trackpad" }).tap();

  // Two fingers look closer, and then one points at what is there.
  await pinch(phone.page, small, 2);
  await phone.page.waitForTimeout(200);
  far.did();
  await phone.page.touchscreen.tap(small.x + small.width / 2 + 40, small.y + small.height / 2);
  const [closer = ""] = far.did().filter((one) => one.startsWith("mouse 1")).concat(await tapped());
  const [, at = 0] = /at (\d+) /.exec(closer) ?? [];
  assert.ok(Number(at) > 500 && Number(at) < 500 + 40 * (1000 / small.width) * 0.75, `It points closer: ${closer}.`);

  // Turned on its side, so is the screen there. Given back, it is as the agent knows it.
  await phone.page.setViewportSize({ width: 844, height: 390 });
  await hears([/^1[3-9]\d\d by 960$/], "It lies as the phone does.");
  await phone.page.waitForTimeout(700);
  await show(phone.page, "15-phone-wide");
  assert.ok(((await mine.boundingBox())?.height ?? 0) > 300);
  await phone.page.setViewportSize({ width: 390, height: 844 });
  await hears([/^1000 by 1[789]\d\d$/], "It stands again.");
  await phone.page.getByRole("dialog").getByRole("button", { name: "Give it back" }).tap();
  await mine.waitFor({ state: "detached" });
  await hears(["1280 by 800"], "It is as it was.");
  await phone.page.locator('.computer-page .stage[data-mine="false"][data-live="true"]').waitFor();
  await phone.close();

  // Off and on again, and gone.
  await page.goto(`${origin}/computer`);
  await page.getByRole("button", { name: "Turn it off" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Turn off", exact: true }).click();
  await page.getByRole("button", { name: /^Turn on/ }).waitFor({ timeout: 30_000 });
  await show(page, "16-off");
  await page.getByRole("button", { name: "Settings of this computer" }).click();
  await sheet.getByRole("button", { name: "System" }).click();
  await sheet.getByRole("button", { name: "Delete…" }).click();
  await sheet.getByRole("button", { name: "Delete", exact: true }).click();
  await page.getByRole("heading", { name: "No computer of its own yet" }).waitFor();
  assert.equal(await own(), null);
  console.log("Its computer works.");
} finally {
  await far.close();
  await close();
}
