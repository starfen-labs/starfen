import assert from "node:assert/strict";
import { test } from "node:test";

import { Drawing, Wrong, clean } from "../../src/kit/drawing.ts";
import { Look } from "../../src/kit/look.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const now = 1_798_048_000_000;
/** A picture of one circle, with something more in it or around it. */
const picture = (inside = "", root = 'viewBox="0 0 100 100"') => `<svg xmlns="http://www.w3.org/2000/svg" ${root}><circle cx="50" cy="50" r="40" fill="orange"/>${inside}</svg>`;
const why = (does: () => unknown): string => {
  try {
    does();
  } catch (error) {
    if (error instanceof Wrong) return error.message;
    throw error;
  }
  return "";
};
const drawn = (svg: string, seconds?: number) => Drawing.read({ svg, ...(seconds !== undefined && { seconds }) }, now).look;

test("what is drawn is kept", () => {
  const { svg, left } = clean(s("agent.look"));
  assert.deepEqual(left, []);
  assert.ok(svg.startsWith('<svg class="" viewBox="0 0 100 100">') && svg.endsWith("</svg>"));
  assert.ok(svg.includes("@keyframes nod") && svg.includes('<ellipse class="eye" cx="36" cy="54" fill="#1c1917" rx="4" ry="5.5"></ellipse>'));
  // Cleaning what is clean changes nothing.
  assert.equal(clean(svg).svg, svg);
});

test("a picture is taken out of what is written around it", () => {
  assert.equal(clean(`Here it is:\n\`\`\`svg\n<?xml version="1.0"?>\n${picture()}\n\`\`\`\n`).svg, clean(picture()).svg);
  assert.equal(clean(picture("<!-- a circle --><text>a &amp; b &#60; &#x63;<![CDATA[ <d>]]></text>")).svg, `${clean(picture()).svg.slice(0, -6)}<text>a &amp; b &lt; c &lt;d&gt;</text></svg>`);
});

test("what runs or loads is left out", () => {
  const evil = "https://evil.example/a";
  const all: [inside: string, named: string, gone: string][] = [
    ["<script>alert(1)</script>", "script", "alert"],
    ["<foreignObject><div>hi</div></foreignObject>", "foreignObject", "div"],
    [`<image href="${evil}.png" width="9" height="9"/>`, "image", "evil"],
    [`<a href="${evil}"><rect width="9" height="9"/></a>`, "a", "evil"],
    ['<rect width="9" height="9" onclick="alert(1)"/>', "onclick", "alert"],
    [`<use href="${evil}.svg#b"/>`, "href", "evil"],
    ['<use xlink:href="//evil.example/a.svg#b"/>', "xlink:href", "evil"],
    [`<rect width="9" height="9" fill="url(${evil}.svg#b)"/>`, "fill", "evil"],
    [`<rect width="9" height="9" style="fill: url('${evil}')"/>`, "", "evil"],
    ['<rect width="9" height="9"><set attributeName="xlink:href" to="javascript:alert(1)"/></rect>', "set", "javascript"],
    [`<rect width="9" height="9"><animate attributeName="fill" values="red;url( 'javascript:alert(1)' )"/></rect>`, "values", "javascript"],
    [`<style>@import url(${evil}.css); circle { fill: red }</style>`, "", "evil"],
    // An escape that would spell `url` is no escape any more, and what it named is no address.
    [`<style>circle { background: u\\72l(${evil}.png) }</style>`, "", "\\"],
    [`<style>circle { background: u\\72l(${evil}.png) }</style>`, "", "://"],
    [`<style>/* a */ circle { fill: url(  "${evil}" ) } /* b</style>`, "", "evil"],
    // What is left around something that went spells nothing new.
    ["<style>circle { fill: urldata:(//evil.example/a.png) }</style>", "", "url("],
    ['<style>@im@import;port "//evil.example/a.css";</style>', "", "@import"],
    [`<feImage href="${evil}.png"/>`, "feImage", "evil"],
    [`<iframe src="${evil}"/>`, "iframe", "evil"],
  ];
  for (const [inside, named, gone] of all) {
    const { svg, left } = clean(picture(inside));
    assert.ok(!svg.toLowerCase().includes(gone), svg);
    assert.ok(svg.includes("<circle"));
    if (named !== "") assert.deepEqual(left, [named]);
  }
});

test("what stays inside the picture is kept", () => {
  const { svg, left } = clean(picture(
    '<defs><linearGradient id="g"><stop offset="0" stop-color="red"/></linearGradient><filter id="f"><feGaussianBlur stdDeviation="2"/></filter></defs>' +
      "<style>svg.thinking #r { fill: url(#g); animation: spin 2s linear infinite } @keyframes spin { to { transform: rotate(360deg) } }</style>" +
      `<rect id="r" width="9" height="9" fill="url(#g)" filter="url( '#f' )"><animateTransform attributeName="transform" type="rotate" from="0 5 5" to="360 5 5" dur="4s" repeatCount="indefinite"/></rect>` +
      '<use href="#r" x="20"/>',
  ));
  assert.deepEqual(left, []);
  for (const kept of ["linearGradient", "feGaussianBlur", 'fill="url(#g)"', `filter="url( '#f' )"`, "animateTransform", '<use href="#r"', "fill: url(#g)", "@keyframes spin", "rotate(360deg)"]) assert.ok(svg.includes(kept), kept);
});

