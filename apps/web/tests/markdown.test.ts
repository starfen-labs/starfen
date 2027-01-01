import assert from "node:assert/strict";
import { test } from "node:test";

import { brief, gist } from "../src/text/brief.ts";
import { letters } from "../src/text/letters.ts";
import { blocks, growing, Marks, plain, span, typed } from "../src/text/markdown.ts";
import type { Block, Item, ItemMark, Span } from "../src/text/markdown.ts";
import { Wide } from "./kit/wide.ts";
import { scenario } from "./scenario.ts";

const s = scenario();
// What the Mac app's made-up day runs. No scenario file has it.
const command = "npm install sharp";

const said = (text: string): Block => ({ kind: "paragraph", words: [span(text)] });
const words = (...spans: Span[]): Block => ({ kind: "paragraph", words: spans });
const numbered = (number: number): ItemMark => ({ kind: "number", number });
const toDo = (isDone: boolean): ItemMark => ({ kind: "toDo", isDone });
const point = (text: string, mark: ItemMark = { kind: "point" }, ...more: Block[]): Item => ({ mark, blocks: [said(text), ...more] });
const list = (items: Item[], isLoose = false): Block => ({ kind: "list", items, isLoose });
const code = (language: string, text: string, name = ""): Block => ({ kind: "code", language, name, text });
const quote = (...inside: Block[]): Block => ({ kind: "quote", blocks: inside });
const rule: Block = { kind: "rule" };
const both = Marks.strong | Marks.emphasis;

test("words are a paragraph with their line breaks", () => {
  const news = s("work.news");
  assert.deepEqual(blocks(news), [said(news)]);
  assert.deepEqual(blocks("one\ntwo\n\nthree"), [said("one\ntwo"), said("three")]);
  assert.deepEqual(blocks("one  \r\ntwo\\\nthree"), [said("one\ntwo\nthree")]);
  assert.deepEqual(blocks(""), []);
  assert.deepEqual(blocks("\n\n  \n"), []);
});

test("a break that only keeps lines short is a space", () => {
  const long = "This line is as long as those of a text that breaks each of them at a";
  assert.deepEqual(blocks(`${long}\ncertain width.`), [said(`${long} certain width.`)]);
  // Where a sentence ends, or a new one begins, the break is meant.
  assert.deepEqual(blocks(`${long}.\nit goes on`), [said(`${long}.\nit goes on`)]);
  assert.deepEqual(blocks(`${long}\nNext`), [said(`${long}\nNext`)]);
  assert.deepEqual(blocks("short\nlines"), [said("short\nlines")]);
  const wide = Wide.letters(36);
  assert.deepEqual(blocks(`${wide}\n${Wide.letter}`), [said(`${wide}${Wide.letter}`)]);
});

test("headings say how deep they are", () => {
  const title = s("work.title");
  assert.deepEqual(blocks(`# ${title}\n### ${title} ###\n#${title}`), [
    { kind: "heading", level: 1, words: [span(title)] },
    { kind: "heading", level: 3, words: [span(title)] },
    said(`#${title}`),
  ]);
  assert.deepEqual(blocks("####### seven"), [said("####### seven")]);
});

// Lists

test("a list keeps its numbers, its ticks and its depth", () => {
  const text = "- one\n    - two\n    - three\n        - four\n- five\n\n1. first\n2) second\n\n- [ ] open\n- [x] done";
  const four = list([point("four")]);
  const inside = list([point("two"), point("three", { kind: "point" }, four)]);
  assert.deepEqual(blocks(text), [
    list([point("one", { kind: "point" }, inside), point("five")]),
    list([point("first", numbered(1)), point("second", numbered(2))]),
    list([point("open", toDo(false)), point("done", toDo(true))]),
  ]);
});

test("what is set in belongs to the point above it", () => {
  // As agents write their steps: an empty line, words, and code, all under one number.
  const text = `1. first\n\n   more\n\n   \`\`\`sh\n   ${command}\n     deep\n   \`\`\`\n\n2. second`;
  assert.deepEqual(blocks(text), [
    list([point("first", numbered(1), said("more"), code("sh", `${command}\n  deep`)), point("second", numbered(2))], true),
  ]);
  assert.deepEqual(blocks("- one\n  and more\nafter"), [list([point("one\nand more")]), said("after")]);
});

