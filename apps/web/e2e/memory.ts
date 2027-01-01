// Checks the Personal Agent's memory: `node e2e/memory.ts [folder]`. The scratch server has to run on
// this computer, with a model that does what it is told about a line, and agents who know something.
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, utimesSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const [folder] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });
const show = async (from: typeof page, name: string) => void (folder && (await picture(from, folder, `memory-${name}`)));

const s = scenario();
type Personal = { conversation: string; memory: { way: string; from: string[] } };
const fen = () => owner<Personal>("GET", "/v1/models/personal");
async function until(what: string, holds: () => boolean | Promise<boolean>): Promise<void> {
  for (let turn = 0; turn < 300; turn++) {
    if (await holds()) return;
    await new Promise((done) => setTimeout(done, 100));
  }
  assert.fail(`It never came to this: ${what}`);
}
const remembers = async (way: string) => {
  await owner("POST", "/v1/models/personal", { settings: { memory: way } });
  await until(`it remembers by ${way}, and took over all it knew`, async () => (await fen()).memory.way === way && (await fen()).memory.from.length === 0);
};

// What it knows: more lines than show at once, a long one, days of notes, and a few topics.
await remembers("timeline");
const { agent } = await owner<{ agent: { instructions: { path: string }[] } }>("GET", `/v1/conversations/${(await fen()).conversation}`);
const user = agent.instructions.find((one) => one.path.endsWith("/USER.md"))?.path ?? "";
const kept = join(dirname(agent.instructions.find((one) => one.path.endsWith("/SOUL.md"))?.path ?? ""), "memory");
assert.ok(user !== "" && kept !== "memory", "It names the files that it has in mind.");
const long = Array.from({ length: 5 }, () => s("owner.about")).join(" ");
const about = [s("owner.does"), s("memory.likes"), s("owner.lives"), s("owner.wants"), s("owner.learned"), long, s("owner.fact"), s("owner.writes")];
const lines = (all: string[]) => all.map((line) => `- ${line}\n`).join("");
const keep = (all: string[]) => {
  writeFileSync(user, `# ${s("owner.name")}\n\n${lines(all)}`);
  // Two files that are written in the same second need times of their own to be told apart.
  utimesSync(user, new Date(), new Date(Date.now() + 1000 * all.length));
};
keep(about);
writeFileSync(join(kept, "timeline", "MEMORY.md"), `# Memory\n\n${lines([s("memory.known"), s("chat.note_this")])}`);
writeFileSync(join(kept, "timeline", "2026-01-05.md"), lines([s("memory.event")]));

