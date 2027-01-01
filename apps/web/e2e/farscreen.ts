// Stands in for the screen of a computer: it speaks VNC on a socket, shows one picture in any size, and writes down
// what is done there. A press of the mouse leaves a mark, so one sees that the picture is live.
import { rm } from "node:fs/promises";
import { createServer, type Socket } from "node:net";

import { Incoming } from "../src/kit/remotescreen.ts";

export type Desktop = { width: number; height: number; jpeg: Buffer; /** Red, green, blue and nothing, for each pixel. */ pixels: Buffer };

const number = (value: number, bytes: number) => {
  const all = Buffer.alloc(bytes);
  all.writeUIntBE(value, 0, bytes);
  return all;
};

/** One piece of a new picture: where it goes, in which way it is packed, and what is in it. */
const piece = (x: number, y: number, width: number, height: number, packed: number, what: Uint8Array) =>
  Buffer.concat([number(x, 2), number(y, 2), number(width, 2), number(height, 2), number(packed < 0 ? packed + 2 ** 32 : packed, 4), what]);

const [raw, tight, pointer] = [0, 7, -239];
/** How the size is told, to a page and to the server. */
const [plainSize, fullSize] = [-223, -308];

/** How long something is, as Tight writes it: seven bits in each byte. */
function long(size: number): Buffer {
  if (size < 0x80) return Buffer.from([size]);
  if (size < 0x4000) return Buffer.from([(size & 0x7f) | 0x80, size >> 7]);
  return Buffer.from([(size & 0x7f) | 0x80, ((size >> 7) & 0x7f) | 0x80, size >> 14]);
}

export type FarScreen = {
  /** What was done since it was asked last, such as `mouse 1 at 5 6`, `key ff0d`, and `500 by 820` for another size. */
  did(): string[];
  /** Something is copied there. */
  copies(text: string): void;
  /** Whether it sends its picture as a photo, as it does over a long line. */
  sendsPhotos(does: boolean): void;
  lines(): number;
  close(): Promise<void>;
};

