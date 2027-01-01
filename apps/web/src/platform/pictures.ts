// Pictures as they go to an agent: small enough, and of a kind that it can look at. A phone takes
// far larger ones, and some of a kind that other computers can't even show.

export type Kind = "png" | "jpg" | "gif" | "webp";
type Size = { width: number; height: number };

/** The longer side, in pixels. Agents make larger ones smaller anyway. */
export const most = 2000;
/** A picture that is heavier than this is written again, even if it is small enough. */
const heavy = 3_000_000;

/** Which kind that agents can see, going by how it begins, as the server tells it too. */
export function kindOf(begins: Uint8Array): Kind | undefined {
  const is = (text: string, from = 0) => [...text].every((sign, at) => begins[from + at] === sign.charCodeAt(0));
  if (begins[0] === 0x89 && is("PNG", 1)) return "png";
  if (begins[0] === 0xff && begins[1] === 0xd8 && begins[2] === 0xff) return "jpg";
  if (is("GIF8")) return "gif";
  return is("RIFF") && is("WEBP", 8) ? "webp" : undefined;
}

/** How it is written again. Nothing if an agent can take it as it is: a screenshot is sharp because nothing was done to it. */
export function anew(kind: Kind | undefined, { width, height }: Size, bytes: number): (Size & { kind: "png" | "jpg" }) | undefined {
  const longer = Math.max(width, height);
  if (kind && longer <= most && (bytes < heavy || kind === "png" || kind === "gif")) return undefined;
  const part = Math.min(1, most / longer);
  // What was a PNG stays one, as its lines are sharp. A photo becomes a JPEG, which is far lighter.
  return { width: Math.max(1, Math.round(width * part)), height: Math.max(1, Math.round(height * part)), kind: kind === "png" ? "png" : "jpg" };
}

/** The same name with another ending. */
export function renamed(name: string, ending: string): string {
  const [, before = name] = /^(.+)\.[^.\s]{0,5}$/.exec(name) ?? [];
  return `${before}.${ending}`;
}

/** A picture that an agent can look at, or the file as it is where that can't be made of it. Then it is no picture to agents. */
export async function fitted(file: File): Promise<{ file: File; isPicture: boolean }> {
  const kind = kindOf(new Uint8Array(await file.slice(0, 12).arrayBuffer()));
  try {
    const picture = await createImageBitmap(file, { imageOrientation: "from-image" });
    const size = anew(kind, picture, file.size);
    if (!size) return { file, isPicture: true };
    const canvas = document.createElement("canvas");
    canvas.width = size.width;
    canvas.height = size.height;
    const pen = canvas.getContext("2d");
    if (!pen) throw new Error("There is nothing to draw on.");
    pen.imageSmoothingQuality = "high";
    // A JPEG has nothing to see through, and what was clear would be black in it.
    pen.fillStyle = "#fff";
    if (size.kind === "jpg") pen.fillRect(0, 0, size.width, size.height);
    pen.drawImage(picture, 0, 0, size.width, size.height);
    picture.close();
    const type = size.kind === "png" ? "image/png" : "image/jpeg";
    const written = await new Promise<Blob | null>((done) => canvas.toBlob(done, type, 0.9));
    if (written?.type !== type) throw new Error("It can’t be written again.");
    return { file: new File([written], renamed(file.name || "Picture", size.kind), { type }), isPicture: true };
  } catch {
    return { file, isPicture: kind !== undefined };
  }
}
