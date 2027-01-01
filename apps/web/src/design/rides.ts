// What stands over a phone's keyboard glides up and down with it. The page is laid out for that at once,
// and only the picture follows. Such a part has `data-rides`.
import { keys, scroller } from "../platform/viewport.ts";
import { glide } from "./glides.ts";

const top = (part: HTMLElement) => part.getBoundingClientRect().top;

/** Brings the field that has the keys into sight, by moving what it is scrolled in and never the page. */
function shows(field: Element | null): void {
  const box = scroller(field?.parentElement ?? null);
  if (!field || !box) return;
  const [it, room] = [field.getBoundingClientRect(), box.getBoundingClientRect()];
  const low = Math.min(room.bottom, innerHeight - keys.get()) - 20;
  if (it.bottom > low) box.scrollBy({ top: Math.max(0, Math.min(it.bottom - low, it.top - room.top - 20)), behavior: "smooth" });
}

export function ride(): void {
  const root = document.documentElement;
  keys.subscribe(() => {
    const now = keys.get();
    const parts = [...document.querySelectorAll<HTMLElement>("[data-rides]")].filter((part) => part.checkVisibility({ visibilityProperty: true }));
    const stood = parts.map(top);
    root.style.setProperty("--keys", `${now > 0 ? now + 8 : 0}px`);
    root.dataset["keys"] = now > 0 ? "up" : "down";
    const ways = parts.map((part, index) => (stood[index] ?? 0) - top(part));
    parts.forEach((part, index) => void glide(part, 0, ways[index] ?? 0, "arrive"));
    if (now > 0) shows(document.activeElement);
  });
}
