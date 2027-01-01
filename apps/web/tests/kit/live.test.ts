// What a server answers, made of the scenario's words, and what the client makes of it.
import assert from "node:assert/strict";
import { test } from "node:test";

import { Attachment } from "../../src/kit/attachment.ts";
import { date } from "../../src/kit/json.ts";
import { inWords, Live } from "../../src/kit/live.ts";
import { LiveTurn } from "../../src/kit/liveturn.ts";
import { Remembering } from "../../src/kit/remembering.ts";
import { Thinking } from "../../src/kit/thinking.ts";
import { UsageLimit } from "../../src/kit/usage.ts";
import { DiffLine, SideTask, Step, WorkItem, WorkItemKind, WorkState } from "../../src/kit/work.ts";
import { Demo } from "./demo.ts";
import { conversation, home, now, place, seconds, trip } from "./told.ts";

const s = Demo.scenario;
const [plan, note, page, project] = [s("files.plan"), s("files.note"), s("files.page"), s("folders.project")];
const taipei = "Asia/Taipei";

const step = (item: WorkItem | undefined): Step | undefined => (item?.kind.kind === "step" ? item.kind.step : undefined);
const said = (id: string): WorkItem => WorkItem.make(id, WorkItemKind.said(id, false));
const ids = (items: readonly { id: string }[]): string[] => items.map((item) => item.id);

// Paths and names

test("paths are told as the user reads them", () => {
  assert.equal(Live.short(place, home), `~/${trip}`);
  assert.equal(Live.short(home, home), "~");
  assert.equal(Live.short("/opt/tools", home), "/opt/tools");
  assert.equal(Live.full(`~/${trip}`, home), place);
  assert.equal(Live.told(`${place}/${page}`, place, home), page);
  assert.equal(Live.told(`${home}/shop/list.md`, place, home), "~/shop/list.md");
});

test("a path in a talk is found from its folder", () => {
  assert.equal(Live.whole(page, `~/${trip}`, home), `${place}/${page}`);
  assert.equal(Live.whole(`../${page}`, place, home), `${home}/${project}/${page}`);
  assert.ok(Live.whole(`/tmp/${page}`, `~/${project}`, home) === `/tmp/${page}` && Live.whole(`~/${page}`, "", home) === `${home}/${page}`);
  assert.equal(Live.whole(page, "", home), undefined);
});

test("a link in a talk names a file, wherever it leads in it", () => {
  const linked = (link: string, folder = place) => Live.linked(link, folder, home);
  for (const link of [page, `${page}:12`, `${page}:12-20`, `${page}#L12`, `${page}#L12-L20`, `${place}/${page}:3:7`, `file://${place}/${page}`]) assert.equal(linked(link), `${place}/${page}`, link);
  assert.equal(linked("a%20list.md"), `${place}/a list.md`);
  assert.equal(linked("100%.md"), `${place}/100%.md`);
  // Whoever works in no folder has to tell the whole path.
  assert.equal(linked(page, ""), undefined);
  // A link that an agent made up to keep the page busy is read at once. It took hours once.
  assert.ok(linked(`a${"#0".repeat(200)}\n`)?.startsWith(`${place}/a#0`));
  for (const link of ["https://hotels.example.com/", "mailto:mia@example.com", "#rooms", ""]) assert.equal(linked(link), undefined, link);
});

test("sessions from a terminal leave out what work goes on with", () => {
  const path = `${home}/${project}`;
  const json = {
    id: "claude-code",
    sessions: [
      { id: "s-1", title: s("work.title"), updated_at: 1798048276 },
      { id: "s-2", title: "", updated_at: 1798040000 },
      { id: "s-3", title: s("work.subtask") },
    ],
  };
  const all = Live.sessions(json, "claude-code", path, home, new Set());
  assert.deepEqual(ids(all), ["s-1", "s-2"]);
  assert.ok(all[0]?.title === s("work.title") && all[0].folder === `~/${project}` && all[0].path === path);
  assert.equal(all[1]?.title, "A session without a name");
  assert.deepEqual(ids(Live.sessions(json, "claude-code", path, home, new Set(["s-1"]))), ["s-2"]);
});

// Agents and this computer

test("keys become devices", () => {
  assert.deepEqual(Live.scopes("filesOnly"), ["shared:write", "uploads:write"]);
});

