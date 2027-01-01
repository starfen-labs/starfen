// A sheet at the bottom of a phone goes along with the finger that pulls it down. It closes if it is
// thrown, or let go when much of it is gone, and springs back else.
import { knock } from "./knocks.ts";

const phone = "(width < 640px)";

/** How much of it has to be gone for it to close. */
const enough = 0.4;

/** What a finger moves by itself, or draws on. */
const own = "input[type=range], [role=slider], select, canvas";

/** Whether something between a touch and the sheet is scrolled down: then the finger moves that up again. */
function isScrolled(from: Element | null, sheet: HTMLElement): boolean {
  for (let at = from; at && at !== sheet.parentElement; at = at.parentElement) if (at.scrollTop > 0) return true;
  return false;
}

export function pulls(sheet: HTMLElement, stage: HTMLElement, onClose: () => void): () => void {
  const stop = new AbortController();
  const how = { signal: stop.signal, passive: false };
  let begun: { x: number; y: number; at: number } | undefined;
  let [isHeld, isFar] = [false, false];
  /** The last places of the finger, which tell how fast it was. */
  let track: { y: number; time: number }[] = [];

  /** Where its lower edge is while it rests: it floats a little way off the screen's. */
  const rests = () => innerHeight - (Number.parseFloat(getComputedStyle(sheet).marginBottom) || 0);
  const put = (by: number) => {
    sheet.style.translate = by > 0 ? `0 ${by}px` : "";
    stage.style.setProperty("--pulled", String(Math.min(1, by / sheet.offsetHeight)));
  };
  const lets = () => {
    [begun, isHeld, isFar, track] = [undefined, false, false, []];
    delete stage.dataset["pulled"];
  };

  sheet.addEventListener("touchstart", (event) => {
    const [finger] = event.touches;
    const from = event.target as Element | null;
    // The search hangs under the top of the window, and doesn't go down.
    const isLow = matchMedia(phone).matches && sheet.getBoundingClientRect().bottom >= rests() - 1;
    if (isHeld || !finger || event.touches.length > 1 || !isLow || from?.closest(own) || isScrolled(from, sheet)) return void (begun = undefined);
    begun = { x: finger.clientX, y: finger.clientY, at: 0 };
  }, how);

  sheet.addEventListener("touchmove", (event) => {
    const [finger] = event.touches;
    if (!begun || !finger || event.touches.length > 1) return;
    const [x, y] = [finger.clientX - begun.x, finger.clientY - begun.y];
    if (!isHeld) {
      if (Math.hypot(x, y) < 4) return;
      // Up, or to a side: that is for what is in the sheet.
      if (y <= Math.abs(x) || !event.cancelable) return void (begun = undefined);
      isHeld = true;
      // It may still be on its way up. From there on it is the finger's.
      begun.at = sheet.getBoundingClientRect().bottom - rests();
      begun.y = finger.clientY;
      for (const motion of sheet.getAnimations()) motion.cancel();
      stage.dataset["pulled"] = "";
    }
    event.preventDefault();
    track = [...track.slice(-5), { y: finger.clientY, time: event.timeStamp }];
    const by = Math.max(0, begun.at + finger.clientY - begun.y);
    // It is felt where letting go begins to close it, and where it no longer does.
    if (isFar !== (isFar = by > enough * sheet.offsetHeight)) knock(isFar ? 0.3 : 0);
    put(by);
  }, how);

  const ends = (event: TouchEvent) => {
    if (!begun || !isHeld) return lets();
    const [first, last] = [track[0], track.at(-1)];
    const speed = first && last && last.time > first.time && event.timeStamp - last.time < 80 ? (last.y - first.y) / (last.time - first.time) : 0;
    const by = Number.parseFloat(stage.style.getPropertyValue("--pulled")) || 0;
    lets();
    if (event.type === "touchend" && (speed > 0.45 || (by > enough && speed > -0.2))) onClose();
    // It is still there if it wasn't to be closed: then it springs back.
    requestAnimationFrame(() => stage.contains(sheet) && put(0));
  };
  sheet.addEventListener("touchend", ends, how);
  sheet.addEventListener("touchcancel", ends, how);
  return () => stop.abort();
}
