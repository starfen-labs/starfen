// What the app says itself is bound when it's built: each proper name in its sources gets no-break
// spaces. A name has a space in it, so it can only stand in a text, never in the code around it.
import { readFileSync } from "node:fs";

import type { Plugin } from "vite";

import { binder, listed } from "../src/text/bind.ts";

const list = new URL("../src/text/proper-names.txt", import.meta.url);

export function properNames(): Plugin {
  const bind = binder(listed(readFileSync(list, "utf8")));
  return {
    name: "proper-names",
    enforce: "pre",
    transform(code, id) {
      const file = id.split("?")[0] ?? "";
      if (!/\/src\/.+\.tsx?$/.test(file)) return null;
      const bound = bind(code);
      return bound === code ? null : { code: bound, map: null };
    },
  };
}
