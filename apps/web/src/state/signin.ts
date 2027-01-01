// Signing in to ChatGPT. OpenAI sends the user back to the computer that their browser runs on, so this
// works where that is the one that Starfen runs on. The server is asked until it knows how it went.
import { askSignIn, providers as askProviders } from "../api/agents.ts";
import { Failure } from "../api/client.ts";
import type { Provider } from "../api/wire.ts";
import { holdsBack } from "./arrival.ts";
import { providers, readBoth } from "./providers.ts";
import { may } from "./session.ts";
import { store } from "./store.ts";

/** `provider`: the account that is signed out, or none for a new one. `page`: where the user goes on. */
export type Signing = { provider: string | undefined; page?: string; problem?: string };
export const signing = store<Signing | undefined>(undefined);

export const canSignIn = (): boolean => ["127.0.0.1", "localhost", "[::1]"].includes(location.hostname) && may("settings:manage");

/** The page there is good for half an hour. */
const patience = 30 * 60_000;
const pace = 1500;

let turn = 0;

export function stopsSigningIn(): void {
  turn++;
  signing.set(undefined);
}

const isIn = (one: Provider) => one.kind === "chatgpt" && one.status !== "signed-out";

/** Gives back whether somebody is in now. */
export async function signIn(provider?: string): Promise<boolean> {
  const mine = ++turn;
  // It opens with the press: a browser holds back a page that comes by itself later.
  const tab = window.open("", "_blank");
  if (tab) tab.opener = null;
  signing.set({ provider });
  try {
    await holdsBack();
    const { url: page } = await askSignIn(provider);
    if (mine !== turn) return tab?.close(), false;
    tab?.location.replace(page);
    signing.set({ provider, page });
    const begun = Date.now();
    const before = await askProviders();
    const why = (all: typeof before) => (provider ? all.data.find((one) => one.id === provider)?.problem : all.problem) ?? undefined;
    const known = new Set(before.data.filter(isIn).map((one) => one.id));
    while (mine === turn && Date.now() - begun < patience) {
      await new Promise((done) => setTimeout(done, pace));
      const now = await askProviders().catch(() => undefined);
      if (mine !== turn) return false;
      if (!now) continue;
      if (now.data.some((one) => isIn(one) && !known.has(one.id))) {
        await readBoth();
        signing.set(undefined);
        return true;
      }
      const problem = why(now);
      if (!problem || problem === why(before)) continue;
      providers.set(now);
      signing.set({ provider, problem });
      return false;
    }
    if (mine === turn) signing.set(undefined);
  } catch (error) {
    tab?.close();
    if (mine === turn) signing.set({ provider, problem: error instanceof Failure ? error.message : "Starfen doesn’t answer." });
  }
  return false;
}
