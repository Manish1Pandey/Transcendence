mod analyze;
mod agents;
mod waste;
mod budget;
mod docs;
mod plugins;
mod background;
mod bench;
mod connect;
mod events;
mod code;
mod compare;
mod cost;
mod environment;
mod tools;
mod githook;
mod hooks;
mod health;
mod history;
mod ingest;
mod profile;
mod security;
mod serve;
mod lang;
mod mcp;
mod network;
mod pg;
mod query;
mod radar;
mod rules;
mod store;

use anyhow::Result;
use clap::{Parser, Subcommand};
use std::path::PathBuf;

#[derive(Parser)]
#[command(name = "transcendence", version, about = "Local code intelligence engine")]
struct Cli {
    /// Project root (default: current dir)
    #[arg(long, global = true, default_value = ".")]
    root: PathBuf,
    /// Index database (default: <root>/.transcendence/index.db)
    #[arg(long, global = true)]
    db: Option<PathBuf>,
    /// Extra language-pack directory
    #[arg(long, global = true, env = "TRANSCENDENCE_PACKS")]
    packs: Option<PathBuf>,
    /// Event log database (default: ~/.transcendence/events.db)
    #[arg(long, global = true)]
    events_db: Option<PathBuf>,
    /// Output JSON
    #[arg(long, global = true)]
    json: bool,
    /// Token budget for text output
    #[arg(long, global = true, default_value_t = 1500)]
    budget: usize,
    #[command(subcommand)]
    cmd: Cmd,
}