test("a list in a list stays there after an empty line", () => {
  const inside = list([point("a"), point("b")]);
  assert.deepEqual(blocks("1. one\n\n   - a\n   - b\n\n2. two"), [
    list([point("one", numbered(1), inside), point("two", numbered(2))], true),
  ]);
  // Two spaces are enough, though the number above is wider.
  assert.deepEqual(blocks("1. one\n  - a\n  - b\n2. two"), [list([point("one", numbered(1), inside), point("two", numbered(2))])]);
});

test("what looks like a list but is not", () => {
  assert.deepEqual(blocks("-not a point"), [said("-not a point")]);
  assert.deepEqual(blocks("2026. A year"), [list([point("A year", numbered(2026))])]);
  assert.deepEqual(blocks("It was in\n2026. A year"), [said("It was in\n2026. A year")]);
  assert.deepEqual(blocks("1234567890. too long"), [said("1234567890. too long")]);
  assert.deepEqual(blocks("*soft* words"), [words(span("soft", Marks.emphasis), span(" words"))]);
});

// Code

test("code is kept as it is", () => {
  const text = `Run it:\n\`\`\`sh\n$ ${command}\n\n# not a heading\n\tset in\n\`\`\`\nDone.`;
  assert.deepEqual(blocks(text), [said("Run it:"), code("sh", `$ ${command}\n\n# not a heading\n\tset in`), said("Done.")]);
  assert.deepEqual(blocks("~~~\n```\n~~~"), [code("", "```")]);
  assert.deepEqual(blocks("Then:\n\n    one\n      two\n\nend"), [said("Then:"), code("", "one\n  two"), said("end")]);
});

test("code may name its file", () => {
  const path = s("files.page");
  for (const opening of [`ts title="${path}"`, `ts:${path}`, `ts file=${path}`]) {
    assert.deepEqual(blocks(`\`\`\`${opening}\na\n\`\`\``), [code("ts", "a", path)]);
  }
  const end = path.split(".").findLast(Boolean) ?? "";
  assert.deepEqual(blocks(`\`\`\`${path}\na\n\`\`\``), [code(end, "a", path)]);
});

test("code that is still written runs to the end", () => {
  assert.deepEqual(blocks("```swift\nlet a = 1\n- b"), [code("swift", "let a = 1\n- b")]);
  assert.deepEqual(blocks("```"), [code("", "")]);
  assert.deepEqual(blocks("a ```b``` c"), [words(span("a "), span("b", Marks.code), span(" c"))]);
});

// Tables, quotes and rules

test("a table has a head and rows as wide as it", () => {
  const text = "| File | Lines |\n|---|--:|\n| a.md | 4 |\n| b \\| c |\nafter";
  assert.deepEqual(blocks(text), [
    {
      kind: "table",
      head: [[span("File")], [span("Lines")]],
      rows: [[[span("a.md")], [span("4")]], [[span("b | c")], []]],
      sides: ["leading", "trailing"],
    },
    said("after"),
  ]);
  const table = blocks("| a | b | c |\n|:--|:-:|\n| **1** | x<br>y | 3 |")[0];
  assert.ok(table?.kind === "table");
  assert.deepEqual(table.sides, ["leading", "center", "leading"]);
  assert.deepEqual(table.rows, [[[span("1", Marks.strong)], [span("x\ny")], [span("3")]]]);
  assert.deepEqual(blocks("a | b"), [said("a | b")]);
});

test("quotes and rules", () => {
  assert.deepEqual(blocks("> one\n>two\n\n---\n* * *\n--"), [quote(said("one\ntwo")), rule, rule, said("--")]);
  assert.deepEqual(blocks("> - a\n> ```\n> b\n> ```"), [quote(list([point("a")]), code("", "b"))]);
  assert.deepEqual(blocks("> [!NOTE]\n> one"), [quote(words(span("Note", Marks.strong)), said("one"))]);
});

// Words

