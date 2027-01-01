# Starfen for Mac

The Mac app. It shows what your agents do, lets you answer and step in, and keeps Starfen within reach when its window is closed: in the notch, the menu bar, the Dock, and notifications.

The app is a client. Everything it knows comes from a Starfen server over the same API that any other client uses, and it never reads the server's database. It can start that server for you, or join one that already runs.

## Build it

You need macOS 26 and Swift 6.2. The Command Line Tools are enough; Xcode isn't needed.

```sh
./scripts/build            # builds target/Starfen.app
open target/Starfen.app
./scripts/test             # runs the tests
./scripts/build release    # the same app, as it's handed out: quick and small
```

`STARFEN_APP=target/dev.noindex/Starfen.app ./scripts/build` builds it in another place, while the app runs from the usual one. Spotlight leaves out folders with such a name, so it only finds the one that you use.

A release is built without the names of its functions, which are more than half of its size. `STARFEN_SYMBOLS=1 ./scripts/build release` keeps them, for a profiler. It is also built to be small (`-Osize`), which takes off another sixth and is as smooth.

`STARFEN_BACKEND=<folder>` puts a back end inside the app: `starfen`, and the Lima that it runs computers with. The folder has them as `bin/starfen` and `libexec/lima`.

A release has nothing of the made-up day: neither its files, nor the code that plays it and drives the app through it. So `--demo`, `--arrive`, `--shots`, `--probe` and `--new-version` are flags that it doesn't know. `STARFEN_DEMO=yes ./scripts/build release` builds one that has all of it, in `target/with-demo`, to measure and to take pictures with. A build for development always has it (`#if DEMO`).

A release doesn't know where its sources were. Only a build for development looks into the repository for what its bundle misses (`#if DEBUG`), so nothing that goes out names folders of the Mac that built it.

macOS keeps what you allow an app, such as reading a folder on your Desktop, by who signed it. A build without a certificate is a stranger every time, so it asks again after each one. `./scripts/certificate` makes a certificate of your own, once. It is called “Starfen Local”, stays in your login keychain, and is good for nothing but signing code. Every build after that is signed with it, and to macOS it is the same app. The first time, macOS asks for your password so that `codesign` may use its key, which it calls “Imported Private Key”: choose Always Allow. `STARFEN_SIGN=- ./scripts/build` builds without a certificate, and another name there takes another one.

## Where Starfen runs

The first time, the app asks where Starfen runs.

