// What another app of this device shares with this one, such as a photo. The page's worker keeps it
// (`public/sw.js`) until it is put into a box here. It waits there and is never sent by itself.
import { called, draft, give, type } from "../state/drafts.ts";

const kept = "shared";

/** Other apps share with an app only. A site can lead a tab here too, and that brings nothing. */
const isApp = () => ["standalone", "window-controls-overlay", "minimal-ui"].some((mode) => matchMedia(`(display-mode: ${mode})`).matches);

/** Puts it into the box of this talk, if something came. */
export async function comesInto(talk: string): Promise<void> {
  // A browser has this for a page only that was reached safely.
  if (!(await globalThis.caches?.has(kept))) return;
  const all = await caches.open(kept);
  const files: File[] = [];
  let words = "";
  for (const request of await all.keys()) {
    const answer = await all.match(request);
    const name = new URL(request.url).searchParams.get("name");
    if (!answer) continue;
    if (name === null) words = await answer.text();
    else files.push(await answer.blob().then((bytes) => new File([bytes], name, { type: bytes.type })));
  }
  await caches.delete(kept);
  if (!isApp()) return;
  if (words) type(talk, [draft(talk).get().text, words].filter(Boolean).join("\n"));
  give(talk, files);
  called.set(talk);
}
