// What a key may do: an area and how far, such as `agents:write`, or `*` for everything.

const levels = ["read", "write", "manage"];

/** Whether a key with these scopes may do what `need` names. A scope for one folder opens no whole area. */
export function allows(scopes: readonly string[], need: string): boolean {
  const [area, level = "read"] = need.split(":");
  const far = levels.indexOf(level);
  return scopes.some((scope) => {
    if (scope === "*") return true;
    const [where, how = ""] = scope.split(":");
    if (where !== "*" && where !== area) return false;
    return levels.indexOf(how) >= far && far >= 0;
  });
}

/** The three ways a device is let in, as the one who adds it chooses among them. */
export const ways = {
  everything: ["*"],
  noManaging: ["*:write"],
  filesOnly: ["shared:write", "uploads:write"],
} as const;

export type Way = keyof typeof ways;

/** Which of the three ways these scopes are, if they are one of them. */
export function way(scopes: readonly string[]): Way | undefined {
  const sorted = [...scopes].sort().join(" ");
  return (Object.keys(ways) as Way[]).find((name) => [...ways[name]].sort().join(" ") === sorted);
}
