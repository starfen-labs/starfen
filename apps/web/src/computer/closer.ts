// How the other computer's screen lies in its frame: as wide as that, closer, or moved along where
// the frame shows less than all of it, as it does over a phone's keyboard.

import { glide } from "../design/glides.ts";

/** How close one can look, and how near to an edge the place may come that one is at. */
const [closest, edge] = [5, 56];

export class Closer {
  readonly #frame: HTMLElement;
  readonly #canvas: HTMLCanvasElement;
  /** How much of the frame is seen, from its top. */
  readonly #tall: () => number;
  #scale = 1;
  #x = 0;
  #y = 0;

  /** The frame cuts off what is outside of it, and a phone's keys lie over its lower part. */
  constructor(frame: HTMLElement, canvas: HTMLCanvasElement, tall: () => number) {
    [this.#frame, this.#canvas, this.#tall] = [frame, canvas, tall];
  }

  /** Whether there is more of it than the frame shows. */
  get isClose(): boolean {
    return this.#scale > 1.01 || this.#canvas.offsetHeight > this.#tall() + 1;
  }

  /** So much closer around a point of the page, which came from so far away. What was there stays there. */
  zoom(by: number, x: number, y: number, dx = 0, dy = 0): void {
    const box = this.#frame.getBoundingClientRect();
    const scale = Math.max(1, Math.min(closest, this.#scale * by));
    const [atX, atY] = [x - box.left, y - box.top];
    this.#x = atX - ((atX - dx - this.#x) / this.#scale) * scale;
    this.#y = atY - ((atY - dy - this.#y) / this.#scale) * scale;
    this.#scale = scale;
    this.#show();
  }

  move(dx: number, dy: number): void {
    this.#x += dx;
    this.#y += dy;
    this.#show();
  }

  /** The place of that screen under a point of this page, in its own pixels. */
  under(x: number, y: number): [x: number, y: number] {
    const box = this.#canvas.getBoundingClientRect();
    const at = (part: number, size: number) => Math.max(0, Math.min(size - 1, Math.floor(part * size)));
    return [at((x - box.left) / box.width, this.#canvas.width), at((y - box.top) / box.height, this.#canvas.height)];
  }

  /** Where a place of that screen is in the frame. */
  over(x: number, y: number): [x: number, y: number] {
    return [this.#x + x * this.grain, this.#y + y * this.grain];
  }

  /** How long one pixel of that screen is here. */
  get grain(): number {
    return (this.#canvas.offsetWidth * this.#scale) / Math.max(1, this.#canvas.width);
  }

  /** Keeps a place of that screen in sight, or brings it to the middle. */
  follows(x: number, y: number, isMiddle = false): void {
    const [atX, atY] = this.over(x, y);
    const away = (at: number, room: number) => {
      const [least, most] = isMiddle ? [room * 0.45, room * 0.45] : [Math.min(edge, room / 4), room - Math.min(edge, room / 4)];
      return Math.max(0, least - at) - Math.max(0, at - most);
    };
    this.move(away(atX, this.#frame.clientWidth), away(atY, this.#tall()));
  }

  /** More or less of it is seen now. What the user is at comes into sight, and the picture glides there. */
  fits([x, y]: readonly [number, number]): void {
    const [wasX, wasY, atY] = [this.#x, this.#y, this.over(x, y)[1]];
    const isOut = atY < edge || atY > this.#tall() - edge;
    if (this.isClose && isOut) this.follows(x, y, true);
    else this.#show();
    // What is added to a picture that is closer is made larger with it.
    glide(this.#canvas, (wasX - this.#x) / this.#scale, (wasY - this.#y) / this.#scale, "arrive");
  }

  /** Shows all of it again. */
  leave(): void {
    [this.#scale, this.#x, this.#y] = [1, 0, 0];
    this.#canvas.style.transform = "";
  }

  #show(): void {
    const [{ clientWidth }, { offsetWidth, offsetHeight }] = [this.#frame, this.#canvas];
    const within = (at: number, room: number, all: number) => Math.min(0, Math.max(Math.min(0, room - all * this.#scale), at));
    [this.#x, this.#y] = [within(this.#x, clientWidth, offsetWidth), within(this.#y, this.#tall(), offsetHeight)];
    this.#canvas.style.transform = this.#scale === 1 && this.#x === 0 && this.#y === 0 ? "" : `translate(${this.#x}px, ${this.#y}px) scale(${this.#scale})`;
  }
}
