// One conversation as it is shown, kept true while it is open: its newest part first, an answer as
// it comes, and what the agent asks until the user decided.

import { Failure } from "../api/client.ts";
import { events } from "../api/stream.ts";
import * as api from "../api/talks.ts";
import type { Answer, Conversation, Item, Session } from "../api/wire.ts";
import { note } from "./notes.ts";
import { Attachment } from "../kit/attachment.ts";
import { StarfenClient } from "../kit/client.ts";
import { Decided } from "../kit/decided.ts";
import { Elsewhere } from "../kit/elsewhere.ts";
import { date, double, list } from "../kit/json.ts";
import { Live } from "../kit/live.ts";
import type { LiveHistory } from "../kit/live.ts";
import { LiveTurn, OpenNeeds } from "../kit/liveturn.ts";
import type { StreamEvent, TurnEnd } from "../kit/liveturn.ts";
import { equal, some } from "../kit/swift.ts";
import { Work, WorkItem, WorkItemKind, WorkState } from "../kit/work.ts";
import type { FileChange, Giver } from "../kit/work.ts";
import { said as asInput } from "./drafts.ts";
import type { Given } from "./drafts.ts";
import { doneHere, offered, perform } from "./drawing.ts";
import { fen, fenName, homePath, reach, talks } from "./home.ts";
import { placeForStream } from "../platform/streams.ts";
import { soon } from "./live.ts";
import { store } from "./store.ts";
import type { Store } from "./store.ts";
import { openToo, there } from "./there.ts";
import type { There } from "./there.ts";
import { afterTurn, along } from "./usage.ts";
import { asSet } from "./works.ts";

export type Talk = {
  id: string;
  at: "asking" | "there" | "wrong";
  /** Why it can't be read, if it can't. */
  says: string;
  work: Work;
  /** When some of what stands in it was said. Only some things tell. */
  times: Readonly<Record<string, number>>;
  /** What a line is drawn by, where the server calls the same thing something else later. */
  keys: Readonly<Record<string, string>>;
  /** The marks where the talk began afresh: nothing from before them is in the agent's mind. */
  afresh: ReadonlySet<string>;
  /** What the agent asks, until all of it has an answer. */
  needs: OpenNeeds;
  readsEarlier: boolean;
  /** Why nothing could be said, where the server names it by a code: no model, or one that is signed out. */
  problem?: { code: string; message: string };
  /** What waits to be said until the agent can hear it. */
  queued: readonly { text: string; given: readonly Given[] }[];
  /** Since when the turn in sight goes on, for the stopwatch. */
  since?: number;
};

type Inner = {
  talk: Store<Talk>;
  /** The newest state. The store follows it at the next frame while an answer streams. */
  now: Talk;
  flush: number | undefined;
  /** How many views have it open. */
  open: number;
  /** Counts the reads, so that one that began before something newer is dropped. */
  round: number;
  /** Everything of it that was read so far, the oldest first. */
  raw: Item[];
  /** Where that was read, and from what on the next page further back is asked. */
  source: string;
  oldest: string | undefined;
  hasMore: boolean;
  /** The page further back that is being read. */
  reading: Promise<void> | undefined;
  /** The calls of a turn that began before all that was read, read back from its first item: they count for what changed. */
  turn: { from: string; items: Item[] } | undefined;
  /** What was said here and changed since that was read, as the stream told it. */
  fresh: Item[];
  /** The calls whose changes were put back. */
  undone: Set<string>;
  conversation: Conversation | undefined;
  following: string | undefined;
  /** The response to follow once the one before it was heard to its end. */
  next: string | undefined;
  /** Done when everything that was said so far reached the server. */
  sending: Promise<unknown>;
  /** The response whose end was seen here: what the list says of it is nothing new. */
  settled: string | undefined;
  /** Whether it begins afresh right now: until that is done, nothing of the old talk is read again. */
  clears: boolean;
  /** Whether this page is at what the agent called of it, and the last call whose answer the server wouldn't take. */
  performs: boolean;
  refused: string;
  stream: AbortController | undefined;
  /** What the list of conversations said of it when it was last looked at, and what was told of it in another app. */
  mark: string;
  markThere: string;
  unwatch: (() => void) | undefined;
};

const all = new Map<string, Inner>();
let mine = 0;

/** The talk in which the user answered last what an agent asked. */
export const answered = store("");

const empty = (id: string): Work => Work.make({ id, title: "", agent: "", folder: "", project: "", state: WorkState.idle });

