#version 300 es
precision highp float;

// What the slider for how hard an agent thinks looks out on: one flight, from the hills at dawn past the earth at night, a
// giant with rings, and a sun, into a black hole, line for line the Mac app's. It goes from 0 to 4; before 0 the sun isn't up.

uniform vec4 edges;     // the size of the picture, and how far before its sides, and before its top and bottom, all light ends
uniform vec4 window;    // left, top, right, bottom
uniform vec4 place;     // how round the window is, pixels to a point, where the light is across, and how far the flight is
uniform vec4 moment;    // how fast it goes, whether it is night around the window, how long it has been at the end, how far all turned
uniform vec4 way;       // where the first level is across, where the last one is, and from where to where the way climbs
uniform vec2 clock;     // the seconds, and how many levels there are
uniform vec2 stops[7];  // where each level is across, and how far the flight is there

in vec2 at01;
out vec4 painted;

const float PI = 3.14159265;
const vec3 SUN = vec3(-0.62, -0.52, 0.587);

// MARK: Numbers

float sq(float x) { return x * x; }
float wrap(float x, float n) { return x - n * floor(x / n); }
float share(float x) { return clamp(x, 0.0, 1.0); }
mat2 turned(float a) { float c = cos(a), s = sin(a); return mat2(c, -s, s, c); }
// From 0 to 1 while `x` goes from `a` to `b`, which can also lie below `a`.
float ease(float a, float b, float x) { float t = share((x - a) / (b - a)); return t * t * (3.0 - 2.0 * t); }

float chance(float n) { return fract(sin(n * 127.1) * 43758.5453); }
float chance(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float chance(vec3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }

float noise(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(chance(i), chance(i + vec2(1.0, 0.0)), f.x), mix(chance(i + vec2(0.0, 1.0)), chance(i + 1.0), f.x), f.y);
}
float noise(vec3 p) {
  vec3 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  vec2 b = vec2(0.0, 1.0);
  float front = mix(mix(chance(i), chance(i + b.yxx), f.x), mix(chance(i + b.xyx), chance(i + b.yyx), f.x), f.y);
  float back = mix(mix(chance(i + b.xxy), chance(i + b.yxy), f.x), mix(chance(i + b.xyy), chance(i + b.yyy), f.x), f.y);
  return mix(front, back, f.z);
}
float clouds(vec2 p) {
  float sum = 0.0, much = 0.5;
  for (int i = 0; i < 5; i++) { sum += much * noise(p); p = p * 2.03 + 17.0; much *= 0.5; }
  return sum;
}
float clouds(vec3 p) {
  float sum = 0.0, much = 0.5;
  for (int i = 0; i < 4; i++) { sum += much * noise(p); p = p * 2.03 + 7.0; much *= 0.5; }
  return sum;
}
// Goes around `n` times, and has no seam there.
float around(vec2 p, float n) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  float a = wrap(i.y, n), b = wrap(i.y + 1.0, n);
  return mix(mix(chance(vec2(i.x, a)), chance(vec2(i.x + 1.0, a)), f.x), mix(chance(vec2(i.x, b)), chance(vec2(i.x + 1.0, b)), f.x), f.y);
}
// Bright threads where the noise is halfway up.
float threads(vec2 p, float thin) { return pow(1.0 - abs(2.0 * noise(p) - 1.0), thin); }

// MARK: Light

vec3 along(vec3 a, vec3 b, vec3 c, vec3 d, vec3 e, float s) {
  return s < 1.0 ? mix(a, b, share(s)) : s < 2.0 ? mix(b, c, s - 1.0) : s < 3.0 ? mix(c, d, s - 2.0) : mix(d, e, share(s - 3.0));
}
vec3 aurora(float t) { return along(vec3(0.10, 1.0, 0.61), vec3(0.24, 0.86, 0.97), vec3(0.55, 0.47, 1.0), vec3(1.0, 0.46, 0.74), vec3(1.0, 0.74, 0.29), share(t) * 4.0); }
// The mist that hangs in space, and the light that is on its way through it.
vec3 mistAt(float s) { return along(vec3(0.05, 0.16, 0.42), vec3(0.03, 0.18, 0.46), vec3(0.32, 0.17, 0.52), vec3(0.72, 0.20, 0.05), vec3(0.42, 0.10, 0.66), s); }
vec3 lightAt(float s) { return along(vec3(1.0, 0.86, 0.64), vec3(0.42, 0.78, 1.0), vec3(1.0, 0.80, 0.62), vec3(1.0, 0.62, 0.26), vec3(1.0, 0.54, 0.80), s); }

vec4 over(vec4 top, vec4 under) { return top + under * (1.0 - top.a); }
// Light adds up at night. By day it is a color that lies on white.
vec4 shine(vec3 light, bool isNight) {
  float much = max(max(light.r, light.g), light.b);
  if (isNight) return vec4(light, min(1.0, much * 0.3));
  vec3 color = light / max(much, 1e-4);
  color = clamp(mix(vec3(dot(color, vec3(0.3, 0.59, 0.11))), color, 1.5), 0.0, 1.0);
  float full = 1.0 - exp(-much * 1.25);
  return vec4(color * full, full);
}

