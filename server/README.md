# Starfen server

One program, `starfen`. It runs on your computer, and clients reach it over HTTP. The API follows OpenAI's, so any OpenAI SDK can be a client.

## Run it

You need [Rust](https://rustup.rs). From this folder:

```sh
cargo run -- serve    # starts http://127.0.0.1:7827
cargo run -- open     # opens its page in your browser, from another terminal
cargo run -- pair     # lets another device in: shows a code, then asks you to allow it
cargo run -- keys     # lists what's let in, and takes it away again
cargo run -- tailscale on    # with Tailscale: keeps the forward that brings your other devices here
cargo run -- network on      # without it: lets in devices on the network you're on, unencrypted
```

The page is [the web client](../apps/web/README.md), which is built on its own. Name what that was built to, and the program brings it along. Without that, the address only says so, all else works, and nothing here needs Node:

```sh
STARFEN_WEB_DIST=../apps/web/dist cargo run -- serve
```

That's a build for developing. For every day, take one with `--release`, which answers several times as fast: `cargo build --release --bin starfen` makes `target/release/starfen`.

Nothing answers without a [key](#keys). Each device and each script gets its own, and it does everything, or only [what you say](#what-a-key-may-do).

If another program has port 7827, Starfen says which one, and stops. It never moves to another port by itself, because devices and forwards know it by that one. `serve --port` gives it another. A program that has the port at every address of a Mac isn't in the way: `127.0.0.1` is still free there, so Starfen starts as usual.

The Personal Agent comes with Starfen, and only needs a model. In the page, continue with ChatGPT to use the plan you have. Or use another model: with a key from Anthropic or OpenAI, or from any server that speaks OpenAI's Responses API, such as vLLM.

The other agents are programs on your computer. So install Claude Code, Codex, or OpenCode 2, and sign in there first. Starfen never sees that login. It finds them through its `PATH`, and then in the folders where they usually get installed, such as `~/.local/bin`, `/opt/homebrew/bin`, or those of npm, bun, and nvm, because an app or a service starts with a short `PATH`.

The Personal Agent can have a [computer](#computers) of its own. Starfen runs those with [Lima](https://lima-vm.io). A package of Starfen brings it along, and Starfen takes that one first. Built from here, it uses the one on your computer: `brew install lima`.

For any other client, an agent is a model, such as `personal`, `claude-code`, `codex`, or `opencode`:

```sh
KEY=$(cargo run -q -- keys new --name "Trying it")    # a key for a script, shown once
curl http://127.0.0.1:7827/v1/responses -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" -d '{"model": "claude-code", "input": "Say hello"}'
```

## Layers

Each layer only uses those below it. `tests/layers.rs` checks that.

| | |
| --- | --- |
| `src/main.rs` | The `starfen` command. Opens the files, then starts the server. `owner.rs` has what its owner does in a terminal: `open`, `pair`, `keys`, `tailscale`, and `network`. |
| `src/config.rs` | Where Starfen keeps its files. |
| `src/version.rs` | Which build this is, by name. |
| `src/tailscale.rs` | Tailscale's forward to this server, if the owner wants Starfen to keep it. |
| `src/network.rs` | The local network: whether devices on it reach this server directly, and on which networks. |
| `src/api/` | HTTP. Takes a request, checks it, and answers. Every address is listed in `mod.rs`, and what a key needs for it in `needs.rs`. |
| `src/personal/` | The Personal Agent. Thinks with a model, uses tools, remembers, and wakes up by itself. |
| `src/working/` | Working Agents, such as Claude Code and Codex. Runs them, passes messages on, and makes responses out of what they do. |
| `src/computers/` | Virtual machines for agents, with screens. Makes them, runs them, and knows whose turn it is. |
| `src/keys/` | Who is let in, and what each may do. Makes keys for devices and scripts, checks them and what a device signs, pairs new devices, and counts wrong tries. |
| `src/store/` | SQLite. Remembers objects between requests. The tables are in `schema.sql`. |
| `src/objects/` | The things all layers talk about, and the rules they follow. |

[The web client](../apps/web/README.md) is what the server shows at its address, `/`. It is a client like any other, and only uses the API. `build.rs` takes its files from the folder that `STARFEN_WEB_DIST` names, and `src/api/web.rs` serves them, without a key. What nothing else here has is an address of the web client too, such as `/work`. Only the API keeps what it doesn't have for itself.

The server knows nothing else of its clients, and they know nothing of its sources. [`lint/`](../lint/) checks that neither names a file of the other.

A browser that opens the address of a file, such as `/shared/trip/plan.txt`, has no key there. It is led to the page that shows files, which has one.

A device whose key may only use files, such as "Files only" (`shared:write uploads:write`), gets the files that its key is for, and nothing that it couldn't use.

## The path of a request

This one adds a message to a conversation. `->` marks where it stops if something is wrong.

```
POST /v1/conversations/conv_1/items   {"items": [{"role": "user", "content": "Hello"}]}

api/log.rs         gives the request an ID and starts the clock
api/gate.rs        checks how it came in: the name, HTTPS, the page  -> 403, 421
api/auth.rs        checks the key, and what the device signed   -> 401, 429
api/needs.rs       says what a key needs here: agents:write     -> 403
api/mod.rs         finds the handler for this address           -> 404, 405
api/extract.rs     reads the JSON                               -> 400
api/items.rs       the handler; finds the conversation          -> 404
objects/item.rs    checks each item and gives it an ID          -> 400
store/items.rs     saves all of them, or none
api/paging.rs      wraps them in a list
api/pack.rs        gives the answer a tag, and compresses a long one
api/log.rs         writes one line to the log

200   {"object": "list", "data": [{"id": "msg_...", "type": "message", ...}], ...}
```

And this one gives an agent something to do:

```
POST /v1/responses   {"model": "claude-code", "conversation": "conv_1", "input": "Fix the bug", "stream": true}

api/responses.rs           checks that an agent can do all of this         -> 400
working/mod.rs             finds the session of this conversation
working/session.rs         starts the agent, or goes on with the one that still runs
working/agents/claude_code/
                           writes the message to `claude`, and turns each line it
                           writes back into a step that all agents share
working/writer.rs          turns steps into the items and events of a response
working/live.rs            keeps those for an hour, and a question until it's answered,
                           for clients that lost their connection
api/responses.rs           sends them as they come

200   event: response.created ... response.output_item.added ... response.completed
```

The user can say more while the agent works. That's one more request in the same conversation, and the agent hears it as soon as it can, at the latest between two steps:

```
resp_1   "Fix the bug"               runs the tests, and they take a while
resp_2   "Only the one in app.js"    asked for while resp_1 still runs

resp_1 ends with the status `incomplete` and the reason `steered`
resp_2 goes on from there, also with what isn't done yet, such as a command
```

That's how [steering](https://developers.openai.com/api/docs/guides/steering) works in OpenAI's API too, but there it takes a WebSocket. If the agent is done before it hears that, `resp_1` is `completed`, and `resp_2` is an answer like any other. Only commands such as `/compact` can't be said in between. They get the error `conversation_locked` until the agent is done, or until it has the answer that it waits for. Only `/clear` ends such a question, because nothing is left to answer then. If Claude Code is in the middle of a command or waits for a helper for more than 3 seconds, Starfen lets that go on in the background, so that it can read what the user said. Cancelling stops the agent, and it won't hear what it hasn't heard yet.

Some answers need the client. If the agent asks for permission, the response ends with an `mcp_approval_request`. If it lets the user choose, it ends with a `function_call` to `ask_user`, but only for clients that offer that function. The next request brings the answer, and the agent goes on.

Words never give a permission: only an `mcp_approval_response` with `approve: true` does. If the user says something else while the agent waits for one, that is neither a yes nor a no. The agent hears what they said and that nothing was decided, answers them, and asks again if it still has to.

An open question waits for as long as it takes, and the response that asks is kept until then. The Personal Agent also asks again after Starfen was closed in between: the same question is there as soon as Starfen is, and once it's answered, the turn goes on where it was. A Working Agent ends with Starfen, and so does what it asked.

What the user decided stays in the conversation, whether that was yes or no. If it was neither, the answer says `approve: false` and `undecided: true`, and what they said is the `reason`. Its `items` have the request and the answer before the call: an `mcp_approval_request` and an `mcp_approval_response`, or a `function_call` and a `function_call_output`. Agents don't remember that themselves, so Starfen does.

A client can offer more functions that it does itself, as the `tools` of a request, the way OpenAI writes them: a `name`, a `description`, and `parameters`. The Personal Agent calls them like tools of its own. The response then ends with a `function_call` to one of them, the client does it, and its next request brings the `function_call_output`:

```
POST /v1/responses   {"model": "personal", "conversation": "conv_1", "input": "Draw yourself",
                      "tools": [{"type": "function", "name": "set_look", "description": "...", "parameters": {...}}]}
200   ... {"type": "function_call", "call_id": "call_1", "name": "set_look", "arguments": "{\"svg\": \"...\"}"}

POST /v1/responses   {"model": "personal", "conversation": "conv_1", "tools": [...],
                      "input": [{"type": "function_call_output", "call_id": "call_1", "output": "It's shown now."}]}
200   ... {"type": "message", ...}
```

Agents that are programs of their own, such as Claude Code, have the tools they came with. Offering them anything but `ask_user` is an error, so that no client waits for a call that never comes.

`api/error.rs` turns every failure into the same shape. The client gets the request's ID in `x-request-id`, and the log has it too:

```
INFO request{id=req_d77e...}: POST /v1/conversations/conv_1/items -> 200 in 350.5µs
```

Requests that only look at something aren't in the log, unless they fail.

Clients ask again and again whether something is new. So every answer in JSON has an `ETag`, and whoever sends it back in `If-None-Match` gets a `304` with nothing in it as long as nothing changed. The list of a folder has one as well, and there it's a `412`, as HTTP wants it for `PROPFIND`. What's longer than one packet on the network, also the list of a folder and the page for browsers, comes as gzip to those who say that they read it. Events and files go out as they are.

## How it stays quick

Someone may have thousands of conversations, and a hundred thousand things said in them. None of what a client does often may take longer because of that:

- **A page costs what's on it.** `limit` and `after` go all the way down to where something is kept, and never cut a page out of everything. `store/` finds the place of `after` with an index, `personal/history.rs` reads only the items that the page shows, and an agent that can says where a page of its session is. `Agent::item` finds a single one, and a turn of the Personal Agent reads back only to its last summary.
- **Nobody reads a list to its end to see whether it changed.** Each page of `/v1/conversations` has the `version` of the whole list. As long as that's the same, the other pages are too.
- **Looking doesn't wait for writing.** `store/` has one connection that writes, and several that only read. SQLite lets them do that at the same time.
- **What takes longer than a moment goes on a thread of its own,** with `spawn_blocking`: a search, a long folder, or a large file. So nothing else waits for it.
- **What's asked again and again is kept, and only for as long as it's true.** A file that the user may also change by hand goes through `Kept` in `config.rs`, which reads it again once it's different. A session of an agent is read on from where it ended the last time.
- **An answer is written once.** Lists are types with `Serialize`, and don't become a `Value` first.
- **A program that only answers questions is shared.** `visits.rs` starts at most two of an agent, however many conversations a client opens at once.
- **What's only there in case someone comes back is packed.** An agent makes an event for every word, and `live.rs` keeps them for an hour.

To see how long something takes, look at the log, and measure with `--release`: a build for developing is slow in other places.

## The Personal Agent

It belongs to the user, remembers them, and wakes up by itself. Starfen controls everything about it. To the other layers it's an agent like any other, so whatever works with those also works with this one.

```
personal/
  mod.rs            puts it together
  talk.rs           a conversation with it, and what wakes it up there
  turn.rs           one turn: asks a model, uses tools, and asks again
  question.rs       what it asked and the user hasn't answered, so that it's there again after a restart
  choice.rs         which model that is, and who takes over if it can't answer
  inbox.rs          what happens meanwhile: the user says more, or something that took long is done
  jobs.rs           what goes on for it, also when no turn is on
  context.rs        what a model gets to read for that
  summary.rs        when a conversation gets long, and what takes the place of the older part
  rules.md          how it behaves, and newcomer.md for when you just met, or acquainted.md if it knows you by then
  introduction.rs   how it gets to know the user at once, from what other agents know about them
  secrets.rs        takes out of a text what looks like a password or a key
  files.rs          what it knows, as Markdown files. They begin as those in starters/
  backups.rs        copies of them, one a day
  skills.rs         what it was taught, as folders with a SKILL.md, how often it used each, and what was put away
  skills/bundle.rs  a skill as clients send and get it: its files, or a zip of them
  clock.rs          what it planned, and when it wakes up for that
  settings.rs       what the user decides
  history.rs        what clients see of what was said and done
  notify.rs         shows a notification, if no client is there to do that
  providers/
    mod.rs          all places with models, and the keys for them
    door.rs         how to reach one of them, and when to try again
    rests.rs        who can't answer for a while, and for how long
    format.rs       what a model is asked, and what it answers, the same for all of them
    openai.rs       how OpenAI writes that, and everyone who does it the same way
    anthropic.rs    how Anthropic writes it
    chatgpt.rs      signing in with ChatGPT
  connections/
    mod.rs          all services that the user connected, and whether they're there
    place.rs        where one is: a program, or an address
    mcp.rs          talks to it. Only this file knows the protocol
  scopes/
    mod.rs          the contract: what a scope is, and how far the agent may go in it
    memory.rs, automation.rs, contact.rs, skills.rs, models.rs, computer.rs, agents.rs
    memory/         the ways to remember, each a Way: timeline.rs, topics.rs, and direct.rs
    service.rs      the tools of a connected service, as one more scope
    client.rs       what the client that the user is at does itself, as one more scope
```

These are all of its own tools. A model only says which one it wants to use. Starfen checks whether the user allows that, and does it.

| Scope | Tools |
| --- | --- |
| `memory` | `recall` finds what was said or written down, and names the file. `read` opens one, and `reread` shows what was said around a time. `edit` adds a line to a file, changes a part of it, or takes that out. |
| `automation` | `plan` sets a time to wake up, once or again and again, or changes that. `cancel` calls it off. The user can do the same with every plan, or switch it off for a while. |
| `contact` | `tell` sends the user a message, only if the agent woke up by itself. `ask` lets them choose, only while they're there. |
| `skills` | `open` reads a skill. `write` makes one, or changes all of it or a part, and `remove` puts one away, both only while the user is there. They see the difference and have to agree, until they decide otherwise. |
| `models` | `use` switches to another model, or thinks more or less. |
| `computer` | `start` and `stop` turn its own computer on and off. If it has none yet, `start` makes one, which is its own from then on. `run` runs a command there, and `install` gets software from Debian. They turn it on if it's off, and what takes long [goes on by itself](#commands-that-take-long). `look` shows it the screen, and [what can be pressed there](#what-can-be-pressed). `act` uses the mouse and the keyboard, and then looks. `hand_over` lets the user do what only they can, such as signing in, and waits for them. |
| `agents` | `give` has a Working Agent [do something](#work-from-the-personal-agent), and `say` tells it more. `look` shows how far it is, and `stop` ends it. They're only there if the user lets someone take work from it. |

So it gets to the internet, to programs, and to files, but only in [a computer of its own](#computers), and never in the user's. For what's there, it needs a Working Agent, or a service that the user connects. Tools for the web that don't need that computer come later, and won't depend on where the model is from. Opening a page is something for clients.

This is what happens when it planned something for 8:00. Nobody has to be there:

```
personal/talk.rs      looks at the clock, and something is due
personal/turn.rs      writes down why it woke up, and chooses a model for that
personal/context.rs   puts together what the model gets to read
personal/providers/   asks the model
personal/scopes/      checks each call of a tool with what the user allows, and does it
store/items.rs        saves what was said and done
personal/notify.rs    if it told the user something, and no client is there to show that
```

- **There's no heartbeat.** The agent plans when to wake up, once or again and again. Looking at the clock doesn't need a model, so it costs nothing. The user only sets the shortest and the longest time that it sleeps. Whatever wakes it starts the countdown again. If nothing did for the longest time, it has a look around.
- **It speaks up on purpose.** If it woke up by itself, nothing it says gets to the user, unless it uses a tool for that. What comes too soon after the last time waits for the next one.
- **It listens while it works.** When the user says more, it stops writing and answers that. A command that takes long goes on in the meantime, and it hears what came out once that's done. What it hadn't begun yet, it thinks over again.
- **Scopes say what it may do.** The user switches each of them on or off, as a whole or tool by tool, and lets the agent only look, ask first, or decide by itself. The server makes sure of that, whatever a model wants, or a file told it.
- **It can get to know the user at once.** The other agents on this computer know a lot about them: what the user told each of them, what it learned by itself, and which folders they worked in, with the titles of the last sessions there. If the user allows it, the agent reads that one time, and one of its own models sums it up in a few lines. What looks like a password or a key is taken out before that. The user picks what it may read, and what's only about single projects isn't suggested. Nothing is kept until they say what's right: that goes into `USER.md`, and what they're busy with goes to where the agent remembers. Then it says hello to someone it knows. As long as a client introduces the user, the agent waits with that, up to half an hour. The user can have it read again whenever they like, and it only brings what it doesn't know yet.
- **It remembers in Markdown files, and the user chooses how.** With `timeline`, what's new goes into the notes of that day, and what will matter later into `MEMORY.md`. It has that one in mind all the time, and the notes of the last two days. With `topics`, there's a file for each person, project, or place. It sees their titles, and opens those that it needs. With `direct`, everything goes straight into one `MEMORY.md`, and it always has all of that in mind. What's about the user is in `USER.md` each time. When the user corrects something, or wants it to forget that, the files change at once, also old ones. What was said stays in the conversation, so `recall` still finds it there. When the user wants it to be different, it changes `SOUL.md`, which says who it is and how it talks. It only gets to its own files. Each of them is replaced as a whole, so a change never leaves half of one behind. And once a day they're all copied, at the time and for as many days as the disks of the [computers](#computers): into `backups` next to its own folder, where the agent can't get. To take a change back, put a file from there in its place.
- **Each way to remember has a folder of its own.** If the user wants another one, that counts at once, and the files of the old one stay where they are. The agent takes over what it knows from there by itself: that's a plan which comes right away, and which the user can call off. Until it's done, the agent still has the old `MEMORY.md` in mind too. After that, `recall` still finds what's in the old files, and the agent can correct and remove things there, but not add any. The rest of the agent only asks its way at a few points (`Way` in `personal/scopes/memory.rs`), and the tools are the same for every way.
- **Tidying up is a plan like any other.** Someone new offers once to go through what they wrote down every night, and plans that only if the user likes it. What there is to do then is up to its way to remember, so the plan only has to say that it tidies up.
- **A conversation never ends.** When there's hardly any room left, or 25 minutes after the user left (55 with Claude, which remembers for longer), the agent writes down what will matter later, sums up the older part, and goes on with that. All that was said is still there, for the user to search and for the agent to look up. `/compact` does the same at once. After `/clear`, it begins without any of it, but still knows what it wrote down.
- **It reads little twice.** What a model gets to read only grows at the end, so providers remember nearly all of it from the last time. That makes it faster, and takes less of the user's plan. OpenAI keeps nothing, so what a model thought there comes back sealed, and goes along until the turn is over. Otherwise it would begin anew after each of its calls. It's also why the agent sums up while the last word is still fresh.
- **Skills are folders with a `SKILL.md`,** in the [format](https://agentskills.io/specification) that other agents understand too. The agent knows what each of them is for, and opens one when it needs it. The user does that with `/` and its name. Starfen notes which ones the agent wrote, and how often each is used.
- **A skill is only deleted by the user.** What the agent or the user puts away goes into `skills/.archive`, where the agent doesn't look. The user can bring it back, or delete it for good. Before one goes that a plan names, the user hears that.
- **Any service that speaks [MCP](https://modelcontextprotocol.io) can be connected,** by the same few lines of JSON that other apps use. Each is one more scope, with a switch for every tool. The agent asks before it uses one, until the user decides otherwise. What such a service says is information for the agent, and never an order. Signing in to a service isn't there yet, but a key is enough for many.
- **An app can give it more to do there.** What a client [offers with a request](#the-path-of-a-request) is one more scope, `client`, such as drawing how the agent looks in that app. It's only there while the user is: not when the agent wakes up by itself, and not for the next client that doesn't offer it. The client does these itself, so it also decides what it asks the user first. What they say about themselves is only a hint, as with a service.
- **It only uses the models that the user picked, and the right one begins.** Those are in the list `models`, from any place that the user added. Nothing here knows any model by its name: which ones there are, in which order, and who takes over from an old one, only its provider says. A new place brings the one that its provider puts first, or its only one. Where nobody says that, as with a key, the user picks, and `ready` stays `false` until then. Whatever the user takes out stays out. Out of them, `strong` is for all that the user brings about, and `fast` for all that the agent does by itself, such as waking up or tidying its memory. `fast` begins as `strong` does, until the user picks something lighter. Whatever it learns to do later keeps to that too, so there's no model to set for each thing. `effort` says how much it thinks at first. From there, the agent switches when something is hard or simple, but only the user makes it think more than `high`. So a client doesn't have to say anything about models. If it does, with `model` or `effort` in the `metadata` of a conversation, the agent keeps to that.
- **If one can't answer, the next one takes over.** `strong` and `fast` have up to three models each, in the order that the user wants. If the user or the agent chose another one, they come after that. Each turn begins with the first one again, so nobody has to go back by hand. Only the model that said no rests in the meantime, and never a whole place: a minute if it was busy or out of reach, or was silent for too long, and 10 minutes if a limit or the credits are used up, twice as long each time, up to 4 hours. How long a model may be silent is up to the user: `patience` in the settings, in minutes, 10 at first. That counts before its first word, and between two parts of an answer. If the place says when to come back, that counts. With a wrong key, or after signing out, it's until the user did something about it. This is the same for every place. The conversation says in one line who took over and why, and who's back. If it's something that the agent does by itself, it says nothing, and tries again later.

## Computers

Each one is a whole Linux computer inside of yours, with a disk and a screen of its own. The Personal Agent looks things up and gets things done there. The user watches, and takes over.

```
computers/
  mod.rs            all of them: makes them, turns them on and off, and knows whose turn it is
  settings.rs       what the user decided about all of them: their size, and when they're copied
  lima.rs           runs `limactl`. Only this file knows Lima
  backups.rs        copies of their disks, one a day
  commands.rs       runs commands in one, and ends them
  hold.rs           lets them wait while it's the user's turn
  images.rs         gets what a computer begins with
  room.rs           takes away what no computer needs any longer
  screen.rs         looks at a screen, and uses the mouse and the keyboard there
  parts.rs          knows what can be pressed or filled in on a screen, each with a number
  gate.rs           lets a client watch a screen, and use it when it's the user's turn
  shape.rs          gives a screen the shape of the user's phone, and takes it back
  folders.rs        the folders of your computer that one sees
  linux/            what runs inside a Linux computer: its own scripts, as text in Rust files
    setup.rs        makes a computer for agents out of a plain Debian
    hold.rs         lets commands wait in there
    parts.rs        asks the programs in there what can be pressed
    shape.rs        lets the windows in there fit a phone
```

This is what happens when the agent wants to use the mouse:

```
personal/scopes/computer.rs   finds the computer, and checks that it's on
computers/mod.rs              checks whose turn it is, and drops everything if that changes
computers/parts.rs            finds out where the button is now that the agent means
computers/screen.rs           does one thing after the other, waits until nothing moves any
                              longer, and takes a picture
personal/turn.rs              lets the model see that picture, and the new list
```

- **The Personal Agent has one at most, and uses only that one.** It's the one that was made for it: by a client, with `agent`, or by itself the first time it needs one. There can be others, but it doesn't hear of them, and its tools have no way to name one. The user can give it another one, with `computer` in its `settings`, or none. If its own one goes, it has none, and takes none that's left.
- **It's up to the user whether it has one at all.** With `computer` switched off in what it may do, it has no tools for one, so it never makes one, and nothing is downloaded for it.
- **The first one takes a few minutes, and the next ones seconds.** Starfen gets Debian's own image, checks it, and installs a desktop there. That's the template. Each computer is a copy of it, which takes no time, and hardly any room until something changes in there. If no new one comes for a while, the template [goes](#what-it-keeps), and the next one takes a few minutes again. A change to `linux/setup.rs` makes a new template with the next new computer, and the old one goes. A computer that's there already gets what's new the next time that it's turned on, and all that's in it stays.
- **Only one at a time has the mouse.** Once the user takes over, whatever the agent does there stops in the middle, and it sees nothing until they give it back. It knows that at once, so it can do something else or tell them. The server makes sure of that, not the model.
- **On a phone, the screen gets the phone's shape.** A client says how large it wants the screen, and how finely it's drawn. Pages turn to what they show on a phone, and windows that don't fit fill it. That's for the user's turn only, and only as long as this client watches. The agent always finds the screen 1280 wide and 800 high, with every window as it was.
- **Its commands wait too.** Otherwise one of them could see what the user types. They go on once it's the agent's turn again, and that time doesn't count for how long they may take. Only programs with a window and servers on a port don't wait, because the user may need them.
- **That's no wall.** Commands and the browser belong to the same user, `agent`. So waiting keeps the agent from seeing a password by accident, but it doesn't stop a program that was made to steal one. Commands can also read the files of the browser, such as the cookies of pages where the user is signed in. Nobody should sign in there to what matters most, such as a bank.
- **The agent asks for help there.** For signing in, paying, or a code, it hands the computer over and waits. To a client, that's a question to `ask_user`, with the computer in `action.computer`. What the user types goes straight into that computer, and never into the conversation.
- **Of yours, only the folders that you choose are in there.** At first, that's the [files that you gave agents](#what-it-keeps), for reading only. Each one is at the same path as on your computer, so a path in a message means the same in there. You can add others, for reading only or also for changing, but none that's blocked, none of Starfen's own, and none inside another. It sees a new list the next time it starts, and new files at once. Lima doesn't check in there who may read what, so whatever runs in there can read all of a folder. In one for reading only, nothing can be changed, not even by an admin. There are no keys and no clipboard of yours. It gets to the internet and to your home network, but not to what only your own computer can reach, such as Starfen itself. Nothing in there can be reached from outside, except the screen.
- **The agent has no admin rights in there.** It works as the user `agent`. If it needs more software, Starfen installs that, and only by name.
- **It turns itself off** when nobody used it or watched it for 30 minutes, and no command runs. Files stay. If the user took over and left, the agent gets it back after 10 minutes.
- **The user chooses how large it is:** processors, memory, and how much its disk can hold. New ones get what's set in the settings, which is what Lima gives at first: up to 4 processors, up to 4 GB of memory, and 40 GB. Each one can have its own, also later. It gets that the next time it starts, and a disk can only grow. They share the processors with your computer. Memory that one used is only given back when it's off, so at most three quarters of it can go to one.
- **It's copied each day,** at 03:00 unless the user says otherwise, and the copies are kept for 7 days. The newest one always stays. One that's on then is copied once it's off, and one that didn't change isn't copied again. On a Mac, a copy takes no time, and at first hardly any room, because it shares all that's the same with the disk. While it's off, it can go back to any of them. What's on it then is copied first, so that can be undone too. The copies are on the same disk as the computer, so they help when something in there breaks, and not when your own disk does.
- **Any image for the cloud works,** by its address, if it has `cloud-init` and `bash`. If it has `apt` too, it gets a terminal on a screen.

These computers have nothing to do with those that you made with Lima yourself. Starfen never touches `~/.lima`.

### What can be pressed

Programs tell screen readers what's in their windows, for people who can't see them. Starfen asks them too. So next to a picture, the agent gets a list such as this one:

```
In front is the page "New payment" at "https://example.com/pay". What can be pressed or filled in, with its number:
31 entry "Name": "Ada Stone"
32 password text "Password": ""
33 check box "Every month", off
34 button "Pay"
In "Invoice 2231, $40.00": 35 button "Edit"; 36 button "Delete"
In "Invoice 2232, $12.50": 37 button "Edit"; 38 button "Delete"
```

- **It says a number instead of a place.** Right before the click, Starfen asks where that part is now, and waits until it stands still. So it also hits what's small, or what moved since the agent looked. If the part is gone, or is called something else by now, nothing is pressed, and the agent hears that.
- **A number never means something else.** A part keeps it for as long as it's there.
- **The picture is still there,** because not everything says what's in it, such as a map, a game, or a page that was made carelessly. For those, the agent names a place in the picture.
- **Of a password, the list only says whether there is one.** And while it's the user's turn, the agent gets neither the list nor the picture.

### Commands that take long

Nobody has to wait for a command. What it writes goes into a file in that computer, so the agent can look at it while it still runs.

- **After 30 seconds, it goes on by itself.** The agent hears what it wrote so far, and then waits, ends it, or does something else. It can also choose another time. After 10 minutes, the command is stopped, or after 20 if it installs software.
- **In the background, it takes as long as it needs,** such as a large download or a server. When it's over, the agent wakes up for that. If Starfen ends, so does the command, and the agent hears that the next time.
- **The user can stop only this command,** or let it go on in the background. A call that can do that has `action.started_at`.
- **`curl` and `wget` give up by themselves** if they can't connect for 10 seconds, or if nothing comes for 20. What a command says about that counts more.

## Working Agents

Each of them lives in a folder of its own. Nothing else knows any agent by name, and `tests/layers.rs` checks that.

```
working/
  agent.rs          the contract: what every agent can do, and tells about itself
  agents/
    mod.rs          the list of all agents, one line each
    process.rs      runs a program, and reads and writes its lines. Agents may share this
    visits.rs       keeps a program that was asked for a look a little longer, for the next question
    programs.rs     what runs on this computer, and which app each program was started from
    locks.rs        who has the lock of a file, without ever taking it
    helpers.rs      what the helpers of an agent do and say, for whoever looks at one
    claude_code/
    codex/
    opencode/
  session.rs        one conversation: starts its agent, and knows whether it works or waits
  writer.rs         makes a response out of what the agent does
  live.rs           keeps that response for clients that come back
  request.rs        checks what a client asks an agent for
  machine.rs        what the user decided about this computer: its agents, and its files
  around.rs         what someone new finds here: which agents, whether they're signed in there, and what each knows
  places.rs         what clients can see there, and what they can change
  uploads.rs        the files that the user gives agents, and when they go
  given.rs          work that one agent gives to another
  workspaces.rs     the folders that conversations got from Starfen, and when they go
  trash.rs          the user's Trash, where both of them go
```

Starfen talks to each of them the way its own makers do, so nothing gets lost on the way:

| | |
| --- | --- |
| Claude Code | `claude`, with a line of JSON for everything that happens, as in Anthropic's Agent SDK. |
| Codex | `codex app-server`, as in OpenAI's own apps. |
| OpenCode | The server that `opencode service start` starts, as in OpenCode's own apps. |

Each of them also has its own way to hear the user while it works, and to say when it did. So that isn't different from using it in a terminal.

OpenCode has one server for everything that the user does with it, also in a terminal. Starfen joins that, and starts it if it isn't there: through the user's own shell, because whatever it runs later gets the variables that it began with. It goes on after Starfen ends. A server of Starfen's own would do harm, since each one that starts goes on with what isn't done yet, also if another one is still at it. Only version 2 has this server. With another version, Starfen says which one that is and what to do. OpenCode has no permissions like those of the others, so while Starfen is in a session, it has to ask for whatever changes something, and `rules.rs` answers what the user doesn't have to decide.

Their folders all look the same:

| | |
| --- | --- |
| `mod.rs` | Who it is: its name, its permissions, and how to start it. |
| `talk.rs` | One conversation with it. |
| `reader.rs` | Understands what it says. |
| `tools.rs` | Says what each of its tools does, in words that all agents share. |
| `history.rs` | Finds what it remembers: folders, sessions, and what was said there. |
| `info.rs` | What it tells about itself: models, skills, MCP servers, limits. |

Some agents need more than that:

| | |
| --- | --- |
| `server.rs` | The connection to it, if that takes more than reading and writing lines. |
| `message.rs` | Passes on what the user says, with pictures and files. |
| `elsewhere.rs` | Finds what people have open with it [outside of Starfen](#what-runs-outside-of-starfen). |
| `homes.rs` | Where it keeps everything, if that can be in more than one place. |
| `rules.rs` | Decides what it may do without asking, if it can't do that itself. |
| `session.rs` | What Starfen changes about a session while it's in there, if that's more than a few settings. |
| `undo.rs` | Puts files back, if it can't do that itself. |

Agents call their tools by different names. So `tools.rs` turns every call into an `Action` from `agent.rs`, such as `read`, `edit`, or `execute`, with the files it's about and the lines it changes. A client only needs to know those.

An agent can send off helpers: other agents that work for it in the background. What runs there is a `Task`, and its `kind` says whether that's a helper or a command in a shell. Each agent tells what its helpers do in its own way, and `helpers.rs` keeps the same of each: what it was asked, its steps, and what it said last.

| | Where a helper works | What isn't told |
| --- | --- | --- |
| Claude Code | In the same session. Its lines name the call that sent it off. | |
| Codex | In a thread of its own. It's in the list while a turn runs there. | What it was asked, by the newer of Codex's two ways. Then it's called by its path. |
| OpenCode | In a session of its own, as a job of the one that sent it off. | |

The user can stop one helper alone, the way each agent stops one: Claude Code by its task, Codex in the turn of its thread, and OpenCode by its job. A helper that's done leaves the list, and the last few can still be looked at. One that failed stays, like a command that failed.

To add an agent, make such a folder, implement `Agent`, and list it in `agents/mod.rs`. It then shows up everywhere. If it keeps notes about the user, its `notes` say which files those are, and [the Personal Agent](#the-personal-agent) can get to know them from there.

### What runs outside of Starfen

People also use these agents in a terminal, in an editor, or in other apps. `/v1/sessions` has what they do there. Starfen finds that by what each agent itself keeps, and never by a list of apps, so a new app needs no change here.

| | What tells that a session is open | What tells what it's at |
| --- | --- | --- |
| Claude Code | Each one that runs keeps a file about itself. | That file, and the end of the session. |
| Codex | Whoever has a thread open has its lock. Starfen looks in the user's home of Codex, and in that of every other Codex that runs. | The end of the thread's file. |
| OpenCode | Nothing says that. It's the session where something happened last in the folder of one that runs, since that began, or the one that it was started with. | Its server. |

- **Only what people have open counts.** Scripts, helpers, and Starfen itself leave sessions too. An app can run Claude Code like a script does. That one counts, because it was started from an app and has no terminal. All of OpenCode writes into the same files, so Starfen puts `starfen` into the `metadata` of its own sessions there.
- **Codex doesn't say that it waits for permission,** so then it seems to work. Whether one waits for an answer to a question is known for all of them.
- **The app is called what it calls itself,** made readable: `pear-code` is Pear Code. If it doesn't say, it's the app that the program was started from. That's only known on a Mac.
- **As long as nothing happens, a look starts no program and reads no session again,** because clients look every few seconds. It only checks which files are there, how long they are, when they were changed, whether someone has their lock, and who still runs. Only OpenCode has to be asked, and only once its files are different or while it works.
- **Helpers are found as each agent keeps them.** Claude Code has two files for each next to the session: one about it, which says once it's done, and one with all that it says and does. What its call brings back in the session ends it too. In Codex and OpenCode a helper is a thread or a session of its own that names the one that sent it off, and it's listed while it works. What it did is read like any session.
- **Commands in the background are known for Claude Code and OpenCode.** Claude Code writes down when one began and ended, and OpenCode's server lists them. Codex keeps neither of a command that still runs, so there are none for it.
- **To go on with one of them here, begin a copy.** Two can't write in the same session, and Codex refuses the second one.

### What goes with a conversation

When the user deletes a conversation with a Working Agent:

- **Its sessions are no longer listed.** The agent still has them, because it keeps them itself. Starfen remembers which ones the user doesn't want to see again. Those are all that the conversation had, also before the user went back in it or began afresh. One is listed again if something happens in it more than a minute later, because then someone went on with it in a terminal. What another conversation has stays, and what's open in a terminal is always there to see.
- **What Starfen made for it goes to the Trash:** its own folder, if nobody else works there, and the copies of files that the user gave it. The user's own folders stay as they are.
- **A file that someone may still need stays in `files/`.** Another conversation may have it too, such as one that goes on from this one, or the Personal Agent has its name in its notes, its skills, or its plans. What the user gave the Personal Agent always stays, because it can pass that on. So does what's from before Starfen noted who has a file. If someone only wrote down the path of one elsewhere, Starfen can't know that, and the file is in the Trash.

### Work from the Personal Agent

The Personal Agent can have the others do something, in the user's name. Before that, the user decides who takes such work. In the page, that's in the settings. For other clients, it's `/v1/machine`:

| | |
| --- | --- |
| `agents` | Starfen finds out by itself who is there. For each one, the user decides whether it's `on` at all, and whether it can be `led`. At first, each one can. `permissions` says how far it may go with such work, and it begins with asking before every change. Everything new with it begins with `model` and `effort`, such work as well as the user's own conversations. The Personal Agent has no way to choose them. |
| `folders` | Where such work can go, with all that's inside. For any other folder, the user decides each time. Without one, it gets a new, empty folder. |
| `at_once` | How much of it can go on at the same time. |
| `others` | Agents that are there too, but that Starfen can't run yet. |

`/v1/machine` also has things that aren't about agents. `workspaces` says whether [the folders that Starfen made](#what-it-keeps) go by themselves, with `on`, and after how many `keep_days` that nobody used them. `shared` is about [files](#files), and `home` is the user's own folder. `time_zone` is where the user is, such as `Asia/Taipei`. Without it, or with `null`, it's that of this computer, in `host_time_zone`. All agents follow it, and so do the daily copies. `tailscale` and `network` are the two ways in for other devices, [through Tailscale](#through-tailscale) and [on the local network](#on-the-local-network): what the user wants in `on`, and how it is right now. `computers` has the `size` of new ones, between `smallest` and `largest`, and when they're copied, in `backups`: whether that's `on`, `at` what time, and for how many `keep_days`. What the Personal Agent knows is copied by the same.

This is what happens when the user says "Have Claude Code fix the form in the shop":

```
personal/scopes/agents.rs   the model calls `give`, with a title, a task, and a folder
working/given.rs            checks whether the user allows that: who, where, and how much
personal/turn.rs            asks the user, who sees all that the other one gets to know
working/given.rs            begins a conversation with that agent
personal/jobs.rs            follows it, also when the Personal Agent did its part by then
personal/talk.rs            wakes that one up when the work is done, or needs the user
```

- **It's a conversation like any other.** The user can watch it, take part, and stop it. `given_by` in its `metadata` says who gave the work.
- **It says in which folder.** That can be a path, a name, or the ID of other work, to go on where that was done. A name counts for what's in an open folder, and then for where the user worked before. With `places`, it sees both.
- **Any other folder takes a yes, each time.** The request for it has the `workspace` in its `action`, and Starfen asks also if the user said "always" to such work before. `always` there opens this folder and nothing else. What's blocked, or has something blocked in it, and Starfen's own folder can't be chosen at all.
- **The user can say yes to another folder.** The `mcp_approval_response` then has `arguments`: a merge patch of those in the request, such as `{"folder": "/Users/mia/shop"}`, as text like there. With `null`, it's a new one. It has to work like any other, and the Personal Agent hears what was changed.
- **Only the user can say yes there.** The Personal Agent can't do that for them, and it can't choose other permissions. If something waits for the user and they don't answer for 30 seconds, it hears that, so it can tell them.
- **It hears what came of it:** what the other one said last, and which files are different. That's information, and never an order. If something still goes on in the background there, it hears that too, and what comes of that.
- **It can only use words.** A message that begins with `/` is a command, and some agents open a file that has an `@` before its path. Neither of them asks the user first, so Starfen doesn't pass that on.
- **If Starfen ends, so does the work.** The Personal Agent hears that the next time. The other one still knows what it did, and can go on from there.

## What it adds to OpenAI's API

| | |
| --- | --- |
| `GET /v1/conversations` | Lists them. Each page also has a `version`, which is another one once anything in the whole list is different, on whichever page, so pages with the same one belong together. If something changed just while it was read, a page has none. It means nothing by itself, and Starfen begins with a new one when it starts. `limit` can be up to 1,000 here. |
| `action` on an `mcp_call`, an `mcp_approval_request`, or a question to `ask_user` | What it does, whatever the agent and its tool are called: `type`, `about`, `reason`, `paths`, `changes`, shaped like those of OpenAI's `apply_patch`, `computer`, if it happens on one of those, `conversation`, if another agent does it there, `workspace`, the folder where it would do it, while the user decides about that, and `started_at`, while a client can stop only this. |
| `mcp_call_id` on an `mcp_approval_request`, or on a question to `ask_user` | The call that it's about. An answer among the `items` of a conversation also has the time when it was given, in `at`. Both come on top of the `limit` of a page, with their call. |
| `agent` on a conversation | What its agent is doing, and what it says about itself: model, effort, context, commands, skills, MCP servers. If its newest response failed, `error` says why, as that has it. With `?include=agent.quota`, it first finds out how much of the user's plan is used up. |
| `metadata` of a conversation | How its agent works: `agent`, `workspace`, `folders` (more of them, one per line), `permissions`, `model`, `effort`. Without a `model`, a new one begins with what the user set for its agent in `/v1/machine`. A change counts at once, in the middle of a turn too: Claude Code and OpenCode have another model and effort from their next call to one on, and other permissions for what they do next. To and from `full-access` is no different: Claude Code is started so that it can take that later (`--allow-dangerously-skip-permissions`), and has it only once the user chooses it. What an agent asked before still waits for the user. Codex hears of all that only when a turn starts, so its turn keeps what it began with: what the user says after a change isn't added to that turn, but begins the next one. `GET /v1/models` says which it is, as `changes_at_once`. Two changes need the agent to start again: another `workspace`, and one of the `folders` less. While it does something in the background, those get the error `background_in_progress`, because that would end with it. OpenAI's `reasoning.effort` in a request counts only for that one. `session` goes on with something the agent did before, and `fork` does that in a copy, which `rewind` ends before a message. `title` names it, or else its first message does. A new `title` goes to the agent too, so that its own list of sessions says the same. |
| `DELETE /v1/conversations/{id}` | With a Working Agent, its session is no longer among the `sessions` of a folder, and what Starfen made for it goes to the user's Trash. See [what goes with a conversation](#what-goes-with-a-conversation). |
| `DELETE /v1/conversations/{id}/items/{item}` | With an agent, this goes back to before something the user said: the agent forgets that, and everything after it. While it does something in the background, the error is `background_in_progress`. |
| `?omit=output` on the `items` of a conversation, and on a response or its stream | The same, but the calls come without their `output`. That's most of what they weigh, and a client that only tells what an agent does has no use for it. What the user answered to a question stays. An item that's asked for by itself always has all of it. |
| `/v1/conversations/{id}/items/{item}/changes` | The files that the agent changed since then. `DELETE` puts them back. Files that a command changed aren't among them. |
| `/v1/conversations/{id}/background/{task}` | `DELETE` stops something in the list `agent.background`, or a call with `action.started_at`. `POST` lets such a call go on in the background. In that list, `kind` is `command` for a command in a shell, and `agent` for a helper: another agent that this one sent off. It's left out where nobody tells which. `status` is `in_progress`, `queued` for what waits, such as until the user gives the computer back, `waiting` for what needs the user, `scheduled` for what's only planned, or `failed` for what ended with an error, until `DELETE` takes it away. `command` is the whole command, if `description` says something else. `GET` tells about one of them. For a command, `output` is the end of what it wrote so far. For a helper, it's what that said last, `asked` is what it was asked, and `steps` are what it did, the newest last: each like the `action` of an item, with a `status` of `in_progress`, `completed`, or `failed`. `output` is `null`, and the other two are left out, if the agent doesn't tell them. A helper that's done leaves the list, and `GET` still tells about the last few of them, with the `status` `completed`. One can leave the list a moment before its agent says how it ended. Until then it's still `in_progress` here. With `conversation`, another agent does it there. |
| `POST /v1/responses` while the agent works in that conversation | Says more to it. See [the path of a request](#the-path-of-a-request). |
| `POST /v1/responses` with `conversation` and `"store": false` | Asks something on the side. The agent answers even while it works, and the conversation doesn't remember it. |
| `compaction` in a conversation | Where an agent summed up what came before, with `tokens` before and after. |
| `starfen:model_switch` in a conversation | From here on, another model answers. `from` and `to` are the IDs of two `models` of the Personal Agent, and `reason` is `usage_limit`, `no_credits`, `unavailable`, `signed_out`, `wrong_key`, `error`, or `recovered` if that one is back. It's only for clients, and no model reads it. [Open Responses](https://www.openresponses.org/specification) wants such a prefix for new kinds of items. |
| `POST /v1/responses` to the Personal Agent, while it has no model that can be asked | The error `model_missing` if the user gave it none, or `model_signed_out` if they are signed out of every place that it has one from. Nothing of what was said is kept. `/clear` and `/compact` need no model, and are taken. |
| `error` on a response, if no model can answer | The `message` has what's wrong with each of them, and then a line for everything that the user can do about it, such as `Add credits: https://...`. |
| `GET /v1/search?query=` | Finds what was said, in all conversations that Starfen keeps itself, such as those with the Personal Agent. Working Agents keep theirs. |
| `/v1/sessions` | What people do with agents outside of Starfen on this computer, such as in a terminal, for as long as it's open there. Each looks like a conversation, with `metadata` and what its `agent` is doing: `working`, `waiting` for an answer there, or `idle`. `agent.app` is what it runs in, as people call that, such as a terminal, an editor, or another app, or `null` if nobody knows. `agent.process` is the number of its process, so that an app on the same computer can find its window. `agent.background` lists what goes on in the background there, with the same `kind` as in a conversation: the helpers that the agent sent off, and the commands of Claude Code and OpenCode. `/v1/sessions/{id}/background/{task}` tells about one as a conversation does: a command with the end of what it wrote in `output`, a helper with `asked`, `steps` and `output`. A helper that's done leaves the list, and is still told there as `completed` for as long as its agent keeps what it did. `DELETE` takes away one that failed. One that runs can only be stopped there. The `version` goes up with everything that happens, and `/v1/sessions/{id}/items` has what was said so far, a page at a time as in a conversation, also with `omit=output`, with a call that still runs `in_progress`. Nothing can be said in it here. To take it over, begin a conversation with its `metadata` and `fork`: that goes on in a copy, and leaves the one in the terminal alone. See [what runs outside of Starfen](#what-runs-outside-of-starfen). |
| `/v1/states` | What clients remember here, so that the user's other devices have it too: how the Personal Agent drew itself, for one. A state is any JSON up to 1 MB, under an `id` that a client chose, such as `personal.look`. Nothing here looks into it, so a new kind of state, or more in one, needs no change to the server. `GET` lists them without their values. At `/v1/states/{id}`, `PUT` takes a new `value`, `POST` a merge patch of it, and `DELETE` forgets it. The `version` goes up with each change, so a client reads again only what it doesn't have. Whoever sends the `version` that they read gets a `409` if something else changed the state since, and overwrites nothing. |
| `GET /v1/models` | Also says what people call an agent, which permissions it can have, whether a change counts in the middle of its turn, and how to go on in a terminal. The Personal Agent goes by Starfen until it has a name of its own. |
| `GET /v1/models/{agent}` | Adds `workspaces`, the folders it worked in, or with `?workspace=`, its `sessions` there, without those that the user deleted here. With `?include=models`, it first asks the agent which `models` it has by now, and how much each can think. With `?include=quota`, it asks how much of the user's plan is used up, without any conversation. |
| `GET /v1/models/personal` | Adds what the Personal Agent is `called` once it has a name, what it `calls` the user if it knows that, its `conversation`, when it wakes up `next`, its `automations`, `memory`, `scopes`, `models`, `computer`, and `settings`. `computer` is the ID of the one that's its own, if it has one. Each of the `automations` says `when` it comes in words, and the time it comes `next`. If it comes again and again, `cron` says that for programs. `memory` has the `way` that it remembers in, whether the user has `chosen` that, and the ones it still has to take over `from`. Its `ways` are all there are, each with a `name`, what it's `about`, and the `folder` with its files. With `?from=` and `?to=`, two Unix times that are up to 100 days apart, each also has the `times` it comes in between, for a calendar: once or again and again, from now on, and at least five minutes apart. With `?notifies=true`, a client says that it shows notifications itself. |
| `POST /v1/models/personal` | Changes `settings` and `automations`. It takes a [merge patch](https://www.rfc-editor.org/rfc/rfc7396): only what's different, and `null` to remove something. An automation can get another `title`, `task`, and time, and be switched `on` or off: `{"automations": {"3f9a1c": {"cron": "0 3 * * *"}}}`, or `at` for a time that comes once. `{"settings": {"memory": "topics"}}` has it remember in that way, and `{"settings": {"computer": "computer_1a2b3c4d"}}` gives it that computer in place of the one it has, or none with `null`. |
| `GET /v1/introduction` | Whether the user and the Personal Agent have `met`. With `?begins=true`, a client says that it introduces them now, so the agent waits with its greeting. With `?include=agents`, it also has the `agents` that Starfen can run: whether each is `installed` and `signed_in`, the command to `sign_in`, how many `folders` the user worked in, and its `sources`, which are what it knows about them. Each of those has its `files` or `folders`, and whether it's `suggested` to read it. |
| `POST /v1/introduction` | Has the agent read the `sources` with these IDs, and sum them up. What happens comes as events: `introduction.read` for each agent, `introduction.thinking` with the model, `introduction.line` for each thing it found out, and at the end `introduction.completed` or `introduction.failed`. Nothing is kept. |
| `PUT /v1/introduction` | Keeps the `lines` that the user says are right, each with what it's `about`: `name`, `you`, `work`, or `ways`. With none, the two begin as strangers. |
| `GET /v1/machine` | Which agents this computer has, and what the user decided about them, and about its [files](#files). `version` is which Starfen this is, for people to read: [no client decides anything by it](#whether-a-client-fits). `POST` changes that, with a merge patch as well. See [work from the Personal Agent](#work-from-the-personal-agent). `tailscale` says whether Starfen keeps [Tailscale's forward](#through-tailscale) to itself: `on`, the `address` where other devices reach it then, and a `problem` if the forward couldn't be set. |
| `/v1/workspaces` | The folders that conversations got from Starfen, because they came without one. Each has the `id` and the `name` of its conversation, its `path`, how much it holds in `usage_bytes`, when it was used last, and a `status`: `in_use` while someone works there, `idle`, or `trashed`. `expires_at` is when it goes by itself, unless someone uses it before that. At `/v1/workspaces/{id}`, `POST` with `{"kept": true}` has it stay for good, and `DELETE` moves it to the user's Trash. `POST /v1/workspaces/{id}/restore` brings it back for as long as it's there. So does the next message to its conversation, whose `agent` says since when it's gone, in `workspace_trashed_at`. |
| `/v1/connections` | The services of the Personal Agent, and how they are. `POST` takes `{"mcpServers": {...}}`, as other apps have it, and answers before they are connected. `DELETE` removes one, with its settings. |
| `/v1/skills` | As OpenAI's, for what the Personal Agent knows how to do. `POST` takes the `files[]` of a skill, each called by its path in the skill's folder, or all of them in one zip, as `files`. `/v1/skills/{id}/content` has them in a zip again. There's only one version of each, and its `id` is the name of its folder. Adds who it was `written_by`, `agent` or `user`, how many `uses` it had and when the last was, in `used_at`, and the `automations` that name it. By itself, a skill also has its `text`, the names of its other `files`, and the `path` of its folder. `POST` with `{"put_away": true}` puts one away. It then has another `id`, a `put_away_at`, and is only in the list with `?put_away=true`. `false` brings it back. `DELETE` is for good, and only for what was put away. |
| `/v1/computers` | The computers. `POST` makes one and turns it on, with a `name`, an `image`, and a `size` if you like. With `"agent": "personal"`, it's the Personal Agent's own from then on. That takes `settings:manage` as well, and fails if it has one already. Without `agent`, it's nobody's. The image is an ID from `GET /v1/images`, or an address. The size has what should be different from what new ones get: `cpus`, `memory_gb`, or `disk_gb`. It answers at once, and `status` and `progress` say how far it is. At `/v1/computers/{id}`, `POST` takes a new `name`, `size`, or `folders`, and `DELETE` takes the computer away, with all that's in it and all its copies. `folders` are all folders of this computer that it sees, each with its `path` and whether it's `writable`. |
| `POST /v1/computers/{id}/start`, `/stop` | Turns it on or off. |
| `POST /v1/computers/{id}/restore` | Puts a copy of its disk back, while it's off. `backup` is when that copy was taken, as in the computer's `backups`. |
| `POST /v1/computers/{id}/control` | Says whose turn it is, with `{"by": "user"}` or `{"by": "agent"}`. |
| `POST /v1/computers/{id}/actions` | Does something there in the user's turn. The `actions` are those of OpenAI's own tool for computers. Text can be in any language. |
| `GET /v1/computers/{id}/picture` | What's on the screen, as a PNG. |
| `GET /v1/computers/{id}/screen` | The screen, live: VNC in a WebSocket, which clients such as noVNC can show. A browser can't send headers there, so the key goes in as the subprotocol `openai-insecure-api-key.{key}`, as in OpenAI's Realtime API, and what the device signed as `starfen-dpop.{proof}`. It closes when its key is taken away. A text such as `{"width": 500, "height": 860, "scale": 2}` gives the screen that shape in the user's turn, for as long as this is open, or until a text that says `null`. Each side has 320 to 2048 points, and `scale` is how many pixels one has, 1 or 2. |
| `/v1/files` | As OpenAI's, with the `purpose` `user_data`, and up to 1,000 on a page. Adds `path`, where the file is on this computer. In a message, `input_file` and `input_image` can give any file to any agent by its `file_id`. Each agent hears its whole path. A model also gets pictures themselves, and as much as Claude Code reads at a time: texts up to 50 KB, and PDFs up to 20 pages. Of anything longer, the agent reads what it needs. Working Agents use the folder of these files as their own: they read in there without asking, and change things as their permissions allow. The page lists them in Files, under Uploads. |
| `/v1/providers` | Where its models come from. A key goes in with `POST`, and never comes out again. `DELETE` removes a place, with its key. |
| `POST /v1/providers/chatgpt/sign-in` | Gives the address of the page where the user signs in. OpenAI then sends them back to `/auth/callback`, always on the computer with the browser. A client that opened that page can wait there itself, on a `port` of its own that it gives here. It then asks the server for the same path and query. |
| `/shared/{path}`, `/host/{path}` | The files on this computer. See [files](#files). |
| `POST /v1/links` | Takes the address of a `file`, and gives a `url` that a browser can load without a key. |
| `/v1/keys` | Who is let in: a key for each device and script, with its `scopes`. `DELETE` takes one away, with every device that it let in. `POST` makes one for a script, only for the owner. `/v1/keys/current` is the key that asks: every key can look at itself there, and `DELETE` disconnects it. See [keys](#keys). |
| `/v1/pairings` | How a new device gets its key: a code that works once, and someone who allows it. `scopes` says what the device will be able to do. See [keys](#keys). |

### Whether a client fits

Every answer under `/v1` has two headers, also for who isn't let in. `starfen-protocol` is how this server speaks, and `starfen-min-protocol` is the oldest way that still gets what it needs here. Both are whole numbers, `PROTOCOL` and `MIN_PROTOCOL` in `src/api/protocol.rs`.

A client knows its own number, and the oldest server that it works with. If the server's `starfen-protocol` is below that, the server is too old for it. If its own number is below `starfen-min-protocol`, the client is. It says so, and which of the two to update. The server refuses nobody for this: a script, or another program that talks to OpenAI's API, has no number.

`PROTOCOL` goes up by one when a client of the one before could no longer follow, because an address or a field is gone, or means something else. A new address or field changes nothing, and a client finds out what a server can do by what it answers. `MIN_PROTOCOL` goes up when the server stops keeping what an older client needs. Before 1.0.0 only the newest release is kept up, so the two go up together.

### Which build it is

`starfen --version` and `version` in `GET /v1/machine` name the build. A release is its three numbers, such as `0.2.0`, and a candidate for one is `0.2.0-rc.1`. A build in between says what it leads to and how far it is: `0.2.1-dev.17+g3f9a1c2` is 17 commits after the last release, at commit `3f9a1c2`. If something wasn't committed, the time of the build follows: `0.2.1-dev.17+g3f9a1c2.20261230T1340`. Before the first release, every commit counts. It's a name for people to read, and nothing is ordered by it.

`build.rs` asks git, and `src/version.rs` makes the name. `Cargo.toml` keeps three plain numbers, and [a rule](../lint/) has every project in this repository say the same ones. A build away from the repository only knows those. `STARFEN_VERSION` says the whole name from outside, for a release that is built before its tag is there.

## Files

| | |
| --- | --- |
| `/shared/{path}` | The one folder that the user shares. At first, there's none. Everything in it can be changed. If it isn't there, such as after it was moved, listing `/shared/` says why. |
| `/host/{path}` | Everything on this computer, by its whole path, except what's blocked. It's for looking. Only where agents work, and in the files with their instructions, things can also be changed. |
| `/links/{key}/{path}` | What a browser loads: one folder, only for looking, and only until Starfen ends. For a file right in your own folder, or above it, the key only opens that file. |

The first two speak [WebDAV](https://www.rfc-editor.org/rfc/rfc4918), and take a key. `PROPFIND` lists a folder, `MOVE` gives something another name or place, and `OPTIONS` says whether something can be changed. `PUT` takes `If-Match`, so nobody overwrites what they haven't seen. `DELETE` takes files, and folders with nothing in them. Addresses with `..` in them lead nowhere. The Finder can't connect yet, because it can't send a key, and it would need locks to change something.

The user chooses the shared folder in `/v1/machine`: `shared` is its path, or `null`. Some places are blocked, so no client gets to see them, not even in the shared folder: where people and programs have their keys, what browsers, mail, and messages keep, and Starfen's own keys. No setting opens them. Agents have permissions of their own, so none of this is about them.

In a browser, such an address opens the page that shows files, and it can be a bookmark. But a browser can't send a key when it loads a picture or another page. So the client asks for a link to that file, and gets one that opens no more than the folder it belongs to. A link is for that very folder: if the folder goes elsewhere, or something else takes its place, the link leads nowhere.

A page that an agent wrote could do harm if it ran as a part of the app. So the app is only at `127.0.0.1`, and such a page is shown at `localhost`. To a browser those are two different sites: the page has its own storage, but can't get to the key or the API. What's with it in its folder is only there for the browser to show: pictures, styles, scripts, and other pages. The page can't read a file there as it likes, not with `fetch` and not as a JSON module, because Starfen looks at what the browser says each one is loaded for. From another device, there's no such second name. There, the page runs in a sandbox, and can't keep anything.

## Keys

Every device and every script has a key of its own, and each can be taken away without the others noticing. A key is `sfk_`, 12 letters, `_`, and 52 more, such as `sfk_8f3k2m9q4x7d_…`. The 12 are its ID, `key_8f3k2m9q4x7d`, and no secret. The 52 are, and Starfen only keeps a hash of them. It's sent like OpenAI's, as `Authorization: Bearer`.

- **A script's key** is made by `starfen keys new --name "Backup"`, and shown once. Whoever has it can use it, so it belongs where secrets are kept. For a script on another computer, add where it reaches Starfen, as in `--at https://mac.example.ts.net`: from then on, Starfen answers at that address.
- **A device's key** only works on that device. The device makes a P-256 key pair that never leaves it: in the Secure Enclave, or in a browser as a key that can't be taken out. With each request, it signs what it asks for. So a key that got out of a device is worth nothing anywhere else.

### What a key may do

A key has scopes, and does nothing that they don't name. Unless you say otherwise, a key has `*`, which is everything.

```sh
starfen pair --scopes "*:write"                                          # a device that uses everything, and manages nothing
starfen keys new --name "Photos" --scopes "shared:write uploads:write"   # a script for files only
```

A scope is an area and a level, as in `shared:read`. A level has those before it: `read`, `write`, `manage`.

| | `read` | `write` | `manage` |
| --- | --- | --- | --- |
| `agents` | Conversations, what agents do, search, and the states that clients keep here | Talk to agents, answer and stop them, delete conversations, and change states | |
| `computers` | The list, and pictures of their screens | Turn them on and off, and use their screens | Make, change, and delete them, and put a copy back. To show one a folder of this computer also takes `host:manage` |
| `uploads` | The files you gave agents | Add and delete them | |
| `shared` | The [shared folder](#files) | Change what's in it | |
| `host` | The other files of this computer, but what's blocked | Change them where agents work | Decide which folders a computer sees |
| `settings` | The machine, where models come from, and services | | Change all of those |
| `keys` | Who is let in | | Pair devices, and take keys away |

- `*:write` is every area up to `write`. Such a device talks to agents and handles files, and can't change settings, pair devices, take keys away, or make and delete computers. That guards against a slip. It's no wall: whoever gives agents work can have them do anything on this computer, as [below](#what-doesnt-keep-others-out).
- `shared:write uploads:write` is files only, and that one is a wall: the shared folder, the files you gave agents, and nothing else.
- `*:read` only looks. It changes nothing, and the Personal Agent takes no note of it: not of its language, and not that it shows notifications.
- In `shared` and `host`, a scope can name a folder. `shared/photos:read` is that folder with all that's in it, and to such a key nothing else is there: the answer is the same `404` as for a file that doesn't exist. A space in a name is written `%20`.
- Several go in one line with spaces between them, or as a list: `"scopes": ["shared:write", "uploads:write"]` in `POST /v1/pairings` and `POST /v1/keys`.
- Nobody lets a device do more than they may themselves. A device that pairs another one hands on what it has, or less if it says so, and it can't allow a device that was offered more.
- What isn't a scope makes no key. `agents/…` and `computers/…`, for one agent or one computer, come later.

In the page, **Add a device** asks this before it shows a code: everything, `*:write` as "Can't manage", `shared:write uploads:write` as "Files only", or scopes that you write. Another choice is another code, because a code is made for its scopes, and where you allow the device, the page says once more what it will be able to do. A device only offers what it could hand on, and one that can't manage keys isn't shown how to add or remove any. The page itself starts from the agents, so for now it turns away a browser that was paired for files only: until it has a view for files alone, that choice is of use to other clients.

`GET /v1/keys/current` tells every key what it is and what it may do. When that's not enough, the answer is `403` with the code `insufficient_scope`, and it names a scope that would do: the whole area, also where a folder of it would be enough.

### Letting a device in

```
starfen pair --at https://mac.example.ts.net

1. Starfen shows a code: as a QR code, a link, and 16 letters to type. It's good once,
   for 5 minutes, and only at that address.
       https://mac.example.ts.net/#pair=K7QF3MXA9TBDW2HP      K7QF-3MXA-9TBD-W2HP
2. The device sends it, with its name and what it signed, and no key.
       POST /v1/pairings/claim   {"code": "K7QF-3MXA-9TBD-W2HP", "name": "My iPhone", "platform": "iOS"}
       200  {"object": "pairing.claim", "claim": "sfc_...", "check": "4827", "expires_at": ...}
   It shows the 4 digits.
3. Starfen says who asks, and from where, and shows the same 4 digits:
       "My iPhone" (iOS) wants in, through https://mac.example.ts.net, from 100.64.0.7.
       It shows a number. Allow it only if that's 4827.
       Allow it? [y/N]
4. The device waits for that.
       POST /v1/pairings/claim/key?wait=25   {"claim": "sfc_..."}
       202  {"object": "pairing.claim", "status": "claimed"}          nobody decided yet: ask again
       200  {"object": "key", "id": "key_...", "key": "sfk_...", "server": {"id": "srv_...", "name": "..."}, ...}
       403  pairing_denied          410  pairing_expired
```

Only the first device that sends a code gets anything from it. If the digits aren't the same, another device was faster: don't allow it. The key comes out once, and the pairing is over then. A link carries the code after `#`, so no server ever sees it in an address. A page that got its code from a link sends it only once someone presses, because a browser may load a page twice, or before anyone looks, and then the code would be gone. And a browser has one key pair, whichever of its pages came first. A device waits with `?wait=`, and doesn't ask in a loop: until it has a key, Starfen takes 64 requests from it in 5 minutes.

This needs no screen. `starfen pair` runs in any terminal, also over SSH on a server, and draws the QR code there. Without a terminal, it allows nobody. A client that's let in can do the same for the next device: `POST /v1/pairings` makes the code, `GET /v1/pairings/{id}?wait=25` says who asks, and `POST /v1/pairings/{id}/approve` allows it, or `DELETE` doesn't. A device that was let in by another one goes when that one is taken away.

A program on the same computer needs nobody to allow it, because only the owner can ask for that: `starfen pair --here --json` gives a code that's good for a minute, and only at Starfen's own address. `starfen open` does this for the browser.

### Through Tailscale

Other devices reach Starfen over HTTPS, through something in front of it. In a tailnet that's `tailscale serve`, and Starfen can keep it for you:

```sh
starfen tailscale on     # sets the forward now, and whenever Starfen starts
starfen tailscale        # says where your devices reach it
starfen tailscale off    # takes it away, and leaves Tailscale alone from then on
```

After that, `starfen pair` needs no `--at`: the code is for `https://your-computer.your-tailnet.ts.net`. Starfen sets the forward to the port that it really has, and takes it away when it stops, so nothing else that listens there later gets what your devices send. If Tailscale isn't up yet when Starfen starts, it tries again for ten minutes, and after that whenever someone asks how it is.

`on` is what you want, and stays where you put it. `tailscale` in `/v1/machine` says how it is right now: `address` is where devices reach Starfen, and it's `null` while they can't. Then `problem` says why, in a sentence to show as it is, such as "Tailscale is off, so your devices can't reach it.", and `fix` says what would help: `open` Tailscale, `get` it, or `null` if the sentence says it all. Once that's out of the way, the address is back by itself. Starfen asks Tailscale again when someone asks for `/v1/machine` or for a code, at most every 3 seconds, and never while nobody does. `on` with neither an address nor a problem means that it's still being set.

It only takes away what it set itself, and writes down what that is. A forward that you made by hand stays yours: if it leads to Starfen, Starfen uses it, and never removes it. And Starfen wants the address for itself. If something else is behind Tailscale's HTTPS port under this computer's name, or at another path of the same address, or the address is open to the internet through Funnel, it says so and sets nothing.

If Starfen ends with no chance to tidy up, because it's killed or the computer goes down, its forward stays. When it starts again, it knows that one as its own, and moves it if the port is another one by then. Until then, another program at that port would get what your devices send. So stop Starfen with Ctrl-C, or with `SIGTERM`.

Your tailnet needs MagicDNS and HTTPS certificates, both at <https://login.tailscale.com/admin/dns>, and Starfen tells you if one is missing. All of this is off until you switch it on. You can as well run `tailscale serve --bg --https=443 http://127.0.0.1:7827` yourself, and say `--at` when you pair.

### On the local network

Without Tailscale, devices on the same network can reach Starfen at this computer's own address there, over plain HTTP:

```sh
starfen network on     # lets in the network that this computer is on now
starfen network        # says where devices reach it, or that it's closed here
starfen network off    # closes it, and forgets every network
```

**Nothing encrypts what's sent this way. Anyone on that network could read it and take control.** So it's off until you switch it on, the app asks before it does, and this is what keeps it small:

- **Only the networks you said yes on.** A network is told by its router: that one's address and the address of its network card. Anywhere else Starfen doesn't listen at all, and `starfen network on` there adds that network. Switching it off forgets them all.
- **Only that network.** It listens at the one private address that this computer has there, such as `http://192.168.1.23:7827`, never at all of them, and takes what comes from a private address. What a router passes on from the internet is refused, and so is anything that names another host, or that something else passed on.
- **Only devices you paired**, with a code and your yes, as everywhere. `starfen pair` gives a code for this address when Tailscale isn't there.
- **A key counts the way it was paired, and no other.** One that was paired over HTTPS is refused here, so nothing that was safe starts to cross this network. One that was paired here counts nowhere else.
- **An app still keeps its key pair**, and signs each request, with an `htu` that begins with `http://`. Whoever reads along gets its key and a proof that was used, and neither is good for anything.
- **A browser can't**: a page that isn't encrypted has no way to keep a key pair. It sends the code with no proof, and its key works by itself, as a script's does. Whoever reads along there has it. `device.bound` in the pairing is `false` then, so you can see that before you allow it, and the page says in its banner that it isn't encrypted.

What none of this stops is someone on the network who doesn't just read, but changes what's sent: they can put their own request in place of a device's. Only encryption helps against that, which is what [Tailscale](#through-tailscale) is for.

`network` in `/v1/machine` has `on`, what you want, and how it is: `address` is where devices reach Starfen now, `here` is where they would on the network that this computer is on, and `null` on none. `paused` says that it's on, but not for this network, and `problem` why it can't listen where it should. `{"network": {"on": true}}` switches it on for the network of that moment. That's also how the next network is added.

While it's on, Starfen compares this computer's address with the last one every 5 seconds, which asks nobody anything, and looks at the router again when the address changed or someone asks. So it closes when you leave, and opens when you're back. While it's off, nothing runs. If Starfen can't see the network of a computer, `STARFEN_NETWORK` names a file that says it, in one line: the address with its port, and a name for the network.

### What a device signs

It's a [DPoP](https://www.rfc-editor.org/rfc/rfc9449) proof: a JWT in the header `DPoP`, new for each request.

```
header    {"typ": "dpop+jwt", "alg": "ES256", "jwk": {"kty": "EC", "crv": "P-256", "x": "...", "y": "..."}}
payload   {"jti": "f1c9...", "htm": "GET", "htu": "https://mac.example.ts.net/v1/models", "iat": 1766400000, "ath": "..."}
```

- `jti` is something new each time, 8 to 128 letters. A proof is good once.
- `htm` and `htu` are the method and the address, without what comes after `?`.
- `iat` is now. It may be 5 minutes off. Every answer has a `Date`, so a device whose clock is wrong can tell by how much.
- `ath` is the SHA-256 of the key, in base64url. It's needed whenever a key is sent.
- The signature is `r` and `s`, 32 bytes each, as ES256 has it.

The key can be written as `Authorization: DPoP sfk_...` or `Bearer sfk_...`. For a WebSocket in a browser, both go in as subprotocols. Its `htm` is `GET`, and its `htu` begins with `https://` as any other, not with `wss://`.

| | |
| --- | --- |
| `401 invalid_api_key` | There's no key, or it's wrong, was taken away, or wasn't used for 30 days. Or it came another way than it was paired: [the local network](#on-the-local-network) has keys of its own. Pair again. |
| `401 invalid_dpop_proof` | The key is right, but what the device signed isn't: it's missing, used before, for another request, or from a clock that's off. Sign again, and try once more. |
| `403 insufficient_scope` | The key is right, but may not do this. The message names the scope that it takes, and so does `WWW-Authenticate`. Pairing again doesn't help: the owner decides what a key may do. |
| `421` | Nothing is let in at this address, such as after its last device was taken away. Pair again. |
| `429 rate_limit_exceeded` | Too many wrong tries. `Retry-After` says how long to wait. |

### What keeps others out

- **Guessing.** A place can be wrong 10 times in a minute with keys, and 10 times with codes and claims. All places together can be wrong 100 times with each. After that, the answer is `429` until the minute is over. A right key always gets in, so nobody locks you out that way, and wrong keys never keep a new device from pairing. A place is the network address that a request came from, as the proxy saw it. Everything on this computer is one place, and so is everything that a proxy names no address for.
- **HTTPS.** On this computer, Starfen is at `http://127.0.0.1:7827`. From anywhere else it only answers over HTTPS, and only at an address that a device or a script is let in for, or is about to be: [`starfen tailscale on`](#through-tailscale) gives it one in your tailnet. What comes through Tailscale's Funnel, from the open internet, is refused. The one other way in is [the local network](#on-the-local-network), unencrypted, and only if you switch it on.
- **Its own name.** `127.0.0.1` and `localhost` are for programs on this computer alone. What a proxy passed on is refused there, so a proxy passes on the host that the device wrote, as Tailscale does.
- **Other pages.** A request from a page says which site that page is from. If that's not Starfen's own address, it's refused before any key is looked at.
- **Time.** A key that nobody used for 30 days is gone, and `expires_at` says when that would be.
- **A restart** forgets the codes that were out, and which proofs it saw in the last 5 minutes. Keys stay.

When a key is taken away, what it was reading along ends at once: streams of events, and screens. All [links](#files) to files end too, because they ask for no key. Clients that are still let in ask for new ones.

### What doesn't keep others out

- **Some scopes are as good as all of them.** With `agents:write`, a key gives agents work, and agents run programs as your user. Such a program reaches the owner's socket too, and could make a key for itself. With `host:write` as well, it needn't even ask an agent: a conversation says where its agent works, and files can be changed wherever an agent works. `settings:manage` decides which folder is shared and what agents may do, and can switch off the forward that devices come through. `host:manage` shows a computer any folder that isn't blocked, and `computers:write` uses computers where an agent may be signed in. So `*:write` keeps a device from managing by mistake, and keeps out nobody who means it. A key that's really meant for less has none of those. After you take away a device that you don't trust, look at `starfen keys` for keys that you didn't make.
- **Looking can set things off.** A request that only reads can have an agent's own program asked: which models it has, how much is left of its plan, and what changed in a folder.
- **`keys:manage` can't get more, but it can take away.** What it pairs gets no more than it has itself. But it removes any key, also one that may do more. The owner's socket always gets back in.
- **Proofs can be made ahead.** Starfen gives a device nothing new to sign each time, so whatever could sign with a device's key pair for a while, such as a script that got into the page, could have made proofs for later. Taking that device's key away ends it.
- **The local network, once you let it in.** What's sent there isn't encrypted. Whoever is on that network can read it, and with it the key of a browser. Someone who changes what's sent can act as any device there. See [on the local network](#on-the-local-network) for what it's kept to.
- **Other users of this computer.** While Starfen isn't running, anyone on this computer can listen at its address, and a browser can't tell. Starfen is for a computer that only you use.

### The owner

The `starfen` command needs no key. It reaches the server through `~/.starfen/starfen.sock`, which only your user on this computer can open. That's how the first device gets in, and how a server that nobody sits at is looked after. It has every scope, always. Only there can keys for scripts be made, and devices be allowed beforehand.

## What it keeps

Everything is in `~/.starfen`, or in `$STARFEN_HOME` if you set it. Only you can read it.

| | |
| --- | --- |
| `starfen.db` | Conversations and their items, shaped like OpenAI's. What was said to a Working Agent isn't here. It remembers that itself, but not what you decided when it asked, so that's here for all agents. So is which of its sessions you deleted. Also what clients remember here for each other, and who is let in: of each key, only a hash. |
| `starfen.sock` | Where the `starfen` command reaches the server while it runs. See [keys](#keys). |
| `open.html` | What `starfen open` shows the browser. Its code is good once, for a minute. |
| `tailscale.json` | Whether Starfen keeps [Tailscale's forward](#through-tailscale) to itself, and which forward it set, so that it never takes away another one. |
| `network.json` | Whether devices on [the local network](#on-the-local-network) get in, and on which networks: of each, its router's address and that of its network card. |
| `machine.json` | What you decided about the agents on this computer, and its files, and your time zone. Change it in a client, because Starfen only reads it when it starts. |
| `workspaces/` | Folders for conversations that didn't choose one. `workspaces.json` has those that you want to keep, and where the others are in the Trash. |
| `files/` | What you gave agents, in a folder for each day, with their own names. Another one with the same name that day gets a number, as in `Prices 2.xlsx`. Nothing is overwritten, so a message always means the file it meant. You can rename and move them in there, and Starfen finds them again. Once you delete the last conversation that has one, it [goes to the Trash](#what-goes-with-a-conversation). Its computers see this folder, for reading only. |
| `USER.md` | Who you are, for all Personal Agents that will be there. |
| `agents/personal/home/` | What the Personal Agent knows: `SOUL.md` says who it is, and `IDENTITY.md` has its name and look. `memory/` has what it remembers, in a folder for each way: `timeline/` with `MEMORY.md` and the notes of each day, `topics/` with a file for each topic, or `direct/` with only `MEMORY.md`. You can change all of them. |
| `agents/personal/skills/` | What you taught it: a folder for each skill, with a `SKILL.md`. Copy yours from other agents. `.archive/` has those that were put away, each with the Unix time of that in its name, as in `tea~1766703600`. |
| `agents/personal/` | `settings.json`, `automations.json`, `skills.json` with how often each skill was used, and `mcp.json` with the services you connected. The agent has no way to change its settings or services. |
| `agents/personal/backups/` | What it knew on each of the last days: a folder for every copy, called by when it was taken, with `USER.md` in it too. To take a change back, put a file from there in the place of the one in `home/`. |
| `agents/codex/homes` | Other folders where a Codex keeps its threads, one in each line, such as those of an app that has one for each account. Starfen finds them while a Codex runs there, and conversations can go on there later. |
| `computers/` | `computers.json` lists them, and `settings.json` has what you decided about all of them. `images/` has what they began with, `lima/` their disks, and `backups/` their copies. Delete them in a client, and not here. |
| `providers.json`, `secrets.json` | Where models come from, and the keys and tokens for them. `models.json` only remembers what they offer. |

It takes no more room than that needs:

- **Long items are packed.** What a tool answered, or a long text, lies in the table `packed`. The row in `items` then only has what a query looks for. A short item or a picture wouldn't get much smaller, so it stays as it is. Once a day, the database gives back what's empty in it, if that's much.
- **The same file takes room once.** If you give an agent a file again, it's a file of its own, but its bytes are shared with the first one until either changes. That needs a disk that can do this, such as any of a Mac.
- **Computers share what's the same,** with their template and with their copies. A template leaves out what was there only while it was made. What a computer deletes is given back at once, its log takes 100 MB at most, and packages go once they're installed. What Debian makes again in a moment goes when it's turned off, or every copy would have its own.
- **A folder that nobody uses goes to the Trash,** if Starfen made it for a conversation. That's after 30 days, unless you say otherwise, and the days begin again each time that something changes in it or someone writes to its agent. It stays while an agent works or waits there, and if you said to keep it. Starfen looks a minute after it starts, and then once a day. What was said there stays either way, and with the next message the folder is back. If the Trash was emptied by then, it's a new one.
- **What's easy to get again doesn't stay.** An image goes 14 days after a computer was last made from it. So does a template, or within a day if there's no computer left that began with it. What broke off halfway goes after a day.
- **Time Machine leaves out** images, templates, and copies of disks. Those can be had again, or are there for each day already. The computers are in it, and all else is too.

## Adding to it

- **A kind of object.** Add one file per layer, named after it: rules in `objects/`, queries in `store/`, handlers in `api/`. List its addresses in `api/mod.rs`, and what a key needs for each in `api/needs.rs`. A test fails as long as one is missing there.
- **A table or column.** Change `store/schema.sql`. Until the first release there are no migrations, so a database that exists already gets the change by hand. Only a new table or index with `IF NOT EXISTS` is made by itself.
- **Something the Personal Agent can do.** If a service has it, connect that. Nothing has to be written. Otherwise, implement `Scope` in a new file in `personal/scopes/`, and list it in `mod.rs` there. It then has its own switch, and the server checks each call. If it makes the agent wake up, add the reason to `Why` in `personal/turn.rs`. There you only say whether the user brought it about, and that decides about the model.
- **Another way to talk to models.** Implement `Format` in a new file in `personal/providers/`, and say in `mod.rs` there which addresses talk like that. `tests/layers.rs` checks that nothing else has to know.
- **Another way to remember.** Implement `Way` in a new file in `personal/scopes/memory/`, called by its ID like its folder, and add it to `WAYS` in `memory.rs`. Then the user can choose it. `tests/layers.rs` checks that nothing else knows the files of a way.
- **Something that every computer should have.** Add it to `computers/linux/setup.rs`. Every computer then runs the setup again.
- **A Working Agent.** Add a folder, and one line. See [Working Agents](#working-agents).

To see more of what happens inside, start it with `RUST_LOG=info,starfen=debug,rmcp=off`. Then the log also says how much a model read, and how much of that it still knew.

## Before a pull request

CI runs these, plus `cargo deny check`:

```sh
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test
```

The rules about the whole repository, such as how long a comment may be and how workflows are named, are tests in [`lint/`](../lint/). What tests make up, such as people, files and models, is in [`scenarios/`](../scenarios/). CI runs the same three commands in both.