#[derive(Subcommand)]
enum Cmd {
    /// Index (or incrementally refresh) the project
    Analyze,
    /// Index health
    Stats,
    /// Relevant code for a task
    Context { task: String, #[arg(long, default_value_t = 12)] limit: usize },
    /// Source of one symbol (name or file:name)
    Source { symbol: String },
    Explain { symbol: String },
    Calls { symbol: String },
    Impact { symbol: String, #[arg(long, default_value_t = 4)] depth: usize, /// Include ambiguous (?) links
        #[arg(long)] all: bool },
    Path { from: String, to: String, #[arg(long)] all: bool },
    Deps { file: String },
    /// Check the code against .transcendence/rules.toml (exit 1 if an error-level rule is broken)
    Check,
    /// Serve the tools over MCP (stdio)
    Mcp { /// Re-index at most this often (seconds) before a tool call; 0 = never
        #[arg(long, default_value_t = 5)] refresh_secs: u64 },
    /// Run a benchmark task file (see bench/*.toml)
    Bench { tasks: PathBuf },
    /// Agent hook entry point (reads the hook payload on stdin; observer only, never blocks)
    Hook { #[arg(long)] profile: String, event: String },
    /// Import past sessions from an agent's transcripts
    Import { #[arg(long)] profile: String, /// Only records newer than this local date (YYYY-MM-DD)
        #[arg(long)] since: Option<String> },
    /// Events of one local day
    Events { day: String, #[arg(long)] session: Option<String>, #[arg(long)] kind: Option<String>, #[arg(long, default_value_t = 200)] limit: i64 },
    /// Rollup for one local day
    Day { day: String },
    /// Every actor (user, agent, each subagent) of one day, busiest first
    Actors { day: String, #[arg(long, default_value_t = 100)] limit: i64 },
    /// Activity per day
    Calendar,
    /// Tool calls started but not finished
    Running { /// Mark calls older than this as stale
        #[arg(long, default_value_t = 600)] stale_secs: i64 },
    /// Check the agent profile's hook field names against what hooks actually received
    Doctor,
    /// Delete whole days older than N days from the event log (dry run unless --apply)
    Prune { #[arg(long)] older_than_days: i64, #[arg(long)] apply: bool },
    /// List adapter profiles and whether the agent is detected here
    Profiles,
    /// Add event hooks to an agent's config (dry run unless --apply)
    Connect { profile: String, #[arg(long)] apply: bool },
    /// Remove Transcendence hooks from an agent's config (dry run unless --apply)
    Disconnect { profile: String, #[arg(long)] apply: bool },
    /// Add a git pre-commit hook that runs `check` and blocks the commit on broken error rules (dry run unless --apply)
    GitHook { #[arg(long)] apply: bool },
    /// Remove the pre-commit hook Transcendence wrote (dry run unless --apply)
    GitUnhook { #[arg(long)] apply: bool },
    /// Serve the local API for the dashboard (loopback only, token required)
    Serve {
        #[arg(long, default_value_t = 7878)] port: u16,
        /// Serve the web dashboard from this directory instead of the copy inside the binary
        #[arg(long)] web: Option<PathBuf>,
    },
    /// Print the web dashboard's address, with the access token in the part of the URL that is never sent to a server
    Url { #[arg(long, default_value_t = 7878)] port: u16 },
    /// Print the version, the data schema versions and whether this build includes the web dashboard
    About,
    /// Plugins: list, create, validate, enable, disable, run (see docs/PLUGIN_SDK.md)
    Plugin {
        #[command(subcommand)]
        cmd: PluginCmd,
    },
    /// Generate a document: srs, frd, dfd (from the code index) or day (a report of one day of agent activity)
    Docs {
        kind: String,
        /// The day for `day` (YYYY-MM-DD)
        #[arg(long)] day: Option<String>,
        /// md (default), html, svg (dfd only) or json
        #[arg(long, default_value = "md")] format: String,
        /// Write to this file instead of printing
        #[arg(long)] out: Option<PathBuf>,
    },
    /// Print tree-sitter node kinds of a file (for writing language packs)
    Dump { file: PathBuf },
}

#[derive(clap::Subcommand)]
enum PluginCmd {
    /// Plugins found, and whether each is enabled
    List,
    /// Create a plugin folder to start from
    New { name: String, #[arg(long, default_value = "check")] kind: String, /// Where to create it (default: ~/.transcendence/plugins)
        #[arg(long)] dir: Option<PathBuf> },
    /// Check a plugin folder: its manifest, then run each command once and check the shape of the answer
    Validate { dir: PathBuf },
    /// Allow a plugin to run, pinned to what is in its folder now
    Enable { name: String },
    /// Stop a plugin from running
    Disable { name: String },
    /// Run one check or panel of an enabled plugin and print the answer
    Run { name: String, id: String },
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    if let Some(res) = event_cmds(&cli) {
        return res;
    }
    let root = cli.root.canonicalize()?;
    let db = cli.db.clone().unwrap_or_else(|| crate::profile::project_dir(&root).join("index.db"));
    let reg = lang::Registry::load(cli.packs.as_deref())?;
    let mut conn = store::open(&db)?;
    let out = match &cli.cmd {
        Cmd::Analyze => {
            let s = analyze::run(&mut conn, &reg, &analyze::IndexCfg::load(&root)?, &root)?;
            serde_json::json!({"scanned": s.scanned, "parsed": s.parsed, "unchanged": s.skipped})
        }
        Cmd::Stats => query::stats(&conn)?,
        Cmd::Context { task, limit } => query::context(&conn, task, *limit, &query::Ranking::load(&root)?)?,
        Cmd::Source { symbol } => query::source(&conn, &root, symbol)?,
        Cmd::Explain { symbol } => query::explain(&conn, symbol)?,
        Cmd::Calls { symbol } => query::calls(&conn, symbol)?,
        Cmd::Impact { symbol, depth, all } => query::impact(&conn, symbol, *depth, *all)?,
        Cmd::Path { from, to, all } => query::path(&conn, from, to, *all)?,
        Cmd::Deps { file } => query::deps(&conn, file)?,
        Cmd::Check => {
            let v = rules::check(&conn, &root)?;
            print(&cli, v.clone())?;
            if rules::blocks(&v) { std::process::exit(1); }
            return Ok(());
        }
        Cmd::Mcp { refresh_secs } => {
            mcp::serve(&mut conn, &reg, &analyze::IndexCfg::load(&root)?, &query::Ranking::load(&root)?, &root, *refresh_secs)?;
            return Ok(());
        }
        Cmd::Hook { .. } | Cmd::Import { .. } | Cmd::Events { .. } | Cmd::Day { .. } | Cmd::Actors { .. } | Cmd::Calendar | Cmd::Running { .. } | Cmd::Doctor | Cmd::Prune { .. } | Cmd::Profiles | Cmd::Connect { .. } | Cmd::Disconnect { .. } | Cmd::GitHook { .. } | Cmd::GitUnhook { .. } | Cmd::Url { .. } | Cmd::About | Cmd::Plugin { .. } => unreachable!(),
        Cmd::Serve { port, web } => {
            let edb = cli.events_db.clone().unwrap_or_else(|| profile::home_dir().join("events.db"));
            let rk = query::Ranking::load(&root)?;
            tokio::runtime::Builder::new_multi_thread().enable_all().build()?.block_on(serve::run(*port, edb, db.clone(), root.clone(), rk, web.clone()))?;
            return Ok(());
        }
        Cmd::Docs { kind, day, format, out } => {
            let edb = cli.events_db.clone().unwrap_or_else(|| profile::home_dir().join("events.db"));
            let d = docs::make(Some(&conn), &events::open(&edb)?, &root, kind, day.as_deref())?;
            let body = match format.as_str() {
                "md" => d.markdown.clone(),
                "html" => docs::html(&d),
                "json" => serde_json::to_string_pretty(&docs::to_json(&d))?,
                "svg" => d.svg.clone().ok_or_else(|| anyhow::anyhow!("only the dfd has a drawing"))?,
                f => anyhow::bail!("unknown format '{f}': use md, html, svg or json"),
            };
            match out { Some(p) => { std::fs::write(p, body)?; } None => print!("{body}") }
            return Ok(());
        }
        Cmd::Bench { tasks } => bench::run(&conn, &root, tasks, &query::Ranking::load(&root)?)?,
        Cmd::Dump { file } => {
            let ext = file.extension().and_then(|e| e.to_str()).unwrap_or("");
            let l = reg.for_ext(ext).ok_or_else(|| anyhow::anyhow!("no language pack for .{ext}"))?;
            print!("{}", analyze::dump(l, &std::fs::read_to_string(file)?)?);
            return Ok(());
        }
    };
    if cli.json { println!("{}", serde_json::to_string_pretty(&out)?); } else { print!("{}", query::render(&out, cli.budget)); }
    Ok(())
}

fn print(cli: &Cli, v: serde_json::Value) -> Result<()> {
    if cli.json { println!("{}", serde_json::to_string_pretty(&v)?); } else { print!("{}", query::render(&v, cli.budget)); }
    Ok(())
}

/// Commands that use the event log / agent profiles, not the code index.
fn event_cmds(cli: &Cli) -> Option<Result<()>> {
    let edb = cli.events_db.clone().unwrap_or_else(|| profile::home_dir().join("events.db"));
    let now = || std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as i64).unwrap_or(0);
    Some(match &cli.cmd {
        Cmd::Hook { profile: pn, event } => {
            // Fail open: any error is swallowed, nothing is printed, exit code is always 0.
            let _ = (|| -> Result<()> {
                let mut s = String::new();
                std::io::Read::read_to_string(&mut std::io::stdin(), &mut s)?;
                let payload: serde_json::Value = serde_json::from_str(&s)?;
                let (conn, red, prof) = (events::open(&edb)?, events::Redactor::load(Some(&profile::home_dir()))?, profile::get(pn)?);
                // Budget guard: decided before the call is recorded, so a call blocked now does not count against the limit.
                let out = match &prof.guard {
                    Some(g) if g.event == *event => {
                        let sess = ingest::get_s(&payload, &prof.payload.session);
                        let root = { let c = ingest::get_s(&payload, &prof.payload.cwd); if c.is_empty() { cli.root.clone() } else { std::path::PathBuf::from(c) } };
                        budget::guard(&conn, &red, &prof, &root, &sess, now()).unwrap_or(None)
                    }
                    _ => None,
                };
                let t0 = std::time::Instant::now();
                let r = ingest::hook(&conn, &red, &prof, event, &payload);
                let _ = network::record(&conn, &red, &network::Rec { kind: "hook", method: event.clone(), path: format!("{}: {}", pn, ingest::get_s(&payload, &prof.payload.tool)),
                    ms: t0.elapsed().as_millis() as i64, req_bytes: s.len() as i64, req_body: s.clone(), resp_body: out.clone().unwrap_or_default(),
                    resp_bytes: out.as_ref().map(|o| o.len() as i64).unwrap_or(0), status: Some(if out.is_some() { 403 } else { 200 }),
                    note: if out.is_some() { "guard blocked this call".into() } else { "recorded".into() }, ..Default::default() }, now());
                if let Some(o) = out { println!("{o}"); }
                r
            })();
            Ok(())
        }
        Cmd::Import { profile: pn, since } => (|| {
            let since_ms = match since {
                Some(d) => chrono::NaiveDate::parse_from_str(d, "%Y-%m-%d")?.and_hms_opt(0, 0, 0).unwrap().and_local_timezone(chrono::Local).single().map(|t| t.timestamp_millis()).unwrap_or(0),
                None => 0,
            };
            let s = ingest::import(&events::open(&edb)?, &events::Redactor::load(Some(&profile::home_dir()))?, &profile::get(pn)?, since_ms)?;
            print(cli, serde_json::json!({"files": s.files, "events": s.events}))
        })(),
        Cmd::Events { day, session, kind, limit } => (|| print(cli, events::list(&events::open(&edb)?, day, &events::ListFilter { session: session.as_deref(), kind: kind.as_deref(), limit: *limit, ..Default::default() })?))(),
        Cmd::Day { day } => (|| print(cli, events::day_summary(&events::open(&edb)?, day)?))(),
        Cmd::Actors { day, limit } => (|| print(cli, events::actors(&events::open(&edb)?, day, *limit)?))(),
        Cmd::Calendar => (|| print(cli, events::calendar(&events::open(&edb)?)?))(),
        Cmd::Running { stale_secs } => (|| print(cli, events::running(&events::open(&edb)?, now(), stale_secs * 1000)?))(),
        Cmd::Doctor => (|| print(cli, events::doctor(&events::open(&edb)?)?))(),
        Cmd::Prune { older_than_days, apply } => (|| {
            let cutoff = (chrono::Local::now() - chrono::Duration::days(*older_than_days)).format("%Y-%m-%d").to_string();
            print(cli, events::prune(&events::open(&edb)?, &cutoff, *apply)?)
        })(),
        Cmd::Url { port } => (|| { println!("http://127.0.0.1:{port}/#token={}", serve::token()?); Ok(()) })(),
        Cmd::About => (|| {
            let v = serde_json::json!({"version": env!("CARGO_PKG_VERSION"), "license": env!("CARGO_PKG_LICENSE"), "index_schema": store::SCHEMA, "web_dashboard_included": serve::has_embedded_web()});
            if cli.json { println!("{}", serde_json::to_string_pretty(&v)?); } else { println!("transcendence {} ({}), index schema {}, web dashboard {}", env!("CARGO_PKG_VERSION"), env!("CARGO_PKG_LICENSE"), store::SCHEMA, if serve::has_embedded_web() { "included" } else { "not included" }); }
            Ok(())
        })(),
        Cmd::Plugin { cmd } => (|| {
            let root = cli.root.canonicalize().unwrap_or_else(|_| cli.root.clone());
            match cmd {
                PluginCmd::List => print(cli, plugins::list(&root)),
                PluginCmd::New { name, kind, dir } => { print!("{}", plugins::scaffold(&dir.clone().unwrap_or_else(|| profile::home_dir().join("plugins")), name, kind)?); Ok(()) }
                PluginCmd::Validate { dir } => { let v = plugins::validate(dir, &root)?; let ok = v["ok"] == true; print(cli, v)?; if !ok { std::process::exit(1); } Ok(()) }
                PluginCmd::Enable { name } => { print!("{}", plugins::enable(&root, name)?); Ok(()) }
                PluginCmd::Disable { name } => { print!("{}", plugins::disable(name)?); Ok(()) }
                PluginCmd::Run { name, id } => {
                    let ixp = crate::profile::project_dir(&root).join("index.db");
                    let ix = if ixp.is_file() { rusqlite::Connection::open_with_flags(&ixp, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY).ok() } else { None };
                    print(cli, plugins::run_one(ix.as_ref(), &root, name, id)?)
                }
            }
        })(),
        Cmd::Profiles => (|| {
            let items: Vec<_> = profile::all()?.iter().map(|p| serde_json::json!({"profile": p.name, "detected": connect::detect(p).iter().all(|d| d.1), "paths": connect::detect(p).iter().map(|d| format!("{}={}", d.0, d.1)).collect::<Vec<_>>()})).collect();
            print(cli, serde_json::json!({"items": items}))
        })(),
        Cmd::Connect { profile: pn, apply } => (|| { print!("{}", connect::connect(&profile::get(pn)?, *apply)?); Ok(()) })(),
        Cmd::Disconnect { profile: pn, apply } => (|| { print!("{}", connect::disconnect(&profile::get(pn)?, *apply)?); Ok(()) })(),
        Cmd::GitHook { apply } => (|| { print!("{}", githook::install(&cli.root.canonicalize()?, *apply)?); Ok(()) })(),
        Cmd::GitUnhook { apply } => (|| { print!("{}", githook::uninstall(&cli.root.canonicalize()?, *apply)?); Ok(()) })(),
        _ => return None,
    })
}
