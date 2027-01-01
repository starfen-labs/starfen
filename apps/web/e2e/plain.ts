// Checks the page as a phone in the local network has it, on plain HTTP: the browser signs nothing there, and keeps back a
// good part of what it can do. A small server in front of the scratch one signs in its place. `node e2e/plain.ts [folder]`.
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";
import { createServer, request } from "node:http";
import type { AddressInfo } from "node:net";

import { chromium } from "playwright";

import { makePair, proof } from "../src/api/proof.ts";
import { owner } from "./owner.ts";
import { base, origin, picture, sizes } from "./scene.ts";

const folder = process.argv[2];
if (folder) mkdirSync(folder, { recursive: true });

const real = new URL(origin);
const pair = await makePair();
const front = createServer(async (asked, answer) => {
  const headers: Record<string, string | string[] | undefined> = { ...asked.headers, host: real.host };
  if (headers.origin) headers.origin = real.origin;
  delete headers.referer;
  if (/^\/(v1|shared|host)\b/.test(asked.url ?? "")) {
    assert.equal(headers["dpop"], undefined, "A browser on plain HTTP has nothing to sign with.");
    const key = /^Bearer (.+)$/.exec(String(headers.authorization ?? ""))?.[1];
    if (key !== undefined) headers.authorization = `DPoP ${key}`;
    headers["dpop"] = await proof(pair, { method: asked.method ?? "GET", url: real.origin + asked.url, now: Date.now(), ...(key !== undefined && { key }) });
  }
  const onward = request({ host: real.hostname, port: real.port, method: asked.method, path: asked.url, headers }, (came) => {
    answer.writeHead(came.statusCode ?? 502, came.headers);
    came.pipe(answer);
  });
  onward.on("error", () => answer.destroy());
  answer.on("close", () => onward.destroy());
  asked.pipe(onward);
});
await new Promise<void>((ready) => front.listen(0, "127.0.0.1", ready));

// Only a name that isn't this computer's own is plain HTTP to a browser. It leads here all the same.
const near = `http://near.test:${(front.address() as AddressInfo).port}${base}`;
const browser = await chromium.launch({ args: ["--in-process-gpu", "--host-resolver-rules=MAP near.test 127.0.0.1"] });
const page = await (await browser.newContext({ ...sizes.phone, colorScheme: "dark" })).newPage();
const broken: string[] = [];
page.on("pageerror", (error) => broken.push(error.message));
try {
  // As the picture that the phone scans leads there: with the code in the address.
  const offer = await owner<{ id: string; code: string; link: string }>("POST", "/v1/pairings", { address: real.origin });
  assert.ok(offer.link.startsWith(`${origin}/#pair=`), "The link of a code leads to this page.");
  await page.goto(`${near}/#${offer.link.split("#")[1]}`);
  await page.getByText("Not encrypted").waitFor();
  assert.equal(await page.evaluate(() => globalThis.isSecureContext || crypto.subtle !== undefined), false);
  assert.equal(await page.getByLabel("Code").inputValue(), offer.code, "The code is there already.");
  if (folder) await picture(page, folder, "plain-1-code");
  await page.getByRole("button", { name: "Join it" }).click();
  await page.getByText("Waiting for a yes…").waitFor();
  await owner("POST", `/v1/pairings/${offer.id}/approve`);
  await page.waitForSelector(".bar", { timeout: 40_000 });

  await page.reload();
  const box = page.locator(".composer textarea");
  await box.fill("Hello from the sofa.");
  await page.getByRole("button", { name: "Send" }).click();
  await page.locator(".bubble", { hasText: "Hello from the sofa." }).last().waitFor();
  await page.getByRole("button", { name: "Stop it", exact: true }).waitFor({ state: "detached", timeout: 30_000 });
  if (folder) await picture(page, folder, "plain-2-talk");
  for (const place of ["mind/memory", "mind/models", "work", "files", "settings/devices", "settings/appearance"]) {
    await page.goto(`${near}/${place}`);
    await page.waitForSelector(".bar");
    await page.waitForLoadState("networkidle", { timeout: 4000 }).catch(() => undefined);
    if (folder) await picture(page, folder, `plain-3-${place.replace("/", "-")}`);
  }
  assert.deepEqual(broken, [], "Nothing on the page leans on what a browser keeps back.");
  console.log("The page works on plain HTTP.");
} finally {
  await browser.close();
  front.closeAllConnections();
  front.close();
}
