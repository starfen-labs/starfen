// The aurora: curtains of light behind everything, painted on the graphics chip. The curtains are
// the Mac app's, line for line, so both skies are the same sky.
import { onBeat } from "../platform/beat.ts";
import { parts, type Band } from "./lights.ts";

const corners = `
attribute vec2 corner;
varying vec2 at01;
void main() {
  at01 = vec2((corner.x + 1.0) / 2.0, (1.0 - corner.y) / 2.0);
  gl_Position = vec4(corner, 0.0, 1.0);
}`;

// Each band is a row of rays that hang from a line that waves: thin light above, the bright hem
// below. All of it is a little soft, and deeper in colour. The room it is drawn in is 300 wide.
const curtains = `
precision highp float;
uniform vec3 low[4];
uniform vec3 high[4];
uniform vec2 place[4];
uniform vec2 size;
uniform float time;
uniform float strength;
varying vec2 at01;

vec4 ray(float t, vec3 lo, vec3 hi) {
  if (t <= 0.0 || t >= 1.0) return vec4(0.0);
  if (t < 0.45) return vec4(hi, 1.0) * (0.28 * t / 0.45);
  if (t < 0.8) { float s = (t - 0.45) / 0.35; return vec4(mix(hi, lo, s), 1.0) * mix(0.28, 0.8, s); }
  if (t < 0.9) return vec4(lo, 1.0) * mix(0.8, 1.0, (t - 0.8) / 0.1);
  return vec4(lo, 1.0) * (1.0 - (t - 0.9) / 0.1);
}

void main() {
  vec2 at = at01 * size;
  vec4 light = vec4(0.0);
  for (int i = 0; i < 4; i++) {
    if (place[i].y <= 0.0) continue;
    float wave = 1.4 + float(i) * 0.9, phase = float(i) * 2.1 + 1.3;
    float u = at.x / 300.0;
    float top = size.y * (place[i].x + 0.13 * sin(u * wave * 3.1 + time * 0.23 + phase) + 0.06 * sin(u * 9.2 - time * 0.31 + phase * 2.0));
    float shine = 0.5 + 0.5 * sin(u * 46.0 + time * 0.9 + phase) * sin(u * 17.0 - time * 0.4 + phase);
    float tall = size.y * (0.34 + 0.2 * sin(u * 5.3 + time * 0.17 + phase * 1.7));
    vec4 sum = vec4(0.0);
    for (int k = -3; k <= 3; k++) {
      float weight = exp(-0.5 * float(k * k) / 2.25) / 3.7397;
      sum += weight * ray((at.y + float(k) - top + tall) / (tall * 1.12), low[i], high[i]);
    }
    light += sum * place[i].y * (0.34 + 0.66 * shine * shine) * 1.1;
  }
  light = min(light, 1.0);
  float gray = dot(light.rgb, vec3(0.2126, 0.7152, 0.0722));
  light.rgb = clamp(mix(vec3(gray), light.rgb, 1.45), 0.0, light.a);
  gl_FragColor = light * strength;
}`;

/** One band of light as the shader takes it: its two colours, where it hangs, how strong it is. */
type Lit = { low: readonly number[]; high: readonly number[]; y: number; strength: number };

const none: Lit = { low: [0, 0, 0], high: [0, 0, 0], y: 0, strength: 0 };

function lit(band: Band): Lit {
  return { low: parts[band.low], high: parts[band.high], y: band.y, strength: band.strength };
}

const mixed = (from: number, to: number, share: number) => from + (to - from) * share;

/** Part of the way from one band to another. Light that comes or goes keeps its colour and place. */
export function toward(one: Lit, other: Lit, share: number): Lit {
  const from = one.strength === 0 ? { ...other, strength: 0 } : one;
  const to = other.strength === 0 ? { ...one, strength: 0 } : other;
  return {
    low: from.low.map((part, index) => mixed(part, to.low[index] ?? 0, share)),
    high: from.high.map((part, index) => mixed(part, to.high[index] ?? 0, share)),
    y: mixed(from.y, to.y, share),
    strength: mixed(from.strength, to.strength, share),
  };
}

// How long it takes to turn to another place's light, and the moment that a sky shows which holds
// still from the beginning.
const TURN = 0.9;
const STILL = 21;

/** Where the sky is that was painted last: one that comes after it goes on from there. */
let latest = (Date.now() / 1000) % 3600;

export class Aurora {
  private readonly canvas: HTMLCanvasElement;
  private gl: WebGLRenderingContext | null = null;
  private places: Record<string, WebGLUniformLocation | null> = {};
  private from: Lit[] = [];
  private to: Lit[] = [];
  private changedAt = -Infinity;
  private swelledAt = -Infinity;
  private strength = 0;
  /** How strong it is on the screen: it goes after what is set, too fast for a hand to feel. */
  private shown = 0;
  private time = latest;
  private lastAt: number | undefined;
  private rests = false;
  /** How much of its usual pace the drift has: it comes to rest softly, and goes on so. */
  private drift = 1;
  private frame = 0;
  /** Leaves the beat that it drifts on. */
  private leaves: (() => void) | undefined;

  constructor(canvas: HTMLCanvasElement) {
    this.canvas = canvas;
    canvas.addEventListener("webglcontextlost", this.lost);
    canvas.addEventListener("webglcontextrestored", this.restored);
    this.begin();
  }

  /** Whether there is a graphics chip to paint with. Without one the sky is plain. */
  get paints(): boolean {
    return this.gl !== null;
  }

