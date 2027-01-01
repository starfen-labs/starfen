// A QR code for a text, so that a phone opens a link by looking at it: bytes only, and the middle
// level of correction. That holds any link that is shown here.

/** For versions 1 to 15: how many codewords in each block correct errors, and how many blocks there are. */
const correcting = [10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24];
const blockCounts = [1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10];

type Shape = { version: number; size: number; words: number; blocks: number; correcting: number };

/** Where the small squares stand, along both edges. */
function places({ version, size }: Shape): number[] {
  if (version === 1) return [];
  const count = Math.floor(version / 7) + 2;
  const step = Math.ceil((version * 4 + 4) / (count * 2 - 2)) * 2;
  return [6, ...Array.from({ length: count - 1 }, (_, index) => size - 7 - step * (count - 2 - index))];
}

function shape(version: number): Shape {
  let bits = (16 * version + 128) * version + 64;
  const marks = version === 1 ? 0 : Math.floor(version / 7) + 2;
  if (marks > 0) bits -= (25 * marks - 10) * marks - 55 + (version >= 7 ? 36 : 0);
  return { version, size: 17 + 4 * version, words: bits >> 3, blocks: blockCounts[version - 1] ?? 1, correcting: correcting[version - 1] ?? 0 };
}

/** Multiplies in the field of 256 numbers that the correction counts in. */
function times(one: number, other: number): number {
  let result = 0;
  for (let bit = 7; bit >= 0; bit--) result = (result << 1) ^ ((result >> 7) * 0x11d) ^ (((other >> bit) & 1) * one);
  return result;
}

/** The codewords that let a reader mend a block. */
function correction(data: readonly number[], count: number): number[] {
  let divisor = [...Array<number>(count - 1).fill(0), 1];
  for (let index = 0, root = 1; index < count; index++, root = times(root, 2)) {
    divisor = divisor.map((one, at) => times(one, root) ^ (divisor[at + 1] ?? 0));
  }
  let rest = Array<number>(count).fill(0);
  for (const word of data) {
    const factor = word ^ (rest[0] ?? 0);
    rest = [...rest.slice(1), 0].map((one, at) => one ^ times(divisor[at] ?? 0, factor));
  }
  return rest;
}

/** The text as codewords, cut into blocks, mended and laid in one row as they are drawn. */
function codewords(bytes: Uint8Array, { version, words, blocks, correcting: count }: Shape): number[] {
  const wide = version < 10 ? 8 : 16;
  const room = words - blocks * count;
  const bits = [0, 1, 0, 0];
  const put = (value: number, length: number) => {
    for (let bit = length - 1; bit >= 0; bit--) bits.push((value >> bit) & 1);
  };
  put(bytes.length, wide);
  for (const byte of bytes) put(byte, 8);
  put(0, Math.min(4, room * 8 - bits.length));
  put(0, (8 - (bits.length % 8)) % 8);
  for (let pad = 0xec; bits.length < room * 8; pad ^= 0xec ^ 0x11) put(pad, 8);

  const data = Array.from({ length: room }, (_, index) => bits.slice(index * 8, index * 8 + 8).reduce((sum, bit) => sum * 2 + bit, 0));
  // The first blocks may be one codeword shorter than the others.
  const short = Math.floor(words / blocks) - count;
  const shorts = blocks - (words % blocks);
  const cut = Array.from({ length: blocks }, (_, index) => {
    const from = index * short + Math.max(0, index - shorts);
    return data.slice(from, from + short + (index < shorts ? 0 : 1));
  });
  const mending = cut.map((block) => correction(block, count));
  const across = (rows: number[][], length: number) => Array.from({ length }, (_, at) => rows.flatMap((row) => row[at] ?? [])).flat();
  return [...across(cut, short + 1), ...across(mending, count)];
}

