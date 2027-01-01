// A wait that also ends in time while the page is behind others: browsers hold back a page's own
// clock then, by up to a minute, but not that of its worker.
let worker: Worker | undefined;
const waiting = new Map<number, () => void>();
let last = 0;
/** Whether this browser lets the page have none. */
let isAlone = typeof Worker === "undefined";

function clock(): Worker {
  if (worker) return worker;
  worker = new Worker(new URL("./later.worker.ts", import.meta.url), { type: "module" });
  worker.addEventListener("message", ({ data }: MessageEvent<number>) => {
    const then = waiting.get(data);
    waiting.delete(data);
    then?.();
  });
  worker.addEventListener("error", () => {
    isAlone = true;
    for (const then of waiting.values()) then();
    waiting.clear();
  });
  return worker;
}

/** Calls it after so many milliseconds. The returned function calls that off. */
export function later(then: () => void, after: number): () => void {
  if (!document.hidden || isAlone) {
    const timer = setTimeout(then, after);
    return () => clearTimeout(timer);
  }
  const id = (last += 1);
  waiting.set(id, then);
  clock().postMessage([id, after]);
  return () => void waiting.delete(id);
}
