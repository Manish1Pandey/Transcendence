# Transcendence plugin SDK (api 1)

A plugin is a folder with a `plugin.toml`. It can add:

| It adds | How | Shown in |
|---|---|---|
| a **check** | a program that lists violations | `transcendence check`, the Rules screen, the git hook |
| a **panel** | a program that prints a table | the Plugins screen |
| **language packs** | `*.toml` files (node-kind tables for a grammar the program already contains) | `transcendence analyze` |
| **agent profiles** | `*.toml` files (how to read another agent's hooks and transcripts) | `connect`, `import`, `hook` |

There is no library to link and no language to use: a check or panel is any program that reads one
JSON request on stdin and prints one JSON answer. Shell, Python, Node, Go and Rust all work.

## Start

    transcendence plugin new my-check --kind check     # or --kind panel; creates ~/.transcendence/plugins/my-check
    transcendence plugin validate ~/.transcendence/plugins/my-check
    transcendence plugin enable my-check               # after you have read it
    transcendence plugin list

`validate` checks the manifest, then runs every command once on a sample request and checks the shape of
each answer. `disable` turns a plugin off; `plugin run <name> <id>` runs one command and prints its answer.

## Where plugins live

1. `$TRANSCENDENCE_PLUGINS/*` (private: a folder outside any repository; use it for plugins you do not publish)
2. `~/.transcendence/plugins/*`
3. `<project>/.transcendence/plugins/*`

Two plugins with one name: the first found wins and the second is listed as invalid. Plugins in a project
folder can add checks and panels, never packs or profiles, so cloning a repository cannot change how the
program reads your code or your agents.

## Trust: nothing runs until you enable it

Checks and panels are programs, and they run with your rights. There is no sandbox, and Transcendence cannot
stop a plugin from reading files or using the network. So:

- A plugin is **disabled** until you run `transcendence plugin enable <name>`. That records a hash of every
  file in its folder in `~/.transcendence/plugins.toml` (a file the plugins cannot be enabled from).
- If any file in the folder changes, the plugin shows as **changed** and stops running until you enable it again.
- It runs with an empty environment except `PATH` and `HOME`, plus `TRANSCENDENCE_PLUGIN_API`, `TRANSCENDENCE_ROOT`
  and `TRANSCENDENCE_PLUGIN_DIR`; your tokens and other variables are not passed on. The working directory is
  the plugin's folder.
- It is stopped after 10 seconds (`TRANSCENDENCE_PLUGIN_TIMEOUT_SECS` changes that) and its output is limited to 1 MiB.
- The request holds file names, languages and line counts, never file contents, event text or secrets.

## plugin.toml

    name = "stale-backups"          # a-z 0-9 - _ ; at most 48 characters
    version = "1.0.0"
    api = 1                         # the protocol below; a plugin for another api is listed but never run
    description = "Flags backup files"

    [[check]]
    id = "no-backups"               # unique in the plugin
    run = ["sh", "check.sh"]        # program and arguments; a path with / is relative to the plugin folder
    severity = "warn"               # warn (default) or error; error makes `transcendence check` fail
    message = "backup files do not belong here"

    [[panel]]
    id = "languages"
    title = "Languages"
    run = ["sh", "panel.sh"]

    packs = "packs"                 # optional: folder of language packs
    profiles = "profiles"           # optional: folder of agent profiles

## The request (stdin)

    {"api": 1, "kind": "check", "id": "no-backups", "root": "/path/to/project",
     "index_db": "/path/to/project/.transcendence/index.db",
     "files": [{"path": "src/a.py", "lang": "python", "lines": 120}, ...]}

`files` lists the indexed files (up to 20000, empty when the project has not been analysed). `index_db` is
the SQLite code index; open it read-only if you need symbols and calls (tables `files`, `symbols`, `edges`, `imports`).
Read the source files themselves from `root` if you need their contents.

## The answer (stdout)

A check:

    {"violations": [{"file": "src/a.py", "line": 12, "detail": "what is wrong"}]}

`file` and `detail` are required text, `line` is an optional whole number. Up to 1000 are kept. Each is
reported under the rule id `plugin:<name>:<id>`.

A panel:

    {"columns": ["Language", "Files"], "rows": [["python", 12], ["rust", 3]], "note": "optional line under the table"}

Every row needs one cell per column; cells are shown as text. The first 500 rows are shown.

Exit with status 0. Any other exit, a time-out, output that is not JSON or does not match the shape above is
reported in full (a failing check counts as a broken rule, which makes `transcendence check` fail) and never hidden.

## Language packs and profiles

A pack is a `*.toml` like the files in the program's `packs/` folder. It can describe a new file extension for a
grammar the program already contains (for example `.mjs` for JavaScript); it cannot add a new grammar, because
grammars are compiled in. A profile is a `*.toml` like `profiles/claude-code.toml`. A pack or profile with the
name of a built-in one replaces it, and your own `--packs` folder and `~/.transcendence/profiles` win over plugins.

Built-in grammars (the `grammar` key): python, typescript, tsx, javascript, java, go, rust, kotlin, dart, c, cpp,
csharp, ruby, php, swift, scala, bash, lua. Each `[[defs]]` entry has `kind` (the grammar's node kind) and `as`
(function, method, class, interface, module). Two optional keys: `follow = "declarator"` reaches the name by
following that field (C and C++ functions), and `requires = "body"` counts the node only when that field is present
(a struct with a body, not a mention of one).

## Compatibility

`api = 1` is this document. A change that breaks it will be api 2, and a program that speaks api 2 will list
api 1 plugins as invalid rather than run them in a way they do not expect.