const marksInALine: [string, Span[]][] = [
  ["**strong** and *soft*", [span("strong", Marks.strong), span(" and "), span("soft", Marks.emphasis)]],
  ["***both***", [span("both", both)]],
  ["**a *b* c**", [span("a ", Marks.strong), span("b", both), span(" c", Marks.strong)]],
  ["~~old~~ new, 3~5", [span("old", Marks.struck), span(" new, 3~5")]],
  ["`a ** b` and ``c ` d``", [span("a ** b", Marks.code), span(" and "), span("c ` d", Marks.code)]],
  ["2 * 3 * 4 and snake_case_name", [span("2 * 3 * 4 and snake_case_name")]],
  ["\\*not\\* \\`so\\`", [span("*not* `so`")]],
  ["a &amp; b &lt;c&gt; &#8594;", [span("a & b <c> →")]],
  ["one<br>two<br/>three", [span("one\ntwo\nthree")]],
  ["press <kbd>esc</kbd>", [span("press "), span("esc", Marks.key)]],
  ["a List<T> of <b>b</b>", [span("a List<T> of "), span("b", Marks.strong)]],
];
for (const [text, spans] of marksInALine) {
  test(`marks in a line: ${JSON.stringify(text)}`, () => assert.deepEqual(blocks(text), [words(...spans)]));
}

// By the letter of the rules, a star between a wide letter and its sign marks nothing.
const { letter, colon } = Wide;
const wideLetters: [string, Span[]][] = [
  [`**${letter}${colon}**${letter}`, [span(letter + colon, Marks.strong), span(letter)]],
  [
    `${letter}**${Wide.open}${letter}${Wide.close}**${letter}`,
    [span(letter), span(Wide.open + letter + Wide.close, Marks.strong), span(letter)],
  ],
  [`**A:**${letter}`, [span("A:", Marks.strong), span(letter)]],
  [`*${letter}${colon}*${letter}`, [span(letter + colon, Marks.emphasis), span(letter)]],
  [`${letter}\`code\`${letter}`, [span(letter), span("code", Marks.code), span(letter)]],
  [`${letter}**1.5 ${letter}**${colon}${letter}`, [span(letter), span(`1.5 ${letter}`, Marks.strong), span(colon + letter)]],
];
for (const [text, spans] of wideLetters) {
  test(`wide letters need no spaces around marks: ${JSON.stringify(text)}`, () => {
    assert.deepEqual(blocks(text), [words(...spans)]);
  });
}

test("links have their words and their address", () => {
  const page = "https://example.test/a_(b)";
  assert.deepEqual(blocks(`See [the **map**](${page} "title").`), [
    words(span("See "), span("the ", 0, page), span("map", Marks.strong, page), span(".")),
  ]);
  assert.deepEqual(blocks("![a picture](b.png) [no link] [x]"), [words(span("a picture", 0, "b.png"), span(" [no link] [x]"))]);
  assert.deepEqual(blocks(`<${page}>`), [words(span(page, 0, page))]);
  assert.deepEqual(blocks(`<a href="${page}">there</a>`), [words(span("there", 0, page))]);
});

test("an address in the words ends where it ends", () => {
  const page = "https://example.test/a?b=1&c=2";
  const around = [[`${letter} `, colon + letter], ["", Wide.stop], ["(", ")"], ["at ", "."], ["**", "**"]];
  for (const [before, after] of around) {
    const first = blocks(before + page + after)[0];
    assert.ok(first?.kind === "paragraph");
    const linked = first.words.find((one) => one.link !== undefined);
    assert.deepEqual([linked?.text, linked?.link], [page, page], `${before}…${after}`);
  }
  assert.deepEqual(blocks("www.example.test"), [words(span("www.example.test", 0, "https://www.example.test"))]);
  assert.deepEqual(blocks("ahttps://b"), [said("ahttps://b")]);
  // The words of a link can be its address.
  const here = "http://localhost:4500";
  assert.deepEqual(blocks(`[${here}](${here})`), [words(span(here, 0, here))]);
});

// While it is written

// Whatever comes in at the end, no sign flashes up before the words it marks are there.
const openMarks: [string, Span[]][] = [
  ["so **stro", [span("so "), span("stro", Marks.strong)]],
  ["so **strong*", [span("so "), span("strong", Marks.strong)]],
  ["so **", [span("so")]],
  ["so *", [span("so")]],
  ["so `co", [span("so "), span("co", Marks.code)]],
  ["so `", [span("so")]],
  ["~~ol", [span("ol", Marks.struck)]],
  ["the [ma", [span("the ma")]],
  ["the [map]", [span("the map")]],
  ["the [map](https://exa", [span("the map")]],
  ["2 * 3 = 6", [span("2 * 3 = 6")]],
  ["5*3 is", [span("5*3 is")]],
];
for (const [text, spans] of openMarks) {
  test(`open marks go on to the end: ${JSON.stringify(text)}`, () => assert.deepEqual(blocks(text, true), [words(...spans)]));
}

