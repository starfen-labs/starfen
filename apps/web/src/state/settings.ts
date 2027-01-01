// How the computer and the Personal Agent are set. A change shows at once, and is taken back if the
// server says no.

import { changeMachine, changePersonal } from "../api/agents.ts";
import { Failure } from "../api/client.ts";
import { note } from "./notes.ts";
import { changing } from "./coming.ts";
import type { Changing } from "./coming.ts";
import { fen, machine } from "./home.ts";
import { laid, merged } from "./merge.ts";

type Patch = Record<string, unknown>;

async function change<T>(kept: Changing<T | undefined>, looks: (now: T) => T, send: () => Promise<T>): Promise<boolean> {
  try {
    await kept.change((now) => (now === undefined ? now : looks(now)), send);
    return true;
  } catch (error) {
    note(error instanceof Failure ? error.message : "Starfen doesn’t answer.", { wrong: true });
    return false;
  }
}

const [machines, persons] = [changing(machine), changing(fen)];

export const setMachine = (patch: Patch) => change(machines, (now) => merged(now, patch) as typeof now, () => changeMachine(patch));

/** `shows` is what it looks like until the server's answer is there, where that isn't what was sent. */
export const setPersonal = (patch: Patch, shows = patch) => change(persons, (now) => laid(now, shows), () => changePersonal(patch));