vec3 stars(vec2 p, float cell, float much, float seed, float time) {
  vec2 g = p / cell, id = floor(g), f = fract(g) - 0.5;
  float s = chance(id + seed), twinkle = 0.55 + 0.45 * sin(time * (1.0 + 3.0 * chance(id + 9.0)) + s * 60.0);
  float d = length(f - (vec2(chance(id + 3.1 + seed), chance(id + 7.7)) - 0.5) * 0.8) * cell, big = pow(chance(id + 5.3), 5.0);
  float spot = exp(-d * d * mix(2.8, 0.9, big)) * mix(0.55, 1.15, big) + big * exp(-d * 0.7) * 0.22;
  return mix(vec3(0.72, 0.82, 1.0), vec3(1.0, 0.86, 0.74), chance(id + 1.9)) * step(1.0 - much, s) * twinkle * spot;
}
// Stars that fly past: out from where it is heading, and drawn long by speed.
vec3 rush(vec2 d, float go, float fast, float n, float seed) {
  float q = length(d) + 1e-2, a = (atan(d.y, d.x) / (2.0 * PI) + 0.5) * n, id = floor(a), y = chance(id * 1.7 + seed + 3.0);
  float u = fract(log(q) * 0.42 - go * (0.5 + 0.5 * y) - chance(id + seed)) - 0.5;
  float side = (fract(a) - 0.5 - (y - 0.5) * 0.6) * q * 2.0 * PI / n, tall = 0.7 + q * 0.34 * fast;
  return mix(vec3(0.60, 0.78, 1.0), vec3(1.0, 0.88, 0.80), y) * (1.0 - ease(tall * 0.4, tall + 0.8, abs(u / 0.42 * q)))
    * exp(-side * side * mix(2.6, 1.1, y)) * ease(6.0, 70.0, q) * (0.35 + 0.65 * y);
}
// What goes off once it is at the end.
vec3 blast(vec2 d, float ago) {
  if (ago > 2.4) return vec3(0.0);
  float q = length(d), to = atan(d.y, d.x), wide = 1.0 - exp(-ago * 2.4);
  vec3 light = aurora(abs(fract(to / (2.0 * PI) + 0.5 + ago * 0.2) * 2.0 - 1.0)) * exp(-sq((q - wide * 360.0) / (4.0 + ago * 36.0))) * exp(-ago * 2.6) * 1.5;
  light += vec3(1.0, 0.96, 1.0) * exp(-q / (16.0 + ago * 90.0)) * exp(-ago * 6.0) * 1.7;
  for (int s = 0; s < 2; s++) {
    float n = 34.0, id = floor((to + PI) / (2.0 * PI) * n), z = chance(id + float(s) * 77.0), y = chance(id * 3.7 + float(s) * 19.0), at = (id + 0.2 + 0.6 * y) / n * 2.0 * PI - PI;
    vec2 spot = vec2(cos(at), sin(at)) * wide * (80.0 + 270.0 * z) + vec2(0.0, ago * ago * 24.0), r = d - spot, run = normalize(spot + 1e-3);
    float l = dot(r, run), w = length(r - run * l), tail = 3.0 + 24.0 * exp(-ago * 3.0);
    light += aurora(z) * exp(-w * w * 0.55) * ease(-tail, 0.0, l) * ease(2.5, 0.0, l) * exp(-ago * 1.8) * 1.6;
  }
  return light;
}
// What is held, with its light around it.
vec3 spark(vec2 d, float s) {
  float q = length(d), e = share(s / 4.0);
  vec3 color = lightAt(s), light = color * (exp(-q / mix(4.5, 8.0, e)) * 1.25 + exp(-q / mix(12.0, 40.0, e * e)) * 0.36);
  float across = exp(-abs(d.y) * 1.2) * exp(-abs(d.x) / mix(8.0, 34.0, e)), up = exp(-abs(d.x) * 1.2) * exp(-abs(d.y) / mix(5.0, 20.0, e));
  return light + mix(color, vec3(1.0), 0.5) * (across + up) * mix(0.35, 0.9, e);
}

// MARK: Worlds

// Which way something round looks where it is seen here.
vec3 ball(vec2 d, float R) { float q = length(d); return vec3(d / R, sqrt(max(0.0, 1.0 - q * q / (R * R)))); }

// Each world also tells what its light does to the space around it.
vec4 earth(vec2 d, float R, float turn, out vec3 light) {
  float q = length(d), off = max(q - R, 0.0), side = 0.5 + 0.5 * dot(normalize(d + 1e-3), normalize(SUN.xy));
  vec3 air = vec3(0.26, 0.62, 1.0);
  light = air * ease(R - 1.0, R + 0.3, q) * (exp(-off / min(R * 0.13, 7.0)) * mix(0.10, 1.15, side * side) + exp(-off / min(R * 0.75, 26.0)) * 0.30 * side);
  if (q > R + 1.0) return vec4(0.0);
  vec3 n = ball(d, R), p = n;
  p.xy = turned(0.41) * p.xy;
  p.xz = turned(turn * 0.17 + 1.2) * p.xz;
  float warp = clouds(p * 1.4 + 11.0), high = clouds(p * 1.75 + warp * 1.3 + 4.2), land = ease(0.505, 0.53, high);
  vec3 sea = mix(vec3(0.01, 0.07, 0.30), vec3(0.04, 0.42, 0.70), ease(0.36, 0.51, high));
  vec3 soil = mix(vec3(0.07, 0.40, 0.17), vec3(0.80, 0.62, 0.36), ease(0.44, 0.60, clouds(p * 3.6 + 2.0)));
  soil = mix(soil, vec3(1.0), ease(0.78, 0.88, abs(p.y) + 0.1 * (warp - 0.5)));
  float cloud = ease(0.50, 0.70, clouds(p * vec3(2.3, 4.4, 2.3) + vec3(turn * 0.05, 0.0, 0.0) + warp * 1.6));
  float lit = dot(n, SUN), day = ease(-0.16, 0.52, lit);
  vec3 color = mix(mix(sea, soil, land), vec3(1.0), cloud * 0.93) * (0.018 + 1.16 * day);
  color += vec3(1.0, 0.94, 0.84) * pow(max(0.0, reflect(-SUN, n).z), 26.0) * (1.0 - land) * (1.0 - cloud) * 0.85;
  float towns = ease(0.60, 0.74, noise(p * 15.0)) * mix(1.0, ease(0.46, 0.66, noise(p * 52.0)), ease(40.0, 80.0, R));
  color += vec3(1.0, 0.72, 0.34) * towns * land * (1.0 - ease(-0.3, 0.05, lit)) * 1.3;
  color += air * pow(1.0 - n.z, 2.5) * (0.08 + 1.05 * day);
  return vec4(min(color, 1.0), 1.0) * (1.0 - ease(R - 0.7, R + 0.5, q));
}

