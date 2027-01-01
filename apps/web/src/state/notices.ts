// While this page is behind others, what an agent says or asks comes as a message does from a person:
// whose talk it is, and the words. The page's title and its sign show how many wait.
import { goTo, href, route } from "../app/router.ts";
import { items } from "../api/talks.ts";
import { news, type News, type Told } from "../work/news.ts";
import { Elsewhere } from "../kit/elsewhere.ts";
import { Live } from "../kit/live.ts";
import { plain } from "../text/markdown.ts";
import { answers, lookAtAnswers } from "./back.ts";
import { fen, fenName, talks } from "./home.ts";
import { kept } from "./kept.ts";
import { asks, lookAtWants, wants } from "./wants.ts";
import { asking, ownRow, rows, type Row, type Standing } from "./works.ts";

/** Whether the user wants to be told in this browser. The browser itself asks once more. */
export const wantsNotices = kept("notices", false);

/** A page that isn't reached over https can't tell anything, and some browsers never do. */
export const canTell = typeof Notification !== "undefined" && globalThis.isSecureContext;

/** What is told where the words themselves can't be had. */
const words: Record<News["what"], string> = { needs: "Waits for you", done: "Done", wrong: "Stopped by a problem" };
/** How long the words may take. A page behind others can be put to sleep at any time. */
const patience = 4000;
/** No notice shows more than this, however far it is opened. */
const most = 600;

/** Turns it on or off. Gives back whether the browser lets it. */
export async function setNotices(on: boolean): Promise<boolean> {
  const allowed = !on || (await Notification.requestPermission()) === "granted";
  wantsNotices.set(on && allowed);
  return allowed;
}

function all(): ReadonlyMap<string, Told> {
  const now = new Map<string, Told>(rows.get());
  const own = talks.get().find((talk) => talk.id === fen.get()?.conversation);
  const standing: Standing = own?.agent?.status === "working" ? "working" : own?.agent?.status === "waiting" ? "waiting" : "done";
  if (own) now.set(own.id, { title: fenName.get(), standing, response: own.agent?.response ?? "" });
  return now;
}

/** The words of it: the last that it said, or what it asks for. */
async function said(row: Row, what: News["what"]): Promise<string> {
  if (row.there) {
    if (what === "needs") return "";
    const { data } = await items(row.id);
    return plain(Live.words(data.find((one) => one.type === "message" && one["role"] === "assistant")));
  }
  if (what !== "needs") return lookAtAnswers([row]).then(() => answers.get()[row.response] ?? "");
  return lookAtWants([row]).then(() => asks(wants.get()[row.response]));
}

async function tell({ id, title, what, there }: News): Promise<void> {
  const isOwn = id === fen.get()?.conversation;
  const row = isOwn ? ownRow() : rows.get().get(id);
  const to = href(isOwn ? { place: "" } : { place: "work", rest: [id] });
  const message = await Promise.race([row ? said(row, what).catch(() => "") : "", new Promise<string>((goes) => setTimeout(goes, patience, ""))]);
  if (!document.hidden) return;
  const body = message.slice(0, most) || (there ? `${words[what]} ${Elsewhere.place(there)}` : words[what]);
  // Each message has a notice of its own. By the tag, two tabs of a browser show the same one.
  const about = { body, tag: `${id} ${what} ${row?.response}`, icon: `${import.meta.env.BASE_URL}icon-192.png`, data: { to } };
  // On a phone only the page's worker may show one.
  const worker = await navigator.serviceWorker?.getRegistration();
  if (worker) return worker.showNotification(title, about);
  const notice = new Notification(title, about);
  notice.onclick = () => (window.focus(), goTo(to), notice.close());
}

/** What was told of the talk that is now in sight was read. */
async function reads(): Promise<void> {
  if (document.hidden || !canTell) return;
  const worker = await navigator.serviceWorker?.getRegistration();
  for (const one of (await worker?.getNotifications()) ?? []) if ((one.data as { to?: string } | null)?.to === location.pathname) one.close();
}

/** Begins to tell. Gives back how to stop. */
export function notices(): () => void {
  let before = all();
  const heard = () => {
    const now = all();
    const found = news(before, now);
    before = now;
    if (!document.hidden || !canTell || !wantsNotices.get() || Notification.permission !== "granted") return;
    for (const one of found) void tell(one);
  };
  const count = () => {
    const waiting = asking.get();
    document.title = waiting > 0 ? `(${waiting}) Starfen` : "Starfen";
    void (waiting > 0 ? navigator.setAppBadge?.(waiting) : navigator.clearAppBadge?.())?.catch(() => undefined);
  };
  const led = (event: MessageEvent<{ to?: string }>) => event.data.to !== undefined && goTo(event.data.to);
  const read = () => void reads().catch(() => undefined);
  count();
  read();
  const stops = [rows.subscribe(heard), talks.subscribe(heard), asking.subscribe(count), route.subscribe(read)];
  navigator.serviceWorker?.addEventListener("message", led);
  document.addEventListener("visibilitychange", read);
  return () => {
    for (const stop of stops) stop();
    navigator.serviceWorker?.removeEventListener("message", led);
    document.removeEventListener("visibilitychange", read);
  };
}
