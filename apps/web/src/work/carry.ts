// Carries a line of the list with the pointer, to another place of its folder or onto the page, and
// a folder or a column by its head, to another place among the others.
import { glide, motion } from "../design/glides.ts";
import { Columns } from "../kit/columns.ts";
import { carries } from "../platform/carries.ts";
import { isCalm } from "../platform/media.ts";
import { besides, moveColumn, standing } from "../state/board.ts";
import { moveFolderTo, moveTo } from "../state/works.ts";
import { aims, drag, home, page, type Aim } from "./drag.ts";

/** The picture of the line that goes along with the pointer, and where it is. */
const hand = { element: null as HTMLElement | null, x: 0, y: 0, width: 0 };
const put = () => hand.element && (hand.element.style.translate = `${hand.x}px ${hand.y}px`);

export function inHand(element: HTMLElement | null): void {
  hand.element = element;
  if (element) element.style.width = `${hand.width}px`;
  put();
}

/** It goes the rest of the way by itself. */
function land(x: number, y: number, over: () => void): void {
  const element = hand.element;
  if (!element || isCalm()) return over();
  const way = element.animate([{ translate: `${hand.x}px ${hand.y}px` }, { translate: `${x}px ${y}px` }], { ...motion("quick"), fill: "both" });
  way.finished.then(over, over);
}

/** The list goes on while something is held near its edge. */
function goesOn(side: HTMLElement, x: number, y: number, time: number): void {
  const seen = side.getBoundingClientRect();
  const near = y < seen.top + 34 ? -1 : y > seen.bottom - 34 ? 1 : 0;
  if (near !== 0 && x > seen.left && x < seen.right) side.scrollTop += near * 0.36 * time;
}

export function carryLine(down: React.PointerEvent<HTMLElement>, id: string): void {
  const line = down.currentTarget.closest<HTMLElement>(".work-line");
  const [lines, side] = [line?.parentElement, line?.closest<HTMLElement>(".side")];
  if (!line || !lines || !side || down.pointerType === "touch" || drag.get()) return;
  const step = line.offsetHeight + (Number.parseFloat(getComputedStyle(lines).rowGap) || 0);
  const grip = { x: 0, y: 0 };

  function aim(x: number, y: number): Aim {
    const there = page.now?.aim(x, y, id);
    if (there) return there;
    const [all, seen] = [lines!.getBoundingClientRect(), side!.getBoundingClientRect()];
    const place = (y - grip.y - all.top) / step;
    if (x < seen.left || x > seen.right || place < -1.5 || place > lines!.childElementCount + 0.5) return home;
    return { at: "line", place: Math.min(Math.max(0, Math.round(place)), lines!.childElementCount - 1) };
  }

  carries(down.nativeEvent, {
    lifts(x, y) {
      const box = line.getBoundingClientRect();
      [grip.x, grip.y] = [x - box.left, y - box.top];
      [hand.x, hand.y, hand.width] = [box.left, box.top, box.width];
      drag.set({ id, is: "line", aim: home, isLanding: false });
      return true;
    },
    moves(x, y) {
      [hand.x, hand.y] = [x - grip.x, y - grip.y];
      put();
      aims(aim(x, y));
    },
    passes(x, y, time) {
      goesOn(side, x, y, time);
      page.now?.passes(x, time);
      aims(aim(x, y));
    },
    ends(isGivenUp) {
      const to = isGivenUp ? home : (drag.get()?.aim ?? home);
      // Where its head is to be is known while its place there is still empty.
      const head = to.at === "column" ? page.now?.head(id) : undefined;
      drag.set((now) => now && { ...now, aim: to, isLanding: true });
      if (to.at === "line") void moveTo(id, to.place);
      if (to.at === "column") besides(id, to.place);
      const over = () => drag.set(undefined);
      requestAnimationFrame(() => {
        if (head) return land(head.x, head.y, over);
        const box = lines.getBoundingClientRect();
        const place = [...lines.children].findIndex((one) => (one as HTMLElement).dataset["work"] === id);
        land(box.left, box.top + Math.max(0, place) * step, over);
      });
    },
  });
}

