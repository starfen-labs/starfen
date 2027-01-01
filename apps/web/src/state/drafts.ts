// What waits in the box of each talk: the words typed so far, and the files that go along with
// what is said next. Nothing here is sent by itself.

import { upload } from "../api/files.ts";
import { pastedFiles } from "../platform/pastes.ts";
import { fitted } from "../platform/pictures.ts";
import { store } from "./store.ts";
import type { Store } from "./store.ts";

export type Given = {
  id: number;
  name: string;
  isPicture: boolean;
  /** A picture of it to show while it waits, kept by the browser until it goes. */
  preview?: string | undefined;
  /** What the server calls it, once it is there. */
  upload?: { id: string };
  /** Why it can't be given, if it can't. */
  wrong?: string;
};

export type Draft = { text: string; given: readonly Given[] };

const drafts = new Map<string, Store<Draft>>();
const stops = new Map<number, AbortController>();
let last = 0;

const where = (talk: string) => `starfen.draft.${talk}`;

function remembered(talk: string): string {
  try {
    return localStorage.getItem(where(talk)) ?? "";
  } catch {
    return "";
  }
}

/** The box of one talk. What was typed there is still there after the page was loaded again. */
export function draft(talk: string): Store<Draft> {
  let found = drafts.get(talk);
  if (!found) drafts.set(talk, (found = store<Draft>({ text: remembered(talk), given: [] })));
  return found;
}

export function type(talk: string, text: string): void {
  draft(talk).set((now) => ({ ...now, text }));
  try {
    if (text) localStorage.setItem(where(talk), text);
    else localStorage.removeItem(where(talk));
  } catch {
    // A browser that keeps nothing still has it for as long as the page is open.
  }
}

function change(talk: string, id: number, with_: Partial<Given>): void {
  draft(talk).set((now) => ({ ...now, given: now.given.map((one) => (one.id === id ? { ...one, ...with_ } : one)) }));
}

/** What comes into a box: a file that is read when it is asked for, and what the server calls it if it has it already. */
export type Coming = { name: string; isPicture: boolean; read: (signal: AbortSignal) => Promise<File>; there?: { id: string } | undefined };

/** Puts something into the box. It goes to the server at once, and waits there for the message. */
export function bring(talk: string, { name, isPicture, read, there }: Coming, preview?: string): void {
  const id = ++last;
  const stop = new AbortController();
  stops.set(id, stop);
  draft(talk).set((now) => ({ ...now, given: [...now.given, { id, name, isPicture, preview }] }));
  const arrive = async (): Promise<void> => {
    if (there && !isPicture) return change(talk, id, { upload: there });
    const whole = await read(stop.signal);
    const fit = isPicture ? await fitted(whole) : { file: whole, isPicture };
    stop.signal.throwIfAborted();
    if (fit.file !== whole || !fit.isPicture || !preview) {
      if (preview) URL.revokeObjectURL(preview);
      change(talk, id, { name: fit.file.name || name, isPicture: fit.isPicture, preview: fit.isPicture ? URL.createObjectURL(fit.file) : undefined });
    }
    change(talk, id, { upload: there && fit.file === whole ? there : await upload(fit.file, stop.signal) });
  };
  arrive()
    .catch((error: unknown) => {
      if (!stop.signal.aborted) change(talk, id, { wrong: error instanceof Error ? error.message : "It couldn’t be given." });
    })
    .finally(() => stops.delete(id));
}

/** Pictures that every browser shows, so one can be seen before anything is done with it. */
const shown = /^image\/(png|jpeg|gif|webp)$/;

/** Puts files of this device into the box. */
export function give(talk: string, files: Iterable<File>): void {
  for (const file of files) {
    // A drawing in SVG is text to agents.
    const isPicture = file.type.startsWith("image/") && file.type !== "image/svg+xml";
    const coming = { name: file.name, isPicture, read: () => Promise.resolve(file) };
    bring(talk, coming, shown.test(file.type) ? URL.createObjectURL(file) : undefined);
  }
}

/** The box that the keys are to go to, since something was put into it from another place. */
export const called = store<string | undefined>(undefined);

/** Puts what was pasted beside the box into it, and has the keys go there. */
export function paste(talk: string, what: DataTransfer): boolean {
  const words = what.getData("text/plain");
  if (what.files.length > 0) give(talk, pastedFiles(what));
  else if (words !== "") type(talk, draft(talk).get().text + words);
  else return false;
  called.set(talk);
  return true;
}

function gone(one: Given): void {
  stops.get(one.id)?.abort();
  if (one.preview) URL.revokeObjectURL(one.preview);
}

/** Takes one file out of the box again. */
export function leaveOut(talk: string, id: number): void {
  draft(talk).set((now) => {
    now.given.filter((one) => one.id === id).forEach(gone);
    return { ...now, given: now.given.filter((one) => one.id !== id) };
  });
}

/** Empties the box, once what was in it has gone. */
export function sent(talk: string): void {
  type(talk, "");
  draft(talk).set((now) => {
    now.given.forEach((one) => one.preview && URL.revokeObjectURL(one.preview));
    return { text: "", given: [] };
  });
}

/** Empties the box as its message leaves, so that one can go on typing. If it couldn't be said, it is put back. */
export async function goes(talk: string, message: Promise<boolean>): Promise<void> {
  const { text, given } = draft(talk).get();
  type(talk, "");
  draft(talk).set({ text: "", given: [] });
  if (await message) return given.forEach((one) => one.preview && URL.revokeObjectURL(one.preview));
  type(talk, [text, draft(talk).get().text].filter(Boolean).join("\n"));
  draft(talk).set((now) => ({ ...now, given: [...given, ...now.given] }));
}

/** Whether every file in the box is there, so that the message can go. */
export function isReady(now: Draft): boolean {
  return now.given.every((one) => one.upload !== undefined);
}

/** What goes to the server for these words and files: the files first, then what was said. */
export function said(text: string, given: readonly Given[]): string | readonly unknown[] {
  const files = given.flatMap((one) => (one.upload ? [one] : []));
  if (files.length === 0) return text;
  const content: unknown[] = files.map((one) =>
    one.isPicture ? { type: "input_image", file_id: one.upload?.id } : { type: "input_file", file_id: one.upload?.id, filename: one.name },
  );
  if (text !== "") content.push({ type: "input_text", text });
  return [{ role: "user", content }];
}
