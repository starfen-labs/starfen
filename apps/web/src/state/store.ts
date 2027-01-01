// What the app knows, kept in a few small stores. A view reads the part it shows and is drawn
// again only when that part changes.
import { useSyncExternalStore } from "react";

export type Store<T> = {
  get(): T;
  /** The next value, or a function of the present one. Setting the same value tells nobody. */
  set(next: T | ((now: T) => T)): void;
  subscribe(heard: () => void): () => void;
};

export function store<T>(first: T): Store<T> {
  let value = first;
  const hearing = new Set<() => void>();
  return {
    get: () => value,
    set(next) {
      const made = typeof next === "function" ? (next as (now: T) => T)(value) : next;
      if (Object.is(made, value)) return;
      value = made;
      for (const heard of [...hearing]) heard();
    },
    subscribe(heard) {
      hearing.add(heard);
      return () => void hearing.delete(heard);
    },
  };
}

/** Anything that tells when it changed. */
export type Told = { subscribe(heard: () => void): () => void };

/** A value made from stores, made again only when one of them changes. */
export function derived<T>(from: readonly Told[], make: () => T): Store<T> {
  const made = store(make());
  for (const one of from) one.subscribe(() => made.set(make()));
  return made;
}

/** The part of a store that a view shows. `pick` must give the same thing for the same value. */
export function useStore<T, P = T>(from: Store<T>, pick?: (value: T) => P): P {
  const read = () => (pick ? pick(from.get()) : (from.get() as unknown as P));
  return useSyncExternalStore(from.subscribe, read, read);
}

/** Whether two lists or two plain objects hold the same things, one level deep. */
export function same<T>(one: T, other: T): boolean {
  if (Object.is(one, other)) return true;
  if (typeof one !== "object" || typeof other !== "object" || !one || !other) return false;
  const [a, b] = [one as Record<string, unknown>, other as Record<string, unknown>];
  const keys = Object.keys(a);
  return keys.length === Object.keys(b).length && keys.every((key) => Object.is(a[key], b[key]));
}
