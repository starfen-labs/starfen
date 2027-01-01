// What can be done with one file from a browser: take it along, hand on a link, or give it to
// another app of the phone.

import { note } from "../state/notes.ts";
import { copy } from "../platform/clipboard.ts";
import type { Source } from "./sources.ts";

/** Saves it where the browser keeps what it brings: nothing passes through the page's memory. */
export async function download(source: Source): Promise<void> {
  try {
    const link = document.createElement("a");
    link.href = await source.address();
    link.download = source.name;
    document.body.append(link);
    link.click();
    link.remove();
  } catch (error) {
    note(error instanceof Error ? error.message : "It can’t be brought right now.", { wrong: true });
  }
}

/** One after the other, with a moment between them: a browser drops what comes all at once. */
export async function downloadAll(sources: readonly Source[]): Promise<void> {
  for (const [index, source] of sources.entries()) {
    if (index > 0) await new Promise((done) => setTimeout(done, 350));
    await download(source);
  }
}

export async function copyLink(source: Source): Promise<void> {
  try {
    const whole = new URL(await source.address(), location.origin).href;
    if (await copy(whole)) note("Link copied. It opens this file and what is beside it until Starfen stops.");
    else note("This browser didn’t let the link be copied.", { wrong: true });
  } catch (error) {
    note(error instanceof Error ? error.message : "There’s no link right now.", { wrong: true });
  }
}

/** Whether this browser can give a file to other apps, as a phone does. */
export const canShare = typeof navigator !== "undefined" && typeof navigator.share === "function";

/** Gives words on to another app. Whoever closes the sheet for that again meant to. */
export const shareWords = (text: string): Promise<void> => navigator.share({ text }).catch(() => undefined);

/** The most that is read into the page to give it on. */
const mostToShare = 64_000_000;
const ready = new Map<string, File>();

/** Gives the file itself to another app. A browser wants that at once after a press, so a large one is fetched first, and the next press gives it. */
export async function share(source: Source): Promise<void> {
  try {
    let file = ready.get(source.key);
    const fresh = !file;
    if (!file) {
      if ((source.bytes ?? 0) > mostToShare) return void (await navigator.share({ title: source.name, url: new URL(await source.address(), location.origin).href }));
      const answer = await source.read();
      const bytes = await answer.blob();
      file = new File([bytes], source.name, { type: bytes.type || answer.headers.get("content-type") || "application/octet-stream" });
      ready.clear();
      ready.set(source.key, file);
    }
    if (!navigator.canShare?.({ files: [file] })) return void (await navigator.share({ title: source.name, url: new URL(await source.address(), location.origin).href }));
    try {
      await navigator.share({ files: [file], title: source.name });
    } catch (error) {
      // The press was too long ago by the time the file was here. It is here now.
      if (fresh && error instanceof DOMException && error.name === "NotAllowedError") note("It’s ready. Press Share once more.");
      else if (!(error instanceof DOMException && error.name === "AbortError")) throw error;
    }
  } catch (error) {
    if (error instanceof DOMException && error.name === "AbortError") return;
    note(error instanceof Error ? error.message : "It can’t be shared right now.", { wrong: true });
  }
}

type Item = { webkitGetAsEntry?: () => FileSystemEntry | null; getAsFile: () => File | null; kind: string };

function read(entry: FileSystemEntry, under: readonly string[]): Promise<{ file: File; under: readonly string[] }[]> {
  if (entry.isFile) {
    return new Promise((done) => (entry as FileSystemFileEntry).file((file) => done([{ file, under }]), () => done([])));
  }
  const reader = (entry as FileSystemDirectoryEntry).createReader();
  const inside: FileSystemEntry[] = [];
  // A folder tells what is in it a hundred at a time, until it tells nothing more.
  const more = (): Promise<void> =>
    new Promise((done) =>
      reader.readEntries(
        (some) => (some.length === 0 ? done() : (inside.push(...some), more().then(done))),
        () => done(),
      ),
    );
  return more().then(async () => (await Promise.all(inside.map((one) => read(one, [...under, entry.name])))).flat());
}

/** What was dropped: the files, and for a folder everything in it, each with the folders it lies in. */
export async function dropped(data: DataTransfer): Promise<{ file: File; under: readonly string[] }[]> {
  const items = [...(data.items as unknown as Item[])].filter((item) => item.kind === "file");
  const entries = items.map((item) => item.webkitGetAsEntry?.() ?? null);
  // The entries must be asked for at once: after the first wait the browser has taken them away.
  if (entries.some((entry) => entry?.isDirectory)) {
    return (await Promise.all(entries.flatMap((entry) => (entry ? [read(entry, [])] : [])))).flat();
  }
  return [...data.files].map((file) => ({ file, under: [] }));
}
