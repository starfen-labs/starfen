// What the user does on the other computer's screen while the pointer is theirs, as VNC takes it. Fingers are at the
// thing itself, or this screen is a trackpad for a pointer. Text that no key writes goes there as text.

import { Keysym } from "../kit/keysyms.ts";
import { Said } from "../kit/remotescreen.ts";
import { isApple, pressed } from "../platform/keys.ts";
import { knock } from "../platform/knocks.ts";
import { write } from "../state/computer.ts";
import { kept } from "../state/kept.ts";
import type { Closer } from "./closer.ts";
import type { Line } from "./line.ts";
import { Touches, type Deeds } from "./touches.ts";

/** The key that gives the computer back. All others go to the other computer. */
export const backKey = "mod+.";

/** How far a page rolls with one notch of a wheel, and how much farther than a finger. */
const [notch, faster] = [53, 1.4];

/** Whether fingers move a pointer here, as they do on a trackpad. */
export const isPad = kept("trackpad", false);

/** A key that goes with others: not at all, with the next one, or until it is pressed again. */
export type Held = "no" | "next" | "stays";
type With = "control" | "alt";
export type Helds = Record<With, Held>;

export type Hands = {
  /** Presses one key there and lets it go, such as one that a phone has none for. */
  tap(keysym: number): void;
  /** Control and Alt go with the next key or click, then with all of them, and then with none. */
  hold(key: With): void;
  /** Puts in what was copied on this device. */
  paste(): void;
  /** The frame has another size, or the keyboard lies over a part of it. */
  fits(): void;
  stop(): void;
};

type Around = {
  /** What the screen lies in. */
  frame: HTMLElement;
  closer: Closer;
  line: Line;
};

/** What the page shows of the hands: the field that takes the keys, the pointer, and a ring where a finger is felt. */
type Seen = { keys: HTMLTextAreaElement; pointer: HTMLElement; ring: HTMLElement; onHeld: (now: Helds) => void };

const later = (then: () => void, time: number) => {
  const timer = setTimeout(then, time);
  return () => clearTimeout(timer);
};

function listens(signal: AbortSignal) {
  return <K extends keyof HTMLElementEventMap>(to: HTMLElement, name: K, heard: (event: HTMLElementEventMap[K]) => void) => to.addEventListener(name, heard, { signal, passive: false });
}

/** Fingers on the screen, whoever's turn it is. */
function fingers(canvas: HTMLElement, signal: AbortSignal, deeds: Deeds): Touches {
  const touches = new Touches(deeds, later);
  const listen = listens(signal);
  const isFinger = ({ pointerType }: PointerEvent) => pointerType === "touch";
  listen(canvas, "pointerdown", (event) => isFinger(event) && (canvas.setPointerCapture(event.pointerId), touches.down(event.pointerId, event.clientX, event.clientY, event.timeStamp)));
  listen(canvas, "pointermove", (event) => isFinger(event) && touches.move(event.pointerId, event.clientX, event.clientY, event.timeStamp));
  listen(canvas, "pointerup", (event) => isFinger(event) && touches.up(event.pointerId, event.timeStamp));
  listen(canvas, "pointercancel", (event) => isFinger(event) && touches.cancel());
  signal.addEventListener("abort", () => touches.cancel());
  return touches;
}

/** Looks on while it is the agent's turn: closer with two fingers, and a click asks for the turn. */
export function watches({ frame, closer, line }: Around, onClick: () => void): () => void {
  const { canvas } = line;
  const stop = new AbortController();
  const listen = listens(stop.signal);
  const nothing = () => undefined;
  const move: Deeds["roll"] = (_x, _y, dx, dy) => closer.move(dx, dy);
  fingers(canvas, stop.signal, { click: onClick, hold: nothing, pull: nothing, drop: nothing, roll: move, fling: nothing, rests: nothing, zoom: (...how) => closer.zoom(...how) });
  listen(canvas, "click", (event) => event.pointerType !== "touch" && onClick());
  listen(frame, "wheel", (event) => {
    if (event.ctrlKey) closer.zoom(Math.exp(-event.deltaY / 120), event.clientX, event.clientY);
    else if (closer.isClose) closer.move(-event.deltaX, -event.deltaY);
    else return;
    event.preventDefault();
  });
  return () => stop.abort();
}

