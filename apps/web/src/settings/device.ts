// A device that has a key, as the pages show it: its sign, and whether it is here now.
import type { Key } from "../api/wire.ts";
import type { Sign } from "../design/icons.ts";
import { Clock } from "../kit/clock.ts";

/** What a device is, as far as it said so itself. */
export function signOf(key: Key): Sign {
  const platform = (key.platform ?? "").toLowerCase();
  if (key.kind === "script" && platform !== "web") return "terminal";
  if (["ios", "ipados", "android"].includes(platform)) return "phone";
  return platform === "web" ? "globe" : "laptop";
}

/** How long ago it was here. A use is noted once a minute, so anything younger is now. */
export function seenAt(key: Key, now: number): { words: string; isNear: boolean } {
  if (key.current) return { words: "this browser", isNear: true };
  if (key.last_used_at === null) return { words: "not here yet", isNear: false };
  const ago = now / 1000 - key.last_used_at;
  return ago < 150 ? { words: "connected", isNear: true } : { words: `${Clock.span(ago)} ago`, isNear: false };
}
