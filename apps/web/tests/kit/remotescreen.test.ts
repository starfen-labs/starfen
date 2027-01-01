// The live screen of another computer: a made-up server says what a real one would, and what comes
// of it is on a sheet of paper that can be looked at.

import assert from "node:assert/strict";
import { test } from "node:test";
import { constants, createDeflate, deflateSync, inflateSync } from "node:zlib";

import { Keysym } from "../../src/kit/keysyms.ts";
import { Incoming, Said, watchScreen, type Bytes, type Cursor, type Paper } from "../../src/kit/remotescreen.ts";

const u16 = (value: number) => [(value >> 8) & 255, value & 255];
const u32 = (value: number) => [(value >>> 24) & 255, (value >>> 16) & 255, (value >>> 8) & 255, value & 255];
const letters = (text: string) => [...new TextEncoder().encode(text)];

/** What a server says first: its version, that it wants no password, and what its screen is like. */
const hello = (width: number, height: number) => [
  ...letters("RFB 003.008\n"), 1, 1, ...u32(0), ...u16(width), ...u16(height), 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0, ...u32(6), ...letters("screen"),
];
/** One part of an update: where it is, how it is written, and the part itself. */
const part = (x: number, y: number, width: number, height: number, way: number, content: number[] = []) => [...u16(x), ...u16(y), ...u16(width), ...u16(height), ...u32(way), ...content];
const update = (...parts: number[][]) => [0, 0, ...u16(parts.length), ...parts.flat()];

/** Packs one part after the other, as a server keeps a stream for its line: each can be read before the next is there. */
function packer(): (bytes: number[]) => Promise<number[]> {
  const stream = createDeflate();
  const parts: Buffer[] = [];
  stream.on("data", (some: Buffer) => parts.push(some));
  return (bytes) =>
    new Promise((done) => {
      stream.write(new Uint8Array(bytes));
      stream.flush(constants.Z_SYNC_FLUSH, () => done([...Buffer.concat(parts.splice(0))]));
    });
}
/** How large something packed is, as this way of writing has it: seven bits in a byte, the lowest first. */
const long = (size: number) => (size < 128 ? [size] : size < 16384 ? [(size & 127) | 128, size >> 7] : [(size & 127) | 128, ((size >> 7) & 127) | 128, size >> 14]);

/** A sheet of paper that a test can look at, and all that was heard and said. */
function scene(isNear: boolean) {
  const from = new Incoming();
  const read = from.read.bind(from);
  let [waits, isOver] = [false, false];
  from.read = (count) => ((waits = true), read(count).finally(() => (waits = false)));
  const sent: number[] = [];
  const heard = { sizes: [] as number[][], painted: 0, cursors: [] as Cursor[], copied: [] as string[], photos: [] as string[] };
  let [wide, picture] = [0, new Uint8ClampedArray(0)];
  const put = (x: number, y: number, width: number, height: number, color: (at: number) => ArrayLike<number>) => {
    for (let at = 0; at < width * height; at += 1) picture.set(color(at), ((y + Math.floor(at / width)) * wide + x + (at % width)) * 4);
  };
  const paper: Paper = {
    size: (width, height) => void ([wide, picture] = [width, new Uint8ClampedArray(width * height * 4)]),
    pixels: (all, x, y, width, height) => put(x, y, width, height, (at) => all.subarray(at * 4, at * 4 + 4)),
    fill: (color, x, y, width, height) => put(x, y, width, height, () => [...color, 255]),
    move: (fromX, fromY, x, y, width, height) => {
      const before = picture.slice();
      put(x, y, width, height, (at) => before.subarray(((fromY + Math.floor(at / width)) * wide + fromX + (at % width)) * 4).subarray(0, 4));
    },
    photo: async (jpeg, x, y) => void heard.photos.push(`${jpeg.length} at ${x} ${y}`),
  };
  const resting: (() => void)[] = [];
  const over = watchScreen({
    from, paper, isNear,
    send: (bytes) => sent.push(...bytes),
    rest: (then) => resting.push(then),
    onReady: (width, height) => heard.sizes.push([width, height]),
    onPainted: () => (heard.painted += 1),
    onCursor: (cursor) => heard.cursors.push(cursor),
    onCopied: (text) => heard.copied.push(text),
  }).then(() => undefined, (error: unknown) => error as Error).finally(() => (isOver = true));
  /** Until it waits for more, or for a rest, however busy this computer is. */
  const settled = async () => {
    for (let [still, tries] = [0, 0]; still < 3 && tries < 60 && !isOver; tries += 1) {
      await new Promise((done) => setTimeout(done, 4));
      still = waits || resting.length > 0 ? still + 1 : 0;
    }
  };
  return {
    heard, over, settled,
    /** The server says something, in pieces of any size. */
    says: async (bytes: number[], piece = bytes.length) => {
      for (let at = 0; at < bytes.length; at += piece) from.push(new Uint8Array(bytes.slice(at, at + piece)));
      await settled();
    },
    ends: () => from.end(),
    rests: () => resting.splice(0).forEach((then) => then()),
    said: () => sent.splice(0),
    at: (x: number, y: number) => [...picture.subarray((y * wide + x) * 4, (y * wide + x) * 4 + 4)],
  };
}

