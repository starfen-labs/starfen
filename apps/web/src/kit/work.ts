// The model of work: a Working Agent, a piece of work with it, where that stands, and all that was
// said and done in it. Values are never changed in place: what changes one gives a new one.

import type { Attachment } from "./attachment.ts";
import type { Command } from "./commands.ts";
import type { Decided } from "./decided.ts";
import type { Elsewhere } from "./elsewhere.ts";
import { gist } from "./brief.ts";
import { capitalizedFirst, firstLine, lowercasedFirst } from "./live.ts";
import { LogLine } from "./logline.ts";
import { plain } from "../text/markdown.ts";
import type { Handing } from "./personal.ts";
import type { SkillWish } from "./skills.ts";
import { chars, dropFirst, isNewline, isWhitespace, lines, prefix, some, trimmed, trimmedSpaces, words } from "./swift.ts";

/** How far an agent may go without asking, by the server's own names. */
export type Permissions = "plan" | "approval-required" | "auto-accept-edits" | "auto" | "full-access";

const permissionWords: Record<Permissions, { title: string; short: string; habit: string; promise: string }> = {
  plan: { title: "Plan first, change nothing", short: "Plans first", habit: "Shows a plan before any change", promise: "Shows you a plan before any change" },
  "approval-required": { title: "Ask before every change", short: "Asks first", habit: "Asks before every change", promise: "Asks you before every change" },
  "auto-accept-edits": { title: "Edit freely, ask for commands", short: "Edits freely", habit: "Edits freely, asks for commands", promise: "Edits freely, asks you before commands" },
  auto: { title: "Use its own judgment", short: "Uses judgment", habit: "Decides by itself when to ask", promise: "Decides by itself when to ask you" },
  "full-access": { title: "Full access", short: "Full access", habit: "Asks nothing", promise: "Asks you nothing" },
};

export const Permissions = {
  all: ["plan", "approval-required", "auto-accept-edits", "auto", "full-access"] as readonly Permissions[],
  named(name: string): Permissions | undefined {
    return Permissions.all.find((one) => one === name);
  },

  habit: (permissions: Permissions): string => permissionWords[permissions].habit,
};

/** How hard a model thinks. */
export type Effort = "low" | "medium" | "high" | "xhigh" | "max";

export const Effort = {
  all: ["low", "medium", "high", "xhigh", "max"] as readonly Effort[],

  named(name: string): Effort | undefined {
    return Effort.all.find((one) => one === name);
  },
};

/** One piece of work: a conversation with a Working Agent, in a folder. */
export type Work = {
  id: string;
  title: string;
  /** The agent's ID, as in `WorkingAgent.id`. */
  agent: string;
  /** Where it works, as the user reads it: `~/trip/site`. */
  folder: string;
  moreFolders: string[];
  /** The folder that it stands under in the list. Empty for one that Starfen made for it. */
  project: string;
  model: string;
  effort: Effort;
  permissions: Permissions;
  /** Change it with `Work.withState`, which forgets what went wrong once it isn't done anymore. */
  state: WorkState;
  /** Whether its last turn ended because something went wrong. Then it is over, but not done. */
  wentWrong: boolean;
  /** When the folder that Starfen made for it went to the Trash, if it is there now. */
  folderAwaySince?: number;
  /** Who gave the work, if not the user. */
  givenBy?: Giver;
  /** What was said and done in it. An outline has none of it. */
  items: WorkItem[];
  isOutline: boolean;
  /** How full its context is, and how much of the plan is used, each between 0 and 1. */
  context?: number;
  plan?: number;
  /** What it cost so far where there is no plan, in US dollars. */
  cost?: number;
  changes: FileChange[];
  /** The points it can go back to, oldest first. */
  checkpoints: Checkpoint[];
  background: SideTask[];
  /** The session's ID, to go on in a terminal. */
  session: string;
  beganAt?: number;
  changedAt?: number;
  /** How far the turn in progress may go, while the user chose something else since. */
  runsWith?: Permissions;
  /** The response that goes on or went last, to stop it or to follow it. */
  response?: string;
  /** Whether it began earlier than what is read here. A long history is read from its end. */
  hasEarlier: boolean;
  /** Whether its agent began afresh here, with an empty mind. */
  startedAfresh: boolean;
  /** Whether only its outline is known so far, and what it did is still to be read. */
  isSketch: boolean;
  /** What a message to its agent can begin with, after a slash, as the agent itself tells. */
  commands: Command[];
  /** Where it runs, if someone has it open outside of Starfen: then nothing can be said in it here. */
  elsewhere?: Elsewhere;
  /** What the screen calls the things in it that it had before their agent gave them a name. */
  rows: Record<string, string>;
};

