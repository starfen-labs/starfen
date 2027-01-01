// Proper names never break across lines: the spaces inside each become no-break spaces. The same
// rule holds for what the app says itself (bound when it's built) and for what a server sends.

/** The names in a list: one in each line, and `#` begins a line that isn't one. */
export function listed(file: string): string[] {
  const lines = file.split("\n").map((line) => line.trim());
  return lines.filter((line) => line !== "" && !line.startsWith("#"));
}

/** A name that somebody gave to a computer or an agent. It stays on one line too, and at its hyphens. */
export const whole = (name: string): string => name.replaceAll(" ", "\u00a0").replaceAll("-", "-\u2060");

/** Gives a text back with each of these names on one line. A plural or possessive ending is covered. */
export function binder(names: readonly string[]): (text: string) => string {
  if (names.length === 0) return (text) => text;
  const escape = (word: string) => word.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  // The longest first, so that a name inside a longer one doesn't end the match early.
  const longest = [...names].sort((one, other) => other.length - one.length);
  const each = longest.map((name) => name.split(/\s+/).map(escape).join("[ \\t\\r\\n]+"));
  const pattern = new RegExp(`\\b(?:${each.join("|")})(?=s?\\b)`, "g");
  return (text) => text.replace(pattern, (name) => name.replace(/\s+/g, "\u00a0"));
}