test("both greet, and all of the picture is asked for", async () => {
  const near = scene(true);
  await near.says(hello(6, 4), 5);
  assert.deepEqual(near.heard.sizes, [[6, 4]]);
  const said = near.said();
  assert.equal(String.fromCharCode(...said.slice(0, 12)), "RFB 003.008\n");
  // No password, and others may look too. Then the order of the colors, and the ways a picture may come in.
  assert.deepEqual(said.slice(12, 14), [1, 1]);
  assert.deepEqual(said.slice(14, 34), [0, 0, 0, 0, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 0, 8, 16, 0, 0, 0]);
  assert.deepEqual(said.slice(34, 38), [2, 0, 0, 5]);
  assert.deepEqual(said.slice(-10), [...Said.asks(false, 6, 4)]);
  // Over a longer way the picture comes packed.
  const far = scene(false);
  await far.says(hello(6, 4));
  assert.deepEqual(far.said().slice(34, 42), [2, 0, 0, 7, ...u32(7)]);
});

test("a picture comes plain, and parts of it move", async () => {
  const it = scene(true);
  await it.says(hello(4, 2));
  it.said();
  await it.says(update(part(0, 0, 2, 1, 0, [10, 20, 30, 0, 40, 50, 60, 9]), part(2, 1, 2, 1, 1, [...u16(0), ...u16(0)])), 3);
  assert.deepEqual([it.at(0, 0), it.at(1, 0), it.at(2, 1), it.at(3, 1)], [[10, 20, 30, 255], [40, 50, 60, 255], [10, 20, 30, 255], [40, 50, 60, 255]]);
  assert.equal(it.heard.painted, 1);
  // The next one is asked for once there is time for it, and only what is different then.
  assert.deepEqual(it.said(), []);
  it.rests();
  assert.deepEqual(it.said(), [...Said.asks(true, 4, 2)]);
});

test("a packed picture is unpacked, one part after the other", async () => {
  const it = scene(false);
  await it.says(hello(8, 4));
  const pack = packer();
  const row = Array.from({ length: 8 * 3 }, (_, at) => at);
  const first = await pack([...row, ...row]);
  // The second part goes on with the stream of the first: numbers of three colors, a byte for each pixel.
  const second = await pack(Array.from({ length: 16 }, (_, at) => at % 3));
  const colors = [[1, 2, 3], [4, 5, 6], [7, 8, 9]];
  await it.says(
    update(
      part(0, 0, 8, 2, 7, [0x00, ...long(first.length), ...first]),
      part(0, 2, 8, 2, 7, [0x40, 1, 2, ...colors.flat(), ...long(second.length), ...second]),
    ),
    7,
  );
  assert.deepEqual([it.at(0, 0), it.at(7, 1)], [[0, 1, 2, 255], [21, 22, 23, 255]]);
  assert.deepEqual([it.at(0, 2), it.at(1, 2), it.at(7, 3)], [[1, 2, 3, 255], [4, 5, 6, 255], [1, 2, 3, 255]]);

  // One color, two of them with eight pixels in a byte, and a photo that the page takes care of.
  await it.says(update(part(0, 0, 8, 1, 7, [0x80, 9, 9, 9]), part(0, 1, 8, 1, 7, [0x40, 1, 1, 0, 0, 0, 200, 0, 0, 0b0100_0001]), part(1, 2, 4, 2, 7, [0x90, 3, 1, 2, 3])));
  assert.deepEqual([it.at(3, 0), it.at(0, 1), it.at(1, 1), it.at(7, 1)], [[9, 9, 9, 255], [0, 0, 0, 255], [200, 0, 0, 255], [200, 0, 0, 255]]);
  assert.deepEqual(it.heard.photos, ["3 at 1 2"]);
});

