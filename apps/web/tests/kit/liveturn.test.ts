// A turn as it comes: what each event of the stream does to the work, and what waits for the user at its end.
import assert from "node:assert/strict";
import { test } from "node:test";

import { bool, parsed, text, written } from "../../src/kit/json.ts";
import { Live } from "../../src/kit/live.ts";
import { LiveTurn, OpenNeeds, type StreamEvent, type TurnEnd } from "../../src/kit/liveturn.ts";
import { dropFirst, prefix } from "../../src/kit/swift.ts";
import { Need, Question, Step, Work, WorkItem, WorkItemKind, WorkState } from "../../src/kit/work.ts";
import { Demo } from "./demo.ts";
import { conversation, home, now, place } from "./told.ts";

const s = Demo.scenario;
const page = s("files.page");

const event = (type: string, data: Record<string, unknown>): StreamEvent => ({ type, ...data });
const nextID = (needs: OpenNeeds): string | undefined => {
  const next = OpenNeeds.next(needs);
  return next && Need.id(next);
};

/** The request to give work on, as the server makes it of what the agent wrote, with the folder that it found. */
function asks(): OpenNeeds {
  const told = { agent: Demo.codex, title: s("work.title"), task: s("chat.delegate"), folder: "" };
  const item = {
    id: "ask_1", type: "mcp_approval_request", name: "give", arguments: written(told),
    action: { type: "delegate", about: s("chat.delegate"), workspace: null },
  };
  return OpenNeeds.read([item], "", home, Demo.now);
}

// The stream

test("a stream writes the answer as it comes", () => {
  let work = Live.work(conversation("idle"), home);
  let end: TurnEnd;
  ({ work } = LiveTurn.take(work, event("response.created", { response: { id: "resp_2", status: "in_progress" } }), home, now));
  assert.deepEqual(work.state, WorkState.working("Thinking"));
  assert.equal(work.response, "resp_2");
  const begun = { id: "m1", type: "message", status: "in_progress", role: "assistant", content: [] };
  ({ work } = LiveTurn.take(work, event("response.output_item.added", { item: begun }), home, now));
  assert.deepEqual(work.items, []);
  const answer = s("chat.answer");
  ({ work } = LiveTurn.take(work, event("response.output_text.delta", { item_id: "m1", delta: prefix(answer, 3) }), home, now));
  ({ work } = LiveTurn.take(work, event("response.output_text.delta", { item_id: "m1", delta: dropFirst(answer, 3) }), home, now));
  assert.deepEqual(work.items, [WorkItem.make("m1", WorkItemKind.answer(answer))]);
  assert.equal(LiveTurn.doing(work.state), "Writing");
  const output = [{ id: "m1", type: "message", role: "assistant", content: [{ type: "output_text", text: answer }] }];
  ({ work, end } = LiveTurn.take(work, event("response.completed", { response: { id: "resp_2", status: "completed", output } }), home, now));
  assert.deepEqual(end, { kind: "done" });
  assert.deepEqual(work.state, WorkState.done);
  assert.equal(work.changedAt, now);
});

test("a call shows what it does while it goes", () => {
  let work = Live.work(conversation("working"), home);
  const call = (status: string, about: string) => ({ id: "t1", type: "mcp_call", status, name: "Bash", action: { type: "execute", about } });
  ({ work } = LiveTurn.take(work, event("response.output_item.added", { item: call("in_progress", "") }), home, now));
  ({ work } = LiveTurn.take(work, event("response.mcp_call_arguments.done", { item_id: "t1", action: { type: "execute", about: Demo.command } }), home, now));
  assert.deepEqual(work.items, [WorkItem.make("t1", WorkItemKind.step(Step.make({ type: "execute", about: Demo.command, isNow: true })))]);
  assert.equal(LiveTurn.doing(work.state), `Running ${Demo.command}`);
  ({ work } = LiveTurn.take(work, event("response.output_item.done", { item: call("completed", Demo.command) }), home, now));
  assert.deepEqual(work.items, [WorkItem.make("t1", WorkItemKind.step(Step.make({ type: "execute", about: Demo.command })))]);
});

