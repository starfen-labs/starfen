// Paints what the slider for how hard an agent thinks looks out on, a picture for each one of the
// screen. Some time after the last change it comes to rest, and costs nothing until somebody touches it again.
import { EffortFlight } from "../kit/effort.ts";
import scene from "./flight.glsl?raw";
import { ends, room } from "./window.ts";

export type FlightScene = {
  /** How far the flight is at each level. */
  stages: readonly number[];
  /** Where the light should be, from 0 at the first level to 1 at the last. */
  goal: number;
  /** Whether nothing is set. Then the light hasn't set off, and it is still before dawn. */
  isWaiting: boolean;
  isHeld: boolean;
  isNight: boolean;
  /** Whether the pointer is on it. As long as it is, nothing comes to rest. */
  isOver: boolean;
  /** Whether nothing moves by itself, for whoever wants that. */
  isStill: boolean;
};

const corners = `#version 300 es
in vec2 corner;
out vec2 at01;
void main() {
  at01 = vec2((corner.x + 1.0) / 2.0, (1.0 - corner.y) / 2.0);
  gl_Position = vec4(corner, 0.0, 1.0);
}`;

/** Where everything stands that turns, and the seconds that stars twinkle by, in a picture that is still. */
const still = { turned: 20, seconds: 21 };
/** How long it goes on after the last change. */
const PATIENCE = 12;
/** The names of what the scene is told for each picture. */
const told = ["edges", "window", "place", "moment", "way", "clock", "stops"] as const;

export class Flight {
  private readonly canvas: HTMLCanvasElement;
  private readonly arrives: () => void;
  private readonly gl: WebGL2RenderingContext | null;
  private program: WebGLProgram | null = null;
  private places = {} as Record<(typeof told)[number], WebGLUniformLocation | null>;
  private scene: FlightScene | undefined;
  private flight = new EffortFlight(0);
  private size = { width: 0, height: 0 };
  /** Pixels to a point. Fewer where the chip is too slow for all of them. */
  private scale = 0;
  private isSeen = false;
  private frame = 0;
  private lastAt: number | undefined;
  private restsAt = 0;
  /** How fast what always moves does so: 1, or 0 at rest. */
  private pace = 1;
  /** How much of the time before dawn is still there, from 1 to 0. */
  private early = 0;
  private turned = still.turned;
  private seconds = still.seconds;
  /** How long the last pictures took to come, and how many of them were looked at. */
  private late = { count: 0, time: 0 };

  /** `arrives` is called each time that the light comes to the end. */
  constructor(canvas: HTMLCanvasElement, arrives: () => void) {
    this.canvas = canvas;
    this.arrives = arrives;
    this.gl = canvas.getContext("webgl2", { alpha: true, antialias: false, depth: false, stencil: false });
    if (this.gl) this.begin(this.gl);
  }

  show(next: FlightScene): void {
    const last = this.scene;
    // Other levels, or the first ones: the light is there at once.
    if (next.isStill || next.stages.join() !== last?.stages.join()) [this.flight, this.early] = [new EffortFlight(next.goal), next.isWaiting ? 1 : 0];
    if (next.isStill) [this.turned, this.seconds] = [still.turned, still.seconds];
    this.scene = next;
    this.goOn();
  }

  /** The window is this large, in points. The picture has some room around it. */
  fit(width: number, height: number): void {
    this.size = { width: width + room.left + room.right, height: height + room.top + room.bottom };
    if (this.scale === 0) this.scale = Math.min(2, devicePixelRatio);
    const [wide, tall] = [Math.round(this.size.width * this.scale), Math.round(this.size.height * this.scale)];
    if (width < 1 || height < 1 || (this.canvas.width === wide && this.canvas.height === tall)) return;
    [this.canvas.width, this.canvas.height] = [wide, tall];
    this.gl?.viewport(0, 0, wide, tall);
    // One that was just made larger or smaller is empty until it is painted.
    if (this.lastAt === undefined) this.goOn();
    else this.paint();
  }

  /** Where nobody can see it, there is nobody to paint for. */
  see(isSeen: boolean): void {
    this.isSeen = isSeen;
    this.goOn();
  }

  stop(): void {
    cancelAnimationFrame(this.frame);
    this.isSeen = false;
    // A browser has room for a few of these only. What was painted last is seen until its page has gone.
    setTimeout(() => this.gl?.getExtension("WEBGL_lose_context")?.loseContext(), 400);
  }

