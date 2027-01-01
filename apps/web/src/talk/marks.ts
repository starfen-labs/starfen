// Brings a line that was looked for into the middle of its talk, and marks the words in it until
// the next press. The marks are the browser's own, so nothing of the text is touched.
import { pattern } from "../app/find.ts";
import type { Sought } from "../state/sought.ts";

const canMark = typeof Highlight === "function" && typeof CSS !== "undefined" && "highlights" in CSS;

function found(line: Element, words: string): Range[] {
  const wanted = pattern(words);
  const texts = document.createTreeWalker(line, NodeFilter.SHOW_TEXT);
  const all: Range[] = [];
  while (wanted && texts.nextNode()) {
    const text = texts.currentNode as Text;
    for (const match of text.data.matchAll(wanted)) {
      const range = new Range();
      range.setStart(text, match.index);
      range.setEnd(text, match.index + match[0].length);
      all.push(range);
    }
  }
  return all;
}

/** Gives back whether the line stands there. */
export function showsLine(box: HTMLElement, { item, words }: Sought): boolean {
  const line = box.querySelector<HTMLElement>(`[data-line="${CSS.escape(item)}"]`);
  if (!line) return false;
  const marks = found(line.querySelector(".bubble") ?? line, words);
  const away = () => {
    const [at, room] = [(marks[0] ?? line).getBoundingClientRect(), box.getBoundingClientRect()];
    return at.top + at.height / 2 - (room.top + room.height / 2);
  };
  box.scrollTop += away();
  // In a part that unfolds just now, it moves on until that is open.
  const folds = line.closest(".folds")?.getAnimations() ?? [];
  if (folds.length > 0) void Promise.allSettled(folds.map((one) => one.finished)).then(() => box.scrollBy({ top: away(), behavior: "smooth" }));

  line.dataset["sought"] = "";
  line.addEventListener("animationend", () => delete line.dataset["sought"], { once: true });
  if (canMark && marks.length > 0) {
    CSS.highlights.set("sought", new Highlight(...marks));
    const pressed = new AbortController();
    const clear = () => (pressed.abort(), CSS.highlights.delete("sought"));
    for (const press of ["pointerdown", "keydown"]) addEventListener(press, clear, { capture: true, signal: pressed.signal });
  }
  return true;
}
