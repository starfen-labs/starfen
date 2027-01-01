// What the page takes from the device it is on: the top of an installed window, an address of a home screen, a notice when an
// agent waits while nobody looks, what other apps share. It needs the page that the server carries: `node e2e/device.ts`.
import assert from "node:assert/strict";

import { scenario } from "../tests/scenario.ts";
import { owner } from "./owner.ts";
import { base, origin, scene } from "./scene.ts";

if (process.env["STARFEN_ENGINE"] === "webkit") {
  console.log("Only Chromium has what is checked here.");
  process.exit();
}

const s = scenario();
const { page, context, close } = await scene({ size: "desktop", worker: true });
await context.grantPermissions(["notifications"], { origin: new URL(origin).origin });
try {
  const told = (await (await page.request.get(`${origin}/manifest.webmanifest`)).json()) as { shortcuts: { name: string; url: string }[] };
  assert.deepEqual(told.shortcuts.map((one) => one.name), ["New work", "Plans", "Files"]);
  for (const { name, url } of told.shortcuts) {
    await page.goto(new URL(url, `${origin}/`).href);
    if (name === "New work") await page.getByRole("dialog", { name }).waitFor();
    else await page.getByRole("heading", { name: name === "Files" ? "Shared" : name, level: 1 }).first().waitFor();
  }

  // An installed window lets the page draw between its own buttons. A program can't install one, so the page gets its looks for that.
  const top = { x: 78, width: 1240, height: 36 };
  await page.goto(`${origin}/files`);
  await page.locator(".bar .tabs").waitFor();
  // What the build made of the styles still has the glass: a lens where it floats, and a blur in the list beside the page.
  const glass = (part: string) => page.locator(part).first().evaluate((one) => getComputedStyle(one).backdropFilter);
  assert.match(await glass(".bar .tabs"), /lens/);
  assert.match(await glass(".side.glass"), /blur/);
  const sheet = await page.locator('link[rel="stylesheet"]').first().evaluate((link) => (link as HTMLLinkElement).href);
  const css = await (await page.request.get(sheet)).text();
  const said = css.replaceAll(/env\(titlebar-area-(\w+)[^)]*\)/g, (_, side: keyof typeof top) => `${top[side]}px`).replaceAll(/\(display-mode:\s*window-controls-overlay\)/g, "(width > 0px)");
  assert.notEqual(said, css);
  await page.evaluate((looks) => {
    const sheet = new CSSStyleSheet();
    sheet.replaceSync(looks);
    document.adoptedStyleSheets.push(sheet);
  }, said);
  const [left, right] = await page.evaluate(() => {
    const all = [...document.querySelectorAll(".bar :is(a, button)")].map((one) => one.getBoundingClientRect());
    return [Math.min(...all.map((one) => one.left)), Math.max(...all.map((one) => one.right))];
  });
  assert.ok(left! > top.x && right! <= top.x + top.width, `${left} to ${right}`);
  assert.deepEqual(await page.evaluate(() => [".bar", ".bar a", ".bar button"].map((one) => getComputedStyle(document.querySelector(one)!).getPropertyValue("app-region"))), ["drag", "no-drag", "no-drag"]);
  if (process.argv[2]) await page.screenshot({ path: `${process.argv[2]}/installed.png` });

  await page.goto(`${origin}/settings/appearance`);
  await page.getByRole("switch", { name: /^Tell me when an agent needs me/ }).click();
  await page.evaluate(() => navigator.serviceWorker.ready.then(() => undefined));
  const shown = () => page.evaluate(async () => (await (await navigator.serviceWorker.ready).getNotifications()).map(({ title, body, data }) => ({ title, body, to: (data as { to: string }).to })));
  const begins = async (input = "run ls") => {
    const { id } = await owner<{ id: string }>("POST", "/v1/conversations", { metadata: { agent: "claude-code", title: s("work.title") } });
    // The list has it before it begins to do anything. A page behind others looks less often.
    await page.waitForTimeout((await page.evaluate(() => document.hidden)) ? 4500 : 1500);
    await owner("POST", "/v1/responses", { model: "claude-code", conversation: id, background: true, input });
    return id;
  };
  const waits = async (id: string) => {
    for (let tries = 0; tries < 60; tries += 1) {
      if ((await owner<{ agent?: { status: string } }>("GET", `/v1/conversations/${id}`)).agent?.status === "waiting") return page.waitForTimeout(700);
      await page.waitForTimeout(100);
    }
    assert.fail("The stand-in never asked.");
  };
  // Whoever looks at the page sees it there.
  const first = await begins();
  await waits(first);
  assert.deepEqual(await shown(), []);
  assert.match(await page.title(), /^\(\d+\) Starfen$/);

  const turns = (isHidden: boolean) =>
    page.evaluate((isHidden) => {
      Object.defineProperty(document, "hidden", { get: () => isHidden, configurable: true });
      document.dispatchEvent(new Event("visibilitychange"));
    }, isHidden);
  const comes = async (many: number) => {
    for (let tries = 0; tries < 160 && (await shown()).length !== many; tries += 1) await page.waitForTimeout(100);
    return shown();
  };
  await turns(true);
  const second = await begins();
  await waits(second);
  const to = `${base}/work/${second}`;
  // It comes as a message would: whose talk it is, and what the agent says or asks for.
  assert.deepEqual(await comes(1), [{ title: s("work.title"), body: "Wants to run ls", to }]);
  const third = await begins(`say ${s("chat.note_this")}`);
  assert.deepEqual((await comes(2)).find((one) => one.to === `${base}/work/${third}`)?.body, s("chat.note_this"));

  // A press on it leads there. The browser takes no press on a notice from a program, so the worker is asked for the rest.
  const [worker] = context.serviceWorkers();
  await worker?.evaluate(async (to) => {
    const clients = (self as unknown as { clients: { matchAll(how: object): Promise<{ postMessage(what: object): void }[]> } }).clients;
    for (const one of await clients.matchAll({ type: "window" })) one.postMessage({ to });
  }, to);
  await page.waitForURL(`**${to}`);
  // Whoever reads it there has read the notice too. The others stay.
  await turns(false);
  assert.deepEqual((await comes(1)).map((one) => one.to), [`${base}/work/${third}`]);
  for (const id of [first, second, third]) await owner("DELETE", `/v1/conversations/${id}`);

  // The browser has nothing to say against what it is told of the app.
  const tools = await context.newCDPSession(page);
  assert.deepEqual((await tools.send("Page.getAppManifest")).errors, []);

  // What another app shares waits in the box of the agent, and isn't sent. A site that leads a tab there brings nothing.
  const [words, file] = [s("chat.note_this"), s("files.plan")];
  const shares = async () => {
    await page.goto("about:blank");
    await page.evaluate(
      ({ to, words, file }) => {
        const form = Object.assign(document.createElement("form"), { method: "post", enctype: "multipart/form-data", action: to });
        const box = Object.assign(document.createElement("textarea"), { name: "text", value: words });
        const files = Object.assign(document.createElement("input"), { type: "file", name: "files" });
        const all = new DataTransfer();
        all.items.add(new File([words], file, { type: "text/plain" }));
        files.files = all.files;
        form.append(box, files);
        document.body.append(form);
        form.submit();
      },
      { to: `${origin}/share`, words, file },
    );
    await page.waitForURL(`${origin}/`);
    await page.locator(".composer textarea").first().waitFor();
    await page.waitForFunction(() => caches.has("shared").then((has) => !has));
  };
  await shares();
  await page.waitForTimeout(500);
  assert.equal(await page.locator(".given-chip").count(), 0);
  assert.equal(await page.locator(".composer textarea").first().inputValue(), "");
  await page.addInitScript(() => {
    const asked = window.matchMedia.bind(window);
    window.matchMedia = (query) => (query === "(display-mode: standalone)" ? ({ matches: true } as MediaQueryList) : asked(query));
    if (navigator.storage) navigator.storage.persist = () => Promise.resolve(Object.assign(window, { isKept: true }).isKept);
  });
  await shares();
  assert.ok(await page.evaluate(() => "isKept" in window), "an app of its own asks to keep its key");
  await page.locator(".given-chip", { hasText: file }).waitFor();
  assert.equal(await page.locator(".composer textarea").first().inputValue(), words);
  await page.waitForFunction(() => !document.querySelector(".given-chip .turning"));
  if (process.argv[2]) await page.screenshot({ path: `${process.argv[2]}/shared.png` });
} finally {
  await close();
}
console.log("What the device gives works.");
