// The world of `scenarios/` as the Mac app's tests have it: Mia, her Personal Agent, and the trip
// they plan, at a few moments of one morning. The calendar of its plans is not worked out here.

import { Attachment } from "../../src/kit/attachment.ts";
import { Command } from "../../src/kit/commands.ts";
import { Plan, Wake } from "../../src/kit/personal.ts";
import { Approval, DiffLine, FileChange, Need, Question, Step, Work, WorkItem, WorkItemKind, WorkState, type SideTask } from "../../src/kit/work.ts";
import { Computer } from "../../src/kit/world.ts";
import { scenario } from "../scenario.ts";

/** A moment in the made-up morning: the same world, a few minutes apart. */
export type DemoMoment = "working" | "approval" | "question" | "done" | "handover";

const s = scenario();
const day = 86_400_000;

export const Demo = {
  scenario: s,
  /** Thursday, December 24, at 9:41 in the morning, where Mia lives. */
  now: Date.UTC(2026, 11, 24, 1, 41),
  timeZone: "Asia/Taipei",

  claudeCode: "claude-code",
  codex: "codex",
  openCode: "opencode",
  tripSite: "conv_site",
  resize: "conv_photos",
  packing: "conv_packing",
  form: "conv_form",
  /** Where the made-up Mac is in the network at home, and in another one that nobody allowed yet. */
  nearby: "http://192.168.1.23:7827",
  otherNetwork: "http://10.0.0.8:7827",

  /** What Mia asked for after the first pages were built. */
  addHotels: `Add the hotels from ${s("files.sheet")}.`,
  /** What the Personal Agent tells the Working Agent, word for word. */
  task: "Build the trip site: a map with both beaches, and how to get there from the station.",
  command: "npm install sharp",
  reason: "I need sharp to resize them.",

  /** A time of that day. Where Mia lives, the clock is never set forth or back. */
  at(hour: number, minute: number, daysAgo = 0): number {
    return Date.UTC(2026, 11, 24 - daysAgo, hour - 8, minute);
  },

  /** What a new computer of its own can be like. */
  offer: {
      system: "Debian with a desktop", about: "A browser, a terminal, and room for files", new: { cpus: 4, memoryGB: 4, diskGB: 40 },
      smallest: { cpus: 1, memoryGB: 1, diskGB: 40 }, largest: { cpus: 10, memoryGB: 24, diskGB: 2000 },
    },

  works(moment: DemoMoment = "working"): Work[] {
    const works = [
      tripSite(moment),
      resize(moment),
      Work.make({
        id: Demo.packing, title: "Packing list", agent: Demo.openCode, folder: trip, project: trip, model: s("models.local"), effort: "medium",
        permissions: "auto-accept-edits", state: WorkState.done, changedAt: Demo.at(9, 12), cost: 0.42,
        items: [
          WorkItem.make("p1", WorkItemKind.step(step("read", s("files.note")))),
          WorkItem.make("p2", WorkItemKind.step(step("create", s("skill.more"), { added: 14 }))),
          WorkItem.make("p3", WorkItemKind.answer("Done. 14 things to pack, and the hat is on it.")),
        ],
      }),
      Work.make({
        id: Demo.form, title: "Fix the form", agent: Demo.claudeCode, folder: "~/shop", project: "~/shop", model: opus, effort: "high",
        permissions: "approval-required", state: WorkState.done, changedAt: Demo.now - day,
      }),
    ];
    // What a message can begin with is the agent's own to say, so each work of it has the same.
    return works.map((work) => (work.agent === Demo.claudeCode ? { ...work, commands: Demo.commands() } : work));
  },

  work(id: string, moment: DemoMoment = "working"): Work | undefined {
    return Demo.works(moment).find((work) => work.id === id);
  },

  /** What a message to Claude Code can begin with: one that needs more words, one with another name too, and one with a long name. */
  commands(): Command[] {
    return [
      Command.make(s("commands.first"), { hint: s("commands.first_hint"), about: s("commands.first_about") }),
      Command.make(s("commands.second"), { aliases: [s("commands.second_alias")], about: s("commands.second_about") }),
      Command.make(s("commands.third"), { about: s("commands.third_about") }),
    ];
  },

  changes(): FileChange[] {
    return [
      FileChange.make({
        path: page, added: 4, removed: 1,
        lines: [
          DiffLine.make(39, '<li data-pin="north">North beach</li>'),
          DiffLine.make(40, '<li data-pin="south">South</li>', "removed"),
          DiffLine.make(40, '<li data-pin="south">South beach</li>', "added"),
          DiffLine.make(41, '<li data-pin="A">Sea view room</li>', "added"),
          DiffLine.make(42, '<li data-pin="B">Garden room</li>', "added"),
        ],
      }),
      FileChange.make({ path: "style.css", added: 18 }),
      FileChange.make({ path: "hotels.json", isNew: true }),
    ];
  },

  computer(moment: DemoMoment = "working"): Computer {
    const part = (number: number, text: string, x: number, y: number, width: number, height: number) => ({ number, text, spot: { x, y, width, height } });
    // Its computer was off on one of these nights, so there is no copy of that.
    const night = Demo.at(3, 0);
    return Computer.make({
      id: "computer_1", name: `${fen}’s computer`, system: "Debian", isOn: true, doing: "looking for a room", turn: "agent", cpus: 4,
      memoryGB: 4, diskUsedGB: 12, diskGB: 40, page: s("page.title"),
      parts: [
        part(31, `entry “Name”: **“${owner}”**`, 0.647, 0.3988, 0.241, 0.0675),
        part(32, "password “Password”: **empty**", 0.647, 0.5289, 0.241, 0.0675),
        part(33, "check box “Remember me”, off", 0.647, 0.6301, 0.021, 0.0318),
        part(34, "button **“Sign in”**", 0.647, 0.7024, 0.241, 0.0771),
        part(35, "in “Sea view room”: button “Book”", 0.481, 0.4085, 0.085, 0.0626),
        part(36, "in “Garden room”: button “Book”", 0.481, 0.5866, 0.085, 0.0626),
        part(37, "in “Pier loft”: button “Book”", 0.481, 0.765, 0.085, 0.0626),
      ],
      folders: [{ path: "Files you gave agents", isWritable: false }, { path: trip, isWritable: true }],
      copies: [6, 5, 3, 2, 1, 0].map((days) => night - days * day),
      ...(moment === "handover" ? { handover: "I stopped at the password. Could you sign in?" } : {}),
      waitsAt: 32, pointer: { x: 0.79, y: 0.5819, width: 0, height: 0 },
    });
  },

  /** The times that the Personal Agent woke up, and will. */
  wakes(): Wake[] {
    return [
      Wake.make({ id: "w0", time: Demo.at(16, 0, 1), title: `“${s("plans.tea_ready")}”`, outcome: "told you" }),
      Wake.make({ id: "w1", time: Demo.at(4, 30), title: "Tidied up", outcome: "said nothing", isQuiet: true }),
      Wake.make({ id: "w2", time: Demo.at(6, 10), title: "Looked around", outcome: "said nothing", isQuiet: true }),
      Wake.make({ id: "w3", time: Demo.at(7, 30), title: "Morning news", outcome: "told you" }),
      Wake.make({ id: "w4", time: Demo.at(12, 0), title: "Look for train news", short: "Train news" }),
      Wake.make({ id: "w5", time: Demo.at(16, 0), title: "Tea" }),
    ];
  },

  /** What the Personal Agent planned, without when each comes in a calendar: a server works that out. */
  plans(): Plan[] {
    const plan = (id: string, title: string, task: string, fields: Partial<Plan> = {}): Plan => ({ ...Plan.make({ id, time: "", title, detail: "", ...fields }), task });
    return [
      plan("pl1", "Look for train news", `See whether the train on Saturday still leaves at nine. Tell ${owner} only if it doesn’t.`, { short: "Train news", next: Demo.at(12, 0), time: "12:00" }),
      plan("pl2", "Tea", `${s("plans.make_tea")} Say so when it’s ready.`, { next: Demo.at(16, 0), time: "16:00" }),
      plan("pl3", "Morning news", `Find what matters to ${owner} in the news, and tell it in three lines at most.`, { last: Demo.at(7, 30), next: Demo.at(7, 30, -1), time: "07:30" }),
      plan("pl5", "Pack for the sea", `Go through the packing list with ${owner}, and look at the weather once more.`, { next: Demo.at(8, 0, -2), time: "08:00" }),
      plan("pl6", "The week ahead", "Look at what the week has, and say what needs to be ready by when.", { last: Demo.at(8, 0, 3), next: Demo.at(8, 0, -4), time: "08:00" }),
      plan("pl4", s("plans.tidy_title"), "Go through what’s new since the last time, merge what’s there twice, and drop what’s no longer true.", { last: Demo.at(4, 30), next: Demo.at(4, 30, -1), time: "04:30" }),
    ];
  },
};

