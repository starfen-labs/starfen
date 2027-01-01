// What the server says, as it says it. Times are whole seconds since 1970. An id is only ever
// compared, never taken apart.

export type Listed<T> = { object: "list"; data: T[]; first_id?: string | null; last_id?: string | null; has_more?: boolean; version?: string };

export type Removed = { id: string; deleted: boolean };
/** `revoked` is false where OpenAI couldn't be told that an account was signed out. */
export type SignedOut = Removed & { revoked: boolean | null };

export type Key = {
  id: string;
  object: "key";
  name: string;
  platform: string | null;
  kind: "device" | "script";
  scopes: string[];
  address: string | null;
  from: string | null;
  added_by: string | null;
  created_at: number;
  last_used_at: number | null;
  expires_at: number | null;
  current: boolean;
};

export type Pairing = {
  id: string;
  object: "pairing";
  status: "waiting" | "claimed" | "approved" | "denied" | "expired";
  address: string;
  trusted: boolean;
  scopes: string[];
  created_at: number;
  expires_at: number;
  device: { name: string; platform: string | null; from: string | null; bound: boolean } | null;
  check: string | null;
  code?: string;
  link?: string;
  qr?: string;
};

export type Claim = { object: "pairing.claim"; claim?: string; check?: string | null; expires_at?: number; status?: string };

/** What a claim becomes once it was allowed: the key, told this once, and whose it is. */
export type Joined = Key & { key: string; server?: { id: string; name: string } };

export type Task = {
  id: string;
  description: string;
  kind?: "command" | "agent";
  command?: string;
  status: "queued" | "in_progress" | "waiting" | "scheduled" | "failed" | "completed";
  started_at?: number;
  conversation?: string;
};

export type Doing = {
  name: string;
  status: "working" | "waiting" | "idle" | "asleep";
  response: string | null;
  error?: { code: string; message: string };
  background: Task[];
};

export type Quota = {
  plan: string;
  cost: number;
  limits: { window: "session" | "week" | "month" | "extra"; model: string | null; used: number; resets_at: number | null }[];
};

/** What an agent tells of itself in one conversation, once it is awake. */
export type View = Doing & {
  version?: string;
  model?: string;
  effort?: string;
  models?: { id: string; name: string; description: string; efforts: string[]; is_default: boolean }[];
  context?: { used: number; limit: number };
  commands?: { name: string; description: string; hint: string; aliases: string[] }[];
  workspace?: string;
  folders?: string[];
  workspace_trashed_at?: number;
  quota?: Quota;
  /** The files that it always has in mind, by their whole paths. */
  instructions?: { path: string }[];
};

export type Conversation = { id: string; object: "conversation"; created_at: number; metadata: Record<string, string>; agent?: View };

export type Part =
  | { type: "input_text"; text: string }
  | { type: "input_image"; file_id?: string; image_url?: string; detail?: string }
  | { type: "input_file"; file_id?: string; filename?: string; letters?: number }
  | { type: "output_text"; text: string };

/** One thing in a conversation. Only `id` and `type` are sure: each kind has fields of its own. */
export type Item = { id: string; type: string; status?: string; at?: number } & Record<string, unknown>;

export type Answer = {
  id: string;
  object: "response";
  created_at: number;
  completed_at: number | null;
  status: "in_progress" | "completed" | "failed" | "cancelled" | "incomplete";
  error: { code: string; message: string } | null;
  incomplete_details: { reason: string } | null;
  model: string;
  conversation: { id: string } | null;
  output: Item[];
};

export type Mode = { id: string; name: string; description: string };

export type Model = {
  id: string;
  object: "model";
  owned_by: string;
  name: string;
  instructions: string;
  resume: string;
  sign_in: string;
  site: string;
  permissions: Mode[];
  changes_at_once: boolean;
};

export type Choice = { id: string; name: string; about: string; provider: string; model: string; label: string; efforts: string[]; ready: boolean };

/** An area of what the Personal Agent may do. `level` is how far: only look, ask first, or decide by itself. */
export type Scope = { id: string; name: string; description: string; on: boolean; level: "look" | "ask" | "free"; tools: { id: string; name: string; on: boolean; changes: boolean; always: boolean }[] };

/** The Personal Agent, as `GET /v1/models/personal` tells it. */
export type Personal = Model & {
  /** What it is called, what it calls the user, and its sign: nothing until the two were introduced. */
  called: string | null;
  calls: string | null;
  emoji: string | null;
  conversation: string;
  ready: boolean;
  computer: string | null;
  next: { at: number; since: number; title: string } | null;
  models: Choice[];
  /** What it may do, area by area, and how far. */
  scopes: Scope[];
  /** How it remembers: the present way, those it still takes over from, and all there are. */
  memory?: { way: string; chosen: boolean; from: string[]; ways: { id: string; name: string; about: string; folder: string }[] };
  settings: { effort?: string; memory?: string; models: string[]; strong: string[]; fast: string[] } & Record<string, unknown>;
};

export type Machine = {
  object: "machine";
  version: string;
  home: string;
  time_zone: string | null;
  host_time_zone: string;
  agents: Record<string, { on: boolean; led: boolean; permissions: string; model: string | null; effort: string | null; name: string; installed: boolean; modes: Mode[] }>;
  others: string[];
  folders: string[];
  at_once: number;
  workspaces: { on: boolean; keep_days: number };
  shared: string | null;
  tailscale: { on: boolean; address: string | null; problem: string | null; fix: "open" | "get" | null };
  network: { on: boolean; address: string | null; here: string | null; paused: boolean; problem: string | null };
  /** What a new computer of the Personal Agent's own gets, what one can be here, and when all are copied. */
  computers?: { size: Size; smallest: Size; largest: Size; backups: { on: boolean; at: string; keep_days: number }; files: string };
};

export type Size = { cpus: number; memory_gb: number; disk_gb: number };

/** A computer of the Personal Agent's own, as `GET /v1/computers` tells of it. */
export type ComputerTold = {
  id: string;
  object: "computer";
  name: string;
  image: string;
  status: "stopped" | "preparing" | "starting" | "running" | "stopping" | "failed";
  progress: { doing: string; percent: number | null } | null;
  error: string | null;
  has_screen: boolean;
  size: Size;
  folders: { path: string; writable: boolean }[];
  /** When it was copied, in seconds, the newest first. */
  backups: number[];
  /** Whose turn it is, and what the agent asks for if it handed it over. */
  controlled_by: "agent" | "user";
  request: string | null;
  stops_after: { anchor: string; minutes: number } | null;
};

/** What a computer can begin with. */
export type Image = { id: string; object: "image"; name: string; description: string };

export type Provider = {
  id: string;
  name: string;
  kind: "api" | "chatgpt";
  status: "ready" | "signed-out" | "failed";
  problem: string | null;
  models: { id: string; name: string; about: string; efforts: string[]; context: number | null; is_default: boolean }[];
  account?: string;
  url?: string;
  has_key?: boolean;
};

export type Upload = { id: string; object: "file"; bytes: number; created_at: number; filename: string; purpose: string; path: string };

export type State<T = unknown> = { id: string; object: "state"; value?: T; version: number; updated_at: number };

export type Hit = { id: string; object: "search.result"; conversation: string; title: string; role: string; at: number; text: string };

export type Session = {
  id: string;
  object: "session";
  created_at: number;
  updated_at: number;
  version: number;
  metadata: Record<string, string>;
  agent: { name: string; status: "working" | "waiting" | "idle"; background: Task[]; workspace: string; app: string | null; process: number | null };
};
