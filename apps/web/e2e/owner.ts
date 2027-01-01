// The owner of a scratch server, who asks it over its own socket: no key, and everything is allowed.
// Only for the checks here. `STARFEN_SOCKET` names the socket of a server that was started for them.
import { request } from "node:http";

const socket = process.env["STARFEN_SOCKET"];

/** Asks the scratch server as its owner, and gives the answer as it was parsed. */
export function owner<T>(method: string, path: string, body?: unknown): Promise<T> {
  if (!socket) throw new Error("STARFEN_SOCKET has to name the socket of a scratch server.");
  return new Promise((done, fail) => {
    const sent = body === undefined ? undefined : JSON.stringify(body);
    const asking = request({ socketPath: socket, method, path, headers: sent === undefined ? {} : { "content-type": "application/json" } }, (answer) => {
      let text = "";
      answer.setEncoding("utf8");
      answer.on("data", (piece: string) => (text += piece));
      answer.on("end", () => {
        if ((answer.statusCode ?? 500) >= 400) fail(new Error(`${method} ${path}: ${answer.statusCode} ${text}`));
        else done((text === "" ? undefined : JSON.parse(text)) as T);
      });
    });
    asking.on("error", fail);
    asking.end(sent);
  });
}

/** A code that lets a browser in without anybody's yes, as `starfen open` makes one. */
export async function code(): Promise<string> {
  return (await owner<{ code: string }>("POST", "/v1/pairings", { trusted: true })).code;
}

/** Ends what the Personal Agent is still at, such as a question that an earlier check left open. Gives its talk. */
export async function quiet(): Promise<string> {
  const { conversation } = await owner<{ conversation: string }>("GET", "/v1/models/personal");
  const { agent } = await owner<{ agent?: { response?: string | null } }>("GET", `/v1/conversations/${conversation}`);
  if (agent?.response) await owner("POST", `/v1/responses/${agent.response}/cancel`).catch(() => undefined);
  return conversation;
}

/** Puts out every browser of an earlier check, so that only those of this one are there. */
export async function alone(): Promise<void> {
  const { data } = await owner<{ data: { id: string }[] }>("GET", "/v1/keys");
  // One that let others in takes them along, so some are gone before their turn.
  for (const key of data) await owner("DELETE", `/v1/keys/${key.id}`).catch(() => undefined);
}
