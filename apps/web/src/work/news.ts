// What is new between two looks at the work: an agent that began to wait for the user, or is done.
import type { Elsewhere } from "../kit/elsewhere.ts";
import type { Standing } from "../state/works.ts";

/** `response` is the answer that it gave last. */
export type Told = { title: string; standing: Standing; response?: string; there?: Elsewhere };
export type News = { id: string; title: string; what: "needs" | "done" | "wrong"; there?: Elsewhere };

export function news(before: ReadonlyMap<string, Told>, now: ReadonlyMap<string, Told>): News[] {
  const all: News[] = [];
  for (const [id, { title, standing, response, there }] of now) {
    const was = before.get(id);
    const add = (what: News["what"]) => all.push({ id, title, what, ...(there && { there }) });
    // What the page didn't know yet is no news: it just looked for the first time.
    if (was === undefined) continue;
    // A page behind others looks seldom. An answer can have begun and be over since the last time.
    const isOther = was.response !== response;
    if (standing === "waiting" && (was.standing !== "waiting" || isOther)) add("needs");
    // Whoever asked something short in another app is still there, and sees its end.
    else if ((standing === "done" || standing === "wrong") && (was.standing === "working" || isOther) && !there?.wasBrief) add(standing);
  }
  return all;
}
