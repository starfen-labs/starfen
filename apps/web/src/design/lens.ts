// Glass bends what lies under its edge, as a drop does: near the rim one sees what is further in, mirrored.
// Only Chromium can draw that behind a part of the page. Elsewhere the edge is made of light alone.

const names = "http://www.w3.org/2000/svg";
/** No engine says whether it can, so this asks for something else that only Chromium has. */
const canBend = "webkitRequestFileSystem" in globalThis;
/** How far in from the edge it bends, how far it reaches there, and how soft all is further in, in pixels. */
const [band, reach, soft] = [15, 22, 7];

type Size = { width: number; height: number; round: number };

/** Where the light of a point comes from, to the right and downwards, as a part of `reach`. And how much of the
    edge it is, from 1 at the rim to 0 where the glass is flat. */
export function bendAt(x: number, y: number, { width, height, round }: Size): { right: number; down: number; edge: number } {
  const [fromX, fromY] = [x - width / 2, y - height / 2];
  const [outX, outY] = [Math.abs(fromX) - width / 2 + round, Math.abs(fromY) - height / 2 + round];
  const far = Math.hypot(Math.max(outX, 0), Math.max(outY, 0));
  const depth = round - far - Math.min(Math.max(outX, outY), 0);
  const part = Math.min(1, Math.max(0, 1 - depth / band));
  // The edge is a quarter of a circle: flat at first, and steep at the rim.
  const bend = 1 - Math.sqrt(1 - part * part);
  const isCorner = outX > 0 && outY > 0;
  const toX = isCorner ? outX / far : Number(outX > outY);
  const toY = isCorner ? outY / far : Number(outX <= outY);
  return { right: -Math.sign(fromX) * toX * bend, down: -Math.sign(fromY) * toY * bend, edge: Math.min(1, 1.7 * part) };
}

/** The same as a picture, which is how a filter takes it: red to the sides, green up and down, blue for the edge. */
function map(size: Size): string {
  const { width, height } = size;
  const canvas = document.createElement("canvas");
  Object.assign(canvas, { width, height });
  const paper = canvas.getContext("2d");
  if (!paper) return "";
  const image = paper.createImageData(width, height);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const { right, down, edge } = bendAt(x + 0.5, y + 0.5, size);
      image.data.set([127.5 * (1 + right), 127.5 * (1 + down), 255 * edge, 255], 4 * (y * width + x));
    }
  }
  paper.putImageData(image, 0, 0);
  return canvas.toDataURL();
}

const made = new Map<string, string>();
let shelf: SVGSVGElement | undefined;

/** The filter for glass of this size. Glass of one size shares it. */
function filter(size: Size): string {
  const { width, height, round } = size;
  const id = `lens-${width}-${height}-${round}`;
  const known = made.get(id);
  if (known) return known;
  if (!shelf) {
    shelf = document.createElementNS(names, "svg");
    shelf.setAttribute("width", "0");
    shelf.setAttribute("height", "0");
    shelf.style.position = "absolute";
    shelf.ariaHidden = "true";
    document.body.append(shelf);
  }
  const make = (name: string, on: Element, how: Record<string, string | number>) => {
    const one = document.createElementNS(names, name);
    for (const [key, value] of Object.entries(how)) one.setAttribute(key, String(value));
    on.append(one);
    return one;
  };
  const all = make("filter", shelf, { id, x: 0, y: 0, width, height, filterUnits: "userSpaceOnUse", primitiveUnits: "userSpaceOnUse", "color-interpolation-filters": "sRGB" });
  make("feImage", all, { href: map(size), x: 0, y: 0, width, height, preserveAspectRatio: "none", result: "bends" });
  make("feGaussianBlur", all, { in: "SourceGraphic", stdDeviation: soft, result: "inside" });
  make("feDisplacementMap", all, { in: "SourceGraphic", in2: "bends", scale: 2 * reach, xChannelSelector: "R", yChannelSelector: "G" });
  make("feGaussianBlur", all, { stdDeviation: 0.5, result: "bent" });
  make("feColorMatrix", all, { in: "bends", values: "0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 1 0 0", result: "edge" });
  make("feComposite", all, { in: "bent", in2: "edge", operator: "in", result: "rim" });
  const both = make("feMerge", all, {});
  for (const one of ["inside", "rim"]) make("feMergeNode", both, { in: one });
  made.set(id, `url(#${id})`);
  return `url(#${id})`;
}

/** Makes a lens of a part that floats over the page: `<div className="glass control" ref={lens}>`. It is soft in
    the middle, where its own words stand, and clear at the edge. */
export function lens(part: HTMLElement | null): (() => void) | undefined {
  if (!part || !canBend) return undefined;
  let [size, late] = ["", 0];
  const grinds = (width: number, height: number) => {
    const round = Math.min(Number.parseFloat(getComputedStyle(part).borderTopLeftRadius) || 0, width / 2, height / 2);
    if (width > 0 && height > 0) part.style.setProperty("--lens", filter({ width, height, round: Math.round(round) }));
  };
  const watcher = new ResizeObserver(() => {
    const [width, height, isNew] = [part.offsetWidth, part.offsetHeight, size === ""];
    if (size === `${width}-${height}`) return;
    size = `${width}-${height}`;
    if (isNew) return grinds(width, height);
    // While it changes its size it is plain glass, since each size needs a lens of its own.
    clearTimeout(late);
    part.style.removeProperty("--lens");
    late = window.setTimeout(() => grinds(width, height), 120);
  });
  watcher.observe(part);
  return () => (clearTimeout(late), watcher.disconnect());
}
