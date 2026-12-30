#include <metal_stdlib>
using namespace metal;

// What the slider for how hard an agent thinks looks out on: one flight, from the hills at dawn past the earth at night,
// a giant with rings, and a sun, into a black hole. How far it is goes from 0 to 4. Before 0 the sun isn't up yet.

struct Frame {
    float4 edges;     // the size of the picture, and how far before its sides, and before its top and bottom, all light ends
    float4 window;    // left, top, right, bottom
    float4 place;     // how round the window is, pixels to a point, where the light is across, and how far the flight is
    float4 moment;    // how fast it goes, whether it is night around the window, how long it has been at the end, how far all turned
    float4 way;       // where the first level is across, where the last one is, and from where to where the way climbs
    float4 clock;     // the seconds, and how many levels there are
    float4 stops[7];  // where each level is across, and how far the flight is there
};

struct Corner { float4 position [[position]]; float2 at; };

vertex Corner whole(uint id [[vertex_id]]) {
    float2 at = float2(id & 1, id >> 1) * 2;
    return { float4(at.x * 2 - 1, 1 - at.y * 2, 0, 1), at };
}

constant float PI = 3.14159265;
constant float3 SUN = float3(-0.62, -0.52, 0.587);

// MARK: Numbers

static float sq(float x) { return x * x; }
static float wrap(float x, float n) { return x - n * floor(x / n); }
static float2x2 turned(float a) { float c = cos(a), s = sin(a); return float2x2(float2(c, -s), float2(s, c)); }
// From 0 to 1 while `x` goes from `a` to `b`, which can also lie below `a`.
static float ease(float a, float b, float x) { float t = saturate((x - a) / (b - a)); return t * t * (3 - 2 * t); }

static float chance(float n) { return fract(sin(n * 127.1) * 43758.5453); }
static float chance(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
static float chance(float3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }

static float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3 - 2 * f);
    return mix(mix(chance(i), chance(i + float2(1, 0)), f.x), mix(chance(i + float2(0, 1)), chance(i + 1), f.x), f.y);
}
static float noise(float3 p) {
    float3 i = floor(p), f = fract(p);
    f = f * f * (3 - 2 * f);
    float2 b = float2(0, 1);
    float near = mix(mix(chance(i), chance(i + b.yxx), f.x), mix(chance(i + b.xyx), chance(i + b.yyx), f.x), f.y);
    float far = mix(mix(chance(i + b.xxy), chance(i + b.yxy), f.x), mix(chance(i + b.xyy), chance(i + b.yyy), f.x), f.y);
    return mix(near, far, f.z);
}
static float clouds(float2 p) {
    float sum = 0, much = 0.5;
    for (int i = 0; i < 5; i++) { sum += much * noise(p); p = p * 2.03 + 17; much *= 0.5; }
    return sum;
}
static float clouds(float3 p) {
    float sum = 0, much = 0.5;
    for (int i = 0; i < 4; i++) { sum += much * noise(p); p = p * 2.03 + 7; much *= 0.5; }
    return sum;
}
// Goes around `n` times, and has no seam there.
static float around(float2 p, float n) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3 - 2 * f);
    float a = wrap(i.y, n), b = wrap(i.y + 1, n);
    return mix(mix(chance(float2(i.x, a)), chance(float2(i.x + 1, a)), f.x), mix(chance(float2(i.x, b)), chance(float2(i.x + 1, b)), f.x), f.y);
}
// Bright threads where the noise is halfway up.
static float threads(float2 p, float thin) { return pow(1 - abs(2 * noise(p) - 1), thin); }

// MARK: Light

static float3 along(float3 a, float3 b, float3 c, float3 d, float3 e, float s) {
    return s < 1 ? mix(a, b, saturate(s)) : s < 2 ? mix(b, c, s - 1) : s < 3 ? mix(c, d, s - 2) : mix(d, e, saturate(s - 3));
}
static float3 aurora(float t) { return along(float3(0.10, 1, 0.61), float3(0.24, 0.86, 0.97), float3(0.55, 0.47, 1), float3(1, 0.46, 0.74), float3(1, 0.74, 0.29), saturate(t) * 4); }
// The mist that hangs in space, and the light that is on its way through it.
static float3 mistAt(float s) { return along(float3(0.05, 0.16, 0.42), float3(0.03, 0.18, 0.46), float3(0.32, 0.17, 0.52), float3(0.72, 0.20, 0.05), float3(0.42, 0.10, 0.66), s); }
static float3 lightAt(float s) { return along(float3(1, 0.86, 0.64), float3(0.42, 0.78, 1), float3(1, 0.80, 0.62), float3(1, 0.62, 0.26), float3(1, 0.54, 0.80), s); }

static float4 over(float4 top, float4 under) { return top + under * (1 - top.a); }
// Light adds up at night. By day it is a color that lies on white.
static float4 shine(float3 light, bool isNight) {
    float much = max3(light.r, light.g, light.b);
    if (isNight) return float4(light, min(1.0, much * 0.3));
    float3 color = light / max(much, 1e-4);
    color = saturate(mix(float3(dot(color, float3(0.3, 0.59, 0.11))), color, 1.5));
    float full = 1 - exp(-much * 1.25);
    return float4(color * full, full);
}