function inner(id: string): Inner {
  let found = all.get(id);
  if (!found) {
    const now: Talk = { id, at: "asking", says: "", work: empty(id), times: {}, keys: {}, afresh: new Set(), needs: OpenNeeds.none(), readsEarlier: false, queued: [] };
    found = { talk: store(now), now, flush: undefined, open: 0, round: 0, raw: [], source: id, oldest: undefined, hasMore: false, reading: undefined, turn: undefined, fresh: [], undone: new Set(), conversation: undefined, following: undefined, next: undefined, sending: Promise.resolve(), settled: undefined, clears: false, performs: false, refused: "", stream: undefined, mark: "", markThere: "", unwatch: undefined };
    all.set(id, found);
  }
  return found;
}

/** The talk of a conversation. Nothing is asked until a view opens it. */
export function talkOf(id: string): Store<Talk> {
  return inner(id).talk;
}

/** Changes what is shown. While an answer streams, the page hears of it once a frame, and not for every letter. */
function put(id: string, next: Talk | ((now: Talk) => Talk), atOnce = true): Talk {
  const kept = inner(id);
  kept.now = typeof next === "function" ? next(kept.now) : next;
  if (atOnce || typeof requestAnimationFrame !== "function" || document.hidden) {
    if (kept.flush !== undefined) cancelAnimationFrame(kept.flush);
    kept.flush = undefined;
    kept.talk.set(kept.now);
  } else if (kept.flush === undefined) {
    kept.flush = requestAnimationFrame(() => {
      kept.flush = undefined;
      kept.talk.set(kept.now);
    });
  }
  return kept.now;
}

/** Who speaks for a conversation: the agent that the server knows it by. */
export function modelOf(id: string): string {
  if (fen.get()?.conversation === id) return "personal";
  const kept = inner(id);
  const listed = talks.get().find((one) => one.id === id)?.metadata["agent"];
  return kept.conversation?.metadata["agent"] ?? listed ?? kept.now.work.agent;
}

function giver(conversation: Conversation): Giver | undefined {
  if (!conversation.metadata["given_by"]) return undefined;
  return { name: fenName.get(), emoji: fen.get()?.emoji ?? "" };
}

const markOf = (one: Conversation | undefined) =>
  one ? [one.agent?.status, one.agent?.response, one.metadata["title"], one.metadata["model"], one.metadata["effort"], one.metadata["permissions"], one.agent?.background?.length].join("|") : "";

/** How it stands in another app, if it is open there: a session of its own, or a conversation that is at work there too. */
function elsewhere(id: string): There | undefined {
  const own = there.get().get(id);
  if (own) return own;
  const too = openToo().get(id);
  return too?.standing === "done" ? undefined : too;
}

const markThere = (one: There | undefined) => (one ? `${one.session.version}|${one.session.agent.status}|${one.standing}|${one.session.agent.background.length}` : "");

/** A session as if it were a conversation of this list. */
const likeOurs = (session: Session): Conversation => ({ ...session, object: "conversation", agent: { ...session.agent, response: null } });

/** It was closed where it was open. What was read of it stays, for whoever still looks at it. */
function closed(id: string): void {
  put(id, ({ since: _, ...now }) => (now.at === "there" ? { ...now, work: Elsewhere.close(now.work) } : { ...now, at: "wrong", says: "It isn’t open in another app any more." }));
}

/** What a conversation tells of itself, around the things that the talk shows already. */
function outlined(work: Work, conversation: Conversation): Work {
  const outline = Live.work(conversation, homePath.get(), giver(conversation));
  const busy = conversation.agent?.status === "working";
  // What the talk saw end is surer than what the list says a moment later.
  const state = busy && !WorkState.isWorking(work.state) ? outline.state : work.items.length === 0 && !busy ? outline.state : work.state;
  const { items, checkpoints, changes, hasEarlier, startedAfresh } = work;
  return { ...outline, items, checkpoints, changes, hasEarlier, startedAfresh, isSketch: false, state, wentWrong: work.wentWrong || outline.wentWrong };
}

const isSaid = (item: Item) => item.type === "message" && item["role"] === "user";
/** The Personal Agent changes no files of the user's, so what it changed is never counted. */
const isWork = (id: string) => fen.get()?.conversation !== id;

/** The calls of the turn that began before all that was read. Read back from an item that isn't there any more, they tell nothing. */
const back = ({ raw, turn }: Inner): readonly Item[] => (turn && raw.some((item) => item.id === turn.from) ? turn.items : []);

/** What was read as the kit tells it: its lines, its points, and what changed since the last of them, or since another. */
function told(kept: Inner, since?: string): LiveHistory {
  const { conversation, undone } = kept;
  const place = conversation?.agent?.workspace ?? conversation?.metadata["workspace"] ?? "";
  const still = (item: Item) => (undone.has(item.id) ? { ...item, action: { ...(item["action"] as object), changes: [] } } : item);
  return Live.history([...kept.raw, ...kept.fresh].map(still), place, homePath.get(), {
    isGiven: Boolean(conversation?.metadata["given_by"]), isBeginning: !kept.hasMore, before: back(kept).map(still), ...some("since", since),
  });
}

