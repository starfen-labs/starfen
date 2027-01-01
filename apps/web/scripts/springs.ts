// The app's springs, as the Mac app names them, sampled into curves that CSS can run. Run
// `npm run springs` after changing one: it writes src/design/motion.css, and a test keeps them equal.
import { writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

/** A spring the way SwiftUI says it: how long one swing takes, and how much of it is damped. */
export type Spring = { name: string; response: number; damping: number; says: string };

export const springs: Spring[] = [
  { name: "spring", response: 0.5, damping: 0.68, says: "Things stretch, go a little too far, and settle." },
  { name: "bounce", response: 0.55, damping: 0.55, says: "For what should be noticed." },
  { name: "glide", response: 0.6, damping: 0.95, says: "For a page or a sheet that takes its place." },
  { name: "quick", response: 0.3, damping: 0.8, says: "For what answers a press." },
  { name: "arrive", response: 0.4, damping: 0.9, says: "For what comes into a talk: it settles without a bounce." },
  { name: "fold", response: 0.36, damping: 1, says: "For what opens and is folded away again." },
];

/** Where a spring is after `time` seconds, on its way from 0 to 1. */
export function at(spring: Spring, time: number): number {
  const speed = (2 * Math.PI) / spring.response;
  const fall = Math.exp(-spring.damping * speed * time);
  if (spring.damping >= 1) return 1 - fall * (1 + speed * time);
  const swing = speed * Math.sqrt(1 - spring.damping ** 2);
  return 1 - fall * (Math.cos(swing * time) + ((spring.damping * speed) / swing) * Math.sin(swing * time));
}

/** How long it takes until nobody sees it move any more: a thousandth of the way is left. */
export function lasts(spring: Spring): number {
  let time = 0;
  const speed = (2 * Math.PI) / spring.response;
  const left = (t: number) => Math.exp(-spring.damping * speed * t) * (spring.damping >= 1 ? 1 + speed * t : 1);
  while (left(time) > 0.001) time += 0.001;
  return time;
}

export function curve(spring: Spring, points = 32): string {
  const whole = lasts(spring);
  const places = Array.from({ length: points + 1 }, (_, index) => at(spring, (whole * index) / points));
  places[points] = 1;
  return `linear(${places.map((place) => Number(place.toFixed(4))).join(", ")})`;
}

export function css(): string {
  const lines = springs.flatMap((spring) => [
    `    /* ${spring.says} */`,
    `    --${spring.name}: ${curve(spring)};`,
    `    --${spring.name}-time: ${Math.round(lasts(spring) * 1000)}ms;`,
  ]);
  const plain = springs.map((spring) => `    --${spring.name}: cubic-bezier(0.22, 1, 0.36, 1);`);
  const still = springs.flatMap((spring) => [`      --${spring.name}: ease;`, `      --${spring.name}-time: 1ms;`]);
  return [
    "/* Written by scripts/springs.ts from the springs named there: change them there, not here. */",
    "@layer base {",
    "  :root {",
    ...plain,
    ...springs.map((spring) => `    --${spring.name}-time: ${Math.round(lasts(spring) * 1000)}ms;`),
    "    /* For what lights up under the pointer, and goes out behind it. */",
    "    --hover-time: 150ms;",
    "  }",
    "",
    "  /* Safari before 17.2 doesn't know linear(), and a transition naming it would be dropped whole. */",
    "  @supports (transition-timing-function: linear(0, 1)) {",
    "    :root {",
    ...lines.map((line) => `  ${line}`),
    "    }",
    "  }",
    "",
    "  @media (prefers-reduced-motion: reduce) {",
    "    :root {",
    ...still,
    "      --hover-time: 1ms;",
    "    }",
    "  }",
    "}",
    "",
  ].join("\n");
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  writeFileSync(new URL("../src/design/motion.css", import.meta.url), css());
}