  /** Gets ready to paint, beside everything else where the browser can: the scene is long. */
  private begin(gl: WebGL2RenderingContext): void {
    const beside = gl.getExtension("KHR_parallel_shader_compile");
    const program = gl.createProgram();
    for (const [kind, source] of [[gl.VERTEX_SHADER, corners], [gl.FRAGMENT_SHADER, scene]] as const) {
      const shader = gl.createShader(kind)!;
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    }
    gl.linkProgram(program);
    const ready = () => {
      if (gl.isContextLost()) return;
      if (beside && !gl.getProgramParameter(program, beside.COMPLETION_STATUS_KHR)) return void requestAnimationFrame(ready);
      if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return;
      gl.useProgram(program);
      // One triangle that covers the whole picture.
      gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
      const corner = gl.getAttribLocation(program, "corner");
      gl.enableVertexAttribArray(corner);
      gl.vertexAttribPointer(corner, 2, gl.FLOAT, false, 0, 0);
      for (const name of told) this.places[name] = gl.getUniformLocation(program, name);
      this.program = program;
      this.goOn();
    };
    requestAnimationFrame(ready);
  }

  /** Paints from now on, or once if nothing moves. */
  private goOn(): void {
    this.restsAt = performance.now() / 1000 + PATIENCE;
    if (this.frame === 0 && this.isSeen && this.program && this.scene) this.frame = requestAnimationFrame(this.tick);
  }

  private readonly tick = (stamp: number) => {
    this.frame = 0;
    const { scene } = this;
    if (!scene || !this.isSeen) return void (this.lastAt = undefined);
    if (scene.isStill) return this.paint();
    const at = stamp / 1000;
    const waited = this.lastAt === undefined ? 1 / 60 : at - this.lastAt;
    // A screen that shows more than sixty in a second gets every other one.
    if (this.lastAt !== undefined && waited < 1 / 75) return void (this.frame = requestAnimationFrame(this.tick));
    if (this.lastAt !== undefined) this.isTooSlow(waited);
    this.lastAt = at;
    const passed = Math.min(0.05, waited);

    if (this.flight.fly(scene.goal, scene.isHeld, passed)) this.arrives();
    const isAwake = scene.isOver || scene.isHeld || at < this.restsAt;
    this.pace += ((isAwake ? 1 : 0) - this.pace) * (1 - Math.exp(-passed * (isAwake ? 6 : 1.8)));
    this.turned += passed * this.pace * (0.7 + 1.2 * Math.min(1, Math.max(0, this.stage / 4)));
    this.seconds += passed * this.pace;
    this.early += ((scene.isWaiting ? 1 : 0) - this.early) * (1 - Math.exp(-passed * 5));
    this.paint();
    if (isAwake || this.pace >= 0.01 || !this.flight.isThere(scene.goal)) this.frame = requestAnimationFrame(this.tick);
    else [this.pace, this.lastAt] = [0, undefined];
  };

  /** A picture that comes late, time after time, is painted with fewer pixels from then on. */
  private isTooSlow(waited: number): void {
    this.late = { count: this.late.count + 1, time: this.late.time + Math.min(0.1, waited) };
    if (this.late.count < 14) return;
    const each = this.late.time / this.late.count;
    this.late = { count: 0, time: 0 };
    if (each < 0.024 || this.scale <= 0.75) return;
    this.scale = Math.max(0.75, this.scale * 0.72);
    this.fit(this.size.width - room.left - room.right, this.size.height - room.top - room.bottom);
  }

  private get stage(): number {
    const stage = EffortFlight.stage(this.flight.place, this.scene?.stages ?? []);
    return stage + (-2 - stage) * this.early;
  }

  private paint(): void {
    const { gl, program, scene, places, flight, size } = this;
    if (!gl || !program || !scene || size.width < 1) return;
    const stages = scene.stages.slice(0, 7);
    const last = Math.max(1, stages.length - 1);
    const window = { left: room.left, top: room.top, right: size.width - room.right, bottom: size.height - room.bottom };
    const [from, to] = ends(window.right - window.left, window.bottom - window.top);
    const across = (place: number) => window.left + from + (to - from) * place;
    /** Where the flight has come as far as this. All levels are as far from each other, however much is between them. */
    const placeOf = (stage: number) => {
      const next = stages.findIndex((one) => one > stage);
      if (next <= 0) return next === 0 ? 0 : 1;
      const before = stages[next - 1]!;
      return (next - 1 + (stage - before) / (stages[next]! - before)) / last;
    };
    const climbs = across(placeOf(0));
    gl.uniform4f(places.edges, size.width, size.height, 34, 34);
    gl.uniform4f(places.window, window.left, window.top, window.right, window.bottom);
    gl.uniform4f(places.place, 19, this.canvas.width / size.width, across(flight.place), this.stage);
    gl.uniform4f(places.moment, Math.min(3, Math.max(-3, flight.speed)), scene.isNight ? 1 : 0, flight.arrived, this.turned);
    gl.uniform4f(places.way, across(0), across(1), climbs, Math.max(climbs + 1, across(placeOf(1))));
    gl.uniform2f(places.clock, this.seconds, stages.length);
    gl.uniform2fv(places.stops, stages.flatMap((stage, index) => [across(stages.length > 1 ? index / last : 1), stage]));
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    this.canvas.dataset["painted"] = "";
  }
}