float ringsAt(float m) {
  float lane = noise(vec2(m * 24.0, 1.0)) * 0.5 + noise(vec2(m * 57.0, 5.0)) * 0.5;
  return ease(1.28, 1.34, m) * (1.0 - ease(2.36, 2.44, m)) * mix(0.30, 1.0, lane) * (1.0 - 0.9 * exp(-sq((m - 1.97) / 0.035))) * mix(0.55, 1.0, ease(1.3, 1.62, m));
}
// `open` is how far its rings are: 0 is seen from their side.
vec4 giant(vec2 d, float R, float open, float turn, out vec3 light) {
  d = turned(0.30) * d;
  vec3 rays = SUN;
  rays.xy = turned(0.30) * rays.xy;
  float q = length(d);
  vec2 r = vec2(d.x, d.y / open);
  float m = length(r) / R, a = atan(r.y, r.x);
  light = vec3(1.0, 0.72, 0.52) * exp(-max(q - R, 0.0) / (R * 0.55)) * 0.20 * ease(R - 1.0, R + 1.0, q);
  // What glitters in the rings goes around, the inner parts faster. Behind it they are in its shadow.
  float grain = noise(vec2(cos(a + turn * 0.5 / m), sin(a + turn * 0.5 / m)) * 9.0 + m * 13.0);
  vec3 dust = mix(vec3(1.0, 0.84, 0.60), vec3(0.80, 0.62, 1.0), ease(1.5, 2.35, m)) * (0.55 + 0.85 * grain);
  float dark = ease(R * 1.02, R * 0.80, abs(d.x - R * 0.38 + d.y * 1.2)) * step(d.y, 0.0) * step(0.0, d.x + R * 0.4);
  vec4 rings = vec4(dust * (1.0 - 0.86 * dark), 1.0) * ringsAt(m) * 0.95, body = vec4(0.0);
  float full = 1.0 - ease(R - 0.7, R + 0.5, q);
  if (full > 0.0) {
    vec3 n = ball(d, R), p = n;
    p.xz = turned(turn * 0.30) * p.xz;
    float swirl = clouds(p * vec3(1.4, 4.6, 1.4) + vec3(turn * 0.03, 0.0, 0.0)), y = p.y * 6.4 + (swirl - 0.5) * 2.4;
    float band = noise(vec2(y, 3.0)) * 0.65 + noise(vec2(y * 2.7, 9.0)) * 0.35;
    vec3 color = mix(
      mix(vec3(0.62, 0.34, 0.62), vec3(0.96, 0.55, 0.46), ease(0.12, 0.42, band)), mix(vec3(1.0, 0.78, 0.52), vec3(1.0, 0.95, 0.84), ease(0.55, 0.9, band)),
      ease(0.36, 0.62, band)
    );
    if (p.z > 0.0) color = mix(color, vec3(0.88, 0.28, 0.24), ease(0.24, 0.15, length((p.xy - vec2(0.12, 0.34)) * vec2(1.0, 1.9))));
    float day = ease(-0.14, 0.72, dot(n, rays)), shade = ringsAt(length(vec2(d.x, (d.y + R * 0.085) / open)) / R) * ease(-R * 0.1, R * 0.1, d.y);
    color = color * (0.03 + 1.12 * day) * (1.0 - 0.62 * shade) + vec3(1.0, 0.62, 0.5) * pow(1.0 - n.z, 3.0) * 0.4 * day;
    body = vec4(min(color, 1.0), 1.0) * full;
  }
  return d.y > 0.0 ? over(rings, body) : over(body, rings);
}

