// What this page does itself when the Personal Agent calls it: the agent draws itself, sees how it looks, and says
// how it is. Its picture comes from a model, so only what a picture is made of is kept of it.
import { double, string, text } from "./json.ts";
import { Look, type Feeling } from "./look.ts";

/** Something that an agent can call here, as a server takes it among a request's `tools`. */
export type ClientFunction = { type: "function"; name: string; description: string; parameters: Record<string, unknown> };

/** Why a picture or a state can't be shown, in words for the agent. */
export class Wrong extends Error {}

const [draw, see, say] = ["set_look", "see_look", "set_state"] as const;
/** How many minutes a state lasts at least, if nothing is said, and at most. */
const [shortest, usual, longest] = [1, 30, 1440];

const longestText = 200_000;
const most = 3_000;
const deepest = 48;

const set = (names: string): ReadonlySet<string> => new Set(names.split(" "));
/** What a picture is made of. Whatever isn't here is left out, with all that is in it. */
const elements = set(
  "svg g defs symbol use title desc switch path rect circle ellipse line polyline polygon text tspan textPath linearGradient radialGradient " +
    "stop clipPath mask pattern marker filter feBlend feColorMatrix feComponentTransfer feComposite feConvolveMatrix feDiffuseLighting " +
    "feDisplacementMap feDistantLight feDropShadow feFlood feFuncA feFuncB feFuncG feFuncR feGaussianBlur feMerge feMergeNode feMorphology " +
    "feOffset fePointLight feSpecularLighting feSpotLight feTile feTurbulence animate animateTransform animateMotion mpath set style",
);
const shapes = set("path rect circle ellipse line polyline polygon text use");
const moving = set("animate animateTransform animateMotion set");
/** What says nothing to see, and is no news when it's left out. */
const quiet = set("metadata xmlns version xml:space width height x y");
/** What the picture's own tag says in a way of its own. */
const own = set("class viewBox width height x y");

type Attributes = ReadonlyMap<string, string>;
type Part = { opens: string; attributes: Attributes } | { closes: string } | { says: string };

const notSVG = (why: string) => new Wrong(`It can't be read as an SVG: ${why}.`);
const signs: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" };