const masks: ((x: number, y: number) => boolean)[] = [
  (x, y) => (x + y) % 2 === 0,
  (_, y) => y % 2 === 0,
  (x) => x % 3 === 0,
  (x, y) => (x + y) % 3 === 0,
  (x, y) => (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0,
  (x, y) => ((x * y) % 2) + ((x * y) % 3) === 0,
  (x, y) => (((x * y) % 2) + ((x * y) % 3)) % 2 === 0,
  (x, y) => (((x + y) % 2) + ((x * y) % 3)) % 2 === 0,
];

/** How hard a picture is to read: long runs, big squares, what looks like a corner, too much of one colour. */
function badness(rows: readonly (readonly boolean[])[]): number {
  const size = rows.length;
  const lines = rows.map((row) => row.map(Number).join(""));
  const columns = rows.map((_, x) => rows.map((row) => Number(row[x])).join(""));
  let sum = 0;
  for (const line of [...lines, ...columns]) {
    for (const run of line.match(/0{5,}|1{5,}/g) ?? []) sum += run.length - 2;
    sum += 40 * [...line.matchAll(/(?=10111010000|00001011101)/g)].length;
  }
  for (let y = 1; y < size; y++) {
    for (let x = 1; x < size; x++) {
      const pair = lines[y]?.slice(x - 1, x + 1);
      if (pair === lines[y - 1]?.slice(x - 1, x + 1) && (pair === "00" || pair === "11")) sum += 3;
    }
  }
  const dark = lines.join("").replaceAll("0", "").length;
  return sum + 10 * (Math.ceil(Math.abs(dark * 20 - size * size * 10) / (size * size)) - 1);
}

/** The dots of a QR code for a text: rows from the top, `true` is dark. Nothing if the text is too long. */
export function qr(text: string): boolean[][] | undefined {
  const bytes = new TextEncoder().encode(text);
  const all = correcting.map((_, index) => shape(index + 1));
  const fits = all.find((one) => 4 + (one.version < 10 ? 8 : 16) + bytes.length * 8 <= (one.words - one.blocks * one.correcting) * 8);
  if (!fits) return undefined;
  const { size, version } = fits;
  // What stands in every code of this size, by its place. The rest is for the text.
  const fixed = new Map<number, boolean>();
  const set = (x: number, y: number, dark: boolean) => void (x >= 0 && y >= 0 && x < size && y < size && fixed.set(y * size + x, dark));

  for (let at = 0; at < size; at++) (set(6, at, at % 2 === 0), set(at, 6, at % 2 === 0));
  for (const [x, y] of [[3, 3], [size - 4, 3], [3, size - 4]] as const) {
    for (let down = -4; down <= 4; down++) {
      for (let along = -4; along <= 4; along++) {
        const far = Math.max(Math.abs(along), Math.abs(down));
        set(x + along, y + down, far !== 2 && far !== 4);
      }
    }
  }
  const squares = places(fits);
  const last = squares.at(-1);
  for (const x of squares) {
    for (const y of squares) {
      if ((x === 6 && (y === 6 || y === last)) || (y === 6 && x === last)) continue;
      for (let down = -2; down <= 2; down++) for (let along = -2; along <= 2; along++) set(x + along, y + down, Math.max(Math.abs(along), Math.abs(down)) !== 1);
    }
  }
  if (version >= 7) {
    let rest = version;
    for (let turn = 0; turn < 12; turn++) rest = (rest << 1) ^ ((rest >> 11) * 0x1f25);
    const bits = (version << 12) | rest;
    for (let bit = 0; bit < 18; bit++) {
      const [far, near] = [size - 11 + (bit % 3), Math.floor(bit / 3)];
      (set(far, near, ((bits >> bit) & 1) === 1), set(near, far, ((bits >> bit) & 1) === 1));
    }
  }
  const says = (mask: number) => {
    let rest = mask;
    for (let turn = 0; turn < 10; turn++) rest = (rest << 1) ^ ((rest >> 9) * 0x537);
    const bits = ((mask << 10) | rest) ^ 0x5412;
    const bit = (index: number) => ((bits >> index) & 1) === 1;
    for (let index = 0; index < 15; index++) {
      if (index < 8) (set(8, index < 6 ? index : index + 1, bit(index)), set(size - 1 - index, 8, bit(index)));
      else (set(index === 8 ? 7 : 14 - index, 8, bit(index)), set(8, size - 15 + index, bit(index)));
    }
    set(8, size - 8, true);
  };
  says(0);

  const words = codewords(bytes, fits);
  const written = new Map<number, boolean>();
  let next = 0;
  for (let right = size - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5;
    for (let step = 0; step < size; step++) {
      const y = ((right + 1) & 2) === 0 ? size - 1 - step : step;
      for (const x of [right, right - 1]) {
        if (fixed.has(y * size + x)) continue;
        written.set(y * size + x, (((words[next >> 3] ?? 0) >> (7 - (next & 7))) & 1) === 1);
        next += 1;
      }
    }
  }

  let best: { rows: boolean[][]; bad: number } | undefined;
  masks.forEach((mask, index) => {
    says(index);
    const dot = (x: number, y: number) => fixed.get(y * size + x) ?? written.get(y * size + x) !== mask(x, y);
    const rows = Array.from({ length: size }, (_, y) => Array.from({ length: size }, (__, x) => dot(x, y)));
    const bad = badness(rows);
    if (!best || bad < best.bad) best = { rows, bad };
  });
  return best?.rows;
}
