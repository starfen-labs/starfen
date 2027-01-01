<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://github.com/starfen-labs/.github/raw/main/assets/brand/banner/starfen-banner-dark.svg">
  <img alt="Starfen — Open Agent Environment. Where intelligence lives freely." src="https://github.com/starfen-labs/.github/raw/main/assets/brand/banner/starfen-banner-light.svg" width="100%">
</picture>

# Starfen

Starfen is an **Open Agent Environment (OAE)**. It makes your computer a place where agents work for you, and puts it in your hands from any device.

- **Your files.** Browse your computer, manage a shared folder, and hand files to agents.
- **Your agents.** Give work to your own Personal Agent, or to the Claude Code, Codex, and OpenCode you already use. Watch, answer, and step in.
- **Their environment.** Starfen sets up what agents need: computers of their own, models, skills, and services.
- **Your rules.** It all runs on your computer. Each device has its own key, and does only what you allow.

> [!NOTE]
> Starfen is in early development. It works today, and it changes every day.

## Two kinds of agents

**The Personal Agent** comes with Starfen, and it's yours. It remembers what matters to you, plans ahead, and gets in touch when there's something to say. It has computers of its own, where you can watch it work, or take over. It thinks with your ChatGPT plan, Claude, or models you run yourself.

**Working Agents** are the agents you already use: Claude Code, Codex, and OpenCode, on your computer, with their own tools and logins. Run as many as you like, and see what each one is doing.

Neither manages the other. If you allow it, the Personal Agent hands work to Working Agents, and tells you what came of it.

## Open standards

Agents are reached through [OpenAI's Responses API](https://platform.openai.com/docs/api-reference/responses), so any OpenAI SDK is a client. Files use [WebDAV](https://www.rfc-editor.org/rfc/rfc4918), services [MCP](https://modelcontextprotocol.io), and skills [Agent Skills](https://agentskills.io). No new protocols, and no lock-in.

## Roadmap

### Done

- [x] A server on your computer, with a key for each device, and HTTPS through Tailscale
- [x] Files: browse your computer, share a folder, upload
- [x] Working Agents: Claude Code, Codex, and OpenCode
- [x] The Personal Agent: memory, plans, skills, MCP services, and computers of its own
- [x] Models: your ChatGPT plan, Claude, or your own, standing in for each other

### Next

- [ ] A macOS app, with the server inside, or connected to one you already run
- [ ] Agents open what they make, right in front of you
- [ ] Homebrew: install the app, or the server alone

### Later

- [ ] Files in the Finder
- [ ] More Working Agents
- [ ] The web, your calendar, and mail for the Personal Agent
- [ ] Finer limits for a key: read only, an end date, one agent
- [ ] A server without a screen, such as on Linux

## Try it

There's no release yet, so it's built first. With [Rust](https://rustup.rs) and [Node](https://nodejs.org) 26 installed:

```sh
(cd apps/web && npm ci && npm run build)            # the page
cd server
STARFEN_WEB_DIST=../apps/web/dist cargo build       # the server, which brings the page along
target/debug/starfen serve                          # starts Starfen at http://127.0.0.1:7827
target/debug/starfen open                           # opens it in your browser, from another terminal
```

So far it has only been tried on macOS. For your phone, agents, models, and how it's built, see [the server's README](server/README.md).

## License

[MIT](LICENSE)
