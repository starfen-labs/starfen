# Starfen for the web

Starfen in a browser: talk to your Personal Agent, follow and steer the work, open the files, and change how it all is set, from a phone, a tablet, or another computer.

It is a client. Everything it knows comes from a Starfen server over the same API that any other client uses. What it's made of are plain files, so it needs no server of its own.

## Run it

You need Node 26.

```sh
npm install
npm run dev      # http://127.0.0.1:7830, beside a server that already runs
npm run check    # the types
npm test         # the tests
npm run build    # the files, in dist/
```

The development page asks the server at `STARFEN_SERVER`, or else `http://127.0.0.1:7953`. Give it one that you started for this, with a home of its own, because what you do in the page really happens there:

```sh
STARFEN_HOME=/tmp/starfen-dev starfen serve --port 7953
```

A browser joins with a code, as every device does: `starfen pair` makes one, and so does Add a device in the settings.

## Carried by the server

`starfen` brings the page along, so there is nothing to install or to host. Build the page first, and then the server with it:

```sh
npm run build
cd ../../server && STARFEN_WEB_DIST=../apps/web/dist cargo build --release
```

The page is then what the server shows at its address. Without `STARFEN_WEB_DIST` the address only says that there's no page, and building the server needs no Node.

A phone can keep the page on its home screen, where it opens like an app, and other apps of an Android phone can share to it. That and notices need `https`, which [`starfen tailscale on`](../../server/README.md) sets up.

## What's in it

| | |
| --- | --- |
| `src/app` | The frame: addresses, the bar, the places, search, and the list of keys |
| `src/fen` | The Personal Agent's place: the talk with it, and its mind |
| `src/plans` | What it does by itself, on a calendar |
| `src/computer` | Its computer: the live screen, and how it is set |
| `src/work` | The work by folder, several side by side, new work, what it changed, and the history |
| `src/files` | The files, and a preview for each kind |
| `src/sky` | Everything at once: who works on what, who waits for the user, and which devices look in |
| `src/settings` | How it looks, the agents, the devices, and the computer |
| `src/setup` | The way in for a browser that has no key yet, and the first pages for a user whom nobody knows yet |
| `src/talk` | A talk with any agent: its lines, its cards, and the box |
| `src/state` | What the page knows, in small stores |
| `src/api` | What it asks the server, and the key that it proves to have |
| `src/kit` | What the answers mean. It draws nothing and asks nobody, and follows the Mac app's kit, as far as the page uses it |
| `src/text` | Markdown, code, paths, and where lines may break |
| `src/design` | The aurora, the glass, and the parts that every place is made of |
| `src/platform` | What the browser brings: keys, the sky it follows, the clipboard |

## How it's written