/** Tells anew how many files changed since the user last spoke. */
async function count(id: string): Promise<void> {
  if (!isWork(id)) return;
  const kept = inner(id);
  const [round, first] = [kept.round, kept.raw[0]];
  if (kept.hasMore && first && !kept.raw.some(isSaid) && !kept.raw.some((item) => item.id === kept.turn?.from)) {
    const turn: Item[] = [];
    // A turn of more than a thousand things is told by the latest of them.
    for (let after: string | null | undefined = first.id, pages = 0; after && pages < 10; pages += 1) {
      const page: Awaited<ReturnType<typeof api.items>> | undefined = await api.items(kept.source, { after, limit: 100 }).catch(() => undefined);
      if (!page || round !== kept.round) return;
      const said = page.data.findIndex(isSaid);
      turn.push(...(said < 0 ? page.data : page.data.slice(0, said + 1)).filter((item) => isSaid(item) || item.type === "mcp_call"));
      after = said < 0 && page.has_more ? page.last_id : undefined;
    }
    kept.turn = { from: first.id, items: turn.reverse() };
  }
  const { checkpoints, changes } = told(kept);
  if (equal([checkpoints, changes], [kept.now.work.checkpoints, kept.now.work.changes])) return;
  put(id, (now) => ({ ...now, work: { ...now.work, checkpoints, changes } }));
}

/** What changed since a point that isn't the latest. */
export const changesSince = (id: string, point: string): FileChange[] => told(inner(id), point).changes;

/** The files are as they were at this point again, so nothing that came after it counts any more. */
export function wereBack(id: string, point: string): void {
  const kept = inner(id);
  const items = [...back(kept), ...kept.raw, ...kept.fresh];
  for (const item of items.slice(items.findIndex((one) => one.id === point) + 1)) if (item.type === "mcp_call") kept.undone.add(item.id);
  void count(id);
}

/** The newest of what was said and done, back to where it meets what was read before. */
async function newest(kept: Inner, source: string): Promise<Pick<Inner, "source" | "raw" | "oldest" | "hasMore">> {
  const before = source === kept.source ? kept.raw : [];
  let [raw, after]: [Item[], string | undefined] = [[], undefined];
  for (;;) {
    const page = await api.items(source, after === undefined ? {} : { after, limit: 100 });
    raw = [...[...page.data].reverse(), ...raw];
    const meets = raw[0] ? before.findIndex((item) => item.id === raw[0]?.id) : -1;
    if (meets >= 0) return { source, raw: [...before.slice(0, meets), ...raw], oldest: kept.oldest, hasMore: kept.hasMore };
    const [last, hasMore] = [page.last_id ?? undefined, page.has_more ?? false];
    // So far back, and what was read before isn't there: the list is another one now.
    if (before.length === 0 || !hasMore || last === undefined || raw.length > before.length + 200) return { source, raw, oldest: last, hasMore };
    after = last;
  }
}

/** After a turn that was followed here, the talk keeps what it showed. What the agent tells of itself is read again, and what it changed. */
async function settle(id: string): Promise<void> {
  const kept = inner(id);
  const round = kept.round;
  try {
    const [conversation, read] = await Promise.all([api.conversation(id).then(asSet), isWork(id) ? newest(kept, id) : undefined]);
    if (round !== kept.round) return;
    kept.conversation = conversation;
    kept.mark = markOf(conversation);
    along(conversation);
    if (isWork(id)) afterTurn(modelOf(id), id);
    // An agent may not have written down yet what it just did. Then what the stream told of it has to do.
    const knew = new Set(kept.raw.map((item) => item.id));
    if (read?.raw.some((item) => isSaid(item) && !knew.has(item.id))) Object.assign(kept, read, { fresh: [] });
    put(id, (now) => ({ ...now, work: outlined(now.work, conversation) }));
    void count(id);
    const response = conversation.agent?.response ?? undefined;
    // A newer answer took over, as when the user said more while it worked.
    if (conversation.agent?.status === "working" && response && response !== kept.settled) void follow(id, response);
    else void later(id);
  } catch {
    // The loop of the page says when the server is away, and reads again when it is back.
  }
}

