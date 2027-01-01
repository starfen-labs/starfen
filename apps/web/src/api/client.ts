// How every request to the server is made: with the device's key and a new proof, the server's
// own words when it refuses, and answers that are kept while they stay the same.

import { proof } from "./proof.ts";
import type { Pair } from "./proof.ts";

/** What this browser is to a server: a key pair of its own, and the key it was given for it. */
export type Device = { pair?: Pair; key?: string };

/** The server said no, or couldn't be reached. `status` is 0 when no answer came at all. */
export class Failure extends Error {
  status: number;
  code: string | null;
  param: string | null;
  /** How many seconds to wait before asking again, if the server said so. */
  wait: number | null;

  constructor(message: string, status: number, code: string | null = null, param: string | null = null, wait: number | null = null) {
    super(message);
    this.name = "Failure";
    this.status = status;
    this.code = code;
    this.param = param;
    this.wait = wait;
  }

  /** Whether the server is away, and nothing is wrong with what was asked. */
  get isAway(): boolean {
    return this.status === 0 || this.status === 502 || this.status === 503 || this.status === 504;
  }

  /** Whether this browser's key counts no more: it was removed, lay idle too long, or was never there. */
  get isLocked(): boolean {
    return (this.status === 401 && this.code === "invalid_api_key") || this.status === 421;
  }
}

export type Query = Record<string, string | number | boolean | undefined>;

export type How = {
  query?: Query;
  /** A value that is sent as JSON. */
  body?: unknown;
  /** Anything else to send as it is: a form with files, or a file's own bytes. */
  raw?: BodyInit;
  headers?: Record<string, string>;
  signal?: AbortSignal;
  /** Asks without the key, as one who isn't let in yet does. */
  bare?: boolean;
};

/** The two numbers every answer carries: what the server speaks, and the oldest it still understands. */
export type Protocol = { speaks: number; least: number };

export type Around = {
  origin: string;
  /** The address that proofs name, where the page asks through another one, as it does in development. */
  names?: string;
  fetch: typeof fetch;
  device: () => Device;
  now?: () => number;
  /** Told when the server refused this browser's key. */
  locked?: (why: Failure) => void;
  heard?: (protocol: Protocol) => void;
};

export type Client = {
  /** Sends a request and gives the answer as it came, for streams and files. Throws a Failure if it was refused. */
  send(method: string, path: string, how?: How): Promise<Response>;
  /** Asks for JSON. An answer that didn't change since the last time is the very same value. */
  ask<T>(method: string, path: string, how?: How): Promise<T>;
  /** The whole address of a path, with what is asked. */
  address(path: string, query?: Query): string;
  /** The headers that let one request in, for the few that the browser's older ways have to send. */
  signed(method: string, path: string): Promise<Record<string, string>>;
};

const kept = 256;

export function connect(around: Around): Client {
  const now = around.now ?? Date.now;
  // How far the server's clock is from this one. A proof from another time counts for nothing.
  let skew = 0;
  const answers = new Map<string, { tag: string; value: unknown }>();

  function address(path: string, query?: Query): string {
    const url = new URL(path, around.origin);
    for (const [name, value] of Object.entries(query ?? {})) {
      if (value !== undefined) url.searchParams.set(name, String(value));
    }
    return url.href;
  }

  /** The address as the server itself knows it: a proof counts only for that one. */
  function proven(url: string): string {
    return around.names === undefined ? url : around.names + url.slice(around.origin.length);
  }

  async function once(method: string, url: string, how: How, extra: Record<string, string>): Promise<Response> {
    const headers = new Headers({ ...how.headers, ...extra });
    const { pair } = around.device();
    const key = how.bare ? undefined : around.device().key;
    if (pair) {
      const made = { method, url: proven(url), now: now() + skew };
      headers.set("DPoP", await proof(pair, key === undefined ? made : { ...made, key }));
    }
    if (key !== undefined) headers.set("Authorization", `${pair ? "DPoP" : "Bearer"} ${key}`);
    let body: BodyInit | null = how.raw ?? null;
    if (how.body !== undefined) {
      headers.set("Content-Type", "application/json");
      body = JSON.stringify(how.body);
    }
    let answer: Response;
    try {
      answer = await around.fetch(url, { method, headers, body, signal: how.signal ?? null, cache: "no-store", credentials: "omit" });
    } catch (error) {
      if (error instanceof DOMException && error.name === "AbortError") throw error;
      throw new Failure("Starfen can’t be reached right now.", 0, "away");
    }
    const date = Date.parse(answer.headers.get("date") ?? "");
    if (!Number.isNaN(date)) skew = date - now();
    const speaks = Number(answer.headers.get("starfen-protocol"));
    const least = Number(answer.headers.get("starfen-min-protocol"));
    if (speaks > 0) around.heard?.({ speaks, least: least > 0 ? least : speaks });
    return answer;
  }

  async function refusal(answer: Response): Promise<Failure> {
    const wait = Number(answer.headers.get("retry-after"));
    let message = `The server answered ${answer.status}.`;
    let code: string | null = null;
    let param: string | null = null;
    try {
      const told = ((await answer.json()) as { error?: { message?: unknown; code?: unknown; param?: unknown } }).error;
      if (typeof told?.message === "string") message = told.message;
      if (typeof told?.code === "string") code = told.code;
      if (typeof told?.param === "string") param = told.param;
    } catch {
      // Files and folders answer in other ways than JSON, or with nothing: the number has to do.
    }
    return new Failure(message, answer.status, code, param, wait > 0 ? wait : null);
  }

  async function send(method: string, path: string, how: How = {}, extra: Record<string, string> = {}): Promise<Response> {
    const url = address(path, how.query);
    let answer = await once(method, url, how, extra);
    if (answer.ok || answer.status === 304 || answer.status === 207) return answer;
    let failure = await refusal(answer);
    // The clocks were apart, and the answer told by how much: once more, with the server's time.
    if (failure.code === "invalid_dpop_proof" && !(how.raw instanceof ReadableStream)) {
      answer = await once(method, url, how, extra);
      if (answer.ok || answer.status === 304 || answer.status === 207) return answer;
      failure = await refusal(answer);
    }
    if (failure.isLocked && !how.bare) around.locked?.(failure);
    throw failure;
  }

  async function ask<T>(method: string, path: string, how: How = {}): Promise<T> {
    const url = address(path, how.query);
    const reads = method === "GET";
    const known = reads ? answers.get(url) : undefined;
    const answer = await send(method, path, how, known ? { "If-None-Match": known.tag } : {});
    if (answer.status === 304 && known) return known.value as T;
    if (answer.status === 204) return undefined as T;
    const value = (await answer.json()) as T;
    const tag = answer.headers.get("etag");
    if (reads && tag !== null) {
      answers.delete(url);
      answers.set(url, { tag, value });
      // The oldest goes when there are too many: a Map keeps them in the order they came.
      if (answers.size > kept) answers.delete(answers.keys().next().value ?? url);
    }
    return value;
  }

  async function signed(method: string, path: string): Promise<Record<string, string>> {
    const device = around.device();
    const headers: Record<string, string> = {};
    if (device.pair) {
      const made = { method, url: proven(address(path)), now: now() + skew };
      headers["DPoP"] = await proof(device.pair, device.key === undefined ? made : { ...made, key: device.key });
    }
    if (device.key !== undefined) headers["Authorization"] = `${device.pair ? "DPoP" : "Bearer"} ${device.key}`;
    return headers;
  }

  return { send, ask, address, signed };
}
