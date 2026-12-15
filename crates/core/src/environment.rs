//! Environment: which toolchains the project uses and the agents ran, and whether the files that configure the agent
//! changed. Toolchains come from data (`config/environment.toml`), never from code. A config change is detected by
//! comparing a content hash with the last one stored, so it is dated when Transcendence noticed it, not when it happened;
//! an agent's own edit to such a file is dated exactly, from the log.
use crate::events::rows;
use crate::profile;
use crate::radar;
use anyhow::Result;
use rusqlite::Connection;
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap};
use std::path::Path;
use std::time::Duration;

const MAX_EDITS: usize = 100;
const MAX_OTHER: usize = 15;

#[derive(Deserialize, Clone)]
struct Toolchain {
    name: String,
    #[serde(default)]
    manifests: Vec<String>,
    #[serde(default)]
    commands: Vec<String>,
    #[serde(default)]
    version: Vec<String>,
    #[serde(default)]
    always: bool,
}

#[derive(Deserialize)]
struct Env {
    #[serde(default)]
    shell_tools: Vec<String>,
    #[serde(default)]
    toolchain: Vec<Toolchain>,
}

fn load(root: &Path) -> Result<Env> {
    let mut env: Env = toml::from_str(include_str!("../config/environment.toml"))?;
    let user = crate::profile::project_dir(root).join("environment.toml");
    if let Ok(text) = std::fs::read_to_string(&user) {
        let extra: Env = toml::from_str(&text).map_err(|e| anyhow::anyhow!("{} is not valid: {e}", user.display()))?;
        if !extra.shell_tools.is_empty() { env.shell_tools = extra.shell_tools; }
        for t in extra.toolchain { env.toolchain.retain(|x| x.name != t.name); env.toolchain.push(t); }
    }
    Ok(env)
}

/// First line of what `argv` prints (stdout, else stderr), or why it could not run. Gives up after 3 seconds.
fn version_of(argv: &[String]) -> (Option<String>, Option<String>) {
    let Some((prog, args)) = argv.split_first() else { return (None, None) };
    let (prog, args) = (prog.clone(), args.to_vec());
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || { let _ = tx.send(std::process::Command::new(&prog).args(&args).stdin(std::process::Stdio::null()).output()); });
    match rx.recv_timeout(Duration::from_secs(3)) {
        Ok(Ok(o)) => {
            let text = String::from_utf8_lossy(if o.stdout.iter().any(|b| !b.is_ascii_whitespace()) { &o.stdout } else { &o.stderr }).to_string();
            match text.lines().map(str::trim).find(|l| !l.is_empty()) {
                Some(l) => (Some(l.chars().take(120).collect()), None),
                None => (None, Some("it printed nothing".into())),
            }
        }
        Ok(Err(e)) => (None, Some(format!("could not run: {e}"))),
        Err(_) => (None, Some("no answer within 3 seconds".into())),
    }
}

/// Program names a shell command line runs: the first word of each piece split on `&&`, `||`, `;`, `|`, newlines.
fn programs(cmd: &str) -> Vec<String> {
    let mut out = Vec::new();
    for piece in cmd.split(|c| c == ';' || c == '|' || c == '&' || c == '\n') {
        let word = piece.split_whitespace().find(|w| !w.contains('=') || w.starts_with('/') || w.starts_with('.'));
        if let Some(w) = word { out.push(w.trim_matches(|c| c == '"' || c == '\'').to_string()); }
    }
    out
}

fn name_of(program: &str) -> &str { program.rsplit('/').next().unwrap_or(program) }

