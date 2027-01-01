// The code that lets a new device in: 16 letters and numbers, shown in groups of four.

/** The code in what was typed or pasted: the code itself, or a link that carries it after `#pair=`. */
export function code(typed: string): string | undefined {
  const linked = /#pair=([^&\s]+)/i.exec(typed);
  const letters = (linked?.[1] ?? typed).replace(/[^a-z0-9]/gi, "").toUpperCase();
  return letters.length === 16 ? letters : undefined;
}

/** What was typed so far, as a code is written: capitals in groups of four. */
export function grouped(typed: string): string {
  const letters = typed.replace(/[^a-z0-9]/gi, "").toUpperCase().slice(0, 16);
  return letters.replace(/(.{4})(?=.)/g, "$1-");
}

/** What this browser is called on the other computer's list: "Chrome on Mac". */
export function called(agent: string, touches = 0): string {
  const browser = /Edg\//.test(agent) ? "Edge" : /Firefox\//.test(agent) ? "Firefox" : /Chrome\//.test(agent) ? "Chrome" : /Safari\//.test(agent) ? "Safari" : "A browser";
  // An iPad says that it is a Mac. A Mac has no screen to touch.
  const device = /iPhone/.test(agent)
    ? "iPhone"
    : /iPad/.test(agent) || (/Macintosh/.test(agent) && touches > 1)
      ? "iPad"
      : /Android/.test(agent)
        ? "Android"
        : /Macintosh|Mac OS X/.test(agent)
          ? "Mac"
          : /Windows/.test(agent)
            ? "Windows"
            : /Linux|X11/.test(agent)
              ? "Linux"
              : "";
  return device ? `${browser} on ${device}` : browser;
}
