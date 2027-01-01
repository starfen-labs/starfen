// Checks what the Personal Agent knows how to do: `node e2e/skills.ts [folder]`. The scratch server
// has to run on this computer, with a model that writes a skill down when it is told to.
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { scenario } from "../tests/scenario.ts";
import { owner, quiet } from "./owner.ts";
import { origin, picture, scene } from "./scene.ts";

const [folder] = process.argv.slice(2);
if (folder) mkdirSync(folder, { recursive: true });
const show = async (from: typeof page, name: string) => void (folder && (await picture(from, folder, `skills-${name}`)));

const s = scenario();
type Skill = { id: string; name: string };
const all = async (away = false) => (await owner<{ data: Skill[] }>("GET", `/v1/skills?limit=1000${away ? "&put_away=true" : ""}`)).data;
/** Nothing of an earlier check, and nothing of this one after it. */
async function clean(): Promise<void> {
  for (const skill of await all()) await owner("POST", `/v1/skills/${encodeURIComponent(skill.id)}`, { put_away: true });
  for (const skill of await all(true)) await owner("DELETE", `/v1/skills/${encodeURIComponent(skill.id)}`);
}

/** The folder of a skill, as a user has it on a disk. */
const disk = mkdtempSync(join(tmpdir(), "skills-"));
function written(name: string, about: string, more: string[] = []): string {
  const home = join(disk, name);
  mkdirSync(home, { recursive: true });
  writeFileSync(join(home, "SKILL.md"), `---\nname: ${name}\ndescription: ${about}\n---\n\n# How to pack\n\n1. Look at the weather.\n2. Roll the **towels**.\n\n${"- One more thing to take along.\n".repeat(14)}`);
  for (const file of more) writeFileSync(join(home, file), `${s("owner.fact")}\n`);
  writeFileSync(join(home, ".DS_Store"), "hidden");
  return home;
}

await quiet();
await clean();
const { page, close } = await scene({ size: "desktop" });
try {
  await page.goto(`${origin}/`);
  await page.locator(".composer").first().waitFor();
  await page.keyboard.press("Meta+k");
  await page.getByRole("combobox", { name: "Search, or do something" }).fill("skill");
  await page.getByRole("option", { name: /^Skills/ }).waitFor();
  await page.keyboard.press("Enter");
  await page.waitForFunction(() => location.pathname.endsWith("/mind/skills"));
  await page.getByText("None yet.").waitFor();

  // A folder that was chosen is there at once, and open, with all that it says and what else lies in it.
  const files = [s("files.list"), s("files.note"), s("files.plan")];
  const row = (name: string) => page.locator(".fold-row").filter({ hasText: name }).first();
  await page.getByLabel("The folder of a skill").setInputFiles(written("packing", "How to pack for a few days at the sea", files));
  await row("packing").waitFor();
  await row("packing").locator(".skill-words").getByText("Look at the weather.").waitFor();
  await page.waitForTimeout(700);
  const facts = await row("packing").locator(".skill-facts").innerText();
  assert.ok(files.every((file) => facts.includes(file)) && !facts.includes("DS_Store"), facts);
  assert.match(facts, /^No use noted yet\./);
  await show(page, "1-added");

  // Two more, dropped as one would drop folders and zips: here each is a file with the folders it lies in.
  await page.getByLabel("The folder of a skill").setInputFiles(written("tea", "How to make tea the way they like it"));
  await row("tea").waitFor();
  await page.waitForFunction(() => document.querySelectorAll('.fold-row[data-open="true"]').length === 1);
  assert.equal(await row("packing").getAttribute("data-open"), "false", "One is open at a time.");

  // What no skill is says why, in the server's words.
  await page.getByLabel("The zip or the SKILL.md of a skill").setInputFiles({ name: s("files.plan"), mimeType: "text/plain", buffer: Buffer.from("x") });
  await page.locator(".note.wrong").waitFor();

  // The agent writes one down itself, once the user said yes. All of it can be read before that.
  await owner("POST", "/v1/models/personal", { settings: { scopes: { skills: { on: true, level: "ask", always: null } } } });
  await page.goto(`${origin}/`);
  await page.getByRole("textbox").first().fill("Please write a skill for the beach.");
  await page.keyboard.press("Enter");
  await page.locator(".card-words").getByText("Roll the towels.").waitFor({ timeout: 30_000 });
  await page.waitForTimeout(600);
  await show(page, "2-asks");
  await page.locator(".card.asks").getByRole("button", { name: "Write it down" }).click();
  await page.waitForFunction(() => !document.querySelector(".card.asks"));
  await page.goto(`${origin}/mind/skills`);
  await row("beach-day").waitFor({ timeout: 30_000 });
  await row("beach-day").getByRole("button").first().click();
  await row("beach-day").getByText("wrote this.").waitFor();

  // It is put away at once, and comes back as it was.
  await page.waitForTimeout(700);
  await row("beach-day").getByRole("button", { name: "Put away" }).click();
  await page.getByRole("heading", { name: "Put away" }).waitFor();
  await row("beach-day").getByText(/^Put away just now/).waitFor();
  assert.deepEqual((await all(true)).map((one) => one.name), ["beach-day"]);
  await page.waitForTimeout(700);
  await show(page, "3-away");
  await row("beach-day").getByRole("button").first().click();
  await row("beach-day").getByRole("button", { name: "Bring back" }).click();
  await page.getByRole("heading", { name: "Put away" }).waitFor({ state: "detached" });
  await row("beach-day").waitFor();
  assert.deepEqual(await page.locator(".known").first().locator(".title").allTextContents(), ["beach-day", "packing", "tea"], "They stand by name.");

  // Put away two, and delete both for good, which is asked about once.
  for (const name of ["packing", "tea"]) {
    await row(name).getByRole("button").first().click();
    await row(name).getByRole("button", { name: "Put away" }).click();
    await row(name).getByText(/^Put away just now/).waitFor();
  }
  await page.getByRole("button", { name: "Delete all" }).click();
  await page.getByText("Both are gone for good then.").waitFor();
  await page.getByRole("button", { name: "Delete all" }).click();
  await page.getByRole("heading", { name: "Put away" }).waitFor({ state: "detached" });
  // They go from the page at once, and from the computer right after that.
  for (let turn = 0; turn < 50 && (await all(true)).length > 0; turn++) await page.waitForTimeout(50);
  assert.deepEqual(await all(true), []);

  // Whether it asks first is set in Limits, and the link opens that very row.
  await page.locator(".foot-words").getByRole("link", { name: "Limits" }).click();
  await page.waitForFunction(() => document.querySelector('.fold-row[data-open="true"] .title')?.textContent === "Skills");
} finally {
  await close();
  await clean();
}

await owner("GET", "/v1/skills");
const phone = await scene({ size: "phone", sky: "day" });
try {
  await phone.page.goto(`${origin}/mind/skills`);
  await phone.page.getByLabel("The folder of a skill").setInputFiles(written("packing", "How to pack for a few days at the sea", [s("files.list")]));
  await phone.page.locator(".skill-words").waitFor();
  await phone.page.waitForTimeout(700);
  await show(phone.page, "4-phone");
  const wide = await phone.page.evaluate(() => Math.max(...[...document.querySelectorAll(".kept:not([inert]) *")].filter((one) => !one.closest(".skill-words")).map((one) => one.getBoundingClientRect().right)));
  assert.ok(wide <= 391, `Nothing stands out at the side of a phone: ${wide}`);
} finally {
  await phone.close();
  await clean();
  rmSync(disk, { recursive: true, force: true });
}
console.log("It learns, puts away, brings back, and deletes.");
