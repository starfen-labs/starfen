// The Personal Agent as the kit reads it from what the server tells: its plans, how far it may go,
// the services it is connected to, and how long it sleeps. Without the talk, and without its files.

import { ask, part } from "../api/here.ts";
import type { Listed, Removed } from "../api/wire.ts";
import { note } from "./notes.ts";
import { Live } from "../kit/live.ts";
import type { PersonalAgent, Trust } from "../kit/personal.ts";
import { clock, fen, machine } from "./home.ts";
import { soon } from "./live.ts";
import { setPersonal } from "./settings.ts";
import { derived, store } from "./store.ts";

/** The services that it is connected to, as the server tells of them. */
const connections = store<readonly unknown[]>([]);

export const agent = derived([fen, machine, connections], (): PersonalAgent | undefined => {
  const told = fen.get();
  const { now, timeZone } = clock();
  return told && Live.personal(told, { now, zone: timeZone, connections: connections.get() });
});

async function lookAtServices(signal?: AbortSignal): Promise<void> {
  const all = await ask<Listed<unknown>>("GET", "/v1/connections", signal ? { signal } : {});
  if (connections.get() !== all.data) connections.set(all.data);
}

/** Keeps the services true while they are in sight. Gives back how to stop. */
export function watchServices(): () => void {
  const stop = new AbortController();
  const again = () => void (document.hidden || lookAtServices(stop.signal).catch(() => undefined));
  again();
  const timer = setInterval(again, 4000);
  return () => (stop.abort(), clearInterval(timer));
}

const reason = (error: unknown) => (error instanceof Error ? error.message : "Starfen doesn’t answer.");

/** Connects what these lines name. Gives back why not, if it can't. */
export async function connect(lines: string): Promise<string | undefined> {
  let told: unknown;
  try {
    told = JSON.parse(lines);
  } catch {
    return "These lines aren’t whole. Take all of them, from the first bracket to the last.";
  }
  // Only the inside of "mcpServers" may be pasted as well.
  const isWhole = typeof told === "object" && told !== null && "mcpServers" in told;
  try {
    await ask("POST", "/v1/connections", { body: isWhole ? told : { mcpServers: told } });
  } catch (error) {
    return reason(error);
  }
  soon();
  await lookAtServices().catch(() => undefined);
  return undefined;
}

export async function disconnect(id: string): Promise<void> {
  try {
    await ask<Removed>("DELETE", `/v1/connections/${part(id)}`);
    await lookAtServices();
    soon();
  } catch (error) {
    note(reason(error), { wrong: true });
  }
}

/** How far it may go with one tool of a service. */
export async function setTool(service: string, tool: string, trust: Trust): Promise<void> {
  const tools = agent.get()?.services.find((one) => one.id === service)?.tools ?? [];
  const off = tools.filter((one) => (one.id === tool ? trust === "off" : one.trust === "off")).map((one) => one.id);
  await setPersonal({ settings: { scopes: { [service]: { off, always: trust === "decide" ? {} : { [tool]: null } } } } });
}