/** While a folder is held all of them are folded, and the list stands so much lower that its head stays under the pointer. */
export function carryFolder(down: React.PointerEvent<HTMLElement>, id: string): void {
  const head = down.currentTarget.closest<HTMLElement>(".work-folder-head");
  const [list, side] = [head?.closest<HTMLElement>(".work-list"), head?.closest<HTMLElement>(".side")];
  if (!head || !list || !side || down.pointerType === "touch" || drag.get()) return;
  const step = head.offsetHeight + (Number.parseFloat(getComputedStyle(list).rowGap) || 0);
  const places = () => [...list.querySelectorAll<HTMLElement>(".work-folder")].map((one) => one.dataset["folder"]);
  let grip = 0;
  let lower = 0;
  let count = 0;
  const top = () => list.getBoundingClientRect().top + lower;

  carries(down.nativeEvent, {
    lifts(_, y) {
      count = places().length;
      const [place, box] = [places().indexOf(id), head.getBoundingClientRect()];
      if (place < 0 || count < 2) return false;
      grip = y - box.top;
      lower = Math.max(0, box.top - list.getBoundingClientRect().top - place * step);
      // It doesn't get shorter, or what is in sight would go down with its end.
      list.style.minHeight = `${list.offsetHeight}px`;
      list.style.paddingTop = `${lower}px`;
      [hand.x, hand.y, hand.width] = [box.left, box.top, box.width];
      drag.set({ id, is: "folder", aim: { at: "line", place }, isLanding: false });
      return true;
    },
    moves(_, y) {
      hand.y = y - grip;
      put();
      aims({ at: "line", place: Math.min(Math.max(0, Math.round((hand.y - top()) / step)), count - 1) });
    },
    passes: (x, y, time) => goesOn(side, x, y, time),
    ends(isGivenUp) {
      const place = drag.get()?.aim.place ?? 0;
      if (isGivenUp) drag.set((now) => now && { ...now, aim: home, isLanding: true });
      else {
        drag.set((now) => now && { ...now, isLanding: true });
        void moveFolderTo(id, place);
      }
      requestAnimationFrame(() => {
        land(hand.x, top() + Math.max(0, places().indexOf(id)) * step, () => {
          list.style.paddingTop = "";
          list.style.minHeight = "";
          staysPut(head, side);
          drag.set(undefined);
        });
      });
    },
  });
}

/** The head of a folder stays where it is while everything above it opens. */
function staysPut(head: HTMLElement, side: HTMLElement): void {
  const [at, began, time] = [head.getBoundingClientRect().top, performance.now(), motion("fold").duration];
  const stays = (now: number) => {
    side.scrollTop += head.getBoundingClientRect().top - at;
    if (now - began < time) requestAnimationFrame(stays);
  };
  requestAnimationFrame(stays);
}

/** The column in the hand, kept under it while the others make way and while they go on to the side. */
const column = { seat: null as HTMLElement | null, left: 0 };

export function keepsColumn(): void {
  const { seat } = column;
  const rail = seat?.parentElement;
  if (seat && rail) seat.style.translate = `${column.left - (seat.offsetLeft - rail.scrollLeft)}px`;
}

export function carryColumn(down: React.PointerEvent<HTMLElement>, id: string): void {
  const seat = down.currentTarget.closest<HTMLElement>(".seat");
  const rail = seat?.parentElement;
  if (!seat || !rail || drag.get()) return;
  let grip = 0;
  const edge = Number.parseFloat(getComputedStyle(rail).paddingLeft) || 0;
  const aim = (): Aim => {
    const room = rail.clientWidth - 2 * edge;
    const place = drag.get()?.aim.place ?? 0;
    const laid = Columns.put(standing.get(), id, place);
    return { at: "column", place: Columns.carried(laid, id, column.left + rail.scrollLeft - edge, room) ?? place };
  };
  const follows = (x: number) => {
    column.left = x - rail.getBoundingClientRect().left - grip;
    keepsColumn();
    aims(aim());
  };
  carries(down.nativeEvent, {
    lifts(x) {
      const place = standing.get().indexOf(id);
      if (place < 0) return false;
      grip = x - seat.getBoundingClientRect().left;
      column.seat = seat;
      drag.set({ id, is: "column", aim: { at: "column", place }, isLanding: false });
      return true;
    },
    moves: follows,
    passes(x, _, time) {
      page.now?.passes(x, time);
      follows(x);
    },
    ends(isGivenUp) {
      const place = drag.get()?.aim.place ?? 0;
      column.seat = null;
      const from = seat.getBoundingClientRect().left;
      seat.style.translate = "";
      if (!isGivenUp) moveColumn(id, place);
      drag.set(undefined);
      // It is laid out where it belongs by then, and comes there from the hand.
      queueMicrotask(() => glide(seat, from - seat.getBoundingClientRect().left, 0, "quick"));
    },
  });
}
