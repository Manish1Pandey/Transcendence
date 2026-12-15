# Transcendence

Local, offline code intelligence and agent observability, in one program.

- **Cut the tokens agents spend reading code.** `transcendence context "<task>"` returns the few symbols that matter and how they connect, instead of whole files.
- **See what your coding agents actually did.** Every prompt, tool call, subagent, failure and token, on a timeline and in a Flutter dashboard.
- **Guard it.** Architecture rules, token and tool-call budgets, waste detection (repeated reads, repeated failures, search loops) and security views.
- **Document it.** SRS, FRD, DFD and a daily report, generated from your code and your agent's log.

It makes no network request of its own, sends no telemetry and checks for no updates. Everything it stores is a
file or SQLite database under `~/.transcendence` and `<project>/.transcendence`.

## Quick start

    ./install.sh                                   # from a download; see Install below
    transcendence --root ~/my-project analyze
    transcendence --root ~/my-project context "how are payments validated"
    transcendence --root ~/my-project serve        # then: transcendence url

## What is in it

| Part | What it gives you |
|---|---|
| Engine | 18 languages (Python, TypeScript/TSX, JavaScript, Java, Go, Rust, Kotlin, Dart, C, C++, C#, Ruby, PHP, Swift, Scala, Bash, Lua), incremental index, call graph with trust marks (`~` inferred, `?` ambiguous), `context`, `source`, `impact`, `path`, `deps`, MCP server |
| Agent log | Hook intake and transcript import (profile-driven; Claude Code is the first profile), subagent trees, background work, secrets redacted before storage |
| Checks | `rules.toml` architecture rules, git pre-commit hook, budgets (warn or block), waste findings |
| Dashboard | 24 sections (Live, Day, Radar, Requests, Tokens, Agents, Reasoning, Tools, Hooks, Cost, Background, Environment, Agent profile, Waste, Budgets, Documents, Plugins, Code, Core, Compare, Time travel, Rules, Security, Running now), as a web page served by the program and as a macOS app |
| Plugins | Add checks, dashboard tables, language packs and agent profiles; opt-in and hash-pinned |

## Measured

On a 1,142-file Flutter codebase with 12 hand-written lookup tasks, the expected file was in the top 5 for 12 of 12
(first for 11 of 12). `context` used a median of 82% fewer tokens than reading the top 5 matching files, and 73% fewer
than the first 200 lines of grep output. These baselines are simulated, not live agent runs, and 12 tasks on one
repository is a small sample. Run your own with `transcendence bench <tasks.toml>` (format: `bench/replica.toml`).

On this repository itself (Rust and Dart, 146 files, 12 tasks in `crates/core/tests/bench/self.toml`, expectations written
before running) the expected file was in the top 5 for 11 of 12 (first for 8), and in the top 10 for all 12, with a median
98% token saving against reading the top 5 files and 82% against grep. Before the ranking learned to read comments,
file names and to spread results over files, this was 8 of 12 in the top 5 (first for 4). The ranking was changed after
seeing that result, so these 12 tasks are no longer an independent test; the replica run (first benchmark) was
re-run afterwards to check for harm: top 5 stayed 12 of 12, first rose from 10 to 11, but the token saving fell from
89% to 82% (against reading 5 files) and from 81% to 73% (against grep). The remaining miss is "websocket live feed":
the expected file ranks 7th, behind the Dart symbols that share the idea.

## Install

From a download (`transcendence-<version>-<os>-<arch>.tar.gz`):

    tar xzf transcendence-*.tar.gz && cd transcendence-*/
    ./install.sh

This copies one file to `~/.transcendence/bin/transcendence` (set `TRANSCENDENCE_HOME` to use another place)
and changes nothing else. To update, run `install.sh` from a newer download; the previous program
is kept as `transcendence.previous`. To remove: `./uninstall.sh` (it refuses while an agent is still
connected; `--purge --yes` also deletes your data in `~/.transcendence`).

From source: `scripts/package.sh` builds the download for this machine (`--no-web` skips the web
dashboard, `--with-app` also builds the macOS app). It needs Rust, and Flutter for the dashboard.

## Use

    transcendence --root <project> analyze        index the project (incremental)
    transcendence --root <project> context "how are payments validated"
    transcendence --root <project> check          enforce .transcendence/rules.toml
    transcendence --root <project> docs srs       SRS, FRD, DFD (also: day --day YYYY-MM-DD); --format md|html|svg|json
    transcendence about                           version, data schema, whether the web dashboard is included

### Watch an agent

    transcendence connect claude-code             shows what would change; nothing is written
    transcendence connect claude-code --apply     backs up the agent's settings, then adds Transcendence's hooks
    transcendence import --profile claude-code    read past sessions from the agent's transcripts
    transcendence disconnect claude-code --apply  remove the hooks again

### Dashboard

    transcendence --root <project> serve          local API and the web dashboard, on 127.0.0.1 only
    transcendence url                             the dashboard address, with the access token after the #

The token lives in `~/.transcendence/token` (owner-only). Pages load without it; every request for data
needs it. The macOS app reads the token file itself.

Every screen lists the latest first. Live and Day group each prompt with everything the agent did for it.
Reasoning shows the thinking text when the agent stored it, and says so when it did not (Claude Code
writes most thinking blocks empty).

### Network

The Network screen is a log of every call the engine received: each API request and response with headers and
bodies, each WebSocket connection and frame, and each agent hook with its payload. It is stored exactly as sent,
with nothing masked, so it holds your prompts, tool inputs and the access token. Keep `events.db` and the screen
private. The log's own reads are not recorded. A body longer than 200,000 characters is cut and flagged.

### Keeping it running (macOS)

`serve` stops when the machine restarts. To start it at login, run it from a launch agent
(`~/Library/LaunchAgents/com.transcendence.serve.plist`, `RunAtLoad` and `KeepAlive`), then
`launchctl bootstrap gui/$(id -u) <that file>`.

### PostgreSQL copy

While `serve` runs, the core also copies the whole log (events, hook firings, network calls, config snapshots,
removed-day markers) and every API answer it gives (table `mirror`) into a local PostgreSQL database named
`transcendence`. SQLite stays the main store; the retention policy never deletes from PostgreSQL. Set
`TRANSCENDENCE_PG` (or the first line of `~/.transcendence/postgres`) to a connection string to change it, or to
`off`. The default applies only to the real event log, not to a database given with `--events-db`. Postgres cannot
store NUL characters, so they are removed. `/api/health` reports the copy's state and row counts.

## Settings

Everything is a file you can read. Copy from `examples/` into `<project>/.transcendence/`:

| File | What it does |
|---|---|
| `rules.toml` | architecture rules checked by `transcendence check` |
| `budget.toml` | token and tool-call limits per day or per request: warn, then block |
| `waste.toml` | when repeated reads, repeated failures and search loops are flagged |
| `docs.toml` | what you state for the generated documents (purpose, requirements) |
| `prices.toml` | your own token prices, for spend figures (none are built in) |

Agent-specific behaviour (which hook events, which fields, how a block is signalled) lives in
profiles (`profiles/claude-code.toml`), not in code; a profile in `~/.transcendence/profiles` overrides a built-in one.

## Plugins

Other languages need a grammar compiled into the program (a plugin pack can only re-map one that is already there).

A plugin is a folder with a `plugin.toml` that adds rule checks, dashboard tables, language packs or agent
profiles; checks and panels are any program that reads JSON on stdin and prints JSON. Nothing runs until you
`transcendence plugin enable` it, which pins a hash of its files. See `docs/PLUGIN_SDK.md` and `examples/plugins/`.

    transcendence plugin new my-check --kind check
    transcendence plugin validate ~/.transcendence/plugins/my-check
    transcendence plugin enable my-check

## What it does not do

It cannot read an agent that exposes no hooks or logs, infer why code exists, or prove data flow:
links found by name are marked `~` (inferred) or `?` (ambiguous), and generated documents list what
cannot be derived. Token counts come from transcripts, so they are as fresh as the last import.

## Status and known gaps

- Built and tested on macOS (Apple silicon). Linux and Windows builds are not tested.
- Only one agent profile ships (Claude Code); other agents need a profile file (see `profiles/`).
- Plugins run with your own rights; there is no sandbox. Read a plugin before you enable it.
- Call links in dynamic languages are name-based and marked as such, never presented as exact.
- Thinking text is missing for most reasoning blocks because the agent never writes it down.
- The Network log and its PostgreSQL copy are unmasked and unbounded: nothing caps their size.
- The packaged web dashboard running fully offline from the program has not been independently confirmed yet.

## Development

    cd crates/core && cargo test                  # engine and API tests
    cd dashboard && flutter test && flutter analyze
    scripts/test_packaging.sh                     # install, update and uninstall flows

The dashboard uses Riverpod only. Design: `SPEC.md`. Plugin guide: `docs/PLUGIN_SDK.md`.

## Licence

Apache-2.0 (see `LICENSE`).