test("an approval ends the response and waits", () => {
  const file = `${place}/${page}`;
  const output = [
    { id: "t1", type: "mcp_call", status: "incomplete", name: "Bash", action: { type: "execute", about: Demo.command } },
    { id: "ask-t1", type: "mcp_approval_request", name: "Bash", action: { type: "execute", about: Demo.command, reason: "Resize needs it" }, always: null },
    { id: "ask-t2", type: "mcp_approval_request", name: "Write", action: { type: "edit", about: file, paths: [file] }, always: "Edits in this folder" },
  ];
  const ended = LiveTurn.take(Live.work(conversation("working"), home), event("response.completed", { response: { id: "resp_3", status: "completed", output } }), home, now);
  let work = ended.work;
  assert.ok(ended.end.kind === "waits", "it doesn't wait");
  let needs = ended.end.needs;
  assert.equal(OpenNeeds.input(needs), undefined);
  needs = OpenNeeds.allow(needs, "ask-t1");
  assert.equal(nextID(needs), "ask-t2");
  assert.equal(OpenNeeds.input(needs), undefined);
  needs = OpenNeeds.deny(needs, "ask-t2", "Not this one");
  assert.equal(OpenNeeds.next(needs), undefined);
  assert.deepEqual(OpenNeeds.input(needs), [
    { type: "mcp_approval_response", approval_request_id: "ask-t1", approve: true },
    { type: "mcp_approval_response", approval_request_id: "ask-t2", approve: false, reason: "Not this one" },
  ]);
  assert.equal(work.items.filter((item) => item.kind.kind === "need").length, 1);
});

test("a question is answered by its words", () => {
  const question = s("choice.question");
  const asked = {
    questions: [
      { question, options: [{ label: "North", description: "Closer" }, { label: "South" }] },
      { question: "When?", multiSelect: false, options: [{ label: "Saturday" }, { label: "Sunday" }] },
    ],
  };
  const call = { id: "ask-1", type: "function_call", call_id: "ask-1", name: "ask_user", arguments: written(asked) };
  let needs = OpenNeeds.read([call], "~/trip", home, now);
  const first = OpenNeeds.next(needs);
  assert.ok(first?.kind === "question", "no question");
  assert.deepEqual(first.question, Question.make({ id: "ask-1#0", text: question, options: [Question.option("North", "Closer"), Question.option("South")] }));
  needs = OpenNeeds.answer(needs, "ask-1#0", "North");
  assert.equal(nextID(needs), "ask-1#1");
  needs = OpenNeeds.answer(needs, "ask-1#1", "Sunday");
  const input = OpenNeeds.input(needs);
  assert.ok(input && input.length === 1);
  assert.ok(text(input[0], "type") === "function_call_output" && text(input[0], "call_id") === "ask-1");
  assert.deepEqual(parsed(text(input[0], "output")), { answers: { [question]: "North", "When?": "Sunday" } });
});

test("a stop, a steer and a failure end differently", () => {
  let work = Live.work(conversation("working"), home);
  let end: TurnEnd;
  work = LiveTurn.put(work, WorkItem.make("t1", WorkItemKind.step(Step.make({ type: "execute", about: Demo.command, isNow: true }))));
  const steered = { id: "r", status: "incomplete", incomplete_details: { reason: "steered" } };
  ({ work, end } = LiveTurn.take(work, event("response.incomplete", { response: steered }), home, now));
  assert.deepEqual(end, { kind: "steered" });
  assert.ok(WorkState.isWorking(work.state));
  const stopped = { id: "r", status: "cancelled", incomplete_details: null };
  ({ work, end } = LiveTurn.take(work, event("response.incomplete", { response: stopped }), home, now));
  assert.deepEqual(end, { kind: "stopped" });
  assert.deepEqual(work.state, WorkState.done);
  assert.deepEqual(work.items, [WorkItem.make("t1", WorkItemKind.step(Step.make({ type: "execute", about: Demo.command })))]);
  const failed = { id: "r2", status: "failed", error: { code: "server_error", message: "Claude Code stopped unexpectedly." } };
  ({ work, end } = LiveTurn.take(work, event("response.failed", { response: failed }), home, now));
  assert.deepEqual(end, { kind: "failed", message: "Claude Code stopped unexpectedly." });
  assert.deepEqual(work.items.at(-1), WorkItem.make("r2.error", WorkItemKind.answer("Claude Code stopped unexpectedly.")));
  // Nobody calls that done, until it goes on.
  assert.ok(work.wentWrong);
  work = Work.withState(work, WorkState.working("Working"));
  assert.ok(!work.wentWrong);
});