vec4 sun(vec2 d, float R, float turn, out vec3 light) {
  float q = length(d), off = max(q - R, 0.0) / R, fine = pow(max(R / 34.0, 1.0), 0.72), bold = max(sqrt(R / 40.0), 1.0), t = turn * 0.42;
  vec2 to = d / max(q, 1e-3);
  float fire = clouds(vec3(to * 2.1 * fine, off * 1.5 - t * 0.8)), hair = noise(vec3(to * 9.0 * fine, off * 0.9 - t * 0.35)), rim = ease(R - 1.5, R + 0.8, q);
  light = mix(vec3(1.0, 0.82, 0.46), vec3(1.0, 0.30, 0.10), share(off * 1.5)) * exp(-off / (0.09 + 0.62 * pow(fire, 2.1))) * (0.6 + 1.25 * fire) * 1.35 * rim;
  light += vec3(1.0, 0.46, 0.16) * pow(hair, 2.6) * exp(-off / 0.85) * 1.15 * rim + vec3(1.0, 0.42, 0.15) * exp(-off / 1.5) * 0.34;
  // Arcs of fire that stand on its edge.
  for (int i = 0; i < 5; i++) {
    float j = float(i), go = t * 0.16 + j * 0.37, life = fract(go), at = j * 2.4 + 1.3 * floor(go), high = R * (0.16 + 0.20 * chance(j + 3.0)) * sin(life * PI);
    vec2 c = turned(at - PI * 0.5) * (d - vec2(cos(at), sin(at)) * R);
    c.x *= mix(1.35, 1.0, chance(j));
    float arc = abs(length(c) - high);
    light += vec3(1.0, 0.44, 0.14) * (exp(-arc * arc / (1.7 * bold)) * 1.5 + exp(-arc / (3.2 * bold)) * 0.35) * rim * sin(life * PI);
  }
  light += vec3(1.0, 0.62, 0.30) * (exp(-abs(d.y) * 0.85) * exp(-abs(d.x) / (R * 2.7)) + 0.6 * exp(-abs(d.x)) * exp(-abs(d.y) / (R * 1.5))) * 0.62;
  if (q > R + 1.0) return vec4(0.0);
  vec3 n = ball(d, R), p = n;
  p.xz = turned(turn * 0.12) * p.xz;
  float cells = clouds(p * 3.6 * fine + vec3(0.0, 0.0, t * 0.5)), veins = pow(1.0 - abs(2.0 * noise(p * 7.5 * fine + cells * 2.6 - t * 0.5) - 1.0), 3.0);
  vec3 color = mix(vec3(0.96, 0.25, 0.02), vec3(1.0, 0.72, 0.16), ease(0.30, 0.62, cells)) + vec3(1.0, 0.82, 0.46) * veins * 0.55;
  color = mix(color, vec3(0.62, 0.10, 0.01), ease(0.66, 0.74, clouds(p * 2.2 * fine + 21.0)) * 0.75);
  color = mix(color, vec3(1.0, 0.93, 0.70), pow(1.0 - n.z, 1.8) * 0.85) * (0.9 + 0.25 * n.z);
  return vec4(min(color, 1.0), 1.0) * (1.0 - ease(R - 0.8, R + 0.6, q));
}

float disc(float r, float a, float t) {
  float n = 14.0, turn = a / (2.0 * PI) * n + t * 5.2 * pow(r, -1.5) * n / (2.0 * PI);
  return around(vec2(r * 2.3, turn), n) * 0.55 + around(vec2(r * 6.1 + 9.0, turn * 2.0), n * 2.0) * 0.30 + around(vec2(r * 13.0 + 4.0, turn * 2.0), n * 2.0) * 0.15;
}
// Light goes around it as it does around a real one: every ray is followed on its way past. `bent` is where it goes on to.
vec4 hole(vec2 d, float H, float turn, out vec3 light, out vec2 bent) {
  vec2 u = d / H * 2.598;
  float away = length(u), q = length(d);
  bent = vec2(0.0);
  light = vec3(1.0, 0.46, 0.52) * exp(-away / 4.2) * 0.34 + vec3(0.56, 0.36, 1.0) * exp(-away / 11.0) * 0.26;
  // Two jets leave it along its axis.
  float w = abs(d.x + sin(d.y * 0.045 - turn * 1.6) * 1.1), up = abs(d.y) / H;
  light += mix(vec3(0.72, 0.64, 1.0), vec3(0.40, 0.52, 1.0), ease(1.0, 5.0, up)) * exp(-w * w / (1.6 + up * up * 2.2)) * exp(-up / 2.5) * ease(0.95, 1.5, up)
    * (0.65 + 0.5 * noise(vec2(up * 3.0 - turn * 3.2, 2.0))) * 0.95;
  if (away > 11.5) return vec4(0.0);
  vec3 p = vec3(u.x, -u.y, -13.0), v = vec3(0.0, 0.0, 1.0);
  mat2 tilt = turned(-0.165), lean = turned(-0.10);
  p.yz = tilt * p.yz;
  v.yz = tilt * v.yz;
  p.xy = lean * p.xy;
  v.xy = lean * v.xy;
  vec3 spin = cross(p, v), color = vec3(0.0);
  float pull = 1.5 * dot(spin, spin), full = 0.0;
  bool isIn = false;
  for (int i = 0; i < 84; i++) {
    float r2 = dot(p, p), r = sqrt(r2);
    if (r < 1.0) { isIn = true; break; }
    if (r > 14.0 && dot(p, v) > 0.0) break;
    float go = clamp(0.17 * (r - 0.7), 0.035, 1.6);
    v -= pull * p / (r2 * r2 * r) * go;
    vec3 next = p + v * go;
    if (p.y * next.y < 0.0) {
      vec3 c = mix(p, next, p.y / (p.y - next.y));
      float wide = length(c.xz);
      if (wide > 2.45 && wide < 9.4) {
        // Its inner parts go around faster. Two pictures of that take turns, so it is never wound up.
        float x = (wide - 2.45) / 6.95, a = atan(c.z, c.x), T = 9.0, t1 = wrap(turn, T), t2 = wrap(turn + T * 0.5, T), s = abs(t1 / T - 0.5) * 2.0;
        float lace = mix(disc(wide, a, t1 - T * 0.5), disc(wide, a + 2.0, t2 - T * 0.5), s);
        float dense = ease(0.0, 0.07, x) * pow(1.0 - x, 1.35) * (0.25 + 1.5 * ease(0.22, 0.82, lace));
        float beam = 1.0 / (1.0 + sqrt(0.5 / (wide - 1.0)) * dot(normalize(vec3(c.z, 0.0, -c.x)), normalize(v)) * 0.92);
        vec3 heat = mix(
          mix(vec3(1.0, 0.97, 0.92), vec3(1.0, 0.72, 0.34), ease(0.0, 0.22, x)), mix(vec3(1.0, 0.40, 0.46), vec3(0.58, 0.34, 1.0), ease(0.45, 0.95, x)),
          ease(0.16, 0.55, x)
        );
        color += (1.0 - full) * heat * dense * pow(beam, 2.7) * 1.75;
        full += (1.0 - full) * min(1.0, dense * 0.8);
      }
    }
    p = next;
  }
  if (!isIn) {
    bent = vec2(v.x, -v.y);
    color += vec3(1.0, 0.90, 0.80) * exp(-abs(q - H * 1.02) / (H * 0.035)) * 0.55;
  }
  return vec4(min(color, 1.0), max(isIn ? 1.0 : full, min(1.0, max(max(color.r, color.g), color.b))));
}
// Its edge is drawn four times, so that it is smooth.
vec4 smoothHole(vec2 d, float H, float turn, float scale, out vec3 light, out vec2 bent) {
  vec4 color = hole(d, H, turn, light, bent);
  float q = length(d);
  if (H > 7.0 && q > H * 0.9 && q < H * 1.75) {
    vec3 no;
    vec2 also;
    float w = 0.5 / scale;
    for (int i = 0; i < 3; i++) color += hole(d + (i == 0 ? vec2(w, w * 0.5) : i == 1 ? vec2(-w * 0.5, w) : vec2(w * 0.5, -w)), H, turn, no, also);
    color *= 0.25;
  }
  return color;
}