export const Work = {
  longestName: 200,

  make(fields: Pick<Work, "id" | "title" | "agent" | "folder" | "project" | "state"> & Partial<Work>): Work {
    return {
      moreFolders: [], model: "", effort: "medium", permissions: "approval-required", wentWrong: false, items: [], isOutline: false,
      changes: [], checkpoints: [], background: [], session: "", hasEarlier: false, startedAfresh: false, isSketch: false,
      commands: [], rows: {}, ...fields,
    };
  },

  /** The work in another state. One that isn't done didn't go wrong. */
  withState(work: Work, state: WorkState): Work {
    return { ...work, state, wentWrong: WorkState.isDone(state) ? work.wentWrong : false };
  },

  /** What its agent said last, in a line. */
  lastWords(work: Work): string {
    const last = work.items.findLast((item) => item.kind.kind === "answer")?.kind;
    return last?.kind === "answer" ? gist(last.text) : "";
  },

  /** A name as it is kept, out of what was typed: one line, without room around it. Empty for nothing. */
  name(typed: string): string {
    return trimmedSpaces(prefix(words(typed).join(" "), Work.longestName));
  },

  /** The points that can be gone back to: the latest ones, which have room on the line. */
  points(work: Work): Checkpoint[] {
    return work.checkpoints.slice(-7);
  },

  /** The point that the user looks back to: the one that was picked, if it is still among those, else the latest. */
  point(work: Work, picked: string | undefined): Checkpoint | undefined {
    const points = Work.points(work);
    return points.find((point) => point.id === picked) ?? points.at(-1);
  },

  /** Whether it changed a file, as far as is known: by the changes that were read, or by a step of its own that did. */
  hasChangedFiles(work: Work): boolean {
    if (work.changes.length > 0) return true;
    return work.items.some((item) => {
      const step = item.kind.kind === "step" ? item.kind.step : undefined;
      return step !== undefined && ["edit", "create", "delete"].includes(step.type) && !step.isUnfinished && step.problem === "";
    });
  },
};

/** Where a piece of work stands. */
export type WorkState =
  /** It works. `doing` says on what, such as "Editing map.html", and `progress` how far it is. */
  | { kind: "working"; doing: string; progress?: Progress }
  /** It waits for the user. */
  | { kind: "needsYou"; need: Need }
  | { kind: "done" }
  /** Nothing goes on, and nothing was asked. */
  | { kind: "idle" };

export const WorkState = {
  working: (doing: string, progress?: Progress): WorkState => ({ kind: "working", doing, ...some("progress", progress) }),
  needsYou: (need: Need): WorkState => ({ kind: "needsYou", need }),
  done: { kind: "done" } as WorkState,
  idle: { kind: "idle" } as WorkState,

  isWorking: (state: WorkState): boolean => state.kind === "working",
  need: (state: WorkState): Need | undefined => (state.kind === "needsYou" ? state.need : undefined),
  isDone: (state: WorkState): boolean => state.kind === "done",
};

export type Progress = { done: number; total: number };

export const Progress = {
  fraction: (progress: Progress): number => (progress.total > 0 ? progress.done / progress.total : 0),
};

/** What an agent needs from the user before it goes on. */
export type Need =
  | { kind: "approval"; approval: Approval }
  | { kind: "question"; question: Question }
  /** An answer where it runs outside of Starfen, such as "in Terminal". It can't be given here. */
  | { kind: "there"; place: string; id: string };

export const Need = {
  approval: (approval: Approval): Need => ({ kind: "approval", approval }),
  question: (question: Question): Need => ({ kind: "question", question }),
  there: (place: string, id: string): Need => ({ kind: "there", place, id }),

  id(need: Need): string {
    if (need.kind === "approval") return need.approval.id;
    return need.kind === "question" ? need.question.id : need.id;
  },
};

/** An agent asks whether it may do something: Starfen's `action` on an `mcp_approval_request`. */
export type Approval = {
  id: string;
  /** What kind of thing it is: `execute`, `edit`, `read`, and so on. */
  type: string;
  /** What it's about: a command, or a file. */
  about: string;
  /** Why, in the agent's words. */
  reason: string;
  /** Where it would happen. */
  folder: string;
  /** Since when it waits. */
  since: number;
  /** Whether it can be allowed for good, and not only this once. */
  canAlways: boolean;
  /** What the Personal Agent wants to give or say to a Working Agent, or to do with a skill, if it is that. */
  handing?: Handing;
  skill?: SkillWish;
  /** The lines that would go and come, if it changes a file. */
  lines: DiffLine[];
};

