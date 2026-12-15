//! Security views built only from what was recorded: redactions, sensitive paths mentioned by tools,
//! paths outside the project, tool calls that never reported, and name-based sensitive-data tags in code.
use anyhow::Result;
use regex::Regex;
use rusqlite::{params, Connection};
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::Path;

#[derive(Deserialize)]
struct Cfg {
    #[serde(default)]
    path: Vec<PathPat>,
    #[serde(default)]
    tag: Vec<Tag>,
}
#[derive(Deserialize)]
struct PathPat { name: String, regex: String }
#[derive(Deserialize)]
struct Tag { name: String, words: Vec<String> }

fn load(root: &Path) -> Result<Cfg> {
    let user = crate::profile::project_dir(root).join("security.toml");
    let src = if user.is_file() { std::fs::read_to_string(user)? } else { include_str!("../config/security.toml").to_string() };
    Ok(toml::from_str(&src)?)
}

/// `userCardNumber`, `user_card_number`, `UserCARDNumber` -> user, card, number.
fn words(s: &str) -> Vec<String> {
    let cs: Vec<char> = s.chars().collect();
    let (mut out, mut cur) = (Vec::new(), String::new());
    for (i, &ch) in cs.iter().enumerate() {
        if !ch.is_alphanumeric() { if !cur.is_empty() { out.push(std::mem::take(&mut cur)); } continue; }
        let boundary = ch.is_uppercase() && !cur.is_empty() && (cs[i - 1].is_lowercase() || cs.get(i + 1).is_some_and(|n| n.is_lowercase()));
        if boundary { out.push(std::mem::take(&mut cur)); }
        cur.extend(ch.to_lowercase());
    }
    if !cur.is_empty() { out.push(cur); }
    out
}

fn snippet(s: &str) -> String { s.chars().take(200).collect() }

/// Absolute file paths a tool was given, from its JSON input (file_path / path / notebook_path).
fn tool_paths(input: &str) -> Vec<String> {
    let Ok(v) = serde_json::from_str::<Value>(input) else { return vec![] };
    ["file_path", "path", "notebook_path"].iter().filter_map(|k| v.get(k).and_then(|p| p.as_str())).filter(|p| p.starts_with('/')).map(String::from).collect()
}

