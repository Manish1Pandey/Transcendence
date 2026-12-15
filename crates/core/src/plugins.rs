//! Plugins: a folder with a `plugin.toml` that adds rule checks, dashboard tables, language packs or agent profiles.
//! Checks and panels are programs that read one JSON request on stdin and print one JSON answer. A plugin runs only
//! after you pin it with `transcendence plugin enable`, which records a hash of every file in its folder: change one file
//! and the plugin is disabled again until you enable it anew. Plugins are not sandboxed: an enabled plugin runs with
//! your rights, so enable only what you have read. The protocol is documented in docs/PLUGIN_SDK.md.
use crate::profile::home_dir;
use anyhow::{anyhow, bail, Result};
use rusqlite::Connection;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

/// The protocol version a plugin declares in `api`. A plugin for another version is listed but never run.
pub const API: i64 = 1;
const TIMEOUT_SECS: u64 = 10;
/// 10 seconds; `TRANSCENDENCE_PLUGIN_TIMEOUT_SECS` can lower or raise it.
fn timeout() -> Duration { Duration::from_secs(std::env::var("TRANSCENDENCE_PLUGIN_TIMEOUT_SECS").ok().and_then(|v| v.parse().ok()).unwrap_or(TIMEOUT_SECS)) }
const MAX_OUT: u64 = 1024 * 1024;
const MAX_ROWS: usize = 500;
const MAX_VIOLATIONS: usize = 1000;
const MAX_FILES: i64 = 20000;

#[derive(Deserialize, Clone)]
pub struct Manifest {
    pub name: String,
    pub version: String,
    pub api: i64,
    pub description: Option<String>,
    /// Folder of language packs (`*.toml`), relative to the plugin. Only compiled-in grammars can be used.
    pub packs: Option<String>,
    /// Folder of agent profiles (`*.toml`), relative to the plugin.
    pub profiles: Option<String>,
    #[serde(default)]
    pub check: Vec<Check>,
    #[serde(default)]
    pub panel: Vec<Panel>,
}

#[derive(Deserialize, Clone)]
pub struct Check {
    pub id: String,
    pub run: Vec<String>,
    /// error (blocks `transcendence check`) or warn (default).
    pub severity: Option<String>,
    pub message: Option<String>,
}

#[derive(Deserialize, Clone)]
pub struct Panel {
    pub id: String,
    pub title: String,
    pub run: Vec<String>,
}

#[derive(Serialize, Deserialize, Default)]
struct Trust {
    #[serde(default)]
    enabled: Vec<Enabled>,
}

#[derive(Serialize, Deserialize, Clone)]
struct Enabled {
    name: String,
    hash: String,
    path: String,
}

pub struct Found {
    pub dir: PathBuf,
    /// user (~/.transcendence/plugins), private ($TRANSCENDENCE_PLUGINS) or project (<root>/.transcendence/plugins)
    pub scope: &'static str,
    pub manifest: std::result::Result<Manifest, String>,
}

fn trust_path() -> PathBuf { home_dir().join("plugins.toml") }

fn trust() -> Trust {
    std::fs::read_to_string(trust_path()).ok().and_then(|s| toml::from_str(&s).ok()).unwrap_or_default()
}

fn save_trust(t: &Trust) -> Result<()> {
    std::fs::create_dir_all(home_dir())?;
    std::fs::write(trust_path(), toml::to_string_pretty(t)?)?;
    Ok(())
}

