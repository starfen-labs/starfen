// Which place each thing has in the sky, and what lies in a pile.
import assert from "node:assert/strict";
import { test } from "node:test";

import { count, placesOf, type Piece, type Standing } from "../../src/sky/map.ts";

const today = 1000;
const isToday = (at: number) => at >= today;
const piece = (id: string, standing: Standing, more: Partial<Piece> = {}): Piece => ({ id, standing, isGiven: false, at: today, ...more });
const site = piece("site", "working", { isGiven: true });
const photos = piece("photos", "needsYou");
const packing = piece("packing", "done");
const form = piece("form", "done", { at: today - 1 });
const morning = [site, photos, packing, form];
const four = (like: Piece) => Array.from({ length: 4 }, (_, index) => ({ ...like, id: `more_${index}` }));

test("what needs the user is nearest to them", () => {
  const places = placesOf(morning, "done", isToday);
  const slotOf = (id: string) => places.find((place) => place.pile.includes(id))?.slot;
  assert.deepEqual([slotOf("photos"), slotOf("site"), slotOf("packing")], ["lowerRight", "upperLeft", "lowerLeft"]);
  assert.deepEqual(places.find((place) => place.slot === "upperRight")?.pile, []);
  assert.ok(places.every((place) => place.pile.length < 2));
  assert.equal(places.find((place) => place.slot === "upperLeft")?.isLed, true);
  assert.equal(places.find((place) => place.slot === "lowerRight")?.isLed, false);
});

test("the sky counts what it shows, and nothing that was done before today", () => {
  const places = placesOf(morning, "working", isToday);
  assert.equal(count(places), 4);
  assert.deepEqual((["needsYou", "working", "done"] as const).map((standing) => count(places, standing)), [1, 2, 1]);
  assert.ok(!places.some((place) => place.pile.includes("form")));
  // However much there was before today, it makes no pile.
  assert.deepEqual(placesOf([...morning, ...four(form)], "working", isToday), places);
});

test("work that finds no place lies on work like it", () => {
  const places = placesOf([...morning, ...four(site)], "done", isToday);
  assert.deepEqual(places.map(({ slot, pile }) => [slot, pile.length]), [["upperRight", 0], ["lowerRight", 1], ["upperLeft", 5], ["lowerLeft", 1]]);
  assert.deepEqual(places.find((place) => place.slot === "upperLeft")?.pile, ["site", "more_0", "more_1", "more_2", "more_3"]);
  assert.equal(count(places, "working"), 5);
  // What needs the user stays nearest to them in a pile, too.
  const needs = placesOf([...morning, ...four(photos)], "done", isToday).find((place) => place.standing === "needsYou");
  assert.deepEqual([needs?.slot, needs?.pile[0], needs?.pile.length], ["lowerRight", "photos", 5]);
});

test("without a computer its place is free", () => {
  const places = placesOf([site, { ...site, id: "other" }, { ...site, id: "third" }, { ...site, id: "fourth" }], undefined, isToday);
  assert.deepEqual(places.map((place) => place.slot), ["upperLeft", "lowerLeft", "lowerRight", "upperRight"]);
  assert.deepEqual(placesOf([], undefined, isToday), []);
});