static float3 stars(float2 p, float cell, float much, float seed, float time) {
    float2 g = p / cell, id = floor(g), f = fract(g) - 0.5;
    float s = chance(id + seed), twinkle = 0.55 + 0.45 * sin(time * (1 + 3 * chance(id + 9)) + s * 60);
    float d = length(f - (float2(chance(id + 3.1 + seed), chance(id + 7.7)) - 0.5) * 0.8) * cell, big = pow(chance(id + 5.3), 5);
    float spot = exp(-d * d * mix(2.8, 0.9, big)) * mix(0.55, 1.15, big) + big * exp(-d * 0.7) * 0.22;
    return mix(float3(0.72, 0.82, 1), float3(1, 0.86, 0.74), chance(id + 1.9)) * step(1 - much, s) * twinkle * spot;
}
// Stars that fly past: out from where it is heading, and drawn long by speed.
static float3 rush(float2 d, float go, float fast, float n, float seed) {
    float q = length(d) + 1e-2, a = (atan2(d.y, d.x) / (2 * PI) + 0.5) * n, id = floor(a), y = chance(id * 1.7 + seed + 3);
    float u = fract(log(q) * 0.42 - go * (0.5 + 0.5 * y) - chance(id + seed)) - 0.5;
    float off = (fract(a) - 0.5 - (y - 0.5) * 0.6) * q * 2 * PI / n, tall = 0.7 + q * 0.34 * fast;
    return mix(float3(0.60, 0.78, 1), float3(1, 0.88, 0.80), y) * (1 - ease(tall * 0.4, tall + 0.8, abs(u / 0.42 * q)))
        * exp(-off * off * mix(2.6, 1.1, y)) * ease(6, 70, q) * (0.35 + 0.65 * y);
}
// What goes off once it is at the end.
static float3 blast(float2 d, float ago) {
    if (ago > 2.4) return 0;
    float q = length(d), way = atan2(d.y, d.x), out = 1 - exp(-ago * 2.4);
    float3 light = aurora(abs(fract(way / (2 * PI) + 0.5 + ago * 0.2) * 2 - 1)) * exp(-sq((q - out * 360) / (4 + ago * 36))) * exp(-ago * 2.6) * 1.5;
    light += float3(1, 0.96, 1) * exp(-q / (16 + ago * 90)) * exp(-ago * 6) * 1.7;
    for (int s = 0; s < 2; s++) {
        float n = 34, id = floor((way + PI) / (2 * PI) * n), z = chance(id + s * 77), y = chance(id * 3.7 + s * 19), at = (id + 0.2 + 0.6 * y) / n * 2 * PI - PI;
        float2 spot = float2(cos(at), sin(at)) * out * (80 + 270 * z) + float2(0, ago * ago * 24), r = d - spot, run = normalize(spot + 1e-3);
        float l = dot(r, run), w = length(r - run * l), tail = 3 + 24 * exp(-ago * 3);
        light += aurora(z) * exp(-w * w * 0.55) * ease(-tail, 0, l) * ease(2.5, 0, l) * exp(-ago * 1.8) * 1.6;
    }
    return light;
}
// What is held, with its light around it.
static float3 spark(float2 d, float s) {
    float q = length(d), e = saturate(s / 4);
    float3 color = lightAt(s), light = color * (exp(-q / mix(4.5, 8.0, e)) * 1.25 + exp(-q / mix(12.0, 40.0, e * e)) * 0.36);
    float across = exp(-abs(d.y) * 1.2) * exp(-abs(d.x) / mix(8.0, 34.0, e)), up = exp(-abs(d.x) * 1.2) * exp(-abs(d.y) / mix(5.0, 20.0, e));
    return light + mix(color, 1, 0.5) * (across + up) * mix(0.35, 0.9, e);
}

// MARK: Worlds

// How bright something round is that is lit from the side, and what its light does to the space around it.
static float3 ball(float2 d, float R) { float q = length(d); return float3(d / R, sqrt(max(0.0, 1 - q * q / (R * R)))); }