test("who a leaving device let in leaves too", () => {
  assert.ok(inWords([]) === "" && inWords(["a"]) === "a" && inWords(["a", "b"]) === "a and b" && inWords(["a", "b", "c"]) === "a, b, and c");
});

// Work

test("a helper is told apart from a command", () => {
  const told = {
    id: "conv_2", object: "conversation", created_at: 1_798_040_000, metadata: { agent: "claude-code" },
    agent: {
      name: "claude-code", status: "working",
      background: [
        { id: "t1", description: "npm run dev", status: "in_progress", kind: "command" },
        { id: "t2", description: s("work.helper"), status: "in_progress", kind: "agent" },
        { id: "t3", description: "Waits", status: "in_progress" },
      ],
    },
  };
  const tasks = Live.work(told, home).background;
  assert.deepEqual(tasks.map((task) => task.kind), ["command", "agent", undefined]);
  assert.deepEqual(tasks.map((task) => SideTask.isHelper(task)), [false, true, false]);
  // A helper goes by what its agent calls it, whole: that is no command with a part that counts.
  assert.equal(tasks[1] && SideTask.name(tasks[1]), s("work.helper"));
});

test("what a helper did is told as its agent's own steps", () => {
  const file = `${place}/${page}`;
  const going = {
    id: "t2", object: "conversation.background", description: s("work.helper"), status: "in_progress", kind: "agent",
    output: s("work.helper_says"), asked: s("work.subtask"),
    steps: [
      { type: "read", about: file, paths: [file], status: "completed" },
      { type: "execute", about: "ls", status: "in_progress" },
    ],
  };
  const told = Live.wrote(going, place, home);
  assert.ok(told.asked === s("work.subtask") && told.output === s("work.helper_says") && !told.isOver);
  assert.deepEqual(told.steps.map((one) => one.type), ["read", "execute"]);
  // A path is told from the folder of the work, as in its talk.
  assert.deepEqual(told.steps.map((one) => one.about), [page, "ls"]);
  assert.deepEqual(told.steps.map((one) => one.isNow), [false, true]);
  assert.deepEqual(told.steps[0]?.files, [file]);
  assert.equal(SideTask.doing(told), "Running ls");
  // One that is at no step is at what it said last. One that is over says so, for a while.
  const done = {
    id: "t2", status: "completed", kind: "agent", output: `…\n${s("work.helper_found")}\n`,
    steps: [{ type: "execute", about: "ls", status: "completed" }],
  };
  const over = Live.wrote(done, place, home);
  assert.ok(over.isOver && over.asked === undefined && SideTask.doing(over) === s("work.helper_found"));
  // A command tells only what it wrote, and one that tells nothing tells nothing.
  const wrote = Live.wrote({ id: "t1", status: "in_progress", kind: "command", output: "one\ntwo\n" }, place, home);
  assert.deepEqual(wrote, { output: "one\ntwo\n", steps: [], isOver: false });
  assert.deepEqual(Live.wrote({ id: "t3", status: "in_progress", output: null }, place, home), { steps: [], isOver: false });
});

test("a conversation becomes a piece of work", () => {
  const work = Live.work(conversation("idle"), home);
  assert.equal(work.id, "conv_1");
  assert.equal(work.title, s("work.title"));
  assert.equal(work.agent, "claude-code");
  assert.equal(work.folder, `~/${trip}`);
  assert.equal(work.project, `~/${trip}`);
  assert.deepEqual(work.moreFolders, ["~/shop"]);
  assert.equal(work.permissions, "auto-accept-edits");
  assert.equal(work.effort, "high");
  assert.equal(work.context, 0.38);
  assert.equal(work.plan, 0.62);
  assert.deepEqual(work.background.map((task) => task.title), ["npm run dev"]);
  assert.deepEqual(work.state, WorkState.done);
  assert.equal(work.response, "resp_1");
  assert.ok(WorkState.isWorking(Live.work(conversation("working"), home).state));
  assert.deepEqual(Live.work(conversation("asleep", null), home).state, WorkState.idle);
  const usage = Live.usage(conversation("idle"));
  assert.equal(usage.plan, "max");
  assert.deepEqual(usage.limits, [UsageLimit.make("session", { used: 62, resetsAt: 1_798_050_000_000 })]);
  assert.equal(usage.limits[0] && UsageLimit.resets(usage.limits[0], { timeZone: "UTC", now }), "Resets in 33 min, at 18:20");
});