// MARK: The way there

struct Room { float wide; float tall; float unit; };  // the window, and how large a point of the design is in it

vec3 airAt(float v, float a) {
  vec3 low, middle, high;
  float f = ease(0.0, 1.0, fract(min(a, 1.9999)));
  if (a < 1.0) {
    high = mix(vec3(0.22, 0.30, 0.66), vec3(0.07, 0.25, 0.74), f);
    middle = mix(vec3(0.86, 0.54, 0.68), vec3(0.22, 0.54, 0.95), f);
    low = mix(vec3(1.0, 0.80, 0.50), vec3(0.66, 0.88, 1.0), f);
  } else {
    high = mix(vec3(0.07, 0.25, 0.74), vec3(0.008, 0.010, 0.040), f);
    middle = mix(vec3(0.22, 0.54, 0.95), vec3(0.014, 0.034, 0.130), f);
    low = mix(vec3(0.66, 0.88, 1.0), vec3(0.06, 0.26, 0.66), f);
  }
  return v < 0.55 ? mix(high, middle, v / 0.55) : mix(middle, low, (v - 0.55) / 0.45);
}
// The hills in the morning, and up through the clouds over them. `early` is how long before dawn it is.
vec3 hills(vec2 p, float a, float early, Room room, float turn, float time) {
  float S = room.unit, W = room.wide, T = room.tall;
  vec3 color = airAt(share(p.y / T), a);
  vec2 at = vec2(W * 0.70, T * 0.60 + (a * 90.0 + early * 34.0) * S);
  float l = length(p - at), low = 1.0 - ease(0.4, 1.1, a);
  color += (vec3(1.0, 0.86, 0.56) * exp(-l / (46.0 * S)) * 0.55 + vec3(1.0, 0.95, 0.80) * (1.0 - ease(9.0 * S, 10.2 * S, l))) * low;
  if (early > 0.0) color = mix(color, color * vec3(0.20, 0.23, 0.42) + stars(p, 14.0, 0.34, 2.0, time) * (1.0 - ease(0.3, 0.8, p.y / T)), early);
  for (int i = 0; i < 3; i++) {
    float j = float(i), foot = T - (34.0 - 11.0 * j) * S + a * (110.0 + 90.0 * j) * S, x = p.x + a * 30.0 * j;
    float hill = foot - (clouds(vec2(x * (0.009 + 0.006 * j) / S + j * 9.0, j * 3.0)) - 0.32) * (52.0 - 10.0 * j) * S;
    // Trees stand on the nearest.
    if (i == 2) hill -= sq(noise(vec2(x * 0.33, 4.0))) * 5.5 * S;
    vec3 land = i == 0 ? vec3(0.66, 0.46, 0.66) : i == 1 ? vec3(0.34, 0.30, 0.58) : vec3(0.085, 0.115, 0.25);
    land = mix(land, vec3(1.0, 0.72, 0.55), exp(-abs(p.x - at.x) / (90.0 * S)) * (0.42 - 0.14 * j)) * mix(vec3(1.0), vec3(0.22, 0.25, 0.42), early);
    color = mix(color, land, ease(-0.6, 0.8, p.y - hill) * (1.0 - ease(0.9, 1.1, a)));
  }
  float sea = T - 30.0 * S + (a - 1.0) * 175.0 * S, puff = clouds(vec2(p.x * 0.015 + turn * 0.035 + a * 0.3, (p.y - sea) * 0.030 + 2.0)), body = (p.y - sea) / (24.0 * S) + (puff - 0.46) * 4.4;
  float cloud = ease(0.0, 0.85, body) * (1.0 - ease(sea + 62.0 * S, sea + 104.0 * S, p.y + (puff - 0.5) * 60.0 * S)) * (1.0 - ease(1.55, 1.95, a));
  vec3 white = mix(vec3(1.0, 0.985, 0.97), mix(vec3(0.62, 0.70, 0.93), vec3(0.94, 0.72, 0.80), 1.0 - ease(0.0, 0.8, a)), ease(0.0, 2.6, body) * 0.85);
  return mix(color, white, cloud * 0.96);
}
// The earth at night from close by: its towns, its air, a storm, and the sun that is about to rise.
vec4 orbit(vec2 p, vec2 c, float R, float S, float dawn, float turn, float time, out vec3 light) {
  vec2 d = p - c;
  float q = length(d), h = q - R, up = max(h, 0.0) / S, x = (p.x - dawn) / S, side = exp(-abs(x) / 190.0), on = ease(-1.0, 0.6, h);
  vec3 air = mix(vec3(0.14, 0.48, 1.0), mix(vec3(0.70, 0.88, 1.0), vec3(1.0, 0.80, 0.52), exp(-x * x / 4900.0)), share(side * 1.1 - 0.1));
  light = air * (exp(-up / 1.5) * (0.50 + 1.5 * side) + exp(-up / 7.0) * (0.20 + 0.60 * side) + exp(-up / 30.0) * (0.05 + 0.32 * side)) * on;
  light += vec3(0.20, 0.85, 0.50) * exp(-sq((up - 8.5) / 1.6)) * 0.14 * (1.0 - side) * on;
  float rx = dawn - c.x;
  vec2 g = (d - vec2(rx, -sqrt(max(0.0, R * R - rx * rx)) - 1.0)) / S;
  float l = length(g);
  vec3 rise = vec3(1.0, 0.90, 0.72) * (exp(-l / 3.6) * 2.2 + exp(-l / 20.0) * 0.75 + exp(-abs(g.y) * 1.1) * exp(-abs(g.x) / 52.0) * 0.9 + exp(-abs(g.x) * 1.3) * exp(-abs(g.y) / 16.0) * 0.5);
  light += rise;
  if (h > 1.0) return vec4(0.0);
  vec2 v = vec2(atan(d.x, -d.y) * R / S + turn * 5.0, acos(share(q / R)) * R / S);
  float land = ease(0.45, 0.53, clouds(v * 0.0085 + 3.0)), many = ease(0.42, 0.72, clouds(v * 0.021 + 11.0)) * land;
  vec2 cell = v / 4.4, f = fract(cell) - 0.5;
  float lamp = exp(-dot(f, f) * 14.0) * step(1.0 - 0.8 * many, chance(floor(cell))), roads = threads(v * 0.040 + 5.0, 12.0) + 0.7 * threads(v * 0.085 + 31.0, 12.0);
  vec3 color = mix(vec3(0.006, 0.014, 0.048), vec3(0.016, 0.024, 0.050), land) + vec3(1.0, 0.64, 0.26) * (many * 0.20 + roads * many * 0.85 + lamp * 1.2) * ease(8.0, 80.0, v.y);
  float cloud = ease(0.46, 0.80, clouds(vec2(v.x * 0.013 + v.y * 0.004, v.y * 0.034) + clouds(v * 0.02) * 0.8));
  color = mix(color, vec3(0.10, 0.15, 0.30) + air * side * 0.35, cloud * 0.55);
  color += air * exp(-v.y / mix(26.0, 62.0, side)) * (0.18 + 0.9 * side) + rise * 0.35;
  float bolt = floor(time * 1.7), here = length(v - vec2(turn * 5.0 + (chance(bolt) - 0.5) * 520.0, 90.0 + 160.0 * chance(bolt + 4.0)));
  color += vec3(0.72, 0.80, 1.0) * exp(-here / 13.0) * step(0.55, chance(bolt + 9.0)) * exp(-fract(time * 1.7) * 7.0) * (0.4 + cloud);
  return vec4(min(color, 1.0), 1.0) * (1.0 - ease(-0.6, 0.5, h));
}
vec3 space(vec2 p, float s, vec2 ahead, float fast, Room room, float turn, float time) {
  vec2 drift = vec2(s * 40.0, 0.0);
  float a = clouds((p + drift) * 0.0085 + vec2(turn * 0.010, 3.0)), b = clouds((p + drift * 1.4) * 0.016 + vec2(9.0, 0.0) + a * 2.1);
  vec3 color = mix(vec3(0.012, 0.015, 0.046), vec3(0.026, 0.020, 0.066), p.y / room.tall) + mistAt(s) * pow(ease(0.34, 0.88, b), 1.5) * 1.3;
  color += (stars(p + drift, 12.0, 0.24, 2.0, time) * 0.8 + stars(p + drift * 2.2 + vec2(0.0, 40.0), 27.0, 0.42, 5.0, time)) * (1.0 - 0.6 * fast);
  if (fast > 0.0) color += (rush(p - ahead, s * 2.6, fast, 110.0, 1.0) + rush(p - ahead, s * 3.6, fast, 64.0, 20.0) * 1.4) * fast;
  return color;
}
// Everything that has been on the way falls into the hole.
vec3 stream(vec2 d, float S, float reach, float turn) {
  float u = -d.x / reach;
  if (u < 0.0) return vec3(0.0);
  float w = mix(3.0, 31.0, pow(u, 0.8)) * S, y = (d.y - 13.0 * S * sin(u * 4.6 + 0.3) * ease(0.0, 0.5, u)) / w, flow = u * 7.0 + turn * 1.5;
  float hair = noise(vec2(flow, y * 2.6 + 3.0)) * 0.55 + noise(vec2(flow * 2.1, y * 6.0 + 9.0)) * 0.45, lace = threads(vec2(flow * 0.8 + 4.0, y * 4.0 + hair), 4.0);
  vec3 color = along(vec3(1.0, 0.90, 0.76), vec3(1.0, 0.70, 0.36), vec3(1.0, 0.44, 0.48), vec3(0.74, 0.40, 1.0), vec3(0.40, 0.44, 1.0), min(4.0, u * 6.0));
  return color * exp(-y * y * 1.5) * (0.20 + 1.15 * ease(0.3, 0.8, hair) + lace * 1.1) * ease(1.05, 0.35, u) * mix(1.5, 0.75, ease(0.0, 0.4, u));
}