pub fn day(c: &Connection, root: &Path, day: &str) -> Result<Value> {
    let cfg = load(root)?;
    let pats: Vec<(String, Regex)> = cfg.path.iter().map(|p| Regex::new(&p.regex).map(|r| (p.name.clone(), r))).collect::<Result<_, _>>()?;
    let red = Regex::new(r"\[REDACTED:([A-Za-z0-9_-]+)\]")?;

    let mut by_name: BTreeMap<String, i64> = BTreeMap::new();
    let (mut red_events, mut red_recent) = (0i64, Vec::new());
    let (mut sensitive, mut outside) = (Vec::new(), Vec::new());
    let (mut sens_total, mut out_total) = (0i64, 0i64);
    let mut st = c.prepare("SELECT id, ts_ms, actor, kind, name, project, input, output, ok FROM events WHERE day=?1 ORDER BY ts_ms, id")?;
    let rows = st.query_map(params![day], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?, r.get::<_, String>(2)?, r.get::<_, String>(3)?, r.get::<_, String>(4)?, r.get::<_, Option<String>>(5)?.unwrap_or_default(), r.get::<_, Option<String>>(6)?.unwrap_or_default(), r.get::<_, Option<String>>(7)?.unwrap_or_default(), r.get::<_, Option<i64>>(8)?)))?;
    for (id, ts, actor, kind, name, project, input, output, ok) in rows.flatten() {
        let mut n = 0;
        for text in [&input, &output] {
            for m in red.captures_iter(text) { *by_name.entry(m[1].to_string()).or_default() += 1; n += 1; }
        }
        if n > 0 {
            red_events += 1;
            if red_recent.len() < 50 { red_recent.push(json!({"id": id, "ts_ms": ts, "actor": actor, "kind": kind, "name": name, "count": n})); }
        }
        if kind != "tool_call" { continue; }
        if let Some((p, _)) = pats.iter().find(|(_, r)| r.is_match(&input)) {
            sens_total += 1;
            if sensitive.len() < 200 { sensitive.push(json!({"id": id, "ts_ms": ts, "actor": actor, "tool": name, "pattern": p, "input": snippet(&input), "ok": ok})); }
        }
        if !project.is_empty() {
            let base = if project.ends_with('/') { project.clone() } else { format!("{project}/") };
            for p in tool_paths(&input) {
                if !p.starts_with(&base) && p != project.trim_end_matches('/') {
                    out_total += 1;
                    if outside.len() < 200 { outside.push(json!({"id": id, "ts_ms": ts, "actor": actor, "tool": name, "path": p, "project": project})); }
                }
            }
        }
    }
    let calls: i64 = c.query_row("SELECT COUNT(*) FROM events WHERE day=?1 AND kind='tool_call'", params![day], |r| r.get(0))?;
    let mut stuck = c.prepare("SELECT id, ts_ms, actor, name, input FROM events WHERE day=?1 AND kind='tool_call' AND abandoned=1 ORDER BY ts_ms, id LIMIT 200")?;
    let never: Vec<Value> = stuck.query_map(params![day], |r| Ok(json!({"id": r.get::<_, i64>(0)?, "ts_ms": r.get::<_, i64>(1)?, "actor": r.get::<_, String>(2)?, "tool": r.get::<_, String>(3)?, "input": snippet(&r.get::<_, Option<String>>(4)?.unwrap_or_default())})))?.flatten().collect();
    let failed: i64 = c.query_row("SELECT COUNT(*) FROM events WHERE day=?1 AND kind='tool_call' AND ok=0", params![day], |r| r.get(0))?;
    let any: i64 = c.query_row("SELECT COUNT(*) FROM events WHERE day=?1", params![day], |r| r.get(0))?;
    Ok(json!({
        "day": day, "events": any, "tool_calls": calls,
        "redactions": {"events": red_events, "total": by_name.values().sum::<i64>(), "by_pattern": by_name.iter().map(|(k, v)| json!({"name": k, "count": v})).collect::<Vec<_>>(), "recent": red_recent},
        "sensitive_paths": {"count": sens_total, "items": sensitive},
        "outside_project": {"count": out_total, "items": outside},
        "never_reported": {"count": never.len(), "items": never},
        "failed_calls": failed,
        "limits": ["shell commands are matched for sensitive names but their paths are not resolved, so outside-project checks cover file tools only"],
    }))
}

/// Which files hold symbols tagged by each tag (same name-word matching as `code_tags`).
pub fn tagged_files(ix: &Connection, root: &Path) -> Result<Vec<(String, std::collections::BTreeSet<String>)>> {
    let cfg = load(root)?;
    let mut out = Vec::new();
    for t in &cfg.tag {
        let want: Vec<String> = t.words.iter().map(|w| w.to_lowercase()).collect();
        let mut set = std::collections::BTreeSet::new();
        let mut st = ix.prepare("SELECT file, name FROM symbols")?;
        for (file, name) in st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?.flatten() {
            if words(&name).iter().any(|w| want.contains(w)) { set.insert(file); }
        }
        out.push((t.name.clone(), set));
    }
    Ok(out)
}

/// Name-based sensitive-data tags over the code index. Inferred from names, never proof of data flow.
pub fn code_tags(ix: &Connection, root: &Path) -> Result<Value> {
    let cfg = load(root)?;
    let files: i64 = ix.query_row("SELECT COUNT(*) FROM files", [], |r| r.get(0))?;
    let mut out = Vec::new();
    for t in &cfg.tag {
        let want: Vec<String> = t.words.iter().map(|w| w.to_lowercase()).collect();
        let mut st = ix.prepare("SELECT file, name, kind, start_line FROM symbols ORDER BY file, start_line")?;
        let (mut n, mut fset, mut ex) = (0i64, std::collections::BTreeSet::new(), Vec::new());
        for (file, name, kind, line) in st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?, r.get::<_, i64>(3)?)))?.flatten() {
            if words(&name).iter().any(|w| want.contains(w)) {
                n += 1;
                fset.insert(file.clone());
                if ex.len() < 8 { ex.push(json!({"file": file, "line": line, "name": name, "kind": kind})); }
            }
        }
        out.push(json!({"tag": t.name, "words": t.words, "symbols": n, "files": fset.len(), "examples": ex, "trust": "inferred"}));
    }
    Ok(json!({"files_indexed": files, "tags": out}))
}
