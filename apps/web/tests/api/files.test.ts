import assert from "node:assert/strict";
import { test } from "node:test";

import { scenario } from "../scenario.ts";

const s = scenario();

// The listing reader is pure, but its module asks through the page's own client, which needs a page.
Object.assign(globalThis, { location: { origin: "http://127.0.0.1:7827" } });
const { listing, names, place } = await import("../../src/api/files.ts");

const plan = s("files.plan");

function folderXml(name: string): string {
  return `<D:response><D:href>/shared/${name}/</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype><D:getlastmodified>Wed, 30 Dec 2026 09:00:00 GMT</D:getlastmodified><D:getetag>"a1"</D:getetag></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>`;
}

function fileXml(path: string, size: number): string {
  return `<D:response><D:href>${path}</D:href><D:propstat><D:prop><D:resourcetype/><D:getcontentlength>${size}</D:getcontentlength><D:getlastmodified>Wed, 30 Dec 2026 09:30:00 GMT</D:getlastmodified><D:getetag>"b2"</D:getetag></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>`;
}

test("a listing gives the folder first, then what is in it", () => {
  const xml = `<D:multistatus xmlns:D="DAV:">${folderXml("trip")}${fileXml(`/shared/trip/${plan}`, 2048)}${folderXml("trip/photos")}</D:multistatus>`;
  const [here, file, inner] = listing(xml);
  assert.deepEqual(here, { path: "/shared/trip", name: "trip", isFolder: true, changed: Date.UTC(2026, 11, 30, 9), version: '"a1"' });
  assert.deepEqual(file, { path: `/shared/trip/${plan}`, name: plan, isFolder: false, bytes: 2048, changed: Date.UTC(2026, 11, 30, 9, 30), version: '"b2"' });
  assert.equal(inner?.name, "photos");
  assert.equal(inner?.bytes, undefined);
});

test("names are read as they are written on the disk", () => {
  const xml = `<D:multistatus xmlns:D="DAV:">${fileXml("/shared/a%20b%26c%23.txt", 1)}${fileXml("/shared/R&amp;D.txt", 1)}</D:multistatus>`;
  assert.deepEqual(listing(xml).map((entry) => entry.name), ["a b&c#.txt", "R&D.txt"]);
});

test("the top of an area is a folder whose address is the area", () => {
  const xml = `<D:multistatus xmlns:D="DAV:"><D:response><D:href>/shared/</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat></D:response></D:multistatus>`;
  assert.deepEqual(listing(xml), [{ path: "/shared", name: "shared", isFolder: true }]);
});

test("an address is made of names, and gives them back", () => {
  const at = place("shared", ["trip", "day 1 & 2", plan]);
  assert.equal(at, `/shared/trip/day%201%20%26%202/${encodeURIComponent(plan)}`);
  assert.deepEqual(names(at), ["trip", "day 1 & 2", plan]);
  assert.equal(place("host", []), "/host");
});