- **On this Mac.** If a Starfen already answers here, the app opens it as it is. If none runs, the app starts `starfen serve` itself, and stops it when you quit. It looks for `starfen` in the app (`Contents/Helpers`), beside a build from these sources (`server/target`), in `~/.cargo/bin`, `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, and then in your `PATH`.
- **On another computer.** Type its address and a code. For a code, run `starfen pair` there, or choose Add a device in its app. Both screens show the same four numbers, and you allow this Mac there. It gets a key of its own, bound to a key pair that stays in the Mac's Secure Enclave where there is one. An address that is a number of the network around you, such as `192.168.1.23:7827`, is taken as plain HTTP: nobody has a certificate for one of those. The other computer has to be [switched on for its network](#how-this-mac-is-reached) first.

Whoever is new to that Starfen then sees [the first pages](#the-first-pages).

The app keeps the choice in `~/Library/Application Support/Starfen/`. To choose again: Starfen › Where Starfen Runs… in the menu bar.

When Starfen stops answering, a bar under the toolbar says so, the window keeps what it showed, and the app goes on looking for it. If the app started the server and it stopped by itself, the app starts it again, three times in ten minutes at most. If somebody else ran it on this Mac, the bar has a Start It button instead, so the app doesn't take the place of a server that you are about to start yourself.

When Starfen runs on another computer, the work happens there, and the app goes by that: a new piece of work begins in a folder of that computer, and a file that you give along is copied to it. Wherever a folder is chosen for an agent, or as the shared folder, the choice is among that computer's own folders. If this Mac's key is taken away there, the bar says so and offers Join Again. The app then looks only twice a minute, since the server counts wrong tries.

Starfen's server also comes as a program of its own, without the app, and the app joins that one like any other.

## What's in it

| | |
| --- | --- |
| **Fen** | The Personal Agent, a page at a time. The app opens on the talk with it, ready to write. Its face at the top of the sidebar leads to the talk with it. Today is the one conversation that never ends. Plans is a calendar with what each day has, and everything that it does by itself: a click on a plan opens it, to change what it does and [when](#when-something-is-to-happen), or to delete it. When its plans come, once or again and again, the server works out for the weeks that show. Its computer is the screen itself, live: to watch, or to take over and use. Mind has five tabs: who it is and when it comes by itself, [the models it thinks with](#the-models-it-thinks-with), how far it may go and its services, what it knows and [how it remembers](#how-the-personal-agent-remembers), and [its skills](#the-skills-of-the-personal-agent). What there is to say about a line shows once a click opens it. |
| **Work** | Every piece of work, in the sidebar: what needs you on top, and under it [all work by its folder](#the-list-of-work), also with what your agents do in a terminal or another app. A page is its talk. What it changed and what runs behind it are a button away once there is something. Several can be seen at once, [side by side](#side-by-side). See [A piece of work](#a-piece-of-work). |
| **Files** | The shared folder, this Mac to look at, and what was given to agents, as places in the sidebar. See [Files](#files). |
| **Sky** (⌘0) | Everything at once, as a map: who works, who waits for you, and which devices are in. With more work than the map has places, the work that stands alike lies in a pile, and a click lays the pile out as a list. A light runs along the thread of what goes on. The devices are in a row under the horizon: those that are here now have a green light, and near the pointer they grow. |
| **Settings** (⌘,) | How the app looks, the Working Agents that were found and what each starts with, whether the Personal Agent gives them work by itself, [what becomes of the folders that work gets](#temporary-folders), [the devices that have a key](#devices), where Starfen runs, and which folder is shared. |
| **The Island** | In the notch: what goes on, and what needs you. Allow, deny and answer without opening the window. A click on a card or a row opens it. A click beside the Island, or a swipe up on it, folds it away (in another app only a click close to it, so that working there doesn't take it away): that answers nothing, so what waits still waits in the window, and what is done is still new there. Several that are done share one list, and work in a terminal has a button that brings that terminal forward. What your Personal Agent answers or asks while you are elsewhere comes here too: read all of it, or reply. Drop files on it to give them to an agent. |

Outside the window: a menu bar item with what needs you, a Dock badge and menu, notifications with Allow and Deny on them, a welcome back after the Mac slept, and two Services in the Finder's menu (Give to an Agent with Starfen, Put in Starfen's Shared).

### The first pages

They come before the window, with one question on each:

- **Your agents.** Which of them are on that computer, whether you are signed in there, and in how many folders you worked with each. If you aren't signed in, the command for it is there to copy. Each one that's ready takes work from the Personal Agent: its tile has a ring, and the Personal Agent's small picture at the corner. A click on the tile keeps it to the user, so that nobody has to go to Settings › Agents for that first.
- **Its mind.** Continue with ChatGPT, or [add another provider](#the-models-it-thinks-with). Where nobody says which of the new models comes first, as with a key, a list to pick it from opens by itself. Then a line each says which model answers when, and [how it remembers](#how-the-personal-agent-remembers). Both can stay as they are. Later leads into the window, and the pages come back once there is a model.
- **What it may read.** Each agent that knows something about you has its tile again: one with a ring is read, and a click leaves it out. The line under its name says what is read in a few words. It opens to each kind of that with a switch, and a kind opens to its folders and files, by their names. What is only about single projects is off at first.
- **You.** What the Personal Agent made of that, a line at a time, as it finds it out. A click changes a line, a × takes it out, and Add something is for what is missing. Only what is left there is kept. Then it says hello, to somebody it knows.
- **Its computer.** Only where it has none yet: how large a computer of its own should be. A few sizes are there to pick at a glance, as far as the computer that runs Starfen has room for them, and Your own has the cores, the memory and the disk. Set it up leads straight to the talk, and the computer is made behind it. Later keeps the size for when one is made: the Personal Agent does that itself, the first time it needs one. No computer switches Its computer off under Mind, so it has no tools for one, and never sets one up.

I’ll tell it myself and Start from zero go straight to the talk, where it asks. Read from your agents, the last row of About you under Mind › Memory, has it read again whenever you like, and shows only what is new to it.

All of that goes through `/v1/introduction`, and the computer through `/v1/machine` and `/v1/computers`, so it is the same for a Starfen on another computer. A device whose key can't manage that Starfen never sees the pages.

`Arrival` in `StarfenKit` knows what the pages know, and which one comes next. The agents' marks and the Personal Agent's face stand over the pages (`ArrivalCast`): a page only says where each of them belongs (`spot`), and they glide there. The window is there behind the pages all the time, so nothing has to be made when they end.

### When something is to happen

The app has a day and a time chooser of its own (`Days`, `SkyClock`), since the system's look like another app here. A day is picked in a month, and a time on a ring that has that day's sky: noon is on top, midnight below, and the sun is pulled along to where it stands then, or the moon at night. It goes by quarters of an hour, or by five minutes once the pointer is well outside of the ring. The digits in the middle take the keys, for any minute. What is over already can't be chosen.

### How it looks

The window is an aurora with glass over it. What floats is the system's own Liquid Glass: the sidebar, the bar's capsules, the box to write in, a menu. What lies in a page, such as a bubble or a card, is a sheet of the same look that doesn't bend what is behind it, because there are many of them and they move. Nothing has an outline but the rim of the glass. Color means something: amber waits for you, green goes on, violet is yours and what is chosen, glacier is a file or a link.

A switch, such as the one between the three places, is a clear capsule. A piece of glass lies in it under what is chosen, tinted in the light of where that leads: violet for the Personal Agent, green for work, glacier for files. It stretches on its way to another one, and takes on that one's light.

Nothing jumps. What comes into a talk, opens or folds goes to its place, and the parts around it make room at the same pace. A talk that is begun afresh leaves as mist, in the light of the sky it is under.

The sky goes with the Mac, light or dark, until you choose one. Settings › Appearance sets it (like the Mac, night, or day), how clear the glass is, how bright the aurora is, and whether it moves. View in the menu bar has the sky too. The choice is kept in `appearance.json`, beside the app's other choices. A Mac that is set to reduce transparency gets solid glass whatever is chosen, and one that is set to reduce motion gets a still sky.

Night turns into day as a faint sunrise: what the window shows stays in front as a picture, all of it changes under that, and an arc as wide as the horizon comes up and takes the picture away. At dusk the day goes down the same way (`SkyTurn`, `Horizon`). A sky that holds still (`stillSky`) only stops what moves by itself, such as the aurora and the lights of an agent that thinks. What comes, goes, opens or turns moves as ever, or only fades on a Mac that is set to reduce motion. Only a picture that is taken (`isPicture`) has everything there at once.

In full screen, the three lights have a row of their own at the top. It comes when the pointer goes there and moves the page down as a whole, and it goes when the pointer leaves. Where the screen has no notch, it comes under the menu bar. The row is the app's own: the system's has a white ground over the whole width, and stays when it misses that the pointer left (`LightsKeeper`). In a window, the lights are where they always were.

### Files

A folder shows as a list or as tiles, with a picture of what is in each file. The file that is picked shows beside it as it really is: pictures, film and sound, PDFs and sheets, a table of a CSV, Markdown as it is meant, code in its colors, and what is in an archive. The switch over it turns to how it is written. Only what nothing can be seen of has a sign for its kind. The line between the list and the preview can be pulled, the arrows go from file to file, and Space opens Quick Look.

Everything that a hand expects is there: drag files in and out and onto a folder, rename with Return, ⇧⌘N for a new folder, ⌘⌫ for the Trash, and a line at the foot that takes the last thing back. The button that opens a file says with which app. “Give to” puts it into the box of an agent, and “Copy link” makes a link for a browser. The open folder is listed again every few seconds, so what an agent makes shows by itself.

Under the title of Shared stands which folder that is, with Change… beside it. Settings › This Mac has the same, and Stop sharing. When the folder can't be opened, the page says why, and offers to choose another one: it was moved or deleted, its disk isn't connected, or macOS doesn't let Starfen look into it. Once the folder is there again, its files are too.

A web page shows as it is, and loads again whenever it, or a style sheet, script or picture beside it, changes. When Starfen runs on another computer, it comes through the connection that the app already has, with this device's key: no link is made for it, and the page gets the files of its own folder, never the hidden ones and nothing else of that computer.

### The list of work

All work stands under the folder that it is in, the newest on top. There is nothing to make, to name or to choose: a folder comes with the first work in it, and goes with the last. Work that began without a folder has [one from Starfen](#temporary-folders), and all of that stands under **Temporary**. Nothing is sorted by itself, and nothing runs away. What is done stays where it is and turns green, what waits for you turns amber, and what went wrong turns red, until you look at it.

- **A folder** that is folded shows who works in it, and how that goes: a click on one of them opens that work. The head of an open one shows + under the pointer, for new work in it. Pull a head to put the folder in another place, and a line to put work in another place of its folder.
- **New work** begins in the folder of the work that you look at, unless you choose another one, and lights up for a moment on top there. So does what is begun in a terminal, or given by the Personal Agent.
- **Needs you** is a card of its own above the folders, for as long as somebody waits. Each has one line that says what it wants. A press leads to the card in its talk, which lights up. Only there it is answered, where all of it can be read. After an answer, a button over the box leads to the next one. More than three fold into a line.
- **Archive** takes work out of the list: the box on its line, a right click, or ⌘⌫ for the one that is open. A card at the foot says so, and takes it back for a few seconds. What is still at work is asked about first, since it stops then. Only you archive, but what goes on again is in the list again by itself.

How the list stands is the same on all of your devices: the server keeps it for them, as `work.list` under `/v1/states`, and never looks into it. What is folded, and what stands side by side, each device keeps for itself, in `work.json` beside the app's other settings.

### History

The line at the foot of the list (⌘Y) leads to all that isn't in it: what you archived, and what you had with the agents in a terminal or another app. The box searches names, folders and agents. Open puts work back on top of its folder.

The trash can deletes work for good, and so does Delete… in the menu of its line. Delete all… takes everything of Starfen's that the page shows, so it goes by what you searched for. It asks once, and then:

- What the agent is still at stops, and the conversation is gone on all of your devices.
- A folder that Starfen made for it goes to the Trash, and so do the copies of the files that you gave along, unless something else may need them. Your own folders stay as they are.
- The agent has notes of its own about each session, like the ones of a terminal. Starfen never touches those, and doesn't list that session any more.

A session of another app has no trash can, since it isn't Starfen's to delete.

### Side by side

One piece of work has the page to itself. Another one that is dragged onto the page, or opened with the button at its line, stands beside it, and the last one that is left has the page again: there is nothing to switch.

Drag work from the list over the page, and the others make room for it: the empty column under your hand is where it will stand. One that has the page to itself moves to the side for it. Each has the whole height of the page. Take a column by its head, and all of it goes along with your hand, while the others give way. The button that a line of the list shows under the pointer, or Open Beside in its menu, adds one at the right end. The columns go on and on to the right: swipe with two fingers, or press where you want to be on the small map at the top right, which is there as soon as there are more than fit. A press on a name in the list goes to its column. If it has none, it takes the place of the one that you chose last. The × that its head shows under the pointer closes a column, and the work goes on.

A double click on the head of a column shows it alone for a while (⌥⌘1), and the button at the head of its page leads back to the others (⌥⌘2).

### A piece of work

The name of a piece of work is the agent's first idea of it, or yours: double-click it over the talk, choose Rename in its menu or in the menu bar, or say `/rename` with the new name. Return keeps it, and so does a click elsewhere. The agent hears of it too, so its own list of sessions says the same.

The talk is the page. At the end of its head stand only the buttons that lead somewhere:

- **Changes** (⌘D), once files are different, with a green rim while that is new. It takes the place of the talk: every file line by line, since the point that is chosen. Chat, or Escape, goes back to where you were. A scrubber goes back to one of the last seven points where you spoke: Rewind puts the files back first and then the conversation, and does neither if the agent can't put files back.
- **What runs behind it**, such as a server that the agent started. A small island of glass at the top right shows that it runs. It grows into a panel over the talk (⌘J): what runs, with the end of what each wrote and a button to stop it, and the command that goes on with the session in a terminal of your own, to copy. A line of what a program wrote stays one line, with its time faint and what went wrong in red; a click on the name shows the whole command. When something stops with an error, the island says so for a moment, and keeps a red dot until you dismiss it. Each column has an island of its own. Commands in the background of a Claude Code session in a terminal are shown too, and can only be stopped there. The list shows small bars at work that is done while something still runs.
- **Helpers behind it**, which are other agents that the agent sent off, are told apart from commands where the agent says which is which. A command has the green bars. A helper has its agent's own mark in a ring that turns while it works. When both run, the island counts each, and its list has two parts, Sub-agents and Commands. With one kind alone it looks as it always did. A helper's row says what it is at. Opened, it shows what it was asked in one line that a click opens, its steps as they come, as a talk shows them, and what it said last. Once it is done, it leaves the island as a command does. If you look at it right then it stays: its steps fold into one line, and under that is its report, which its agent has too. A session outside of Starfen shows its helpers the same way. They can only be stopped where they run.
- **ⓘ** (⌘I) for its model, [how hard it thinks](#how-hard-they-think), how far it may go, and where it works.

What a turn made to be looked at, such as a page, a picture or a PDF, stands under its last words as small pictures of the real thing. A click opens it over the talk, where the arrows go on to the next one. A name of a file that an agent writes, and the eye beside a file in Changes, open the same.

How far an agent may go shows in the box while it isn't what you set for that agent, and can be changed there. A change counts at once, in the middle of a turn too, and so does another model or effort. Full access is no different, only that the Mac asks for your finger first. What the agent asked before still waits for your answer. The turn of an agent that hears of all this only when a turn starts keeps what it began with: the box says “from the next turn” until then, and what you say meanwhile begins that turn. The server tells which agents those are.

A turn that ends because something went wrong isn't done: its row says so in red, and so do the Island and the notification, with the reason that the agent gave.

### Temporary folders

Work that begins without a folder gets a new, empty one from Starfen. Once nobody used it for 30 days, it goes to the Trash, and its talk stays. Settings › Agents › Temporary folders sets it to 7, 30 or 90 days or to Never, and lists them all, with their sizes and when each goes. There you can keep one for good, move one to the Trash now, or put one back. What is at work or waits for you is always spared. In the talk of a piece of work whose folder is in the Trash stands Put back, and the next thing that you say there brings it back too.

### Work outside of Starfen

What you do with Claude Code, Codex or OpenCode somewhere else on the computer that runs Starfen is in the list as well: in a terminal, in an editor, or in another app. The server asks the agents themselves, so it doesn't matter which app that is. The row has that app's own icon where this Mac has the app, and its name if anybody knows it. You watch the work as it goes: what the agent says, every step, and that it waits for you. Nothing can be said in it from here, so where the box would be stands where it runs:

- **Show …** brings its window forward, when it runs on this Mac.
- **Go on here** begins a copy that knows all of it, and leaves the other one alone.

You are told when it asks for something that you didn't answer there within a few seconds, and when a turn of it ends that took longer than ten. A conversation of Starfen's own that you go on with in a terminal is followed the same way, until it is closed there.

Once it is closed there, it leaves the list. The one that you are looking at stays, and Go on here goes on with the session itself. Codex doesn't tell that it waits for your permission: it looks as if it were at work then.

### Talking with an agent

What you say is a violet bubble on the right. What an agent says is a glass bubble on the left, with its face beside the last one of a row. What it does between two answers hangs on a thread at the side: a line for each step, and its thoughts in its own words. A time stands in the talk after ten minutes of silence, and the day when a new one began.

While an agent is at something, a bubble at the end says what: thinking, reading, searching, writing, running, or saying. Each has its own light, which moves inside the bubble, goes round its rim and round the agent's face, and falls down the thread of the steps it takes. Under it stands how long it has been at it. The button to send becomes the one to stop, and so does Escape, unless a panel lies over the window: then Escape closes that.

Whoever comes to a talk can write at once. Its box has the keys, unless something else is being typed in, and the caret stands where it was. A click anywhere in a box, not only on its words, brings the caret to the letter that is nearest. While an input method puts letters together, Return, the arrows, Tab and Escape are for that.

A slash at the beginning of a message opens the commands. Some are the app's own, such as `/clear`, `/rename`, `/model`, `/effort`, `/permissions`, `/status`, `/usage`, `/rewind`, `/diff`, `/copy` and `/theme`. The rest are the agent's, as the server tells them, and carry its mark. What each does stands beside it on up to two lines, and whole once the arrows chose it. ↑, ↓ and the pointer choose, Tab writes the chosen one into the box, Return runs it, and Escape closes the list. A command that isn't the app's own is sent to the agent as it was written. `/btw` asks something on the side: a bubble swells up over the box and takes the words that follow, as ⌘B does without them. The answer comes in there, also while the agent works, and the conversation never hears of it. You can ask more in the bubble, until Escape or its × bursts it. The + beside the box opens the same list, with files and photos to give along first.

Files and pictures go along with what you say next. Drop them on the talk or into the box, paste them, or choose them with +. Each waits above the box as a chip, with a × to take it off, and goes with the message when you send it: nothing is sent by itself. A large picture is made smaller first, to 2,000 points at most. The server keeps a copy, so an agent reads the file where it runs. A file dropped on the Island, on an agent, or given from the Finder waits in that box the same way.

A Working Agent's way to an answer folds. Once a turn has ended, what the agent thought and did on the way is one line above its last words, such as “Worked in 8 steps · +12 −3 · 1 didn’t work”. A click opens it, and ⌥-click or the menu on it opens or folds every turn. Of the turn that goes on, the newest things show, and the line above them stands for those before: a click brings them all. What waits for you is never folded.

When an agent asks you something, or needs your yes, that stands at the end of the talk as a card. Once you decided, it folds into a small one, such as “You allowed this”, and stays where it was asked. Only its buttons allow something. If you write a message instead, that is neither a yes nor a no: the card folds into “Not decided”, and the agent answers you, and asks again if it still has to. If you close Starfen before you decide, the Personal Agent's card is there again when you open it. A click opens the whole of it, with what you chose or said, and another one folds it. When that was shows under the pointer, as with a message. The server keeps your decisions, so they are there after a restart, and on your other devices.

An answer is set as it was meant: titles, lists, things to do, quotes, code with its language and a button to copy it, and tables. Code has the colors of its language wherever it shows: in an answer, in what you say yourself, in a command that waits for your yes, and in Changes. A table keeps the side its columns were given, lets long cells go on in more lines, and goes on sideways when it is still too wide, as a long line of code does: it fades at the edge where there is more.

`/clear` begins afresh, as do `/new` and `/reset`. A Working Agent starts with an empty mind and an empty screen at once, and keeps the old conversation as a session for `/resume`. While it works or waits for you, the words go to the agent as they are. With the Personal Agent, the talk begins at a line that says so. What came before is a press away, and what it wrote down stays. When the app opens later and that line is read with a page from further back, it comes above what is shown, and nothing goes: only a talk that begins afresh while it is shown is seen leaving (`Talk.Fresh`).

At the foot of the list of work, each agent tells how much is left of your plan with it: of the limit that has the least left, or what was spent where there is no limit. A click on it opens all of it: every limit with the time it is back, and what used the most. That panel has one height, and the same things in the same places for each agent, so nothing jumps on the way from one to another. `/usage`, and the line in a piece of work's details, open one that is only about the agent at work there. A fifth left shows in amber and a tenth in red. The numbers come along while an agent works. An agent is asked for all of them when you come back to the app after five minutes or more, every quarter of an hour while you look, every five minutes while it works, and when a turn ends. One that rests stays at rest: the server asks it apart from any conversation. A limit that is used up says so above the box, with the time the agent is back.

Claude Code, Codex and OpenCode show with the marks of their makers, unchanged, to tell which agent is which. The marks are theirs. Starfen isn't made or endorsed by them.

### How the Personal Agent looks

The Personal Agent draws itself. With every request, the app offers it functions that the app does itself: `set_look` takes one SVG, and `see_look` gives back the one it has. The server passes them on as [its README](../server/README.md) tells, and knows nothing of what a look is.

The picture is the agent's own: a creature, a face, a shape. It can move, with SMIL or CSS animations. The app puts how the agent is as a class on the `<svg>`, so that it can look and move differently in each. Six of those states the app tells by itself: `resting`, `thinking`, `working`, `talking`, `waiting`, `asleep`. Any other is one that the agent made up and drew, such as `celebrating`. Once it has a look, `set_state` says that it is like that, for as long as it chooses. No list of them is anywhere in the code. A state that the picture says nothing about looks like the resting one.

From one state to the next, and from one look to another, the picture goes over softly.

The server remembers the look and the state for all of your devices, as `personal.look` and `personal.state` under `/v1/states`. It never looks into them, so another app can keep more there, and a new state needs no change to the server. Each app reads again only what changed.

Until it has drawn itself, its emoji stands for it, and Starfen's mark if it has none. View › Show … by Its Emoji takes a look off again, on every device.

What the agent sends is not trusted, because it reads what others wrote. `Look.clean` keeps only what a picture is made of: no scripts, no links, no pictures or fonts from a file or an address. It tells the agent what it left out. The page that draws it (`Darkroom`) has scripts turned off, lets nothing load, and goes nowhere. A round of the movement is drawn once, as frames, and a layer plays them: a web view is never on the screen.

### The models it thinks with

Mind › Models begins with **Who answers**: a row of models for when you ask, and one for when it is on its own. The first of a row answers. When that one fails, or says nothing for as long as the line under them says, the next takes over. A click on a model puts another one in its place, its × takes it out, and + adds one behind the others, up to three. The app knows no model by its name: with a plan, it begins with the one that OpenAI puts first, for both rows, and with a key, you pick.

As long as nobody can think for it, a card at the end of the talk says so, with the ways to give it a model, and the line under its name says Needs a model. What you write then stays in the box: Return sends nothing, the button shakes its head, and the card lights up. Commands still go out, as some need nobody to think. The server decides that, and refuses the rest with `model_missing` or `model_signed_out`: the app goes by these codes, never by the server's words, and puts what was written back into the box.

Under it is [how much it thinks](#how-hard-they-think), and then the **Providers**, each with the models of its that may be used. + allows one more, and × one less. A click on a provider opens its name and the button to remove it. There are four kinds to add, and each asks only for what the app can't know:

- **OpenAI subscription** opens your browser, where OpenAI asks whether you agree. The app waits for the answer on a port of this Mac (`WayBack`), so that works with a Starfen on another computer too. The page that you come back to says how it went, and opens the app again by itself.
- **OpenAI API** and **Anthropic API** need a key.
- **OpenAI-compatible API** takes any address that this API answers at, such as Ollama's or LM Studio's, and a key if it needs one.

A key goes to the server, and never comes back from there. Without a model, or when the subscription is signed out, the talk ends with a card that says so and leads here.

### How hard they think

How hard a model thinks is a flight. Low is a morning over the hills, and from there it goes past the Earth, a planet with rings and a sun to where nothing gets away from. The more it thinks, the more there is to see, until the window can't hold it. Pull the light, click anywhere on the way, or use the arrow keys. The level is set when you let go.

The same slider is in three places: Mind › Models for the Personal Agent, ⓘ for a piece of work, and Settings › Agents for what a Working Agent starts with. It is painted on the graphics chip, from a thread of its own (`Design/Flight.swift`, `Resources/shaders/flight.metal`), and rests twelve seconds after the last change. With less motion, it is a picture for each level.

### How the Personal Agent remembers

Mind › Memory lets you choose among three ways, and asks which one when it is new:

- **Timeline**: notes of each day, and one file for what will matter later.
- **Topics**: a file for each topic. It has their names in mind, and opens those that it needs.
- **Direct**: one file, `MEMORY.md`, that it always has in mind.

Each way has a folder of its own under `memory/` in the server's folder, so it is plain which files are whose. When you choose another one, the Personal Agent carries over what it knows. The files of the way before stay as they were.

### The skills of the Personal Agent

A skill is a way to do something, written down in a `SKILL.md`, so that the agent does it like that every time. Mind › Skills has all of them, also from another computer.

- **In the talk.** Tell the agent to write a skill, to change one, or to forget one. Before it does, a card shows the whole text of a new skill, or just the lines that go and come. Whether it asks first is set in Mind › Limits › Skills.
- **On the page.** Drop a folder that has a `SKILL.md`, or a zip of one, or press Add a skill. A click on a skill opens it: what it is for, all that it says, the other files in its folder, who wrote it, how often it was used and when last, and which plans need it. Uses count from the first version that notes them, and what the server has no note about counts as yours.
- **Putting one away.** The agent no longer knows of it, but nothing is lost: it waits under Put away, to be brought back. If a plan needs it, that is said first, in the talk and on the page. Only you can delete it for good, there.

### Using the Personal Agent's computer

As long as it has none, its page has the choice of sizes from [the first pages](#the-first-pages), and a button that has one made. The size is kept as what new computers get (`POST /v1/machine`), and the server makes one for it (`POST /v1/computers` with `agent`): it downloads and prepares it by itself, which takes minutes. The Personal Agent has that one alone: the app shows no other, and the server lets it use no other. No computer on that page is the same as on the first pages. From then on the page says that it works without one, and Set it up lets it have one again. Meanwhile the row Its computer in the list has a small ring with how far that is, and the page says what the server is at. Both rings move all the while: as long as the server has no number, an arc goes round and no 0% stands there, and with a number the ring fills while a light goes round it, since the next number can be seconds away. What it begins with is the first of the server's images (`GET /v1/images`), in the server's words.

Its computer shows as it is, live: the app reads the screen from the server (`GET /v1/computers/{id}/screen`, the same line a browser would use) and draws it itself, with no web view. A click on it takes it over. From then on the mouse, the wheel and the keys are the computer's, and the pointer has the shape that it has there. The Personal Agent stops where it was and sees nothing until you give the computer back, with ⌘T or the button under the screen.

⌘ is Control there, so ⌘C, ⌘V, ⌘A, ⌘Z and ⌘W do what a Mac's hand expects. ⌥ is Alt. A few stay with the Mac: ⌘T, ⌘Q, ⌘H, ⌘M, ⌘, and ⌘`. What you copied on the Mac goes along with ⌘V, and what you copy there is on the Mac's clipboard. An input method writes as it does anywhere: what it is in the middle of shows beside the pointer, and goes to the computer when it is done. Whatever is held is let go when you click somewhere else, when the window is left, and when the turn ends.