test("work without a folder of the user's is told so", () => {
  const told = conversation("idle");
  const work = Live.work({ ...told, agent: { ...told.agent, workspace: `${home}/.starfen/workspaces/conv_1` } }, home);
  assert.equal(work.project, "");
  assert.equal(work.folder, "Temporary folder");
});

test("work knows that its folder is away", () => {
  const work = (agent: unknown) => Live.work({ id: "conv_1", agent }, home);
  assert.equal(work({ status: "idle", workspace_trashed_at: Demo.now / 1000 }).folderAwaySince, Demo.now);
  assert.equal(work({ status: "idle" }).folderAwaySince, undefined);
});

test("a list tells what went wrong too", () => {
  const error = { code: "server_error", message: "Claude Code stopped unexpectedly." };
  const work = Live.work({ ...conversation("idle"), agent: { name: "claude-code", status: "idle", response: "resp_1", error } }, home);
  assert.ok(work.wentWrong);
  assert.deepEqual(work.state, WorkState.done);
  assert.ok(!Live.work(conversation("idle"), home).wentWrong);
});

test("metadata is sent whole when one part changes", () => {
  // The server replaces metadata, so a change takes the rest along, or the title and the folder are lost.
  const kept = conversation("idle");
  const changed = Live.metadata(kept, { effort: "high" });
  assert.equal(changed["effort"], "high");
  assert.equal(changed["title"], s("work.title"));
  assert.ok(changed["agent"] === "claude-code" && changed["session"] === "s1" && changed["permissions"] === "auto-accept-edits");
  // An empty value takes its part out.
  assert.equal(Live.metadata(kept, { permissions: "" })["permissions"], undefined);
  assert.deepEqual(Live.metadata({ id: "conv_2" }, { effort: "low" }), { effort: "low" });
});

test("numbers that no clock or file has do no harm", () => {
  // A time beyond any calendar is no time: the seconds since then would not fit a whole number.
  assert.ok(date(1e300) === undefined && date(-1e300) === undefined);
  assert.equal(date(1_798_048_304), 1_798_048_304_000);
  // A diff that claims to begin at the last number there is still counts on.
  const lines = Live.diff("@@ -1,2 +9223372036854775807,2 @@\n+one\n+two\n same");
  assert.ok(lines.length === 3 && lines[0] && lines[1]?.number === lines[0].number + 1);
  // What was used can't be less than nothing, whatever the server counted.
  const work = Live.work({ id: "conv_1", agent: { context: { used: -1e300, limit: 200_000 }, quota: { limits: [{ used: -1e300 }] } } }, home);
  assert.ok(work.context === 0 && work.plan === 0);
});

// What was said and done

