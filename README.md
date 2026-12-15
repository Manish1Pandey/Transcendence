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
(first for 10 of 12). `context` used a median of 89% fewer tokens than reading the top 5 matching files, and 81% fewer
than the first 200 lines of grep output. These baselines are simulated, not live agent runs, and 12 tasks on one
repository is a small sample. Run your own with `transcendence bench <tasks.toml>` (format: `bench/replica.toml`).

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
- The packaged web dashboard running fully offline from the program has not been independently confirmed yet.

## Development

    cd crates/core && cargo test                  # engine and API tests
    cd dashboard && flutter test && flutter analyze
    scripts/test_packaging.sh                     # install, update and uninstall flows

The dashboard uses Riverpod only. Design: `SPEC.md`. Plugin guide: `docs/PLUGIN_SDK.md`.

## Licence

Apache-2.0 (see `LICENSE`).
