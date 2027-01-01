// The first pages, for a user whom the Personal Agent doesn't know yet: whether they are due, how far
// the user is, and what the answers do. Only a device that may manage the settings sees them.

import { introduce, introduction, machine as askMachine } from "../api/agents.ts";
import { Arrival, type Asked } from "../kit/arrival.ts";
import type { ComputerSize } from "../kit/computeroffer.ts";
import { Reading } from "../kit/introduction.ts";
import { bool } from "../kit/json.ts";
import { fen, machine } from "./home.ts";
import { readsAbout, reason } from "./introduction.ts";
import { kept } from "./kept.ts";
import { soon } from "./live.ts";
import { may, session } from "./session.ts";
import { derived, store } from "./store.ts";

/** Nobody waits longer than this to be asked, or to get to the app. */
const PATIENCE = 4000;

/** How far the user is. Nothing where the two know each other, and for as long as that is put off. */
export const arrival = store<Arrival | undefined>(undefined);
/** Why something of it didn't work. */
export const trouble = store<string | undefined>(undefined);
/** Whether what the user says of themselves is on its way. */
export const keeps = store(false);

/** The key with which this browser learned that the two have met: nobody asks for that again. */
const met = kept("met", "");
/** The user wanted to see it all first. They are asked again once the agent has something to think with. */
const later = kept("later", false);
/** The key with which it was asked already whether they have. */
const looked = store("");
/** Whether they are known to be strangers. */
let isUnmet = false;

/** Whose key it is, where that may introduce the user. */
function mine(): string {
  const now = session.get();
  return now.at === "joined" && may("settings:manage") ? now.key.id : "";
}

/** Whether nobody knows yet if the two have met. Until then nothing else is shown. */
export const asksWhoMet = derived([session, met, looked], () => mine() !== "" && met.get() !== mine() && looked.get() !== mine());

export async function lookWhoMet(): Promise<void> {
  const key = mine();
  try {
    // It says no hello of its own for as long as somebody introduces the user.
    const told = await introduction({}, AbortSignal.timeout(PATIENCE));
    isUnmet = bool(told, "met") === false;
    if (!isUnmet) met.set(key);
    else if (!later.get()) begin();
  } catch {
    // Then the page opens as it is, and asks another time.
  }
  looked.set(key);
}

/** Begins with the question who is here, or with one of the others. */
function begin(first?: Asked): void {
  trouble.set(undefined);
  arrival.set(Arrival.begin(first));
  void lookAround();
}

const change = (how: (now: Arrival) => Arrival) => arrival.set((now) => now && how(now));

/** Which agents are here, at once, and then what each of them knows about the user, which takes a moment. */
export async function lookAround(): Promise<void> {
  try {
    const here = machine.get() ?? (await askMachine());
    change((now) => Arrival.seeMachine(now, here));
    const told = await introduction({ include: "agents" });
    change((now) => Arrival.see(now, told));
  } catch (error) {
    trouble.set(reason(error));
  }
}

let reading: AbortController | undefined;

export const changeReading = (how: (know: Reading) => Reading) => change((now) => Arrival.reads(now, how));
export const chooseSize = (size: ComputerSize) => change((now) => ({ ...now, size }));

/** Has it read what the user allowed, and shows what it finds out as soon as it does. */
export function read(): void {
  const now = arrival.get();
  if (!now) return;
  reading?.abort();
  reading = new AbortController();
  changeReading(Reading.start);
  void readsAbout(now.know.chosen, changeReading, reading.signal);
}

/** Whoever went back doesn't wait for it any more, and the server stops as well. */
export function stopReading(): void {
  reading?.abort();
  changeReading(Reading.back);
}

/** Tells the Personal Agent what the user says is right, or nothing at all. From then on the two know each
 * other, and `over` does what ends the pages. */
export async function introduceMe(lines: ReturnType<typeof Reading.kept>, asksComputer: boolean, over: (change: () => void) => void): Promise<void> {
  keeps.set(true);
  trouble.set(undefined);
  try {
    await introduce(lines);
    reading?.abort();
    isUnmet = false;
    met.set(mine());
    later.set(false);
    soon();
    if (asksComputer) change((now) => ({ ...now, isMet: true }));
    else over(leave);
  } catch (error) {
    trouble.set(reason(error));
  }
  keeps.set(false);
}

/** To the talk with the Personal Agent. */
export function leave(): void {
  reading?.abort();
  arrival.set(undefined);
}

export function arriveLater(): void {
  later.set(true);
  leave();
}

/** A stranger who puts it off is asked again once the agent can think. Until then it says no hello of its own. */
export function comesBack(): () => void {
  const asks = () => void (isUnmet && later.get() && !arrival.get() && fen.get()?.ready && begin("sources"));
  asks();
  return fen.subscribe(asks);
}

/** Asked before it gets something to think with, or it would say hello to somebody whom it doesn't know. */
export const holdsBack = async (): Promise<void> => void (isUnmet && (await introduction().catch(() => undefined)));