static float4 earth(float2 d, float R, float turn, thread float3 &light) {
    float q = length(d), out = max(q - R, 0.0), side = 0.5 + 0.5 * dot(normalize(d + 1e-3), normalize(SUN.xy));
    float3 air = float3(0.26, 0.62, 1);
    light = air * ease(R - 1, R + 0.3, q) * (exp(-out / min(R * 0.13, 7.0)) * mix(0.10, 1.15, side * side) + exp(-out / min(R * 0.75, 26.0)) * 0.30 * side);
    if (q > R + 1) return 0;
    float3 n = ball(d, R), p = n;
    p.xy = turned(0.41) * p.xy;
    p.xz = turned(turn * 0.17 + 1.2) * p.xz;
    float warp = clouds(p * 1.4 + 11), high = clouds(p * 1.75 + warp * 1.3 + 4.2), land = ease(0.505, 0.53, high);
    float3 sea = mix(float3(0.01, 0.07, 0.30), float3(0.04, 0.42, 0.70), ease(0.36, 0.51, high));
    float3 soil = mix(float3(0.07, 0.40, 0.17), float3(0.80, 0.62, 0.36), ease(0.44, 0.60, clouds(p * 3.6 + 2)));
    soil = mix(soil, 1, ease(0.78, 0.88, abs(p.y) + 0.1 * (warp - 0.5)));
    float cloud = ease(0.50, 0.70, clouds(p * float3(2.3, 4.4, 2.3) + float3(turn * 0.05, 0, 0) + warp * 1.6));
    float lit = dot(n, SUN), day = ease(-0.16, 0.52, lit);
    float3 color = mix(mix(sea, soil, land), 1, cloud * 0.93) * (0.018 + 1.16 * day);
    color += float3(1, 0.94, 0.84) * pow(max(0.0, reflect(-SUN, n).z), 26) * (1 - land) * (1 - cloud) * 0.85;
    float towns = ease(0.60, 0.74, noise(p * 15)) * mix(1.0, ease(0.46, 0.66, noise(p * 52)), ease(40, 80, R));
    color += float3(1, 0.72, 0.34) * towns * land * (1 - ease(-0.3, 0.05, lit)) * 1.3;
    color += air * pow(1 - n.z, 2.5) * (0.08 + 1.05 * day);
    return float4(min(color, 1), 1) * (1 - ease(R - 0.7, R + 0.5, q));
}

static float ringsAt(float m) {
    float lane = noise(float2(m * 24, 1)) * 0.5 + noise(float2(m * 57, 5)) * 0.5;
    return ease(1.28, 1.34, m) * (1 - ease(2.36, 2.44, m)) * mix(0.30, 1.0, lane) * (1 - 0.9 * exp(-sq((m - 1.97) / 0.035))) * mix(0.55, 1.0, ease(1.3, 1.62, m));
}
// `open` is how far its rings are: 0 is seen from their side.
static float4 giant(float2 d, float R, float open, float turn, thread float3 &light) {
    d = turned(0.30) * d;
    float3 sun = SUN;
    sun.xy = turned(0.30) * sun.xy;
    float q = length(d);
    float2 r = float2(d.x, d.y / open);
    float m = length(r) / R, a = atan2(r.y, r.x);
    light = float3(1, 0.72, 0.52) * exp(-max(q - R, 0.0) / (R * 0.55)) * 0.20 * ease(R - 1, R + 1, q);
    // What glitters in the rings goes around, the inner parts faster. Behind it they are in its shadow.
    float grain = noise(float2(cos(a + turn * 0.5 / m), sin(a + turn * 0.5 / m)) * 9 + m * 13);
    float3 dust = mix(float3(1, 0.84, 0.60), float3(0.80, 0.62, 1), ease(1.5, 2.35, m)) * (0.55 + 0.85 * grain);
    float dark = ease(R * 1.02, R * 0.80, abs(d.x - R * 0.38 + d.y * 1.2)) * step(d.y, 0) * step(0, d.x + R * 0.4);
    float4 rings = float4(dust * (1 - 0.86 * dark), 1) * ringsAt(m) * 0.95, body = 0;
    float full = 1 - ease(R - 0.7, R + 0.5, q);
    if (full > 0) {
        float3 n = ball(d, R), p = n;
        p.xz = turned(turn * 0.30) * p.xz;
        float swirl = clouds(p * float3(1.4, 4.6, 1.4) + float3(turn * 0.03, 0, 0)), y = p.y * 6.4 + (swirl - 0.5) * 2.4;
        float band = noise(float2(y, 3)) * 0.65 + noise(float2(y * 2.7, 9)) * 0.35;
        float3 color = mix(
            mix(float3(0.62, 0.34, 0.62), float3(0.96, 0.55, 0.46), ease(0.12, 0.42, band)), mix(float3(1, 0.78, 0.52), float3(1, 0.95, 0.84), ease(0.55, 0.9, band)),
            ease(0.36, 0.62, band)
        );
        if (p.z > 0) color = mix(color, float3(0.88, 0.28, 0.24), ease(0.24, 0.15, length((p.xy - float2(0.12, 0.34)) * float2(1, 1.9))));
        float day = ease(-0.14, 0.72, dot(n, sun)), shade = ringsAt(length(float2(d.x, (d.y + R * 0.085) / open)) / R) * ease(-R * 0.1, R * 0.1, d.y);
        color = color * (0.03 + 1.12 * day) * (1 - 0.62 * shade) + float3(1, 0.62, 0.5) * pow(1 - n.z, 3) * 0.4 * day;
        body = float4(min(color, 1), 1) * full;
    }
    return d.y > 0 ? over(rings, body) : over(body, rings);
}

