// What the user asks on the side of a talk, with `/btw`. The agent answers that also while it
// works, without its tools, and the conversation remembers none of it.

import { list, string, text } from "./json.ts";

export type AsideAnswer = { kind: "waits" } | { kind: "said"; text: string } | { kind: "failed"; why: string };
export type AsideAsk = { id: string; question: string; answer: AsideAnswer };
export type Aside = {
  asks: readonly AsideAsk[];
  /** What is written for the next question. */
  draft: string;
};

export const Aside = {
  make: (draft = ""): Aside => ({ asks: [], draft }),

  /** Whether the last question has no answer yet. */
  isWaiting: (aside: Aside): boolean => aside.asks.at(-1)?.answer.kind === "waits",

  ask: (aside: Aside, question: string, id: string): Aside => ({ ...aside, asks: [...aside.asks, { id, question, answer: { kind: "waits" } }] }),

  /** Takes the answer to a question. One that isn't asked any more needs none. */
  take(aside: Aside, answer: AsideAnswer, id: string): Aside {
    if (!aside.asks.some((ask) => ask.id === id)) return aside;
    return { ...aside, asks: aside.asks.map((ask) => (ask.id === id ? { ...ask, answer } : ask)) };
  },

  /** A question as it is sent, after those before it and their answers: nobody but this page has them. */
  input(aside: Aside, id: string): { role: "user" | "assistant"; content: string }[] {
    const until = aside.asks.findIndex((ask) => ask.id === id);
    if (until < 0) return [];
    const before = aside.asks.slice(0, until).flatMap(({ question, answer }) =>
      answer.kind === "said" ? [{ role: "user" as const, content: question }, { role: "assistant" as const, content: answer.text }] : []);
    return [...before, { role: "user", content: aside.asks[until]?.question ?? "" }];
  },

  /** What came of a question, from the response that answers it. Nothing for as long as that goes on. */
  read(response: unknown): AsideAnswer | undefined {
    if (["queued", "in_progress"].includes(text(response, "status"))) return undefined;
    const problem = string(response, "error", "message");
    if (problem !== undefined) return { kind: "failed", why: problem };
    const said = list(response, "output").flatMap((item) => list(item, "content")).flatMap((part) => string(part, "text") ?? []).join("\n");
    return said === "" ? { kind: "failed", why: "It didn’t say anything." } : { kind: "said", text: said };
  },
};
