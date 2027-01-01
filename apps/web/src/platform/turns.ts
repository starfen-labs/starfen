// The page goes over from how it is to how it will be in one picture, where the browser can do
// that. How the two move, the style sheets say under `data-turns`, with `data-turned` from the change on.
import { isCalm } from "./media.ts";

let latest: ViewTransition | undefined;

/** Does the change. What is to be tidied up `after` it is done once nothing moves anymore. */
export function turns(how: string, change: () => void | Promise<void>, after?: () => void): void {
  const root = document.documentElement;
  if (isCalm() || !document.startViewTransition) return void Promise.resolve(change()).then(after);
  root.dataset["turns"] = how;
  delete root.dataset["turned"];
  const turn = (latest = document.startViewTransition(async () => {
    await change();
    root.dataset["turned"] = "";
  }));
  const over = () => {
    after?.();
    // One that began meanwhile has a motion of its own.
    if (latest !== turn) return;
    delete root.dataset["turns"];
    delete root.dataset["turned"];
  };
  turn.ready.catch(() => undefined);
  turn.finished.then(over, over);
}