fn valid_name(n: &str) -> bool { !n.is_empty() && n.len() <= 48 && n.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-' || c == '_') }

/// A hash of every file in the folder (names and contents), so any change is noticed.
pub fn dir_hash(dir: &Path) -> String {
    fn walk(d: &Path, base: &Path, out: &mut Vec<PathBuf>) {
        let Ok(rd) = std::fs::read_dir(d) else { return };
        for e in rd.flatten() {
            let p = e.path();
            if p.file_name().and_then(|n| n.to_str()).map(|n| n == ".git").unwrap_or(false) { continue; }
            if p.is_dir() { walk(&p, base, out) } else if p.strip_prefix(base).is_ok() { out.push(p) }
        }
    }
    let mut files = vec![];
    walk(dir, dir, &mut files);
    files.sort();
    let mut h = blake3::Hasher::new();
    for f in files {
        h.update(f.strip_prefix(dir).unwrap_or(&f).to_string_lossy().as_bytes());
        h.update(&[0]);
        h.update(&std::fs::read(&f).unwrap_or_default());
        h.update(&[0]);
    }
    h.finalize().to_hex().to_string()
}

fn parse(dir: &Path) -> std::result::Result<Manifest, String> {
    let text = std::fs::read_to_string(dir.join("plugin.toml")).map_err(|e| format!("cannot read plugin.toml: {e}"))?;
    let m: Manifest = toml::from_str(&text).map_err(|e| format!("plugin.toml is not valid: {e}"))?;
    if !valid_name(&m.name) { return Err(format!("name '{}' must be 1 to 48 characters of a-z, 0-9, - or _", m.name)); }
    if m.api != API { return Err(format!("it was written for plugin api {}, this transcendence speaks {API}", m.api)); }
    let mut seen = std::collections::HashSet::new();
    for c in &m.check {
        if !valid_name(&c.id) || !seen.insert(format!("check:{}", c.id)) { return Err(format!("check id '{}' must be unique and made of a-z, 0-9, - or _", c.id)); }
        if c.run.is_empty() { return Err(format!("check '{}' has an empty run", c.id)); }
        if let Some(s) = &c.severity { if s != "error" && s != "warn" { return Err(format!("check '{}': severity must be error or warn", c.id)); } }
    }
    for p in &m.panel {
        if !valid_name(&p.id) || !seen.insert(format!("panel:{}", p.id)) { return Err(format!("panel id '{}' must be unique and made of a-z, 0-9, - or _", p.id)); }
        if p.run.is_empty() { return Err(format!("panel '{}' has an empty run", p.id)); }
    }
    for rel in [&m.packs, &m.profiles].into_iter().flatten() {
        if rel.starts_with('/') || rel.split('/').any(|s| s == "..") { return Err(format!("'{rel}' must stay inside the plugin folder")); }
    }
    Ok(m)
}

/// Every plugin folder in the places plugins live. Project plugins never contribute packs or profiles.
pub fn discover(root: Option<&Path>) -> Vec<Found> {
    let mut places: Vec<(PathBuf, &'static str)> = vec![];
    if let Ok(p) = std::env::var("TRANSCENDENCE_PLUGINS") { if !p.is_empty() { places.push((PathBuf::from(p), "private")); } }
    places.push((home_dir().join("plugins"), "user"));
    if let Some(r) = root { places.push((r.join(".transcendence").join("plugins"), "project")); }
    let mut out: Vec<Found> = vec![];
    for (dir, scope) in places {
        let Ok(rd) = std::fs::read_dir(&dir) else { continue };
        let mut ds: Vec<PathBuf> = rd.flatten().map(|e| e.path()).filter(|p| p.join("plugin.toml").is_file()).collect();
        ds.sort();
        for d in ds {
            let mut manifest = parse(&d);
            if let Ok(m) = &manifest {
                if out.iter().any(|o| o.manifest.as_ref().map(|x| x.name == m.name).unwrap_or(false)) {
                    manifest = Err(format!("another plugin is already called '{}'", m.name));
                }
            }
            out.push(Found { dir: d, scope, manifest });
        }
    }
    out
}

/// enabled | disabled | changed (enabled once, files differ now) | invalid
pub fn status(f: &Found, t: &Trust2) -> &'static str {
    let Ok(m) = &f.manifest else { return "invalid" };
    match t.0.enabled.iter().find(|e| e.name == m.name && e.path == f.dir.to_string_lossy()) {
        None => "disabled",
        Some(e) => if e.hash == dir_hash(&f.dir) { "enabled" } else { "changed" },
    }
}

pub struct Trust2(Trust);
pub fn load_trust() -> Trust2 { Trust2(trust()) }

/// Enabled plugins only.
pub fn enabled(root: Option<&Path>) -> Vec<(Found, Manifest)> {
    let t = load_trust();
    if t.0.enabled.is_empty() { return vec![]; }
    discover(root).into_iter().filter_map(|f| if status(&f, &t) == "enabled" { f.manifest.clone().ok().map(|m| (f, m)) } else { None }).collect()
}

/// Folders of packs or profiles contributed by enabled plugins (not project plugins).
pub fn contributed(what: &str) -> Vec<PathBuf> {
    enabled(None).into_iter().filter(|(f, _)| f.scope != "project").filter_map(|(f, m)| {
        let rel = if what == "packs" { m.packs } else { m.profiles }?;
        let d = f.dir.join(rel);
        d.is_dir().then_some(d)
    }).collect()
}

pub fn list(root: &Path) -> Value {
    let t = load_trust();
    let items: Vec<Value> = discover(Some(root)).iter().map(|f| {
        let st = status(f, &t);
        match &f.manifest {
            Ok(m) => json!({"name": m.name, "version": m.version, "description": m.description, "scope": f.scope, "path": f.dir.display().to_string(), "status": st,
                "checks": m.check.iter().map(|c| &c.id).collect::<Vec<_>>(), "panels": m.panel.iter().map(|p| json!({"id": p.id, "title": p.title})).collect::<Vec<_>>(),
                "packs": m.packs.is_some(), "profiles": m.profiles.is_some()}),
            Err(e) => json!({"name": f.dir.file_name().map(|n| n.to_string_lossy().to_string()), "scope": f.scope, "path": f.dir.display().to_string(), "status": st, "error": e, "checks": [], "panels": []}),
        }
    }).collect();
    json!({"api": API, "items": items, "trust_file": trust_path().display().to_string(), "dirs": {"user": home_dir().join("plugins").display().to_string(), "project": crate::profile::project_dir(root).join("plugins").display().to_string()}})
}

fn find(root: Option<&Path>, name: &str) -> Result<Found> {
    discover(root).into_iter().find(|f| f.manifest.as_ref().map(|m| m.name == name).unwrap_or(false) || f.dir.file_name().map(|n| n == name).unwrap_or(false)).ok_or_else(|| anyhow!("no plugin '{name}' (see `transcendence plugin list`)"))
}

pub fn enable(root: &Path, name: &str) -> Result<String> {
    let f = find(Some(root), name)?;
    let m = f.manifest.as_ref().map_err(|e| anyhow!("'{name}' cannot be enabled: {e}"))?;
    let hash = dir_hash(&f.dir);
    let mut t = trust();
    t.enabled.retain(|e| e.name != m.name);
    t.enabled.push(Enabled { name: m.name.clone(), hash: hash.clone(), path: f.dir.to_string_lossy().to_string() });
    save_trust(&t)?;
    Ok(format!("enabled {} {} from {}\nIt now runs with your rights whenever its checks or panels run. Any change to a file in that folder disables it again.\n", m.name, m.version, f.dir.display()))
}

pub fn disable(name: &str) -> Result<String> {
    let mut t = trust();
    let before = t.enabled.len();
    t.enabled.retain(|e| e.name != name);
    anyhow::ensure!(t.enabled.len() != before, "'{name}' is not enabled");
    save_trust(&t)?;
    Ok(format!("disabled {name}\n"))
}

fn resolve(dir: &Path, arg0: &str) -> PathBuf {
    if arg0.contains('/') { dir.join(arg0) } else { PathBuf::from(arg0) }
}

/// Run one plugin command: JSON in, JSON out, with a time limit and a size limit; stderr is kept for the error message.
fn exec(f: &Found, run: &[String], req: &Value, root: &Path) -> Result<Value> {
    let mut c = Command::new(resolve(&f.dir, &run[0]));
    c.args(&run[1..]).current_dir(&f.dir).env_clear()
        .env("PATH", std::env::var("PATH").unwrap_or_default()).env("HOME", std::env::var("HOME").unwrap_or_default())
        .env("TRANSCENDENCE_PLUGIN_API", API.to_string()).env("TRANSCENDENCE_ROOT", root).env("TRANSCENDENCE_PLUGIN_DIR", &f.dir)
        .stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped());
    let mut ch = c.spawn().map_err(|e| anyhow!("cannot start {}: {e}", run[0]))?;
    let mut stdin = ch.stdin.take().unwrap();
    let body = req.to_string();
    let w = std::thread::spawn(move || { let _ = stdin.write_all(body.as_bytes()); });
    let (mut so, mut se) = (ch.stdout.take().unwrap(), ch.stderr.take().unwrap());
    let ro = std::thread::spawn(move || { let mut b = vec![]; let _ = (&mut so).take(MAX_OUT + 1).read_to_end(&mut b); b });
    let re = std::thread::spawn(move || { let mut b = vec![]; let _ = (&mut se).take(4096).read_to_end(&mut b); b });
    let start = Instant::now();
    let status = loop {
        if let Some(s) = ch.try_wait()? { break s; }
        if start.elapsed() > timeout() { let _ = ch.kill(); let _ = ch.wait(); bail!("{} did not finish within {} seconds and was stopped", run[0], timeout().as_secs()); }
        std::thread::sleep(Duration::from_millis(20));
    };
    let _ = w.join();
    let (out, err) = (ro.join().unwrap_or_default(), re.join().unwrap_or_default());
    // Too much output is the reason even when the program then died of a broken pipe because we stopped reading.
    if out.len() as u64 > MAX_OUT { bail!("{} printed more than {} bytes", run[0], MAX_OUT); }
    if !status.success() {
        let e = String::from_utf8_lossy(&err).trim().to_string();
        bail!("{} exited with {}{}", run[0], status.code().map(|c| c.to_string()).unwrap_or_else(|| "a signal".into()), if e.is_empty() { String::new() } else { format!(": {e}") });
    }
    serde_json::from_slice(&out).map_err(|e| anyhow!("{} printed something that is not JSON ({e})", run[0]))
}

