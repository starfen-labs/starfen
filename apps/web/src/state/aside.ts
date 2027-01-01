// What is asked on the side of each talk. It lives as long as its bubble: nobody keeps any of it.

import { events } from "../api/stream.ts";
import * as api from "../api/talks.ts";
import { Aside } from "../kit/aside.ts";
import type { AsideAnswer } from "../kit/aside.ts";
import { store } from "./store.ts";
import type { Store } from "./store.ts";
import { modelOf } from "./talk.ts";

const all = new Map<string, Store<Aside | undefined>>();
const wait = (time: number) => new Promise((done) => setTimeout(done, time));
let last = 0;

/** The bubble of a talk, if it is open. */
export function asideOf(talk: string): Store<Aside | undefined> {
  let found = all.get(talk);
  if (!found) all.set(talk, (found = store<Aside | undefined>(undefined)));
  return found;
}

/** Opens the bubble, with what was typed for it so far. */
export function openAside(talk: string, words = ""): void {
  asideOf(talk).set((now) => (now ? { ...now, draft: now.draft + words } : Aside.make(words)));
}

/** Lets it burst, and what was asked in it is gone. */
export const closeAside = (talk: string): void => asideOf(talk).set(undefined);

export const write = (talk: string, draft: string): void => asideOf(talk).set((now) => now && { ...now, draft });

/** Asks something. What the agent does goes on, and it remembers nothing of this. */
export function askAside(talk: string, question: string): void {
  const id = String(++last);
  asideOf(talk).set((now) => Aside.ask({ ...(now ?? Aside.make()), draft: "" }, question, id));
  answerAside(talk, id);
}

/** Waits for an answer. A stream says all the while that it goes on: a connection that is silent for so long would be cut. */
async function answerTo(talk: string, aside: Aside, id: string): Promise<AsideAnswer> {
  let response = await api.aside(modelOf(talk), talk, Aside.input(aside, id));
  const stop = new AbortController();
  const unwatch = asideOf(talk).subscribe(() => asideOf(talk).get() || stop.abort());
  try {
    for (let breaks = 0; ; ) {
      const answer = Aside.read(response);
      if (answer) return answer;
      try {
        for await (const _ of events(await api.follow(response.id, stop.signal)));
      } catch (error) {
        breaks += 1;
        if (breaks >= 5 || stop.signal.aborted) throw error;
        await wait(1000);
      }
      response = await api.response(response.id);
    }
  } finally {
    unwatch();
  }
}

/** Has a question answered, the first time or once more. */
export function answerAside(talk: string, id: string): void {
  const bubble = asideOf(talk);
  bubble.set((now) => now && Aside.take(now, { kind: "waits" }, id));
  const aside = bubble.get();
  if (!aside) return;
  const take = (answer: AsideAnswer) => bubble.set((now) => now && Aside.take(now, answer, id));
  answerTo(talk, aside, id).then(take, (error: unknown) => take({ kind: "failed", why: error instanceof Error ? error.message : "It couldn’t be asked right now." }));
}
