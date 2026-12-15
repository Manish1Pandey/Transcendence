# Transcendence — Spec v1.0

Local-first code intelligence + agent observability. One offline binary: a fast code-graph engine that cuts the tokens agents spend reading code, guardrails that check what agents write, and a futuristic Flutter dashboard that shows every input, process and output of every component. Open-core (Apache-2.0 core, private plugins).

Status (2026-12-12): backend M1-M3 done and verified against real captured agent payloads (20 tests, sanitized fixtures in crates/core/tests/fixtures/hooks): engine, MCP, event log with failure/abandoned/subagent handling, transcript import incl. subagent and workflow transcripts, redaction, doctor, prune, token API. Agent connect is implemented and tested on a scratch HOME but NOT applied to the real agent settings (needs the user's explicit run). Dashboard (M4) Step 1 done (66 tests, macOS + web build). Next: dashboard data layer. M5-M8 are spec only. Targets in §12 are goals to be validated by the benchmark (§11), not claims.

## 1. Goals and principles
1. Fewer tokens to understand code (engine + budgets + cache).
2. Safer agent edits (pre-flight impact, post-flight rules).
3. Full visibility: every component's input, process, output, and related state.
4. Honest by construction: every fact carries a trust mark; missing data shows "not available", never estimated; reasoning never fabricated.
5. Local-only, no telemetry, no GitHub CI. Fails open: Transcendence down must never block an agent.
6. Generic: any language, any repo, any agent. Optional features are flags with sensible defaults.
7. Only what is built is claimed.
8. Nothing hardcoded: no vendor, agent, model, language, path or file-name is baked into the core. Agents connect through adapter profiles (data files), languages through language packs (data files), locations through config and auto-detection. Names appear only inside profiles/packs, never in core logic.

## 2. Scope
In: code graph engine, query tools, rules/drift, security tags, event log, hook/MCP intake, Flutter dashboard, benchmark harness, plugin SDK, exports.
Out (v1): SaaS, team server, hosted-model proxy, telemetry.
Cannot: infer business intent or hidden reasoning; guarantee exact call graphs in dynamic languages; see agents that expose no hooks/logs/MCP.

## 3. Architecture
- **Rust core** (single binary): tree-sitter analyzers, SQLite+WAL store, incremental indexer (blake3 hashes, file watcher), query engine, rules engine, security engine, event log, HTTP+WebSocket API, MCP server, CLI.
- **Flutter dashboard** (macOS + web): CustomPainter/fragment-shader canvas, viewport culling, level-of-detail, futuristic dark-glass theme; talks only to the local API; web bundle embedded in the binary.
- **Plugins**: analyzers (tree-sitter queries + TOML, or WASM), rules, panels. Private plugins load from a separate dir, never in the public repo.
- **Static exporter**: lightweight SVG/HTML for shareable diagrams.
Languages: data-driven language packs (TOML: file extensions, grammar reference, node-kind tables or tree-sitter queries for definitions/calls/imports). The core contains no per-language logic; shipping a pack adds a language. Any tree-sitter grammar can be packaged; unknown languages fall back to a file/import graph.

## 4. Engine tools (same names as the old workflow)
`context(task, budget)`, `source(symbol)`, `explain`, `calls`, `impact`, `path`, `deps`, plus `check` (rules), `security(symbol)`, `diff(a,b)`, `tests(change)`, `diagram(scope,type)`. All accept a token budget and `--json`. Cheapest-first escalation; narrow results; diff-aware ("only what changed since last look").
Trust marks: parsed, `~` inferred, `?` ambiguous, runtime-confirmed, ext (external).

## 5. Accuracy strategy (biggest risk)
- `context(task)` ranking: keyword + graph proximity + recent-change weight + optional local embeddings (offline, flag). Must beat plain grep in the benchmark.
- Call resolution: name-based baseline → scope/import-aware → optional LSP/SCIP import where available. Dart/Kotlin call extraction needs grammar-specific handling (Dart has no call node). Unresolved stays `?`/ext, never guessed.
- Per-language analyzer test suites on real sample repos; accuracy reported per language.

## 6. Rules, security, history
- Policy-as-code file in the repo: layers, forbidden deps, cycles, naming, sensitive-data paths. `check` runs pre/post edit and from a local git hook (blocking).
- Security: sensitive-data tags (card, PAN, tokens), trust boundaries, data-flow trace, STRIDE view. Fintech/VAPT aware.
- Git time travel: snapshots per commit, animated architecture evolution, drift alerts.
- Test impact: which tests cover a change.

## 7. Events and dashboard: everything, every component
Event model: actor id + parent id (tree), session, input, steps (with timing), output summary, tokens, files touched, errors, timestamps. Stored in SQLite; large payloads as summary+reference; streamed over WebSocket.
Actors/components: you, main agent, subagents, tools, MCP servers, hooks, background processes, Transcendence core/analyzers/store/rules/dashboard, git hook.
Screens: live feed; request detail replay; actor tree; **Running now** (tools in flight = Pre without Post + elapsed, background tasks, MCP up/down + counts, subagents, core jobs); **Reasoning** tab; radar map (touched nodes lit); token ledger; rules; security; time travel; session compare.
Reasoning: show text where stored; otherwise marker "reasoning present, content not stored" (verified 2026-12-12: ~50 of ~769 recent thinking blocks had text). Plus observable trail: stated plans, tool choices, args, results. Streaming local models shown in full.
Related items per component (each linked to its originating request, searchable/filterable): agents (model, instruction files, memory, skills, permission mode + allow/deny history, context size + compactions, errors/retries); tools/MCP (definitions + token overhead, auth, latency, failures, history); hooks (config, firing log, exit status, blocks); core (index health, cache hit rate, rules + violations, DB size, version); code/git (files read/changed per actor, diffs, commits, drift); background work; cost (tokens/spend per actor/task/day/week, savings vs raw reads, usage vs weekly cap only if a source exists); security (redactions, sensitive paths, boundaries crossed, blocked actions); environment (toolchains, config changes).
Waste detection: repeated reads, repeated failing commands, search loops → alert or stop. Budget guardrails per task/day: warn then block.

## 7a-0. Flutter engineering rules (mandatory)
- State management: Riverpod only (providers, Notifier/AsyncNotifier, StreamProvider for the WebSocket feed, a provider wrapping the Hive mirror). `setState` is forbidden everywhere; no StatefulWidget-local state. A lint/grep gate in the dashboard test suite fails the build if `setState` appears.
- Widgets are ConsumerWidget/HookConsumerWidget; side effects live in providers, not widgets; every provider has tests.

## 7a. UI standard (professional, premium, futuristic)
- One design system with tokens (colour, type, spacing, radius, elevation, motion) shared by every screen; dark default + light; LangChain/LangGraph-style clarity as the base, with a futuristic layer (glass panels, glow edges, particle data-flow) used with restraint so data stays readable.
- Typography: one display + one UI face + one mono face for code; strict scale. Dense but calm layouts: clear hierarchy, consistent grid, no clutter, no generic template look.
- Motion: purposeful, eased, interruptible, 60 fps; reduce-motion setting honoured; live data animates only what changed.
- Components: command palette (keyboard-first), global search, saved views, resizable panels/tabs, empty/loading/error/offline states designed for every screen, skeletons instead of spinners.
- Accessibility: WCAG AA contrast, keyboard navigation, screen-reader labels, colour never the only signal (trust marks also use shape/text).
- Quality gate: golden-image tests per screen, performance budget (§12), and a visual review pass before each milestone is called done.

## 7b. Calendar day view
- Calendar heat-map (shade by activity/tokens/errors, switchable); pick any date -> full-day timeline 00:00-24:00 in local time (DST/timezone correct) with every actor/component: requests (input/process/output), actor tree + subagents, reasoning where stored, tools + background tasks, code/git changes, rule violations, security events, cost (tokens, savings, spend).
- Day totals header (requests, tokens, files changed, errors, blocks); filters by actor/project/type; prev/next day; export day report.
- Events indexed by local date; per-day rollup summaries maintained incrementally so heavy days open fast.
- Hive mirror holds recent days; older days fetched from the core on demand then cached; core offline + day not cached -> explicit "not available" message.
- Gaps shown as "no data captured" (core down, hook off), never as an empty/quiet day. Retention deletes whole days; calendar marks them "removed", not empty.

## 8. Agent connection (adapter profiles, no hardcoded agents)
Each agent is described by an adapter profile (TOML/JSON data file), not code: where its config lives (detection globs), config file format and the keys to edit, how to register an MCP server, which hook/event types it supports and their payload mapping to the Transcendence event model, where its transcripts/logs are and their format mapping, how to detect it running (process/port). Core ships a generic adapter engine + a profile schema; profiles are added/updated without recompiling, including private ones.
`transcendence connect`: scan for any installed profile's detection globs/processes/ports, list what is found, and per agent (opt-in, never silent) back up its config, register the MCP server and hooks per the profile, import its transcripts incl. past sessions, send a test event. `transcendence disconnect` restores backups. Unknown agent with no profile: generic event API + `transcendence run -- <cmd>` wrapper, or write a profile.
v1 delivers one concrete profile (for the agent you use today) to prove the engine; the config formats must be verified against that agent's current docs before the profile is written.
Hooks: async, hard timeout, fail open. Local models via an optional local proxy profile. No default proxy for hosted models.

## 8b. Storage: SQLite core + Hive dashboard mirror
- Source of truth = Rust core SQLite (relational graph, edges, history, events; needs queries/indexes/recursive traversal). Hive cannot be used from Rust and is key-value/in-memory, unsuitable for the full graph or event log.
- Dashboard offline mirror = Hive (prefer the maintained community fork hive_ce; verify before locking in): recent events, last graph snapshots/summaries, token ledger aggregates, settings, UI state, persisted to disk.
- Sync: WebSocket push + catch-up by event sequence number after any gap; mirror is bounded (size/age limits, configurable); full history stays in SQLite.
- Offline behaviour: if the core is unreachable the dashboard keeps showing the mirror with a "core offline, last synced <time>" banner; nothing is invented for the gap. Internet is not required by any component (all local).

## 9. Security and privacy of Transcendence itself
- Localhost API: random per-install auth token, strict Origin/Host checks (anti DNS-rebinding/CSRF), no wildcard CORS.
- Redact secrets/card numbers before storage; per-project off switch; retention + size limits; one-command delete-all; schema migrations.
- Visibility limit: only what hooks/logs/calls expose.

## 10. Packaging
Single binary per platform (macOS first; Linux/Windows planned), install/update/uninstall, versioned schema, docs + examples, plugin SDK, licence files (Apache-2.0 core). Check name availability/trademark for "Transcendence" before public release. No update pings.

## 11. Benchmark harness (build early)
Same real tasks on real repos with/without Transcendence; log tokens, time, tool calls, edit correctness; local results only. Decides whether later milestones proceed.

## 12. Targets (proposed, to validate)
- Median tokens per code-understanding task: ≥40% lower than grep/read baseline.
- `context` returns relevant symbols in top 5 for ≥80% of benchmark tasks.
- Initial index 100k files < 2 min; incremental update < 1 s per saved file.
- Hook overhead < 50 ms median, 0 agent failures from Transcendence outages.
- Dashboard 60 fps with 10k visible nodes.

## 13. Milestones (build order)
M1 core engine: analyzers (Python, TS/JS, Java, Go, Rust, Kotlin, Dart first), store, incremental index, query tools, CLI.
M2 benchmark harness + accuracy tests; go/no-go on token savings.
M3 event log + hook intake + Claude Code connect + live feed + MCP server.
M4 Flutter dashboard: radar map, actor tree, Running now, Reasoning, token ledger.
M5 rules/drift + git hook + waste detection + budgets.
M6 related-item panels group by group.
M7 security views, time travel, doc generation (DFD/FRD/SRS), exports.
M8 remaining languages, plugin SDK, packaging, public release.

## 14. Decisions log (2026-12-12)
Name Transcendence; all languages; open-core; Rust core + Flutter dashboard; engine is Transcendence itself because the original GraphWright source is missing (broken symlink to ~/Desktop/GraphWright); agent support is profile-driven (one profile in v1); no vendor, language or path is hardcoded.

## 15. Status (2026-12-15)
M1–M8 built and tested (18 languages, plugin SDK api 1, packaging scripts, benchmark: hit@5 12/12 on the replica repo). Renamed from CodeRadar to Transcendence on 2026-12-15 (an older `.coderadar` folder is still read). Open before public release: the real web bundle run offline from the core, a USPTO and domain check for the name, and `connect --apply` on a real agent.

### 15.1 Added 2026-12-15
- Prompt-grouped, latest-first Live/Day/Requests/Agents/Reasoning (events API: `order=desc`, `has_text=1`).
- Network log: table `network` (kind http, ws, hook; headers and bodies as sent, cut at 200,000 characters), `GET /api/day/{d}/network`, `GET /api/network/{id}`, dashboard screen "Network". Reads of the log itself are not recorded. Stored unmasked by the owner's decision.
- PostgreSQL copy (`crates/core/src/pg.rs`): all event tables plus table `mirror` (every GET answer, keyed by path and query without the token); SQLite remains primary; nothing is deleted from PostgreSQL by retention.
- Open: no size cap on the network log; thinking text is absent for most reasoning blocks because the agent stores none.
- Index schema 3: symbols and files keep the comments above them; `context` also matches comment words (with prefix stemming), file-name stems, and shows at most three symbols of a file before others.