fn request(kind: &str, id: &str, root: &Path, ix: Option<&Connection>) -> Value {
    let files: Vec<Value> = ix.and_then(|c| {
        let mut st = c.prepare("SELECT path, COALESCE(lang,''), COALESCE(lines,0) FROM files ORDER BY path LIMIT ?1").ok()?;
        Some(st.query_map([MAX_FILES], |r| Ok(json!({"path": r.get::<_, String>(0)?, "lang": r.get::<_, String>(1)?, "lines": r.get::<_, i64>(2)?}))).ok()?.flatten().collect())
    }).unwrap_or_default();
    json!({"api": API, "kind": kind, "id": id, "root": root.display().to_string(), "index_db": crate::profile::project_dir(root).join("index.db").display().to_string(), "files": files})
}

pub struct CheckResult { pub rule: Value, pub violations: Vec<Value>, pub errors: usize, pub warnings: usize, pub broken: bool }

/// Run every enabled plugin check. A plugin that fails is a broken rule: it is reported, never skipped.
pub fn run_checks(ix: &Connection, root: &Path) -> Vec<CheckResult> {
    let mut out = vec![];
    for (f, m) in enabled(Some(root)) {
        for c in &m.check {
            let sev = c.severity.clone().unwrap_or_else(|| "warn".into());
            let id = format!("plugin:{}:{}", m.name, c.id);
            let mut rule = json!({"id": id, "kind": "plugin", "severity": sev, "message": c.message.clone().unwrap_or_default(), "path": "**", "plugin": m.name});
            match exec(&f, &c.run, &request("check", &c.id, root, Some(ix)), root).and_then(|v| violations(&v)) {
                Ok(vs) => {
                    rule["violations"] = json!(vs.len());
                    let n = vs.len();
                    let vs: Vec<Value> = vs.into_iter().map(|mut v| { v["rule"] = json!(id); v["severity"] = json!(sev); v }).collect();
                    out.push(CheckResult { rule, violations: vs, errors: if sev == "error" { n } else { 0 }, warnings: if sev == "warn" { n } else { 0 }, broken: false });
                }
                Err(e) => { rule["violations"] = json!(0); rule["error"] = json!(e.to_string()); out.push(CheckResult { rule, violations: vec![], errors: 0, warnings: 0, broken: true }); }
            }
        }
    }
    out
}

