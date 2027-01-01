// The screen of another computer, as VNC tells it (RFC 6143): what comes is read, and painted on
// whatever paper is given. This opens no line itself, and knows no page.

export type Bytes = Uint8Array<ArrayBuffer>;

/** What a screen is painted on. Every place and size is in the screen's own pixels. */
export type Paper = {
  /** The screen has this size now, and nothing is on it yet. */
  size(width: number, height: number): void;
  /** Four bytes for each pixel, row after row: red, green, blue, and 255. */
  pixels(all: Uint8ClampedArray<ArrayBuffer>, x: number, y: number, width: number, height: number): void;
  fill(color: Bytes, x: number, y: number, width: number, height: number): void;
  /** What is on it already goes elsewhere, as when a window is moved. */
  move(fromX: number, fromY: number, x: number, y: number, width: number, height: number): void;
  photo(jpeg: Bytes, x: number, y: number): Promise<void>;
};

/** The pointer as the other computer draws it, and the pixel of it that points. */
export type Cursor = { width: number; height: number; x: number; y: number; pixels: Uint8ClampedArray<ArrayBuffer> };

type Watching = {
  from: Incoming;
  send: (bytes: Bytes) => void;
  paper: Paper;
  /** Whether the line is so short that nothing has to be packed for it. */
  isNear: boolean;
  /** Calls back once there is time for more. A page that nobody looks at has none. */
  rest: (then: () => void) => void;
  onReady?: (width: number, height: number) => void;
  /** A whole update is on the paper, and not only another size. */
  onPainted?: () => void;
  onCursor?: (cursor: Cursor) => void;
  /** Something was copied on the other side. */
  onCopied?: (text: string) => void;
};

/** It sent something that makes no sense, or said no. */
class ScreenProblem extends Error {}

/** The largest screen that is taken in: 8K. And the most that is taken over when something is copied. */
const mostPixels = 7680 * 4320;
const mostCopied = 4 << 20;