test("a picture needs its box", () => {
  assert.ok(clean(picture("", 'width="64px" height="48"')).svg.startsWith('<svg class="" viewBox="0 0 64 48">'));
  assert.ok(clean(picture("", 'class="fox" viewBox="0,0 24.5 24.5" width="900" preserveAspectRatio="xMidYMid slice"')).svg.startsWith('<svg class="fox" viewBox="0 0 24.5 24.5" preserveAspectRatio="xMidYMid slice">'));
  for (const root of ["", 'viewBox="0 0 0 100"', 'viewBox="0 0 100"', 'viewBox="0 0 a 100"']) assert.match(why(() => clean(picture("", root))), /viewBox/);
});

test("what is no picture isn't shown", () => {
  assert.match(why(() => clean('<svg viewBox="0 0 9 9"><g><script>1</script></g></svg>')), /nothing in it to see/);
  assert.match(why(() => clean(picture(" ".repeat(200_000)))), /too long/);
  assert.match(why(() => clean(picture("<g/>".repeat(3000)))), /too much/);
  assert.match(why(() => clean(picture("<g>".repeat(60) + "</g>".repeat(60)))), /too much/);
  const broken = ["", "a fox", '<svg viewBox="0 0 9 9"><circle r="4"></svg>', '<html><svg viewBox="0 0 9 9"><circle r="4"/></html></svg>', '<svg viewBox="0 0 9 9"><circle r=4/></svg>', '<svg viewBox="0 0 9 9"><circle r="4" r="5"/></svg>'];
  // What a document defines for itself is cut off with all that comes before the picture.
  for (const one of [...broken, `<!DOCTYPE svg [<!ENTITY a "aaaaaaaaaa">]>${picture("<text>&a;</text>")}`]) assert.match(why(() => clean(one)), /can't be read as an SVG/, one);
});

test("an agent's own words become a look, with a round of one to eight seconds", () => {
  const { look, left } = Drawing.read({ svg: s("agent.look"), seconds: 2 }, now);
  assert.deepEqual([look.seconds, look.drawnAt, left], [2, now, []]);
  assert.deepEqual([undefined, 90, 0].map((seconds) => drawn(picture(), seconds).seconds), [4, 8, 1]);
  assert.match(why(() => Drawing.read({ seconds: 2 }, now)), /`svg` is missing/);
  // What is left at the server is the same look on the user's other devices.
  assert.deepEqual(Look.read(JSON.parse(JSON.stringify(Look.state(look)))), look);
});

test("what the page offers tells whether it drew itself already", () => {
  const [first, again] = [Drawing.functions(false), Drawing.functions(true)];
  assert.deepEqual(first.map((one) => one.name), ["set_look", "see_look"]);
  assert.deepEqual(again.map((one) => one.name), Drawing.names);
  assert.ok(first[0]?.description.includes("You have none yet") && again[0]?.description.includes("You have one now"));
  // A server cuts off what is longer.
  assert.ok(again.every((one) => one.type === "function" && one.description.length < 4000));
  for (const [mood] of Look.told) assert.ok(first[0]?.description.includes(`\`${mood}\``));
});

test("what the agent hears says how it came out", () => {
  const look = drawn(picture("<style>svg.thinking circle { fill: red }</style>"), 2.5);
  assert.equal(Drawing.told(look, [], 0.5), "It's shown now, wherever you are in this app. It holds still. It has a look of its own for: thinking.");
  const moves = drawn(picture("<style>@keyframes a { to { opacity: 0 } }</style>"), 2.5);
  assert.match(Drawing.told(moves, ["script"], 0.03), /rounds of 2.5 seconds.*Only 3%.*Left out.*script/);
  assert.match(Drawing.seen(undefined, "🦊", undefined), /your emoji 🦊/);
  assert.match(Drawing.seen(undefined, "", undefined), /Starfen's mark/);
  assert.deepEqual(JSON.parse(Drawing.seen(look, "", { mood: "glad", until: now })), { drawn: "2026-12-23", seconds: 2.5, state: "glad", svg: look.svg });
});

test("an agent says how it is for a while", () => {
  const look = drawn(picture("<style>svg.celebrating circle { fill: red } svg.thinking circle { fill: blue }</style>"));
  const said = (given: unknown, of: Look | undefined = look) => Drawing.feeling(given, of, now);
  const minutes = (count: number) => ({ mood: "celebrating", until: now + count * 60_000 });
  assert.deepEqual(said({ state: "celebrating" }), minutes(30));
  assert.deepEqual(said({ state: " Celebrating", minutes: 5 }), minutes(5));
  assert.deepEqual(said({ state: "celebrating", minutes: 1e9 }), minutes(1440));
  // Nothing, and the state of rest, are as usual again.
  for (const usual of [{}, { state: "" }, { state: "resting" }]) assert.equal(said(usual), undefined);
  assert.match(why(() => Drawing.feeling({ state: "celebrating" }, undefined, now)), /`set_look`/);
  assert.match(why(() => said({ state: "thinking" })), /by itself/);
  assert.match(why(() => said({ state: "dancing" })), /It has: celebrating.*svg\.dancing/);
  assert.match(why(() => said({ state: "<b>" })), /one word/);
  assert.equal(Drawing.felt(undefined, now), "You look as usual again.");
  assert.equal(Drawing.felt(minutes(1), now), "You look `celebrating` now, for a minute, whenever you have nothing else to do.");
});
