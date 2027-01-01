// The whole screen of this device for one thing. A phone is turned on its side for it, and Escape
// stays a key for what fills it. Each of these is only there in some browsers.

type Lockable = { lock?: (what: never) => Promise<void>; unlock?: () => void };

const keyboard = () => (navigator as { keyboard?: Lockable }).keyboard;
const turning = () => (screen as { orientation?: Lockable }).orientation;

/** Fills the screen with it, and tells when the user went back. The returned function lets go of it. */
export function fillScreen(it: HTMLElement, onLeft: () => void): () => void {
  if (!document.fullscreenEnabled) return () => undefined;
  let isThere = false;
  const heard = () => {
    if (document.fullscreenElement === it) {
      isThere = true;
      keyboard()?.lock?.(["Escape"] as never)?.catch(() => undefined);
      turning()?.lock?.("landscape" as never)?.catch(() => undefined);
    } else if (isThere) onLeft();
  };
  document.addEventListener("fullscreenchange", heard);
  it.requestFullscreen({ navigationUI: "hide" }).catch(() => undefined);
  return () => {
    document.removeEventListener("fullscreenchange", heard);
    if (isThere) leaveScreen();
  };
}

export function leaveScreen(): void {
  if (!document.fullscreenElement) return;
  keyboard()?.unlock?.();
  turning()?.unlock?.();
  document.exitFullscreen().catch(() => undefined);
}
