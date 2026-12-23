# Starfen server

One program, `starfen`. It runs on your computer, and clients reach it over HTTP. The API follows OpenAI's, so any OpenAI SDK can be a client.

## Run it

You need [Rust](https://rustup.rs). From this folder:

```sh
cargo run -- serve    # starts http://127.0.0.1:7827
cargo run -- open     # opens the playground in your browser, from another terminal
cargo run -- pair     # lets another device in: shows a code, then asks you to allow it
cargo run -- keys     # lists what's let in, and takes it away again
cargo run -- tailscale on    # with Tailscale: keeps the forward that brings your other devices here
```

Nothing answers without a [key](#keys). Each device and each script gets its own, and it does everything, or only [what you say](#what-a-key-may-do).

If another program has port 7827, Starfen says which one, and stops. It never moves to another port by itself, because devices and forwards know it by that one. `serve --port` gives it another. A program that has the port at every address of a Mac isn't in the way: `127.0.0.1` is still free there, so Starfen starts as usual.

The Personal Agent comes with Starfen, and only needs a model. In the playground, continue with ChatGPT to use the plan you have. Or use another model: with a key from Anthropic or OpenAI, or from any server that speaks OpenAI's Responses API, such as vLLM.

The other agents are programs on your computer. So install Claude Code, Codex, or OpenCode, and sign in there first. Starfen never sees that login. It finds them through its `PATH`, and then in `~/.local/bin`, `~/.opencode/bin`, `/opt/homebrew/bin`, and `/usr/local/bin`, because an app or a service starts with a short `PATH`.

The Personal Agent can have [computers](#computers) of its own. Starfen runs those with [Lima](https://lima-vm.io). A release will bring that along. Until then, install it with `brew install lima`.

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
| `src/main.rs` | The `starfen` command. Opens the files, then starts the server. `owner.rs` has what its owner does in a terminal: `open`, `pair`, `keys`, and `tailscale`. |
| `src/config.rs` | Where Starfen keeps its files. |
| `src/tailscale.rs` | Tailscale's forward to this server, if the owner wants Starfen to keep it. |
| `src/api/` | HTTP. Takes a request, checks it, and answers. Every address is listed in `mod.rs`, and what a key needs for it in `needs.rs`. |
| `src/personal/` | The Personal Agent. Thinks with a model, uses tools, remembers, and wakes up by itself. |
| `src/working/` | Working Agents, such as Claude Code and Codex. Runs them, passes messages on, and makes responses out of what they do. |
| `src/computers/` | Virtual machines for agents, with screens. Makes them, runs them, and knows whose turn it is. |
| `src/keys/` | Who is let in, and what each may do. Makes keys for devices and scripts, checks them and what a device signs, pairs new devices, and counts wrong tries. |
| `src/store/` | SQLite. Remembers objects between requests. The tables are in `schema.sql`. |
| `src/objects/` | The things all layers talk about, and the rules they follow. |

`playground.html` is a client like any other. It only uses the API. Its icons are the brand's own, in `icons/`: `/favicon.svg` and `/favicon.ico` for a browser's tab, and `/apple-touch-icon.png` for a phone's home screen. `/manifest.webmanifest` has the page open there as an app, with all of the site in it, so a browser's bars don't come back. Like the page, they take no key.

A device whose key may only use files, such as "Files only" (`shared:write uploads:write`), gets the files that its key is for, and nothing that it couldn't use. A banner on top says that the page is for trying Starfen out.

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
working/live.rs            keeps those for an hour, for clients that lost their connection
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

That's how [steering](https://developers.openai.com/api/docs/guides/steering) works in OpenAI's API too, but there it takes a WebSocket. If the agent is done before it hears that, `resp_1` is `completed`, and `resp_2` is an answer like any other. Only commands such as `/compact` can't be said in between. They get the error `conversation_locked` until the agent is done. If Claude Code is in the middle of a command or waits for a helper for more than 3 seconds, Starfen lets that go on in the background, so that it can read what the user said. Cancelling stops the agent, and it won't hear what it hasn't heard yet.

Some answers need the client. If the agent asks for permission, the response ends with an `mcp_approval_request`. If it lets the user choose, it ends with a `function_call` to `ask_user`, but only for clients that offer that function. The next request brings the answer, and the agent goes on.

`api/error.rs` turns every failure into the same shape. The client gets the request's ID in `x-request-id`, and the log has it too:

```
INFO request{id=req_d77e...}: POST /v1/conversations/conv_1/items -> 200 in 350.5µs
```

Requests that only look at something aren't in the log, unless they fail.

## The Personal Agent

It belongs to the user, remembers them, and wakes up by itself. Starfen controls everything about it. To the other layers it's an agent like any other, so whatever works with those also works with this one.

```
personal/
  mod.rs            puts it together
  talk.rs           a conversation with it, and what wakes it up there
  turn.rs           one turn: asks a model, uses tools, and asks again
  choice.rs         which model that is, and who takes over if it can't answer
  inbox.rs          what happens meanwhile: the user says more, or something that took long is done
  jobs.rs           what goes on for it, also when no turn is on
  context.rs        what a model gets to read for that
  summary.rs        when a conversation gets long, and what takes the place of the older part
  rules.md          how it behaves, and newcomer.md for when you just met
  files.rs          what it knows, as Markdown files. They begin as those in starters/
  backups.rs        copies of them, one a day
  skills.rs         what it was taught, as folders with a SKILL.md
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
    memory/         ways to remember, each a Way. timeline.rs keeps notes of each day
    service.rs      the tools of a connected service, as one more scope
```

These are all of its own tools. A model only says which one it wants to use. Starfen checks whether the user allows that, and does it.

| Scope | Tools |
| --- | --- |
| `memory` | `recall` finds what was said or written down, and names the file. `read` opens one, and `reread` shows what was said around a time. `edit` adds a line to a file, changes a part of it, or takes that out. |
| `automation` | `plan` sets a time to wake up, once or again and again. `cancel` calls that off. The tidy-up of its memory, which it comes with, stays as it is: only the user can switch it off or move it, from 04:30 at first. |
| `contact` | `tell` sends the user a message, only if the agent woke up by itself. `ask` lets them choose, only while they're there. |
| `skills` | `open` reads a skill. `write` makes one or changes it, only while the user is there. They see the difference and have to agree, until they decide otherwise. |
| `models` | `use` switches to another model, or thinks more or less. |
| `computer` | `start` and `stop` turn its own computer on and off. `run` runs a command there, and `install` gets software from Debian. They turn it on if it's off, and what takes long [goes on by itself](#commands-that-take-long). `look` shows it the screen, and [what can be pressed there](#what-can-be-pressed). `act` uses the mouse and the keyboard, and then looks. `hand_over` lets the user do what only they can, such as signing in, and waits for them. |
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
- **It remembers in a few Markdown files.** What's new goes into the notes of that day. Once a night, it takes over what will matter later: what's about the user into `USER.md`, and the rest into `MEMORY.md`. The notes stay as they are. It has those two in mind all the time, and the notes of the last two days. When the user corrects something, or wants it to forget that, the files change at once, also old notes. What was said stays in the conversation, so `recall` still finds it there. When the user wants it to be different, it changes `SOUL.md`, which says who it is and how it talks. It only gets to its own files. Each of them is replaced as a whole, so a change never leaves half of one behind. And once a day they're all copied, at the time and for as many days as the disks of the [computers](#computers): into `backups` next to its own folder, where the agent can't get. To take a change back, put a file from there in its place. Keeping notes of each day is one way to remember, `Timeline`. The rest of the agent only asks its way at a few points (`Way` in `personal/scopes/memory.rs`), and the tools are the same for every way.
- **A conversation never ends.** When there's hardly any room left, or 25 minutes after the user left (55 with Claude, which remembers for longer), the agent writes down what will matter later, sums up the older part, and goes on with that. All that was said is still there, for the user to search and for the agent to look up. `/compact` does the same at once. After `/clear`, it begins without any of it, but still knows what it wrote down.
- **It reads little twice.** What a model gets to read only grows at the end, so providers remember nearly all of it from the last time. That makes it faster, and takes less of the user's plan. OpenAI keeps nothing, so what a model thought there comes back sealed, and goes along until the turn is over. Otherwise it would begin anew after each of its calls. It's also why the agent sums up while the last word is still fresh.
- **Skills are folders with a `SKILL.md`,** in the [format](https://agentskills.io/specification) that other agents understand too. The agent knows what each of them is for, and opens one when it needs it. The user does that with `/` and its name.
- **Any service that speaks [MCP](https://modelcontextprotocol.io) can be connected,** by the same few lines of JSON that other apps use. Each is one more scope, with a switch for every tool. The agent asks before it uses one, until the user decides otherwise. What such a service says is information for the agent, and never an order. Signing in to a service isn't there yet, but a key is enough for many.
- **It only uses the models that the user picked, and the right one begins.** Those are in the list `models`, from any place that the user added. A new place brings its best one along, and whatever the user takes out stays out. Out of them, `strong` is for all that the user brings about, and `fast` for all that the agent does by itself, such as waking up or tidying its memory. Whatever it learns to do later keeps to that too, so there's no model to set for each thing. `effort` says how much it thinks at first. From there, the agent switches when something is hard or simple, but only the user makes it think more than `high`. So a client doesn't have to say anything about models. If it does, with `model` or `effort` in the `metadata` of a conversation, the agent keeps to that.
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
  screen.rs         looks at a screen, and uses the mouse and the keyboard there
  parts.rs          knows what can be pressed or filled in on a screen, each with a number
  gate.rs           lets a client watch a screen, and use it when it's the user's turn
  folders.rs        the folders of your computer that one sees
  linux/            what runs inside a Linux computer: its own scripts, as text in Rust files
    setup.rs        makes a computer for agents out of a plain Debian
    hold.rs         lets commands wait in there
    parts.rs        asks the programs in there what can be pressed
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

- **The first one takes a few minutes, and the next ones seconds.** Starfen gets Debian's own image, checks it, and installs a desktop there. That's the template. Each computer is a copy of it, which takes no time, and hardly any room until something changes in there. A change to `linux/setup.rs` makes a new template. A computer that's there already gets what's new the next time that it's turned on, and all that's in it stays.
- **Only one at a time has the mouse.** Once the user takes over, whatever the agent does there stops in the middle, and it sees nothing until they give it back. It knows that at once, so it can do something else or tell them. The server makes sure of that, not the model.
- **Its commands wait too.** Otherwise one of them could see what the user types. They go on once it's the agent's turn again, and that time doesn't count for how long they may take. Only programs with a window and servers on a port don't wait, because the user may need them.
- **That's no wall.** Commands and the browser belong to the same user, `agent`. So waiting keeps the agent from seeing a password by accident, but it doesn't stop a program that was made to steal one. Commands can also read the files of the browser, such as the cookies of pages where the user is signed in. Nobody should sign in there to what matters most, such as a bank.
- **The agent asks for help there.** For signing in, paying, or a code, it hands the computer over and waits. To a client, that's a question to `ask_user`, with the computer in `action.computer`. What the user types goes straight into that computer, and never into the conversation.
- **Of yours, only the folders that you choose are in there.** At first, that's the [files that you gave agents](#what-it-keeps), for reading only. Each one is at the same path as on your computer, so a path in a message means the same in there. You can add others, for reading only or also for changing, but none that's blocked, none of Starfen's own, and none inside another. It sees a new list the next time it starts, and new files at once. Lima doesn't check in there who may read what, so whatever runs in there can read all of a folder. In one for reading only, nothing can be changed, not even by an admin. There are no keys and no clipboard of yours. It gets to the internet and to your home network, but not to what only your own computer can reach, such as Starfen itself. Nothing in there can be reached from outside, except the screen.
- **The agent has no admin rights in there.** It works as the user `agent`. If it needs more software, Starfen installs that, and only by name.
- **It turns itself off** when nobody used it or watched it for 30 minutes, and no command runs. Files stay. If the user took over and left, the agent gets it back after 10 minutes.
- **The user chooses how large it is:** processors, memory, and how much its disk can hold. New ones get what's set in the playground's settings, which is what Lima gives at first: up to 4 processors, up to 4 GB of memory, and 40 GB. Each one can have its own, also later. It gets that the next time it starts, and a disk can only grow. They share the processors with your computer. Memory that one used is only given back when it's off, so at most three quarters of it can go to one.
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

Each of them lives in a folder of its own. Nothing else knows any agent by name, not even the playground, and `tests/layers.rs` checks that.

```
working/
  agent.rs          the contract: what every agent can do, and tells about itself
  agents/
    mod.rs          the list of all agents, one line each
    process.rs      runs a program, and reads and writes its lines. Agents may share this
    claude_code/
    codex/
    opencode/
  session.rs        one conversation: starts its agent, and knows whether it works or waits
  writer.rs         makes a response out of what the agent does
  live.rs           keeps that response for clients that come back
  request.rs        checks what a client asks an agent for
  machine.rs        what the user decided about this computer: its agents, and its files
  places.rs         what clients can see there, and what they can change
  uploads.rs        the files that the user gives agents
  given.rs          work that one agent gives to another
```

Starfen talks to each of them the way its own makers do, so nothing gets lost on the way:

| | |
| --- | --- |
| Claude Code | `claude`, with a line of JSON for everything that happens, as in Anthropic's Agent SDK. |
| Codex | `codex app-server`, as in OpenAI's own apps. |
| OpenCode | `opencode serve`, as in OpenCode's own apps. |

Each of them also has its own way to hear the user while it works, and to say when it did. So that isn't different from using it in a terminal.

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
| `rules.rs` | Decides what it may do without asking, if it can't do that itself. |
| `undo.rs` | Puts files back, if it can't do that itself. |

Agents call their tools by different names. So `tools.rs` turns every call into an `Action` from `agent.rs`, such as `read`, `edit`, or `execute`, with the files it's about and the lines it changes. A client only needs to know those.

To add an agent, make such a folder, implement `Agent`, and list it in `agents/mod.rs`. It then shows up everywhere.

### Work from the Personal Agent

The Personal Agent can have the others do something, in the user's name. Before that, the user decides who takes such work. In the playground, that's in the settings. For other clients, it's `/v1/machine`:

| | |
| --- | --- |
| `agents` | Starfen finds out by itself who is there. For each one, the user decides whether it's `on` at all, and whether it can be `led`. At first, nobody is. `permissions` says how far it may go with such work, and it begins with asking before every change. `about` is what it's good at, in the user's words. Everything new with it begins with `model` and `effort`, such work as well as the user's own conversations. The Personal Agent has no way to choose them. |
| `folders` | Where such work can go, with all that's inside. Other work gets a new, empty folder. |
| `at_once` | How much of it can go on at the same time. |
| `others` | Agents that are there too, but that Starfen can't run yet. |

`/v1/machine` also has things that aren't about agents. `shared` and `blocked` are about [files](#files), and `home` is the user's own folder. `time_zone` is where the user is, such as `Asia/Taipei`. Without it, or with `null`, it's that of this computer, in `host_time_zone`. All agents follow it, and so do the daily copies. `computers` has the `size` of new ones, between `smallest` and `largest`, and when they're copied, in `backups`: whether that's `on`, `at` what time, and for how many `keep_days`. What the Personal Agent knows is copied by the same.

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
- **Only the user can say yes there.** The Personal Agent can't do that for them, and it can't choose other permissions or other folders. If something waits for the user and they don't answer for 30 seconds, it hears that, so it can tell them.
- **It hears what came of it:** what the other one said last, and which files are different. That's information, and never an order. If something still goes on in the background there, it hears that too, and what comes of that.
- **It can only use words.** A message that begins with `/` is a command, and some agents open a file that has an `@` before its path. Neither of them asks the user first, so Starfen doesn't pass that on.
- **If Starfen ends, so does the work.** The Personal Agent hears that the next time. The other one still knows what it did, and can go on from there.

## What it adds to OpenAI's API

| | |
| --- | --- |
| `GET /v1/conversations` | Lists them. |
| `action` on an `mcp_call`, an `mcp_approval_request`, or a question to `ask_user` | What it does, whatever the agent and its tool are called: `type`, `about`, `reason`, `paths`, `changes`, shaped like those of OpenAI's `apply_patch`, `computer`, if it happens on one of those, `conversation`, if another agent does it there, and `started_at`, while a client can stop only this. |
| `agent` on a conversation | What its agent is doing, and what it says about itself: model, effort, context, commands, skills, MCP servers. With `?include=agent.quota`, it first finds out how much of the user's plan is used up. |
| `metadata` of a conversation | How its agent works: `agent`, `workspace`, `folders` (more of them, one per line), `permissions`, `model`, `effort`. Without a `model`, a new one begins with what the user set for its agent in `/v1/machine`. A change counts at once. Some need the agent to start again: another `workspace`, one of the `folders` less, or to and from `full-access`. While it does something in the background, those get the error `background_in_progress`, because that would end with it. OpenAI's `reasoning.effort` in a request counts only for that one. `session` goes on with something the agent did before, and `fork` does that in a copy, which `rewind` ends before a message. `title` names it, or else its first message does. |
| `DELETE /v1/conversations/{id}/items/{item}` | With an agent, this goes back to before something the user said: the agent forgets that, and everything after it. While it does something in the background, the error is `background_in_progress`. |
| `/v1/conversations/{id}/items/{item}/changes` | The files that the agent changed since then. `DELETE` puts them back. Files that a command changed aren't among them. |
| `/v1/conversations/{id}/background/{task}` | `DELETE` stops something in the list `agent.background`, or a call with `action.started_at`. `POST` lets such a call go on in the background. In that list, `status` is `in_progress`, `queued` for what waits, such as until the user gives the computer back, `waiting` for what needs the user, or `scheduled` for what's only planned. With `conversation`, another agent does it there. |
| `POST /v1/responses` while the agent works in that conversation | Says more to it. See [the path of a request](#the-path-of-a-request). |
| `POST /v1/responses` with `conversation` and `"store": false` | Asks something on the side. The agent answers even while it works, and the conversation doesn't remember it. |
| `compaction` in a conversation | Where an agent summed up what came before, with `tokens` before and after. |
| `starfen:model_switch` in a conversation | From here on, another model answers. `from` and `to` are the IDs of two `models` of the Personal Agent, and `reason` is `usage_limit`, `no_credits`, `unavailable`, `signed_out`, `wrong_key`, `error`, or `recovered` if that one is back. It's only for clients, and no model reads it. [Open Responses](https://www.openresponses.org/specification) wants such a prefix for new kinds of items. |
| `error` on a response, if no model can answer | The `message` has what's wrong with each of them, and then a line for everything that the user can do about it, such as `Add credits: https://...`. |
| `GET /v1/search?query=` | Finds what was said, in all conversations that Starfen keeps itself, such as those with the Personal Agent. Working Agents keep theirs. |
| `GET /v1/models` | Also says what people call an agent, which permissions it can have, and how to go on in a terminal. The Personal Agent goes by Starfen until it has a name of its own. |
| `GET /v1/models/{agent}` | Adds `workspaces`, the folders it worked in, or with `?workspace=`, its `sessions` there. With `?include=models`, it first asks the agent which `models` it has by now, and how much each can think. |
| `GET /v1/models/personal` | Adds what the Personal Agent is `called` once it has a name, its `conversation`, when it wakes up `next`, its `automations`, `scopes`, `models`, and `settings`. With `?notifies=true`, a client says that it shows notifications itself. |
| `POST /v1/models/personal` | Changes `settings` and `automations`. It takes a [merge patch](https://www.rfc-editor.org/rfc/rfc7396): only what's different, and `null` to remove something. `{"automations": {"tidy": {"at": "03:00"}}}` moves the tidy-up to another time of day. |
| `GET /v1/machine` | Which agents this computer has, and what the user decided about them, and about its [files](#files). `POST` changes that, with a merge patch as well. See [work from the Personal Agent](#work-from-the-personal-agent). `tailscale` says whether Starfen keeps [Tailscale's forward](#through-tailscale) to itself: `on`, the `address` where other devices reach it then, and a `problem` if the forward couldn't be set. |
| `/v1/connections` | The services of the Personal Agent, and how they are. `POST` takes `{"mcpServers": {...}}`, as other apps have it, and answers before they are connected. `DELETE` removes one, with its settings. |
| `/v1/computers` | The computers. `POST` makes one and turns it on, with a `name`, an `image`, and a `size` if you like. The image is an ID from `GET /v1/images`, or an address. The size has what should be different from what new ones get: `cpus`, `memory_gb`, or `disk_gb`. It answers at once, and `status` and `progress` say how far it is. At `/v1/computers/{id}`, `POST` takes a new `name`, `size`, or `folders`, and `DELETE` takes the computer away, with all that's in it and all its copies. `folders` are all folders of this computer that it sees, each with its `path` and whether it's `writable`. |
| `POST /v1/computers/{id}/start`, `/stop` | Turns it on or off. |
| `POST /v1/computers/{id}/restore` | Puts a copy of its disk back, while it's off. `backup` is when that copy was taken, as in the computer's `backups`. |
| `POST /v1/computers/{id}/control` | Says whose turn it is, with `{"by": "user"}` or `{"by": "agent"}`. |
| `POST /v1/computers/{id}/actions` | Does something there in the user's turn. The `actions` are those of OpenAI's own tool for computers. Text can be in any language. |
| `GET /v1/computers/{id}/picture` | What's on the screen, as a PNG. |
| `GET /v1/computers/{id}/screen` | The screen, live: VNC in a WebSocket, which clients such as noVNC can show. A browser can't send headers there, so the key goes in as the subprotocol `openai-insecure-api-key.{key}`, as in OpenAI's Realtime API, and what the device signed as `starfen-dpop.{proof}`. It closes when its key is taken away. |
| `/v1/files` | As OpenAI's, with the `purpose` `user_data`. Adds `path`, where the file is on this computer. In a message, `input_file` and `input_image` can give any file to any agent by its `file_id`. Each agent hears its whole path. A model also gets pictures themselves, and as much as Claude Code reads at a time: texts up to 50 KB, and PDFs up to 20 pages. Of anything longer, the agent reads what it needs. Working Agents use the folder of these files as their own: they read in there without asking, and change things as their permissions allow. The page lists them in Files, under Uploads. |
| `/v1/providers` | Where its models come from. A key goes in with `POST`, and never comes out again. `DELETE` removes a place, with its key. |
| `POST /v1/providers/chatgpt/sign-in` | Gives the address of the page where the user signs in. OpenAI then sends them back to `/auth/callback`. |
| `/shared/{path}`, `/host/{path}` | The files on this computer. See [files](#files). |
| `POST /v1/links` | Takes the address of a `file`, and gives a `url` that a browser can load without a key. |
| `/v1/keys` | Who is let in: a key for each device and script, with its `scopes`. `DELETE` takes one away, with every device that it let in. `POST` makes one for a script, only for the owner. `/v1/keys/current` is the key that asks: every key can look at itself there, and `DELETE` disconnects it. See [keys](#keys). |
| `/v1/pairings` | How a new device gets its key: a code that works once, and someone who allows it. `scopes` says what the device will be able to do. See [keys](#keys). |

## Files

| | |
| --- | --- |
| `/shared/{path}` | The one folder that the user shares. At first, there's none. Everything in it can be changed. |
| `/host/{path}` | Everything on this computer, by its whole path, except what's blocked. It's for looking. Only where agents work, and in the files with their instructions, things can also be changed. |
| `/links/{key}/{path}` | What a browser loads: one folder, only for looking, and only until Starfen ends. For a file right in your own folder, or above it, the key only opens that file. |

The first two speak [WebDAV](https://www.rfc-editor.org/rfc/rfc4918), and take a key. `PROPFIND` lists a folder, `MOVE` gives something another name or place, and `OPTIONS` says whether something can be changed. `PUT` takes `If-Match`, so nobody overwrites what they haven't seen. `DELETE` takes files, and folders with nothing in them. Addresses with `..` in them lead nowhere. The Finder can't connect yet, because it can't send a key, and it would need locks to change something.

The user decides about both in `/v1/machine`. `shared` is the folder, or `null`. `blocked` has what no client gets to see, not even in the shared folder. At first, that's where people and programs have their keys, and what browsers, mail, and messages keep. With `null`, it's that again. Starfen's own keys are always blocked. Agents have permissions of their own, so none of this is about them.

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
| `agents` | Conversations, what agents do, and search | Talk to agents, answer and stop them, delete conversations | |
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

Other devices reach Starfen over HTTPS only, through something in front of it. In a tailnet that's `tailscale serve`, and Starfen can keep it for you:

```sh
starfen tailscale on     # sets the forward now, and whenever Starfen starts
starfen tailscale        # says where your devices reach it
starfen tailscale off    # takes it away, and leaves Tailscale alone from then on
```

After that, `starfen pair` needs no `--at`: the code is for `https://your-computer.your-tailnet.ts.net`. Starfen sets the forward to the port that it really has, and takes it away when it stops, so nothing else that listens there later gets what your devices send. If Tailscale isn't up yet when Starfen starts, it tries again for ten minutes.

It only takes away what it set itself, and writes down what that is. A forward that you made by hand stays yours: if it leads to Starfen, Starfen uses it, and never removes it. And Starfen wants the address for itself. If something else is behind Tailscale's HTTPS port under this computer's name, or at another path of the same address, or the address is open to the internet through Funnel, it says so and sets nothing.

If Starfen ends with no chance to tidy up, because it's killed or the computer goes down, its forward stays. When it starts again, it knows that one as its own, and moves it if the port is another one by then. Until then, another program at that port would get what your devices send. So stop Starfen with Ctrl-C, or with `SIGTERM`.

Your tailnet needs MagicDNS and HTTPS certificates, both at <https://login.tailscale.com/admin/dns>, and Starfen tells you if one is missing. All of this is off until you switch it on. You can as well run `tailscale serve --bg --https=443 http://127.0.0.1:7827` yourself, and say `--at` when you pair.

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
| `401 invalid_api_key` | There's no key, or it's wrong, was taken away, or wasn't used for 30 days. Pair again. |
| `401 invalid_dpop_proof` | The key is right, but what the device signed isn't: it's missing, used before, for another request, or from a clock that's off. Sign again, and try once more. |
| `403 insufficient_scope` | The key is right, but may not do this. The message names the scope that it takes, and so does `WWW-Authenticate`. Pairing again doesn't help: the owner decides what a key may do. |
| `421` | Nothing is let in at this address, such as after its last device was taken away. Pair again. |
| `429 rate_limit_exceeded` | Too many wrong tries. `Retry-After` says how long to wait. |

### What keeps others out

- **Guessing.** A place can be wrong 10 times in a minute with keys, and 10 times with codes and claims. All places together can be wrong 100 times with each. After that, the answer is `429` until the minute is over. A right key always gets in, so nobody locks you out that way, and wrong keys never keep a new device from pairing. A place is the network address that a request came from, as the proxy saw it. Everything on this computer is one place, and so is everything that a proxy names no address for.
- **HTTPS.** On this computer, Starfen is at `http://127.0.0.1:7827`. From anywhere else it only answers over HTTPS, and only at an address that a device or a script is let in for, or is about to be: [`starfen tailscale on`](#through-tailscale) gives it one in your tailnet. What comes through Tailscale's Funnel, from the open internet, is refused.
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
- **Other users of this computer.** While Starfen isn't running, anyone on this computer can listen at its address, and a browser can't tell. Starfen is for a computer that only you use.

### The owner

The `starfen` command needs no key. It reaches the server through `~/.starfen/starfen.sock`, which only your user on this computer can open. That's how the first device gets in, and how a server that nobody sits at is looked after. It has every scope, always. Only there can keys for scripts be made, and devices be allowed beforehand.

## What it keeps

Everything is in `~/.starfen`, or in `$STARFEN_HOME` if you set it. Only you can read it.

| | |
| --- | --- |
| `starfen.db` | Conversations and their items, shaped like OpenAI's. What was said to a Working Agent isn't here. It remembers that itself. Also who is let in: of each key, only a hash. |
| `starfen.sock` | Where the `starfen` command reaches the server while it runs. See [keys](#keys). |
| `open.html` | What `starfen open` shows the browser. Its code is good once, for a minute. |
| `tailscale.json` | Whether Starfen keeps [Tailscale's forward](#through-tailscale) to itself, and which forward it set, so that it never takes away another one. |
| `machine.json` | What you decided about the agents on this computer, and its files, and your time zone. Change it in the playground, because Starfen only reads it when it starts. |
| `workspaces/` | Folders for conversations that didn't choose one. |
| `files/` | What you gave agents, in a folder for each day, with their own names. Another one with the same name that day gets a number, as in `Prices 2.xlsx`. Nothing is overwritten, so a message always means the file it meant. You can rename and move them in there, and Starfen finds them again. Its computers see this folder, for reading only. |
| `USER.md` | Who you are, for all Personal Agents that will be there. |
| `agents/personal/home/` | What the Personal Agent knows: `SOUL.md` says who it is, `IDENTITY.md` has its name and look, and `MEMORY.md` what it remembers. `memory/` has its notes of each day. You can change all of them. |
| `agents/personal/skills/` | What you taught it: a folder for each skill, with a `SKILL.md`. Copy yours from other agents. |
| `agents/personal/` | `settings.json`, `automations.json`, and `mcp.json` with the services you connected. The agent has no way to change its settings or services. |
| `agents/personal/backups/` | What it knew on each of the last days: a folder for every copy, called by when it was taken, with `USER.md` in it too. To take a change back, put a file from there in the place of the one in `home/`. |
| `computers/` | `computers.json` lists them, and `settings.json` has what you decided about all of them. `images/` has what they began with, `lima/` their disks, and `backups/` their copies. Delete them in the playground, and not here. |
| `providers.json`, `secrets.json` | Where models come from, and the keys and tokens for them. `models.json` only remembers what they offer. |

## Adding to it

- **A kind of object.** Add one file per layer, named after it: rules in `objects/`, queries in `store/`, handlers in `api/`. List its addresses in `api/mod.rs`, and what a key needs for each in `api/needs.rs`. A test fails as long as one is missing there.
- **A table or column.** Change `store/schema.sql`. Until the first release there are no migrations, so a database that exists already gets the change by hand.
- **Something the Personal Agent can do.** If a service has it, connect that. Nothing has to be written. Otherwise, implement `Scope` in a new file in `personal/scopes/`, and list it in `mod.rs` there. It then has its own switch, and the server checks each call. If it makes the agent wake up, add the reason to `Why` in `personal/turn.rs`. There you only say whether the user brought it about, and that decides about the model.
- **Another way to talk to models.** Implement `Format` in a new file in `personal/providers/`, and say in `mod.rs` there which addresses talk like that. `tests/layers.rs` checks that nothing else has to know.
- **Another way to remember.** Implement `Way` in a new file in `personal/scopes/memory/`, and choose it in `Personal::open`. `tests/layers.rs` checks that nothing else knows the files of a way.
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