/** Keeps the lines that are the same things as before under the keys they were drawn by. */
function keysAfter(old: readonly WorkItem[], read: readonly WorkItem[], keys: Readonly<Record<string, string>>): Record<string, string> {
  const words = (item: WorkItem) => (item.kind.kind === "said" || item.kind.kind === "answer" || item.kind.kind === "thought" ? `${item.kind.kind}:${item.kind.text.trim()}` : undefined);
  const has = new Set(read.map((item) => item.id));
  const left = old.filter((item) => !has.has(item.id) && words(item) !== undefined);
  const known = new Set(old.map((item) => item.id));
  const next: Record<string, string> = {};
  for (const item of read) {
    const kept = keys[item.id];
    if (kept !== undefined) next[item.id] = kept;
    if (known.has(item.id)) continue;
    const at = left.findIndex((one) => words(one) === words(item));
    if (at < 0) continue;
    const [same] = left.splice(at, 1);
    if (same) next[item.id] = keys[same.id] ?? same.id;
  }
  return next;
}

/** Where the talk began afresh: a summing up that kept nothing. */
function afreshOf(raw: readonly Item[], before: ReadonlySet<string>): ReadonlySet<string> {
  const found = raw.filter((item) => item.type === "compaction" && double(item, "tokens", "after") === 0).map((item) => item.id);
  return found.length === before.size && found.every((id) => before.has(id)) ? before : new Set(found);
}

function timesOf(raw: readonly Item[], before: Readonly<Record<string, number>>): Record<string, number> {
  const times: Record<string, number> = {};
  for (const item of raw) {
    const at = date(item, "at");
    if (at !== undefined) times[item.id] = at;
  }
  // What was said here a moment ago has its time from this page, until the server tells one.
  for (const [id, at] of Object.entries(before)) if (id.startsWith("mine-")) times[id] = at;
  return times;
}

/** Whether something was said in a talk that is open and not read yet. What is read then stands above it. */
const isEarly = (kept: Inner): boolean => kept.now.at === "asking" && kept.now.work.items.length > 0 && kept.open > 0 && !kept.clears;

/** Reads the conversation and its newest part again, and goes on with whatever it is doing. */
async function read(id: string): Promise<void> {
  const kept = inner(id);
  if (kept.clears) return;
  const round = ++kept.round;
  const beside = elsewhere(id);
  kept.markThere = markThere(beside);
  const isSession = StarfenClient.isSession(id);
  if (isSession && !beside) return closed(id);
  // While it is at work in another app, that session tells what it does there.
  const source = beside?.session.id ?? id;
  try {
    const reads = Promise.all([isSession && beside ? likeOurs(beside.session) : api.conversation(id).then(asSet), newest(kept, source)]);
    // What is said before the talk is there goes after that, so it is surely not among what was read.
    if (kept.now.at === "asking") kept.sending = Promise.allSettled([kept.sending, reads]);
    const [conversation, latest] = await reads;
    if (round !== kept.round) {
      if (!isEarly(kept)) return;
      Object.assign(kept, latest, { conversation, mark: markOf(conversation) });
      return putAbove(id);
    }
    // Of an agent that keeps no history, what the stream told is all there is.
    Object.assign(kept, latest, { fresh: latest.raw.length === 0 ? kept.fresh : [], conversation, mark: markOf(conversation) });
    if (!isSession) along(conversation);
    const response = conversation.agent?.response ?? undefined;
    // An answer that is followed here is over once its stream says so, also when its agent was quicker.
    const follows = response !== undefined && kept.following === response;
    const status = follows ? "working" : conversation.agent?.status;
    const outline = Live.work(conversation, homePath.get(), giver(conversation));
    const history = told(kept);
    // An agent may not have written down yet what it just did. Then what the stream told stays in sight.
    const was = kept.now.at === "there" ? kept.now.work : undefined;
    // It goes on in another session, and that one is empty: it began afresh, here or elsewhere.
    const begins = kept.raw.length === 0 && !follows && was !== undefined && was.session !== "" && was.session !== outline.session;
    const shown = was && kept.raw.length === 0 && !begins ? was.items.filter((item) => !item.id.startsWith("mine-") && !item.id.startsWith("queued-")) : [];
    const mine = shown.length > 0 ? kept.now.work.items : history.items;
    let work: Work = {
      ...outline, items: mine, checkpoints: history.checkpoints, changes: history.changes, hasEarlier: kept.hasMore, isSketch: false,
      startedAfresh: begins || (was?.startedAfresh ?? false),
    };
    // After a fresh start nothing is done yet: it waits for what comes first.
    if (work.startedAfresh && work.items.length === 0 && status !== "working" && status !== "waiting") work = Work.withState(work, WorkState.idle);
    if (follows || (shown.length > 0 && status !== "working" && status !== "waiting")) work = Work.withState(work, kept.now.work.state);
    if (history.progress && WorkState.isWorking(work.state)) work = Work.withState(work, WorkState.working("Working", history.progress));
    if (beside && !follows) work = Elsewhere.take(work, beside.session, { now: Date.now(), before: beside.stands });
    let needs = OpenNeeds.none();
    if (status === "waiting" && response) {
      const answer = await api.response(response);
      if (round !== kept.round) return;
      const ended = LiveTurn.end(work, answer, homePath.get(), Date.now(), doneHere(id));
      work = ended.work;
      if (ended.end.kind === "waits") needs = ended.end.needs;
    }
    const before = kept.now;
    // What is on its way to the server isn't in what was read yet: it stays at the end.
    const coming = before.work.items.filter((item) => item.id.startsWith("mine-") && !work.items.some((one) => one.id === item.id || Decided.says(one, item.kind.kind === "said" ? item.kind.text : "\u0000")));
    const sent = status === "working" && !isSession ? coming : [];
    work = { ...work, items: [...work.items, ...sent] };
    const isSame = OpenNeeds.isSame(needs, before.needs);
    put(id, {
      ...before,
      at: "there",
      says: "",
      work,
      times: timesOf(kept.raw, before.times),
      keys: keysAfter(before.work.items, work.items, before.keys),
      afresh: afreshOf(kept.raw, before.afresh),
      needs: isSame ? before.needs : needs,
      ...(WorkState.isWorking(work.state) ? { since: beside?.stands.busySince ?? before.since ?? Date.now() } : {}),
    });
    if (!WorkState.isWorking(work.state)) put(id, ({ since: _, ...rest }) => rest);
    void count(id);
    if (status === "working" && response) void follow(id, response);
    else {
      stopFollowing(kept);
      void later(id);
      void performs(id);
    }
  } catch (error) {
    if (round !== kept.round && !isEarly(kept)) return;
    // While the server is away, what was read stays as it was. The loop of the page tries again.
    if (kept.now.at === "there") return;
    put(id, (now) => ({ ...now, at: "wrong", says: error instanceof Error ? error.message : "It can’t be read right now." }));
  }
}