const { page, close } = await scene({ size: "desktop" });
try {
  // Its page is a command away in the talk, and so it is in the search over everything.
  const box = page.getByRole("textbox").first();
  await box.fill("/memory");
  await page.keyboard.press("Enter");
  await page.waitForFunction(() => location.pathname.endsWith("/mind/memory"));
  await page.goto(`${origin}/`);
  await page.locator(".composer").first().waitFor();
  await page.keyboard.press("Meta+k");
  await page.getByRole("combobox", { name: "Search, or do something" }).fill("memor");
  await page.getByRole("option", { name: /^Memory/ }).waitFor();
  await page.keyboard.press("Enter");
  await page.waitForFunction(() => location.pathname.endsWith("/mind/memory"));
  const rows = page.locator(".known").first().locator(".known-line");
  const line = (words: string) => page.locator(".known-line").filter({ hasText: words }).first();
  await rows.first().waitFor();
  assert.equal(await rows.count(), 6, "The first lines, and not all of them.");
  await show(page, "1-lines");
  await page.getByRole("button", { name: `Show all ${about.length}` }).click();
  await page.waitForFunction((count) => document.querySelector(".known")?.querySelectorAll(".known-line").length === count, about.length);

  const tall = async () => (await line(s("owner.about")).boundingBox())?.height ?? 0;
  const before = await tall();
  await line(s("owner.about")).locator(".known-row").click();
  await page.waitForTimeout(700);
  assert.ok((await tall()) > before + 20, "A long line opens to all of its words.");
  await line(s("owner.about")).locator(".known-row").click();

  // A line that is changed shows both, until the file says the new one.
  await line(s("memory.likes")).hover();
  await line(s("memory.likes")).getByRole("button", { name: "Edit" }).click();
  await page.getByRole("textbox", { name: "What it should know" }).fill("Likes green tea");
  await show(page, "2-edit");
  await page.keyboard.press("Enter");
  await page.locator('.known-line[data-told="true"] s').waitFor();
  await page.waitForTimeout(500);
  await show(page, "3-told");
  await until("the file says the new line", () => readFileSync(user, "utf8").includes("- Likes green tea\n"));
  await page.locator('.known-line[data-told="true"]').waitFor({ state: "detached" });
  await line("Likes green tea").waitFor();

  // One that is forgotten goes.
  await line(s("owner.fact")).hover();
  await line(s("owner.fact")).getByRole("button", { name: "Forget" }).click();
  await until("the file has the line no more", () => !readFileSync(user, "utf8").includes(s("owner.fact")));
  await line(s("owner.fact")).waitFor({ state: "detached" });
  assert.equal(await rows.count(), about.length - 1);

  // What it knows and what was said, with the word marked. What was said leads to the talk.
  const search = page.getByRole("searchbox");
  await search.fill("balcony");
  await page.locator(".known-line mark").first().waitFor();
  await search.fill("green tea");
  await page.locator(".said-row mark").first().waitFor();
  await page.waitForTimeout(300);
  await show(page, "4-search");
  await page.locator(".said-row").first().click();
  await page.waitForFunction(() => !location.pathname.includes("mind"));
  await page.goBack();
  await search.fill("nobody ever said this");
  await page.getByText("Nothing with “nobody ever said this”.").waitFor();
  await search.fill("");

  // Another way to remember is asked about first, takes over what it knew, and has topics.
  await page.getByRole("button", { name: /^How it remembers/ }).click();
  await page.waitForTimeout(700);
  await page.getByRole("radio", { name: /^Topics/ }).click();
  await page.getByRole("button", { name: "Switch", exact: true }).scrollIntoViewIfNeeded();
  await show(page, "5-ways");
  await page.getByRole("button", { name: "Switch", exact: true }).click();
  await page.locator(".takes-over").waitFor();
  await page.getByRole("button", { name: new RegExp(`^${s("memory.topic")}`) }).click();
  await line(s("memory.known")).waitFor();
  await page.waitForTimeout(700);
  await page.locator(".takes-over").waitFor({ state: "detached", timeout: 30_000 });
  await show(page, "6-topics");

  // What the other agents know: nothing is kept but what the user leaves there.
  keep([s("owner.wants")]);
  await page.getByRole("button", { name: "Read from your agents" }).click();
  await page.locator(".know-sheet .mark-tile").first().waitFor();
  await page.getByRole("button", { name: /^What is read of/ }).first().click();
  await page.locator(".know-kind").first().waitFor();
  await page.waitForTimeout(500);
  await show(page, "7-agents");
  await page.locator(".know-sheet .mark-tile").first().click();
  assert.equal(await page.locator(".know-sheet .mark-tile").first().getAttribute("aria-checked"), "false");
  await page.locator(".know-sheet .mark-tile").first().click();
  await page.getByRole("button", { name: "Get to know me" }).click();
  await page.locator(".know-sheet .own-face").waitFor();
  await page.waitForTimeout(600);
  await show(page, "8-reading");
  const told = page.locator(".told-line textarea");
  await page.getByRole("button", { name: "Add something" }).waitFor({ timeout: 30_000 });
  await page.waitForTimeout(500);
  await show(page, "9-new");
  await told.nth(1).fill(s("owner.told"));
  const gone = await told.nth(2).inputValue();
  await page.getByRole("button", { name: `Take out: ${gone}` }).click();
  await page.getByRole("button", { name: "Add something" }).click();
  await page.keyboard.type(s("owner.learned"));
  await page.getByRole("button", { name: "Keep this" }).click();
  await page.locator(".know-sheet").waitFor({ state: "detached" });
  const now = readFileSync(user, "utf8");
  assert.ok(now.includes(s("owner.told")) && now.includes(s("owner.learned")) && !now.includes(gone), "It keeps what was left there, as it was left.");
  await line(s("owner.learned")).waitFor();

  // Its files are a press away: one is shown over the page, and a folder is opened in Files.
  await page.getByRole("button", { name: /^Its files/ }).click();
  await page.locator(".own-file").filter({ hasText: "USER.md" }).click();
  const look = page.getByRole("dialog", { name: "USER.md" });
  await look.getByText(s("owner.learned")).waitFor();
  await page.keyboard.press("Escape");
  await look.waitFor({ state: "detached" });
  await page.locator(".own-file").filter({ hasText: "memory/timeline/" }).click();
  await page.getByText("2026-01-05.md").first().waitFor();
  await page.goBack();

  // Summing up, and beginning again, which is asked about once.
  await page.getByRole("button", { name: "The conversation" }).click();
  await page.getByRole("button", { name: "Sum it up now" }).click();
  await page.getByText("Summed up.").waitFor({ timeout: 30_000 });
  await page.getByRole("button", { name: "Begin again" }).click();
  await page.getByText("What it knows about you stays.").waitFor();
  await page.getByRole("button", { name: "Begin again" }).click();
  await page.getByText("It begins again.").waitFor({ timeout: 30_000 });
} finally {
  await close();
  await remembers("timeline");
}

keep(about);
const phone = await scene({ size: "phone" });
try {
  await phone.page.goto(`${origin}/mind/memory`);
  const first = phone.page.locator(".known-line").nth(1);
  await first.waitFor();
  await first.locator(".known-row").click();
  await phone.page.waitForTimeout(700);
  await show(phone.page, "10-phone");
  if (process.env["STARFEN_ENGINE"] !== "webkit") assert.ok(await first.getByRole("button", { name: "Forget" }).isVisible(), "A finger finds both under an opened line.");
  await phone.page.getByRole("button", { name: /^How it remembers/ }).click();
  await phone.page.getByRole("button", { name: /^Its files/ }).click();
  await phone.page.waitForTimeout(700);
  await phone.page.getByRole("button", { name: /^How it remembers/ }).scrollIntoViewIfNeeded();
  await show(phone.page, "11-phone-kept");
  const wide = await phone.page.evaluate(() => Math.max(...[...document.querySelectorAll(".kept:not([inert]) *")].filter((one) => !one.closest(".way-picture")).map((one) => one.getBoundingClientRect().right)));
  assert.ok(wide <= 391, `Nothing stands out at the side of a phone: ${wide}`);
} finally {
  await phone.close();
}
console.log("It remembers, corrects, forgets, and gets to know the user.");
