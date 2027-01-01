// What runs behind a piece of work, for as long as somebody looks at it: what is over leaves the
// server's list, but stays here to be read.
import type { Task } from "../api/wire.ts";

/** What there is now, where it was before. What isn't there anymore is done, unless the user ended it. */
export function merged(before: readonly Task[], now: readonly Task[], ended: ReadonlySet<string>): readonly Task[] {
  const there = new Map(now.map((task) => [task.id, task]));
  const known = new Set(before.map((task) => task.id));
  const stay = before.flatMap((one): Task[] => {
    const same = there.get(one.id);
    if (same) return [same];
    return ended.has(one.id) ? [] : [{ ...one, status: "completed" }];
  });
  return [...stay, ...now.filter((task) => !known.has(task.id))];
}

/** What the user asks an agent for when something of its own stopped with an error. */
export const pleaseFix = (command: string, reason: string | undefined): string =>
  [`“${command}” stopped in the background with an error.`, reason === undefined ? "" : `It said: ${reason}`, "Please find out why, and fix it."].filter(Boolean).join(" ");

/** What one types in a terminal to go on with a session there. Agents keep those by the folder they were in. */
export function inTerminal(command: string, session: string, folder: string): string {
  if (command === "" || session === "") return "";
  const place = folder.replaceAll(/[^\p{L}\p{N}/._\-~+@%:,]/gu, "\\$&");
  return `${place === "" ? "" : `cd ${place} && `}${command} ${session}`;
}