const owner = s("owner.name");
const fen = s("agent.name");
const trip = `~/${s("folders.project")}`;
const site = `${trip}/${s("folders.site")}`;
const photos = `${trip}/${s("folders.photos")}`;
const page = s("files.page");
const sitePage = `${s("folders.site")}/${page}`;
const opus = s("anthropic.strong_name");

/** Where something of the trip is on the made-up computer. */
const whole = (path: string): string => `${s("owner.home")}/${s("folders.project")}/${path}`;

/** A step with a file of the trip, named as it is shown. */
function step(type: string, path: string, fields: Partial<Step> = {}): Step {
  return Step.make({ type, about: path, ...fields, files: [whole(path)] });
}

function tripSite(moment: DemoMoment): Work {
  const items: WorkItem[] = [
    WorkItem.make("s0", WorkItemKind.task(Demo.task)),
    WorkItem.make("s1", WorkItemKind.thought(s("work.thought"))),
    WorkItem.make("s2", WorkItemKind.step(step("read", s("files.plan"), { more: "and 1 more" }))),
    WorkItem.make("s3", WorkItemKind.step(step("create", sitePage, { added: 42 }))),
    WorkItem.make("s4", WorkItemKind.answer(`${s("work.both_done")} The north beach is closer, so the route starts there.`)),
    WorkItem.make("s5", WorkItemKind.said(Demo.addHotels, true), [Attachment.make({ id: "s5.0", file: "given/1", name: s("files.sheet"), isPicture: false })]),
    WorkItem.make("s6", WorkItemKind.step(step("read", s("files.sheet")))),
  ];
  let state: WorkState;
  if (moment === "question") {
    const [north = "", south = ""] = s.list("choice.options");
    const question = Question.make({
      id: "ask_beach", text: s("choice.question"),
      options: [Question.option(north, "Closer · 12 min"), Question.option(south, "Quieter · 25 min")],
    });
    state = WorkState.needsYou(Need.question(question));
    items.push(WorkItem.make("s7", WorkItemKind.step(step("edit", sitePage, { added: 4, removed: 1 }))));
    items.push(WorkItem.make("s9", WorkItemKind.need(Need.question(question))));
  } else if (moment === "done") {
    state = WorkState.done;
    items.push(WorkItem.make("s7", WorkItemKind.step(step("edit", sitePage, { added: 4, removed: 1 }))));
    items.push(WorkItem.make("s10", WorkItemKind.answer(s("work.news"))));
  } else {
    state = WorkState.working(`Editing ${page}`);
    items.push(WorkItem.make("s7", WorkItemKind.step(step("edit", sitePage, { isNow: true }))));
  }
  const background: SideTask[] = [
    { id: "bg1", title: "npm run dev", detail: "", status: "in_progress", startedAt: Demo.at(9, 40) },
    { id: "bg2", title: "resize.js", detail: "waits for your yes", status: "waiting" },
  ];
  return Work.make({
    id: Demo.tripSite, title: s("work.title"), agent: Demo.claudeCode, folder: site, moreFolders: [trip], project: trip, model: opus,
    effort: "high", permissions: "approval-required", state, givenBy: { name: fen, emoji: s("agent.emoji"), approvedAt: Demo.at(9, 37) },
    items, context: 0.38, plan: 0.62, changes: Demo.changes(),
    checkpoints: [
      { id: "s0", time: Demo.at(9, 37), title: "Build the trip site" },
      { id: "s5", time: Demo.at(9, 39), title: "before “Add the hotels”" },
    ],
    background, session: "8f3k2m",
  });
}

