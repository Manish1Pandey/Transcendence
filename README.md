# Transcendence

Local, offline code intelligence and agent observability. One program (`transcendence`) that
indexes your code, checks rules, records what your coding agents do, and serves a dashboard.
It makes no network request of its own and checks for no updates.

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

Languages indexed out of the box: Python, TypeScript/TSX, JavaScript, Java, Go, Rust, Kotlin, Dart, C, C++, C#, Ruby,
PHP, Swift, Scala, Bash and Lua. Others need a grammar compiled in (a plugin pack can only re-map one that is already there).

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

## Licence

Apache-2.0 (see `LICENSE`).
