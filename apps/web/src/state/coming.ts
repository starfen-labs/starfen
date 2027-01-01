// Changes on their way to the server. Each shows at once, and they go one after the other. An answer tells
// how things were before those that are still on their way, so these are laid over it again.

import type { Store } from "./store.ts";

const open = new Set<unknown>();

/** Whether a change of it is on its way. What else the server tells of it may be from before that. */
export const isComing = (kept: unknown): boolean => open.has(kept);

export type Changing<T> = {
  /** `make` lays a change over what there is, and `send` has the server make it to what that knew last. If it can't, the change is taken back. */
  change(make: (now: T) => T, send: (sure: T) => Promise<T>): Promise<void>;
};

export function changing<T>(kept: Store<T>): Changing<T> {
  const makes: ((now: T) => T)[] = [];
  let sure = kept.get();
  let sent: Promise<unknown> = Promise.resolve();
  const show = () => kept.set(makes.reduce((now, make) => make(now), sure));
  return {
    async change(make, send) {
      if (makes.length === 0) sure = kept.get();
      makes.push(make);
      open.add(kept);
      show();
      const answer = sent.then(() => send(sure));
      sent = answer.catch(() => undefined);
      try {
        sure = await answer;
      } finally {
        makes.splice(makes.indexOf(make), 1);
        if (makes.length === 0) open.delete(kept);
        show();
      }
    },
  };
}
