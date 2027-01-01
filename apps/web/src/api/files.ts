// Files: what is given along with a message, and the folders of the computer, which the server
// lets a client read and change as WebDAV does.

import { ask, part, send, signed, address } from "./here.ts";
import type { Listed, Removed, Upload } from "./wire.ts";

/** One thing in a folder, as its listing tells it. */
export type Entry = { path: string; name: string; isFolder: boolean; bytes?: number; changed?: number; version?: string };

function plain(text: string): string {
  const known: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" };
  return text.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (all, name: string) => {
    if (name.startsWith("#x") || name.startsWith("#X")) return String.fromCodePoint(Number.parseInt(name.slice(2), 16));
    if (name.startsWith("#")) return String.fromCodePoint(Number(name.slice(1)));
    return known[name.toLowerCase()] ?? all;
  });
}

function inside(block: string, tag: string): string | undefined {
  const found = new RegExp(`<(?:[\\w-]+:)?${tag}(?:\\s[^>]*)?>([^<]*)</(?:[\\w-]+:)?${tag}>`).exec(block);
  return found?.[1] === undefined ? undefined : plain(found[1].trim());
}

function decoded(piece: string): string {
  try {
    return decodeURIComponent(piece);
  } catch {
    return piece;
  }
}

/** The entries of a folder's listing, the folder itself first, as the server wrote them. */
export function listing(xml: string): Entry[] {
  const entries: Entry[] = [];
  for (const [, block = ""] of xml.matchAll(/<(?:[\w-]+:)?response(?:\s[^>]*)?>([\s\S]*?)<\/(?:[\w-]+:)?response>/g)) {
    const href = inside(block, "href");
    if (href === undefined) continue;
    const isFolder = /<(?:[\w-]+:)?collection\s*\/?>/.test(block);
    const path = isFolder && href.length > 1 ? href.replace(/\/+$/, "") : href;
    const entry: Entry = { path, name: decoded(path.slice(path.lastIndexOf("/") + 1)), isFolder };
    const bytes = Number(inside(block, "getcontentlength"));
    if (!isFolder && Number.isFinite(bytes)) entry.bytes = bytes;
    const changed = Date.parse(inside(block, "getlastmodified") ?? "");
    if (!Number.isNaN(changed)) entry.changed = changed;
    const version = inside(block, "getetag");
    if (version !== undefined) entry.version = version;
    entries.push(entry);
  }
  return entries;
}

/** The address of something in an area by its names, each written so that it can stand in an address. */
export function place(area: "shared" | "host", names: readonly string[]): string {
  return `/${area}${names.map((name) => `/${encodeURIComponent(name)}`).join("")}`;
}

/** The names that an address is made of, without its area. */
export function names(path: string): string[] {
  return path.split("/").filter(Boolean).slice(1).map(decoded);
}

/** A folder and what is in it. Nothing if it is the same as the version that is known. */
export async function folder(path: string, signal?: AbortSignal, known?: string): Promise<{ here: Entry; inside: Entry[]; version: string | null } | undefined> {
  const headers: Record<string, string> = { Depth: "1" };
  if (known !== undefined) headers["If-None-Match"] = known;
  let answer: Response;
  try {
    answer = await send("PROPFIND", path, { headers, ...(signal ? { signal } : {}) });
  } catch (error) {
    if ((error as { status?: number }).status === 412 && known !== undefined) return undefined;
    throw error;
  }
  const [here, ...inside] = listing(await answer.text());
  if (!here) throw new Error("The folder told nothing of itself.");
  return { here, inside, version: answer.headers.get("etag") };
}

/** Whether things can be put into a folder, and not only looked at. The shared folder itself can't be moved or replaced,
 * so it is asked about something new in there. */
export async function changes(path: string): Promise<boolean> {
  const answer = await send("OPTIONS", `${path}/new`);
  return /\bPUT\b/.test(answer.headers.get("allow") ?? "");
}

/** Reads a file, or only its `first` bytes. */
export const read = (path: string, signal?: AbortSignal, first?: number) =>
  send("GET", path, { ...(signal ? { signal } : {}), ...(first === undefined ? {} : { headers: { Range: `bytes=0-${first - 1}` } }) });

/** Makes a folder. One that is there already is no mistake. */
export async function makeFolder(path: string): Promise<void> {
  try {
    await send("MKCOL", path);
  } catch (error) {
    if ((error as { status?: number }).status !== 405) throw error;
  }
}

/** Moves or renames. Refused with 412 where something by that name is there already. */
export const move = (from: string, to: string) => send("MOVE", from, { headers: { Destination: address(to), Overwrite: "F" } });
export const remove = (path: string) => send("DELETE", path);

/** Writes a file and tells how far it is, which only the browser's older way of sending can. */
export async function put(path: string, file: Blob, heard?: (part: number) => void, signal?: AbortSignal): Promise<void> {
  const headers = await signed("PUT", path);
  await new Promise<void>((done, fail) => {
    const sending = new XMLHttpRequest();
    sending.open("PUT", address(path));
    for (const [name, value] of Object.entries(headers)) sending.setRequestHeader(name, value);
    sending.setRequestHeader("If-None-Match", "*");
    sending.upload.onprogress = (event) => event.lengthComputable && heard?.(event.loaded / event.total);
    sending.onload = () => (sending.status >= 200 && sending.status < 300 ? done() : fail(Object.assign(new Error(said(sending)), { status: sending.status })));
    sending.onerror = () => fail(Object.assign(new Error("Starfen can’t be reached right now."), { status: 0 }));
    sending.onabort = () => fail(new DOMException("Stopped.", "AbortError"));
    signal?.addEventListener("abort", () => sending.abort(), { once: true });
    sending.send(file);
  });
}

function said(sending: XMLHttpRequest): string {
  try {
    const told = (JSON.parse(sending.responseText) as { error?: { message?: unknown } }).error?.message;
    if (typeof told === "string") return told;
  } catch {
    // An answer without words of its own.
  }
  return sending.status === 412 ? "Something by that name is there already." : `The server answered ${sending.status}.`;
}

/** An address that shows a file without a key, for a picture or a frame. It ends with the server, or when a key goes. */
export const link = async (path: string) => (await ask<{ url: string }>("POST", "/v1/links", { body: { file: path } })).url;

/** Gives a file to the server, to go along with what is said next. */
export function upload(file: File, signal?: AbortSignal): Promise<Upload> {
  const form = new FormData();
  form.append("purpose", "user_data");
  form.append("file", file, file.name);
  return ask<Upload>("POST", "/v1/files", { raw: form, ...(signal ? { signal } : {}) });
}

export const uploads = () => ask<Listed<Upload>>("GET", "/v1/files", { query: { limit: 1000 } });
export const uploaded = (id: string, signal?: AbortSignal) => send("GET", `/v1/files/${part(id)}/content`, signal ? { signal } : {});
export const removeUpload = (id: string) => ask<Removed>("DELETE", `/v1/files/${part(id)}`);
