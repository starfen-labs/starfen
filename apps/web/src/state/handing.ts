// A yes to what the Personal Agent wants to hand another agent, in the folder that the user wants.
import { WorkFolders } from "../kit/ownfolder.ts";
import { machine } from "./home.ts";
import { setMachine, setPersonal } from "./settings.ts";
import { allow } from "./talk.ts";

/** Whether the user would have to open a folder first, before such work goes there without a question. */
export function isClosed(folder: string): boolean {
  const here = machine.get();
  return here !== undefined && !WorkFolders.takes(folder, here.folders);
}

/** `chosen` is the folder that the user picked instead, by its whole path, and an empty one is new. With
 * `always` it doesn't ask again: about this folder where that was closed, and else about any work. */
export async function handOver(talk: string, need: string, { folder, chosen, always }: { folder: string; chosen?: string; always: boolean }): Promise<void> {
  if (always && isClosed(folder)) await setMachine({ folders: [...(machine.get()?.folders ?? []), folder] });
  else if (always) await setPersonal({ settings: { scopes: { agents: { level: "free" } } } });
  await allow(talk, need, false, chosen === undefined ? undefined : { folder: chosen === "" ? null : chosen });
}