static float4 sun(float2 d, float R, float turn, thread float3 &light) {
    float q = length(d), out = max(q - R, 0.0) / R, fine = pow(max(R / 34, 1.0), 0.72), bold = max(sqrt(R / 40), 1.0), t = turn * 0.42;
    float2 way = d / max(q, 1e-3);
    float fire = clouds(float3(way * 2.1 * fine, out * 1.5 - t * 0.8)), hair = noise(float3(way * 9 * fine, out * 0.9 - t * 0.35)), rim = ease(R - 1.5, R + 0.8, q);
    light = mix(float3(1, 0.82, 0.46), float3(1, 0.30, 0.10), saturate(out * 1.5)) * exp(-out / (0.09 + 0.62 * pow(fire, 2.1))) * (0.6 + 1.25 * fire) * 1.35 * rim;
    light += float3(1, 0.46, 0.16) * pow(hair, 2.6) * exp(-out / 0.85) * 1.15 * rim + float3(1, 0.42, 0.15) * exp(-out / 1.5) * 0.34;
    // Arcs of fire that stand on its edge.
    for (int j = 0; j < 5; j++) {
        float go = t * 0.16 + j * 0.37, life = fract(go), at = j * 2.4 + 1.3 * floor(go), high = R * (0.16 + 0.20 * chance(j + 3)) * sin(life * PI);
        float2 c = turned(at - PI * 0.5) * (d - float2(cos(at), sin(at)) * R);
        c.x *= mix(1.35, 1.0, chance(float(j)));
        float arc = abs(length(c) - high);
        light += float3(1, 0.44, 0.14) * (exp(-arc * arc / (1.7 * bold)) * 1.5 + exp(-arc / (3.2 * bold)) * 0.35) * rim * sin(life * PI);
    }
    light += float3(1, 0.62, 0.30) * (exp(-abs(d.y) * 0.85) * exp(-abs(d.x) / (R * 2.7)) + 0.6 * exp(-abs(d.x)) * exp(-abs(d.y) / (R * 1.5))) * 0.62;
    if (q > R + 1) return 0;
    float3 n = ball(d, R), p = n;
    p.xz = turned(turn * 0.12) * p.xz;
    float cells = clouds(p * 3.6 * fine + float3(0, 0, t * 0.5)), veins = pow(1 - abs(2 * noise(p * 7.5 * fine + cells * 2.6 - t * 0.5) - 1), 3);
    float3 color = mix(float3(0.96, 0.25, 0.02), float3(1, 0.72, 0.16), ease(0.30, 0.62, cells)) + float3(1, 0.82, 0.46) * veins * 0.55;
    color = mix(color, float3(0.62, 0.10, 0.01), ease(0.66, 0.74, clouds(p * 2.2 * fine + 21)) * 0.75);
    color = mix(color, float3(1, 0.93, 0.70), pow(1 - n.z, 1.8) * 0.85) * (0.9 + 0.25 * n.z);
    return float4(min(color, 1), 1) * (1 - ease(R - 0.8, R + 0.6, q));
}

static float disc(float r, float a, float t) {
    float n = 14, turn = a / (2 * PI) * n + t * 5.2 * pow(r, -1.5) * n / (2 * PI);
    return around(float2(r * 2.3, turn), n) * 0.55 + around(float2(r * 6.1 + 9, turn * 2), n * 2) * 0.30 + around(float2(r * 13 + 4, turn * 2), n * 2) * 0.15;
}
// Light goes around it as it does around a real one: every ray is followed on its way past. `bent` is where it goes on to.
static float4 hole(float2 d, float H, float turn, thread float3 &light, thread float2 &bent) {
    float2 u = d / H * 2.598;
    float far = length(u), q = length(d);
    bent = 0;
    light = float3(1, 0.46, 0.52) * exp(-far / 4.2) * 0.34 + float3(0.56, 0.36, 1) * exp(-far / 11) * 0.26;
    // Two jets leave it along its axis.
    float w = abs(d.x + sin(d.y * 0.045 - turn * 1.6) * 1.1), up = abs(d.y) / H;
    light += mix(float3(0.72, 0.64, 1), float3(0.40, 0.52, 1), ease(1, 5, up)) * exp(-w * w / (1.6 + up * up * 2.2)) * exp(-up / 2.5) * ease(0.95, 1.5, up)
        * (0.65 + 0.5 * noise(float2(up * 3 - turn * 3.2, 2))) * 0.95;
    if (far > 11.5) return 0;
    float3 p = float3(u.x, -u.y, -13), v = float3(0, 0, 1);
    float2x2 tilt = turned(-0.165), lean = turned(-0.10);
    p.yz = tilt * p.yz;
    v.yz = tilt * v.yz;
    p.xy = lean * p.xy;
    v.xy = lean * v.xy;
    float3 spin = cross(p, v), color = 0;
    float pull = 1.5 * dot(spin, spin), full = 0;
    bool isIn = false;
    for (int i = 0; i < 84; i++) {
        float r2 = dot(p, p), r = sqrt(r2);
        if (r < 1) { isIn = true; break; }
        if (r > 14 && dot(p, v) > 0) break;
        float go = clamp(0.17 * (r - 0.7), 0.035, 1.6);
        v -= pull * p / (r2 * r2 * r) * go;
        float3 next = p + v * go;
        if (p.y * next.y < 0) {
            float3 c = mix(p, next, p.y / (p.y - next.y));
            float away = length(c.xz);
            if (away > 2.45 && away < 9.4) {
                // Its inner parts go around faster. Two pictures of that take turns, so it is never wound up.
                float x = (away - 2.45) / 6.95, a = atan2(c.z, c.x), T = 9, t1 = wrap(turn, T), t2 = wrap(turn + T * 0.5, T), s = abs(t1 / T - 0.5) * 2;
                float lace = mix(disc(away, a, t1 - T * 0.5), disc(away, a + 2, t2 - T * 0.5), s);
                float dense = ease(0, 0.07, x) * pow(1 - x, 1.35) * (0.25 + 1.5 * ease(0.22, 0.82, lace));
                float beam = 1 / (1 + sqrt(0.5 / (away - 1)) * dot(normalize(float3(c.z, 0, -c.x)), normalize(v)) * 0.92);
                float3 heat = mix(
                    mix(float3(1, 0.97, 0.92), float3(1, 0.72, 0.34), ease(0, 0.22, x)), mix(float3(1, 0.40, 0.46), float3(0.58, 0.34, 1), ease(0.45, 0.95, x)),
                    ease(0.16, 0.55, x)
                );
                color += (1 - full) * heat * dense * pow(beam, 2.7) * 1.75;
                full += (1 - full) * min(1.0, dense * 0.8);
            }
        }
        p = next;
    }
    if (!isIn) {
        bent = float2(v.x, -v.y);
        color += float3(1, 0.90, 0.80) * exp(-abs(q - H * 1.02) / (H * 0.035)) * 0.55;
    }
    return float4(min(color, 1), max(isIn ? 1.0 : full, min(1.0, max3(color.r, color.g, color.b))));
}
// Its edge is drawn four times, so that it is smooth.
static float4 smoothHole(float2 d, float H, float turn, float scale, thread float3 &light, thread float2 &bent) {
    float4 color = hole(d, H, turn, light, bent);
    float q = length(d);
    if (H > 7 && q > H * 0.9 && q < H * 1.75) {
        float3 no;
        float2 also;
        float w = 0.5 / scale;
        color += hole(d + float2(w, w * 0.5), H, turn, no, also) + hole(d + float2(-w * 0.5, w), H, turn, no, also) + hole(d + float2(w * 0.5, -w), H, turn, no, also);
        color *= 0.25;
    }
    return color;
}

