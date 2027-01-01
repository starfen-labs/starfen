// The computers that the Personal Agent has for itself: virtual machines where Starfen runs. What
// one shows comes over a line of its own, which speaks VNC.

import { address, ask, device, part, send, signed } from "./here.ts";
import type { ComputerTold, Image } from "./wire.ts";

const one = (id: string, what = "") => `/v1/computers/${part(id)}${what}`;

export const computers = (signal?: AbortSignal) => ask<{ data: ComputerTold[] }>("GET", "/v1/computers", signal ? { signal } : {});

/** What a new one can begin with. The first is what most people want. */
export const images = () => ask<{ data: Image[] }>("GET", "/v1/images");

/** Makes one that is the Personal Agent's own from then on. The answer comes at once, and it tells how far it is. */
export const makeComputer = () => ask<ComputerTold>("POST", "/v1/computers", { body: { agent: "personal" } });

export const changeComputer = (id: string, changes: Partial<Pick<ComputerTold, "name" | "size" | "folders">>) =>
  ask<ComputerTold>("POST", one(id), { body: changes });

export const deleteComputer = (id: string) => send("DELETE", one(id));

export const startComputer = (id: string) => ask<ComputerTold>("POST", one(id, "/start"), { body: {} });
export const stopComputer = (id: string) => ask<ComputerTold>("POST", one(id, "/stop"), { body: {} });

/** Puts back how it was at one of its `backups`. It has to be off, and how it is now is copied first. */
export const restoreComputer = (id: string, backup: number) => ask<ComputerTold>("POST", one(id, "/restore"), { body: { backup } });

export const giveTurn = (id: string, by: "agent" | "user") => ask<ComputerTold>("POST", one(id, "/control"), { body: { by } });

/** Writes text there in any language, which the keys of a keyboard alone can't. */
export const writeThere = (id: string, text: string) => ask<ComputerTold>("POST", one(id, "/actions"), { body: { actions: [{ type: "type", text }] } });

/** Opens the line to its screen. A browser can't add headers there, so the key and its proof go where it can say something. */
export async function screenOf(id: string): Promise<WebSocket> {
  const path = one(id, "/screen");
  const { DPoP } = await signed("GET", path);
  const { key } = device.get();
  const said = ["binary"];
  if (key !== undefined) said.push(`openai-insecure-api-key.${key}`);
  if (DPoP !== undefined) said.push(`starfen-dpop.${DPoP}`);
  const socket = new WebSocket(address(path).replace(/^http/, "ws"), said);
  socket.binaryType = "arraybuffer";
  return socket;
}