test("the first signs of a block are not shown", () => {
  for (const sign of ["#", "##", "`", "``", "--", "**", ">", "|", "~~"]) {
    assert.deepEqual(blocks(`one\n${sign}`, true), [said("one")], sign);
  }
  const head: Block = { kind: "table", head: [[span("a")], [span("b")]], rows: [], sides: ["leading", "leading"] };
  for (const text of ["| a | b", "| a | b |", "| a | b |\n|--", "| a | b |\n|---|---|"]) {
    assert.deepEqual(blocks(text, true), [head], text);
  }
  // Only the last paragraph is being written: what stands open before it was meant so.
  assert.deepEqual(blocks("a **b\n\nc", true), [said("a **b"), said("c")]);
});

// However much of it is there, a text that grows reads the same as one that is read at once.
test("a growing text reads as the whole of it", () => {
  const [news, title] = [s("work.news"), s("work.title")];
  const parts = [
    `${news}\n| not a table\nafter all`,
    `# ${title}\n${news}`,
    "- one **two**\n  - three\n\n  more\n- four\n1",
    "1. one\n2. two\n\n- three",
    `> ${news}\n> - one\n\nend`,
    "| a | b |\n|---|:-:|\n| 1 | `2` |\nend",
    `\`\`\`sh\n${command}\n\n# no title\n\`\`\``,
    `    set in\n\n    ${command}`,
    "***\n<!-- not\n\nshown -->",
    `${Wide.letters(2)}\n${Wide.letters(2)} [map](https://example.test)`,
  ];
  const neverClosed = "\n\n~~~\nnever closed\n\n- so not a list";
  for (const text of [parts.join("\n\n") + neverClosed, parts.toReversed().join("\n"), parts.join("\r\n")]) {
    const reader = growing();
    let soFar = "";
    for (const next of letters(text)) {
      assert.ok(reader.take(soFar), `not the same text after ${JSON.stringify(soFar.slice(-60))}`);
      assert.deepEqual([...reader.settled, ...reader.open], blocks(soFar, true), `differs after ${JSON.stringify(soFar.slice(-60))}`);
      soFar += next;
    }
    assert.ok(reader.settled.length > 6 || text.includes("\r\n"));
  }
  // What isn't the same text any more is read anew.
  const reader = growing();
  reader.take("one\n\ntwo\n\nthree");
  assert.deepEqual(reader.settled, [said("one")]);
  assert.equal(reader.take("two"), false);
  assert.deepEqual([reader.settled, reader.open], [[], [said("two")]]);
});

// What a person typed

test("only code and links are marked in what a person typed", () => {
  assert.deepEqual(typed(`# a *b* \`c\`\n- d\n\n\`\`\`sh\n${command}\n\`\`\`\nend`), [
    words(span("# a *b* "), span("c", Marks.code), span("\n- d")),
    code("sh", command),
    said("end"),
  ]);
  // Three backticks that nobody closed are just that.
  assert.deepEqual(typed("```\na"), [said("```\na")]);
  assert.deepEqual(typed("  a\n  b"), [said("  a\n  b")]);
});

// Without its marks

const plainLines: [string, string][] = [
  ["**Done.** See `map.html`.", "Done. See map.html."],
  ["## Title\n- one\n- [x] two", "Title\none\ntwo"],
  ["A [link](https://example.test/a) and ![a picture](b.png)", "A link and a picture"],
  ["2 * 3 * 4 and snake_case_name", "2 * 3 * 4 and snake_case_name"],
  ["*so* _it_ goes", "so it goes"],
  ["```sh\nls\n```", "ls"],
  [`**${letter}${colon}**${letter}`, letter + colon + letter],
];
for (const [text, without] of plainLines) {
  test(`a plain line has no marks: ${JSON.stringify(text)}`, () => assert.equal(plain(text), without));
}

test("a brief answer is one plain sentence", () => {
  assert.equal(brief("**Both pages are built.**\nThe rest follows."), "Both pages are built.");
  assert.equal(gist("**Both pages are built.**\n\n- The rest `follows`."), "Both pages are built. The rest follows.");
});
