// How a time is told: by a clock with a time zone and a now of its own, so that it reads the same wherever a test runs.
import assert from "node:assert/strict";
import { test } from "node:test";

import { Clock } from "../../src/kit/clock.ts";
import { Demo } from "./demo.ts";

const day = 86_400_000;
/** Thursday, 24 December 2026, 9:41. */
const clock: Clock = { timeZone: Demo.timeZone, now: Demo.now };

test("a length of time is short", () => {
  const rows: [number, string][] = [[0.4, "0 s"], [40, "40 s"], [60, "1 min"], [749, "12 min"], [3600, "1 h"], [7800, "2 h 10 min"], [-5, "0 s"]];
  for (const [seconds, text] of rows) assert.equal(Clock.span(seconds), text);
});

test("a time is told by how long ago it was", () => {
  // 15:00 on a Thursday.
  const now = 1_798_095_600_000;
  const [taipei, utc]: Clock[] = [{ timeZone: "Asia/Taipei", now }, { timeZone: "UTC", now }];
  assert.ok(taipei && utc);
  assert.equal(Clock.ago(taipei, now - 20_000), "just now");
  assert.equal(Clock.ago(taipei, now - 50 * 60_000), "50 min ago");
  assert.equal(Clock.ago(taipei, now - (3 * 3600 + 60) * 1000), "3 h ago");
  assert.equal(Clock.ago(taipei, now - 16 * 3_600_000), "yesterday");
  assert.equal(Clock.ago(taipei, now - 3 * day), Clock.shortDay(taipei, now - 3 * day));
  // Of what is older, the year says which day it was.
  assert.equal(Clock.ago(taipei, now - 400 * day), "Nov 19, 2025");
  // Each time zone has its own day, also after another one was asked.
  assert.equal(Clock.ago(utc, now - 400 * day - 9 * 3_600_000), "Nov 18, 2025");
  assert.ok(Clock.time(taipei, now) === "15:00" && Clock.time(utc, now) === "07:00");
});

test("a time close to now is said as people do", () => {
  const near = (days: number) => Clock.near(clock, Demo.at(16, 0) + days * day);
  assert.ok(near(0) === "today at 16:00" && near(1) === "tomorrow at 16:00" && near(-1) === "yesterday at 16:00");
  assert.ok(near(3) === "on Sunday at 16:00" && near(-3) === "on December 21 at 16:00" && near(7) === "on December 31 at 16:00");
  // What comes today needs no day, and what comes later isn't to be taken for today's.
  const [tea, later] = [Demo.at(16, 0), Demo.at(16, 0) + day];
  assert.ok(Clock.then(clock, tea) === "at 16:00" && Clock.then(clock, later) === "tomorrow at 16:00");
  assert.ok(Clock.soon(clock, tea) === "at 16:00" && Clock.soon(clock, later) === "tomorrow" && Clock.soon(clock, later + 2 * day) === "on Sunday");
});