test("the pointer comes on its own, and is clear around it", async () => {
  const it = scene(true);
  await it.says(hello(4, 4));
  await it.says(update(part(1, 0, 2, 2, -239, [...[1, 2, 3, 0], ...[4, 5, 6, 0], ...[7, 8, 9, 0], ...[1, 1, 1, 0], 0b1000_0000, 0b0100_0000])));
  const [cursor] = it.heard.cursors;
  assert.ok(cursor && cursor.x === 1 && cursor.y === 0 && cursor.width === 2);
  assert.deepEqual([...cursor.pixels], [1, 2, 3, 255, 4, 5, 6, 0, 7, 8, 9, 0, 1, 1, 1, 255]);
});

test("a screen of another size is asked for anew", async () => {
  const it = scene(true);
  await it.says(hello(4, 4));
  it.said();
  await it.says(update(part(0, 0, 9, 5, -223)));
  it.rests();
  assert.deepEqual([it.heard.sizes, it.said()], [[[4, 4], [9, 5]], [...Said.asks(false, 9, 5)]]);
});

test("what is copied there comes in any language", async () => {
  const it = scene(true);
  await it.says(hello(4, 4));
  it.said();
  await it.says([3, 0, 0, 0, ...u32(3), ...letters("sea")]);
  // The newer way: the server says what it can, offers something, is asked for it, and gives it.
  const about = (flags: number, more: number[] = []) => [3, 0, 0, 0, ...u32(-(4 + more.length)), ...u32(flags), ...more];
  await it.says(about((1 << 24) | 1, u32(1000)));
  assert.deepEqual(it.said().slice(0, 4), [6, 0, 0, 0]);
  await it.says(about((1 << 27) | 1));
  assert.deepEqual(it.said(), [6, 0, 0, 0, ...u32(-4), ...u32((1 << 25) | 1)]);
  const text = letters("caf\u{e9} \u{1f98a}\r\n\0");
  await it.says(about((1 << 28) | 1, [...deflateSync(new Uint8Array([...u32(text.length), ...text]), { finishFlush: constants.Z_SYNC_FLUSH })]));
  assert.deepEqual(it.heard.copied, ["sea", "caf\u{e9} \u{1f98a}\n"]);
});

test("what makes no sense ends it, and so does the end of the line", async () => {
  const other = scene(true);
  await other.says(letters("HTTP/1.1 200"));
  assert.ok((await other.over) instanceof Error);
  const outside = scene(true);
  await outside.says(hello(4, 4));
  await outside.says(update(part(3, 0, 2, 1, 0, new Array<number>(8).fill(0))));
  assert.ok((await outside.over) instanceof Error);
  // In the middle of something that is packed, the end is heard too.
  const cut = scene(false);
  await cut.says(hello(8, 4));
  const little = await packer()([1, 2, 3]);
  await cut.says(update(part(0, 0, 8, 4, 7, [0x00, ...long(little.length), ...little])));
  cut.ends();
  assert.ok((await cut.over) instanceof Error);
});

test("the mouse and the keys are said as VNC has them", () => {
  const all = (bytes: Bytes) => [...bytes];
  assert.deepEqual(all(Said.pointer(300.4, -5, 1)), [5, 1, 1, 44, 0, 0]);
  assert.deepEqual(all(Said.key(0xff0d, true)), [4, 1, 0, 0, 0, 0, 0xff, 0x0d]);
  // A stream that a test packs is one that anything can unpack.
  assert.deepEqual([...inflateSync(deflateSync(new Uint8Array([1, 2])))], [1, 2]);
});

test("keys have the names that X11 knows", () => {
  assert.deepEqual(["a", "A", "~", " ", "\u{e9}"].map((key) => Keysym.of(key)), [0x61, 0x41, 0x7e, 0x20, 0xe9]);
  assert.deepEqual([Keysym.of("\u{20ac}"), Keysym.of("\u{1f600}")], [0x010020ac, 0x0101f600]);
  assert.deepEqual(["Enter", "Tab", "Backspace", "Delete", "ArrowLeft", "PageDown", "F1", "F12"].map((key) => Keysym.of(key)), [0xff0d, 0xff09, 0xff08, 0xffff, 0xff51, 0xff56, 0xffbe, 0xffc9]);
  assert.deepEqual([Keysym.of("Tab", { shiftKey: true }), Keysym.of("Enter", { code: "NumpadEnter" })], [0xfe20, 0xff8d]);
  // What an input method is at, and keys that a computer far away has no use for.
  assert.deepEqual(["Process", "Dead", "Unidentified", "MediaPlayPause", "F36", ""].map((key) => Keysym.of(key)), Array(6).fill(undefined));
});
