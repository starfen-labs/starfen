import assert from "node:assert/strict";
import { test } from "node:test";

import { language, title, tokens } from "../src/text/code.ts";
import type { Kind } from "../src/text/code.ts";

// What the Mac app's made-up day runs. No scenario file has it.
const command = "npm install sharp";

/** What was found, as its words: "keyword let", in the order it stands in the code. */
function found(text: string, language: string, kinds: Kind[]): string[] {
  return tokens(text, language)
    .filter((token) => kinds.includes(token.kind))
    .map((token) => `${token.kind} ${text.slice(token.start, token.end)}`);
}

const languages: [language: string, text: string, words: string[]][] = [
  ["swift", 'let a = "b // c" // d', ["keyword let", 'text "b // c"', "note // d"]],
  ["swift", "@State var on = true", ["variable @State", "keyword var", "number true"]],
  ["js", "const pins = names.map((name, i) => pin(name, 40 + i))", ["keyword const", "name map", "name pin", "number 40"]],
  ["ts", "`a ${b}\nc` /* d\ne */", ["text `a ${b}\nc`", "note /* d\ne */"]],
  ["python", 'def go(a):  # b\n    return f"{a}"', ["keyword def", "name go", "note # b", "keyword return", "text f", 'text "{a}"']],
  ["rust", "fn a<'b>(c: &'b str) { println!(\"d\") }", ["keyword fn", "name a", "variable 'b", "variable 'b", "name println", 'text "d"']],
  ["sql", "select a from b -- c", ["keyword select", "keyword from", "note -- c"]],
  ["go", "type Pin struct { x int }", ["keyword type", "type Pin", "keyword struct"]],
];
for (const [language, text, words] of languages) {
  test(`each language has its words: ${language} ${JSON.stringify(text)}`, () => {
    assert.deepEqual(found(text, language, ["keyword", "name", "type", "text", "number", "note", "variable"]), words);
  });
}

test("a command is told from its flags and its notes", () => {
  assert.deepEqual(found("npm run dev --port=4321 | head -3  # the page", "sh", ["name", "property", "note"]), [
    "name npm", "property --port", "name head", "property -3", "note # the page",
  ]);
  assert.deepEqual(found('A=1 sudo rm "$B" && cd $C', "bash", ["variable", "name", "text"]), [
    "variable A", "name sudo", "name rm", 'text "$B"', "name cd", "variable $C",
  ]);
  // Where a line begins with a prompt, the others are what was printed.
  assert.deepEqual(found("$ ls \\\n  -l\nmap.html", "sh", ["name", "property", "output"]), ["name ls", "property -l", "output map.html"]);
});

test("names are told from their values", () => {
  assert.deepEqual(found('{"a": "b", "c": [1.5, null]}', "json", ["property", "text", "number"]), [
    'property "a"', 'text "b"', 'property "c"', "number 1.5", "number null",
  ]);
  assert.deepEqual(found('a: 1 # b\nc:\n  - "d"\n  - e: false', "yaml", ["property", "text", "number", "note"]), [
    "property a", "number 1", "note # b", "property c", 'text "d"', "property e", "number false",
  ]);
  assert.deepEqual(found('[a.b]\nc = "d=e"\n# f', "toml", ["type", "property", "text", "note"]), [
    "type [a.b]", "property c", 'text "d=e"', "note # f",
  ]);
});

test("a page has tags and what is in them", () => {
  assert.deepEqual(found('<a href="b">c</a><!-- d -->', "html", ["tag", "property", "text", "note"]), [
    "tag <a", "property href", 'text "b"', "tag >", "tag </a", "tag >", "note <!-- d -->",
  ]);
  assert.deepEqual(found("<style>a { b: 1px }</style>", "html", ["property", "number"]), ["property b", "number 1px"]);
  assert.deepEqual(found("return <Pin at={40} />", "jsx", ["keyword", "tag", "property", "number"]), [
    "keyword return", "tag <Pin", "property at", "number 40", "tag />",
  ]);
  assert.deepEqual(found(".pin:hover { color: #fff; width: calc(1px) }", "css", ["tag", "property", "number", "name"]), [
    "tag .pin:hover", "property color", "number #fff", "property width", "name calc", "number 1px",
  ]);
});

test("a change says what came and what went", () => {
  assert.deepEqual(found("--- a\n+++ b\n@@ -1 +1 @@\n-c\n+d\n e", "diff", ["note", "place", "added", "removed"]), [
    "note --- a", "note +++ b", "place @@ -1 +1 @@", "removed -c", "added +d",
  ]);
});

test("plain words stay plain", () => {
  assert.deepEqual(tokens("let it be", "text"), []);
  assert.deepEqual(tokens("let it be", ""), []);
  assert.deepEqual(tokens("let a\n".repeat(20_000), "swift"), []);
});

// Code that nobody named is still told by how it begins.
test("code without a name is guessed", () => {
  assert.deepEqual(found("curl -s https://example.test", "", ["name", "property"]), ["name curl", "property -s"]);
  assert.deepEqual(found('{"a": 1}', "", ["property"]), ['property "a"']);
  assert.equal(found("<p>a</p>", "", ["tag"])[0], "tag <p");
});

// Whatever it is given, even half of something, every token lies in the text and none before the last one.
test("half-written code is no trouble", () => {
  const samples: Record<string, string> = {
    swift: 'func a() { """\nb\n""" }', js: "`a\\", python: "'''a", rust: "'a", sh: '${a "b', json: '{"a": "b\\', yaml: "a: 'b",
    toml: 'a = "b', html: '<a b="c', css: "a { b: c", jsx: "<a b={", diff: "@@", sql: "'a", "": command, unknown: "/* a",
  };
  for (const [language, text] of Object.entries(samples)) {
    for (let length = 0; length <= text.length; length++) {
      const part = text.slice(0, length);
      let end = 0;
      for (const token of tokens(part, language)) {
        assert.ok(token.start >= end && token.end > token.start && token.end <= part.length, `${language} ${part}`);
        end = token.end;
      }
    }
  }
});

const files: [file: string, language: string][] = [
  ["site/map.html", "html"], ["Server.RS", "rs"], ["app.cjs", "js"], ["Dockerfile", "dockerfile"], ["shop/.env.local", "env"],
  ["Cargo.lock", "toml"], ["Hotels.csv", "text"], ["README", "text"], [".gitignore", "text"], ["", "text"],
];
for (const [file, known] of files) {
  test(`a file tells its language by its name: ${JSON.stringify(file)}`, () => {
    assert.equal(language(file), known);
  });
}

const titles: [language: string, title: string][] = [
  ["js", "JavaScript"], ["sh", "Shell"], ["YAML", "YAML"], ["swift", "Swift"], ["text", ""], ["", ""],
];
for (const [language, called] of titles) {
  test(`a language is called by its name: ${JSON.stringify(language)}`, () => {
    assert.equal(title(language), called);
  });
}
