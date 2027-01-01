// Whether this browser is let in, and the steps of getting let in: a code, a number that both
// screens show, and the owner's yes.

import { Failure } from "../api/client.ts";
import { forget, keep, recall, signs } from "../api/device.ts";
import type { Mine } from "../api/device.ts";
import { claim, claimed, current, leave as giveBack } from "../api/devices.ts";
import { device, whenLocked } from "../api/here.ts";
import { makePair } from "../api/proof.ts";
import { allows } from "../api/scopes.ts";
import type { Key } from "../api/wire.ts";
import { called, code as read } from "../setup/code.ts";
import { store } from "./store.ts";

export type Session =
  /** Looking up what this browser kept. */
  | { at: "asking" }
  /** Not let in. `says` is why, in the server's words, if a key counted no more. */
  | { at: "apart"; says?: string }
  /** Let in before, but the server doesn't answer right now. */
  | { at: "away" }
  | { at: "joined"; key: Key };

export const session = store<Session>({ at: "asking" });

export type Joining =
  | { step: "code"; wrong?: string }
  | { step: "asking" }
  /** The number that the owner's screen shows too. None when the code came from that very computer. */
  | { step: "waiting"; check: string | null };

export const joining = store<Joining>({ step: "code" });

/** A code that came with the page's own address. It is taken out of the address at once. */
export const carried = store("");

/** Whether this browser may do something, such as `agents:write`. */
export function may(need: string): boolean {
  const now = session.get();
  return now.at === "joined" && allows(now.key.scopes, need);
}

let waiting: AbortController | undefined;
let looking: ReturnType<typeof setTimeout> | undefined;

function wait(time: number, signal?: AbortSignal): Promise<void> {
  return new Promise((done) => {
    const timer = setTimeout(done, time);
    signal?.addEventListener("abort", () => (clearTimeout(timer), done()), { once: true });
  });
}

/** Asks the server whose key this is. A server that is away is asked again, slower each time. */
async function enter(pause = 1000): Promise<void> {
  clearTimeout(looking);
  try {
    session.set({ at: "joined", key: await current() });
  } catch (error) {
    if (error instanceof Failure && error.isAway) {
      if (session.get().at !== "joined") session.set({ at: "away" });
      looking = setTimeout(() => void enter(Math.min(pause * 2, 30_000)), pause);
    } else if (!(error instanceof Failure && error.isLocked)) {
      session.set({ at: "apart", says: error instanceof Error ? error.message : "" });
    }
  }
}

/** Looks at the server again now, when the user asks for it. */
export function retry(): void {
  if (session.get().at === "away") void enter();
}

/** Reads what this browser kept, takes a code out of the address, and goes in if it has a key. */
export async function begin(): Promise<void> {
  const linked = read(location.hash);
  if (/#pair=/i.test(location.hash)) history.replaceState(history.state, "", location.pathname + location.search);
  let mine: Mine = {};
  try {
    mine = await recall();
  } catch {
    // A browser that keeps nothing, such as a private window, can still join for as long as it is open.
    if (signs) mine = { pair: await makePair() };
  }
  device.set(mine);
  whenLocked((why) => {
    const { key: _, server: __, ...rest } = device.get();
    device.set(rest);
    void keep(rest).catch(() => undefined);
    waiting?.abort();
    joining.set({ step: "code" });
    session.set({ at: "apart", says: why.status === 401 ? "" : why.message });
  });
  if (mine.key !== undefined) {
    await enter();
    if (session.get().at !== "apart") return;
  } else {
    session.set({ at: "apart" });
  }
  if (linked) {
    carried.set(linked);
    // On the computer that runs Starfen the code was made for this very browser: no need to press anything.
    if (location.hostname === "127.0.0.1") void join(linked);
  }
}

const refusals: Record<string, string> = {
  // Each code counts at one address only, and its link leads there.
  invalid_pairing_code: "That code doesn’t count at this address. Open its link instead, or ask for a new one.",
  pairing_denied: "It wasn’t allowed there.",
  pairing_expired: "Nobody allowed it in time. Ask for a new code, and try again.",
};

function words(error: unknown): string {
  if (error instanceof Failure) return (error.code !== null ? refusals[error.code] : undefined) ?? error.message;
  return error instanceof Error ? error.message : "That didn’t work. Try again.";
}

/** Sends a code as this browser, and waits until the owner said yes. */
export async function join(typed: string): Promise<void> {
  const code = read(typed);
  if (code === undefined) {
    joining.set({ step: "code", wrong: "A code has 16 letters and numbers. The other computer shows it." });
    return;
  }
  waiting?.abort();
  const mine = (waiting = new AbortController());
  joining.set({ step: "asking" });
  try {
    const answer = await claim(code, called(navigator.userAgent, navigator.maxTouchPoints), mine.signal);
    if (typeof answer.claim !== "string") throw new Error("The other computer didn’t say what to wait for.");
    joining.set({ step: "waiting", check: answer.check ?? null });
    const until = (answer.expires_at ?? Date.now() / 1000 + 300) * 1000;
    while (Date.now() < until) {
      const asked = Date.now();
      const joined = await claimed(answer.claim, 25, mine.signal);
      if (joined) {
        const now: Mine = { ...device.get(), key: joined.key };
        if (joined.server) now.server = joined.server;
        device.set(now);
        await keep(now).catch(() => undefined);
        // The card stays as it is until the page takes its place.
        carried.set("");
        await enter();
        return;
      }
      // An answer that came at once didn't wait, so this does: a stranger may ask only so often.
      if (Date.now() - asked < 5000) await wait(5000, mine.signal);
      if (mine.signal.aborted) return;
    }
    joining.set({ step: "code", wrong: refusals["pairing_expired"] ?? "" });
  } catch (error) {
    if (mine.signal.aborted) return;
    joining.set({ step: "code", wrong: words(error) });
  }
}

/** Stops waiting for a yes. */
export function cancel(): void {
  waiting?.abort();
  joining.set({ step: "code" });
}

/** Gives the key back, and forgets it: this browser is no device of the computer any more. */
export async function leave(): Promise<void> {
  try {
    await giveBack();
  } catch {
    // A key that the server knows no more is gone all the same.
  }
  await forget().catch(() => undefined);
  device.set(signs ? { pair: await makePair() } : {});
  await keep(device.get()).catch(() => undefined);
  joining.set({ step: "code" });
  session.set({ at: "apart" });
}