test("a history becomes the stream", () => {
  const file = `${place}/${page}`;
  const made = "+<h1>Sea days</h1>\n+<p>Two beaches.</p>";
  const edited = "@@ -1,2 +1,3 @@\n <h1>Sea days</h1>\n-<p>Two beaches.</p>\n+<p>Two beaches, three hotels.</p>\n+<ul></ul>";
  const failed = { type: "mcp_tool_execution_error", content: [{ type: "text", text: "npm: not found\nmore" }] };
  const items = [
    { id: "u1", type: "message", role: "user", content: [{ type: "input_text", text: s("work.about") }] },
    { id: "r1", type: "reasoning", summary: [{ type: "summary_text", text: s("work.thought") }] },
    { id: "c1", type: "mcp_call", status: "completed", name: "Read", action: { type: "read", about: `${place}/${plan}`, paths: [`${place}/${plan}`, `${place}/${note}`] } },
    { id: "c2", type: "mcp_call", status: "completed", name: "Write", action: { type: "edit", about: file, paths: [file], changes: [{ type: "create_file", path: file, diff: made }] } },
    { id: "c3", type: "mcp_call", status: "failed", name: "Bash", action: { type: "execute", about: Demo.command }, error: failed },
    { id: "a1", type: "message", role: "assistant", content: [{ type: "output_text", text: s("work.both_done") }] },
    { id: "u2", type: "message", role: "user", at: 1_798_047_000, content: [{ type: "input_image", file_id: "file-1" }, { type: "input_text", text: Demo.addHotels }] },
    { id: "c4", type: "mcp_call", status: "completed", name: "TodoWrite", action: { type: "todo", about: "- [x] The map\n- [ ] The hotels\n- [ ] The pier" } },
    { id: "c5", type: "mcp_call", status: "in_progress", name: "Edit", action: { type: "edit", about: file, paths: [file], changes: [{ type: "update_file", path: file, diff: edited }] } },
    { id: "x1", type: "starfen:model_switch" },
  ];
  const history = Live.history(items, place, home);
  assert.deepEqual(ids(history.items), ["u1", "r1", "c1", "c2", "c3", "a1", "u2", "c4", "c5"]);
  assert.deepEqual(history.items[0]?.kind, WorkItemKind.said(s("work.about"), false));
  assert.deepEqual(history.items[1]?.kind, WorkItemKind.thought(s("work.thought")));
  const [read, write, ran, todo, edit] = [2, 3, 4, 7, 8].map((index) => step(history.items[index]));
  assert.ok(read && write && ran && todo && edit, "the calls are not steps");
  // A step has the paths of its files too, so that each of them can be looked at.
  assert.ok(read.type === "read" && read.about === plan && read.more === "and 1 more");
  assert.deepEqual([read.files, write.files, ran.files], [[`${place}/${plan}`, `${place}/${note}`], [file], []]);
  assert.ok(write.type === "create" && write.about === page && write.added === 2 && write.removed === undefined);
  assert.ok(ran.about === Demo.command && ran.problem === "npm: not found");
  assert.equal(todo.about, "1 of 3 done");
  assert.ok(edit.isNow && Step.verb(edit) === "Editing" && edit.added === 2 && edit.removed === 1);
  assert.equal(LiveTurn.stepDoing(edit), `Editing ${page}`);
  // What came with it is told beside the words, and not as words.
  assert.deepEqual(history.items[6]?.kind, WorkItemKind.said(Demo.addHotels, false));
  assert.deepEqual(history.items[6]?.files, [Attachment.make({ id: "u2.0", file: "file-1", name: "Picture", isPicture: true })]);
  assert.deepEqual(history.items[0]?.files, []);
  assert.deepEqual(ids(history.checkpoints), ["u1", "u2"]);
  assert.equal(history.checkpoints[1]?.time, 1_798_047_000_000);
  assert.equal(history.checkpoints[0]?.time, undefined);
  assert.deepEqual(history.progress, { done: 1, total: 3 });
  // Only what changed since the user last spoke.
  assert.deepEqual(history.changes.map((change) => change.path), [page]);
  assert.equal(history.changes[0]?.isNew, false);
  assert.deepEqual(history.changes[0]?.lines, [
    DiffLine.make(1, "<h1>Sea days</h1>"), DiffLine.make(2, "<p>Two beaches.</p>", "removed"),
    DiffLine.make(2, "<p>Two beaches, three hotels.</p>", "added"), DiffLine.make(3, "<ul></ul>", "added"),
  ]);
  assert.deepEqual(Live.history(items, place, home, { isGiven: true }).items[0]?.kind, WorkItemKind.task(s("work.about")));
  // From an earlier point, all that changed since then: the page that was made, and then edited.
  const whole = Live.history(items, place, home, { since: "u1" }).changes;
  assert.deepEqual(whole.map((change) => change.path), [page]);
  assert.ok(whole[0]?.isNew && whole[0].added === 4 && whole[0].removed === 1);
  assert.deepEqual(Live.history(items, place, home, { since: "nothing" }).changes, history.changes);
});

test("only a summary that was made is told", () => {
  const told = (status: Record<string, string>) => Live.item({ id: "c1", type: "compaction", summary: [], ...status }, "", "")?.kind.kind;
  assert.equal(told({ status: "in_progress" }), undefined);
  assert.equal(told({ status: "incomplete" }), undefined);
  assert.equal(told({ status: "completed" }), "thought");
  assert.equal(told({}), "thought");
});

