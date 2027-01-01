// Where the Personal Agent's models come from. They change seldom, so they are read when a page
// shows them, and after each change.
import { addProvider, personal, providers as askProviders, removeProvider, renameProvider } from "../api/agents.ts";
import { Failure } from "../api/client.ts";
import type { Provider } from "../api/wire.ts";
import { Thinking } from "../kit/thinking.ts";
import { holdsBack } from "./arrival.ts";
import { fen } from "./home.ts";
import { soon } from "./live.ts";
import { note } from "./notes.ts";
import { derived, store } from "./store.ts";

export const providers = store<{ data: Provider[]; problem: string | null } | undefined>(undefined);
/** What the Personal Agent thinks with. Nothing until both are known. */
export const thinking = derived([fen, providers], () => (fen.get() && providers.get() ? Thinking.read(fen.get(), providers.get()) : undefined));

export async function readProviders(): Promise<void> {
  providers.set(await askProviders());
}

/** After a change. The server may have picked a model by itself, so that is known before the provider shows. */
export async function readBoth(): Promise<void> {
  const [agent, all] = await Promise.all([personal({}), askProviders()]);
  fen.set(agent);
  providers.set(all);
  soon();
}

/** Adds one, with its models. Gives back why that didn't work, in the server's words. */
export async function add(what: { url: string; key?: string; name?: string }): Promise<string | undefined> {
  try {
    await holdsBack();
    await addProvider(what);
    await readBoth();
    return undefined;
  } catch (error) {
    return error instanceof Failure ? error.message : "Starfen doesn’t answer.";
  }
}

export async function remove(id: string): Promise<void> {
  const { revoked } = await removeProvider(id);
  if (revoked === false) note("You’re signed out here, but OpenAI couldn’t be told. You can disconnect Starfen in ChatGPT’s settings.", { wrong: true });
  await readBoth();
}

/** Without a name, it gets the one that it had at first. */
export async function rename(id: string, name: string): Promise<void> {
  await renameProvider(id, name);
  await readProviders();
}