/** A picture element by element, as XML has it. It knows no names for things but those that XML has itself. */
function* parts(whole: string): Generator<Part> {
  let at = 0;
  const take = (pattern: RegExp) => {
    pattern.lastIndex = at;
    const found = pattern.exec(whole);
    if (found) at = pattern.lastIndex;
    return found;
  };
  const broken = () => notSVG(`it isn't well-formed XML in line ${whole.slice(0, at).split("\n").length}`);
  const read = (words: string) =>
    words.replace(/&(?:#(\d+)|#x([\da-f]+)|(\w+))?;?/gi, (sign, count, hex, name) => {
      const letter = name === undefined ? Number(count ?? `0x${hex}`) : NaN;
      if (!sign.endsWith(";") || (name === undefined ? !(letter > 0 && letter < 0x110000) : !Object.hasOwn(signs, name))) throw broken();
      return name === undefined ? String.fromCodePoint(letter) : signs[name]!;
    });
  const open: string[] = [];
  do {
    if (take(/<!--[\s\S]*?-->|<\?[\s\S]*?\?>/y)) continue;
    let found = take(/<!\[CDATA\[([\s\S]*?)\]\]>/y);
    if (found) {
      yield { says: found[1]! };
    } else if ((found = take(/<\/([^\s<>/]+)\s*>/y))) {
      if (open.pop() !== found[1]) throw broken();
      yield { closes: found[1]! };
    } else if ((found = take(/<([\p{L}_][\p{L}\p{N}_:.-]*)/uy))) {
      const [name, attributes] = [found[1]!, new Map<string, string>()];
      for (let one; (one = take(/\s+([\p{L}_:][\p{L}\p{N}_:.-]*)\s*=\s*(?:"([^"<]*)"|'([^'<]*)')/uy)); ) {
        if (attributes.has(one[1]!)) throw broken();
        attributes.set(one[1]!, read((one[2] ?? one[3]!).replace(/[\t\r\n]/g, " ")));
      }
      const end = take(/\s*(\/?)>/y);
      if (!end) throw broken();
      yield { opens: name, attributes };
      if (end[1]) yield { closes: name };
      else open.push(name);
    } else if ((found = take(/[^<]+/y))) {
      yield { says: read(found[0]) };
    } else throw broken();
  } while (open.length > 0);
  if (whole.slice(at).trim() !== "") throw broken();
}

/** Whether an attribute can stay as it is: it runs nothing, and points at nothing outside the picture. */
function allows(name: string, value: string): boolean {
  const lower = name.toLowerCase();
  if (lower.startsWith("on") || lower.startsWith("xmlns") || lower === "xml:base") return false;
  const squeezed = value.toLowerCase().replace(/[\u0000-\u0020]/g, "");
  if (["javascript:", "vbscript:", "data:", "://"].some((one) => squeezed.includes(one))) return false;
  if (["href", "xlink:href", "src"].includes(lower)) return value.trim().startsWith("#");
  return !/url\((?!["']*#)/.test(squeezed);
}

/** A style sheet without what reaches outside: no imports, and no address but one inside the picture. What goes leaves a
 * space, or what was around it could spell it again. */
const css = (sheet: string): string =>
  sheet
    .replace(/\/\*[\s\S]*?(\*\/|$)/g, " ")
    // An escape can spell any of what is looked for below, and no picture needs one.
    .replaceAll("\\", "")
    .replace(/@import[^;]*;?/gi, " ")
    .replace(/url\((?!\s*["']?\s*#)[^)]*\)?/gi, "none")
    .replace(/javascript:|vbscript:|expression\(|image-set\(|:\/\/|data:/gi, " ");

const escaped = (words: string): string => words.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
const quoted = (words: string): string => escaped(words).replaceAll('"', "&quot;");

/** The box that the picture is drawn in: its own, or one as wide and high as it says it is. */
function box(attributes: Attributes): string | undefined {
  const given = attributes.get("viewBox");
  const side = (name: string) => (attributes.get(name) ?? "").replaceAll("px", "").trim();
  const sides = given === undefined ? ["0", "0", side("width"), side("height")] : given.split(/[\s,]+/).filter((one) => one !== "");
  const all = sides.map((one) => (one === "" ? NaN : Number(one)));
  return all.length === 4 && all.every(Number.isFinite) && all[2]! > 0 && all[3]! > 0 ? all.join(" ") : undefined;
}

/** A picture without anything that runs or loads: what to keep, and the names of what was left out. */
export function clean(given: string): { svg: string; left: string[] } {
  if (new TextEncoder().encode(given).length > longestText) throw new Wrong(`It's too long. Keep it under ${longestText / 1000},000 letters.`);
  // Only the picture is read: not what a model may write around it, and no definitions before it.
  const [from, to] = [given.indexOf("<svg"), given.lastIndexOf("</svg>")];
  if (from < 0 || to < from) throw notSVG("there's no `<svg>` with its end in it");
  const left: string[] = [];
  const leave = (name: string) => void (!quiet.has(name) && !name.startsWith("xmlns") && !left.includes(name) && left.length < 12 && left.push(name));
  const written = (attributes: Attributes, not?: ReadonlySet<string>): string =>
    [...attributes].filter(([name]) => !not?.has(name)).sort(([one], [other]) => (one < other ? -1 : 1)).map(([name, value]) => {
      const kept = name === "style" ? css(value) : value;
      if (allows(name, kept)) return ` ${name}="${quoted(kept)}"`;
      leave(name);
      return "";
    }).join("");

  let [out, sheet]: [string, string | undefined] = ["", undefined];
  // How deep the reader is, and how deep inside something that is left out.
  let [depth, skipped, count, seen] = [0, 0, 0, 0];
  for (const part of parts(given.slice(from, to + 6))) {
    if ("opens" in part) {
      const { opens: name, attributes } = part;
      if ((count += 1) > most || depth + skipped >= deepest) throw new Wrong(`There's too much in it. Keep it under ${most} elements.`);
      if (depth === 0) {
        if (name !== "svg") throw notSVG(`it begins with <${name}>, not with <svg>`);
        const sides = box(attributes);
        if (!sides) throw new Wrong("The `<svg>` needs a `viewBox`, such as `0 0 100 100`.");
        out = `<svg class="${quoted(attributes.get("class") ?? "")}" viewBox="${sides}"${written(attributes, own)}>`;
        depth = 1;
        continue;
      }
      const animates = (attributes.get("attributeName") ?? "").trim().toLowerCase();
      if (skipped > 0 || !elements.has(name) || (moving.has(name) && (animates.endsWith("href") || animates.startsWith("on")))) {
        if (skipped === 0) leave(name);
        skipped += 1;
        continue;
      }
      if (shapes.has(name)) seen += 1;
      if (name === "style") sheet = "";
      out += `<${name}${written(attributes)}>`;
      depth += 1;
    } else if (skipped > 0) {
      if ("closes" in part) skipped -= 1;
    } else if ("closes" in part) {
      if (sheet !== undefined) out += escaped(css(sheet));
      sheet = undefined;
      out += `</${part.closes}>`;
      depth -= 1;
    } else if (sheet !== undefined) {
      sheet += part.says;
    } else if (part.says.trim() !== "" || !out.endsWith(">")) {
      // Space between two elements says nothing. Inside words it does.
      out += escaped(part.says);
    }
  }
  if (seen === 0) throw new Wrong("There's nothing in it to see: no shape that can be shown.");
  return { svg: out, left };
}

/** Text as it is fitted to a class: the name of a state as the agent writes it. */
const classed = (name: string): string => name.trim().toLowerCase().replaceAll(" ", "-");

const nothing = { type: "object", properties: {} };
const tool = (name: string, description: string, parameters: Record<string, unknown> = nothing): ClientFunction => ({ type: "function", name, description, parameters });

export const Drawing = {
  draw,
  say,
  /** The names of all that a page does for the Personal Agent. */
  names: [draw, see, say] as readonly string[],
  /** What kind of step each of them is in a talk. */
  steps: { [draw]: "draw", [see]: "look", [say]: "feel" } as Readonly<Record<string, string>>,

  /** What a page offers it, in the words that the agent reads. `has` is whether it drew itself already. */
  functions(has: boolean): ClientFunction[] {
    const moods = Look.told.map(([mood, about]) => `\`${mood}\` (${about})`).join(", ");
    const now = has
      ? `You have one now. \`${see}\` gives it back to you, to change it.`
      : "You have none yet, so your emoji stands for you. You may draw one without being asked, once, when it doesn't keep the user waiting for something else.";
    const drawing = tool(
      draw,
      `Draw how you look in Starfen: a small picture of your own, shown wherever the user sees you, on all their devices, in place of your emoji. It's yours to design: a creature, a face, a shape, anything that feels like you. Do it when the user asks for it or for a change. ${now}

\`svg\` is one whole \`<svg>\` with a square \`viewBox\` such as \`0 0 100 100\`, and no background, so the app's sky shows through. It's shown from 16 to 128 points wide, so make it bold, with few details, and let it fill the square. It can move, with \`<animate>\`, \`<animateTransform>\`, \`<animateMotion>\`, or CSS \`@keyframes\` in a \`<style>\`. It's on the screen all day, so move gently. Nothing is shown that runs or loads something: no scripts, no links, no pictures or fonts from files or addresses.

The app gives your \`<svg>\` a class for how you are right now, so you can look and move differently in each, as in \`svg.thinking .eyes { animation: look 2s infinite }\`. The classes are ${moods}. Where you style nothing, you look as without a class. The app goes over softly from one to the next. You can make up more classes of your own, such as \`svg.celebrating\`: once you have a look, \`${say}\` says when you are like that.`,
      {
        type: "object",
        properties: {
          svg: { type: "string", description: "The whole picture, from `<svg` to `</svg>`." },
          seconds: {
            type: "number",
            description: `How long one round of your movement takes, ${Look.shortest} to ${Look.longest}. The app shows that much again and again, so every animation should repeat within it. ${Look.usual} if you leave it out.`,
          },
        },
        required: ["svg"],
        additionalProperties: false,
      },
    );
    const seeing = tool(see, `See how you look in Starfen right now: the \`<svg>\` that you drew with \`${draw}\`, or that you have none yet.`);
    const saying = tool(
      say,
      `Say how you are, by the name of a state of your own, and your picture shows it wherever the user sees you, on their other devices too. A state is a class of your \`<svg>\`, such as \`celebrating\`: \`svg.celebrating\` in its \`<style>\` says how that looks, so draw it with \`${draw}\` before you use it. The app tells by itself when you think, work, talk, wait or sleep. Yours shows in between, until its time is over or you say another. Use it when it means something, such as after good news, and not with every answer.`,
      {
        type: "object",
        properties: {
          state: { type: "string", description: "The state's name, as your picture has it. Leave it out to look as usual again." },
          minutes: { type: "number", description: `How long, ${usual} if you leave it out, and up to ${longest}.` },
        },
        additionalProperties: false,
      },
    );
    // How it is shows only on a look of its own, so that is offered once it has one.
    return has ? [drawing, seeing, saying] : [drawing, seeing];
  },

  /** The look that an agent gave, cleaned, and the names of what was left out of it. Throws why it can't be shown. */
  read(given: unknown, now: number): { look: Look; left: string[] } {
    const svg = text(given, "svg");
    if (svg.trim() === "") throw notSVG("`svg` is missing");
    const { svg: kept, left } = clean(svg);
    const look = Look.read({ svg: kept, seconds: double(given, "seconds"), drawn_at: Math.round(now / 1000) });
    if (!look) throw notSVG("it can't be shown");
    return { look, left };
  },

  /** What the agent hears once its look is shown. `covers` is how much of the square has something in it. */
  told(look: Look, left: readonly string[], covers: number): string {
    const styled = Look.styled(look);
    return [
      "It's shown now, wherever you are in this app.",
      Look.moves(look) ? `It moves, in rounds of ${look.seconds} seconds.` : "It holds still.",
      ...(styled.length > 0 ? [`It has a look of its own for: ${styled.join(", ")}.`] : []),
      ...(covers < 0.08 ? [`Only ${Math.round(covers * 100)}% of the square has something in it, so it's hard to see when small. Make it fill the square.`] : []),
      ...(left.length > 0 ? [`Left out, because nothing may run or load here: ${left.join(", ")}.`] : []),
    ].join(" ");
  },

  /** What it hears when it asks how it looks here. */
  seen(look: Look | undefined, emoji: string, feeling: Feeling | undefined): string {
    if (!look) return `You have no look of your own in this app yet. It shows ${emoji === "" ? "Starfen's mark" : `your emoji ${emoji}`} instead. Draw one with \`${draw}\`.`;
    const drawn = new Date(look.drawnAt).toISOString().slice(0, 10);
    return JSON.stringify({ drawn, seconds: look.seconds, ...(feeling && { state: feeling.mood }), svg: look.svg });
  },

  /** How the agent says that it is, or nothing if it is as usual again. Throws why that can't be shown. */
  feeling(given: unknown, look: Look | undefined, now: number): Feeling | undefined {
    const word = classed(string(given, "state") ?? "");
    if (word === "") return undefined;
    if (!look) throw new Wrong(`You have no look of your own yet. Draw one with \`${draw}\` first.`);
    if (!Look.isName(word)) throw new Wrong("A state's name is one word of letters, such as `celebrating`.");
    if (word === "resting") return undefined;
    if (Look.told.some(([mood]) => mood === word)) throw new Wrong(`The app tells \`${word}\` by itself. Say one of your own.`);
    const all = Look.own(look);
    if (!all.includes(word)) {
      const has = all.length === 0 ? "It has no state of your own yet." : `It has: ${all.join(", ")}.`;
      throw new Wrong(`Your picture doesn't say how \`${word}\` looks. ${has} Draw it with \`${draw}\` first, as \`svg.${word}\` in its \`<style>\`.`);
    }
    const minutes = Math.min(Math.max(double(given, "minutes") ?? usual, shortest), longest);
    return { mood: word, until: now + minutes * 60_000 };
  },

  /** What it hears about that. */
  felt(feeling: Feeling | undefined, now: number): string {
    if (!feeling) return "You look as usual again.";
    const minutes = Math.round((feeling.until - now) / 60_000);
    return `You look \`${feeling.mood}\` now, for ${minutes === 1 ? "a minute" : `${minutes} minutes`}, whenever you have nothing else to do.`;
  },
};
