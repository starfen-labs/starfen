import assert from "node:assert/strict";
import { test } from "node:test";

import { anew, kindOf, renamed } from "../src/platform/pictures.ts";

const bytes = (...parts: (string | number)[]) => new Uint8Array(parts.flatMap((part) => (typeof part === "number" ? [part] : [...part].map((sign) => sign.charCodeAt(0)))));

test("a picture is told by how it begins, whatever it is called", () => {
  assert.equal(kindOf(bytes(0x89, "PNG\r\n")), "png");
  assert.equal(kindOf(bytes(0xff, 0xd8, 0xff, 0xe0)), "jpg");
  assert.equal(kindOf(bytes("GIF89a")), "gif");
  assert.equal(kindOf(bytes("RIFF", 1, 2, 3, 4, "WEBP")), "webp");
  assert.equal(kindOf(bytes(0, 0, 0, 0x18, "ftypheic")), undefined, "Only some computers can look at that kind.");
  assert.equal(kindOf(bytes("<svg")), undefined);
});

test("what an agent can take stays as it is, and all else is written again", () => {
  assert.equal(anew("png", { width: 1512, height: 982 }, 9_000_000), undefined, "A screenshot is sharp because nothing was done to it.");
  assert.equal(anew("jpg", { width: 2000, height: 1500 }, 400_000), undefined);
  assert.deepEqual(anew("jpg", { width: 2000, height: 1500 }, 5_000_000), { width: 2000, height: 1500, kind: "jpg" });
  assert.deepEqual(anew("png", { width: 3000, height: 1200 }, 90_000), { width: 2000, height: 800, kind: "png" });
  assert.deepEqual(anew("webp", { width: 3000, height: 4000 }, 90_000), { width: 1500, height: 2000, kind: "jpg" });
  assert.deepEqual(anew(undefined, { width: 800, height: 600 }, 90_000), { width: 800, height: 600, kind: "jpg" }, "It isn't made larger.");
});

test("it is called after what it became", () => {
  assert.equal(renamed("sea.heic", "jpg"), "sea.jpg");
  assert.equal(renamed("Sea 09.10.png", "png"), "Sea 09.10.png");
  assert.equal(renamed("A day. By the sea", "jpg"), "A day. By the sea.jpg");
  assert.equal(renamed("sea", "jpg"), "sea.jpg");
});