If the screen sends something that the app can't read, the next try asks for the plain picture only. If there is no live screen at all, a picture of it shows now and then, as before.

The same screen is one step away from the talk, as a sheet of glass over it (⌘J): to see what the Personal Agent is doing there, or what it left open when it was done. While the computer is on, a drop of glass at the top right of the talk stands for it: it tells who is at it (the agent at work, the agent waiting for you, nobody, or you), says so in words for a moment when that changes, and opens the sheet. While the agent is at its computer, the bubble that says what it does opens it too. On the sheet, a click on the screen takes it over as on the page, and ⌘T gives it back. From anywhere else, ⌘T opens the sheet before it takes the computer over, so nobody has the pointer without seeing the screen. Escape closes the sheet, but not while you have the pointer: then it is a key of that computer, and ⌘J, the × or a click beside the sheet closes it. Closing it gives nothing back: the drop says that you still have the computer. A computer that nobody uses turns itself off after a while, but not while its screen is watched.

The gear at the end of the page's head opens its settings, a sheet of glass over the page with one part at a time. **Size** has the same choice as the first run, and asks for it with `POST /v1/computers/{id}`: it counts the next time the computer starts, and a disk only grows. **Folders** has what of yours it sees. **Copies** has whether it is copied each night, at which time and for how many days (`POST /v1/machine`, which what the Personal Agent knows follows too), and the way back to a copy, which turns the computer off first. **System** has what it runs, its name, and the way to delete it, which asks once.