fn violations(v: &Value) -> Result<Vec<Value>> {
    let arr = v.get("violations").and_then(|x| x.as_array()).ok_or_else(|| anyhow!("the answer needs a \"violations\" list"))?;
    let mut out = vec![];
    for (i, x) in arr.iter().enumerate() {
        let file = x.get("file").and_then(|s| s.as_str()).ok_or_else(|| anyhow!("violation {i} needs a string \"file\""))?;
        let detail = x.get("detail").and_then(|s| s.as_str()).ok_or_else(|| anyhow!("violation {i} needs a string \"detail\""))?;
        let line = match x.get("line") { None | Some(Value::Null) => Value::Null, Some(l) if l.is_i64() => l.clone(), _ => bail!("violation {i}: \"line\" must be a whole number") };
        if out.len() >= MAX_VIOLATIONS { break; }
        out.push(json!({"file": file, "line": line, "detail": detail}));
    }
    Ok(out)
}

/// Run one panel of an enabled plugin and return its table.
pub fn panel(ix: Option<&Connection>, root: &Path, name: &str, id: &str) -> Result<Value> {
    let (f, m) = enabled(Some(root)).into_iter().find(|(_, m)| m.name == name).ok_or_else(|| anyhow!("plugin '{name}' is not enabled"))?;
    let p = m.panel.iter().find(|p| p.id == id).ok_or_else(|| anyhow!("plugin '{name}' has no panel '{id}'"))?;
    table(&p.title, &exec(&f, &p.run, &request("panel", id, root, ix), root)?)
}

