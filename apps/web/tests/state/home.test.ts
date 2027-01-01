import assert from "node:assert/strict";
import { test } from "node:test";

import type { Conversation, Machine } from "../../src/api/wire.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const inBrowser = new Map([["starfen.home", JSON.stringify("/Users/mia")]]);
Object.assign(globalThis, { location: new URL("http://127.0.0.1/") });
Object.defineProperty(globalThis, "localStorage", {
  value: { getItem: (key: string) => inBrowser.get(key) ?? null, setItem: (key: string, value: string) => void inBrowser.set(key, value) },
});
const { homePath, machine, talks } = await import("../../src/state/home.ts");
const { rows } = await import("../../src/state/works.ts");

test("folders are named from the home of last time, until the computer tells where it is", () => {
  const work = { id: "conv_one", object: "conversation", created_at: 1, metadata: { agent: "codex", workspace: `/Users/mia/${s("folders.project")}` } };
  talks.set([work as unknown as Conversation]);
  const drawn: (string | undefined)[] = [rows.get().get("conv_one")?.folder];
  rows.subscribe(() => drawn.push(rows.get().get("conv_one")?.folder));
  machine.set({ home: "/Users/mia", agents: {} } as unknown as Machine);
  assert.deepEqual([homePath.get(), drawn], ["/Users/mia", [`~/${s("folders.project")}`]], "Nothing is drawn anew when it is as it was.");
  machine.set({ home: "/srv/mia", agents: {} } as unknown as Machine);
  assert.deepEqual([drawn.length, inBrowser.get("starfen.home")], [2, JSON.stringify("/srv/mia")]);
});
