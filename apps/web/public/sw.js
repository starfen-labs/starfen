// Lets the page open at once, and also while the server is away. It keeps the page and its own files,
// and never looks at anything else: what the server says goes straight to the page.

const cache = "page";
const most = 40;
const scope = new URL(self.registration.scope);
/** What the addresses of the page begin with. All else at this server isn't the page's, such as the API and the files. */
const places = ["", "work", "files", "settings", "plans", "mind", "computer", "sky", "welcome"];

self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) => event.waitUntil(self.clients.claim()));

/** The page, or a sign of it, as the server has it. Without a server, as it was the last time. */
async function newest(request, name = request) {
  const kept = await caches.open(cache);
  try {
    const answer = await fetch(request);
    if (answer.ok) await kept.put(name, answer.clone());
    return answer;
  } catch (error) {
    const last = await kept.match(name);
    if (last) return last;
    throw error;
  }
}

/** A file whose name changes with what is in it, so it is asked for once. */
async function file(request) {
  const kept = await caches.open(cache);
  const known = await kept.match(request);
  if (known) return known;
  const answer = await fetch(request);
  if (answer.ok) {
    await kept.put(request, answer.clone());
    const all = await kept.keys();
    for (const old of all.slice(0, Math.max(0, all.length - most))) await kept.delete(old);
  }
  return answer;
}

/** What another app shares comes as a form. It is kept until the page has taken it (`src/app/comesIn.ts`). */
async function comesIn(request) {
  const form = await request.formData();
  const kept = await caches.open("shared");
  const words = new Set(["title", "text", "url"].map((name) => form.get(name)).filter(Boolean));
  if (words.size > 0) await kept.put(`${scope.pathname}shared`, new Response([...words].join("\n")));
  for (const [index, one] of form.getAll("files").entries()) {
    await kept.put(`${scope.pathname}shared/${index}?name=${encodeURIComponent(one.name)}`, new Response(one));
  }
  return Response.redirect(scope.href, 303);
}

self.addEventListener("fetch", (event) => {
  const { request } = event;
  const url = new URL(request.url);
  if (request.method === "POST" && url.href === `${scope.href}share`) return event.respondWith(comesIn(request));
  if (request.method !== "GET" || url.origin !== scope.origin || !url.pathname.startsWith(scope.pathname)) return;
  const [first = "", ...rest] = url.pathname.slice(scope.pathname.length).split("/");
  // Every address of the page is the same page.
  if (request.mode === "navigate") {
    if (places.includes(first)) event.respondWith(newest(request, scope.href));
  } else if (first === "assets") event.respondWith(file(request));
  else if (rest.length === 0 && first.includes(".")) event.respondWith(newest(request));
});

/** A press on a notice leads to what it is about: in the page that is open, or in a new one. */
self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const to = event.notification.data?.to ?? scope.pathname;
  event.waitUntil(
    self.clients.matchAll({ type: "window" }).then(async ([open]) => {
      if (!open) return self.clients.openWindow(to);
      await open.focus();
      open.postMessage({ to });
    }),
  );
});