function stopFollowing(kept: Inner): void {
  kept.stream?.abort();
  kept.stream = undefined;
  kept.following = undefined;
  kept.next = undefined;
}

/** What is said goes out one after the other, so that it arrives in the order it was said. */
function inTurn<T>(kept: Inner, send: () => Promise<T>): Promise<T> {
  const sent = kept.sending.then(send);
  kept.sending = sent.catch(() => undefined);
  return sent;
}

const wait = (time: number) => new Promise((done) => setTimeout(done, time));

/** Follows a response as it comes. A stream that breaks is taken up again where it stopped. */
async function follow(id: string, response: string): Promise<void> {
  const kept = inner(id);
  if (kept.following === response || kept.next === response) return;
  if (kept.following !== undefined) {
    // The user spoke into an answer. It is heard to its end first, which comes at once.
    kept.next = response;
    await wait(3000);
    if (kept.next !== response) return;
  }
  stopFollowing(kept);
  const stop = new AbortController();
  [kept.stream, kept.following] = [stop, response];
  const over = await placeForStream();
  if (stop.signal.aborted) return over?.();
  if (!over) {
    // So many are followed already. This one is read again and again until there is a place.
    stopFollowing(kept);
    setTimeout(() => void (kept.open > 0 && kept.following === undefined && read(id)), 2000);
    return;
  }
  await hears(id, response, stop).finally(over);
}

async function hears(id: string, response: string, stop: AbortController): Promise<void> {
  const kept = inner(id);
  let seen: number | undefined;
  for (let tries = 0; tries < 6 && !stop.signal.aborted; tries += 1) {
    try {
      const answer = await api.follow(response, stop.signal, seen);
      const ahead = Date.now() - (Date.parse(answer.headers.get("date") ?? "") || Date.now());
      for await (const event of events(answer)) {
        if (stop.signal.aborted) return;
        tries = 0;
        // Whoever opens the page in the middle of an answer sees how long it takes already.
        const began = (event["response"] as Partial<Answer> | undefined)?.created_at;
        if (began !== undefined && began * 1000 + ahead < (kept.now.since ?? 0) - 2000) put(id, (now) => ({ ...now, since: began * 1000 + ahead }), false);
        if (typeof event.sequence_number === "number") seen = event.sequence_number;
        const taken = LiveTurn.take(kept.now.work, event as StreamEvent, homePath.get(), Date.now(), doneHere(id));
        if (taken.work !== kept.now.work) put(id, (now) => ({ ...now, work: taken.work }), false);
        const done = event.type === "response.output_item.done" ? (event["item"] as Item) : undefined;
        if (done && list(done, "action", "changes").length > 0) {
          kept.fresh.push(done);
          void count(id);
        }
        if (taken.end.kind !== "none") return ended(id, taken.end);
      }
    } catch (error) {
      if (stop.signal.aborted) return;
      // A response that the server doesn't know any more is over: what came of it is in the conversation.
      if (error instanceof Failure && error.status === 404) break;
    }
    await wait(Math.min(900 * 2 ** tries, 8000));
  }
  if (stop.signal.aborted) return;
  kept.following = undefined;
  void read(id);
}

