// A column that gets wider or narrower: its plate, its head and its box to write in are laid out for
// every width on the way, which costs little. Of its talk, a long one maybe, the lines in sight glide.
import { glide, motion, type Spring } from "../design/glides.ts";

const small = ".work-head, .talk-foot";
/** What is still on its way in a column. The next change begins where that is, and ends where the column is laid out. */
const going = new WeakMap<HTMLElement, Animation[]>();
const px = (value: number) => `${value}px`;

/** The lines of a talk that are in sight. What the user said stands at the far edge, and goes along with that. */
function linesOf(talk: HTMLElement | null): HTMLElement[] {
  const all: HTMLElement[] = [];
  if (!talk) return all;
  const box = talk.getBoundingClientRect();
  for (let line = talk.querySelector(".lines")?.lastElementChild; line; line = line.previousElementSibling) {
    const { top, bottom } = line.getBoundingClientRect();
    if (bottom < box.top) break;
    if (top > box.bottom) continue;
    for (const part of line.matches(".mine") ? line.children : [line]) if (part instanceof HTMLElement) all.push(part);
  }
  return all;
}

type Seen = { box: DOMRect; parts: Map<HTMLElement, DOMRect>; lines: Map<HTMLElement, DOMRect> };

/** Where everything is right now, also when it is still on its way. */
function seen(seat: HTMLElement, plate: HTMLElement, talk: HTMLElement | null): Seen {
  const where = (all: Iterable<HTMLElement>) => new Map([...all].map((part) => [part, part.getBoundingClientRect()]));
  return { box: plate.getBoundingClientRect(), parts: where(seat.querySelectorAll<HTMLElement>(small)), lines: where(linesOf(talk)) };
}

/** How far a line came, by the edge or the middle that it belongs to. Both are told from the near edge of the column. */
function cameFrom(line: HTMLElement, was: DOMRect, now: DOMRect, room: DOMRect): number {
  const [near, far] = [now.left - room.left, room.right - now.right];
  if (getComputedStyle(line).textAlign === "center" || (near > 1 && Math.abs(near - far) < 2)) return (was.left + was.right - now.left - now.right) / 2;
  return near > far ? was.right - now.right : was.left - now.left;
}

/** How a column looks before a change. What comes back is asked once it is laid out anew, and tells what sets off then. */
export function shape(seat: HTMLElement): (spring: Spring) => (() => void) | undefined {
  const [plate, talk] = [seat.querySelector<HTMLElement>(".seat-plate"), seat.querySelector<HTMLElement>(".talk")];
  if (!plate) return () => undefined;
  const was = seen(seat, plate, talk);
  return (spring) => {
    if (!plate.isConnected) return undefined;
    for (const one of going.get(seat) ?? []) one.cancel();
    const [now, box] = [seen(seat, plate, talk), seat.getBoundingClientRect()];
    const [x, y] = [was.box.left - box.left, was.box.top - box.top];
    const [more, higher] = [box.width - was.box.width, box.height - was.box.height];
    const spare = talk?.querySelector(".spring")?.getBoundingClientRect() ?? box;
    // A place in the column, which glides itself.
    const from = (rect: DOMRect) => new DOMRect(rect.left - was.box.left + box.left, rect.top - was.box.top + box.top, rect.width, rect.height);
    const lines = [...now.lines].flatMap(([line, to]) => {
      const old = was.lines.get(line);
      return old ? [{ line, x: cameFrom(line, from(old), to, spare), y: from(old).top - to.top }] : [];
    });
    return () => {
      const how = motion(spring);
      glide(seat, x, y, spring);
      const edges = [{ right: px(more), bottom: px(higher) }, { right: "0px", bottom: "0px" }];
      const all = [plate.animate(edges, how), seat.animate(edges, { ...how, pseudoElement: "::after" })];
      for (const [part, to] of now.parts) {
        const old = was.parts.get(part);
        if (!old || Math.abs(more) < 0.5) continue;
        const at = (rect: DOMRect) => ({ width: px(rect.width), marginInline: "0", transform: `translate(${rect.left - box.left}px, ${rect.top - to.top}px)` });
        all.push(part.animate([at(from(old)), at(to)], how));
      }
      // What still stands beyond its new edge is seen there, and what is laid out beyond the old one isn't yet.
      const beyond = { marginInlineEnd: px(more), paddingInlineEnd: px(-more) };
      if (more < 0) {
        if (talk) all.push(talk.animate([beyond, beyond], how.duration));
        all.push(seat.animate([{ overflow: "visible" }, { overflow: "visible" }], how.duration));
      } else if (more > 0 && talk) all.push(talk.animate([{ clipPath: `inset(0 ${more}px 0 0)` }, { clipPath: "inset(0)" }], how));
      going.set(seat, all);
      for (const one of lines) glide(one.line, one.x, one.y, spring);
    };
  };
}
