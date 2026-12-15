# CodeRadar — Functional Spec (v0.2)

Generic, language-agnostic, offline-first tool that turns any codebase or idea into a living, queryable, visual model. Goal: beat Archify (one-shot static HTML diagrams) and look/feel futuristic.

## 1. Where CodeRadar beats Archify

| # | Capability | Archify | CodeRadar |
|---|-----------|---------|-------|
| 1 | Live mode: watches repo, diagram updates on every save | no (re-run) | yes |
| 2 | Time travel: scrub git history, animated architecture evolution | delta of 2 snapshots | full timeline |
| 3 | Semantic zoom (system → container → component → code) on one canvas | separate diagrams | single canvas, GPU-rendered, 10k+ nodes |
| 4 | Architecture rules + drift detection (layers, forbidden deps, cycles); local git hook, no CI | report only | enforceable, fails commit/push locally |
| 5 | Security overlay: trust boundaries, data-flow of sensitive data, auto threat-model (STRIDE) view | no | yes |
| 6 | Runtime overlay: map logs/traces/API calls onto nodes | no | yes (optional import) |
| 7 | MCP server: agents query the graph (impact, path, callers, "what breaks if X changes") | no | yes |
| 8 | Two-way: generate DFD/FRD/SRS docs and scaffolds from the model | no | yes |
| 9 | Local-LLM option for fully offline use | agent-dependent | yes, optional |
| 10 | Futuristic UI: dark glass, glow edges, animated data-flow particles, isometric/3D toggle | 2D | 2D + 3D |

## 2. Can / Cannot

Can: parse structure (imports, calls, classes, routes, DB schemas) in any supported language; render 10+ diagram types; diff over time; enforce rules; export HTML/SVG/PNG/PDF/MD docs; run fully offline; expose graph via CLI + MCP.
Cannot: infer business intent or runtime-only behavior from static code (needs user/agent notes or runtime import); guarantee 100% call-graph accuracy in dynamic languages (marked `~` inferred, `?` ambiguous).

## 3. Architecture (language-neutral core)

1. **Analyzers** (plugins, one per language) → emit Graph IR.
2. **Graph IR** — versioned JSON schema: nodes, edges, groups, layers, tags (trust-boundary, data-class), source refs (file:line @commit).
3. **Store** — local SQLite per repo; snapshots keyed by commit.
4. **Engines** — layout, rules, diff, security, query.
5. **Renderers** (plugins) — web canvas (default), static single-file HTML, SVG/PNG/PDF, Markdown docs.
6. **Surfaces** — CLI, local web viewer, MCP server, Claude Code skill wrapper.

All optional features are flags with defaults (live, 3D, runtime, llm, security).

## 4. Diagram types (v1)
Architecture, Data Flow, Sequence, ERD, Lifecycle/State, Class, Dependency, Timeline, API map, Threat model.

## 5. Non-goals
No SaaS, no telemetry, no update pings, no GitHub CI. Everything local.

## 5b. Dashboard = full visibility (input, process, output)
Core writes one `events` row per request (local SQLite, no telemetry) and streams it over WebSocket:
- Input: caller (Claude Code/Cursor/CLI/user), raw request, repo, commit, time.
- Process: tool calls in order, cache hit/miss, files re-indexed, rules checked, security tags applied, per-step timing, fallbacks.
- Output: nodes/edges returned with trust marks (parsed, ~, ?), rule verdict (allowed/blocked + reason), generated diagrams/docs.
- Cost: tokens in/out per call, tokens saved vs raw file reads, running totals per task/day/week.
Screens: live feed, request detail replay, radar map with touched nodes lit, token ledger, rules, security, time travel.
Large payloads stored as summary + reference.

## 5c. All actors (CodeRadar, user, agents, subagents, teammates)
- Ingestion: (1) core's own events; (2) Claude Code hooks (prompt, pre/post tool use, subagent start/stop, session end) POSTing to the local API; (3) transcript importer reading session JSONL; other agents via their hooks/logs or the same event API (added per agent after checking what each can emit).
- Event model: actor id + parent actor id (tree), session, input, steps, output, tokens, files touched, errors, timestamps.
- Views: actor tree (user -> agent -> subagents -> tool calls), per-actor cost/tokens/files, shared timeline, team view.
- Privacy: local-only; redact secrets/card numbers before storage; configurable retention and per-project off switch. Visibility limit: only what hooks/logs/calls expose (no hidden reasoning).
- Team mode (multi-machine): separate opt-in shared server with auth + access control; not in v1.

