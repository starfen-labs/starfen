// The lit piece of a switch is a drop under a finger: it comes to where that presses, goes along with it
// over the neighbours, and settles on the one where it is let go.
import { knock } from "../platform/knocks.ts";

const chosen = "[aria-current=page], [aria-pressed=true]";

export function slides(down: PointerEvent, part: HTMLElement, choose: (to: number) => void): void {
  const all = [...part.querySelectorAll<HTMLElement>(":scope > :is(a, button)")];
  const at = all.findIndex((one) => one.matches(chosen));
  if (down.pointerType !== "touch" || !down.isPrimary || at < 0) return;
  const { left, width } = part.getBoundingClientRect();
  const stop = new AbortController();
  let [isHeld, over] = [false, at];

  const goes = (to: number) => {
    const from = Number(part.style.getPropertyValue("--at"));
    if (Math.abs(to - from) > 0.01) part.dataset["toward"] = to < from ? "left" : "right";
    part.style.setProperty("--at", String(to));
    const next = Math.round(to);
    if (next !== over) knock();
    over = next;
    all.forEach((one, index) => one.toggleAttribute("data-under", index === over));
  };
  const place = (x: number) => Math.min(all.length - 1, Math.max(0, ((x - left) / width) * all.length - 0.5));
  const lets = (to: number) => {
    stop.abort();
    goes(to);
    delete part.dataset["held"];
    all.forEach((one) => one.removeAttribute("data-under"));
    if (isHeld) {
      // Lifting the finger isn't a press then.
      const click = (event: Event) => (event.preventDefault(), event.stopPropagation());
      addEventListener("click", click, { capture: true, once: true });
      setTimeout(() => removeEventListener("click", click, { capture: true }), 60);
      if (to !== at) choose(to);
    }
    // It lies on what is chosen, whatever came of the press.
    setTimeout(() => {
      const now = all.findIndex((one) => one.matches(chosen));
      if (part.dataset["held"] === undefined && now >= 0) part.style.setProperty("--at", String(now));
    }, 200);
  };
  const hears = (kind: "pointermove" | "pointerup" | "pointercancel", does: (event: PointerEvent) => void) =>
    addEventListener(kind, (event) => event.pointerId === down.pointerId && does(event), { signal: stop.signal });

  part.dataset["held"] = "";
  goes(Math.round(place(down.clientX)));
  hears("pointermove", (event) => {
    if (!isHeld && Math.abs(event.clientX - down.clientX) < 6) return;
    isHeld = true;
    goes(place(event.clientX));
  });
  hears("pointerup", () => lets(over));
  hears("pointercancel", () => lets(at));
}
