import assert from "node:assert/strict";
import { test } from "node:test";

import { combo, pressed, written } from "../src/platform/keys.ts";

const key = (key: string, more: Partial<KeyboardEvent> = {}) =>
  ({ key, code: "", metaKey: false, ctrlKey: false, shiftKey: false, altKey: false, ...more }) as KeyboardEvent;

test("a shortcut is read from its words", () => {
  assert.deepEqual(combo("mod+shift+["), { key: "[", mod: true, shift: true, alt: false });
  assert.deepEqual(combo("Escape"), { key: "escape", mod: false, shift: false, alt: false });
});

test("the command key counts on Apple's devices, and Ctrl elsewhere", () => {
  assert.ok(pressed(key("1", { metaKey: true }), "mod+1", true));
  assert.ok(!pressed(key("1", { ctrlKey: true }), "mod+1", true));
  assert.ok(pressed(key("1", { ctrlKey: true }), "mod+1", false));
  assert.ok(!pressed(key("1"), "mod+1", true));
  assert.ok(!pressed(key("1", { metaKey: true, altKey: true }), "mod+1", true));
});

test("shift is part of a sign, and a choice for a letter", () => {
  assert.ok(pressed(key("?", { shiftKey: true }), "?", true));
  assert.ok(pressed(key("{", { metaKey: true, shiftKey: true }), "mod+{", true));
  assert.ok(!pressed(key("k", { metaKey: true, shiftKey: true }), "mod+k", true));
  assert.ok(pressed(key("K", { metaKey: true, shiftKey: true }), "mod+shift+k", true));
  assert.ok(pressed(key("Escape"), "escape", false));
});

test("a shortcut is written the way each kind of device writes it", () => {
  assert.equal(written("mod+1", true), "⌘1");
  assert.equal(written("mod+shift+k", true), "⇧⌘K");
  assert.equal(written("mod+shift+k", false), "Ctrl+Shift+K");
  assert.equal(written("escape", true), "Esc");
});
