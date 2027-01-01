// The live line to a computer's screen. It is open while someone looks, is opened again when it
// ends by itself, and there is one for each computer, wherever its screen shows.

import { screenOf } from "../api/computers.ts";
import { Incoming, watchScreen, type Bytes, type Cursor, type Paper } from "../kit/remotescreen.ts";
import { store } from "../state/store.ts";
import type { Shape } from "./shape.ts";

/** Whether its picture is there, and how large it is, in its own pixels. */
export type Shown = { isLive: boolean; width: number; height: number };

const near = ["127.0.0.1", "localhost", "[::1]"];
/** How long until it is tried again, at first and at most, and how long nobody has to look for it to close. */
const pause = { first: 1500, most: 12_000, close: 400, hidden: 20_000 };
/** A screen that got another size blinks while its windows find their places: how long it has to be still, and at most. */
const settles = { still: 80, most: 400 };

/** A picture of what a canvas shows now, for the frame that it leaves. */
export function still(canvas: HTMLCanvasElement): HTMLCanvasElement {
  const last = document.createElement("canvas");
  [last.width, last.height, last.className, last.style.transform] = [canvas.width, canvas.height, "still", canvas.style.transform];
  last.getContext("2d", { alpha: false })?.drawImage(canvas, 0, 0);
  return last;
}

/** A sheet of paper on a canvas. What comes is drawn beside, and shows as soon as an update is whole. */
function paperOn(canvas: HTMLCanvasElement): { paper: Paper; show: () => void; isOther: () => boolean } {
  const beside = document.createElement("canvas");
  const [front, back] = [canvas.getContext("2d", { alpha: false }), beside.getContext("2d", { alpha: false })];
  if (!front || !back) throw new Error("This browser can’t draw.");
  return {
    isOther: () => canvas.width !== beside.width || canvas.height !== beside.height,
    show() {
      const { width, height } = beside;
      if (canvas.width !== width || canvas.height !== height) [canvas.width, canvas.height] = [width, height];
      front.drawImage(beside, 0, 0);
    },
    paper: {
      size: (width, height) => void ([beside.width, beside.height] = [width, height]),
      pixels: (all, x, y, width, height) => back.putImageData(new ImageData(all, width, height), x, y),
      fill(color, x, y, width, height) {
        back.fillStyle = `rgb(${color.join()})`;
        back.fillRect(x, y, width, height);
      },
      move: (fromX, fromY, x, y, width, height) => back.drawImage(beside, fromX, fromY, width, height, x, y, width, height),
      async photo(jpeg, x, y) {
        const picture = await createImageBitmap(new Blob([jpeg], { type: "image/jpeg" }));
        back.drawImage(picture, x, y);
        picture.close();
      },
    },
  };
}

/** The other computer's pointer as a picture, and the pixel of it that points. */
export type Pointer = { picture: string; x: number; y: number; width: number; height: number };

function pointerOf({ x, y, width, height, pixels }: Cursor): Pointer | undefined {
  if (width === 0 || height === 0) return undefined;
  const canvas = document.createElement("canvas");
  [canvas.width, canvas.height] = [width, height];
  canvas.getContext("2d")?.putImageData(new ImageData(pixels, width, height), 0, 0);
  return { picture: canvas.toDataURL(), x, y, width, height };
}

export class Line {
  readonly id: string;
  readonly canvas = document.createElement("canvas");
  readonly shown = store<Shown>({ isLive: false, width: 1280, height: 800 });
  readonly pointer = store<Pointer | undefined>(undefined);
  /** Told what was copied there. Who has the pointer wants it, and nobody else. */
  onCopied: ((text: string) => void) | undefined;
  #socket: WebSocket | undefined;
  #lookers = 0;
  /** Counts the lines that were opened: what an earlier one still says is not of this one. */
  #round = 0;
  #pause = pause.first;
  #timer: ReturnType<typeof setTimeout> | undefined;
  /** The shape that the screen should have, and the one that this line asked for last. */
  #wish = "null";
  #asked = "null";
  /** Everything goes there in the order in which the user did it. */
  #before: Promise<unknown> = Promise.resolve();

