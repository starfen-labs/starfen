// Checks the Files place, where the shared folder has the trip in it: what is made, renamed, ordered,
// shown and deleted, and where no folder is shared yet. `node e2e/files.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";

import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });

const { page, close } = await scene({ size: "desktop" });
const row = (name: string) => page.locator(`.file-row[data-name="${name}"]`);
const names = () => page.locator(".file-row").evaluateAll((rows) => rows.map((one) => (one as HTMLElement).dataset["name"]));
const said = (words: string) => page.locator(".note", { hasText: words }).waitFor();

/** A sound that rises and falls, for so many seconds. */
function hum(seconds: number): Buffer {
  const rate = 8000;
  const wav = Buffer.alloc(44 + rate * seconds * 2);
  wav.write("RIFF", 0);
  wav.writeUInt32LE(wav.length - 8, 4);
  wav.write("WAVEfmt ", 8);
  wav.writeUInt32LE(16, 16);
  wav.writeUInt16LE(1, 20);
  wav.writeUInt16LE(1, 22);
  wav.writeUInt32LE(rate, 24);
  wav.writeUInt32LE(rate * 2, 28);
  wav.writeUInt16LE(2, 32);
  wav.writeUInt16LE(16, 34);
  wav.write("data", 36);
  wav.writeUInt32LE(rate * seconds * 2, 40);
  for (let at = 0; at < rate * seconds; at += 1) wav.writeInt16LE(Math.round(9000 * Math.sin(at / 2100) * Math.sin(at / 3)), 44 + at * 2);
  return wav;
}

async function remove(name: string): Promise<void> {
  await row(name).hover();
  await page.getByRole("button", { name: `More about ${name}` }).click();
  await page.getByRole("menuitem", { name: "Delete" }).click();
  await page.getByRole("button", { name: "Delete", exact: true }).click();
  await row(name).waitFor({ state: "detached" });
}

