# Scenarios

The made-up world that tests play in: who owns the computer, their Personal Agent, what they work on, and the words, files, models and hosts that come with that. Tests take these from here, so the same names come back everywhere, and another set can be added without touching a test.

```
scenarios/
├── owners/mia.toml    who owns the computer: name, email, home, what she says about herself
├── agents/fen.toml    her Personal Agent: name, emoji, vibe, soul, a file of its own, how it looks
├── tasks/trip.toml    what she works on: folders, files, and what she and the agents say
├── shared.toml        what every set has: made-up models, other hosts, a service, what an app offers, a new version
└── src/lib.rs         the reader
```

## In a test

```rust
use scenarios::scenario;

let s = scenario();
fs::write(folder.join(&s["files.plan"]), "")?;
let url = s.fill("https://{owner.mac}/v1/models");
for name in s.list("files.several") {}
```

Keys are `owner.…` and `agent.…` for the first two files, and `section.key` for the others. A key that isn't there panics. The integration tests also have `filled("…")`, which gives a `&'static str`.

The stand-ins in `server/tests/stand-ins/` are programs of their own, so they include `src/lib.rs` by its path.

## What stays in tests

- Starfen's own names and messages, such as `MEMORY.md` or "There is no such file here."
- What other programs and standards fix, such as Anthropic's message about credits, or the example of RFC 9449.
- Inputs made for a parser, single words, numbers, and JSON fields.

[`lint/`](../lint/) finds made-up files, models, email addresses and hosts in tests.

## Another set

Add an owner, an agent or a task with the same keys as the others, and list it in `src/lib.rs`. Its tests check that every file of a kind has the same keys. Every set keeps the odd ones: a file name with a space and dots, `café`, and a host of someone else's.

The files are TOML, so other languages read them too, such as Python's `tomllib` for an OpenEnv environment later. `src/lib.rs` reads only the part of TOML that's used here: the stand-ins are programs of the server, and a TOML crate isn't one of its dependencies.