The button with the power sign turns the computer on and off, and asks before it turns it off. The screen shows which it is: off, getting ready with how far that is, starting, shutting down, or that it didn't start and why.

### What the Personal Agent gives away

It asks before it gives work to a Working Agent, with a card that says which one it is, where it will work, how far it may go, and all that it would get. It asks the same way before it says more to one, or stops it. Always on that card, or Settings › Agents › Hands it over by itself, lets it give work without asking. It still tells you that it did.

The folder on the card can be another one: press it, and choose a new one, one that work was in lately, or any other. Where its work may go without a question is set in Settings › Agents. For any other folder it asks each time, and the card says that you didn't open it yet. Always here opens this one folder, and nothing else.

### Devices

Settings › Devices is a wall of frosted glass, and every device that has a key is a window in it. All of them look at the same sky. This Mac has the large one in the middle, and the others stand beside it: a phone, a tablet, a computer on its foot, a script with its sign. Who is connected has clear glass and a green light. Who has been away has frost on the glass, more of it the longer that was. What came in through another device stands next to it, and the two share an opening. With many of them they stand in rows, and what each may do is told under the pointer.

A click on a window shows what the device may do, who added it, and since when, and Remove… there asks. Its blind is down then, and so are the blinds of all that came in through it, until you keep it or remove it. Keep, Escape and a click beside it all keep it. Only Remove removes.