// MARK: The way there

struct Room { float wide, tall, unit; };  // the window, and how large a point of the design is in it

static float3 airAt(float v, float a) {
    float3 low, middle, high;
    float f = ease(0, 1, fract(min(a, 1.9999)));
    if (a < 1) {
        high = mix(float3(0.22, 0.30, 0.66), float3(0.07, 0.25, 0.74), f);
        middle = mix(float3(0.86, 0.54, 0.68), float3(0.22, 0.54, 0.95), f);
        low = mix(float3(1, 0.80, 0.50), float3(0.66, 0.88, 1), f);
    } else {
        high = mix(float3(0.07, 0.25, 0.74), float3(0.008, 0.010, 0.040), f);
        middle = mix(float3(0.22, 0.54, 0.95), float3(0.014, 0.034, 0.130), f);
        low = mix(float3(0.66, 0.88, 1), float3(0.06, 0.26, 0.66), f);
    }
    return v < 0.55 ? mix(high, middle, v / 0.55) : mix(middle, low, (v - 0.55) / 0.45);
}
// The hills in the morning, and up through the clouds over them. `early` is how long before dawn it is.
static float3 hills(float2 p, float a, float early, Room room, float turn, float time) {
    float S = room.unit, W = room.wide, T = room.tall;
    float3 color = airAt(saturate(p.y / T), a);
    float2 at = float2(W * 0.70, T * 0.60 + (a * 90 + early * 34) * S);
    float l = length(p - at), low = 1 - ease(0.4, 1.1, a);
    color += (float3(1, 0.86, 0.56) * exp(-l / (46 * S)) * 0.55 + float3(1, 0.95, 0.80) * (1 - ease(9 * S, 10.2 * S, l))) * low;
    if (early > 0) color = mix(color, color * float3(0.20, 0.23, 0.42) + stars(p, 14, 0.34, 2, time) * (1 - ease(0.3, 0.8, p.y / T)), early);
    for (int j = 0; j < 3; j++) {
        float foot = T - (34 - 11 * j) * S + a * (110 + 90 * j) * S, x = p.x + a * 30 * j;
        float hill = foot - (clouds(float2(x * (0.009 + 0.006 * j) / S + j * 9, j * 3)) - 0.32) * (52 - 10 * j) * S;
        // Trees stand on the nearest.
        if (j == 2) hill -= sq(noise(float2(x * 0.33, 4))) * 5.5 * S;
        float3 land = j == 0 ? float3(0.66, 0.46, 0.66) : j == 1 ? float3(0.34, 0.30, 0.58) : float3(0.085, 0.115, 0.25);
        land = mix(land, float3(1, 0.72, 0.55), exp(-abs(p.x - at.x) / (90 * S)) * (0.42 - 0.14 * j)) * mix(float3(1), float3(0.22, 0.25, 0.42), early);
        color = mix(color, land, ease(-0.6, 0.8, p.y - hill) * (1 - ease(0.9, 1.1, a)));
    }
    float sea = T - 30 * S + (a - 1) * 175 * S, puff = clouds(float2(p.x * 0.015 + turn * 0.035 + a * 0.3, (p.y - sea) * 0.030 + 2)), body = (p.y - sea) / (24 * S) + (puff - 0.46) * 4.4;
    float cloud = ease(0, 0.85, body) * (1 - ease(sea + 62 * S, sea + 104 * S, p.y + (puff - 0.5) * 60 * S)) * (1 - ease(1.55, 1.95, a));
    float3 white = mix(float3(1, 0.985, 0.97), mix(float3(0.62, 0.70, 0.93), float3(0.94, 0.72, 0.80), 1 - ease(0, 0.8, a)), ease(0, 2.6, body) * 0.85);
    return mix(color, white, cloud * 0.96);
}
// The earth at night from close by: its towns, its air, a storm, and the sun that is about to rise.
static float4 orbit(float2 p, float2 c, float R, float S, float dawn, float turn, float time, thread float3 &light) {
    float2 d = p - c;
    float q = length(d), h = q - R, up = max(h, 0.0) / S, x = (p.x - dawn) / S, side = exp(-abs(x) / 190), on = ease(-1, 0.6, h);
    float3 air = mix(float3(0.14, 0.48, 1), mix(float3(0.70, 0.88, 1), float3(1, 0.80, 0.52), exp(-x * x / 4900)), saturate(side * 1.1 - 0.1));
    light = air * (exp(-up / 1.5) * (0.50 + 1.5 * side) + exp(-up / 7) * (0.20 + 0.60 * side) + exp(-up / 30) * (0.05 + 0.32 * side)) * on;
    light += float3(0.20, 0.85, 0.50) * exp(-sq((up - 8.5) / 1.6)) * 0.14 * (1 - side) * on;
    float rx = dawn - c.x;
    float2 g = (d - float2(rx, -sqrt(max(0.0, R * R - rx * rx)) - 1)) / S;
    float l = length(g);
    float3 rise = float3(1, 0.90, 0.72) * (exp(-l / 3.6) * 2.2 + exp(-l / 20) * 0.75 + exp(-abs(g.y) * 1.1) * exp(-abs(g.x) / 52) * 0.9 + exp(-abs(g.x) * 1.3) * exp(-abs(g.y) / 16) * 0.5);
    light += rise;
    if (h > 1) return 0;
    float2 v = float2(atan2(d.x, -d.y) * R / S + turn * 5, acos(saturate(q / R)) * R / S);
    float land = ease(0.45, 0.53, clouds(v * 0.0085 + 3)), many = ease(0.42, 0.72, clouds(v * 0.021 + 11)) * land;
    float2 cell = v / 4.4, f = fract(cell) - 0.5;
    float lamp = exp(-dot(f, f) * 14) * step(1 - 0.8 * many, chance(floor(cell))), roads = threads(v * 0.040 + 5, 12) + 0.7 * threads(v * 0.085 + 31, 12);
    float3 color = mix(float3(0.006, 0.014, 0.048), float3(0.016, 0.024, 0.050), land) + float3(1, 0.64, 0.26) * (many * 0.20 + roads * many * 0.85 + lamp * 1.2) * ease(8, 80, v.y);
    float cloud = ease(0.46, 0.80, clouds(float2(v.x * 0.013 + v.y * 0.004, v.y * 0.034) + clouds(v * 0.02) * 0.8));
    color = mix(color, float3(0.10, 0.15, 0.30) + air * side * 0.35, cloud * 0.55);
    color += air * exp(-v.y / mix(26.0, 62.0, side)) * (0.18 + 0.9 * side) + rise * 0.35;
    float bolt = floor(time * 1.7), here = length(v - float2(turn * 5 + (chance(bolt) - 0.5) * 520, 90 + 160 * chance(bolt + 4)));
    color += float3(0.72, 0.80, 1) * exp(-here / 13) * step(0.55, chance(bolt + 9)) * exp(-fract(time * 1.7) * 7) * (0.4 + cloud);
    return float4(min(color, 1), 1) * (1 - ease(-0.6, 0.5, h));
}
static float3 space(float2 p, float s, float2 ahead, float fast, Room room, float turn, float time) {
    float2 drift = float2(s * 40, 0);
    float a = clouds((p + drift) * 0.0085 + float2(turn * 0.010, 3)), b = clouds((p + drift * 1.4) * 0.016 + float2(9, 0) + a * 2.1);
    float3 color = mix(float3(0.012, 0.015, 0.046), float3(0.026, 0.020, 0.066), p.y / room.tall) + mistAt(s) * pow(ease(0.34, 0.88, b), 1.5) * 1.3;
    color += (stars(p + drift, 12, 0.24, 2, time) * 0.8 + stars(p + drift * 2.2 + float2(0, 40), 27, 0.42, 5, time)) * (1 - 0.6 * fast);
    if (fast > 0) color += (rush(p - ahead, s * 2.6, fast, 110, 1) + rush(p - ahead, s * 3.6, fast, 64, 20) * 1.4) * fast;
    return color;
}
// Everything that has been on the way falls into the hole.
static float3 stream(float2 d, float S, float reach, float turn) {
    float u = -d.x / reach;
    if (u < 0) return 0;
    float w = mix(3.0, 31.0, pow(u, 0.8)) * S, y = (d.y - 13 * S * sin(u * 4.6 + 0.3) * ease(0, 0.5, u)) / w, flow = u * 7 + turn * 1.5;
    float hair = noise(float2(flow, y * 2.6 + 3)) * 0.55 + noise(float2(flow * 2.1, y * 6 + 9)) * 0.45, lace = threads(float2(flow * 0.8 + 4, y * 4 + hair), 4);
    float3 color = along(float3(1, 0.90, 0.76), float3(1, 0.70, 0.36), float3(1, 0.44, 0.48), float3(0.74, 0.40, 1), float3(0.40, 0.44, 1), min(4.0, u * 6));
    return color * exp(-y * y * 1.5) * (0.20 + 1.15 * ease(0.3, 0.8, hair) + lace * 1.1) * ease(1.05, 0.35, u) * mix(1.5, 0.75, ease(0, 0.4, u));
}