  constructor(id: string) {
    this.id = id;
    [this.canvas.width, this.canvas.height] = [1280, 800];
    document.addEventListener("visibilitychange", () => this.#keep(document.hidden ? pause.hidden : 0));
  }

  /** Keeps it open until the returned function is called, and a moment longer: another view may go on with it. */
  look(): () => void {
    this.#lookers += 1;
    this.#keep(0);
    return () => {
      this.#lookers -= 1;
      this.#keep(pause.close);
    };
  }

  /** Has the screen in this shape for as long as the line is open, or until the user's turn is over. */
  wishes(shape: Shape | undefined): void {
    this.#wish = JSON.stringify(shape ?? null);
    this.#asks();
  }

  #asks(): void {
    if (this.#wish === this.#asked || !this.shown.get().isLive || this.#socket?.readyState !== WebSocket.OPEN) return;
    this.#socket.send((this.#asked = this.#wish));
  }

  /** Sends what the user did, after all that they did before. */
  send(bytes: Bytes): void {
    void this.after(() => this.#socket?.readyState === WebSocket.OPEN && this.#socket.send(bytes));
  }

  after(then: () => unknown): Promise<unknown> {
    return (this.#before = this.#before.then(then, then));
  }

  /** Opens or closes it, as it should be by then. */
  #keep(wait: number): void {
    clearTimeout(this.#timer);
    this.#timer = setTimeout(() => {
      const isWanted = this.#lookers > 0 && !document.hidden;
      if (isWanted && !this.#socket) void this.#open();
      else if (!isWanted) this.#close();
    }, wait);
  }

  #close(): void {
    this.#round += 1;
    this.#socket?.close();
    this.#socket = undefined;
    this.#pause = pause.first;
    this.shown.set((now) => ({ ...now, isLive: false }));
  }

  async #open(): Promise<void> {
    const round = ++this.#round;
    const socket = await screenOf(this.id).catch(() => undefined);
    if (round !== this.#round) return socket?.close();
    if (!socket) return this.#again();
    [this.#socket, this.#asked] = [socket, "null"];
    const from = new Incoming();
    socket.onmessage = ({ data }: MessageEvent<ArrayBuffer>) => from.push(new Uint8Array(data));
    socket.onclose = () => from.end();
    const { paper, show, isOther } = paperOn(this.canvas);
    const shows = () => {
      if (round !== this.#round) return;
      show();
      const [{ isLive, width, height }, { canvas }] = [this.shown.get(), this];
      if (!isLive || width !== canvas.width || height !== canvas.height) this.shown.set({ isLive: true, width: canvas.width, height: canvas.height });
      this.#asks();
    };
    // What was there last stays until the new one is still.
    let [waits, end]: [ReturnType<typeof setTimeout> | undefined, number] = [undefined, 0];
    await watchScreen({
      from,
      paper,
      isNear: near.includes(location.hostname),
      send: (bytes) => socket.readyState === WebSocket.OPEN && socket.send(bytes),
      // A page that nobody looks at draws nothing, and asks for nothing more.
      rest: (then) => requestAnimationFrame(then),
      onPainted: () => {
        this.#pause = pause.first;
        clearTimeout(waits);
        if (!isOther() || !this.shown.get().isLive) return (end = 0), shows();
        end ||= performance.now() + settles.most;
        waits = setTimeout(() => ((end = 0), shows()), Math.min(settles.still, Math.max(0, end - performance.now())));
      },
      onCursor: (cursor) => {
        if (round !== this.#round) return;
        const pointer = pointerOf(cursor);
        this.pointer.set(pointer);
        this.canvas.style.setProperty("--pointer", pointer ? `url(${pointer.picture}) ${pointer.x} ${pointer.y}, default` : "none");
      },
      onCopied: (text) => this.onCopied?.(text),
    }).catch(() => undefined);
    socket.close();
    if (round !== this.#round) return;
    this.#socket = undefined;
    this.shown.set((now) => ({ ...now, isLive: false }));
    this.#again();
  }

  /** One that never came is asked for less and less often: a screen that just came on isn't there at once. */
  #again(): void {
    this.#keep(this.#pause);
    this.#pause = Math.min(this.#pause * 1.6, pause.most);
  }
}

const lines = new Map<string, Line>();

export function lineTo(id: string): Line {
  let line = lines.get(id);
  if (!line) lines.set(id, (line = new Line(id)));
  return line;
}