Add a device, or the outline of a window when nobody is in yet, lets one in. The card at the right has the code to scan, the same code to type, which a click copies, a link to copy for another Mac, and the three ways a device can be let in: Everything, Can’t manage, Files only. Another choice is another code. Then the card shows the number that the device shows too, and only Allow, with your finger, lets it in. Its window opens with a light around it, and the trackpad taps. The Mac that runs Starfen also has Open in browser: that lets its own browser in and shows Starfen there, with no code to compare.

Nothing on the page moves by itself. Where the windows are is `DeviceWall`, without a screen, and the colors of the sky are `WallSky`, painted once as a picture. The page draws both.

### How this Mac is reached

Settings › This Mac ends with two rows about that. In each, the switch is what you want, and the line under the name is how it is right now. Starfen is asked how it is every three seconds while this page is open, and while a device is added. Nobody asks at any other time.

**Reachable on your network** lets the devices of the network that this Mac is on reach it directly, in plain HTTP. It is off until you switch it on, at the Mac that runs Starfen. From another computer the row is only there while it is on, and can only switch it off. The switch asks first, in a card of glass that grows out of it: what is sent isn't encrypted there, so anyone on that network could read it and take control. The card shows the address, and says that only devices you paired get in. Only its green button turns the network on. Cancel, Escape and a click beside the card put it back into the switch. While it is on, the row shows the address, which can be selected. On a network that you didn't allow it pauses by itself, and Allow here too asks the same question for that one. Switching it off forgets every network. If the server can't open the network, the row says why in the server's own words, and with no network around it says so quietly.

**Reachable away from home** is Tailscale. When Tailscale stops, the switch stays as you set it: its light turns amber, and the row says why, in the server's own words. Open Tailscale stands beside them, or Get Tailscale where it isn't on the Mac yet. Once Tailscale is back, the row shows the address again by itself.

While this Mac is reached both ways, the card that adds a device asks which of them the code is for: From anywhere, or On this network. With no way on, it says that the code only works on this Mac, and leads here.

What a row tells is the `standing` of `Tailscale` and of `LocalNetwork` in `StarfenKit`, without a screen. The app's line to a server is the Network framework's, which App Transport Security doesn't look at, so plain HTTP to such an address needs no exception in `Info.plist`.

### Which Starfen this is

Settings › This Mac begins with the version, large. An app that runs its own Starfen shows one number, because the two are built together. Joined to another computer, that one's number stands beside the app's, with a dot that is green while the two fit. A click copies both, and how each speaks, for a report.