test("what is read from further back is put above work that goes on", () => {
  // The window shows the last of the history, and after it an answer that is still on its way.
  const shown = [said("item_3"), said("item_4"), said("local.u.1"), said("live_1")];
  // More was asked for, and the history was read from further back. The turn that goes on isn't in it yet.
  const read = [said("item_1"), said("item_2"), said("item_3"), said("item_4")];
  assert.deepEqual(ids(Live.joined(shown, read)), ["item_1", "item_2", "item_3", "item_4", "local.u.1", "live_1"]);
  // Nothing further back was read, or nothing of it is shown: then what is shown stays as it is.
  assert.deepEqual(Live.joined(shown, read.slice(-2)), shown);
  assert.deepEqual(Live.joined(shown, [said("item_8"), said("item_9")]), shown);
  assert.deepEqual(Live.joined(shown, []), shown);
  assert.deepEqual(Live.joined([], read), []);
  // What the app put first by itself doesn't hide where the two meet, and nothing is shown twice.
  const own = [said("local.u.0"), ...shown];
  assert.deepEqual(ids(Live.joined(own, read)), ["item_1", "item_2", "local.u.0", "item_3", "item_4", "local.u.1", "live_1"]);
});

test("what waits for a yes is not told as done", () => {
  // The server gives a call that needs a yes as one that isn't complete, and asks right after it.
  const call = { id: "toolu_1", type: "mcp_call", status: "incomplete", name: "Bash", action: { type: "execute", about: "ls" } };
  const waits = Live.step(call, "/work/trip", "/work");
  assert.ok(waits.isUnfinished);
  assert.equal(Step.words(waits, true), "Wants to run");
  assert.equal(Step.words(waits), "Wanted to run");
  assert.equal(Step.words(Live.step({ type: "mcp_call", status: "completed", action: { type: "execute", about: "ls" } }, "", ""), true), "Ran");
  // A plan is made by being shown, whatever is said to it.
  assert.equal(Step.words(Live.step({ type: "mcp_call", status: "incomplete", action: { type: "plan", about: "## Plan" } }, "", ""), true), "Planned");
});

test("an answered question says what was answered", () => {
  const asked = '{"questions":[{"question":"Which beach?","options":[{"label":"North"},{"label":"South"}]},{"question":"Which day?"}]}';
  const call = (output: string) => ({
    id: "toolu_2", type: "mcp_call", status: "completed", name: "AskUserQuestion",
    action: { type: "ask", about: "Which beach?" }, arguments: asked, output,
  });
  const told = 'User has answered your questions: "Which beach?"="North", "Which day?"="Saturday". You can now continue with the user\'s answers in mind.';
  assert.equal(Live.step(call(told), "", "").answer, "North · Saturday");
  // An answer that the user typed may hold quotes of its own, in the middle or at the end of what was told.
  const typed = 'User has answered your questions: "Which beach?"="The "north" one", "Which day?"="The day "after"". You can now continue with the user\'s answers in mind.';
  assert.equal(Live.step(call(typed), "", "").answer, 'The "north" one · The day "after"');
  // Without the sentence after it, the answer ends at the last quote.
  assert.equal(Live.step(call('"Which day?"="Sunday"'), "", "").answer, "Sunday");
  // Another agent's words for it aren't guessed at.
  assert.equal(Live.step(call("The user picked the first one."), "", "").answer, "");
});

test("a change that did not happen is not among the changes", () => {
  const path = `${s("folders.site")}/${page}`;
  const change = { type: "update_file", path: `/work/trip/${path}`, diff: "@@ -1 +1 @@\n-old\n+new" };
  const call = (status: string) => ({ type: "mcp_call", status, action: { type: "edit", paths: [`/work/trip/${path}`], changes: [change] } });
  assert.deepEqual(Live.changes([call("completed")], "/work/trip", "/work").map((one) => one.path), [path]);
  assert.deepEqual(Live.changes([call("incomplete"), call("failed")], "/work/trip", "/work"), []);
});

test("what the user did not allow is not a failure", () => {
  const call = (words: string) => ({
    id: "c1", type: "mcp_call", status: "failed", action: { type: "execute", about: Demo.command },
    error: { type: "mcp_tool_execution_error", content: [{ type: "text", text: words }] },
  });
  // The server tells the agent so, and Claude Code says it in its own words when it ran in a terminal.
  const refusals = ["The user said no.", "The user said no, and wrote this instead: later", "The user doesn't want to proceed with this tool use. The tool use was rejected."];
  for (const words of refusals) {
    const refused = Live.step(call(words), place, home);
    assert.ok(Step.wasRefused(refused) && refused.problem === Step.saidNo);
  }
  // What really failed says why, without the marks that color it in a terminal.
  const failed = Live.step(call("\u{1B}[31m✗\u{1B}[0m every link opens\n\u{1B}[1mTests:\u{1B}[0m 1 failed"), place, home);
  assert.ok(!Step.wasRefused(failed) && failed.problem === "✗ every link opens");
});

