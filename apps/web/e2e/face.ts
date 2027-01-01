// Checks how the Personal Agent looks: the picture that it drew of itself, in the mood that it is in, and that nothing
// moves which doesn't have to. A stand-in answers, and here it looks like a light: `node e2e/face.ts`.
import assert from "node:assert/strict";

import type { State } from "../src/api/wire.ts";
import { owner, quiet } from "./owner.ts";
import { origin, scene } from "./scene.ts";

const colours = { resting: "#0000ff", thinking: "#ff0000", talking: "#ff0000", happy: "#00ff00" };
const light = `<svg class="" viewBox="0 0 10 10"><style>@keyframes fills { from { transform: scale(0.5) } } rect { fill: ${colours.resting}; animation: fills 1s infinite alternate; transform-origin: center } svg.thinking rect, svg.talking rect { fill: ${colours.thinking} } svg.happy rect { fill: ${colours.happy} }</style><rect width="10" height="10"/></svg>`;

const { page, close } = await scene({ size: "desktop" });
const tab = page.locator(".bar .face.living canvas").last();
/** The colour in its middle, and how much of it is coloured. */
const look = () =>
  tab.evaluate((canvas) => {
    const { width, height } = canvas as HTMLCanvasElement;
    const dots = (canvas as HTMLCanvasElement).getContext("2d")!.getImageData(0, 0, width, height).data;
    const middle = 4 * (Math.floor(height / 2) * width + Math.floor(width / 2));
    const colour = `#${[0, 1, 2].map((at) => (dots[middle + at] ?? 0).toString(16).padStart(2, "0")).join("")}`;
    return { colour, covers: dots.filter((dot, at) => at % 4 === 3 && dot > 127).length };
  });
const turns = async (to: string) => {
  for (let tries = 0; tries < 120; tries += 1) {
    if ((await look().catch(() => undefined))?.colour === to) return;
    await page.waitForTimeout(60);
  }
  assert.fail(`It never looked like ${to}, but like ${(await look()).colour}.`);
};
/** How much of it is coloured at ten moments of a second. */
const moments = async () => {
  const all = new Set<number>();
  for (let at = 0; at < 10; at += 1) {
    all.add((await look()).covers);
    await page.waitForTimeout(110);
  }
  return all.size;
};

const before = await owner<State>("GET", "/v1/states/personal.look").catch(() => undefined);
try {
  await quiet();
  await owner("PUT", "/v1/states/personal.look", { value: { svg: light, seconds: 2, drawn_at: Math.round(Date.now() / 1000) } });
  await page.goto(`${origin}/`);
  await turns(colours.resting);
  assert.ok((await moments()) > 4, "It moves.");

  // While it is at something it looks like that, and beside what it said before nothing changes.
  const box = page.locator("textarea").first();
  await box.fill("wait");
  await box.press("Enter");
  await turns(colours.thinking);
  await quiet();
  await turns(colours.resting);
  const said = page.locator(".line.theirs .face");
  assert.ok((await said.count()) > 1);
  assert.equal(await page.locator(".paper .line.theirs .face.living").count(), 1, "Only the last of its lines shows it as it is now.");

  // What it says of itself counts until that is over.
  await owner("PUT", "/v1/states/personal.state", { value: { name: "happy", until: Math.round(Date.now() / 1000) + 8 } });
  await turns(colours.happy);
  await turns(colours.resting);

  // It draws itself anew with what the page offers it, wherever in the app the user is by then.
  const answers = page.locator(".line.theirs .bubble");
  /** Says something, and gives what it answers once it is at rest again. */
  const asks = async (words: string, meanwhile?: () => Promise<void>) => {
    const known = await answers.count();
    await box.fill(words);
    await box.press("Enter");
    await meanwhile?.();
    await page.waitForFunction((count) => document.querySelectorAll(".line.theirs .bubble").length > count && !document.querySelector(".line .working"), known);
    return (await answers.last().textContent()) ?? "";
  };
  const [anew, state] = [`#ffee${String(Date.now() % 90 + 10)}`, `dancing-${Date.now() % 1000}`];
  const drew = await asks(`Please draw this: ${light.replaceAll(colours.resting, anew).replace("</svg>", "<script>alert(1)</script></svg>")}`, async () => {
    await page.getByRole("link", { name: /^Work/ }).click();
    await turns(anew);
    await page.goBack();
  });
  assert.match(drew, /It moves, in rounds of 2 seconds\..*Left out, because nothing may run or load here: script\./);
  const { value } = await owner<State<{ svg: string; seconds: number }>>("GET", "/v1/states/personal.look");
  assert.ok(value?.seconds === 2 && value.svg.startsWith('<svg class="" viewBox="0 0 10 10">') && !value.svg.includes("alert"));
  assert.ok((await asks("How do you look")).includes(anew));

  // It says how it is by a state that its picture has, and hears of one that it hasn't.
  assert.match(await asks(`Please feel this: {"state": "${state}"}`), new RegExp(`how ${state} looks\\. It has: happy\\.`));
  assert.match(await asks('Please feel this: {"state": "happy", "minutes": 1}'), /You look happy now, for a minute/);
  await turns(colours.happy);
  assert.equal((await owner<State<{ name: string }>>("GET", "/v1/states/personal.state")).value?.name, "happy");

  // Its emoji, or the mark if it has none, can stand for it again, and one press gives the picture back.
  await page.goto(`${origin}/mind/general`);
  await page.getByRole("button", { name: /^Use (its emoji|Starfen’s mark)$/ }).click();
  await page.locator(".bar .face:not(.living)").first().waitFor();
  await page.locator(".note", { hasText: "stands for it now" }).getByRole("button", { name: /Undo/ }).click();
  await turns(anew);

  // Whoever wants less motion sees it hold still.
  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.waitForTimeout(200);
  assert.equal(await moments(), 1, "It holds still.");
} finally {
  await owner("DELETE", "/v1/states/personal.state").catch(() => undefined);
  if (before?.value) await owner("PUT", "/v1/states/personal.look", { value: before.value });
  await close();
}
console.log("The face works.");