/** Begins afresh, with an empty mind. Nothing of the talk stays in sight: its agent keeps that as a session of its own. */
export async function startOver(id: string): Promise<void> {
  const kept = inner(id);
  const before = kept.now;
  kept.round += 1;
  kept.clears = true;
  stopFollowing(kept);
  put(id, ({ problem: _, ...now }) => ({ ...now, work: Work.withState({ ...now.work, items: [], checkpoints: [], changes: [], hasEarlier: false, startedAfresh: true }, WorkState.idle), afresh: new Set(), needs: OpenNeeds.none(), queued: [] }));
  try {
    const { id: response } = await inTurn(kept, () => api.say({ model: modelOf(id), conversation: id, input: "/clear" }));
    // What was read of the old talk counts no more, and the end of this one is waited for out of sight.
    Object.assign(kept, { raw: [], fresh: [], turn: undefined, undone: new Set(), settled: response });
    for (let tries = 0; tries < 60; tries += 1) {
      if ((await api.response(response)).status !== "in_progress") break;
      await wait(500);
    }
    soon();
  } catch (error) {
    put(id, before);
    note(error instanceof Error ? error.message : "It couldn’t begin afresh right now.", { wrong: true });
  }
  kept.clears = false;
  void read(id);
}

/** A response ended. The talk stays as the stream told it, with what the agent asks at its end. */
function ended(id: string, end: TurnEnd): void {
  const kept = inner(id);
  const next = kept.next;
  kept.settled = kept.following;
  [kept.following, kept.stream, kept.next] = [undefined, undefined, undefined];
  put(id, (now) => {
    const { since: _, ...rest } = now;
    // One that waits for this page alone goes on right after that, and its time with it.
    if (end.kind === "waits") return { ...(OpenNeeds.next(end.needs) ? rest : now), needs: end.needs };
    return end.kind === "steered" ? now : rest;
  });
  if (end.kind === "waits") void performs(id);
  soon();
  if (next !== undefined) void follow(id, next);
  else void settle(id);
}

/** Does what the agent called of this page, and tells it what came of that. Nobody is asked for these. */
async function performs(id: string): Promise<void> {
  const kept = inner(id);
  const { calls } = kept.now.needs;
  if (kept.performs || calls.length === 0 || calls.some((call) => call.id === kept.refused)) return;
  kept.performs = true;
  try {
    for (const call of OpenNeeds.open(kept.now.needs)) {
      // The user may say something meanwhile, and then the agent waits for this no more.
      const isOver = () => !OpenNeeds.open(kept.now.needs).some((one) => one.id === call.id);
      const output = await perform(call, isOver);
      if (isOver()) return;
      put(id, (now) => ({ ...now, needs: OpenNeeds.put(now.needs, output, call.id) }));
    }
    const input = OpenNeeds.input(kept.now.needs);
    if (!input) return;
    const { id: response } = await inTurn(kept, () => api.say({ model: modelOf(id), conversation: id, input, functions: offered(id) }));
    put(id, (now) => ({ ...now, needs: OpenNeeds.none() }));
    soon();
    void follow(id, response);
  } catch (error) {
    // While the server is away, what was done is kept, and told once the talk is read again.
    if (!(error instanceof Failure) || error.isAway) return;
    // Another app was quicker, or the user went on: the agent waits for this no more.
    kept.refused = calls[0]?.id ?? "";
    put(id, (now) => ({ ...now, needs: OpenNeeds.none() }));
    void read(id);
  } finally {
    kept.performs = false;
  }
}

/** Says what waited until the agent could hear it. */
async function later(id: string): Promise<void> {
  const kept = inner(id);
  const [first, ...rest] = kept.now.queued;
  if (!first || WorkState.isWorking(kept.now.work.state) || OpenNeeds.next(kept.now.needs)) return;
  put(id, (now) => ({ ...now, queued: rest, work: { ...now.work, items: now.work.items.filter((item) => !item.id.startsWith("queued-")) } }));
  await say(id, first.text, first.given);
}

