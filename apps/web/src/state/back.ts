// Knows when the user left this page, and what to greet them with once they are back.
import { response } from "../api/talks.ts";
import type { Answer } from "../api/wire.ts";
import { Live } from "../kit/live.ts";
import { plain } from "../text/markdown.ts";
import { isNews, meanwhile, waitsWith, type Left, type Meanwhile } from "../work/meanwhile.ts";
import { endOf, ends, lookAtEnds } from "./ends.ts";
import { fen } from "./home.ts";
import { kept } from "./kept.ts";
import { lookedAt, soon } from "./live.ts";
import { derived, store } from "./store.ts";
import { listed, looked, ownRow, rows, wasSeen, type Row } from "./works.ts";

/** Shorter than this is not being away. */
const least = 10 * 60_000;
/** How often the page says that it is still in sight. A computer that slept says nothing for longer. */
const often = 60_000;

/** The same for all tabs of this browser: who looks at one of them isn't away. */
const left = kept<Left>("left", { at: 0, waited: [] });

/** How it was before they went, for as long as the greeting stands there. */
export const back = store<Left | undefined>(undefined);

/** The first words of what each was over with, by the id of its answer. */
export const answers = store<Readonly<Record<string, string>>>({});

const isInTalk = () => fen.get()?.conversation !== undefined && location.pathname === import.meta.env.BASE_URL;

/** All that can have something new: the work on the list, and the talk with the Personal Agent unless the page is at it. */
function all(): Row[] {
  const work = listed.get().folders.flatMap((folder) => folder.works.flatMap((id) => rows.get().get(id) ?? []));
  const own = isInTalk() ? undefined : ownRow();
  return own ? [...work, own] : work;
}

const isSeen = (row: Row) => row.agent !== "personal" && wasSeen(row, looked.get());
const since = (was: Left) => meanwhile(all(), was, (row) => endOf(row, ends.get()), isSeen);

/** What is new since then. What the user sees to meanwhile goes from it. */
export const fresh = derived([back, rows, listed, ends, looked], (): Meanwhile | undefined => {
  const was = back.get();
  return was && since(was);
});

const words = ({ error, output }: Answer) => error?.message ?? plain(Live.words(output.findLast((item) => item.type === "message")));

/** Asks for the first words of those. */
export async function lookAtAnswers(wanted: readonly Row[]): Promise<void> {
  await Promise.all(wanted.map(async ({ response: id }) => {
    if (answers.get()[id] !== undefined) return;
    const told = await response(id).catch(() => undefined);
    if (told) answers.set((now) => ({ ...now, [id]: words(told) }));
  }));
}

/** Whether the page was opened for something of its own, such as by a link. One that the browser put away and read again wasn't. */
function hasPurpose(): boolean {
  const [how] = performance.getEntriesByType("navigation") as PerformanceNavigationTiming[];
  const [, more] = location.pathname.slice(import.meta.env.BASE_URL.length).split("/");
  return how?.type === "navigate" && Boolean(more || location.search);
}

/** Begins to look whether the user is there. Gives back how to stop. */
export function greets(): () => void {
  /** When they came back, while nobody knows yet how all stands. */
  let came: { at: number; was: Left; place: string; stop: AbortController } | undefined;
  let isFirst = true;
  const isHere = () => left.set({ at: Date.now(), waited: all().filter((row) => row.standing === "waiting").map(waitsWith) });
  const over = () => {
    came?.stop.abort();
    came = undefined;
    isHere();
  };
  const tells = async () => {
    const now = came;
    if (!now || lookedAt.get() < now.at) return;
    await lookAtEnds(all().filter((row) => !isSeen(row)));
    if (came !== now) return;
    // Whoever is at something already needs no greeting.
    if (location.href === now.place && !document.querySelector("dialog[open]") && isNews(since(now.was), now.was)) back.set(now.was);
    over();
  };
  const look = () => {
    if (document.hidden || came) return;
    const was = left.get();
    const isAsked = isFirst && hasPurpose();
    isFirst = false;
    if (was.at === 0 || Date.now() - was.at < least || isAsked) return isHere();
    came = { at: Date.now(), was, place: location.href, stop: new AbortController() };
    for (const kind of ["pointerdown", "keydown"]) addEventListener(kind, over, { signal: came.stop.signal, capture: true });
    soon();
  };
  const turned = () => (!document.hidden ? look() : !came && !isFirst && isHere());
  look();
  const timer = setInterval(look, often);
  const unhear = lookedAt.subscribe(() => void tells());
  document.addEventListener("visibilitychange", turned);
  return () => {
    clearInterval(timer);
    unhear();
    came?.stop.abort();
    document.removeEventListener("visibilitychange", turned);
  };
}