  /** These lights, this strong. The colours turn softly into those of another place. */
  show(bands: readonly Band[], strength: number): void {
    const next = [...bands.map(lit), none, none, none, none].slice(0, 4);
    if (this.to.length === 0) {
      [this.from, this.to, this.shown] = [next, next, strength];
      if (this.rests) [this.time, this.drift] = [STILL, 0];
    } else if (JSON.stringify(this.to) !== JSON.stringify(next)) {
      [this.from, this.to, this.changedAt] = [this.now(), next, performance.now() / 1000];
    }
    this.strength = strength;
    this.goOn();
  }

  /** Light has no edges to keep sharp, so it's painted small and stretched over whatever it has. */
  fit(width: number, height: number, scale: number): void {
    if (width < 1 || height < 1) return;
    const [wide, tall] = [Math.max(64, Math.round((width * scale) / 4)), Math.max(48, Math.round((height * scale) / 4))];
    if (this.canvas.width === wide && this.canvas.height === tall) return;
    [this.canvas.width, this.canvas.height] = [wide, tall];
    this.gl?.viewport(0, 0, wide, tall);
    this.paint();
  }

  /** Comes to rest where it is, or goes on from there. */
  rest(rests: boolean): void {
    this.rests = rests;
    this.goOn();
  }

  /** All of it lights up at once, and settles again. */
  swell(): void {
    if (this.rests) return;
    this.swelledAt = performance.now() / 1000;
    this.goOn();
  }

  stop(): void {
    this.leaves?.();
    this.leaves = undefined;
    cancelAnimationFrame(this.frame);
    this.frame = 0;
    this.canvas.removeEventListener("webglcontextlost", this.lost);
    this.canvas.removeEventListener("webglcontextrestored", this.restored);
  }

  private readonly lost = (event: Event) => {
    event.preventDefault();
    this.gl = null;
  };

  private readonly restored = () => {
    this.begin();
    this.goOn();
  };

  private begin(): void {
    const gl = this.canvas.getContext("webgl", {
      alpha: true,
      antialias: false,
      depth: false,
      stencil: false,
      powerPreference: "low-power",
    });
    if (!gl) return;
    const program = gl.createProgram();
    for (const [kind, source] of [[gl.VERTEX_SHADER, corners], [gl.FRAGMENT_SHADER, curtains]] as const) {
      const shader = gl.createShader(kind);
      if (!shader) return;
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    }
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return;
    gl.useProgram(program);
    // One triangle that covers the whole picture.
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    const corner = gl.getAttribLocation(program, "corner");
    gl.enableVertexAttribArray(corner);
    gl.vertexAttribPointer(corner, 2, gl.FLOAT, false, 0, 0);
    gl.viewport(0, 0, this.canvas.width, this.canvas.height);
    for (const name of ["low", "high", "place", "size", "time", "strength"]) {
      this.places[name] = gl.getUniformLocation(program, name);
    }
    this.gl = gl;
  }

  /** How much it is lit up beyond its usual light, from 1 down to 0. */
  private swollen(at: number): number {
    const share = Math.exp(-1.5 * (at - this.swelledAt));
    return share > 0.01 ? share : 0;
  }

  /** The lights at this moment, on their way from one place's to another's. */
  private now(): Lit[] {
    const share = Math.min(1, Math.max(0, (performance.now() / 1000 - this.changedAt) / TURN));
    const eased = share * share * (3 - 2 * share);
    return this.from.map((band, index) => toward(band, this.to[index] ?? none, eased));
  }

  private isTurning(at: number): boolean {
    return at - this.changedAt < TURN || this.swollen(at) > 0 || this.shown !== this.strength;
  }

  /** While it turns it's painted for every picture of the screen, while it drifts on the beat of all that moves, and then no more. */
  private goOn(): void {
    const turns = this.isTurning(performance.now() / 1000);
    const drifts = !turns && !(this.rests && this.drift === 0);
    if (drifts) this.leaves ??= onBeat(this.tick);
    else {
      this.leaves?.();
      this.leaves = undefined;
    }
    if (turns && this.frame === 0) {
      this.frame = requestAnimationFrame((stamp) => {
        this.frame = 0;
        this.tick(stamp);
      });
    }
    if (!turns && !drifts) this.lastAt = undefined;
  }

  // The sky's own time stands still while nobody looks, and goes on from there afterwards: the
  // browser calls for no pictures of a page that isn't seen.
  private readonly tick = (stamp: number) => {
    const at = stamp / 1000;
    const passed = Math.min(0.2, at - (this.lastAt ?? at));
    this.lastAt = at;
    this.shown += (this.strength - this.shown) * (1 - Math.exp(-passed / 0.09));
    if (Math.abs(this.strength - this.shown) < 0.002) this.shown = this.strength;
    this.drift = Math.min(1, Math.max(0, this.drift + (this.rests ? -passed / 3 : passed / 1.5)));
    this.time += passed * (this.drift * this.drift * (3 - 2 * this.drift) + 5 * this.swollen(at));
    latest = this.time;
    this.paint();
    this.goOn();
  };

  private paint(): void {
    const gl = this.gl;
    if (!gl || this.to.length === 0) return;
    const bands = this.now();
    const at = performance.now() / 1000;
    gl.uniform3fv(this.places["low"] ?? null, bands.flatMap((band) => [...band.low]));
    gl.uniform3fv(this.places["high"] ?? null, bands.flatMap((band) => [...band.high]));
    gl.uniform2fv(this.places["place"] ?? null, bands.flatMap((band) => [band.y, band.strength]));
    gl.uniform2f(this.places["size"] ?? null, 300, Math.max(60, (300 * this.canvas.height) / this.canvas.width));
    gl.uniform1f(this.places["time"] ?? null, this.time);
    gl.uniform1f(this.places["strength"] ?? null, this.shown * (1 + 1.15 * this.swollen(at)));
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }
}