fn table(title: &str, v: &Value) -> Result<Value> {
    let cols: Vec<String> = v.get("columns").and_then(|c| c.as_array()).ok_or_else(|| anyhow!("the answer needs a \"columns\" list"))?.iter().map(|c| c.as_str().map(String::from).ok_or_else(|| anyhow!("every column name must be a string"))).collect::<Result<_>>()?;
    anyhow::ensure!(!cols.is_empty(), "the answer needs at least one column");
    let rows = v.get("rows").and_then(|c| c.as_array()).ok_or_else(|| anyhow!("the answer needs a \"rows\" list"))?;
    let mut out = vec![];
    for (i, r) in rows.iter().enumerate() {
        let r = r.as_array().ok_or_else(|| anyhow!("row {i} must be a list"))?;
        anyhow::ensure!(r.len() == cols.len(), "row {i} has {} cells but there are {} columns", r.len(), cols.len());
        if out.len() < MAX_ROWS {
            out.push(Value::Array(r.iter().map(|c| match c { Value::String(s) => json!(s), Value::Null => json!(""), other => json!(other.to_string()) }).collect()));
        }
    }
    Ok(json!({"title": title, "columns": cols, "rows": out, "rows_total": rows.len(), "note": v.get("note").and_then(|n| n.as_str())}))
}

pub fn scaffold(dir: &Path, name: &str, kind: &str) -> Result<String> {
    anyhow::ensure!(valid_name(name), "the name must be 1 to 48 characters of a-z, 0-9, - or _");
    let d = dir.join(name);
    anyhow::ensure!(!d.exists(), "{} already exists", d.display());
    std::fs::create_dir_all(&d)?;
    let (manifest, script, file) = match kind {
        "check" => (format!("name = \"{name}\"\nversion = \"0.1.0\"\napi = {API}\ndescription = \"Flags files whose name ends in .bak\"\n\n[[check]]\nid = \"no-backups\"\nrun = [\"sh\", \"check.sh\"]\nseverity = \"warn\"\nmessage = \"backup files do not belong in the project\"\n"),
            "#!/bin/sh\n# Reads one JSON request on stdin (see docs/PLUGIN_SDK.md) and prints one JSON answer.\n# This one ignores the request and looks at the project folder itself.\ncd \"$TRANSCENDENCE_ROOT\" || exit 1\nfirst=1\nprintf '{\"violations\":['\nfind . -name '*.bak' -not -path './.git/*' | sed 's|^\\./||' | while read -r f; do\n  [ \"$first\" = 1 ] || printf ','\n  first=0\n  esc=$(printf '%s' \"$f\" | sed 's/\\\\/\\\\\\\\/g; s/\"/\\\\\"/g')\n  printf '{\"file\":\"%s\",\"detail\":\"backup file\"}' \"$esc\"\ndone\nprintf ']}'\n", "check.sh"),
        "panel" => (format!("name = \"{name}\"\nversion = \"0.1.0\"\napi = {API}\ndescription = \"A table for the dashboard\"\n\n[[panel]]\nid = \"hello\"\ntitle = \"Hello\"\nrun = [\"sh\", \"panel.sh\"]\n"),
            "#!/bin/sh\n# Reads one JSON request on stdin (see docs/PLUGIN_SDK.md) and prints one JSON table.\ncat >/dev/null\nprintf '{\"columns\":[\"Thing\",\"Value\"],\"rows\":[[\"answer\",42],[\"note\",\"edit panel.sh\"]],\"note\":\"A sample table.\"}'\n", "panel.sh"),
        _ => bail!("kind must be check or panel"),
    };
    std::fs::write(d.join("plugin.toml"), manifest)?;
    std::fs::write(d.join(file), script)?;
    #[cfg(unix)]
    { use std::os::unix::fs::PermissionsExt; std::fs::set_permissions(d.join(file), std::fs::Permissions::from_mode(0o755))?; }
    Ok(format!("created {}\nnext: transcendence plugin validate {}\n      transcendence plugin enable {name}   (after you have read it)\n", d.display(), d.display()))
}

