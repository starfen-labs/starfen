// A finger that rests on something asks what can be done with it, as the right button of a mouse does.
import { knock } from "./knocks.ts";

type Spot = { clientX: number; clientY: number };

export function holds(down: PointerEvent, then: (spot: Spot) => void): void {
  if (down.pointerType !== "touch" || !down.isPrimary) return;
  const stop = new AbortController();
  const how = { signal: stop.signal, capture: true };
  const timer = setTimeout(() => {
    stop.abort();
    knock();
    // Lifting the finger isn't a press then.
    const click = (event: Event) => (event.preventDefault(), event.stopPropagation());
    addEventListener("click", click, { capture: true, once: true });
    addEventListener("pointerup", () => setTimeout(() => removeEventListener("click", click, { capture: true }), 60), { once: true });
    then({ clientX: down.clientX, clientY: down.clientY });
  }, 450);
  const over = () => (clearTimeout(timer), stop.abort());
  addEventListener("pointermove", (event) => Math.hypot(event.clientX - down.clientX, event.clientY - down.clientY) > 9 && over(), how);
  for (const end of ["pointerup", "pointercancel", "contextmenu"]) addEventListener(end, over, how);
}
