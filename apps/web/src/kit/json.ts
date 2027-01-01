// The server's JSON, read without a fixed shape: what is missing reads as nothing, not as an error.
// A value is whatever `JSON.parse` gave. Each reader takes it and a path of keys and places into it.

type Step = string | number;

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/** What is at a path, or null: `at(json, "output", 0, "id")`. */
export function at(json: unknown, ...path: Step[]): unknown {
  let here: unknown = json;
  for (const step of path) {
    if (typeof step === "number") here = Array.isArray(here) ? here[step] : null;
    else here = isObject(here) && Object.hasOwn(here, step) ? here[step] : null;
    if (here === null || here === undefined) return null;
  }
  return here ?? null;
}

export function string(json: unknown, ...path: Step[]): string | undefined {
  const value = at(json, ...path);
  return typeof value === "string" ? value : undefined;
}

/** The text, or nothing at all if there is none. */
export function text(json: unknown, ...path: Step[]): string {
  return string(json, ...path) ?? "";
}

export function double(json: unknown, ...path: Step[]): number | undefined {
  const value = at(json, ...path);
  return typeof value === "number" ? value : undefined;
}

/** A whole number, cut off at its point. A number too large to count with is none. */
export function int(json: unknown, ...path: Step[]): number | undefined {
  const value = double(json, ...path);
  if (value === undefined || !Number.isFinite(value) || Math.abs(value) >= 9e15) return undefined;
  return Math.trunc(value) || 0;
}

export function bool(json: unknown, ...path: Step[]): boolean | undefined {
  const value = at(json, ...path);
  return typeof value === "boolean" ? value : undefined;
}

/** The values of a list. Anything else is an empty one. */
export function list(json: unknown, ...path: Step[]): unknown[] {
  const value = at(json, ...path);
  return Array.isArray(value) ? value : [];
}

/** The texts of a list, without what else is in it. */
export function strings(json: unknown, ...path: Step[]): string[] {
  return list(json, ...path).filter((one): one is string => typeof one === "string");
}

/** The fields of an object. Anything else has none. */
export function object(json: unknown, ...path: Step[]): Record<string, unknown> {
  const value = at(json, ...path);
  return isObject(value) ? value : {};
}

export function isNull(json: unknown, ...path: Step[]): boolean {
  return at(json, ...path) === null;
}

/** A time that is told in seconds since 1970, in milliseconds. A number beyond any calendar is none.
 * Swift takes up to 9e15 seconds: here the limit is what a JavaScript date can hold. */
export function date(json: unknown, ...path: Step[]): number | undefined {
  const value = double(json, ...path);
  if (value === undefined || !Number.isFinite(value) || Math.abs(value) > 8.64e12) return undefined;
  return value * 1000;
}

/** The value as text. The keys are in order, so the same value always gives the same text. */
export function written(json: unknown): string {
  if (Array.isArray(json)) return `[${json.map(written).join(",")}]`;
  if (!isObject(json)) return JSON.stringify(json ?? null) ?? "null";
  const keys = Object.keys(json).filter((key) => json[key] !== undefined).sort();
  return `{${keys.map((key) => `${JSON.stringify(key)}:${written(json[key])}`).join(",")}}`;
}

/** The value that a text says, or undefined if it can't be read. */
export function parsed(text: string): unknown {
  try {
    return JSON.parse(text) as unknown;
  } catch {
    return undefined;
  }
}
