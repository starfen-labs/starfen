// Where a drawing that moves becomes a round of small pictures. An SVG that moves by itself has the browser draw
// the page for every picture of the screen, as small as it is. So each moment is drawn once, and then only shown.
import type { Frames } from "../design/frames.ts";
import { address } from "./drawn.ts";

/** How wide a picture is, enough for the largest small face on a sharp screen, and how many a round has. */
const SIDE = 112;
const RATE = 20;
const MOST = 120;

/** Every motion that a rule tells stands at that moment, whatever it waits for before it begins. */
function holds(style: CSSStyleDeclaration, at: number): void {
  if (!style.animation && !style.animationName && !style.animationDelay) return;
  const delays = (style.animationDelay || "0s").split(",");
  style.setProperty("animation-delay", delays.map((one) => `calc(${one.trim()} - ${at}s)`).join(", "), style.getPropertyPriority("animation-delay"));
  style.setProperty("animation-play-state", "paused", "important");
}

/** A style sheet in which every motion stands at that moment. */
function heldAt(css: string, at: number): CSSRule[] {
  const sheet = new CSSStyleSheet();
  sheet.replaceSync(css);
  const all = (rules: CSSRuleList) => {
    for (const rule of rules) {
      if (rule instanceof CSSStyleRule) holds(rule.style, at);
      if ("cssRules" in rule && !(rule instanceof CSSKeyframesRule)) all(rule.cssRules as CSSRuleList);
    }
  };
  all(sheet.cssRules);
  return [...sheet.cssRules];
}

/** When something begins, that much earlier. What begins with another thing goes along with that. */
const earlier = (begins: string, at: number): string =>
  begins.split(";").map((one) => {
    const [, count, unit = "s"] = /^\s*([+-]?[\d.]+)(ms|s|min|h)?\s*$/.exec(one) ?? [];
    return count === undefined ? one : `${Number(count) * { ms: 0.001, s: 1, min: 60, h: 3600 }[unit]! - at}s`;
  }).join(";");

/** The picture as it is at a moment of its round. */
function moments(svg: string): (at: number) => string {
  const page = new DOMParser().parseFromString(svg, "image/svg+xml");
  const root = page.documentElement;
  for (const side of ["width", "height"]) root.setAttribute(side, String(SIDE));
  const sheets = [...page.querySelectorAll("style")].map((part) => ({ part, css: part.textContent ?? "" }));
  const own = [...page.querySelectorAll("[style*=animation]")].map((part) => ({ part, css: part.getAttribute("style") ?? "" }));
  const moving = [...page.querySelectorAll("animate, animateTransform, animateMotion, set")].map((part) => ({ part, begins: part.getAttribute("begin") ?? "0s" }));
  return (at) => {
    for (const { part, css } of sheets) part.textContent = heldAt(`*{animation-delay:0s}${css}`, at).map((rule) => rule.cssText).join("\n");
    for (const { part, css } of own) {
      const [rule] = heldAt(`a{${css}}`, at);
      if (rule instanceof CSSStyleRule) part.setAttribute("style", rule.style.cssText);
    }
    for (const { part, begins } of moving) part.setAttribute("begin", earlier(begins, at));
    return new XMLSerializer().serializeToString(root);
  };
}

/** How much of the square a drawing fills, from 0 to 1. Nothing if this browser can't draw it. */
export async function covers(svg: string): Promise<number | undefined> {
  const made = await develop(svg, 0);
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = SIDE;
  const context = canvas.getContext("2d");
  if (!made || !context) return undefined;
  context.drawImage(made.images[0]!, 0, 0);
  const { data } = context.getImageData(0, 0, SIDE, SIDE);
  return data.filter((dot, at) => at % 4 === 3 && dot > 12).length / SIDE ** 2;
}

const same = (one: Uint8ClampedArray, other: Uint8ClampedArray): boolean => one.every((part, at) => part === other[at]);

/** One round of a drawing. Nothing if this browser can't make it. */
export async function develop(svg: string, seconds: number): Promise<Frames | undefined> {
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = SIDE;
  const context = canvas.getContext("2d", { willReadFrequently: true });
  if (!context) return undefined;
  try {
    const at = moments(svg);
    const count = Math.min(MOST, Math.max(1, Math.round(seconds * RATE)));
    const images: ImageBitmap[] = [];
    let before: Uint8ClampedArray | undefined;
    for (let index = 0; index < count; index += 1) {
      const image = new Image(SIDE, SIDE);
      image.src = address(at((seconds * index) / count));
      await image.decode();
      context.clearRect(0, 0, SIDE, SIDE);
      context.drawImage(image, 0, 0, SIDE, SIDE);
      const { data } = context.getImageData(0, 0, SIDE, SIDE);
      // A moment that looks like the one before it is the same picture again.
      const last = images.at(-1);
      images.push(last && before && same(before, data) ? last : await createImageBitmap(canvas));
      before = data;
    }
    return { images, seconds, began: performance.now() };
  } catch {
    return undefined;
  }
}
