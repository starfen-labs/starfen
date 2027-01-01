// What stays in this browser between visits: small choices, and of the server's no more than the first
// picture of a page needs.
import { store, type Store } from "./store.ts";

const PREFIX = "starfen.";

function read<T>(key: string, first: T): T {
  try {
    const kept = globalThis.localStorage?.getItem(PREFIX + key);
    return kept == null ? first : (JSON.parse(kept) as T);
  } catch {
    return first;
  }
}

/** A store that is still there on the next visit. Other tabs of this browser follow it, unless each is to have its own. */
export function kept<T>(key: string, first: T, isFollowed = true): Store<T> {
  const value = store(read(key, first));
  value.subscribe(() => {
    try {
      globalThis.localStorage?.setItem(PREFIX + key, JSON.stringify(value.get()));
    } catch {
      // A browser that keeps nothing still works, it only forgets.
    }
  });
  if (isFollowed) globalThis.addEventListener?.("storage", (event: StorageEvent) => {
    if (event.key === PREFIX + key) value.set(read(key, first));
  });
  return value;
}