/// Check a plugin folder as its author would: the manifest, then run every command once on a sample request and
/// check the shape of each answer. This runs the plugin's programs.
pub fn validate(dir: &Path, root: &Path) -> Result<Value> {
    let manifest = parse(dir).map_err(|e| anyhow!("{e}"))?;
    let f = Found { dir: dir.canonicalize()?, scope: "user", manifest: Ok(manifest.clone()) };
    let mut results = vec![];
    for c in &manifest.check {
        let r = exec(&f, &c.run, &request("check", &c.id, root, None), root).and_then(|v| violations(&v).map(|x| x.len()));
        results.push(json!({"kind": "check", "id": c.id, "ok": r.is_ok(), "detail": match r { Ok(n) => format!("{n} violations"), Err(e) => e.to_string() }}));
    }
    for p in &manifest.panel {
        let r = exec(&f, &p.run, &request("panel", &p.id, root, None), root).and_then(|v| table(&p.title, &v).map(|t| t["rows_total"].as_i64().unwrap_or(0)));
        results.push(json!({"kind": "panel", "id": p.id, "ok": r.is_ok(), "detail": match r { Ok(n) => format!("{n} rows"), Err(e) => e.to_string() }}));
    }
    for (what, rel) in [("packs", &manifest.packs), ("profiles", &manifest.profiles)] {
        if let Some(rel) = rel {
            let d = dir.join(rel);
            let n = std::fs::read_dir(&d).map(|rd| rd.flatten().filter(|e| e.path().extension().and_then(|x| x.to_str()) == Some("toml")).count()).unwrap_or(0);
            results.push(json!({"kind": what, "id": rel, "ok": d.is_dir() && n > 0, "detail": if d.is_dir() { format!("{n} files") } else { "folder not found".into() }}));
        }
    }
    let ok = results.iter().all(|r| r["ok"] == true);
    Ok(json!({"name": manifest.name, "version": manifest.version, "api": manifest.api, "ok": ok, "results": results}))
}

/// `plugin run`: one command of an enabled plugin, printed as the program printed it (checks) or as a table (panels).
pub fn run_one(ix: Option<&Connection>, root: &Path, name: &str, id: &str) -> Result<Value> {
    let (f, m) = enabled(Some(root)).into_iter().find(|(_, m)| m.name == name).ok_or_else(|| anyhow!("plugin '{name}' is not enabled"))?;
    if let Some(p) = m.panel.iter().find(|p| p.id == id) { return table(&p.title, &exec(&f, &p.run, &request("panel", id, root, ix), root)?); }
    if let Some(c) = m.check.iter().find(|c| c.id == id) { return Ok(json!({"violations": violations(&exec(&f, &c.run, &request("check", id, root, ix), root)?)?})); }
    bail!("plugin '{name}' has no check or panel '{id}'")
}
