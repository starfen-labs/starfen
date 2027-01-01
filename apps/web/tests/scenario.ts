// The made-up world that tests play in, from `scenarios/` at the root of the repository: the same
// people, files, models and hosts as in the server's tests and the Mac app's.
import { readFileSync } from "node:fs";

const root = new URL("../../../scenarios/", import.meta.url);

type Value = string | string[];

/** Reads the lines that the scenario files have: `[section]`, `key = "text"` and `key = ["a", "b"]`. */
export function read(text: string, prefix: string): Map<string, Value> {
  const found = new Map<string, Value>();
  let section = prefix;
  let open: { key: string; text: string } | undefined;
  for (const raw of text.split("\n")) {
    const line = raw.trim();
    if (open) {
      open.text += line;
      if (!line.endsWith("]")) continue;
      found.set(open.key, JSON.parse(open.text.replace(/,\s*\]$/, "]")) as string[]);
      open = undefined;
    } else if (line.startsWith("[")) {
      section = `${line.slice(1, line.indexOf("]"))}.`;
    } else if (line !== "" && !line.startsWith("#")) {
      const at = line.indexOf("=");
      const [key, value] = [section + line.slice(0, at).trim(), line.slice(at + 1).trim()];
      if (value.startsWith("[") && !value.endsWith("]")) open = { key, text: value };
      else found.set(key, JSON.parse(value.replace(/,\s*\]$/, "]")) as Value);
    }
  }
  return found;
}

export type Scenario = {
  /** One made-up thing, such as `s("files.plan")`. A key that isn't there is a mistake in the test. */
  (key: string): string;
  list(key: string): string[];
  /** A text with each `{key}` in it filled in. */
  fill(template: string): string;
};

let made: Scenario | undefined;

export function scenario(owner = "mia", agent = "fen", task = "trip"): Scenario {
  if (made && owner === "mia" && agent === "fen" && task === "trip") return made;
  const file = (path: string) => readFileSync(new URL(path, root), "utf8");
  const all = new Map<string, Value>([
    ...read(file(`owners/${owner}.toml`), "owner."),
    ...read(file(`agents/${agent}.toml`), "agent."),
    ...read(file(`tasks/${task}.toml`), ""),
    ...read(file("shared.toml"), ""),
  ]);
  const one = (key: string): Value => {
    const value = all.get(key);
    if (value === undefined) throw new Error(`the scenario has no "${key}"`);
    return value;
  };
  const s = ((key: string) => {
    const value = one(key);
    if (typeof value !== "string") throw new Error(`"${key}" is a list: ask for it with list()`);
    return value;
  }) as Scenario;
  s.list = (key) => [one(key)].flat();
  s.fill = (template) => template.replace(/\{([a-z_0-9.]+)\}/g, (_, key: string) => s(key));
  if (owner === "mia" && agent === "fen" && task === "trip") made = s;
  return s;
}