export const Approval = {
  make(fields: Pick<Approval, "id" | "type" | "about"> & Partial<Approval>): Approval {
    return { reason: "", folder: "", since: Date.now(), canAlways: true, lines: [], ...fields };
  },
};

/** An agent lets the user choose: a call to `ask_user`. */
export type Question = {
  id: string;
  text: string;
  options: QuestionOption[];
  /** Whether more than one of them can be chosen. */
  several: boolean;
  /** Whether the user has to do something at the agent's own computer first. */
  isAtComputer: boolean;
};

/** One thing to choose. It goes by its title. */
type QuestionOption = { title: string; detail: string };

export const Question = {
  make(fields: Pick<Question, "id" | "text" | "options"> & Partial<Question>): Question {
    return { several: false, isAtComputer: false, ...fields };
  },

  option: (title: string, detail = ""): QuestionOption => ({ title, detail }),
};

/** Who gave a piece of work, if the user didn't. */
export type Giver = {
  name: string;
  emoji: string;
  /** When the user said yes to it. */
  approvedAt?: number;
};

/** One thing in the stream of a piece of work. */
export type WorkItem = {
  id: string;
  kind: WorkItemKind;
  /** The pictures and files that came with what the user said. */
  files: Attachment[];
};

export type WorkItemKind =
  /** What the work is, as it was given. */
  | { kind: "task"; text: string }
  /** What the user said. `whileWorking` is true if the agent was in the middle of something. */
  | { kind: "said"; text: string; whileWorking: boolean }
  /** What the agent thinks before it acts. */
  | { kind: "thought"; text: string }
  /** Something it did to a file or ran. */
  | { kind: "step"; step: Step }
  /** What it says. */
  | { kind: "answer"; text: string }
  /** The lines that it writes into a file right now. */
  | { kind: "writing"; lines: CodeLine[]; file: string }
  /** It needs the user here. */
  | { kind: "need"; need: Need }
  /** It needed the user here, and this is what they decided. */
  | { kind: "decided"; decided: Decided };

export const WorkItemKind = {
  task: (text: string): WorkItemKind => ({ kind: "task", text }),
  said: (text: string, whileWorking: boolean): WorkItemKind => ({ kind: "said", text, whileWorking }),
  thought: (text: string): WorkItemKind => ({ kind: "thought", text }),
  step: (step: Step): WorkItemKind => ({ kind: "step", step }),
  answer: (text: string): WorkItemKind => ({ kind: "answer", text }),
  need: (need: Need): WorkItemKind => ({ kind: "need", need }),
  decided: (decided: Decided): WorkItemKind => ({ kind: "decided", decided }),
};

export const WorkItem = {
  make: (id: string, kind: WorkItemKind, files: Attachment[] = []): WorkItem => ({ id, kind, files }),

  /** The same items, each with an identity of its own. One that the server names twice stays apart. */
  distinct(items: WorkItem[]): WorkItem[] {
    const seen = new Map<string, number>();
    return items.map((item) => {
      const count = (seen.get(item.id) ?? 0) + 1;
      seen.set(item.id, count);
      return count > 1 ? { ...item, id: `${item.id}#${count}` } : item;
    });
  },
};

/** What an agent did, in words that all agents share: Starfen's `action`. */
export type Step = {
  /** `read`, `edit`, `create`, `list`, `execute`, and so on. */
  type: string;
  /** What it's about: a path, or a command. */
  about: string;
  /** "and 1 more", if it was about several. */
  more: string;
  added?: number;
  removed?: number;
  /** Whether it goes on right now. */
  isNow: boolean;
  /** What went wrong, if it did. */
  problem: string;
  /** Whether it didn't happen: it waits for a yes, or the agent was stopped or told otherwise before it did. */
  isUnfinished: boolean;
  /** What the user answered, if the step was a question to them. */
  answer: string;
  /** The files that it read or wrote, each by its whole path. */
  files: string[];
  /** The computer of the agent's own that it was taken at, if it was. */
  computer?: string;
  /** What it wrote to another agent, if it was that. */
  handing?: Handing;
};

