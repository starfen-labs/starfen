// The two halves of what stands in one line. Where it's too long, the first gives way, and the end stays in sight.
import { chars } from "../kit/swift.ts";
import { isWide } from "./letters.ts";

/** Of a name it's the last letters that stay, together with a file's ending. */
export function halves(name: string, isFolder = false): [string, string] {
  const all = chars(name);
  if (all.length <= 12) return [name, ""];
  const dot = isFolder ? -1 : all.lastIndexOf(".");
  const cut = dot > 0 && all.length - dot <= 9 ? Math.max(dot - 3, 0) : all.length - 5;
  return [all.slice(0, cut).join(""), all.slice(cut).join("")];
}

/** Of a name under a picture there are two short lines, about as long as each other, that part where a word ends if they
 * can. The second has the ending, and is never longer than `most`. A letter that is as wide as it is high counts twice. */
export function twoLines(name: string, most = 15): [string, string] {
  const all = chars(name);
  const long = (some: string[]) => some.reduce((sum, one) => sum + (isWide(one) ? 2 : 1), 0);
  const whole = long(all);
  if (whole <= most) return [name, ""];
  let [cut, best] = [all.length - 1, Infinity];
  for (let at = all.length - 1; at > 0; at -= 1) {
    const end = long(all.slice(at));
    if (end > most) break;
    const uneven = Math.abs(Math.min(whole - end, most) - end) - (/[\s\p{P}]/u.test(all[at - 1] ?? "") ? 6 : 0);
    if (uneven < best) [cut, best] = [at, uneven];
  }
  return [all.slice(0, cut).join("").trimEnd(), all.slice(cut).join("").trimStart()];
}

/** Of a path it's what it leads to that stays, unless that is a long name itself. */
export function pathHalves(path: string): [string, string] {
  const cut = path.lastIndexOf("/", path.length - 2);
  return cut > 0 && path.length - cut <= 28 ? [path.slice(0, cut), path.slice(cut)] : halves(path);
}