export async function farScreen(socket: string, desktop: Desktop): Promise<FarScreen> {
  const { jpeg } = desktop;
  let { width, height, pixels } = desktop;
  let all: string[] = [];
  let isPhoto = false;
  const open = new Set<Socket>();
  /** Tells each line that it has another size. */
  const changed = new Set<() => void>();

  function becomes(wide: number, tall: number): void {
    if (wide === width && tall === height) return;
    const next = Buffer.alloc(wide * tall * 4, Buffer.from([56, 34, 13, 0]));
    for (let y = 0; y < Math.min(tall, desktop.height); y += 1) desktop.pixels.copy(next, y * wide * 4, y * desktop.width * 4, (y * desktop.width + Math.min(wide, desktop.width)) * 4);
    [width, height, pixels] = [wide, tall, next];
    all.push(`${wide} by ${tall}`);
    for (const tell of changed) tell();
  }

  async function serve(line: Socket): Promise<void> {
    const from = new Incoming();
    const read = async (count: number) => Buffer.from(await from.read(count));
    line.on("data", (bytes: Buffer) => from.push(new Uint8Array(bytes)));
    line.on("close", () => (open.delete(line), from.end()));
    line.on("error", () => line.destroy());
    open.add(line);
    let [waits, needsAll, needsSize, news] = [false, false, false, [] as Buffer[]];
    let knows: number[] = [];
    const say = (pieces: Buffer[]) => {
      line.write(Buffer.concat([Buffer.from([0, 0]), number(pieces.length, 2), ...pieces]));
      waits = false;
    };
    /** There is one photo, of the picture as it was at first. */
    const sendsPhoto = () => isPhoto && knows.includes(tight) && width === desktop.width && height === desktop.height;
    const show = () => {
      if (!waits) return;
      // As the real one does, it tells the size alone, and what is on it only once it is asked again.
      if (needsSize) {
        needsSize = false;
        const screens = Buffer.concat([Buffer.from([1, 0, 0, 0]), number(7, 4), Buffer.alloc(4), number(width, 2), number(height, 2), Buffer.alloc(4)]);
        if (knows.includes(fullSize)) return say([piece(0, 0, width, height, fullSize, screens)]);
        if (knows.includes(plainSize)) return say([piece(0, 0, width, height, plainSize, Buffer.alloc(0))]);
      }
      if (needsAll) news = [sendsPhoto() ? piece(0, 0, width, height, tight, Buffer.concat([Buffer.from([0x90]), long(jpeg.length), jpeg])) : piece(0, 0, width, height, raw, pixels), ...news];
      if (news.length === 0) return;
      say(news);
      [needsAll, news] = [false, []];
    };
    // What was painted at the old size is of no use now. What is about the pointer stays.
    const tells = () => {
      [needsAll, needsSize, news] = [true, true, news.filter((one) => one.readInt32BE(8) === pointer)];
      show();
    };
    changed.add(tells);
    line.on("close", () => changed.delete(tells));
    line.write("RFB 003.008\n");
    await read(12);
    line.write(Buffer.from([1, 1]));
    await read(1);
    line.write(Buffer.alloc(4));
    await read(1);
    line.write(Buffer.concat([number(width, 2), number(height, 2), Buffer.alloc(20)]));
    let last = 0;
    for (;;) {
      const [what] = await read(1);
      if (what === 0) await read(19);
      else if (what === 2) {
        const wanted = await read((await read(3)).readUInt16BE(1) * 4);
        knows = Array.from({ length: wanted.length / 4 }, (_, index) => wanted.readInt32BE(index * 4));
        // A pointer of two by two, white with a dark edge below.
        if (knows.includes(pointer)) news.push(piece(1, 1, 2, 2, pointer, Buffer.from([255, 255, 255, 0, 255, 255, 255, 0, 40, 40, 40, 0, 40, 40, 40, 0, 0xc0, 0xc0])));
      } else if (what === 3) {
        waits = true;
        if ((await read(9))[0] === 0) [needsAll, needsSize] = [true, needsSize || knows.includes(fullSize)];
        show();
      } else if (what === 4) {
        const told = await read(7);
        if (told[0] !== 0) all.push(`key ${told.readUInt32BE(3).toString(16)}`);
      } else if (what === 5) {
        const told = await read(5);
        const [buttons = 0, x, y] = [told[0], told.readUInt16BE(1), told.readUInt16BE(3)];
        all.push(`mouse ${buttons} at ${x} ${y}`);
        if (buttons === 1 && last !== 1 && x < width - 24 && y < height - 24) news.push(piece(x, y, 24, 24, raw, Buffer.alloc(24 * 24 * 4, Buffer.from([155, 255, 26, 0]))));
        last = buttons;
        show();
      } else if (what === 6) {
        const told = await read(7);
        await read(Math.abs(told.readInt32BE(3)));
      } else if (what === 251) {
        const told = await read(23);
        becomes(told.readUInt16BE(1), told.readUInt16BE(3));
      } else throw new Error(`The screen was told something unknown: ${what}`);
    }
  }

  await rm(socket, { force: true });
  const server = createServer((line) => void serve(line).catch(() => line.destroy()));
  await new Promise<void>((done) => server.listen(socket, done));
  return {
    did: () => {
      const [told] = [all, (all = [])];
      return told;
    },
    copies: (text) => {
      const bytes = Buffer.from(text, "latin1");
      for (const line of open) line.write(Buffer.concat([Buffer.from([3, 0, 0, 0]), number(bytes.length, 4), bytes]));
    },
    sendsPhotos: (does) => (isPhoto = does),
    lines: () => open.size,
    close: async () => {
      for (const line of open) line.destroy();
      await new Promise((done) => server.close(done));
      await rm(socket, { force: true });
    },
  };
}