Whether they fit is told by two numbers that [the server says on every answer](../../server/README.md#whether-a-client-fits), never by the versions. `Speaking` in `StarfenKit` has this app's own two, `mine` and `oldestServer`, and says which of the two to update. That sentence stands under the number, and in a bar under the toolbar. A server from before it said its numbers is taken as it is.

A build between two releases has a small line under its number, such as `dev 17 · 3f9a1c2`: 17 commits after the last release, at that commit, and when it was built if something wasn't committed. `scripts/build` writes down what git says about the commit, and `VersionWords` makes the name, [as the server does](../../server/README.md#which-build-it-is). `scripts/Info.plist` keeps three plain numbers. `STARFEN_VERSION` says the whole name from outside.

### A new version

When there is a newer Starfen, a drop of glass at the top right of the window says Update. A click opens a card under it with what is new and one button. Nothing opens by itself. The drop then shows how far the download is, and Restart once it is there. While agents work here, Restart waits for them and says for how many, and Restart now doesn't. After the restart the drop says Updated until you have seen it. Settings › This Mac has the same in a row under the version, and a switch for doing all of it without asking.

Where an update comes from is an `UpdateSource`, and how it goes on is `Updates` in `StarfenKit`, without a screen. The app has no source yet, so it only shows its version. `--new-version` plays the whole way with a made-up release.

## Keys

| | |
| --- | --- |
| ⌘K, ⌘F | Search, or do something |
| ⌘C ⌘V ⌘X ⌘A ⌘Z | As in any app, in every box |
| ↩ ⇧↩ | In a box: send it, or begin a new line |
| ⌘N | New work, which begins with a Working Agent |
| ⌥Space | Ask the Personal Agent, or a Working Agent, from anywhere. Hold it to talk instead |
| ⌘1 ⌘2 ⌘3 | Fen, Work, Files. A place opens as it was left, and the box of its talk takes the keys. Pressed again there, ⌘1 and ⌘2 lead back to the talk itself |
| ⇧⌘] ⇧⌘[ | The next one inside a place, or the one before, and around the ends: a page of the Personal Agent's place, a piece of work as the list has them, a place of Files, or a page of Settings while that is open |
| ⌥⌘→ ⌥⌘← | Side by side: the column beside, with the keys in its box |
| ⌘G ⇧⌘G | The next piece of work that needs you, or the one before |
| ⌘L | The box in sight takes the keys |
| ⌘0 | Sky |
| ⌥⌘1 ⌥⌘2 | One piece of work, or several side by side |
| ⌘↩ | Allow what an agent asks for |
| ⇧⌘D | Deny it |
| ⌘. | Stop the work, in Work |
| ⌘⌫ | Archive the work, while nothing is written in a box |
| ⌘Y | [History](#history): what isn't in the list |
| esc | Close what lies over the window, or go back from Changes to the talk. With nothing there, stop the agent that the box is for |
| / | In a box: the commands, the app's own and the agent's |
| ⌘I | How this work goes on: model, effort, how far it may go. In Work |
| ⌘D | What this work changed, and back to its talk. In Work |
| ⌘B | Ask something on the side |
| ⌘J | In Work: what runs behind this work. With the Personal Agent: the screen of its computer, over the talk |
| ⌘T | Take over the Personal Agent's computer, with its screen in sight, or give it back |
| ⌃⌘S | Show or hide the sidebar |
| ⌘, | Settings |

What you say while holding ⌥Space is turned into words on the Mac itself.

While you have the Personal Agent's computer, the keys go to it: see [Using the Personal Agent's computer](#using-the-personal-agents-computer).

## How it's built

| | |
| --- | --- |
| [`Sources/StarfenKit`](Sources/StarfenKit) | What every client needs and no screen. The API (`Client`), HTTP/1.1 and server-sent events over a socket (`Wire`, `Transport`), what the server says as the things the app shows (`Live`, `LiveTurn`), and those things themselves (`World`, `Work`, `Personal`). Also device keys and proofs (`DeviceKey`), how a server of the app's own is found and started (`Setup`, `ServerProcess`), how the app looks as it is set and kept (`Appearance`), and what a message can begin with (`Commands`). How a talk is laid out is in `Talk`, what of it folds in `Folds`, what an agent writes in `Markdown`, and the words of code in `Code`. `WorkFolders` has how all work stands under its folders and what is archived, `WorkList` the place of each row, `WorkColumns` what stands side by side, `History` what isn't in the list and what is asked before work is deleted, `OwnFolder` the folders that work gets, `Elsewhere` the sessions that run outside of Starfen, `Look` how the Personal Agent draws itself, `SharedStates` what the user's devices share by way of the server, and `DeviceOrbits` where the devices stand around this Mac and what a hand does with one. |
| [`Sources/StarfenDemo`](Sources/StarfenDemo) | The made-up world, read from `scenarios/` the way the server's tests read it. |
| [`Sources/Starfen`](Sources/Starfen) | The app, in SwiftUI with AppKit where a window, a panel or a menu needs it. One folder for each place, and `Design/` for what they share: the colors and the glass (`Tokens`, `Glass`, `Sheet`), the sky (`Aurora`), all that a talk is made of (`Chat`), how an answer and code are set (`MarkText`, `CodePage`), what moves by itself (`LiveLights`, `Orb`), and how a list goes to where it belongs (`Lookout`, `StaysAtEnd`). `App/LiveSource.swift` keeps the world up to date and sends what the user wants; `App/DemoSource.swift` plays along without a server. |

The app uses no packages. It talks HTTP itself, because the owner's socket is a Unix socket, which `URLSession` doesn't open.

### How it stays smooth

An agent at work changes something several times a second, and a talk can have hundreds of things. What keeps that from being felt:

- **A view hears only of the part it shows.** The parts of `World` and `Work` are `Watched`: each tells for itself that it changed, and only if it did. A view that shows a name doesn't work again for each word that an agent writes. So read what a view needs, and pass it on, rather than a whole piece of work.
- **A view is told of a change once it is made.** What comes with `@Observable` tells before, and SwiftUI at times looks again right then: it sees how it was, and never hears what it became, so a click seems to do nothing. So each `@Observable` class here has a `Registrar` of its own, which tells after. A rule in `lint/` looks for it.
- **A field never begins anew while it is used.** With SwiftUI's `onSubmit` it ends its writing at Return and begins again within the same key, and with a `prompt` it does so whenever that changes. In the middle of an update, that asks the input method, and the system lets everything else go on while it waits for the answer: one update runs into another, and the app can stand still for good. So Return is taken by `onReturn`, and a hint is drawn behind the field (`HintField`). A rule in `lint/` looks for this too, and the step `slow-letters` below makes up an input method that takes its time.
- **A box grows with each letter.** SwiftUI hears of the letters that an input method puts together only once they are settled, so its field stays as tall as it was and hides the lines they have begun. Where messages are written, the field is an `NSTextView` of our own (`LinesField`), which counts them for its height and passes on only what is settled. Nothing is written into it from outside while SwiftUI updates. The step `composes:<letters>` begins such letters, and tells how much room they need and have.
- **A page stays when it is left.** `KeptPages` lays the places, the pages of the Personal Agent, the last few pieces of work, and the talk and the changes of each over one another, each as a view of its own. Going to another one shows it as it was, and makes nothing. What is likely to be opened next is made ahead, once nobody does anything: one page at a time, and what it takes long to set before that (`readies`). When the Mac runs short of memory, the pages behind are let go of. A page behind another one isn't laid out, and what it reads with `Held` stays as it was until it is in front again. So read with `Held` what a hand changes, such as the words in a box: else every page that is kept follows each letter. Whatever asks or moves by itself in a page stops while `isInFront` or `isResting` says so. Where a page is, is `Told` and not `@Observable`: it changes while the window is being updated, and then SwiftUI has others look again in the middle of the telling. They have to see how it is by then, or they never hear of it.
- **A page is laid out once for a new room.** When the list beside the pages hides, a page is laid out for the room that it will have then, and each of its layers glides there from where it was (`Shift`). To lay it out for every size on the way would take longer than the screen has for a picture. What gets wider or higher grows with the glass that it lies on. A view that lays itself out, such as a list of files or a table, gives way to how it is in the new room (`LaysItselfOut`). A talk stands in a column in the middle, so it is as wide as the screen in any case (`inMiddle`), and only moves.
- **A layer waits where it was.** The screen may show a picture just before an animation begins. So whatever comes from somewhere has `fillMode` `.backwards`: without it, that picture would have it at the end of its way already.
- **A slider changes only what goes by it.** The pages aren't told by their environment how clear the glass is, since the system goes through every view of its own in them when that changes. They ask the page that they are in (`GlassHere`, `AuroraHere`), and get an answer only when it is another one. The pages behind change with the sky one after the other, once nobody does anything.
- **What moves all the time is moved by layers**, never by SwiftUI or a clock: the lights of an agent at work, the thread, the face. The aurora is painted on the graphics chip from a thread of its own. All of it rests while another app is in front.
- **The devices stand still.** They went round once, and a clock that moves a page has the system lay the whole window out anew for every picture. Now their places are worked out when something changes, the sky in their windows is painted once, and the page is drawn once.
- **A field's lines end where the field does.** When a field gets narrower while someone types, because a button or a sign comes in beside it, the system makes its editor narrower too, but goes on breaking the lines where they broke before: their ends are cut, or whole words are missing. So the editor learns to take its lines along (`FieldDrops`), and a button that comes with the first letter has its room before that.
- **Words don't change in motion.** A text whose color, weight or letters are animated is painted anew for each picture on the way, and in a window that is really seen every one of these paintings waits until the system is done with the last. So one look gives way to the other (`turns`), which paints nothing. The same goes for the signs that the system draws in motion (`symbolEffect`), and for a field that grows with what it lies in: what comes out of a button is grown by a layer (`ComesOut`), and not by `scaleEffect`.
- **The press counts.** A row of a list, a tab and a folder are chosen as the button goes down, as in the Mac's own lists, and what is in the folder is read from then on. A sign of waiting shows only after a moment (`comesLate`): most things are there by then. What comes later has its room from the beginning.
- **What is far away isn't there.** Of a long talk, only the pieces of text around what is in sight are among the views (`InSight` in `MarkView`). What is in sight goes by the scroll view that the talk goes up and down in, and for a wide line also by its own that goes sideways. The columns that talks stand in go sideways too, and tell nothing of what is in sight in a talk. The system walks over every view there is whenever something is laid out, the keys move or a page changes, so their number is what a long talk costs. A folder makes only the lines in sight, however many files it has.
- **A long talk comes from its end.** `RowsFromEnd` makes the rows that fill the window, and those before them a few at a time. The texts of an earlier page are set in small pieces before the page comes in (`MarkAhead`). Nothing of that moves what is being read: `Lookout` sees what came above, and moves the list by just as much before it is drawn. A scroll position of SwiftUI's own can't do that, since it isn't heard while somebody scrolls.
- **A panel comes by itself.** `PanelStage` dims the window at once, and makes the panel after that. Layers move both, so the few frames that it takes to make one aren't seen as a halt. A sheet that came out of something in the window, as the settings of its computer out of their gear and its screen out of its drop of glass, goes back into it whole and fades only once it is small: fading where it lies, the page would show through its words.
- **A list is laid out once, and its layers glide.** `Lookout` sees where the parts of a talk were and where they are now, and lets each layer go there by itself. An animation of SwiftUI over a long list would lay it out again for every picture. A card that waits for the user opens out of the bubble that told what the agent was at, and folds into what comes next (`TalkCard`).
- **The list of work knows where everything is.** `WorkList` works out the place and the height of each row, so a row that is dragged finds its place without asking a view, and those in between make room at once. A row that nobody sees isn't made.
- **Only the columns in sight are there.** `ColumnsView` makes the talk of a column when it comes near, lets it sleep when it is out of sight, and keeps the last few. Two fingers that go sideways belong to the columns wherever they are, unless what is under them is wide itself, such as a long line of code (`swipe`).
- **A page moves as one.** A row that comes or goes opens or closes from below (`.folds`), as fast as those under it move. What changes the rows is animated around the scroll view, not in it, so that the page glides too when it gets shorter than where the reader is.
- **Nothing changes at a stroke.** What a wish to the server changes comes back through the model, and brings no animation along. So a view animates by the value that it shows (`.animation(…, value:)`), and what can look one way or another gives way (`turns`, `swaps`). Where that makes a panel taller, the animation stands after the panel's glass: before it, the glass would be there at once, and what lies on it would follow. What lights up under the pointer fades as well (`hovers`). What leaves a `ZStack` goes behind all that is in it, and behind an opaque part that looks like vanishing. Give it a `zIndex`, or a stack of its own.
- **Words are set by the system's text engine**, one view for an answer, and only what is new is set while more is written.
- **A sheet of glass in a page is made of layers** (`Sheet`). The system's own glass is for the few things that float.
- **The live screen is never copied to be shown.** `Plates` writes what changed on it, off the main thread, into one of a few pictures that the window server reads from the same memory. The main thread only says which one is the newest.

Before and after a change, measure it: `meter:<name>` among the steps of a probe begins to count, and `meter` tells how long each turn of the main thread took, when the long ones were, and for how many pictures of the screen the app was late. A picture has 8 to 16 milliseconds. Measure in a window that is seen as well (`--over`): a text that is painted again and again holds up nothing in one that is covered. `paints:on` and `paints` tell which layers were painted in between, how often, and for how long. `views` counts the views, `stores` which of them hold large pictures, `blanks` whether anything of a text in sight wasn't there while it was scrolled, and `short` what is let go of when the Mac runs short of memory.

### How it opens

The window opens on how things were. When the user goes to another app, and when they quit, the app keeps what the server said last, and what was open (`Recollection`). It lies in `last-time.json` beside the app's own settings, only the user can read it, and backups leave it out. The next launch takes these answers the way it takes real ones (`Recalled`), so its first picture is the whole page, while the server is started or reached behind it. What was at work then is shown at rest, since nobody knows yet. What the user does before the server is there waits for it (`GatedTransport`), what a page needs is asked for until there is an answer (`untilAnswered`), and only if that takes a while does a line under the bar say so. For another Starfen than the one that said all that, it isn't used, and one that doesn't take this device's key anymore has all of it forgotten.

This is how an iPhone app opens: [with what it will look like, not with a sign that it loads](https://developer.apple.com/design/human-interface-guidelines/launching). `--selfie` prints how long it took from the start of the program to each step on that way (`Marks`).

### How it spares the battery

For every picture in which something moves, the system puts the window together anew, with all the glass over it. That takes far more than the app does itself, so what counts is how often it has to.

- **Each light has a pace** (`Pace`). What runs goes 60 times a second, what is soft and slow 30, and what only gets lighter and darker 20 or 10. While the Mac saves power, it's half of that, for those too that are on their way when it begins to.
- **The sky comes to rest** once nobody has touched the Mac for two minutes, and while the Mac saves power (`SkyRest`, `Stillness`). It goes on where it was.
- **What nobody sees isn't there.** The Island's panel leaves the screen while there is nothing on it. The sky isn't painted behind other windows, and what else moves by itself rests while another app is in front.
- **A shadow is a picture** that is kept (`CastShadow`). One that the system has to work out from what casts it is worked out for each picture.
- **What waits doesn't mind a little more.** Clocks have a tolerance, so that the Mac wakes once for several of them.
- **Whoever asks again and again pauses in between**, whatever the answer is. The server holds some answers back until something happens (`wait`), but once there is nothing to wait for anymore, it answers at once. So such a loop ends with every answer that is final (`PairingStep`).

`moves:all` goes through every page and tells what moves there without end: that should be nothing, unless something goes on. `costs` lists the layers that take the most to put together, `rests:on` has the sky come to rest, and `saves:on` has the app take it that the Mac saves power.

### How it talks to the server

On the Mac that runs Starfen, the app uses the owner's socket, `~/.starfen/starfen.sock`. Whoever can open that file is the owner, so there's no key.

From another computer it uses HTTPS and a device key. Every request carries a new [DPoP](https://www.rfc-editor.org/rfc/rfc9449) proof, signed by the Mac's key pair.

The server has no stream of everything, so the app asks for the list of conversations every second and a half, and reads again only what changed. The first page of that list tells the `version` of all of it, so the rest is only asked for once something in it is new, and then as one long page. While an agent works, it follows that response as server-sent events. The sessions that are open outside of Starfen have a list of their own (`GET /v1/sessions`), which it asks for as often. The one that is shown is read on as it goes, the others when they begin, end or ask.

Asking that often costs next to nothing. The app sends the tag of the answer that it has (`Answers`), and gets a `304` with nothing in it as long as nothing changed. A folder that is looked at is listed again every three seconds, and it's the same there (`LastFolders`), only that HTTP has a `412` for it. What agents' calls gave back is most of what their work weighs, and nothing here shows it, so histories, responses and their streams come without it (`omit=output`). Connections stay open for the next question, a server on another computer packs what is long, and what has nothing to do with each other is asked for at once: from a server that is 100 milliseconds away, the first contents are there after half a second. Only what has the server start an agent's program is asked for seldom, such as the sessions that were begun in other apps: every five minutes while the window is in sight, and every ten seconds while their list is open. And the screen of the Personal Agent's computer, which is a large picture, is asked for only while someone sees it.

The list shows as soon as its first page is there, and what is on the others follows. Nobody opens most of that work again, so only what someone needs is read: first what is open, then what works or waits, and then the first 24 of the list, a few each time (`ReadAhead`). Any other is read once its row was in sight for a moment, or it is opened. Until then, what the list says of it is enough.

A long history is read a page at a time from its end: the newest 20 things at first, and the page before each time the reader comes near the beginning of what is shown (`AskEarlier`). A list that no longer has what was read first, as a long session that went on, has nothing before it: `StarfenClient.earlier` takes that refusal for the beginning, and doesn't ask again. Only a page that is in front does that. One behind another isn't laid out, so nothing would tell it that it has enough. A turn that began before the newest page is read back to where the user last spoke, for the files it changed. That part isn't shown until the reader goes there.

## While you work on it

```sh
./scripts/shots <folder>                  # a picture of every scene, with the made-up world
./scripts/shots <folder> setup,panel      # only the scenes whose names begin so
./scripts/shots <folder> "" day           # under the day sky
```

The app takes these pictures of its own windows, which needs no permission. Compare them with the design.

Flags for the program itself, `target/Starfen.app/Contents/MacOS/Starfen`. One that it doesn't know ends it at once, and a release doesn't know those of the made-up day (`--demo`, `--arrive`, `--probe`, `--new-version`):

| | |
| --- | --- |
| `--demo` | The made-up day, without asking. |
| `--arrive` | With `--demo`: begin that day with the first pages, as if its owner were new. |
| `--setup` | Ask where Starfen runs, whatever was chosen before. |
| `--serve` | This Mac runs Starfen, without asking. |
| `--home <folder>` | The server's folder, instead of `$STARFEN_HOME` or `~/.starfen`. With nothing else, the app opens the Starfen that runs there. |
| `--port <number>` | The port of a server the app starts. For one it joins by its socket, the port its links are made with. |
| `--server <program>` | The `starfen` to start. |
| `--socket <file>`, `--address <url> --key <key>` | A server to open as it is, with a script's key if it's reached over the network. |
| `--state <folder>` | Where the app keeps its choice, its key pair and how it looks, instead of Application Support. The made-up day keeps how it looks only when a folder is named here. |
| `--join "<address>\|<code>"` | Join another computer's Starfen without a window, and say how it went. |
| `--press here`, `--press "join\|<address>\|<code>"` | With `--setup`: press that in the first window, as you would. `--press again` chooses again once a Starfen is open. |
| `--probe "<step>;<step>"` | Without a window: do these things through the same code the window uses, print how the world stands, and quit. The steps are in `App/Probe.swift`. |
| `--selfie <folder> --after <seconds>` | Run as usual, take pictures of the windows after a while, and quit. With `--film "<folder>\|<pictures a second>"`, it takes pictures from the first moment on as well. With `--probe`, the steps are taken in the window first, with a clipboard of the run's own: `scroll:300` turns the wheel, `size:1010x640` resizes it, `draft:/pa` writes into the box, `key:tab` presses a key, `send:fen|/theme` sends what a box would, `cmd:d` presses a key of the menu bar and `menu:Rename` picks an item of it, `renaming:list` opens the field for a name and `type:` writes there, `editor` tells how wide a field is and where its lines break, `offers:100` gives the agent so many commands of its own, `drawer:stop` ends what runs behind the work, `attach:work|/a/file` and `paste:fen|picture:/a/file` put a file above a box, and `style:day` or `style:glass=0.2` changes how the app looks. `film:<folder>\|<seconds>\|<pictures a second>` takes pictures of the window while the next steps go on, `play` lets a piece of work happen again step by step (`plays` while the next steps go on), `stretch:6\|60` drags the window's corner out and in again, `side:100` hides the list and turns back after so many milliseconds, `island:on` brings the pointer to the Island, `islandclick:460,300` clicks on it, `summed` puts a summary into the talk, `crowd` gives the Sky more work than it has places and more devices, `reach:network` presses the switch of the network, `reach:yes` and `reach:no` answer its question, and `reach:moved` or `reach:stopped` has the made-up Mac reached in another way (the words of `Scenes.reach`), `pile:<place>` lays one of its piles out or folds it (`pile:?` only says what is where), `islandtypes:ok` types there, `islandswipe` swipes it away, `atwork:2` has two agents work at once, `glide:40\|2` scrolls sixty times a second (`glide:40\|2\|120,300` does so in the list at that place) and `swipe:40\|60` as two fingers on a trackpad do, `letters:` types where the keys go, `click:300,40` clicks there, counted from the window's lower left, and `click:300,40,500` holds the button down for so many milliseconds, `pull:300,40\|360,40\|900` holds the button down on the way, for so many milliseconds, `beside` clicks beside the words of every field in sight and tells who gets the keys, `composes:ni` begins letters that an input method hasn't settled yet, `slow-letters:20` makes up one that takes so many milliseconds to answer and `waited` tells how often it was waited for, `plays-key` has the app take its window for the one with the keys, `long:12` and `many` make the talk and the list as long as those of a month, `marks` has the agent say all that Markdown can do, `essay:40\|3` has the agents say things far longer than the window, `says:8` has the Personal Agent say so many paragraphs on the Island, `bar` goes to every page and tells whether something lies over the tabs and takes their clicks, `taken` tells what is copied of each text, `elsewhere:working` lets the work run outside of Starfen, `mood:thinking` and `feel:celebrating` say how the Personal Agent is, `meter:<name>` measures the steps up to the next `meter`, `power:on` and `power:off` turn the computer on and off, `hands:on` lets the Personal Agent give work by itself, `files:click\|map` does on the Files page what a hand does there (`twice`, `key`, `rename`, `folder`, `trash`, `undo`, `move`, `drop`, `sort`, `grid`), `gallery:next` goes on in what lies over a talk, `makes` has a turn make files, `aside:` answers at length on the side, `anew` makes the Personal Agent one that was never talked to, `arrive:you` goes to one of the first pages (`agents`, `mind`, `sources`, `reading`, `you`), `edit:a,c,v` presses ⌘ with each of these keys as a real key would come, `reads:` gives the keys to a text on the page, `menus` tells what of the menu bar can be picked, `full:on` fills the screen with the window (only while nobody has been at the Mac for 40 seconds), `lights:1000` tells what becomes of the three lights then, and `screen:<what>\|<with>` uses the live screen as a hand would (`state`, `click`, `right`, `drag`, `scroll`, `keys`, `cmd`, `ime`, `copy`, `pasted`, and `tap`, `typed`, `shortcut` and `hit` for the way a real click or key travels). |
| `--over` | With `--selfie`: the window and the Island lie over everything instead of under it, and let every click through. That is for measuring what they take on a real screen. |
| `--far` | Take a server on this Mac as one that is elsewhere, to try what the app does then: its pages and files come through the connection, and its folders are chosen from a list. |
| `--tab`, `--view`, `--overlay` | What the window shows first, for a picture. The tabs are `fen`, `work` and `files`. A view is a page of Fen (`today`, `plans`, `computer`, `mind`), a part of a piece of work (`chat`, `changes`, `terminal`), or `focus` and `lanes` for one at a time and all at once. The overlays are `search`, `machine` (Settings), `sky`, `newWork`, `session`, `usage`, `workUsage`, `pickUp` (sessions from other apps) and `welcome`. |
| `--sky day\|night` | The sky for this run, instead of the Mac's or the one that was chosen. It isn't kept. |
| `--pick <title>` | Open the piece of work whose title has these words, once it is there. |
| `--size 1010x1600` | The window's size, for a picture. It may be taller than the screen. |
| `--new-version` | As if a newer Starfen were out: the made-up release of `scenarios/` is found, loaded and put in place without anything being downloaded or replaced. |
| `--lively` | Keep everything moving while another app is in front, for a recording. Otherwise the sky and what else moves all the time rest then, to spare the Mac. |

To try the app against a server without touching your own, give both a folder of their own:

```sh
target/Starfen.app/Contents/MacOS/Starfen --serve --home /tmp/starfen-try --port 7900 --state /tmp/starfen-try-app
```

To see what a change does where no scene covers it, let the app act and take its own picture:

```sh
target/Starfen.app/Contents/MacOS/Starfen --home /tmp/starfen-try --state /tmp/starfen-try-app \
  --probe "wait:2;new:claude-code|/tmp/trip|run ls;wait:3;scroll:200" --selfie /tmp/pictures --after 1
```

## Not there yet

Some things need Xcode to build, and wait for it: a widget, a control in Control Center, Spotlight and Shortcuts through App Intents, and badges in the Finder. Until then the Finder has the two Services.

The app doesn't bring the server along yet. It finds one that is installed, or built from these sources.

A file of another computer is brought over when you pick it, if it is of a kind that shows and has 12 MB at most, and any other of up to 256 MB when you ask for Quick Look or Open. When the file changes there, it is brought again. What was brought is deleted when the app quits.

The points to go back to, and the changes since them, are found in what was read of a conversation, and in the turn that goes on: of a turn of more than 1,000 things, Changes shows the files of its latest part. Of a file's changes, the first 500 lines are shown.

A server from before apps could offer the Personal Agent anything refuses its functions; the app then goes on without, and the emoji stays. One from before it remembered states keeps no look for other devices. The look and the states were tried with a scripted model on a real server, not yet with a model that draws by itself.

Updates are only played: nothing looks for a release, downloads one, or replaces the app yet.

Helpers in the background were tried with made-up ones and with the stand-ins, never with the real agents. What each of them tells about its helpers is taken from what their makers publish. Those of a session outside of Starfen were read from the files of real helpers for Claude Code, and for Codex and OpenCode only from stand-ins.

Sessions outside of Starfen were tried with stand-ins that keep the same files as Claude Code, Codex and OpenCode, and never with the real programs. Show … was never pressed, since it would bring somebody's own window forward.

The first pages were tried from beginning to end on a real server that was new, with stand-ins for the agents, made-up notes, and a scripted model. What a real model makes of real notes wasn't seen. The skills and services of the other agents don't come along yet: a skill can be added as the folder that it is, and a service is connected by the same lines of JSON.

Signing in with an OpenAI subscription was tried with a stand-in for OpenAI's page, never with a real account. Providers were added with a made-up model on the same Mac, and never with a real key.

The Personal Agent's memory has no routes in the API. On the Mac that runs Starfen, the app reads it from the server's folder. From another computer it shows it empty.

Its skills were tried on a real server with a scripted model that does as it is told. A folder was added by calling what the button and a drop call: the system's own panel and a real drag were never tried.

A question of a Working Agent ends when Starfen does, because the agent's own program ends too. The work then stands there as stopped: say in words that it should go on. What the Personal Agent asked is there again when the app opens, but not a card that asks you to do something on its computer, which is off by then.

While an agent works and you say more, the steps it still takes on the old thought show once it has heard you, not as they happen.

Files with a message were tried against a real server: the parts of the message, the copy the server keeps, and what a stand-in agent got. Dropping into the box was tried by calling the field's own methods with a drag of the test's own. A real drag from the Finder with the mouse was never tried, nor one out of the list of files. The keys of the Edit menu were tried as events that take the way of a real key.

How much of a plan is left was tried with the server's stand-in for Claude Code and with the made-up day, never with the real agents. OpenCode tells only what a conversation cost: the limits of its Go plan aren't read. A folded turn can't say how long it took, because a Working Agent's history keeps no times.

Renaming, a change of how far an agent may go, and stopping what runs behind it were tried on a real server with the stand-in for Claude Code. Codex wasn't tried, and neither was OpenCode from this app, only from the server.

The three ways to remember, plans that are changed, and `/btw` were tried on a real server with a scripted model that does as it is told. How well a real model sorts what it knows from one way into another wasn't seen.

Full screen was tried for real on a MacBook with a notch, and its lights were pressed with the pointer. How the page moves down for the menu bar on a screen without a notch was only seen in a picture.

Beginning afresh was tried with the Personal Agent of a real server. Its line coming with a page from further back was tried in the made-up talk alone, by putting it above what was shown. For a piece of work it was tried with the stand-in, which gets the words but doesn't begin a new session as a real agent does.

The app's own commands, the keys of their list, and the look that is kept were tried in the app's own window with the made-up day. An agent's own commands were tried as the made-up day has them, not yet as a real agent tells them. That an input method keeps its keys was tried with letters that the test left unsettled, not with a real one.

How smooth the app is was measured on an M4 whose screen shows 60 pictures a second, in a window on top of the others, with the made-up day made as long as a month and with a scratch server of 430 conversations. Over 85 things that a hand does, the main thread was busy for 11 % of the time, and 1.4 % of the pictures came late. Going to a very long talk for the first time, `/clear` in one, and the change between day and night held it longest, for about 0.12 seconds. The first picture of a start is the whole page, 0.25 to 0.35 seconds after the start of the program. With the app in front and an agent at work, the system needed the graphics chip for about 90 milliseconds of each second, and for none once the sky was at rest. The fingers on a trackpad were made up, and a screen of 120 pictures a second wasn't tried.

The live screen was tried through a real server with a stand-in for the screen behind it: the picture, taking over, the mouse, the wheel, keys, shortcuts, an input method's text, and copying both ways. It was never tried with a real computer of the Personal Agent, whose screen is a TigerVNC. Nor were a real mouse and keyboard used on it: the tests send the same events to the window. The computer's screen keeps its own size and is shown as large as fits; it doesn't follow the window's.

Turning the computer on and off was tried with a stand-in for Lima, which is done at once. A computer that takes minutes to get ready, or that fails, was only seen with the made-up day.

Tested only with the server's stand-in agents so far, never with a real Claude Code, Codex or OpenCode: a run would spend a plan. The server itself was tried with the real OpenCode 2 and a made-up model. Tailscale, services and sign-ins are written against the API, and weren't tried against a real one. The same goes for how this Mac is reached: its two rows, the question and the choice on the card that adds a device were only tried with the made-up day, where `reach` steps play the network and Tailscale. No server was asked, no device came in over plain HTTP, and Open Tailscale was never pressed.
