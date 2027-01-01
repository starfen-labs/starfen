// Pictures and files that came inside of a message, as letters: `data:image/png;base64,…`. An agent
// in a terminal keeps them so. Swift writes each down: here its name and its bytes are only told.

// The ends of names that a Mac prefers for kinds of content. Any other kind is "bin".
const endings: Record<string, string> = {
  "image/png": "png", "image/jpeg": "jpeg", "image/gif": "gif", "image/webp": "webp", "image/heic": "heic", "image/heif": "heif",
  "image/tiff": "tiff", "image/bmp": "bmp", "image/svg+xml": "svg", "image/avif": "avif", "application/pdf": "pdf",
  "text/plain": "txt", "text/html": "html", "text/css": "css", "text/csv": "csv", "text/markdown": "md",
  "application/json": "json", "application/zip": "zip", "audio/mpeg": "mp3", "video/mp4": "mp4",
};
const sign = "inlay.";
const whole = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;

/** The kind of content and the letters of an address that holds its content itself. */
function read(address: string): { kind: string; letters: string } | undefined {
  const comma = address.indexOf(",");
  if (!address.startsWith("data:") || comma < 0) return undefined;
  const head = address.slice(5, comma);
  if (!head.endsWith(";base64")) return undefined;
  return { kind: head.split(";").find((part) => part !== "") ?? "", letters: address.slice(comma + 1) };
}

/** What tells an address from any other. Of the millions of letters that a picture has, a few hundred are enough. */
function mark(address: string): string {
  const letters = new TextEncoder().encode(address);
  let sum = 0xcbf2_9ce4_8422_2325n;
  const add = (letter: number) => {
    sum = BigInt.asUintN(64, (sum ^ BigInt(letter)) * 0x100_0000_01b3n);
  };
  // How many there are, as the eight bytes that a Mac keeps a number in.
  for (let at = 0, count = BigInt(letters.length); at < 8; at += 1, count >>= 8n) add(Number(count & 0xffn));
  letters.subarray(0, 128).forEach(add);
  letters.subarray(Math.max(0, letters.length - 256)).forEach(add);
  for (let at = 0; at < letters.length; at += Math.max(1, Math.trunc(letters.length / 512))) add(letters[at] ?? 0);
  return sum.toString(36);
}

export const Inlays = {
  /** What the content of an address is called here: the same for the same address. Nothing for any other address. */
  name(address: string): string | undefined {
    const found = read(address);
    if (!found || found.letters === "" || !whole.test(found.letters)) return undefined;
    const ending = Object.hasOwn(endings, found.kind) ? endings[found.kind] : undefined;
    return `${sign}${mark(address)}.${ending ?? "bin"}`;
  },
};