test("a plan is told by its first words", () => {
  const made = { id: "c1", type: "mcp_call", status: "completed", action: { type: "plan", about: "## The plan\n\n1. **First** the pier\n2. Then the links" } };
  assert.equal(Live.step(made, place, home).about, "The plan");
});

// The Personal Agent

test("the Personal Agent is read from its route", () => {
  const notes = [
    { id: "find", name: "Find a note", on: true, changes: false, always: false },
    { id: "write", name: "Write a note", on: true, changes: true, always: true },
    { id: "send", name: "Send", on: false },
  ];
  const json = {
    id: "personal", name: "Starfen", called: s("agent.name"), emoji: s("agent.emoji"),
    calls: s("owner.nickname"), conversation: "conv_home", ready: true,
    next: { at: seconds + 3600, since: 1, title: "Look for train news" },
    automations: {
      tidy: { title: "Tidy up its memory", when: "Every day at 4:30", at: "04:30", on: true, built_in: true, next: seconds + 90000, last: null },
      news: { title: "Look for train news", when: "Once, today", on: true, built_in: false, next: seconds + 3600, last: seconds - 3600 },
    },
    scopes: [
      { id: "memory", name: "Memory", description: "What you told it", on: true, level: "free", tools: [] },
      { id: "agents", name: "Agents", description: "Gives work on", on: true, level: "ask", tools: [] },
      { id: "computer", name: "Its computer", description: "", on: false, level: "free", tools: [] },
      { id: "mcp_notes", name: "Notes", on: true, level: "ask", tools: notes },
    ],
    models: [
      { id: "home/big", name: s("models.strong"), provider: "home", model: "big" },
      { id: "home/local", name: s("models.local"), provider: "home", model: "local", ready: false },
    ],
    settings: { wake: { min: 15, max: 720 }, contact: { min: 60, max: 600 }, looks_around: false, strong: ["home/big"], fast: ["home/local", "gone"], patience: 5 },
  };
  const connections = [{ id: "mcp_notes", name: "Notes", status: "connected", command: "notes-server" }];
  const agent = Live.personal(json, { now, connections, zone: taipei });
  assert.equal(agent.name, s("agent.name"));
  assert.ok(agent.emoji === s("agent.emoji") && agent.calls === s("owner.nickname"));
  assert.equal(agent.next, now + 3_600_000);
  assert.equal(agent.nextTitle, "look for train news");
  assert.deepEqual([agent.thinking.strong, agent.thinking.fast, agent.thinking.patience], [["home/big"], ["home/local", "gone"], 5]);
  assert.deepEqual(agent.thinking.models.map((model) => model.name), [s("models.strong"), s("models.local")]);
  assert.deepEqual(agent.thinking.models.map((model) => model.isReady), [true, false]);
  assert.ok(Thinking.canThink(agent.thinking));
  assert.ok(agent.shortestSleep === 15 && agent.longestSleep === 720 && !agent.looksAround);
  assert.ok(agent.speaksEvery === 60 && agent.silentFor === 600);
  assert.deepEqual(ids(agent.plans), ["news", "tidy"]);
  assert.ok(agent.plans[1]?.isOwn && agent.plans[1].time === "04:30" && agent.plans[1].detail === "every day at 4:30");
  assert.deepEqual(agent.wakes.map((wake) => wake.isQuiet), [true, false]);
  assert.deepEqual(agent.scopes.map((scope) => scope.trust), ["decide", "ask", "off"]);
  assert.deepEqual(agent.services.map((service) => service.name), ["Notes"]);
  assert.deepEqual(agent.services[0]?.tools.map((tool) => tool.trust), ["look", "decide", "off"]);
  assert.equal(Live.personal({ id: "personal", name: "Starfen", called: null }, { now, zone: taipei }).name, "Starfen");
  assert.deepEqual(Live.patch("decide"), { on: true, level: "free" });
});