/** Bytes as they come, to be read in the pieces that are wanted, however they were cut on their way. */
export class Incoming {
  readonly #parts: Uint8Array[] = [];
  #size = 0;
  #isOver = false;
  #wanted: { count: number; done: (bytes: Bytes) => void; fail: (why: Error) => void } | undefined;
  #end: (why: Error) => void = () => undefined;
  /** Fails once the line has ended, for whoever waits for something else meanwhile. */
  readonly over = new Promise<never>((_, fail) => void (this.#end = fail));

  constructor() {
    this.over.catch(() => undefined);
  }

  push(bytes: Uint8Array): void {
    if (bytes.length === 0) return;
    this.#parts.push(bytes);
    this.#size += bytes.length;
    this.#serve();
  }

  end(): void {
    this.#isOver = true;
    this.#end(new ScreenProblem("The screen went away."));
    this.#serve();
  }

  read(count: number): Promise<Bytes> {
    return new Promise((done, fail) => {
      this.#wanted = { count, done, fail };
      this.#serve();
    });
  }

  #serve(): void {
    if (!this.#wanted || (this.#size < this.#wanted.count && !this.#isOver)) return;
    const { count, done, fail } = this.#wanted;
    this.#wanted = undefined;
    if (this.#size < count) return fail(new ScreenProblem("The screen went away."));
    const bytes = new Uint8Array(count);
    for (let at = 0; at < count; ) {
      const first = this.#parts[0] as Uint8Array;
      const part = first.subarray(0, count - at);
      bytes.set(part, at);
      at += part.length;
      if (part.length === first.length) this.#parts.shift();
      else this.#parts[0] = first.subarray(part.length);
    }
    this.#size -= count;
    done(bytes);
  }
}

/** One zlib stream. It goes on as long as its line: what it unpacked is what the next part builds on. */
class Unpacking {
  readonly #into: WritableStreamDefaultWriter<BufferSource>;
  readonly #from: ReadableStreamDefaultReader<Uint8Array>;
  readonly #over: Promise<never>;
  #rest: Uint8Array = new Uint8Array(0);

  constructor(over: Promise<never>) {
    const { writable, readable } = new DecompressionStream("deflate");
    [this.#into, this.#from, this.#over] = [writable.getWriter(), readable.getReader(), over];
  }

  /** What is wrong with it shows when it is read. */
  put(packed: Bytes): void {
    this.#into.write(packed).catch(() => undefined);
  }

  async read(count: number): Promise<Bytes> {
    const all = new Uint8Array(count);
    for (let at = 0; at < count; ) {
      if (this.#rest.length === 0) {
        const { value } = await Promise.race([this.#from.read(), this.#over]).catch(() => ({ value: undefined }));
        if (!value) throw new ScreenProblem("The screen sent something that can’t be unpacked.");
        this.#rest = value;
      }
      const part = this.#rest.subarray(0, count - at);
      all.set(part, at);
      at += part.length;
      this.#rest = this.#rest.subarray(part.length);
    }
    return all;
  }
}

const u16 = (value: number) => [(value >> 8) & 255, value & 255];
const u32 = (value: number) => [(value >>> 24) & 255, (value >>> 16) & 255, (value >>> 8) & 255, value & 255];
const place = (value: number) => u16(Math.max(0, Math.min(65535, Math.round(value))));

/** What a client says. Everything but the greeting is one of these. */
export const Said = {
  /** Asks for the picture: all of it, or what is different since the last time. */
  asks: (onlyNew: boolean, width: number, height: number): Bytes => new Uint8Array([3, onlyNew ? 1 : 0, 0, 0, 0, 0, ...u16(width), ...u16(height)]),
  /** Where the mouse is, and what of it is held: 1 left, 2 middle, 4 right, and 8 to 64 for a wheel up, down, left, right. */
  pointer: (x: number, y: number, buttons: number): Bytes => new Uint8Array([5, buttons, ...place(x), ...place(y)]),
  /** A key goes down or comes up, by the name that X11 has for it. */
  key: (keysym: number, isDown: boolean): Bytes => new Uint8Array([4, isDown ? 1 : 0, 0, 0, ...u32(keysym)]),
};

const [plain, moved, tight] = [0, 1, 7];
/** What else is understood: photos of good quality, the pointer on its own, another size, and text in any language. */
const [goodPhotos, pointerShape, newSize, anyText] = [-26, -239, -223, 0xc0a1e5ce | 0];

/** The four bytes of a pixel, in the order that a page has them, and the ways that a picture may come in. */
function wishes(isNear: boolean): Bytes {
  const ways = isNear ? [moved, plain] : [tight, moved, plain, goodPhotos];
  const all = [...ways, pointerShape, newSize, anyText];
  return new Uint8Array([0, 0, 0, 0, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 0, 8, 16, 0, 0, 0, 2, 0, ...u16(all.length), ...all.flatMap(u32)]);
}

/** Watches a screen for as long as its line holds, and fails once it doesn't. */
export async function watchScreen(watching: Watching): Promise<never> {
  const { from, send, paper, isNear, rest } = watching;
  const read = (count: number) => from.read(count);
  const number = async (size: number) => (await read(size)).reduce((sum, byte) => sum * 256 + byte, 0);

  // Both say which version they speak. There is no password, and others may look too.
  const greeting = new TextDecoder().decode(await read(12));
  if (!/^RFB 003\.00[78]\n$/.test(greeting)) throw new ScreenProblem("What answers there isn’t a screen.");
  send(new TextEncoder().encode("RFB 003.008\n"));
  const kinds = await read(await number(1));
  if (!kinds.includes(1)) throw new ScreenProblem("The screen wants a password.");
  send(new Uint8Array([1]));
  if ((await number(4)) !== 0) throw new ScreenProblem("The screen said no.");
  send(new Uint8Array([1]));
  let [width, height] = [await number(2), await number(2)];
  await read(16);
  await read(await number(4));

  const sized = () => {
    if (width * height > mostPixels) throw new ScreenProblem("The screen is too large.");
    paper.size(width, height);
    watching.onReady?.(width, height);
  };
  sized();
  send(wishes(isNear));
  send(Said.asks(false, width, height));

  const unpack = tightly(from, paper);
  for (;;) {
    const kind = await number(1);
    if (kind === 2) continue; // A bell.
    if (kind === 3) {
      await read(3);
      await hearCopied(watching, (await number(4)) | 0);
      continue;
    }
    if (kind !== 0) throw new ScreenProblem("The screen said something unknown.");
    await read(1);
    let [needsAll, isPainted] = [false, false];
    for (let left = await number(2); left > 0; left -= 1) {
      const head = new DataView((await read(12)).buffer);
      const [x, y, w, h, way] = [head.getUint16(0), head.getUint16(2), head.getUint16(4), head.getUint16(6), head.getInt32(8)];
      if (way === pointerShape) {
        watching.onCursor?.(shape(await read(w * h * 4), await read(Math.ceil(w / 8) * h), { x, y, width: w, height: h }));
        continue;
      }
      if (way === newSize) {
        [width, height, needsAll, isPainted] = [w, h, true, false];
        sized();
        continue;
      }
      isPainted ||= w > 0 && h > 0;
      if (x + w > width || y + h > height) throw new ScreenProblem("The screen sent something outside of it.");
      if (way === moved) paper.move(await number(2), await number(2), x, y, w, h);
      else if (way === tight) await unpack(x, y, w, h);
      else if (way !== plain) throw new ScreenProblem("The screen sent a picture in an unknown way.");
      else if (w > 0 && h > 0) paper.pixels(solid(await read(w * h * 4)), x, y, w, h);
    }
    if (isPainted) watching.onPainted?.();
    rest(() => send(Said.asks(!needsAll, width, height)));
  }
}

/** The fourth byte of a pixel means nothing on its way. Here it says that nothing shines through. */
function solid(bytes: Bytes): Uint8ClampedArray<ArrayBuffer> {
  const whole = new Uint32Array(bytes.buffer);
  for (let at = 0; at < whole.length; at += 1) whole[at] = (whole[at] as number) | 0xff000000;
  return new Uint8ClampedArray(bytes.buffer);
}

/** The pointer: its pixels, and then a bit for each that says whether it is there at all. */
function shape(colors: Bytes, there: Bytes, { x, y, width, height }: { x: number; y: number; width: number; height: number }): Cursor {
  const pixels = new Uint8ClampedArray(colors.buffer);
  const line = Math.ceil(width / 8);
  for (let at = 0; at < width * height; at += 1) {
    const isThere = ((there[Math.floor(at / width) * line + ((at % width) >> 3)] ?? 0) >> (7 - ((at % width) & 7))) & 1;
    pixels[at * 4 + 3] = isThere * 255;
  }
  return { width, height, x, y, pixels };
}

/** Reads a part of the picture that comes packed, which VNC calls Tight: one color, a photo, or a zlib stream. */
function tightly(from: Incoming, paper: Paper): (x: number, y: number, width: number, height: number) => Promise<void> {
  const unknown = () => new ScreenProblem("The screen sent something that can’t be unpacked.");
  const read = (count: number) => from.read(count);
  const byte = async () => (await read(1))[0] ?? 0;
  const packed = async () => {
    const low = await byte();
    const middle = low > 127 ? await byte() : 0;
    const high = middle > 127 ? await byte() : 0;
    return read((low & 127) | ((middle & 127) << 7) | (high << 14));
  };
  // There are four streams, and each goes on from one part of the picture to the next.
  const streams: (Unpacking | undefined)[] = [];
  const unpack = async (which: number, size: number) => {
    if (size < 12) return read(size); // That is too little to pack it.
    const stream = (streams[which] ??= new Unpacking(from.over));
    stream.put(await packed());
    return stream.read(size);
  };
  return async (x, y, width, height) => {
    const how = await byte();
    for (let which = 0; which < 4; which += 1) if ((how >> which) & 1) streams[which] = undefined;
    const kind = how >> 4;
    if (kind === 8) return paper.fill(await read(3), x, y, width, height);
    if (kind === 9) return paper.photo(await packed(), x, y);
    // Colors, or only their numbers if there are few. With two of them, eight pixels fit into a byte.
    const isList = (kind & 4) > 0 && (await byte()) === 1;
    if (kind > 7) throw unknown();
    const count = isList ? (await byte()) + 1 : 0;
    const list = isList ? await read(count * 3) : undefined;
    const row = !list ? width * 3 : count > 2 ? width : Math.ceil(width / 8);
    const all = await unpack(kind & 3, row * height);
    const pixels = new Uint8ClampedArray(width * height * 4);
    const colors = list ?? all;
    for (let line = 0, to = 0; line < height; line += 1) {
      const at = line * row;
      for (let n = 0; n < width; n += 1, to += 4) {
        const color = !list ? at + n * 3 : 3 * (count > 2 ? (all[at + n] ?? 0) : ((all[at + (n >> 3)] ?? 0) >> (7 - (n & 7))) & 1);
        pixels[to] = colors[color] ?? 0;
        pixels[to + 1] = colors[color + 1] ?? 0;
        pixels[to + 2] = colors[color + 2] ?? 0;
        pixels[to + 3] = 255;
      }
    }
    if (width > 0 && height > 0) paper.pixels(pixels, x, y, width, height);
  };
}

// How the newer way says what it is about (see “Extended Clipboard” in the protocol).
const [ofText, able, wants, peeks, offers, gives] = [1, 1 << 24, 1 << 25, 1 << 26, 1 << 27, 1 << 28];

/** Something was copied on the other side. A size below zero says that it comes in the newer way. */
async function hearCopied({ from, send, onCopied }: Watching, size: number): Promise<void> {
  if (Math.abs(size) > mostCopied + 1024) throw new ScreenProblem("The screen sent too much that was copied.");
  const content = await from.read(Math.abs(size));
  if (size >= 0) return onCopied?.(String.fromCharCode(...content.subarray(0, 1 << 16)));
  const flags = new DataView(content.buffer).getUint32(0);
  const say = (about: number, more: number[] = []) => send(new Uint8Array([6, 0, 0, 0, ...u32(-(4 + more.length)), ...u32(about), ...more]));
  // Text up to this size may come without being asked for.
  if (flags & able) say(able | ofText | wants | peeks | offers | gives, u32(1 << 20));
  else if (flags & gives) {
    const stream = new Unpacking(from.over);
    stream.put(content.slice(4));
    const long = new DataView((await stream.read(4)).buffer).getUint32(0);
    if ((flags & ofText) === 0 || long > mostCopied) return;
    onCopied?.(new TextDecoder().decode(await stream.read(long)).replace(/\0+$/, "").replaceAll("\r\n", "\n"));
  } else if (flags & offers) {
    if (flags & ofText) say(wants | ofText);
  } else if (flags & peeks) say(offers);
}
