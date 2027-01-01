// The Personal Agent's own computer: how it stands, and what can be done with it. The server makes,
// starts and stops it by itself, and tells meanwhile how far it is.

import {
  changeComputer, computers as askComputers, deleteComputer, giveTurn, images as askImages, makeComputer, restoreComputer, startComputer, stopComputer, writeThere,
} from "../api/computers.ts";
import type { ComputerTold, Image } from "../api/wire.ts";
import { ComputerOffer, ComputerSize, CopyPlan } from "../kit/computeroffer.ts";
import { Live } from "../kit/live.ts";
import { Computer, type ComputerSeenFolder } from "../kit/world.ts";
import { fen, machine } from "./home.ts";
import { note } from "./notes.ts";
import { setMachine, setPersonal } from "./settings.ts";
import { derived, store } from "./store.ts";

/** Every computer, as the server told of them last. */
const told = store<readonly ComputerTold[] | undefined>(undefined);
const images = store<readonly Image[]>([]);
/** One that was asked for a moment ago: the server tells of it only once it is there. */
const coming = store<Computer | undefined>(undefined);

/** The one that is the Personal Agent's. Which one that is, its settings say. */
export const computer = derived([told, coming, fen, machine, images], () => {
  const found = told.get()?.find((one) => one.id === fen.get()?.computer);
  return found ? Live.computer(found, machine.get(), images.get()) : coming.get();
});

/** Whether it is known by now if there is one. */
export const isComputerKnown = derived([told, fen], () => told.get() !== undefined && fen.get() !== undefined);

/** Whether the Personal Agent may have one at all. */
export const usesComputer = derived([fen], () => fen.get()?.scopes.find((scope) => scope.id === "computer")?.on !== false);

/** What one can be where Starfen runs. Nothing until the server said so. */
export const offer = derived([machine, images], () => ComputerOffer.read(machine.get(), images.get()));

/** Whether it has none, and can have one. Whoever said that it goes without isn't asked again. */
export const lacksComputer = derived([isComputerKnown, computer, offer, usesComputer], () => isComputerKnown.get() && !computer.get() && offer.get() !== undefined && usesComputer.get());

/** Asked once: what one can begin with doesn't change while the server runs. */
export function lookAtImages(): void {
  if (images.get().length === 0) askImages().then((all) => images.set(all.data), () => undefined);
}

export async function lookAtComputers(signal: AbortSignal): Promise<void> {
  const before = told.get();
  const all = await askComputers(signal);
  // What was changed here since then is newer than this answer.
  if (told.get() !== before) return;
  told.set(all.data);
  if (all.data.some((one) => one.id === fen.get()?.computer)) coming.set(undefined);
}

/** Where its screen lies over the page: not at all, on a sheet, or over the whole of this screen. */
export const showsScreen = store<"" | "sheet" | "whole">("");

const put = (id: string, changes: Partial<ComputerTold>) => told.set((now) => now?.map((one) => (one.id === id ? { ...one, ...changes } : one)));
const wrong = (error: unknown) => note(error instanceof Error ? error.message : "Starfen doesn’t answer.", { wrong: true });

/** Does something with it. It looks done at once, and is taken back if the server says no. */
async function does(guess: Partial<ComputerTold>, act: (id: string) => Promise<ComputerTold>): Promise<boolean> {
  const id = computer.get()?.id;
  if (!id) return false;
  const before = told.get();
  put(id, guess);
  const guessed = told.get();
  try {
    put(id, await act(id));
    return true;
  } catch (error) {
    if (told.get() === guessed) told.set(before);
    wrong(error);
    return false;
  }
}

/** Whether the user is at it on this device: where they took over, or went on. That ends with their turn. */
export const usesHere = store(false);
computer.subscribe(() => computer.get()?.turn === "user" || usesHere.set(false));

export function take(): Promise<boolean> {
  const done = does({ controlled_by: "user" }, (id) => giveTurn(id, "user"));
  usesHere.set(true);
  return done;
}
export const giveBack = () => does({ controlled_by: "agent", request: null }, (id) => giveTurn(id, "agent"));
export const turnOn = () => does({ status: "starting", error: null }, startComputer);
export const turnOff = () => does({ status: "stopping" }, stopComputer);
export const rename = (name: string) => does({ name }, (id) => changeComputer(id, { name }));
export const resize = (size: ComputerSize) => does({ size: ComputerSize.json(size) }, (id) => changeComputer(id, { size: ComputerSize.json(size) }));

export function showFolders(all: readonly ComputerSeenFolder[]): Promise<boolean> {
  const folders = all.map((one) => ({ path: one.path, writable: one.isWritable }));
  return does({ folders }, (id) => changeComputer(id, { folders }));
}

/** All that Starfen copies is copied at the same time, so this is a setting of the machine. */
export const setCopies = (plan: CopyPlan) => setMachine({ computers: { backups: CopyPlan.json(plan) } });

/** Goes back to a copy of it. It has to be off for that, so it is turned off and waited for first. */
export async function restore(copy: number): Promise<boolean> {
  const isOff = () => ["off", "failed"].includes(computer.get()?.power ?? "off");
  if (!isOff() && !(await turnOff())) return false;
  for (let tries = 0; !isOff() && tries < 90; tries += 1) {
    await new Promise((done) => setTimeout(done, 2000));
    await askComputers().then((all) => told.set(all.data), () => undefined);
  }
  return does({}, (id) => restoreComputer(id, copy / 1000));
}

/** Lets the Personal Agent have one, or not. Without it, it gets no tools for one and never sets one up. */
const allow = (on: boolean): Promise<boolean> => setPersonal({ settings: { scopes: { computer: { on } } } });

export const doWithout = () => allow(false);

/** Has one made, as large as the user chose: new ones get that from now on. Whoever wants one wants it used. */
export async function make(size: ComputerSize): Promise<void> {
  if (computer.get()) return;
  coming.set(Computer.make({ id: "", name: "Computer", system: offer.get()?.system ?? "", power: "preparing", ...size }));
  const isMade = async () => {
    if (!usesComputer.get() && !(await allow(true))) return false;
    if (!(await setMachine({ computers: { size: ComputerSize.json(size) } }))) return false;
    const made = await makeComputer();
    told.set((now) => [...(now ?? []), made]);
    fen.set((now) => now && { ...now, computer: made.id });
    return true;
  };
  await isMade().catch(wrong);
  // The server tells of it from now on, or there is none.
  coming.set(undefined);
}

export async function remove(): Promise<void> {
  const id = computer.get()?.id;
  if (!id) return;
  try {
    await deleteComputer(id);
    fen.set((now) => now && { ...now, computer: null });
    told.set((now) => now?.filter((one) => one.id !== id));
  } catch (error) {
    wrong(error);
  }
}

/** Writes something there. What went wrong is said, and nothing else comes of it. */
export const write = (id: string, text: string) => writeThere(id, text).then(() => undefined, wrong);
