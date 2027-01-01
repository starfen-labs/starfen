// Makes what a client shows out of what a server answers. Every function takes JSON as it was
// parsed, and never fails on what is missing.

import { Attachment } from "./attachment.ts";
import { brief } from "./brief.ts";
import { Clock } from "./clock.ts";
import { Commands } from "./commands.ts";
import { Decided, decisionsRead } from "./decided.ts";
import { ComputerSize, CopyPlan } from "./computeroffer.ts";
import { Drawing } from "./drawing.ts";
import { DeviceScope } from "./island.ts";
import { at, bool, date, double, int, isNull, list, object, parsed, string, strings, text } from "./json.ts";
import { plain } from "../text/markdown.ts";
import { Pages } from "./pages.ts";
import { Handing, PersonalAgent, Plan, Scope, Wake, type Service, type Trust } from "./personal.ts";
import { Remembering } from "./remembering.ts";
import { SkillWish } from "./skills.ts";
import { chars, count, dropFirst, isLowercase, isUppercase, prefix, some, split, trimmed, trimmedOf, trimmedSpaces } from "./swift.ts";
import { Thinking } from "./thinking.ts";
import { Usage } from "./usage.ts";
import { DiffLine, Effort, FileChange, Permissions, SideTask, Step, Work, WorkItem, WorkItemKind, WorkState, type Checkpoint, type Giver, type Progress, type SideTaskKind, type SideTaskTold } from "./work.ts";
import { Computer, type PastSession } from "./world.ts";

/** What some items of a conversation tell: its stream, its points, the changes, and how far a list of things to do is. */
export type LiveHistory = { items: WorkItem[]; checkpoints: Checkpoint[]; changes: FileChange[]; progress?: Progress };

/** A path without `.` and `..` in it, and without a slash at its end. */
function standardized(path: string): string {
  const parts: string[] = [];
  for (const part of path.split("/")) {
    if (part === "..") parts.pop();
    else if (part !== "" && part !== ".") parts.push(part);
  }
  return `/${parts.join("/")}`;
}