function resize(moment: DemoMoment): Work {
  const items: WorkItem[] = [
    WorkItem.make("r0", WorkItemKind.task("Resize the photos for the site.")),
    WorkItem.make("r1", WorkItemKind.step(Step.make({ type: "list", about: `${s("folders.photos")}/`, more: "120" }))),
  ];
  let state: WorkState;
  if (moment === "approval") {
    const approval = Approval.make({ id: "ok_sharp", type: "execute", about: Demo.command, reason: Demo.reason, folder: site, since: Demo.now - 12_000 });
    state = WorkState.needsYou(Need.approval(approval));
    items.push(WorkItem.make("r2", WorkItemKind.thought(s("thoughts.any"))));
    items.push(WorkItem.make("r3", WorkItemKind.answer(Demo.reason)));
    items.push(WorkItem.make("r4", WorkItemKind.need(Need.approval(approval))));
  } else {
    state = WorkState.working("77 of 120", { done: 77, total: 120 });
    items.push(WorkItem.make("r2", WorkItemKind.step(Step.make({ type: "execute", about: Demo.command }))));
    items.push(WorkItem.make("r3", WorkItemKind.step(Step.make({ type: "execute", about: "node resize.js", isNow: true }))));
  }
  return Work.make({
    id: Demo.resize, title: "Resize photos", agent: Demo.codex, folder: photos, project: trip, model: s("models.strong"), effort: "medium",
    permissions: "approval-required", state, items,
  });
}
