import assert from "node:assert/strict";
import { test } from "node:test";

import { versionWords } from "../../src/settings/version.ts";

test("a release is its number, and a build between two says which one it is", () => {
  assert.deepEqual(versionWords("0.2.0"), { release: "0.2.0", between: "" });
  assert.deepEqual(versionWords("0.1.0-dev.11+gaed44b5.20261230T1408"), { release: "0.1.0", between: "dev 11, aed44b5" });
  assert.equal(versionWords("0.2.0-rc.1").release, "0.2.0");
});
