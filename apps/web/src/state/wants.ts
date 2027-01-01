// What each piece of work wants that waits for the user. The answer that it waits with says it, so
// each is asked for once.
import { response } from "../api/talks.ts";
import { OpenNeeds } from "../kit/liveturn.ts";
import { SkillWish } from "../kit/skills.ts";
import { some } from "../kit/swift.ts";
import { Step, type Need } from "../kit/work.ts";
import { plain } from "../text/markdown.ts";
import { homePath } from "./home.ts";
import { store } from "./store.ts";
import type { Row } from "./works.ts";

/** By the id of the answer. */
export const wants = store<Readonly<Record<string, Need>>>({});

/** The conversation whose card the keys are to go to, once it is there. */
export const callsCard = store<string | undefined>(undefined);

const asked = new Set<string>();

export async function lookAtWants(waiting: readonly Row[]): Promise<void> {
  await Promise.all(waiting.map(async ({ response: id, folder, there }) => {
    if (id === "" || there || asked.has(id)) return;
    asked.add(id);
    const told = await response(id).catch(() => undefined);
    const need = told && OpenNeeds.next(OpenNeeds.read(told.output, folder, homePath.get(), Date.now()));
    // One that doesn't say it yet is asked again another time.
    if (!need) return void asked.delete(id);
    wants.set((now) => ({ ...now, [id]: need }));
  }));
}

/** The same in one line. */
export function wish(need: Need | undefined): string {
  if (need?.kind === "approval") return need.approval.about.trim();
  return need?.kind === "question" ? plain(need.question.text) : "";
}

/** The same as a message from the agent: "Wants to run npm install". */
export function asks(need: Need | undefined): string {
  if (need?.kind !== "approval") return wish(need);
  const { type, about, handing, skill } = need.approval;
  if (skill) return `Wants to ${SkillWish.words(skill)}`;
  return `${Step.words(Step.make({ type, about, ...some("handing", handing), isUnfinished: true }), true)} ${about.trim()}`.trim();
}
