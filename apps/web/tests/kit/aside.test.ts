import assert from "node:assert/strict";
import { test } from "node:test";

import { Aside } from "../../src/kit/aside.ts";
import { Commands } from "../../src/kit/commands.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const [question, answer, more] = [s("chat.aside"), s("chat.aside_answer"), s("chat.again")];
const user = (content: string) => ({ role: "user", content });
const agent = (content: string) => ({ role: "assistant", content });

test("a question goes with those before it and their answers", () => {
  let aside = Aside.ask(Aside.make(), question, "1");
  assert.equal(Aside.isWaiting(aside), true);
  assert.deepEqual(Aside.input(aside, "1"), [user(question)]);
  aside = Aside.ask(Aside.take(aside, { kind: "said", text: answer }, "1"), more, "2");
  assert.deepEqual(Aside.input(aside, "2"), [user(question), agent(answer), user(more)]);
  // What comes after a question isn't sent with it, and one without an answer isn't told of at all.
  aside = Aside.ask(Aside.take(aside, { kind: "failed", why: s("chat.unknown") }, "2"), question, "3");
  assert.deepEqual(Aside.input(aside, "3"), [user(question), agent(answer), user(question)]);
  assert.deepEqual(Aside.input(aside, "1"), [user(question)]);
  // An answer to something that isn't asked any more goes nowhere.
  assert.equal(Aside.take(aside, { kind: "said", text: answer }, "4"), aside);
});

test("what came of it is read once it is over", () => {
  const over = (texts: string[], error: string | null = null) => ({
    status: error === null ? "completed" : "failed", error: error === null ? null : { message: error },
    output: texts.map((text) => ({ type: "message", content: [{ type: "output_text", text }] })),
  });
  assert.equal(Aside.read({ status: "in_progress", output: [] }), undefined);
  assert.deepEqual(Aside.read(over([answer, more])), { kind: "said", text: `${answer}\n${more}` });
  assert.deepEqual(Aside.read(over([], s("chat.unknown"))), { kind: "failed", why: s("chat.unknown") });
  assert.deepEqual(Aside.read(over([])), { kind: "failed", why: "It didn’t say anything." });
});

test("what is written after the command is said on the side", () => {
  assert.equal(Commands.aside(`/btw ${question}`), question);
  assert.equal(Commands.aside("/btw "), "");
  assert.equal(Commands.aside("/btw"), undefined);
  assert.equal(Commands.aside(question), undefined);
});