## 5d. Reasoning + components (corrected)
- "Everyone" = every component: core, analyzers, store, rules engine, dashboard, agents, subagents, tools, MCP servers, hooks, background processes, git hook. Each has input/process/output in the same event model.
- Reasoning tab: show reasoning text where stored (verified 2026-12-12: in recent Claude Code transcripts only ~50 of ~769 thinking blocks had text; the rest hold only a signature). Where absent, show a marker "reasoning present, content not stored". Never fabricate. Also show observable decision trail: stated plans, tool choices, arguments, results. Models that stream reasoning (e.g. local Ollama) are shown in full.
- "Running now" tab: tools in flight (Pre hook without Post, elapsed time), background tasks, MCP server status/call counts, subagents (running/done), CodeRadar's own jobs (indexing, watching, rule checks).

## 5e. Everything related to every component
Per component the dashboard also shows its related config/state/resources, each linked back to the request that caused it, with search + filters:
- Agents/subagents: model, instructions (CLAUDE.md), memory files, enabled skills, permission mode + allow/deny history, context size + compactions, errors/retries.
- Tools/MCP: definitions + token overhead, config/auth status, latency, failure rate, call history.
- Hooks: config, firing log, exit status, blocks.
- Core: index health (files/symbols/languages/stale), cache hit rate, rule set + violations, DB size, version.
- Code/git: files read/changed per actor, diffs, commits, branches, drift over time.
- Background work: processes, scheduled jobs, output.
- Cost: tokens + spend per actor/task/day/week, savings vs raw reads, usage vs weekly cap (only if a source exists).
- Security: redactions, sensitive-data paths, trust boundaries crossed, blocked actions.
- Environment: machine, toolchain versions, config files + changes.
Rule: anything with no data source shows "not available"; never estimated as real.
Build order: (1) core engine + queries, (2) event log + hook intake + live feed, (3) actor tree + Running now + token ledger, (4) related-item panels group by group, (5) security + time travel.

## 5f. Auto-connect (v1 = Claude Code only)
`coderadar connect`: detect ~/.claude + project .claude/, back up settings.json + MCP config, add CodeRadar MCP server + hooks (prompt, pre/post tool use, subagent start/stop, session end), import transcripts incl. past sessions, send test event, show agent live. `coderadar disconnect` restores backups. Per-agent opt-in, never silent. Later: other agents (Cursor/Codex), local models via proxy (Ollama etc.), generic `coderadar run -- <cmd>` wrapper. No default proxy for hosted models (would see prompts/keys).

## 6. Decisions (locked 2026-12-12)
- Name: **CodeRadar**.
- Languages: all, via tree-sitter grammars (Dart, Kotlin, Java, Swift, JS/TS, Python, Go, Rust, C/C++, C#, Ruby, PHP, SQL, YAML/JSON configs). Generic fallback = file/import graph for any unknown language.
- Distribution: open-core. Public core under Apache-2.0; private/internal plugins (company-specific analyzers, rules, themes) load from a separate plugin dir and never ship in the public repo.
- Stack: **Rust core** (single static binary: tree-sitter analyzers, SQLite store, layout, rules, diff, CLI, MCP server, file watcher, local web server) + **Flutter dashboard** (macOS desktop + web; CustomPainter/fragment-shader canvas with viewport culling and level-of-detail; futuristic dark-glass theme) talking to the core over a local HTTP/WebSocket API; the built web bundle is embedded in the binary. Shareable static diagrams use a separate lightweight SVG/HTML exporter. Why: one offline binary with no runtime for others to install, fast on huge repos, tree-sitter is native, easy plugin ABI via WASM.
- Plugins: analyzers/renderers/rules as WASM modules or tree-sitter queries (.scm) + TOML config, so new languages need no recompile.

## 7. Milestones
M1 core: Graph IR schema, tree-sitter analyzer framework, Dart + TS + Python analyzers, SQLite snapshots, `coderadar analyze|query|serve`.
M2 Flutter dashboard: semantic-zoom canvas, live watch, dark glass theme.
M3 intelligence: rules/drift + git hook, time travel, impact/path queries, MCP server.
M4 security + docs: trust boundaries, STRIDE view, DFD/FRD/SRS generation, runtime overlay, 3D toggle.
M5 remaining languages, plugin SDK, public repo polish.