test("a plan is read with the times it comes at", () => {
  const [soon, before] = [seconds + 3600, seconds - 3600];
  const json = {
    id: "personal", name: "Starfen",
    automations: {
      news: { title: s("plans.news"), when: "On weekdays at 8:00", on: true, built_in: false, next: soon, last: before, times: [soon, soon + 86400] },
      tea: { title: s("plans.make_tea"), when: "Once, today", on: true, built_in: false, next: soon + 60, last: null },
      // One that is switched off doesn't come, and a server that wasn't asked tells no times.
      off: { title: s("plans.remind"), when: "Every day at 9:00", on: false, built_in: false, next: soon + 120, last: null, times: [] },
      old: { title: s("plans.tidy_title"), when: "Every day at 4:30", on: true, built_in: true, next: soon + 180, last: null },
      gone: null,
    },
  };
  const plans = Live.personal(json, { now, zone: taipei }).plans;
  const [news, tea, off, old] = plans;
  assert.deepEqual(ids(plans), ["news", "tea", "off", "old"]);
  assert.ok(news && tea && off && old);
  assert.deepEqual(news.times, [soon * 1000, (soon + 86400) * 1000]);
  assert.ok(news.next === soon * 1000 && news.last === before * 1000);
  assert.ok(tea.times.length === 0 && tea.next === (soon + 60) * 1000 && tea.last === undefined);
  assert.ok(off.times.length === 0 && !off.isOn && old.times.length === 0);
});

test("a server tells what of a plan can be changed", () => {
  const next = Demo.at(16, 0) / 1000;
  const plans = Live.personal({
    id: "personal", name: "Starfen",
    automations: {
      daily: { title: s("plans.tidy_title"), task: s("plans.tidy"), when: "Every day at 4:30", cron: "30 4 * * *", on: true, next, last: null },
      once: { title: s("plans.make_tea"), task: s("plans.remind"), when: "Once", cron: null, on: true, next, last: null },
      old: { title: s("plans.news"), when: "Every day at 9:00", on: true, built_in: false, next, last: null },
    },
  }, { now: Demo.now, zone: Demo.timeZone }).plans;
  const named = (id: string) => plans.find((one) => one.id === id);
  const daily = named("daily");
  assert.ok(daily?.canChange && !daily.isOwn && daily.task === s("plans.tidy") && daily.cron === "30 4 * * *");
  assert.equal(named("once")?.canChange, true);
  // A server from before doesn't tell its cron, and takes no changes to it.
  assert.equal(named("old")?.canChange, false);
});

test("what it does without asking is known", () => {
  const agent = (level: string, always: boolean) => {
    const tools = [{ id: "give", name: "Give work", on: true, changes: true, always }, { id: "stop", name: "Stop work", on: true, changes: true, always: false }];
    return Live.personal({ id: "personal", name: "Starfen", scopes: [{ id: "agents", name: "Agents", on: true, level, tools }] }, { now, zone: taipei });
  };
  assert.deepEqual(agent("ask", true).scopes[0]?.unasked, ["give"]);
  assert.deepEqual(Live.patch("off"), { on: false });
  // "Ask first" also takes back every "always".
  assert.deepEqual(Live.patch("ask"), { on: true, level: "ask", always: null });
  assert.deepEqual(Live.patch("look"), { on: true, level: "look" });
});

test("a server tells the ways there are to remember", () => {
  const told = (way: string, from: string[] = []) => ({
    way, chosen: true, from,
    ways: ["timeline", "topics", "direct"].map((id) => ({ id, name: `${id.slice(0, 1).toUpperCase()}${id.slice(1)}`, about: "", folder: `/memory/${id}` })),
  });
  const memory = Remembering.read(told("topics", ["timeline"]));
  assert.ok(memory?.way === "topics" && Remembering.present(memory)?.name === "Topics" && Remembering.present(memory)?.folder === "/memory/topics");
  assert.ok(memory.isChosen);
  assert.deepEqual(ids(memory.ways), ["timeline", "topics", "direct"]);
  assert.equal(Remembering.sources(memory), "Timeline");
  // They are named in their usual order, and one that nobody knows is left out.
  const several = Remembering.read(told("direct", ["topics", "timeline", "gone"]));
  assert.equal(several && Remembering.sources(several), "Timeline and Topics");
  const none = Remembering.read(told("direct"));
  assert.ok(none && Remembering.sources(none) === undefined);
  // A server from before says nothing about it.
  assert.ok(Remembering.read(null) === undefined && Remembering.read({ way: "timeline" }) === undefined);
  assert.equal(Live.personal({ id: "personal", name: "Starfen" }, { now, zone: taipei }).memory, undefined);
  assert.equal(Live.personal({ id: "personal", name: "Starfen", memory: told("direct") }, { now, zone: taipei }).memory?.way, "direct");
});

// Files and what was found


