# Agent instructions

Starfen is an open-source Open Agent Environment (OAE). It provides the environment agents run in. It is not an agent framework, a model provider, or a mandatory orchestrator.

- Keep the server and client independent of each other.
- Before changing the server, read [its README](server/README.md): the layers, the path of a request, and where new things go.
- Build the smallest working vertical slice first.
- Ship tests with production code, and don't call something done until you have verified it.
- Use English for code, docs, and commits.
- A rule that a program can check goes into [`lint/`](lint/), as a test of its own, not into these lines.
- Tests take made-up people, files, models, hosts and sentences from [`scenarios/`](scenarios/).
- Use the `starfen` plugin's skills for pull requests, reviews, releases, and UI design.
