// Keys. One list says what each does, so the app can act on them and also show them to the user.
// "mod" is ⌘ on Apple's devices and Ctrl elsewhere.

export type Shortcut = {
  /** Such as "mod+1", "mod+shift+[", "escape" or "/". */
  keys: string;
  /** What it does, in the words the user reads. */
  says: string;
  /** The part of the list it's shown in. */
  group: string;
  /** Whether it also counts while the user types in a field. Keys without "mod" never do. */
  inFields?: boolean;
  does: (event: KeyboardEvent) => void | boolean;
};

export const isApple = /Mac|iPhone|iPad|iPod/.test(globalThis.navigator?.platform ?? "");

type Combo = { key: string; mod: boolean; shift: boolean; alt: boolean };

export function combo(keys: string): Combo {
  const parts = keys.toLowerCase().split("+");
  const key = parts.at(-1) ?? "";
  return { key, mod: parts.includes("mod"), shift: parts.includes("shift"), alt: parts.includes("alt") };
}

/** Whether a key that was pressed is this one. Letters go by what they are, not where they sit. */
export function pressed(event: KeyboardEvent, keys: string, apple = isApple): boolean {
  const wanted = combo(keys);
  const mod = apple ? event.metaKey : event.ctrlKey;
  const other = apple ? event.ctrlKey : event.metaKey;
  if (mod !== wanted.mod || other || event.altKey !== wanted.alt) return false;
  // Shift is part of what "?" or "{" is, so it only counts where the key itself doesn't say it.
  const named = event.key.length > 1 || /[a-z0-9]/i.test(event.key);
  if (named && event.shiftKey !== wanted.shift) return false;
  return event.key.toLowerCase() === wanted.key || event.code.toLowerCase() === `key${wanted.key}`;
}

/** How a shortcut is written for the user, such as "⌘1" or "Ctrl+1". */
export function written(keys: string, apple = isApple): string {
  const { key, mod, shift, alt } = combo(keys);
  const names: Record<string, string> = {
    escape: "Esc",
    enter: apple ? "↩" : "Enter",
    arrowup: "↑",
    arrowdown: "↓",
    arrowleft: "←",
    arrowright: "→",
    backspace: apple ? "⌫" : "Backspace",
  };
  const last = names[key] ?? (key.length === 1 ? key.toUpperCase() : key);
  if (apple) return `${alt ? "⌥" : ""}${shift ? "⇧" : ""}${mod ? "⌘" : ""}${last}`;
  return [mod && "Ctrl", alt && "Alt", shift && "Shift", last].filter(Boolean).join("+");
}

function typing(target: EventTarget | null): boolean {
  const element = target as HTMLElement | null;
  if (!element?.closest) return false;
  return element.isContentEditable || element.closest("input, textarea, select") !== null;
}

/** Whether the keys are in a field with words: there an arrow goes on among them. */
export const writes = (): boolean => (document.activeElement instanceof HTMLTextAreaElement || document.activeElement instanceof HTMLInputElement) && document.activeElement.value !== "";

const all = new Set<Shortcut>();

/** Makes these keys count until the function it gives back is called. */
export function shortcuts(list: readonly Shortcut[]): () => void {
  for (const one of list) all.add(one);
  return () => {
    for (const one of list) all.delete(one);
  };
}

/** Every shortcut that counts right now, for the list the user can open. */
export function known(): Shortcut[] {
  return [...all];
}

export function listen(): () => void {
  const heard = (event: KeyboardEvent) => {
    if (event.defaultPrevented || event.isComposing) return;
    // What lies over the page takes Escape for itself, and is closed by it.
    if (event.key === "Escape" && document.querySelector("dialog[open]")) return;
    const inField = typing(event.target);
    // The newest first: what a sheet adds goes before what the page under it knows.
    for (const one of [...all].reverse()) {
      if (!pressed(event, one.keys)) continue;
      if (inField && !(one.inFields ?? combo(one.keys).mod)) continue;
      if (one.does(event) === false) continue;
      event.preventDefault();
      return;
    }
  };
  globalThis.addEventListener("keydown", heard);
  // In Safari what an answer changed can still wait to be drawn as letters are written, and a field that is
  // drawn after that loses them. Where something listens right before, it is drawn first.
  const settles = () => undefined;
  globalThis.addEventListener("beforeinput", settles, true);
  return () => {
    globalThis.removeEventListener("keydown", heard);
    globalThis.removeEventListener("beforeinput", settles, true);
  };
}