export function hands({ frame, closer, line }: Around, { keys, pointer, ring, onHeld }: Seen): Hands {
  const { canvas } = line;
  const stop = new AbortController();
  const listen = listens(stop.signal);
  const down = new Map<string, number>();
  const held: Helds = { control: "no", alt: "no" };
  let flying = 0;
  /** Where the user is on that screen, which may get another size: the last click, or the pointer. */
  let at: [x: number, y: number] = [canvas.width / 2, canvas.height / 2];
  let size: [width: number, height: number] = [canvas.width, canvas.height];

  const key = (keysym: number, isDown: boolean) => line.send(Said.key(keysym, isDown));
  function letGo(): void {
    for (const keysym of down.values()) key(keysym, false);
    down.clear();
  }
  function tap(keysym: number): void {
    key(keysym, true);
    key(keysym, false);
  }
  function chord(other: number, keysym: number): void {
    key(other, true);
    tap(keysym);
    key(other, false);
  }
  /** Does it with the keys that are held for it. */
  function goesWith(does: () => void): void {
    const all = (["control", "alt"] as const).filter((one) => held[one] !== "no");
    for (const one of all) key(Keysym[one], true);
    does();
    for (const one of all) key(Keysym[one], false);
    if (!all.some((one) => held[one] === "next")) return;
    for (const one of all) if (held[one] === "next") held[one] = "no";
    onHeld({ ...held });
  }
  const isHeld = () => held.control !== "no" || held.alt !== "no";
  /** Plain letters are keys. All else is written there by the server, after what was done before. */
  function type(text: string): void {
    letGo();
    if (!/^[ -~\n]{1,200}$/.test(text)) return text === "" ? undefined : void line.after(() => write(line.id, text));
    for (const letter of text) {
      const keysym = Keysym.of(letter === "\n" ? "Enter" : letter);
      if (keysym !== undefined) goesWith(() => tap(keysym));
    }
  }

  /** Points at a place of that screen, in its own pixels. */
  function point(to: [x: number, y: number], buttons = 0): void {
    at = to;
    line.send(Said.pointer(...at, buttons));
  }
  // Here the second button is the right one. There it is the middle one.
  const pressedOf = ({ buttons }: MouseEvent) => (buttons & 1) | ((buttons & 4) >> 1) | ((buttons & 2) << 1);

  const rolled = { x: 0, y: 0 };
  function roll(to: [number, number], dx: number, dy: number, buttons = 0): void {
    for (const [way, by, back, on] of [["y", dy, 8, 16], ["x", dx, 32, 64]] as const) {
      rolled[way] += by;
      for (; Math.abs(rolled[way]) >= notch; rolled[way] -= Math.sign(rolled[way]) * notch) {
        point(to, buttons | (rolled[way] < 0 ? back : on));
        point(to, buttons);
      }
    }
  }

  /** The pointer is drawn where it is, and the keys go in there, with the window of an input method. */
  function shows(): void {
    const [x, y] = closer.over(...at);
    pointer.style.translate = ring.style.translate = `${x}px ${y}px`;
    pointer.style.setProperty("--grain", String(closer.grain));
    keys.style.translate = `${Math.max(0, x)}px ${Math.max(0, Math.min(frame.clientHeight - 28, y))}px`;
  }

  /** Something is felt where a finger is, or where the pointer is that it moves. */
  function feels(what: "tap" | "rest" | ""): void {
    shows();
    delete ring.dataset["feels"];
    // The same again is only shown anew if it was gone in between.
    if (what) void ring.offsetWidth, (ring.dataset["feels"] = what);
  }

  /** The pointer goes as far as a finger that takes its time, and farther than one that hurries. */
  let moved = 0;
  function slide(dx: number, dy: number, buttons = 0): void {
    const now = performance.now();
    const speed = Math.hypot(dx, dy) / Math.max(8, Math.min(50, now - moved));
    moved = now;
    const far = (1 + Math.min(1.4, Math.max(0, speed - 0.2) * 0.9)) / closer.grain;
    const within = (to: number, size: number) => Math.max(0, Math.min(size - 1, to));
    at = [within(at[0] + dx * far, canvas.width), within(at[1] + dy * far, canvas.height)];
    line.send(Said.pointer(...at, buttons));
    closer.follows(...at);
    shows();
  }

  /** What a finger is at: the thing under it, or the pointer wherever that is. */
  const under = (x: number, y: number) => (isPad.get() ? at : closer.under(x, y));
  const touches = fingers(canvas, stop.signal, {
    click(x, y, isRight) {
      point(under(x, y));
      goesWith(() => (point(at, isRight ? 4 : 1), point(at)));
      feels("tap");
    },
    hold: (x, y) => point(under(x, y), 1),
    pull: (x, y, dx, dy) => (isPad.get() ? slide(dx, dy, 1) : (point(closer.under(x, y), 1), shows())),
    drop: () => (point(at), feels("")),
    // The page there goes with the finger, as every page does that is touched. Two fingers move what is closer.
    roll(x, y, dx, dy, count) {
      if (count === 1 && isPad.get()) slide(dx, dy);
      else if (count === 2 && !isPad.get() && closer.isClose) closer.move(dx, dy), shows();
      else roll(under(x, y), -dx * faster, -dy * faster);
    },
    fling(x, y, vx, vy, count) {
      const goes = isPad.get() ? count === 2 : count === 1 || !closer.isClose;
      if (!goes || Math.hypot(vx, vy) < 250) return;
      const to = under(x, y);
      let last = performance.now();
      const on = (now: number) => {
        const passed = Math.min(50, now - last) / 1000;
        last = now;
        roll(to, -vx * passed * faster, -vy * passed * faster);
        const slower = 0.045 ** passed;
        [vx, vy] = [vx * slower, vy * slower];
        if (Math.hypot(vx, vy) > 40) flying = requestAnimationFrame(on);
      };
      flying = requestAnimationFrame(on);
    },
    zoom: (...how) => (closer.zoom(...how), shows()),
    rests(x, y) {
      at = under(x, y);
      feels("rest");
      knock(0.2);
    },
  });
  const turns = () => {
    touches.isPad = isPad.get();
    shows();
  };
  stop.signal.addEventListener("abort", isPad.subscribe(turns));
  turns();

  listen(canvas, "pointerdown", (event) => {
    event.preventDefault();
    cancelAnimationFrame(flying);
    if (event.pointerType === "touch") return;
    canvas.setPointerCapture(event.pointerId);
    point(closer.under(event.clientX, event.clientY), pressedOf(event));
    shows();
    keys.focus({ preventScroll: true });
  });
  for (const name of ["pointermove", "pointerup", "pointercancel"] as const) {
    listen(canvas, name, (event) => event.pointerType !== "touch" && point(closer.under(event.clientX, event.clientY), name === "pointercancel" ? 0 : pressedOf(event)));
  }
  listen(canvas, "contextmenu", (event) => event.preventDefault());
  listen(frame, "wheel", (event) => {
    event.preventDefault();
    // Two fingers that go apart on a trackpad come as a wheel with Control held.
    if (event.ctrlKey && !down.size) return closer.zoom(Math.exp(-event.deltaY / 120), event.clientX, event.clientY);
    const far = event.deltaMode === 0 ? 1 : 18;
    roll(closer.under(event.clientX, event.clientY), event.deltaX * far, event.deltaY * far, pressedOf(event));
  });

  listen(keys, "keydown", (event) => {
    // This key is the page's own. While an input method is at it, every key belongs to that.
    if (pressed(event, backKey)) return;
    event.stopPropagation();
    if (event.isComposing || event.keyCode === 229) return;
    if ((isApple ? event.metaKey : event.ctrlKey) && event.key.toLowerCase() === "v") return; // It comes as text.
    const keysym = Keysym.of(event.key, event);
    if (keysym === undefined) return;
    event.preventDefault();
    if (event.key === "Meta" || (isApple && event.key === "Alt")) return;
    // A Mac doesn't tell when a key comes up that was pressed with ⌘. There, ⌘ is what Control is elsewhere.
    if (event.metaKey) return chord(Keysym.control, keysym);
    if (isHeld()) return goesWith(() => tap(keysym));
    if (isApple && event.altKey && event.key.length > 1) return chord(Keysym.alt, keysym);
    down.set(event.code, keysym);
    key(keysym, true);
  });
  listen(keys, "keyup", (event) => {
    event.stopPropagation();
    const keysym = down.get(event.code);
    if (keysym === undefined) return;
    key(keysym, false);
    down.delete(event.code);
  });

  const puts = (text: string) => text !== "" && void line.after(() => write(line.id, text));
  const take = () => {
    type(keys.value);
    keys.value = "";
  };
  // A phone's keys come only as what they write, and the one for deleting only as this.
  listen(keys, "beforeinput", (event) => event.inputType === "deleteContentBackward" && keys.value === "" && tap(Keysym.of("Backspace") ?? 0));
  listen(keys, "input", (event) => (event as InputEvent).isComposing || take());
  listen(keys, "compositionstart", () => (keys.dataset["composing"] = ""));
  listen(keys, "compositionend", () => {
    delete keys.dataset["composing"];
    take();
  });
  listen(keys, "paste", (event) => {
    event.preventDefault();
    puts(event.clipboardData?.getData("text/plain") ?? "");
  });
  listen(keys, "blur", letGo);

  return {
    tap: (keysym) => goesWith(() => tap(keysym)),
    hold(one) {
      held[one] = held[one] === "no" ? "next" : held[one] === "next" ? "stays" : "no";
      onHeld({ ...held });
    },
    paste: () => void navigator.clipboard.readText().then(puts, () => undefined),
    fits() {
      at = [(at[0] / size[0]) * canvas.width, (at[1] / size[1]) * canvas.height];
      size = [canvas.width, canvas.height];
      closer.fits(at);
      shows();
    },
    stop() {
      letGo();
      cancelAnimationFrame(flying);
      stop.abort();
    },
  };
}
