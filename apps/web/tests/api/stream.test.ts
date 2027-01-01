import assert from "node:assert/strict";
import { test } from "node:test";

import { events, reader } from "../../src/api/stream.ts";

test("events are whole when their blank line came, however the text is cut", () => {
  const read = reader();
  assert.deepEqual(read('event: response.created\ndata: {"type":"response.created","sequence_'), []);
  assert.deepEqual(read('number":0}\n'), []);
  assert.deepEqual(read("\n: still here\n\ndata: {\"type\":\"response.output_text.delta\",\"delta\":\"Hi\",\"sequence_number\":1}\r\n\r\n"), [
    { type: "response.created", sequence_number: 0 },
    { type: "response.output_text.delta", delta: "Hi", sequence_number: 1 },
  ]);
});

test("what isn't an event is passed over", () => {
  const read = reader();
  assert.deepEqual(read("data: not json\n\ndata: [1]\n\ndata: {\"no\":\"type\"}\n\n\n"), []);
});

test("an answer's body is read to its end", async () => {
  const body = 'data: {"type":"one"}\n\ndata: {"type":"two"}\n\n';
  const seen: string[] = [];
  for await (const event of events(new Response(body))) seen.push(event.type);
  assert.deepEqual(seen, ["one", "two"]);
});

test("a stream that goes silent is given up", async () => {
  const never = new ReadableStream<Uint8Array>({ start() {} });
  await assert.rejects(async () => {
    for await (const _ of events(new Response(never), 20)) void _;
  }, /silent/);
});
