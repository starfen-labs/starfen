// Places for streams that stay open. Without HTTP/2 a browser has six connections to one server for all
// of its tabs, and a page whose streams take them all can't ask for anything any more.

const most = 4;
let mine = 0;

const isShort = () => (performance.getEntriesByType("navigation")[0] as PerformanceResourceTiming | undefined)?.nextHopProtocol !== "h2";

/** Takes a place, and gives what lets go of it. Undefined if all are taken. */
export async function placeForStream(): Promise<(() => void) | undefined> {
  if (!isShort()) return () => undefined;
  // Only a page that came over a safe way can ask what the other tabs hold.
  if (!globalThis.navigator?.locks) return mine < most ? ((mine += 1), once(() => (mine -= 1))) : undefined;
  for (let at = 0; at < most; at += 1) {
    const free = await new Promise<(() => void) | undefined>((got) => {
      void navigator.locks.request(`starfen.stream.${at}`, { ifAvailable: true }, (lock) => (lock ? new Promise<void>((over) => got(over)) : got(undefined)));
    });
    if (free) return free;
  }
  return undefined;
}

function once(does: () => void): () => void {
  let isDone = false;
  return () => {
    if (!isDone) does();
    isDone = true;
  };
}
