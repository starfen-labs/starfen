import assert from "node:assert/strict";
import { test } from "node:test";

import { counted, dayGroup, ending, free, isJunk, isMarkdown, isWritten, kindOf, kindTitle, markOf, ordered, size, table, wrongName } from "../../src/files/kinds.ts";
import { scenario } from "../scenario.ts";

const s = scenario();

test("a file is told by the end of its name", () => {
  assert.equal(kindOf(s("files.plan")), "text");
  assert.equal(kindOf(s("files.page")), "page");
  assert.equal(kindOf(s("files.photo")), "image");
  assert.equal(kindOf(s("files.sheet")), "sheet");
  assert.equal(kindOf(s("files.tickets")), "pdf");
  assert.equal(kindOf(s("files.film")), "video");
  assert.equal(kindOf(s("files.sound")), "sound");
  assert.equal(kindOf(s("files.packed")), "archive");
  assert.equal(kindOf(s("files.store")), "other");
  assert.equal(kindOf(s("folders.photos"), true), "folder");
  assert.equal(kindOf("Makefile"), "other");
  assert.equal(ending(".gitignore"), "");
  assert.equal(ending(s("files.photo")), "png");
});

test("what it is, in a word or two", () => {
  const title = (name: string) => kindTitle(name, kindOf(name));
  assert.equal(title(s("files.photo")), "PNG image");
  assert.equal(title(s("files.note")), "Markdown");
  assert.equal(title(s("files.plan")), "Text");
  assert.equal(title(s("files.page")), "Web page");
  assert.equal(title(s("files.table")), "CSV table");
  assert.equal(title("build.rs"), "Rust");
  assert.equal(title("Makefile"), "File");
  assert.equal(kindTitle(s("folders.photos"), "folder"), "Folder");
  assert.ok(isMarkdown(s("files.note")));
  assert.ok(isWritten(s("files.table"), "sheet"));
  assert.equal(isWritten(s("files.sheet"), "sheet"), false);
});

test("sizes are said as a Mac says them", () => {
  assert.equal(size(0), "0 bytes");
  assert.equal(size(1), "1 byte");
  assert.equal(size(999), "999 bytes");
  assert.equal(size(2048), "2 KB");
  assert.equal(size(1_500_000), "1.5 MB");
  assert.equal(size(12_000_000), "12 MB");
  assert.equal(size(999_600_000), "1 GB");
});

test("folders come first, then what was chosen, and nothing hidden unless asked", () => {
  const [one, two, three] = s.list("files.several") as [string, string, string];
  const entries = [
    { name: two, isFolder: false, bytes: 5, changed: 30 },
    { name: ".DS_Store", isFolder: false },
    { name: ".hidden", isFolder: false, bytes: 1, changed: 50 },
    { name: one, isFolder: false, bytes: 9, changed: 10 },
    { name: s("folders.photos"), isFolder: true, changed: 20 },
    { name: three, isFolder: false, bytes: 7, changed: 40 },
  ];
  const names = (order: Parameters<typeof ordered>[1]) => ordered(entries, order).map((entry) => entry.name);
  const usual = { by: "name", upsideDown: false, hidden: false } as const;
  assert.deepEqual(names(usual), [s("folders.photos"), one, three, two]);
  assert.deepEqual(names({ ...usual, by: "date" }), [s("folders.photos"), three, two, one]);
  assert.deepEqual(names({ ...usual, by: "size" }), [s("folders.photos"), one, three, two]);
  assert.deepEqual(names({ ...usual, upsideDown: true }), [s("folders.photos"), two, three, one]);
  assert.deepEqual(names({ ...usual, hidden: true }), [s("folders.photos"), ".hidden", one, three, two]);
  assert.ok(isJunk("._" + one));
});

test("names with numbers stand as people count", () => {
  const order = { by: "name", upsideDown: false, hidden: false } as const;
  const sorted = ordered(["10.txt", "2.txt", "1.txt"].map((name) => ({ name, isFolder: false })), order);
  assert.deepEqual(sorted.map((entry) => entry.name), ["1.txt", "2.txt", "10.txt"]);
});

test("a name that is taken gets a number", () => {
  const note = s("files.note");
  assert.equal(free(note, []), note);
  assert.equal(free(note, [note.toUpperCase()]), "notes 2.md");
  assert.equal(free(note, [note, "notes 2.md"]), "notes 3.md");
  assert.equal(free("Makefile", ["Makefile"]), "Makefile 2");
});

test("a name can't be empty, or a path", () => {
  assert.equal(wrongName(s("files.plan")), undefined);
  assert.ok(wrongName("  "));
  assert.ok(wrongName("a/b"));
  assert.ok(wrongName(".."));
});

test("a table in plain letters is read with its quotes", () => {
  assert.deepEqual(table('room,beds\n"Attic, small",1\r\n"say ""hi""",2\n'), [
    ["room", "beds"],
    ["Attic, small", "1"],
    ['say "hi"', "2"],
  ]);
  assert.deepEqual(table("a\tb\nc\t", "\t"), [
    ["a", "b"],
    ["c", ""],
  ]);
  assert.deepEqual(table(""), []);
});

test("a list by date says its days as people do", () => {
  assert.equal(dayGroup(0, "December 2026"), "Today");
  assert.equal(dayGroup(1, "December 2026"), "Yesterday");
  assert.equal(dayGroup(7, "December 2026"), "Previous 7 days");
  assert.equal(dayGroup(30, "November 2026"), "Previous 30 days");
  assert.equal(dayGroup(31, "November 2026"), "November 2026");
});

test("what is in a folder is counted in words", () => {
  assert.equal(counted(0, 0), "empty");
  assert.equal(counted(1, 0), "1 folder");
  assert.equal(counted(2, 1), "2 folders, 1 file");
  assert.equal(counted(0, 5), "5 files");
});

const [page, picture, note, photos] = [s("files.page"), s("files.photo"), s("files.note"), s("folders.photos")];
const lies = (name: string, version: string, isFolder = false) => ({ name, isFolder, version });

test("a page looks different when it changed, or what it may show beside it", () => {
  const inside = [lies(page, "1"), lies(picture, "1"), lies(note, "1"), lies(photos, "1", true)];
  const now = markOf(page, inside);
  assert.ok(now);
  assert.equal(markOf(page, inside.toReversed()), now, "Their order says nothing.");
  assert.notEqual(markOf(page, inside.with(0, lies(page, "2"))), now);
  assert.notEqual(markOf(page, inside.with(1, lies(picture, "2"))), now);
  assert.equal(markOf(page, inside.with(2, lies(note, "2"))), now, "No page shows that.");
  assert.equal(markOf(page, inside.with(3, lies(photos, "2", true))), now);
});

test("any other file goes by itself, and one that is gone has no mark", () => {
  const inside = [lies(note, "1"), lies(picture, "1")];
  assert.equal(markOf(note, inside), markOf(note, inside.with(1, lies(picture, "2"))));
  assert.notEqual(markOf(note, inside), markOf(note, inside.with(0, lies(note, "2"))));
  assert.equal(markOf(page, inside), undefined);
});