/** Opens a talk for a view, and keeps it true until the view lets go. */
export function open(id: string): () => void {
  const kept = inner(id);
  kept.open += 1;
  if (kept.open === 1) {
    void read(id);
    // Another app tells more of it than the list of conversations does.
    const unwatch = there.subscribe(() => markThere(elsewhere(id)) !== kept.markThere && void read(id));
    // The list tells when something happened that nobody here caused.
    const unlist = talks.subscribe(() => {
      const one = talks.get().find((talk) => talk.id === id);
      const mark = markOf(one);
      if (!one || mark === kept.mark) return;
      kept.mark = mark;
      const [status, response] = [one.agent?.status, one.agent?.response ?? undefined];
      // The stream of the response that is followed tells more than the list does.
      if (status === "working" && response === kept.following) return;
      // And of one whose end was seen here, the list knows nothing new but how the agent is set.
      if (status !== "working" && response !== undefined && response === kept.settled) {
        kept.conversation = one;
        put(id, (now) => ({ ...now, work: outlined(now.work, one) }));
        return;
      }
      void read(id);
    });
    // An answer that was lost with the server is followed again once it is back, wherever it is by then.
    const unreach = reach.subscribe(() => reach.get() === "fine" && kept.following === undefined && void read(id));
    kept.unwatch = () => (unwatch(), unlist(), unreach());
  }
  return () => {
    kept.open -= 1;
    if (kept.open > 0) return;
    kept.unwatch?.();
    kept.unwatch = undefined;
    stopFollowing(kept);
    kept.round += 1;
  };
}

/** Reads again what a talk shows, as after the page was away for a while. */
export function refresh(id: string): void {
  if (inner(id).open > 0) void read(id);
}

/** Says something in a conversation. False if it couldn't be said: then the words stay where they were typed. */
export async function say(id: string, text: string, given: readonly Given[]): Promise<boolean> {
  const kept = inner(id);
  const before = kept.now;
  // Words instead of a press on a card allow nothing: the agent hears them, and asks again if it must.
  if (OpenNeeds.next(before.needs)) return decide(id, (needs) => OpenNeeds.leave(needs, text), text);
  const local = `mine-${++mine}`;
  const files = given.flatMap((one) => (one.upload ? [Attachment.make({ id: `${local}.${one.id}`, file: one.upload.id, name: one.name, isPicture: one.isPicture })] : []));
  const works = WorkState.isWorking(before.work.state);
  const line = WorkItem.make(local, WorkItemKind.said(text, works), files);
  kept.round += 1;
  // From here on, what changes is counted anew.
  kept.fresh.push({ id: local, type: "message", role: "user", content: [{ type: "input_text", text }] });
  // Work that begins with these words was never read: what the list knows of it has to do until its agent is awake.
  const listed = kept.conversation ?? talks.get().find((one) => one.id === id);
  put(id, (now) => {
    const { problem: _, ...rest } = now;
    const known = now.at !== "there" && listed ? outlined(now.work, listed) : now.work;
    const work = Work.withState({ ...known, items: [...known.items, line] }, works ? known.state : WorkState.working("Thinking"));
    return { ...rest, at: now.at === "asking" && kept.open > 0 ? "asking" : "there", says: "", work, needs: OpenNeeds.none(), times: { ...now.times, [local]: Date.now() }, since: now.since ?? Date.now() };
  });
  void count(id);
  try {
    const answer = await inTurn(kept, () => api.say({ model: modelOf(id), conversation: id, input: asInput(text, given), functions: offered(id) }));
    soon();
    void follow(id, answer.id);
    return true;
  } catch (error) {
    const without = (now: Talk): Talk => ({ ...now, needs: before.needs, work: { ...now.work, items: now.work.items.filter((item) => item.id !== local), state: works ? now.work.state : before.work.state } });
    kept.fresh = kept.fresh.filter((item) => item.id !== local);
    void count(id);
    if (error instanceof Failure && error.code === "conversation_locked") {
      // Its agent can't hear anything while it works. The words wait, and go when it is done.
      put(id, (now) => ({ ...without(now), queued: [...now.queued, { text, given }], work: { ...without(now).work, items: [...without(now).work.items, { ...line, id: `queued-${local}` }] } }));
      return true;
    }
    put(id, (now) => {
      const { since: _, ...rest } = without(now);
      return works ? without(now) : rest;
    });
    if (error instanceof Failure && (error.code === "model_missing" || error.code === "model_signed_out")) {
      put(id, (now) => ({ ...now, problem: { code: error.code ?? "", message: error.message } }));
    } else note(error instanceof Error ? error.message : "It couldn’t be said right now.", { wrong: true });
    return false;
  }
}

/** Stops what the agent does right now: the answer that the talk knows of, or else the one that the list does. */
export async function stop(id: string, known = ""): Promise<void> {
  const response = inner(id).now.work.response ?? inner(id).conversation?.agent?.response ?? known;
  if (!response) return;
  try {
    await api.cancel(response);
    soon();
  } catch (error) {
    note(error instanceof Error ? error.message : "It couldn’t be stopped.", { wrong: true });
  }
}