// What the app itself is called for

test("a call to the app is answered with what came of it", () => {
  const given = { svg: s("agent.look") };
  const asked = { questions: [{ question: s("choice.question"), options: [{ label: "North" }, { label: "South" }] }] };
  const output = [
    { id: "fc_1", type: "mcp_call", name: "set_look", status: "incomplete" },
    { id: "call_1", type: "function_call", call_id: "call_1", name: "set_look", arguments: written(given) },
  ];
  let needs = OpenNeeds.read(output, "", "", now, ["set_look"]);
  assert.deepEqual(OpenNeeds.open(needs), [{ id: "call_1", name: "set_look", arguments: given }]);
  assert.equal(OpenNeeds.input(needs), undefined);
  needs = OpenNeeds.put(needs, "unknown", "call_9");
  assert.equal(OpenNeeds.input(needs), undefined);
  needs = OpenNeeds.put(needs, s("chat.look_drawn"), "call_1");
  assert.deepEqual(OpenNeeds.open(needs), []);
  assert.deepEqual(OpenNeeds.input(needs), [{ type: "function_call_output", call_id: "call_1", output: s("chat.look_drawn") }]);

  // Next to a question, it waits for the user's answer too.
  const question = { id: "ask-1", type: "function_call", call_id: "ask-1", name: "ask_user", arguments: written(asked) };
  let both = OpenNeeds.read([...output, question], "", "", now, ["set_look"]);
  assert.ok(OpenNeeds.isSame(both, OpenNeeds.read([...output, question], "", "", now)));
  assert.ok(!OpenNeeds.isSame(both, needs) && !OpenNeeds.isSame(both, OpenNeeds.read([question], "", "", now)));
  both = OpenNeeds.put(both, "done", "call_1");
  assert.ok(OpenNeeds.input(both) === undefined && nextID(both) === "ask-1#0");
  both = OpenNeeds.answer(both, "ask-1#0", "North");
  assert.deepEqual(OpenNeeds.input(both)?.map((one) => text(one, "call_id")), ["call_1", "ask-1"]);
});

test("what was called of another app is left to it", () => {
  const asked = { questions: [{ question: s("choice.question"), options: [{ label: "North" }, { label: "South" }] }] };
  const other = { id: "call_2", type: "function_call", call_id: "call_2", name: "ring", arguments: "{}" };
  const own = { id: "call_1", type: "function_call", call_id: "call_1", name: "set_look", arguments: "{}" };
  // Nothing of it is done here, not even what this app could do: the agent called another app.
  let needs = OpenNeeds.read([own, other], "", "", now, ["set_look"]);
  needs = OpenNeeds.put(needs, "done", "call_1");
  assert.equal(OpenNeeds.input(needs), undefined);

  // Once the user decides something here, the other app's call is told that it wasn't done.
  const question = { id: "ask-1", type: "function_call", call_id: "ask-1", name: "ask_user", arguments: written(asked) };
  let both = OpenNeeds.read([other, question], "", "", now, ["set_look"]);
  assert.ok(OpenNeeds.open(both).length === 0 && OpenNeeds.input(both) === undefined);
  both = OpenNeeds.answer(both, "ask-1#0", "South");
  const input = OpenNeeds.input(both);
  assert.ok(input);
  assert.deepEqual(input[0], { type: "function_call_output", call_id: "call_2", output: OpenNeeds.elsewhere });
  assert.deepEqual(input.map((one) => text(one, "call_id")), ["call_2", "ask-1"]);
});

// What the Personal Agent asks a yes for

test("the yes takes the chosen folder along", () => {
  const answer = (change?: unknown, always = false): unknown => OpenNeeds.input(OpenNeeds.allow(asks(), "ask_1", always, change))?.[0];
  assert.deepEqual(answer(), { type: "mcp_approval_response", approval_request_id: "ask_1", approve: true });
  const chosen = answer({ folder: `${home}/shop` });
  assert.ok(bool(chosen, "approve") === true && bool(chosen, "always") === undefined);
  assert.deepEqual(parsed(text(chosen, "arguments")), { folder: `${home}/shop` });
  // A new folder is no folder at all to the server.
  assert.equal(text(answer({ folder: null }, true), "arguments"), '{"folder":null}');
  assert.equal(bool(answer(undefined, true), "always"), true);
});