export const Live = {
  // Paths and names

  /** A path as the user reads it: under the home folder it begins with `~`. */
  short(path: string, home: string): string {
    if (home === "" || home === "/") return path;
    if (path === home) return "~";
    return path.startsWith(`${home}/`) ? `~${path.slice(home.length)}` : path;
  },

  /** The sessions an agent keeps in a folder (`{sessions: [{id, title, updated_at}]}`), without those that a work here goes on with. */
  sessions(model: unknown, agent: string, path: string, home: string, taken: ReadonlySet<string>): PastSession[] {
    return list(model, "sessions").flatMap((json) => {
      const [id, updated] = [string(json, "id"), date(json, "updated_at")];
      if (id === undefined || taken.has(id) || updated === undefined) return [];
      const title = trimmedSpaces(firstLine(text(json, "title")));
      return [{ id, agent, title: title === "" ? "A session without a name" : clipped(title, 70), folder: Live.short(path, home), path, at: updated }];
    });
  },

  /** A computer of the Personal Agent's own. `machine` says when all of them are copied, and `images` what they can run. */
  computer(json: unknown, machine: unknown, images: readonly unknown[] = []): Computer {
    const image = text(json, "image");
    const [percent, request, minutes] = [double(json, "progress", "percent"), string(json, "request"), int(json, "stops_after", "minutes")];
    const plan = CopyPlan.read(at(machine, "computers", "backups"));
    const system = text(images.find((one) => text(one, "id") === image), "name");
    return Computer.make({
      id: text(json, "id"),
      name: string(json, "name") ?? "Its computer",
      system: system || capitalizedFirst(image.replaceAll("-", " ")),
      power: Computer.power(text(json, "status")),
      problem: firstLine(text(json, "error")),
      doing: text(json, "progress", "doing"),
      turn: text(json, "controlled_by") === "user" ? "user" : "agent",
      hasScreen: bool(json, "has_screen") !== false,
      folders: list(json, "folders").map((one) => ({ path: text(one, "path"), isWritable: bool(one, "writable") === true })),
      copies: list(json, "backups").flatMap((one) => date(one) ?? []).sort((one, other) => one - other),
      ...ComputerSize.read(at(json, "size")),
      ...(percent === undefined ? {} : { progress: Math.min(1, Math.max(0, percent / 100)) }),
      ...(request === undefined ? {} : { handover: request }),
      ...(minutes === undefined ? {} : { idleMinutes: minutes }),
      ...(plan === undefined ? {} : { copyPlan: plan }),
    });
  },

  /** The same path where it really is. */
  full(path: string, home: string): string {
    if (path === "~") return home;
    return path.startsWith("~/") ? home + path.slice(1) : path;
  },

  /** A path as a step tells it: inside the folder that the work is in, only what comes after it. */
  told(path: string, folder: string, home: string): string {
    if (folder !== "" && path.startsWith(`${folder}/`)) return path.slice(folder.length + 1);
    return Live.short(path, home);
  },

  /** The whole path of a file, which an agent may have named from its folder on. Nothing if nobody knows that folder. */
  whole(path: string, folder: string, home: string): string | undefined {
    const file = Live.full(path, home);
    if (file.startsWith("/")) return file;
    const place = Live.full(folder, home);
    return place.startsWith("/") && file !== "" ? standardized(`${place}/${file}`) : undefined;
  },

  /** The file that a link in a text names, by its whole path. Agents put a place in it after that, as in "map.html:12",
   * and may leave out the folder that they work in. Nothing for a link that leads to the web. */
  linked(link: string, folder: string, home: string): string | undefined {
    const plain = link.replace(/^file:\/\/(localhost)?(?=\/)/, "").replace(/(:\d+(-\d+)?)*(#L?\d.*)?$/, "");
    if (plain === "" || plain.startsWith("#") || /^[a-z][\w+.-]*:/i.test(plain)) return undefined;
    try {
      return Live.whole(decodeURIComponent(plain), folder, home);
    } catch {
      return Live.whole(plain, folder, home);
    }
  },

  permissions(id: string | undefined): Permissions {
    return (id === undefined ? undefined : Permissions.named(id)) ?? "approval-required";
  },

  effort(id: string | undefined): Effort | undefined {
    return id === undefined ? undefined : Effort.named(id.toLowerCase());
  },

  // Agents and this computer

  /** The three that Starfen began with come first, then the others by name. */
  order(id: string): string {
    const place = ["claude-code", "codex", "opencode"].indexOf(id);
    return place < 0 ? `1${id}` : `0${place}`;
  },

  /** An address without what comes before the name: `mias-mac.example.ts.net`. */
  host(address: string): string {
    let name = address;
    for (const start of ["https://", "http://"]) if (name.startsWith(start)) name = name.slice(start.length);
    return name.endsWith("/") ? name.slice(0, -1) : name;
  },

  /** What a key's scopes come to, in the three ways a device is let in. */
  may(scopes: readonly string[]): string {
    if (scopes.includes("*")) return DeviceScope.title("everything");
    const areas = scopes.map((scope) => split(scope, ":")[0] ?? scope);
    const isFiles = areas.every((area) => area.startsWith("shared") || area.startsWith("host") || area === "uploads");
    return DeviceScope.title(isFiles ? "filesOnly" : "cantManage");
  },

  /** The scopes that a new device is offered. */
  scopes(scope: DeviceScope): string[] {
    if (scope === "everything") return ["*"];
    return scope === "cantManage" ? ["*:write"] : ["shared:write", "uploads:write"];
  },

  // Work

  /** A conversation with a Working Agent as a piece of work, before what was said in it is known: its
   * `metadata` says how it was given, and its `agent` how it stands. */
  work(conversation: unknown, home: string, giver?: Giver): Work {
    const [metadata, agent, id] = [at(conversation, "metadata"), at(conversation, "agent"), text(conversation, "id")];
    const place = string(agent, "workspace") ?? string(metadata, "workspace") ?? "";
    const folder = Live.short(place, home);
    // Work that began without a folder has one from Starfen. Such folders are told as one place.
    const isOwn = place.endsWith(`/workspaces/${id}`);
    const more = [...strings(agent, "folders"), ...(isNull(agent, "folders") ? split(text(metadata, "folders"), "\n") : [])];
    const [used, limit] = [double(agent, "context", "used"), double(agent, "context", "limit")];
    const spent = list(agent, "quota", "limits").flatMap((one) => double(one, "used") ?? []);
    const cost = double(agent, "quota", "cost");
    const response = string(agent, "response");
    const began = date(conversation, "created_at");
    const isBusy = ["working", "waiting"].includes(text(agent, "status"));
    const hasError = !isNull(agent, "error");
    const state = isBusy ? WorkState.working("Working") : response === undefined ? WorkState.idle : WorkState.done;
    return Work.make({
      id, title: string(metadata, "title") ?? "New work", agent: text(metadata, "agent"), folder: isOwn ? "Temporary folder" : folder,
      moreFolders: more.map((one) => Live.short(one, home)), project: isOwn ? "" : folder,
      model: string(agent, "model") ?? text(metadata, "model"),
      effort: Live.effort(string(agent, "effort")) ?? Live.effort(string(metadata, "effort")) ?? "medium",
      permissions: Live.permissions(string(metadata, "permissions")), state, wentWrong: WorkState.isDone(state) && hasError,
      ...some("givenBy", isNull(metadata, "given_by") ? undefined : giver), session: text(metadata, "session"),
      ...some("context", used !== undefined && limit !== undefined && limit > 0 ? Math.min(1, Math.max(0, used / limit)) : undefined),
      ...some("plan", spent.length > 0 ? Math.min(1, Math.max(0, Math.max(...spent) / 100)) : undefined),
      ...some("cost", cost !== undefined && cost > 0 ? cost : undefined),
      background: Live.tasks(agent), ...some("response", response), commands: Commands.agents(at(agent, "commands")),
      ...some("folderAwaySince", date(agent, "workspace_trashed_at")), ...some("beganAt", began), ...some("changedAt", began),
    });
  },

  /** What goes on in the background of an agent (`{background: [{id, description, status, started_at, command, kind}]}`), maybe in a session outside of Starfen. */
  tasks(agent: unknown, home?: string): SideTask[] {
    return list(agent, "background").map((task) => {
      const [status, kind] = [text(task, "status"), text(task, "kind")];
      return {
        id: text(task, "id"), title: text(task, "description"), detail: "", status: SideTask.statuses.find((one) => one === status) ?? "in_progress",
        ...some("startedAt", date(task, "started_at")), ...some("home", home), ...some("command", string(task, "command")),
        ...some("kind", (["command", "agent"] as SideTaskKind[]).find((one) => one === kind)),
      };
    });
  },

  /** What a side task wrote or did so far: `{output, asked, steps: [action], status}`. A helper's steps are told as an agent's own. */
  wrote(about: unknown, folder: string, home: string): SideTaskTold {
    return {
      ...some("output", string(about, "output")), ...some("asked", string(about, "asked")),
      steps: list(about, "steps").map((step) => Live.step({ action: step, status: at(step, "status") }, folder, home)),
      isOver: text(about, "status") === "completed",
    };
  },

  /** A conversation's metadata with some of it changed, and an empty value taken out. The server takes
   * metadata whole: what isn't sent along is gone, the title and the folder too. */
  metadata(conversation: unknown, changes: Record<string, string>): Record<string, string> {
    const whole: Record<string, string> = {};
    for (const [name, value] of Object.entries(object(conversation, "metadata"))) if (typeof value === "string") whole[name] = value;
    for (const [name, value] of Object.entries(changes)) {
      if (value === "") delete whole[name];
      else whole[name] = value;
    }
    return whole;
  },

  /** How much of the user's plan an agent has used, as far as a conversation tells it without being asked (`agent.quota`). */
  usage(conversation: unknown): Usage {
    return Usage.read(at(conversation, "agent", "quota"));
  },

  /** What the user wrote in a message, without what came with it: that is told by `Attachment.given`. */
  written(message: unknown): string {
    const whole = string(message, "content");
    if (whole !== undefined) return whole;
    const parts = list(message, "content").flatMap((part) => (["input_text", "text"].includes(text(part, "type")) ? (string(part, "text") ?? []) : []));
    return trimmed(parts.join("\n"));
  },

  /** The words of a message, whoever said them. What isn't words is told in a few. */
  words(message: unknown): string {
    const whole = string(message, "content");
    if (whole !== undefined) return whole;
    const parts = list(message, "content").flatMap((part) => {
      const type = text(part, "type");
      if (["input_text", "output_text", "text"].includes(type)) return string(part, "text") ?? [];
      if (type === "input_image") return "[a picture]";
      if (type !== "input_file") return [];
      const name = string(part, "filename");
      return name === undefined ? "[a file]" : `[${name}]`;
    });
    return trimmed(parts.join("\n"));
  },

  /** One item of a conversation as a thing in the stream. Nothing for what the stream doesn't show. */
  item(json: unknown, folder: string, home: string): WorkItem | undefined {
    const id = text(json, "id");
    const summary = () => list(json, "summary").flatMap((part) => string(part, "text") ?? []).join("\n");
    switch (text(json, "type")) {
      case "message": {
        const words = Live.words(json);
        if (text(json, "role") === "user") return WorkItem.make(id, WorkItemKind.said(Live.written(json), false), Attachment.given(json));
        return words === "" ? undefined : WorkItem.make(id, WorkItemKind.answer(words));
      }
      case "reasoning":
        return summary() === "" ? undefined : WorkItem.make(id, WorkItemKind.thought(summary()));
      case "mcp_call":
        return WorkItem.make(id, WorkItemKind.step(Live.step(json, folder, home)));
      case "compaction":
        // While it sums up, the sign at the end says so. One that was broken off summed up nothing.
        if (["in_progress", "incomplete"].includes(text(json, "status"))) return undefined;
        return WorkItem.make(id, WorkItemKind.thought(summary() === "" ? "Summed up what came before." : `Summed up what came before: ${summary()}`));
      default:
        return undefined;
    }
  },

  /** What an agent did, from the `action` that every agent's calls are told in: `{status, error, output, arguments,
   * action: {type, about, paths, changes: [{type, path, diff}], computer}}`. */
  step(call: unknown, folder: string, home: string): Step {
    const action = at(call, "action");
    const changes = list(action, "changes");
    const paths = strings(action, "paths");
    const [status, raw] = [text(call, "status"), text(action, "about")];
    let type = string(action, "type") ?? "other";
    let about = firstLine(raw);
    if (type === "edit" || type === "read") {
      const all = (kind: string) => changes.length > 0 && changes.every((change) => text(change, "type") === kind);
      if (type === "edit") type = all("delete_file") ? "delete" : all("create_file") ? "create" : "edit";
      about = Live.told(paths[0] ?? raw, folder, home);
    } else if (type === "todo") {
      const progress = Live.todo(raw);
      if (progress) about = `${progress.done} of ${progress.total} done`;
    } else if (type === "plan") {
      // A plan is written in Markdown, and its first line is often a heading.
      about = firstLine(plain(raw));
    }
    const skill = SkillWish.read(call);
    if (skill) [type, about] = [SkillWish.step(skill), skill.name];
    if (type === "other" && Object.hasOwn(Drawing.steps, about)) [type, about] = [Drawing.steps[about] ?? type, ""];
    const step = Step.make({ type, about, isNow: status === "in_progress", isUnfinished: status === "incomplete", ...some("computer", string(action, "computer")), ...some("handing", Handing.read(call)) });
    if (["read", "edit", "create"].includes(type)) step.files = paths.flatMap((path) => Live.whole(path, folder, home) ?? []);
    if (type === "ask") step.answer = Live.answer(call);
    if (paths.length > 1) step.more = `and ${paths.length - 1} more`;
    if (changes.length > 0) {
      const lines = changes.flatMap((change) => split(text(change, "diff"), "\n", { keepsEmpty: true }));
      // A side that nothing happened on isn't told: "+3", not "+3 −0".
      const added = lines.filter((one) => one.startsWith("+") && !one.startsWith("+++")).length;
      const removed = lines.filter((one) => one.startsWith("-") && !one.startsWith("---")).length;
      if (added > 0 || removed === 0) step.added = added;
      if (removed > 0) step.removed = removed;
    }
    if (status === "failed") {
      const said = withoutColors(list(call, "error", "content").flatMap((part) => string(part, "text") ?? []).join(" "));
      // What the user didn't allow is told to the agent as a failure. Here it is what it was.
      const refusals = ["The user said no", "The user didn’t choose", "The user didn't choose", "The user doesn’t want to proceed", "The user doesn't want to proceed"];
      if (said.startsWith("The user hasn't decided")) step.problem = Step.undecided;
      else if (refusals.some((refusal) => said.startsWith(refusal))) step.problem = Step.saidNo;
      else step.problem = said === "" ? "It didn’t work." : firstLine(said);
    }
    return step;
  },

  /** What the user answered to a question, where the agent was told it as Claude Code tells it: "question"="answer". */
  answer(call: unknown): string {
    const told = text(call, "output");
    if (told === "") return "";
    const questions = list(parsed(text(call, "arguments")) ?? null, "questions").map((question) => text(question, "question"));
    const answers: string[] = [];
    for (const question of questions) {
      const start = question === "" ? -1 : told.indexOf(`"${question}"="`);
      if (start < 0) continue;
      const rest = told.slice(start + question.length + 4);
      // An answer may hold quotes of its own. It ends where the next question begins, or where the sentence goes on.
      let end = rest.length;
      for (const other of questions) {
        const next = other === question || other === "" ? -1 : rest.indexOf(`", "${other}"="`);
        if (next >= 0 && next < end) end = next;
      }
      if (end === rest.length) {
        const goesOn = rest.lastIndexOf("\". You can now");
        end = goesOn >= 0 ? goesOn : rest.lastIndexOf("\"");
        if (end < 0) continue;
      }
      answers.push(rest.slice(0, end));
    }
    return answers.join(" · ");
  },

  /** How far a list of things to do is: the lines that are ticked, of all its lines. */
  todo(list: string): Progress | undefined {
    const lines = split(list, "\n").filter((one) => one.startsWith("- ["));
    if (lines.length === 0) return undefined;
    return { done: lines.filter((one) => one.startsWith("- [x]") || one.startsWith("- [X]")).length, total: lines.length };
  },

  /** The stream of some items, the points to go back to, and the files that changed since the user last
   * spoke, or since the point that `since` names. `isBeginning` is false if the conversation began before all of this. */
  history(
    items: readonly unknown[], folder: string, home: string,
    options: { isGiven?: boolean; since?: string; before?: readonly unknown[]; isBeginning?: boolean } = {},
  ): LiveHistory {
    const { isGiven = false, since, before = [], isBeginning = true } = options;
    let stream: WorkItem[] = [];
    const points: Checkpoint[] = [];
    const calls: unknown[] = [];
    const begins = new Map<string, number>();
    let last = 0;
    let progress: Progress | undefined;
    let isFirst = isBeginning;
    const decisions = decisionsRead(Live.short(folder, home), home);
    // What is known from `before` the items isn't shown. It counts for the points and for the changes.
    const all = [...before.map((json) => [json, false] as const), ...items.map((json) => [json, true] as const)];
    for (const [json, isShown] of all) {
      if (decisions.take(json)) continue;
      let item = Live.item(json, folder, home);
      if (!item) continue;
      if (item.kind.kind === "said") {
        const words = item.kind.text;
        // What was said instead of an answer is a message too for some agents.
        const answer = stream.at(-1);
        if (answer && Decided.isAnswer(answer.id) && Decided.says(answer, words)) stream = stream.slice(0, -1);
        // What a Personal Agent gave is the task, not something the user said.
        if (isGiven && isFirst) item = { ...item, kind: WorkItemKind.task(words) };
        const opens = isBeginning && points.length === 0;
        const title = opens ? clipped(brief(words), 40) : `before “${clipped(brief(words), 24)}”`;
        points.push({ id: item.id, ...some("time", date(json, "at")), title });
        begins.set(item.id, calls.length);
        last = calls.length;
      }
      isFirst = false;
      if (text(json, "type") === "mcp_call") {
        calls.push(json);
        if (text(json, "action", "type") === "todo") progress = Live.todo(text(json, "action", "about")) ?? progress;
      }
      if (isShown) stream.push(...Decided.call(item, decisions.about(item.id)));
    }
    const from = (since === undefined ? undefined : begins.get(since)) ?? last;
    return { items: WorkItem.distinct(stream), checkpoints: points, changes: Live.changes(calls.slice(from), folder, home), ...some("progress", progress) };
  },

  /** What is shown of a piece of work that goes on, with what was read from further back put above it.
   * What is shown stays as it is: the answer that is on its way is told there, and not yet in what was read. */
  joined(shown: readonly WorkItem[], read: readonly WorkItem[]): WorkItem[] {
    return WorkItem.distinct(Pages.put(read, shown));
  },

  /** The files that some calls changed, each once, with its lines. */
  changes(calls: readonly unknown[], folder: string, home: string): FileChange[] {
    const files: FileChange[] = [];
    // A change that was refused, or still waits for a yes, didn't happen to the file.
    const done = calls.filter((call) => !["failed", "incomplete"].includes(text(call, "status")));
    for (const change of done.flatMap((call) => list(call, "action", "changes"))) {
      const path = Live.told(text(change, "path"), folder, home);
      const lines = Live.diff(text(change, "diff"));
      const [added, removed] = [lines.filter((one) => one.kind === "added").length, lines.filter((one) => one.kind === "removed").length];
      const index = files.findIndex((file) => file.path === path);
      const known = files[index];
      if (known) files[index] = { ...known, added: known.added + added, removed: known.removed + removed, lines: [...known.lines, ...lines] };
      else files.push(FileChange.make({ path, added, removed, isNew: text(change, "type") === "create_file", lines }));
    }
    return files;
  },

  /** The lines of a diff, each with its number in the file as it is now. */
  diff(patch: string): DiffLine[] {
    const lines: DiffLine[] = [];
    let number = 1;
    for (const one of split(patch, "\n", { keepsEmpty: true })) {
      if (one.startsWith("@@")) {
        // "@@ -3,2 +5,4 @@" begins at line 5 of the new file.
        const plus = split(one, " ").find((part) => part.startsWith("+"));
        const start = plus === undefined ? "" : (split(dropFirst(plus), ",")[0] ?? "");
        // A number that no file has lines for would run over when it is counted on.
        const fits = /^[+-]?[0-9]+$/.test(start) && BigInt.asIntN(64, BigInt(start)) === BigInt(start);
        if (fits) number = Math.min(Math.max(Number(start), 0), 1_000_000_000);
      } else if (one.startsWith("+++") || one.startsWith("---") || one.startsWith("\\")) {
        continue;
      } else if (one.startsWith("+")) {
        lines.push(DiffLine.make(number, dropFirst(one), "added"));
        number += 1;
      } else if (one.startsWith("-")) {
        lines.push(DiffLine.make(number, dropFirst(one), "removed"));
      } else {
        lines.push(DiffLine.make(number, one.startsWith(" ") ? dropFirst(one) : one));
        number += 1;
      }
    }
    return lines;
  },

  // The Personal Agent

  /** The Personal Agent as its own route tells it, without what was said. `connections` are its
   * services, and `providers` where its models come from. */
  personal(json: unknown, options: { now: number; connections?: readonly unknown[]; providers?: unknown; zone?: string }): PersonalAgent {
    const { now, connections = [], providers = null } = options;
    const clock: Clock = { timeZone: options.zone ?? Clock.here().timeZone, now };
    const settings = at(json, "settings");
    const plans: Plan[] = [];
    const wakes: Wake[] = [];
    const soonest = (plan: unknown) => double(plan, "next") ?? Infinity;
    // One that the user took away is `null` until the server answered.
    for (const [id, plan] of Object.entries(object(json, "automations")).filter(([, one]) => one !== null).sort(([, one], [, other]) => soonest(one) - soonest(other) || 0)) {
      const [next, came] = [date(plan, "next"), date(plan, "last")];
      plans.push({
        ...Plan.make({
          id, time: string(plan, "at") ?? (next === undefined ? "" : Clock.time(clock, next)), title: text(plan, "title"),
          detail: lowercasedFirst(text(plan, "when")), isOwn: bool(plan, "built_in") ?? false, isOn: bool(plan, "on") ?? true,
        }),
        task: text(plan, "task"), ...some("cron", string(plan, "cron")), canChange: Object.hasOwn(object(plan), "cron"),
        // It tells them for the time that it was asked about, and nothing without that.
        times: list(plan, "times").flatMap((time) => date(time) ?? []), ...some("next", next), ...some("last", came),
      });
      // The arc of the day shows when it woke up today, and when it will.
      for (const [moment, isPast] of [[came, true], [next, false]] as const) {
        if (moment === undefined || !Clock.isSameDay(clock, moment, now) || bool(plan, "on") === false) continue;
        wakes.push(Wake.make({ id: `${id}.${Math.trunc(moment / 1000)}`, time: moment, title: text(plan, "title"), outcome: isPast ? "done" : "", isQuiet: isPast }));
      }
    }
    const scopes = list(json, "scopes");
    const services: Service[] = connections.map((connection) => {
      const scope = scopes.find((one) => text(one, "id") === text(connection, "id"));
      const url = string(connection, "url");
      return {
        id: text(connection, "id"), name: text(connection, "name"), host: string(connection, "command") ?? (url === undefined ? "" : Live.host(url)),
        isConnected: text(connection, "status") === "connected",
        tools: list(scope, "tools").map((tool) => ({
          id: text(tool, "id"), title: string(tool, "name") ?? text(tool, "id"), changes: bool(tool, "changes") === true,
          trust: bool(tool, "on") === false ? "off" : bool(tool, "always") === true ? "decide" : bool(tool, "changes") === true ? "ask" : "look",
        })),
      };
    });
    return {
      ...PersonalAgent.make({
        name: string(json, "called") ?? string(json, "name") ?? "Starfen", emoji: text(json, "emoji"), calls: text(json, "calls"), isAwake: true,
        ...some("next", date(json, "next", "at")), thinking: Thinking.read(json, providers),
        shortestSleep: int(settings, "wake", "min") ?? 30, longestSleep: int(settings, "wake", "max") ?? 240,
      }),
      nextTitle: lowercasedFirst(text(json, "next", "title")), ...some("speaksEvery", int(settings, "contact", "min")),
      ...some("silentFor", int(settings, "contact", "max")), looksAround: bool(settings, "looks_around") ?? true, plans,
      wakes: wakes.sort((one, other) => one.time - other.time), ...some("memory", Remembering.read(at(json, "memory"))),
      scopes: scopes.filter((scope) => !text(scope, "id").startsWith("mcp_")).map((scope) => Scope.make({
        id: text(scope, "id"), title: text(scope, "name"), about: text(scope, "description"), trust: Live.trust(scope),
        unasked: [...new Set(list(scope, "tools").filter((tool) => bool(tool, "always") === true).flatMap((tool) => string(tool, "id") ?? []))],
      })),
      services,
    };
  },

  /** How far a scope lets it go (`{on, level}`): off, look, ask first, or decide. */
  trust(scope: unknown): Trust {
    if (bool(scope, "on") === false) return "off";
    const level = text(scope, "level");
    return level === "look" || level === "ask" ? level : "decide";
  },

  /** The same, as a change to send. */
  patch(trust: Trust): Record<string, unknown> {
    if (trust === "off") return { on: false };
    if (trust === "look") return { on: true, level: "look" };
    // Whoever chooses this wants to be asked: what they once said "always" to asks again too.
    return trust === "ask" ? { on: true, level: "ask", always: null } : { on: true, level: "free" };
  },

  // Files and what was found
};

/** All of them in one line: "one, two, and three". */
export function inWords(all: readonly string[]): string {
  return all.length < 3 ? all.join(" and ") : `${all.slice(0, -1).join(", ")}, and ${all.at(-1)}`;
}

/** The text without the marks that color it in a terminal. */
function withoutColors(text: string): string {
  return text.replace(/\u001B\[[0-9;?]*[ -/]*[@-~]/g, "");
}

/** The first line of some text. */
export function firstLine(text: string): string {
  let start = 0;
  for (let at = 0; at <= text.length; at += 1) {
    // A line ends with "\n" alone: with "\r" before it the two are one character, as Swift has it.
    if (at < text.length && !(text[at] === "\n" && text[at - 1] !== "\r")) continue;
    if (at > start) return trimmedSpaces(text.slice(start, at));
    start = at + 1;
  }
  return "";
}

/** What a copy of something with this name is called. */
export function again(text: string): string {
  // A full stop goes, also the wide one of Chinese and Japanese.
  const name = trimmedOf(text, " .…\u{3002}");
  return name.endsWith(", again") ? name : `${name}, again`;
}

/** The text, or its start and "…" if it's longer than some letters. */
export function clipped(text: string, most: number): string {
  return text.length > most && count(text) > most ? `${trimmedSpaces(prefix(text, most - 1))}…` : text;
}

/** The same words, as they stand in the middle of a line. A name in capitals stays as it is. */
export function lowercasedFirst(text: string): string {
  const [first, second] = chars(text);
  if (first === undefined || !isUppercase(first) || (second !== undefined && !isLowercase(second))) return text;
  return first.toLowerCase() + text.slice(first.length);
}

/** The same words, as they begin a line. */
export function capitalizedFirst(text: string): string {
  const first = chars(text)[0] ?? "";
  return first.toUpperCase() + text.slice(first.length);
}

/** As a sentence of its own, with a full stop if nothing else ends it. */
export function ended(text: string): string {
  const last = chars(text).at(-1);
  return last === undefined || last === "…" || /^\p{Sentence_Terminal}/u.test(last) ? text : `${text}.`;
}