// MARK: All of it

// What is seen in the window, the light that leaves it, and what comes out of it.
struct Scene { vec3 inner; vec3 light; vec4 outer; float beyond; };

// Something in front of all that is there already. `pops` is how much of it comes out of the window, `spills` how much of its light.
void put(inout Scene scene, vec4 one, vec3 light, float much, float pops, float spills) {
  scene.inner = (scene.inner + light * much) * (1.0 - one.a * much) + one.rgb * much;
  vec3 glow = light + vec3(1.0, 0.52, 0.18) * one.a * 0.5 * (1.0 - pops);
  scene.light = scene.light * (1.0 - one.a * pops) + glow * much * spills * exp(-scene.beyond / mix(20.0, 60.0, pops));
  scene.outer = over(one * pops, scene.outer);
}

// The way goes up from the hills, and then through the middle.
float laneAt(float x) {
  float tall = window.w - window.y;
  return mix(window.w - 27.0 * tall / 116.0, window.y + tall * 0.5, ease(way.z, way.w, x));
}

void main() {
  vec2 P = at01 * edges.xy;
  float scale = place.y, k = place.z, stage = place.w, s = max(stage, 0.0), e = s / 4.0, turn = moment.w, time = clock.x;
  bool isNight = moment.y > 0.5;

  Room room = Room(window.z - window.x, window.w - window.y, (window.w - window.y) / 116.0);
  float W = room.wide, T = room.tall, S = room.unit, fast = ease(0.06, 1.0, abs(moment.x)), wide = ease(300.0, 620.0, W);
  vec2 p = P - window.xy, d = P - vec2(k, laneAt(k));

  vec2 corner = abs(P - (window.xy + window.zw) * 0.5) - (window.zw - window.xy) * 0.5 + place.x;
  float edge = length(max(corner, 0.0)) + min(max(corner.x, corner.y), 0.0) - place.x, inside = 1.0 - ease(-0.6, 0.6, edge);
  // Nothing leaves the window before it is on its way.
  if (inside <= 0.0 && e <= 0.2) { painted = vec4(0.0); return; }

  Scene scene = Scene(vec3(0.0), vec3(0.0), vec4(0.0), max(edge, 0.0));
  vec4 one = vec4(0.0), pit = vec4(0.0);
  vec3 more = vec3(0.0), glow = vec3(0.0);
  vec2 bent = vec2(0.0), end = vec2(way.y - window.x, T * mix(0.32, 0.5, ease(-1.0, -0.15, s - 4.0)));
  float H = 34.0 * S * exp(2.9 * (s - 4.0));
  if (s > 2.5) pit = smoothHole(p - end, H, turn, scale, glow, bent);
  if (inside > 0.0) {
    float dark = ease(0.70, 0.97, s);
    if (dark < 1.0) scene.inner = hills(p, min(s, 1.0) * 2.0, share(-stage / 2.0), room, turn, time);
    if (dark > 0.0) scene.inner = mix(scene.inner, space(p + bent * 46.0 * ease(-0.6, 0.0, s - 4.0), s, vec2(W * 0.84, T * 0.36), fast, room, turn, time), dark);
  }
  if (s > 2.5) put(scene, pit, glow * ease(-1.5, -0.4, s - 4.0), 1.0, ease(-0.22, -0.06, s - 4.0), 1.0);
  if (s > 1.45) {
    float f = exp(2.9 * min(s - 3.0, 0.0)), u = max(s - 3.0, 0.0), R = 205.0 * S * f * (1.0 + 0.35 * u);
    vec2 at = mix(vec2(W * 0.905, T * 0.30), vec2(W * mix(0.90, 0.84, wide), T + 126.0 * S), f) + vec2(-W * 1.1 * u, 640.0 * S * u) * u;
    one = sun(p - at, R, turn, more);
    put(scene, one, more * mix(1.0, 0.72, f), ease(1.45, 1.8, s) * (1.0 - ease(0.42, 0.72, u)), 0.0, 0.9);
  }
  if (s > 0.82 && s < 2.85) {
    float f = exp(2.9 * min(s - 2.0, 0.0)), u = max(s - 2.0, 0.0), R = 63.0 * S * f * (1.0 + 1.1 * u), pops = ease(0.16, 0.04, abs(s - 2.0));
    vec2 at = mix(vec2(W * 0.80, T * 0.26), vec2(W * 0.61, T * 0.50), f);
    at += vec2(-(at.x + 3.0 * R), T * 0.45) * sq(u / 0.8);
    one = giant(p - at, R, 0.22 + 0.22 * u, turn, more);
    put(scene, one, more, ease(0.82, 1.0, s), pops, pops);
  }
  if (s > 0.55 && s < 3.4 && inside > 0.0) {
    // It fills the window at first, and stays behind as a small ball.
    float past = max(s - 1.0, 0.0), R = mix(430.0, 860.0, wide) * S * exp(-4.1 * pow(past, 0.72)), whole = ease(0.03, 0.40, past);
    vec2 at = mix(vec2(W * 0.44, T + R - 58.0 * S + (1.0 - ease(0.55, 1.0, s)) * 120.0 * S), vec2(W * mix(0.09, 0.07, wide), T * 0.74), ease(0.0, 0.8, past));
    vec4 small = vec4(0.0);
    vec3 its = vec3(0.0);
    one = vec4(0.0);
    more = vec3(0.0);
    if (whole < 1.0) one = orbit(p, at, R, S, at.x + min(W * 0.30, R * 0.8), turn, time, more);
    if (whole > 0.0) small = earth(p - at, R, turn, its);
    put(scene, mix(one, small, whole), mix(more, its, whole), ease(0.55, 0.75, s), 0.0, 0.0);
  }

  // The way behind it, the way ahead, and the levels that are still to come.
  float keep = 1.0 - ease(3.45, 3.85, s), eats = ease(3.35, 3.95, s);
  if (inside > 0.0) {
    float u = share((P.x - way.x) / max(k - way.x, 1.0)), off = abs(P.y - laneAt(P.x)), on = step(P.x, k) * ease(way.x - 4.0, way.x + 2.0, P.x) * (1.0 - pit.a);
    scene.inner += lightAt(s) * on * (exp(-off * off / 1.6) * mix(0.15, 1.1, u * u) + exp(-off / mix(3.0, 8.0, e)) * 0.5 * u * u) * mix(0.35, 1.0, keep);
    scene.inner = mix(scene.inner, vec3(1.0), on * exp(-off * off / 1.2) * u * u * 0.8 * keep);
    if (eats > 0.0) scene.inner += stream(d, S, max(k - window.x, 1.0), turn) * eats * (1.0 - pit.a);
    scene.inner = mix(scene.inner, vec3(1.0), (1.0 - on) * step(P.x, way.y - 6.0) * step(k, P.x) * (1.0 - ease(0.4, 1.1, off)) * step(0.5, fract(P.x / 7.0)) * 0.42);
    for (int n = 1; n < int(clock.y); n++) {
      vec2 stop = stops[n];
      scene.inner = mix(scene.inner, vec3(1.0), (1.0 - ease(1.7, 2.6, length(P - vec2(stop.x, laneAt(stop.x))))) * ease(0.3, 0.6, stop.y - stage) * 0.85);
    }
  }
  if (eats > 0.0) {
    // Space itself turns around the hole.
    vec2 g = p - end;
    float l = length(g), a = atan(g.y * 1.25, g.x) / (2.0 * PI) + 0.5, ring = l / (2.7 * S);
    float trail = pow(around(vec2(ring, a * 18.0 - turn * 0.10), 18.0), 5.0) * 1.5 + pow(around(vec2(ring * 2.3 + 40.0, a * 30.0 - turn * 0.16), 30.0), 7.0) * 1.7;
    vec3 swirl = mix(vec3(1.0, 0.62, 0.52), mix(vec3(0.86, 0.46, 1.0), vec3(0.34, 0.46, 1.0), ease(170.0, 420.0, l / S)), ease(60.0, 170.0, l / S))
      * trail * ease(2.6 * H, 5.0 * H, l) * eats * mix(0.95, 0.30, ease(100.0, 620.0, l / S));
    scene.inner += swirl * (1.0 - pit.a);
    scene.light += swirl * exp(-scene.beyond / 30.0) * 0.9;
  }
  vec3 lit = spark(d, s) * keep * mix(1.0, 0.6, share(-stage / 2.0)) + blast(d, moment.z);
  scene.inner += lit;
  scene.light += lit;

  vec4 color = mix(over(scene.outer, shine(scene.light * ease(0.2, 0.8, e), isNight)), vec4(scene.inner, 1.0), inside);
  float core = 4.6 * S * keep;
  if (core > 0.5) {
    float on = 1.0 - ease(core - 0.6, core + 0.6, length(d));
    color = vec4(mix(color.rgb, vec3(1.0), on), max(color.a, on));
  }
  // Nothing of it ends at a line, and nothing dark shows steps.
  vec2 rim = min(P, edges.xy - P);
  color = clamp(color, 0.0, 1.0) * ease(0.0, edges.z, rim.x) * ease(0.0, edges.w, rim.y);
  color.rgb += (chance(gl_FragCoord.xy) - 0.5) / 255.0 * color.a;
  painted = color;
}
