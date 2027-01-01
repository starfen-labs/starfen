import assert from "node:assert/strict";
import { test } from "node:test";

import { brief, gist } from "../../src/kit/brief.ts";
import { count } from "../../src/kit/swift.ts";
import { Wide } from "./wide.ts";

test("an answer is cut at its first sentence", () => {
  const { letter, letters, stop, bang, open, close } = Wide;
  const cases: [string, string][] = [
    ["Both pages are built. The north beach is closer.", "Both pages are built."],
    ["Done. 14 things to pack, and the hat is on it.", "Done. 14 things to pack, and the hat is on it."],
    ["No end", "No end"],
    ["Why? Because.", "Why? Because."],
    // A mark with no word before it ends nothing.
    ["! ls site", "! ls site"],
    ["? what is left. The rest later.", "? what is left."],
    ["", ""],
    // Wide letters have marks of their own, with no space after them.
    [`${letters(8)}${stop}${letters(8)}${stop}`, letters(8) + stop],
    [`${letters(2)}${bang}${letters(8)}${stop}`, letters(2) + bang + letters(8) + stop],
    // What closes a quote belongs to what was said in it.
    [`${letter}${open}${letters(8)}${stop}${close}${letter}${stop}`, letter + open + letters(8) + stop + close],
  ];
  for (const [text, short] of cases) assert.equal(brief(text), short, text);
});

test("the first sentence of a long answer is looked for at its beginning", () => {
  const long = "Both pages are built" + ", and the north beach is closer".repeat(2_000);
  assert.equal(brief(`Done\n${long}`), "Done");
  assert.equal(count(brief(long)), 800);
  assert.ok(brief(long).startsWith("Both pages are built, and"));
});

test("a brief answer is one plain sentence", () => {
  assert.equal(brief("**Both pages are built.**\nThe rest follows."), "Both pages are built.");
  assert.equal(gist("**Both pages are built.**\n\n- The rest `follows`."), "Both pages are built. The rest follows.");
});