- **A view reads what it shows.** `useStore(store, pick)` draws it again only when that part changes. The server pushes nothing, so `state/live.ts` asks again and again, and an answer that didn't change comes back as the very same value.
- **A change shows before the server knows it.** Changes of one thing go there one after the other, and an answer is laid under those that are still on their way (`state/coming.ts`). What the server refuses is taken back, and a note says why.
- **A place stays as it was left.** `Kept` keeps each one that was opened, with what was written in it. Only the first comes with the page, and the others right after it. A talk of a piece of work stays the same one, alone or in a column.
- **One look per class.** Class names count for the whole page, so each has one file that says how it looks. [`lint/`](../../lint/) checks that, that every class and value in use is there, that what a file exports is used, down to each function of an object, and that a look on hover waits for a pointer: a finger would leave it behind. Only paper has a file for all of it, `design/print.css`.
- **Who comes back hears what they missed.** `state/back.ts` keeps when this browser was last looked at. After ten minutes away the page says what waits and what ended since then, once it has asked for all of it.
- **A device sees what it may do.** What the server lets it do is known from its key (`may()` in `state/session.ts`). Where it may only look, a page says so once at its top, and shows no button that would be refused.
- **What the agent remembers is in its files.** The page reads them where they are, and changes a line by telling the agent, whose files they are.
- **The page fits its own width.** What stands beside what goes by the space that a place has (`@container`). Only the frame goes by the screen: a list beside the page from 900 pixels on, a drawer below that, and under 640 the bar is at the bottom, at the thumb.
- **Names never break.** `scripts/proper-names.ts` binds the ones in `src/text/proper-names.txt` as the page is built, `src/text/names.ts` does it for what the server says, and `whole()` for what somebody called their computer or their agent. A path breaks after a slash, and a title only between its parts. Where there is one line only, the name of a file or a path gives way in its middle (`text/Middle.tsx`), so that its ending stays.
- **Motion is a spring, or it isn't there.** `npm run springs` writes the curves into `design/motion.css`. Parts that change their places are laid out there at once, and only their pictures glide (`design/glides.ts`). All of them are measured before the first sets off, or the browser would lay the page out once for each.
- **Glass is a drop, and the page goes on under it.** What floats has a thick edge that catches light, and a hand brings more of it (`design/gleams.ts`). A list or a talk is as tall as its whole place, and comes to rest clear of `--edge-head` and `--edge-bottom`, which say how much of it is covered. In Chromium the edge bends what lies under it (`design/lens.ts`): `ref={lens}` makes a lens of a part. No other engine can.
- **A phone's keyboard lies over the page.** Nothing is laid out anew for it but what stands at the lower edge, which glides up (`data-rides`, `design/rides.ts`). Browsers tell of the keyboard only once it is there, and Safari moves the whole page for a field, so `platform/viewport.ts` goes ahead by the height it had last and asks for the focus without that. While the keyboard is up it holds the page still under a finger that has nothing to scroll, and a field lets go of the keys before files are picked: Safari would bring them back afterwards without a word to the page.
- **The agent's computer fits the phone that it's used on.** Its screen gets the shape and the grain of the phone for as long as the user is at it there (`computer/shape.ts`), and only on the device where they took over. Fingers press and scroll what is under them, or move a pointer from afar, as on a trackpad (`computer/touches.ts`). Over the phone's keys the picture stays as large as it was, and goes to where the user is (`computer/closer.ts`).
- **A finger feels what it does.** `knock(strength)` in `platform/knocks.ts` shakes an Android phone, for longer the stronger it is. Safari lets no page do that, but it ticks when a finger turns a switch of its own. So an unseen one lies on the slider for how hard an agent thinks, and is turned under the finger once for each tick.
- **A notice reads like a message.** Its title says whose talk it is and its text is what the agent said or asks for (`state/notices.ts`). Each message has its own, and it goes once the user opens that talk.
- **One of several is chosen beside its row.** The row says what counts now, and a press opens the others next to it, on a phone too (`design/Select.tsx`). Only a list of things to do comes up from the bottom there.
- **What the device asks for comes first.** With less motion all of it stands still. With less transparency the glass is solid, whatever was set in Starfen, more contrast makes words and edges stronger, and with a few colours of its own lines tell what light told. The values are in `design/glass.css`.
- **What opens comes into sight.** A row that opens at the lower edge takes the page along while it opens, as far as its own head stays there (`platform/sight.ts`). A talk stays at its newest while more comes and while the box to write in grows (`talk/newest.ts`).
- **A stack is as wide as its place.** A grid has one column that nothing in it widens (`design/base.css`), so what is too long for it breaks, or ends in dots.
- **What comes hears a press at once.** The page goes over into another by a view transition (`platform/turns.ts`), and only what goes away is named in it: the browser gives no press to what it shows as a picture.
- **A preview follows its file.** An agent may go on with it while the user looks, so its folder is asked for what changed (`files/fresh.ts`). The next version of a page loads behind the last one, and takes its place once it is there.
- **What goes is seen going.** A panel, a row or a page that closes stays for a moment as a copy that nobody can press (`design/leaves.ts`). What comes after it is there at once.
- **Endless lights share one beat.** `platform/beat.ts` moves them twenty times a second, and holds them while nobody looks. A CSS animation without an end joins by itself.
- **The agent's drawing never gets into the page.** It writes that itself, so it is only shown as a picture (`fen/darkroom.ts`).
- **A place leads back to where one was in it.** A second press leads to where it begins (`app/trail.ts`), and one press is one step back in the browser.
- **A letter is a key while no words are written.** Browsers keep most keys with ⌘ to themselves. Each place says what its letters do (`platform/keys.ts`), and `?` lists those that count right now.
- **The sky is drawn by numbers.** `sky/frame.ts` says where everything is in a window of any size, and its tests go through eleven of them. The lights along the lines are moved by the browser alone.

## Checked in a browser

`e2e/` drives the page in a browser that Playwright brings, against a scratch server that was started for it. Each file says how it's run, such as:

```sh
npx playwright install chromium webkit
STARFEN_SOCKET=/tmp/starfen-dev/starfen.sock node e2e/files.ts
```

They ask the development server, or with `STARFEN_WEB` a page that a server carries. `STARFEN_ENGINE=webkit` runs them in Safari's engine.

`e2e/peek.ts` takes a picture of one page at one size. Never point any of these at the Starfen that you use: they write, and they delete.
