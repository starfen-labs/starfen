// What a message can begin with, after a slash: the app's own commands and an agent's.

import { list, strings, text } from "./json.ts";
import { chars, isWhitespace, trimmed } from "./swift.ts";

/** Something that a message can begin with, after a slash. It goes by its name. */
export type Command = {
  name: string;
  /** Other names for it. */
  aliases: string[];
  /** What can come after it, such as `[name]`, or must, such as `<question>`. */
  hint: string;
  about: string;
  /** Whether the app does it itself. The rest is sent to the agent as it was written. */
  isOurs: boolean;
};

export const Command = {
  make(name: string, fields: Partial<Omit<Command, "name">> = {}): Command {
    return { name, aliases: [], hint: "", about: "", isOurs: false, ...fields };
  },

  /** Whether it can't run without more words after it. */
  needsMore(command: Command): boolean {
    return command.hint.startsWith("<") && !command.hint.startsWith("<optional");
  },
};

const own = (name: string, about: string, fields: Partial<Command> = {}): Command => Command.make(name, { about, isOurs: true, ...fields });

const all: Command[] = [
  own("clear", "Start over with an empty mind. The old conversation stays in /resume", { aliases: ["new", "reset"] }),
  own("rename", "Call this work something else", { aliases: ["title"], hint: "[name]" }),
  own("btw", "Ask something on the side, in a bubble of its own. The conversation won’t remember it", { hint: "<question>" }),
  own("model", "Choose its model", { hint: "[name]" }),
  own("effort", "Choose how much it thinks", { hint: "[low|medium|high|xhigh|max]" }),
  own("permissions", "Choose what it may do without asking", { aliases: ["allowed-tools"] }),
  own("plan", "Make a plan before it changes anything", { hint: "[what]" }),
  own("resume", "Go on with a session from another app", { aliases: ["continue"] }),
  own("rewind", "Go back to before something you said", { aliases: ["checkpoint", "undo"] }),
  own("diff", "See what it changed in this conversation"),
  own("files", "See the files in its folder"),
  own("add-dir", "Let it use one more folder", { hint: "[folder]" }),
  own("usage", "See how much of your plan is left, and what used it up", { aliases: ["cost", "stats"] }),
  own("status", "See its model, its folders, and how far it may go"),
  own("memory", "Read and change what it knows"),
  own("copy", "Copy its last answer"),
  own("theme", "Day or night"),
  own("help", "See every command"),
];

// Those that only make sense for work in a folder, and those that only make sense for the Personal Agent.
const works = new Set(["rename", "model", "effort", "permissions", "plan", "resume", "rewind", "diff", "files", "add-dir", "status", "usage"]);
const personal = new Set(["memory"]);

export const Commands = {
  /** What the app does itself for a conversation. A Personal Agent has no folder, and its models are
   * set once in its mind: what is only for work in a folder is left out for it. */
  ours(isPersonal: boolean): Command[] {
    // A Working Agent keeps the old talk as a session. The Personal Agent keeps what it wrote down.
    const clear = "Start over with an empty mind. What it wrote down stays";
    return all
      .filter((command) => !(isPersonal ? works : personal).has(command.name))
      .map((command) => (command.name === "clear" && isPersonal ? { ...command, about: clear } : { ...command }));
  },

  /** What most people reach for, best first. Whatever isn't here comes after, and a plugin's own after that. */
  useful: (
    "clear compact resume rewind btw model effort plan permissions context usage files diff add-dir init review code-review " +
    "branch rename memory mcp skills tasks copy export status"
  ).split(" ") as readonly string[],

  /** What was typed after `/btw` and a space: from there on it is said on the side. Nothing for anything else. */
  aside(typed: string): string | undefined {
    const letters = chars(typed);
    const space = letters.findIndex(isWhitespace);
    if (space < 0 || letters.slice(0, space).join("").toLowerCase() !== "/btw") return undefined;
    return letters.slice(space + 1).join("");
  },

  /** The commands for what was typed, the best match first and then the most useful. The app's own
   * come before an agent's of the same name. */
  list(ours: readonly Command[], agents: readonly Command[], typed: string): Command[] {
    const wanted = (typed.startsWith("/") ? typed.slice(1) : typed).toLowerCase();
    const taken = new Set(ours.flatMap((command) => [command.name, ...command.aliases]));
    const fit = (command: Command): number => {
      if (command.name.toLowerCase().startsWith(wanted)) return 0;
      if (command.aliases.some((alias) => alias.toLowerCase().startsWith(wanted))) return 1;
      return command.name.toLowerCase().includes(wanted) ? 2 : 9;
    };
    const place = (command: Command): number => {
      const at = Commands.useful.indexOf(command.name);
      return at >= 0 ? at : command.name.includes(":") ? 999 : 99;
    };
    return [...ours, ...agents.filter((command) => !taken.has(command.name))]
      .map((command, offset) => ({ command, offset }))
      .filter((one) => fit(one.command) < 9)
      .sort((one, other) => fit(one.command) - fit(other.command) || place(one.command) - place(other.command) || one.offset - other.offset)
      .map((one) => one.command);
  },

  /** The command that a message begins with, and what comes after it. Nothing for a message that isn't one. */
  parse(text: string): { name: string; more: string } | undefined {
    if (!text.startsWith("/")) return undefined;
    const rest = chars(text).slice(1);
    const end = rest.findIndex(isWhitespace);
    const name = rest.slice(0, end < 0 ? rest.length : end).join("");
    return name === "" ? undefined : { name, more: trimmed(rest.slice(end < 0 ? rest.length : end).join("")) };
  },

  /** The one of the app's own that a message asks for, by its name or another name of it. */
  oursNamed(name: string, ours: readonly Command[]): Command | undefined {
    return ours.find((command) => command.name === name || command.aliases.includes(name));
  },

  /** An agent's own commands, as the server tells them: `[{name, aliases, hint, description}]`. */
  agents(json: unknown): Command[] {
    return list(json).flatMap((command) => {
      const name = text(command, "name");
      if (name === "") return [];
      return [Command.make(name, { aliases: strings(command, "aliases"), hint: text(command, "hint"), about: text(command, "description") })];
    });
  },
};