// What a step is to do, as it follows "Wants to". Nothing for one that is done by being asked for.
const deeds: Record<string, string> = {
  read: "read", edit: "edit", create: "make", list: "list", execute: "run", search: "search", delete: "delete", fetch: "fetch",
  web_search: "look up", connection: "use", skill: "follow", skill_new: "write the skill", skill_change: "change the skill",
  skill_away: "put away the skill", delegate: "hand over", says: "tell", stops: "stop", access: "ask for", schedule: "set a time",
  computer: "use its computer", draw: "draw itself", look: "look at itself", feel: "show how it is", other: "do",
};

// A step as one word, when it is over and while it goes on.
const verbs: Record<string, [string, string]> = {
  read: ["Read", "Reading"], edit: ["Edited", "Editing"], create: ["Made", "Making"], list: ["Listed", "Listing"],
  execute: ["Ran", "Running"], search: ["Searched", "Searching"], delete: ["Deleted", "Deleting"], fetch: ["Fetched", "Fetching"],
  web_search: ["Looked up", "Looking up"], connection: ["Used", "Using"], skill: ["Followed", "Following"],
  skill_new: ["Wrote the skill", "Writing the skill"], skill_change: ["Changed the skill", "Changing the skill"],
  skill_away: ["Put away the skill", "Putting away the skill"], delegate: ["Handed over", "Handing over"], says: ["Told", "Telling"],
  stops: ["Stopped", "Stopping"],
  plan: ["Planned", "Planning"], todo: ["To do", "To do"], ask: ["Asked", "Asking"], access: ["Asked for", "Asking for"],
  schedule: ["Set a time", "Setting a time"], wake: ["Woke", "Woke"], computer: ["On its computer", "On its computer"],
  draw: ["Drew itself", "Drawing itself"], look: ["Looked at itself", "Looking at itself"], feel: ["Showed how it is", "Showing how it is"],
  other: ["Did", "Doing"],
};

/** What words there are for a step. To hand work over isn't the same as to say more about it. */
const wording = ({ type, handing }: Step): string => (handing && handing.kind !== "gives" ? handing.kind : type);

export const Step = {
  /** What `problem` says when nothing went wrong but the user didn't allow it. */
  saidNo: "You said no.",
  /** The same, if they said something else first. */
  undecided: "You didn’t decide.",

  make(fields: Pick<Step, "type" | "about"> & Partial<Step>): Step {
    return { more: "", isNow: false, problem: "", isUnfinished: false, answer: "", files: [], ...fields };
  },

  /** Whether nothing went wrong with it: it only wasn't allowed. */
  wasRefused(step: Step): boolean {
    return step.problem === Step.saidNo || step.problem === Step.undecided;
  },

  isAtComputer(step: Step): boolean {
    return step.computer !== undefined || step.type === "computer";
  },

  /** The step in a word or two. One that didn't happen is what the agent wanted, or wants while it waits for a yes. */
  words(step: Step, isWanted = false): string {
    const type = wording(step);
    const deed = Object.hasOwn(deeds, type) ? deeds[type] : undefined;
    if (!(step.isUnfinished || Step.wasRefused(step)) || deed === undefined) return Step.verb(step);
    return (isWanted ? "Wants to " : "Wanted to ") + deed;
  },

  /** The step in a few words, as what goes on: "Reading plan.txt", "On its computer · look at the screen". */
  telling(step: Step): string {
    const about = firstLine(step.about);
    const verb = Step.verb(step);
    if (step.type === "computer") return about === "" ? verb : `${verb} · ${lowercasedFirst(about)}`;
    // A tool without words of its own is named as a program names it, which tells nobody anything.
    if (step.type === "other") return about.includes(" ") ? capitalizedFirst(about) : "Using a tool";
    return trimmedSpaces(`${verb} ${about}`);
  },

  /** The step as one word: "Read", "Made", "Editing". */
  verb(step: Step): string {
    const type = wording(step);
    const known = Object.hasOwn(verbs, type) ? verbs[type] : undefined;
    if (known) return known[step.isNow ? 1 : 0];
    return prefix(step.type, 1).toUpperCase() + dropFirst(step.type).replaceAll("_", " ");
  },
};

type CodeLine = { number: number; text: string; isNew: boolean };

/** A file that an agent changed since a point in the conversation. It goes by its path. */
export type FileChange = { path: string; added: number; removed: number; isNew: boolean; lines: DiffLine[] };

export const FileChange = {
  make(fields: Pick<FileChange, "path"> & Partial<FileChange>): FileChange {
    return { added: 0, removed: 0, isNew: false, lines: [], ...fields };
  },
};

