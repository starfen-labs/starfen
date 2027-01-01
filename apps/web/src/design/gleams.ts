// Glass answers to a hand: light goes on in it where it is pressed, and runs along its edge where the
// pointer is near. The style sheet draws that at `--light-x` and `--light-y`.

function lit(event: PointerEvent): void {
  const glass = event.target instanceof Element && event.target.closest<HTMLElement>(".glass");
  if (!glass) return;
  const { left, top } = glass.getBoundingClientRect();
  glass.style.setProperty("--light-x", `${Math.round(event.clientX - left)}px`);
  glass.style.setProperty("--light-y", `${Math.round(event.clientY - top)}px`);
}

export function gleam(): void {
  addEventListener("pointerdown", lit, { capture: true, passive: true });
  let last: PointerEvent | undefined;
  addEventListener("pointermove", (event) => {
    if (event.pointerType !== "mouse" || event.buttons > 0) return;
    if (!last) requestAnimationFrame(() => (last && lit(last), (last = undefined)));
    last = event;
  }, { passive: true });
}