/** Takes one decision. Once nothing waits any more, all of them go to the agent together. */
async function decide(id: string, change: (needs: OpenNeeds) => OpenNeeds, words = ""): Promise<boolean> {
  const kept = inner(id);
  const before = kept.now;
  const needs = change(before.needs);
  let work = Decided.note(before.work, needs, Date.now());
  const next = OpenNeeds.next(needs);
  if (next) {
    put(id, { ...before, needs, work: LiveTurn.show(work, next) });
    return true;
  }
  const input = OpenNeeds.input(needs);
  if (!input) return false;
  kept.round += 1;
  if (words !== "") work = { ...work, items: [...work.items.filter((item) => !Decided.isAnswer(item.id)), WorkItem.make(`mine-${++mine}`, WorkItemKind.said(words, false))] };
  work = Work.withState({ ...work, items: work.items.filter((item) => item.kind.kind !== "need") }, WorkState.working("Working"));
  put(id, { ...before, needs: OpenNeeds.none(), work, since: Date.now() });
  answered.set(id);
  try {
    const answer = await inTurn(kept, () => api.say({ model: modelOf(id), conversation: id, input, functions: offered(id) }));
    soon();
    void follow(id, answer.id);
    return true;
  } catch (error) {
    put(id, before);
    note(error instanceof Error ? error.message : "It couldn’t be told right now.", { wrong: true });
    return false;
  }
}

/** The three things a card's buttons do. Nothing else ever gives a permission. */
export const allow = (id: string, need: string, always = false, changing?: unknown) => decide(id, (needs) => OpenNeeds.allow(needs, need, always, changing));
export const deny = (id: string, need: string) => decide(id, (needs) => OpenNeeds.deny(needs, need));
export const answer = (id: string, need: string, words: string) => decide(id, (needs) => OpenNeeds.answer(needs, need, words));

/** Puts what was read further back above what is shown. */
function putAbove(id: string): void {
  const kept = inner(id);
  const history = told(kept);
  put(id, (now) => {
    const items = Live.joined(now.work.items, history.items);
    return { ...now, at: "there", readsEarlier: false, work: { ...now.work, items, checkpoints: history.checkpoints, changes: history.changes, hasEarlier: kept.hasMore }, times: timesOf(kept.raw, now.times), keys: keysAfter(now.work.items, items, now.keys), afresh: afreshOf(kept.raw, now.afresh) };
  });
}

/** Reads a page from further back, and puts it above what is shown. */
export function earlier(id: string, limit = 20): Promise<void> {
  const kept = inner(id);
  kept.reading ??= before(id, limit).finally(() => (kept.reading = undefined));
  return kept.reading;
}

/** Reads further back until something is there, as far as anybody would wait for. Gives back whether it is. */
export async function readTo(id: string, item: string): Promise<boolean> {
  const kept = inner(id);
  const isThere = () => kept.raw.some((one) => one.id === item) || kept.fresh.some((one) => one.id === item);
  // What was said here a moment ago has the server's name once the newest part is read again.
  if (!isThere() && kept.now.work.items.some((one) => one.id.startsWith("mine-"))) await read(id);
  for (let pages = 0; pages < 50 && kept.hasMore && !isThere(); pages += 1) {
    const [oldest, reads] = [kept.oldest, kept.reading !== undefined];
    await earlier(id, 100);
    if (kept.oldest === oldest && !reads) break;
  }
  return isThere();
}

async function before(id: string, limit: number): Promise<void> {
  const kept = inner(id);
  if (!kept.hasMore || kept.oldest === undefined) return;
  put(id, (now) => ({ ...now, readsEarlier: true }));
  const round = kept.round;
  try {
    const page = await api.items(kept.source, { after: kept.oldest, limit });
    if (round !== kept.round) return void put(id, (now) => ({ ...now, readsEarlier: false }));
    const known = new Set(kept.raw.map((item) => item.id));
    kept.raw = [...[...page.data].reverse().filter((item) => !known.has(item.id)), ...kept.raw];
    kept.oldest = page.last_id ?? undefined;
    kept.hasMore = page.has_more ?? false;
    putAbove(id);
  } catch (error) {
    put(id, (now) => ({ ...now, readsEarlier: false }));
    note(error instanceof Error ? error.message : "What came before can’t be read right now.", { wrong: true });
  }
}

/** Forgets that nothing could be said, once the user did something about it. */
export function forgive(id: string): void {
  put(id, ({ problem: _, ...rest }) => rest);
}
