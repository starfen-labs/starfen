// What X11 calls the keys: the names that a screen far away takes for them.

const named: Record<string, number> = {
  Backspace: 0xff08, Tab: 0xff09, Enter: 0xff0d, Escape: 0xff1b, Pause: 0xff13, ScrollLock: 0xff14, Home: 0xff50, ArrowLeft: 0xff51, ArrowUp: 0xff52,
  ArrowRight: 0xff53, ArrowDown: 0xff54, PageUp: 0xff55, PageDown: 0xff56, End: 0xff57, PrintScreen: 0xff61, Insert: 0xff63, ContextMenu: 0xff67,
  NumLock: 0xff7f, Shift: 0xffe1, Control: 0xffe3, CapsLock: 0xffe5, Alt: 0xffe9, AltGraph: 0xfe03, Meta: 0xffeb, Delete: 0xffff,
};

/** Tab with Shift, which goes back, and Enter on the block of numbers. */
const [backTab, enter] = [0xfe20, 0xff8d];

export const Keysym = {
  control: 0xffe3,
  alt: 0xffe9,

  /** What X11 calls a letter or a sign: Latin ones by their own number, all others by Unicode's. */
  letter(letter: string): number | undefined {
    const code = letter.codePointAt(0);
    if (code === undefined || code < 0x20 || (code > 0x7e && code < 0xa0)) return undefined;
    return code <= 0xff ? code : 0x01000000 + code;
  },

  /** What X11 calls a key, by the name that a page has for it. Nothing for one that a computer has no use for. */
  of(key: string, around: { shiftKey?: boolean; code?: string } = {}): number | undefined {
    if (key === "Tab" && around.shiftKey) return backTab;
    if (key === "Enter" && around.code === "NumpadEnter") return enter;
    if (Object.hasOwn(named, key)) return named[key];
    const row = /^F([1-9]|[12]\d|3[0-5])$/.exec(key);
    if (row) return 0xffbd + Number(row[1]);
    return [...key].length === 1 ? Keysym.letter(key) : undefined;
  },
};