try {
  await page.goto(`${origin}/files/shared/trip`);
  await row("plan.txt").waitFor();
  // What a run left behind that broke off.
  for (const left of await names()) if (left && /^new\b/i.test(left)) await remove(left);
  assert.deepEqual((await names()).slice(0, 2), ["photos", "site"], "Folders come first.");

  // A file that is added shows at once, and one of the same name gets a number.
  const chooser = page.getByLabel("Files to add to trip");
  await chooser.setInputFiles({ name: "new.txt", mimeType: "text/plain", buffer: Buffer.from("new\n") });
  await row("new.txt").waitFor();
  await said("Added “new.txt”");
  await chooser.setInputFiles({ name: "new.txt", mimeType: "text/plain", buffer: Buffer.from("newer\n") });
  await row("new 2.txt").waitFor();

  // Renaming, and the way back.
  await row("new 2.txt").locator("a").focus();
  await page.keyboard.press("F2");
  const field = page.getByRole("textbox", { name: "Name" });
  assert.equal(await field.inputValue(), "new 2.txt");
  await field.fill("moved.txt");
  await page.keyboard.press("Enter");
  await row("moved.txt").waitFor();
  await page.locator(".note", { hasText: "Renamed to “moved.txt”" }).getByRole("button", { name: "Undo" }).click();
  await row("new 2.txt").waitFor();
  assert.equal(await row("moved.txt").count(), 0);

  // A name that is taken is refused in words, and nothing is lost.
  await row("new 2.txt").locator("a").focus();
  await page.keyboard.press("F2");
  await field.fill("plan.txt");
  await page.keyboard.press("Enter");
  await page.getByRole("alert").waitFor();
  assert.match((await page.getByRole("alert").textContent()) ?? "", /is there already/);
  await page.getByRole("button", { name: "Cancel" }).click();

  // A new folder, and what was made goes again.
  await page.getByRole("button", { name: "New folder" }).click();
  assert.equal(await field.inputValue(), "New folder");
  await page.keyboard.press("Enter");
  await row("New folder").waitFor();
  if (folder) await picture(page, folder, "files-1-list");
  await remove("New folder");
  await remove("new 2.txt");
  await remove("new.txt");

  // The order: by size the largest file is the first of the files.
  await page.getByRole("button", { name: "How it is ordered" }).click();
  await page.getByRole("menuitemcheckbox", { name: "Size" }).click();
  assert.deepEqual(await names(), ["photos", "site", "notes.md", "plan.txt", "rooms.csv"]);
  await page.getByRole("button", { name: "How it is ordered" }).click();
  await page.getByRole("menuitemcheckbox", { name: "Name" }).click();

  // As pictures, and as a list again.
  await page.getByRole("button", { name: "Show it as pictures" }).click();
  await page.locator(".file-tiles").waitFor();
  if (folder) await picture(page, folder, "files-2-tiles");
  await page.getByRole("button", { name: "Show it as a list" }).click();

  // A file is shown as it is meant, and Escape leads back.
  await row("notes.md").locator("a").click();
  await page.locator(".file-pane").getByRole("heading", { name: "Notes", exact: true }).waitFor();
  assert.equal(new URL(page.url()).searchParams.get("file"), "notes.md");
  // On paper there is only the file, by day and as long as it is.
  await page.emulateMedia({ media: "print" });
  await page.evaluate(() => dispatchEvent(new Event("beforeprint")));
  const paper = await page.evaluate(() => {
    const at = (what: string) => document.querySelector<HTMLElement>(what)!;
    const [bar, pane] = [at(".bar"), at(".pane-body")];
    return { bar: bar.offsetHeight, sky: document.documentElement.dataset["sky"], isWhole: pane.scrollHeight <= pane.offsetHeight + 1, scrolls: getComputedStyle(pane).overflowY };
  });
  assert.deepEqual(paper, { bar: 0, sky: "day", isWhole: true, scrolls: "visible" });
  await page.evaluate(() => dispatchEvent(new Event("afterprint")));
  await page.emulateMedia({ media: null });
  assert.equal(await page.evaluate(() => document.documentElement.dataset["sky"]), process.env["STARFEN_SKY"] ?? "night");
  await page.getByRole("button", { name: "How it is written" }).click();
  await page.locator(".file-pane .code-lines").waitFor();
  await page.keyboard.press("Escape");
  await page.locator(".file-pane").waitFor({ state: "detached" });
  assert.equal(new URL(page.url()).searchParams.get("file"), null);

  // A table in plain letters is a table, and a page runs in a frame of its own.
  await row("rooms.csv").locator("a").click();
  await page.locator(".shown-sheet td", { hasText: "Attic, small" }).waitFor();
  await page.goto(`${origin}/files/shared/trip/site?file=map.html`);
  await page.frameLocator(".shown-frame").getByText("2 beaches").waitFor();
  if (folder) await picture(page, folder, "files-3-page");

  // A sound is drawn as loud as it is, plays from where it was pressed, and is quiet once nobody sees it.
  await page.goto(`${origin}/files/shared/trip`);
  await chooser.setInputFiles({ name: "new.wav", mimeType: "audio/wav", buffer: hum(4) });
  await row("new.wav").locator("a").click();
  const sound = page.locator(".shown-sound");
  await page.waitForFunction(() => new Set([...document.querySelectorAll<HTMLElement>(".sound-bars i")].map((one) => one.style.getPropertyValue("--loud"))).size > 8);
  await sound.locator("input").click({ position: { x: 159, y: 40 } });
  await sound.getByRole("button", { name: "Play" }).click();
  await sound.getByRole("button", { name: "Pause" }).waitFor();
  await page.waitForFunction(() => document.querySelector("audio")!.currentTime > 2.2);
  assert.match((await sound.locator(".sound-foot").textContent()) ?? "", /^0:020:04$/);
  if (folder) await picture(page, folder, "files-5-sound");
  await page.getByRole("link", { name: /^Work/ }).click();
  await page.waitForFunction(() => document.querySelector("audio")!.paused);
  await page.goBack();
  await remove("new.wav");

  // On a phone the file takes the page, and leads back to its folder.
  const phone = await scene({ size: "phone" });
  await phone.page.goto(`${origin}/files/shared/trip/photos?file=beach.jpg`);
  await phone.page.locator(".shown-picture[data-there] img").waitFor();
  if (folder) await picture(phone.page, folder, "files-4-phone");
  // The next one takes its place while the pane stays, and the last one goes from where it stood.
  const steps = await phone.page.evaluate(async () => {
    const pane = document.querySelector(".file-pane");
    const picture = () => document.querySelector(".shown-picture")!.getBoundingClientRect();
    const before = picture();
    (document.querySelector("[aria-label='The next one']") as HTMLElement).click();
    await new Promise((next) => requestAnimationFrame(next));
    const copy = document.querySelector(".leaving .shown-picture")!.getBoundingClientRect();
    return { stays: document.querySelector(".file-pane") === pane, isThere: Math.abs(copy.top - before.top) + Math.abs(copy.height - before.height) + Math.abs(copy.left - before.left) };
  });
  assert.ok(steps.stays && steps.isThere < 2, JSON.stringify(steps));
  await phone.page.getByRole("heading", { name: "cliffs.jpg" }).waitFor();
  await phone.page.getByText("2 of 3").waitFor();
  await phone.page.getByRole("button", { name: "Back to photos" }).click();
  await phone.page.locator('.file-row[data-name="beach.jpg"]').waitFor();
  await phone.page.locator(".file-pane").waitFor({ state: "detached" });
  // As pictures, folders and files stand alike: the name is under the picture, and nothing lies on that.
  await phone.page.goto(`${origin}/files/shared/trip`);
  await phone.page.getByRole("button", { name: "Show it as pictures" }).click();
  await phone.page.locator(".file-tiles").waitFor();
  await phone.page.waitForTimeout(700);
  const tiles = await phone.page.locator(".file-row").evaluateAll((rows) =>
    rows.map((row) => {
      const [picture, name, when] = [".thumb", ".name", ".when"].map((part) => row.querySelector(part)!.getBoundingClientRect()) as [DOMRect, DOMRect, DOMRect];
      const isWhole = picture.width > row.clientWidth * 0.8 && Math.abs(picture.width - picture.height) < 1;
      return isWhole && name.top >= picture.bottom && when.top >= name.bottom && getComputedStyle(row.querySelector(".more")!).opacity === "0";
    }),
  );
  assert.deepEqual(tiles, Array(5).fill(true));
  if (folder) await picture(phone.page, folder, "files-7-phone-tiles");
  await phone.close();

  // The address that a file has at the server leads to the file in its folder.
  await page.goto(`${origin}/shared/trip/plan.txt`);
  await page.waitForURL(`${origin}/files/shared/trip?file=plan.txt`);
  await page.locator(".file-pane").getByRole("heading", { name: "plan.txt" }).waitFor();

  // The shared folder itself takes files too. Without one, or if it is gone, another is chosen right here.
  await page.goto(`${origin}/files/shared`);
  await row("trip").waitFor();
  await page.getByRole("button", { name: "New folder" }).waitFor();
  const { shared } = await owner<{ shared: string }>("GET", "/v1/machine");
  try {
    await owner("POST", "/v1/machine", { shared: null });
    await page.getByRole("heading", { name: "No shared folder yet" }).waitFor();
    if (folder) await picture(page, folder, "files-6-unshared");
    await page.getByRole("button", { name: "Choose a folder…" }).click();
    await page.getByRole("dialog", { name: "Shared folder" }).getByRole("button", { name: "Share this one" }).waitFor();
    await page.keyboard.press("Escape");
  } finally {
    await owner("POST", "/v1/machine", { shared });
  }
  await row("trip").waitFor();
  console.log("Files work.");
} finally {
  await close();
}