// MARK: All of it

// What is seen in the window, the light that leaves it, and what comes out of it.
struct Scene { float3 inner, light; float4 outer; float beyond; };

// Something in front of all that is there already. `pops` is how much of it comes out of the window, `spills` how much of its light.
static void put(thread Scene &scene, float4 one, float3 light, float much, float pops, float spills) {
    scene.inner = (scene.inner + light * much) * (1 - one.a * much) + one.rgb * much;
    float3 glow = light + float3(1, 0.52, 0.18) * one.a * 0.5 * (1 - pops);
    scene.light = scene.light * (1 - one.a * pops) + glow * much * spills * exp(-scene.beyond / mix(20.0, 60.0, pops));
    scene.outer = over(one * pops, scene.outer);
}

// The way goes up from the hills, and then through the middle.
static float laneAt(float x, float4 way, float4 window) {
    float tall = window.w - window.y;
    return mix(window.w - 27 * tall / 116, window.y + tall * 0.5, ease(way.z, way.w, x));
}

fragment float4 flight(Corner in [[stage_in]], constant Frame &frame [[buffer(0)]]) {
    float2 P = in.at * frame.edges.xy;
    float4 window = frame.window, way = frame.way;
    float scale = frame.place.y, k = frame.place.z, stage = frame.place.w, s = max(stage, 0.0), e = s / 4, turn = frame.moment.w, time = frame.clock.x;
    bool isNight = frame.moment.y > 0.5;

    Room room = { window.z - window.x, window.w - window.y, (window.w - window.y) / 116 };
    float W = room.wide, T = room.tall, S = room.unit, fast = ease(0.06, 1, abs(frame.moment.x)), wide = ease(300, 620, W);
    float2 p = P - window.xy, d = P - float2(k, laneAt(k, way, window));

    float2 corner = abs(P - (window.xy + window.zw) * 0.5) - (window.zw - window.xy) * 0.5 + frame.place.x;
    float edge = length(max(corner, 0)) + min(max(corner.x, corner.y), 0.0) - frame.place.x, inside = 1 - ease(-0.6, 0.6, edge);
    // Nothing leaves the window before it is on its way.
    if (inside <= 0 && e <= 0.2) return 0;

    Scene scene = { 0, 0, 0, max(edge, 0.0) };
    float4 one, pit = 0;
    float3 more, glow = 0;
    float2 bent = 0, end = float2(way.y - window.x, T * mix(0.32, 0.5, ease(-1, -0.15, s - 4)));
    float H = 34 * S * exp(2.9 * (s - 4));
    if (s > 2.5) pit = smoothHole(p - end, H, turn, scale, glow, bent);
    if (inside > 0) {
        float dark = ease(0.70, 0.97, s);
        if (dark < 1) scene.inner = hills(p, min(s, 1.0) * 2, saturate(-stage / 2), room, turn, time);
        if (dark > 0) scene.inner = mix(scene.inner, space(p + bent * 46 * ease(-0.6, 0, s - 4), s, float2(W * 0.84, T * 0.36), fast, room, turn, time), dark);
    }
    if (s > 2.5) put(scene, pit, glow * ease(-1.5, -0.4, s - 4), 1, ease(-0.22, -0.06, s - 4), 1);
    if (s > 1.45) {
        float f = exp(2.9 * min(s - 3, 0.0)), u = max(s - 3, 0.0), R = 205 * S * f * (1 + 0.35 * u);
        float2 at = mix(float2(W * 0.905, T * 0.30), float2(W * mix(0.90, 0.84, wide), T + 126 * S), f) + float2(-W * 1.1 * u, 640 * S * u) * u;
        one = sun(p - at, R, turn, more);
        put(scene, one, more * mix(1.0, 0.72, f), ease(1.45, 1.8, s) * (1 - ease(0.42, 0.72, u)), 0, 0.9);
    }
    if (s > 0.82 && s < 2.85) {
        float f = exp(2.9 * min(s - 2, 0.0)), u = max(s - 2, 0.0), R = 63 * S * f * (1 + 1.1 * u), pops = ease(0.16, 0.04, abs(s - 2));
        float2 at = mix(float2(W * 0.80, T * 0.26), float2(W * 0.61, T * 0.50), f);
        at += float2(-(at.x + 3 * R), T * 0.45) * sq(u / 0.8);
        one = giant(p - at, R, 0.22 + 0.22 * u, turn, more);
        put(scene, one, more, ease(0.82, 1, s), pops, pops);
    }
    if (s > 0.55 && s < 3.4 && inside > 0) {
        // It fills the window at first, and stays behind as a small ball.
        float away = max(s - 1, 0.0), R = mix(430.0, 860.0, wide) * S * exp(-4.1 * pow(away, 0.72)), round = ease(0.03, 0.40, away);
        float2 at = mix(float2(W * 0.44, T + R - 58 * S + (1 - ease(0.55, 1, s)) * 120 * S), float2(W * mix(0.09, 0.07, wide), T * 0.74), ease(0, 0.8, away));
        float4 far = 0;
        float3 its = 0;
        one = 0;
        more = 0;
        if (round < 1) one = orbit(p, at, R, S, at.x + min(W * 0.30, R * 0.8), turn, time, more);
        if (round > 0) far = earth(p - at, R, turn, its);
        put(scene, mix(one, far, round), mix(more, its, round), ease(0.55, 0.75, s), 0, 0);
    }

    // The way behind it, the way ahead, and the levels that are still to come.
    float keep = 1 - ease(3.45, 3.85, s), eats = ease(3.35, 3.95, s);
    if (inside > 0) {
        float u = saturate((P.x - way.x) / max(k - way.x, 1.0)), off = abs(P.y - laneAt(P.x, way, window)), on = step(P.x, k) * ease(way.x - 4, way.x + 2, P.x) * (1 - pit.a);
        scene.inner += lightAt(s) * on * (exp(-off * off / 1.6) * mix(0.15, 1.1, u * u) + exp(-off / mix(3.0, 8.0, e)) * 0.5 * u * u) * mix(0.35, 1.0, keep);
        scene.inner = mix(scene.inner, 1, on * exp(-off * off / 1.2) * u * u * 0.8 * keep);
        if (eats > 0) scene.inner += stream(d, S, max(k - window.x, 1.0), turn) * eats * (1 - pit.a);
        scene.inner = mix(scene.inner, 1, (1 - on) * step(P.x, way.y - 6) * step(k, P.x) * (1 - ease(0.4, 1.1, off)) * step(0.5, fract(P.x / 7)) * 0.42);
        for (int n = 1; n < int(frame.clock.y); n++) {
            float2 stop = frame.stops[n].xy;
            scene.inner = mix(scene.inner, 1, (1 - ease(1.7, 2.6, length(P - float2(stop.x, laneAt(stop.x, way, window))))) * ease(0.3, 0.6, stop.y - stage) * 0.85);
        }
    }
    if (eats > 0) {
        // Space itself turns around the hole.
        float2 g = p - end;
        float l = length(g), a = atan2(g.y * 1.25, g.x) / (2 * PI) + 0.5, ring = l / (2.7 * S);
        float trail = pow(around(float2(ring, a * 18 - turn * 0.10), 18), 5) * 1.5 + pow(around(float2(ring * 2.3 + 40, a * 30 - turn * 0.16), 30), 7) * 1.7;
        float3 swirl = mix(float3(1, 0.62, 0.52), mix(float3(0.86, 0.46, 1), float3(0.34, 0.46, 1), ease(170, 420, l / S)), ease(60, 170, l / S))
            * trail * ease(2.6 * H, 5 * H, l) * eats * mix(0.95, 0.30, ease(100, 620, l / S));
        scene.inner += swirl * (1 - pit.a);
        scene.light += swirl * exp(-scene.beyond / 30) * 0.9;
    }
    float3 lit = spark(d, s) * keep * mix(1.0, 0.6, saturate(-stage / 2)) + blast(d, frame.moment.z);
    scene.inner += lit;
    scene.light += lit;

    float4 color = mix(over(scene.outer, shine(scene.light * ease(0.2, 0.8, e), isNight)), float4(scene.inner, 1), inside);
    float core = 4.6 * S * keep;
    if (core > 0.5) {
        float on = 1 - ease(core - 0.6, core + 0.6, length(d));
        color = float4(mix(color.rgb, 1, on), max(color.a, on));
    }
    // Nothing of it ends at a line, and nothing dark shows steps.
    float2 rim = min(P, frame.edges.xy - P);
    color = saturate(color) * ease(0, frame.edges.z, rim.x) * ease(0, frame.edges.w, rim.y);
    color.rgb += (chance(in.position.xy) - 0.5) / 255 * color.a;
    return color;
}