pub fn overview(c: &Connection, root: &Path, to: &str, days: i64) -> Result<Value> {
    let days = days.clamp(1, 90);
    let end = chrono::NaiveDate::parse_from_str(to, "%Y-%m-%d").map_err(|_| anyhow::anyhow!("bad day: {to}"))?;
    let (f, t) = ((end - chrono::Duration::days(days - 1)).format("%Y-%m-%d").to_string(), end.format("%Y-%m-%d").to_string());
    let env = load(root)?;

    // Commands agents ran in a shell, counted per toolchain.
    let mut ran: HashMap<String, (i64, i64)> = HashMap::new(); // toolchain -> (runs, last_ms)
    let mut other: BTreeMap<String, i64> = BTreeMap::new();
    let mut shell_calls = 0i64;
    if !env.shell_tools.is_empty() {
        let marks = env.shell_tools.iter().map(|_| "?").collect::<Vec<_>>().join(",");
        let sql = format!("SELECT ts_ms, input FROM events WHERE kind='tool_call' AND day>=? AND day<=? AND name IN ({marks})");
        let mut params: Vec<Box<dyn rusqlite::ToSql>> = vec![Box::new(f.clone()), Box::new(t.clone())];
        for s in &env.shell_tools { params.push(Box::new(s.clone())); }
        let refs: Vec<&dyn rusqlite::ToSql> = params.iter().map(|b| b.as_ref()).collect();
        for r in rows(c, &sql, &refs)? {
            let ts = r["ts_ms"].as_i64().unwrap_or(0);
            let cmd = serde_json::from_str::<Value>(r["input"].as_str().unwrap_or("")).ok().and_then(|v| v.get("command").and_then(|x| x.as_str()).map(String::from));
            let Some(cmd) = cmd else { continue };
            shell_calls += 1;
            for p in programs(&cmd) {
                let n = name_of(&p).to_string();
                match env.toolchain.iter().find(|tc| tc.commands.iter().any(|x| name_of(x) == n)) {
                    Some(tc) => { let e = ran.entry(tc.name.clone()).or_default(); e.0 += 1; e.1 = e.1.max(ts); }
                    None => { *other.entry(n).or_default() += 1; }
                }
            }
        }
    }
    let mut other: Vec<(String, i64)> = other.into_iter().collect();
    other.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));

    let mut toolchains = Vec::new();
    for tc in &env.toolchain {
        let found: Vec<&String> = tc.manifests.iter().filter(|m| root.join(m).is_file()).collect();
        let (runs, last) = ran.get(&tc.name).copied().unwrap_or((0, 0));
        if found.is_empty() && runs == 0 && !tc.always { continue; }
        let (version, version_error) = if found.is_empty() && !tc.always { (None, None) } else { version_of(&tc.version) };
        toolchains.push(json!({"name": tc.name, "manifests": found, "version": version, "version_error": version_error,
            "runs": runs, "last_ms": if runs > 0 { json!(last) } else { Value::Null }, "in_project": !found.is_empty()}));
    }

    // Config files: watched by hash.
    let mut files: Vec<(String, &str)> = Vec::new();
    for p in profile::all()? {
        for u in &p.environment.user_files { files.push((profile::expand(u).display().to_string(), "user")); }
        for r in &p.environment.project_files { files.push((root.join(r).display().to_string(), "project")); }
    }
    files.sort(); files.dedup();
    let now = chrono::Utc::now().timestamp_millis();
    let mut cfg = Vec::new();
    for (path, scope) in &files {
        let meta = std::fs::metadata(path).ok().filter(|m| m.is_file());
        let (hash, bytes, modified) = match &meta {
            Some(m) => {
                let data = std::fs::read(path).unwrap_or_default();
                let mod_ms = m.modified().ok().and_then(|x| x.duration_since(std::time::UNIX_EPOCH).ok()).map(|d| d.as_millis() as i64);
                (Some(blake3::hash(&data).to_hex().to_string()), Some(m.len() as i64), mod_ms)
            }
            None => (None, None, None),
        };
        let snaps = rows(c, "SELECT hash, bytes, seen_ms FROM config_snapshots WHERE path=?1 ORDER BY id", &[path])?;
        let last_hash = snaps.last().and_then(|s| s["hash"].as_str()).map(String::from);
        if let (Some(h), true) = (&hash, last_hash.as_deref() != hash.as_deref()) {
            c.execute("INSERT INTO config_snapshots(path,hash,bytes,seen_ms) VALUES(?1,?2,?3,?4)", rusqlite::params![path, h, bytes, now])?;
        }
        let snaps = rows(c, "SELECT hash, bytes, seen_ms FROM config_snapshots WHERE path=?1 ORDER BY id", &[path])?;
        let history: Vec<Value> = snaps.iter().skip(1).rev().take(10).map(|s| json!({"seen_ms": s["seen_ms"], "bytes": s["bytes"]})).collect();
        cfg.push(json!({"path": path, "scope": scope, "exists": meta.is_some(), "bytes": bytes, "modified_ms": modified,
            "watching_since_ms": snaps.first().map(|s| s["seen_ms"].clone()), "changes": snaps.len().saturating_sub(1), "history": history,
            "removed_since_watched": meta.is_none() && !snaps.is_empty()}));
    }

    // Agent edits to those files, dated exactly.
    let rc = radar::cfg(root)?;
    let watched: HashMap<&String, ()> = files.iter().map(|(p, _)| (p, ())).collect();
    let mut edits = Vec::new();
    let mut edits_total = 0i64;
    for r in rows(c, "SELECT e.id, e.ts_ms, e.day, e.session, e.actor, e.name, e.input,
            (SELECT p.id FROM events p WHERE p.kind='prompt' AND p.session=e.session AND (p.ts_ms<e.ts_ms OR (p.ts_ms=e.ts_ms AND p.id<=e.id)) ORDER BY p.ts_ms DESC, p.id DESC LIMIT 1) request_id,
            (SELECT p.day FROM events p WHERE p.kind='prompt' AND p.session=e.session AND (p.ts_ms<e.ts_ms OR (p.ts_ms=e.ts_ms AND p.id<=e.id)) ORDER BY p.ts_ms DESC, p.id DESC LIMIT 1) request_day
        FROM events e WHERE e.kind='tool_call' AND e.day>=?1 AND e.day<=?2 ORDER BY e.ts_ms DESC, e.id DESC", &[&f, &t])? {
        let name = r["name"].as_str().unwrap_or("");
        if !rc.write_tools.iter().any(|w| w == name) { continue; }
        for p in radar::file_paths(r["input"].as_str().unwrap_or("")) {
            if !watched.contains_key(&p) { continue; }
            edits_total += 1;
            if edits.len() < MAX_EDITS {
                edits.push(json!({"ts_ms": r["ts_ms"], "day": r["day"], "path": p, "tool": name, "actor": r["actor"], "session": r["session"], "request_id": r["request_id"], "request_day": r["request_day"]}));
            }
        }
    }

    Ok(json!({
        "from": f, "to": t, "days": days,
        "toolchains": toolchains, "shell_calls": shell_calls,
        "other_commands": other.iter().take(MAX_OTHER).map(|(n, k)| json!({"name": n, "runs": k})).collect::<Vec<_>>(), "other_total": other.len(),
        "config": cfg, "edits": edits, "edits_total": edits_total,
        "not_available": [
            "when a config file changed outside an agent: Transcendence only sees that its content differs from the last time it looked",
            "what changed inside a config file: only its size and hash are kept, never its content",
        ],
    }))
}