type DiffLineKind = "same" | "added" | "removed";
export type DiffLine = { number: number; text: string; kind: DiffLineKind };

export const DiffLine = {
  make: (number: number, text: string, kind: DiffLineKind = "same"): DiffLine => ({ number, text, kind }),
};

/** A point that the conversation can go back to: something the user said. */
export type Checkpoint = {
  id: string;
  /** When it was said, if that is known: an agent's own history keeps no times. */
  time?: number;
  title: string;
};

type SideTaskStatus = "in_progress" | "queued" | "waiting" | "scheduled" | "failed";
/** What does it: a command in a shell, or a helper, which is another agent. */
export type SideTaskKind = "command" | "agent";

/** Something that goes on for an agent without it: a server, a long command, or a helper that it sent off. */
export type SideTask = {
  id: string;
  title: string;
  detail: string;
  status: SideTaskStatus;
  /** Since when it runs, if that is known. */
  startedAt?: number;
  /** The session outside of Starfen that has it. Such a one can only be looked at. */
  home?: string;
  /** The whole command, if the title says something else. */
  command?: string;
  /** Left out where its agent doesn't say what does it. */
  kind?: SideTaskKind;
};

/** What a side task wrote or did so far, as its agent tells it. */
export type SideTaskTold = {
  /** The end of what a command wrote, or what a helper said last. */
  output?: string;
  /** What a helper was asked for. */
  asked?: string;
  /** What a helper did, the newest last. */
  steps: Step[];
  /** Whether it is over. A helper that is done still tells this for a while. */
  isOver: boolean;
};

const space = "\\p{White_Space}";
const word = "[\\p{Alphabetic}\\p{M}\\p{Nd}\\p{Pc}]";
// What only leads to a command: the folder it goes to, its variables, and words such as `nohup`.
const lead = new RegExp(
  `(?:cd${space}+(?:"[^"]*"|'[^']*'|(?:\\\\.|[^${space};&\\\\])+)${space}*(?:&&|;|\\n)` +
    `|(?:export${space}+)?[A-Za-z_]${word}*=(?:"[^"]*"|'[^']*'|[^${space};&"']*)(?:${space}*(?:&&|;)|${space})` +
    `|(?:env|exec|nohup)${space})${space}*`,
  "uy",
);
const tail = new RegExp(`(?:${space}*(?:2>&1|&))+${space}*$`, "u");
const place = new RegExp(`^(?:~|\\.{1,2})?/(?:[^${space}/]+/)*(?=[^${space}/])`, "u");

export const SideTask = {
  statuses: ["in_progress", "queued", "waiting", "scheduled", "failed"] as readonly SideTaskStatus[],

  /** Whether another agent does it, and not a command. */
  isHelper(task: SideTask): boolean {
    return task.kind === "agent";
  },

  /** What it is called in a line: what its agent says of it, or else the part of its command that says what runs. */
  name(task: SideTask): string {
    return task.command === undefined && !SideTask.isHelper(task) ? SideTask.core(task.title) : task.title;
  },

  /** All of its command, or of what is known of it. */
  whole(task: SideTask): string {
    return task.command ?? task.title;
  },

  /** A command without what only leads to it: the folder it goes to, its variables, and where its program lies. */
  core(command: string): string {
    let rest = trimmed(command);
    for (;;) {
      lead.lastIndex = 0;
      const found = lead.exec(rest);
      if (!found || found[0].length === 0 || found[0].length >= rest.length) break;
      rest = rest.slice(found[0].length);
    }
    const all = chars(rest);
    const end = all.findIndex(isNewline);
    const line = (end < 0 ? rest : all.slice(0, end).join("")).replace(tail, "");
    return line.replace(place, "");
  },

  /** The last line that says something. */
  lastLine(output: string): string | undefined {
    const last = lines(output).findLast((line) => !chars(line).every(isWhitespace));
    return last === undefined ? undefined : trimmedSpaces(last);
  },

  /** Why something stopped, in its own words: the last line that names an error, or else the last one. */
  reason(output: string): string | undefined {
    const named = lines(output).findLast(LogLine.namesError);
    return named === undefined ? SideTask.lastLine(output) : trimmedSpaces(named);
  },

  /** What a helper is at, in a line: the step that goes on, or else the last thing it said. */
  doing(told: SideTaskTold): string | undefined {
    const step = told.steps.at(-1);
    if (step?.isNow) return Step.telling(step);
    return SideTask.lastLine(plain(told.output ?? ""));
  },
};
