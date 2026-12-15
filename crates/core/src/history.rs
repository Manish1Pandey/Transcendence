//! Time travel: what the code looked like at each git commit, and what drifted between neighbours.
//! Each commit's committed tree is exported with `git archive`, indexed by the same analyzer as the live code,
//! summarised, and cached in `<root>/.transcendence/history.db`. Nothing is guessed: a commit that cannot be
//! exported or indexed says so, and rule counts always use the *current* policy file.
use crate::{analyze, lang::Registry, rules, store};
use anyhow::{bail, Context, Result};
use rusqlite::{params, Connection};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

pub const MAX_COMMITS: usize = 100;
pub const DEFAULT_COMMITS: usize = 20;
pub const DEFAULT_BUDGET: usize = 12;

fn git(root: &Path, args: &[&str]) -> Result<String> {
    let o = Command::new("git").arg("-C").arg(root).args(args).output().context("git is not available")?;
    if !o.status.success() { bail!("{}", String::from_utf8_lossy(&o.stderr).trim().to_string()); }
    Ok(String::from_utf8_lossy(&o.stdout).to_string())
}

fn cache(root: &Path) -> Result<Connection> {
    let dir = crate::profile::project_dir(root);
    std::fs::create_dir_all(&dir)?;
    let c = Connection::open(dir.join("history.db"))?;
    c.execute_batch("PRAGMA journal_mode=WAL; PRAGMA busy_timeout=10000; CREATE TABLE IF NOT EXISTS snaps(key TEXT PRIMARY KEY, json TEXT NOT NULL);")?;
    Ok(c)
}

/// Group a file path by its first `depth` folders ("." for files at the top).
pub fn group_of(path: &str, depth: usize) -> String {
    let parts: Vec<&str> = path.split('/').collect();
    if parts.len() <= 1 { return ".".into(); }
    parts[..parts.len() - 1].iter().take(depth.max(1)).cloned().collect::<Vec<_>>().join("/")
}

/// Strongly connected groups of size > 1 (dependency cycles), each sorted, the list sorted.
fn cycles(nodes: &BTreeSet<String>, deps: &BTreeMap<(String, String), i64>) -> Vec<Vec<String>> {
    let idx: HashMap<&String, usize> = nodes.iter().enumerate().map(|(i, n)| (n, i)).collect();
    let names: Vec<&String> = nodes.iter().collect();
    let mut adj = vec![vec![]; names.len()];
    for (a, b) in deps.keys() { if let (Some(&i), Some(&j)) = (idx.get(a), idx.get(b)) { adj[i].push(j); } }
    struct T<'a> { adj: &'a [Vec<usize>], index: Vec<i64>, low: Vec<i64>, on: Vec<bool>, st: Vec<usize>, n: i64, out: Vec<Vec<usize>> }
    fn visit(t: &mut T, v: usize) {
        t.index[v] = t.n; t.low[v] = t.n; t.n += 1; t.st.push(v); t.on[v] = true;
        for k in 0..t.adj[v].len() {
            let w = t.adj[v][k];
            if t.index[w] < 0 { visit(t, w); t.low[v] = t.low[v].min(t.low[w]); }
            else if t.on[w] { t.low[v] = t.low[v].min(t.index[w]); }
        }
        if t.low[v] == t.index[v] {
            let mut c = vec![];
            loop { let w = t.st.pop().unwrap(); t.on[w] = false; c.push(w); if w == v { break; } }
            if c.len() > 1 { t.out.push(c); }
        }
    }
    let mut t = T { adj: &adj, index: vec![-1; names.len()], low: vec![0; names.len()], on: vec![false; names.len()], st: vec![], n: 0, out: vec![] };
    for v in 0..names.len() { if t.index[v] < 0 { visit(&mut t, v); } }
    let mut r: Vec<Vec<String>> = t.out.into_iter().map(|c| { let mut s: Vec<String> = c.into_iter().map(|i| names[i].clone()).collect(); s.sort(); s }).collect();
    r.sort();
    r
}

/// Summarise an index: size, languages, folder groups, group-to-group dependencies, cycles, rule counts.
pub fn summarize(ix: &Connection, root: &Path, depth: usize) -> Result<Value> {
    let (files, lines): (i64, i64) = ix.query_row("SELECT COUNT(*), COALESCE(SUM(lines),0) FROM files", [], |r| Ok((r.get(0)?, r.get(1)?)))?;
    let symbols: i64 = ix.query_row("SELECT COUNT(*) FROM symbols", [], |r| r.get(0))?;
    let mut langs: BTreeMap<String, i64> = BTreeMap::new();
    let mut groups: BTreeMap<String, (i64, i64)> = BTreeMap::new();
    {
        let mut st = ix.prepare("SELECT path, lang, lines FROM files")?;
        for (p, l, n) in st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, i64>(2)?)))?.flatten() {
            *langs.entry(l).or_default() += 1;
            let g = groups.entry(group_of(&p, depth)).or_default();
            g.0 += 1; g.1 += n;
        }
    }
    let mut deps: BTreeMap<(String, String), i64> = BTreeMap::new();
    let mut links = 0i64;
    {
        let mut st = ix.prepare("SELECT a.file, b.file FROM edges e JOIN symbols a ON a.id=e.src JOIN symbols b ON b.id=e.dst WHERE e.dst IS NOT NULL AND e.trust!='?' AND a.file!=b.file")?;
        for (a, b) in st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?.flatten() {
            links += 1;
            let (ga, gb) = (group_of(&a, depth), group_of(&b, depth));
            if ga != gb { *deps.entry((ga, gb)).or_default() += 1; }
        }
    }
    let names: BTreeSet<String> = groups.keys().cloned().collect();
    let cyc = cycles(&names, &deps);
    let rep = rules::check(ix, root)?;
    let rules_v = if rep["configured"] == true && rep.get("error").is_none() {
        json!({"configured": true, "errors": rep["errors"], "warnings": rep["warnings"], "broken_rules": rep["broken_rules"]})
    } else { json!({"configured": rep["configured"], "invalid": rep.get("error").is_some()}) };
    Ok(json!({
        "files": files, "lines": lines, "symbols": symbols, "links": links,
        "languages": langs.iter().map(|(k, v)| json!({"name": k, "files": v})).collect::<Vec<_>>(),
        "groups": groups.iter().map(|(k, v)| json!({"name": k, "files": v.0, "lines": v.1})).collect::<Vec<_>>(),
        "deps": deps.iter().map(|((a, b), w)| json!({"from": a, "to": b, "weight": w})).collect::<Vec<_>>(),
        "cycles": cyc, "rules": rules_v,
    }))
}

/// Export `sha`'s committed tree, index it and summarise it. Temporary files are always removed.
fn snapshot(root: &Path, reg: &Registry, cfg: &analyze::IndexCfg, sha: &str, depth: usize) -> Result<Value> {
    let tmp: PathBuf = std::env::temp_dir().join(format!("transcendence-snap-{}-{}", std::process::id(), &sha[..12.min(sha.len())]));
    let _ = std::fs::remove_dir_all(&tmp);
    let tree = tmp.join("tree");
    std::fs::create_dir_all(&tree)?;
    let res = (|| -> Result<Value> {
        let mut ar = Command::new("git").arg("-C").arg(root).args(["archive", "--format=tar", sha]).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().context("git is not available")?;
        let tar = Command::new("tar").arg("-x").arg("-C").arg(&tree).stdin(ar.stdout.take().unwrap()).output().context("tar is not available")?;
        let ao = ar.wait_with_output()?;
        if !ao.status.success() { bail!("git archive failed: {}", String::from_utf8_lossy(&ao.stderr).trim()); }
        if !tar.status.success() { bail!("tar failed: {}", String::from_utf8_lossy(&tar.stderr).trim()); }
        let mut conn = store::open(&tmp.join("ix.db"))?;
        analyze::run(&mut conn, reg, cfg, &tree)?;
        summarize(&conn, root, depth)
    })();
    let _ = std::fs::remove_dir_all(&tmp);
    res
}

fn pairs(v: &Value) -> BTreeMap<(String, String), i64> {
    v["deps"].as_array().into_iter().flatten().map(|d| ((d["from"].as_str().unwrap_or("").to_string(), d["to"].as_str().unwrap_or("").to_string()), d["weight"].as_i64().unwrap_or(0))).collect()
}
fn cyc_set(v: &Value) -> BTreeSet<String> {
    v["cycles"].as_array().into_iter().flatten().map(|c| c.as_array().into_iter().flatten().filter_map(|s| s.as_str()).collect::<Vec<_>>().join(" <-> ")).collect()
}
fn group_names(v: &Value) -> BTreeSet<String> {
    v["groups"].as_array().into_iter().flatten().filter_map(|g| g["name"].as_str().map(String::from)).collect()
}

/// What changed from `old` to `new` (both snapshot summaries), with factual alerts.
pub fn drift(old: &Value, new: &Value) -> Value {
    let (po, pn) = (pairs(old), pairs(new));
    let new_deps: Vec<Value> = pn.iter().filter(|(k, _)| !po.contains_key(*k)).map(|((a, b), w)| json!({"from": a, "to": b, "weight": w})).collect();
    let gone_deps: Vec<Value> = po.iter().filter(|(k, _)| !pn.contains_key(*k)).map(|((a, b), w)| json!({"from": a, "to": b, "weight": w})).collect();
    let (co, cn) = (cyc_set(old), cyc_set(new));
    let new_cycles: Vec<&String> = cn.difference(&co).collect();
    let gone_cycles: Vec<&String> = co.difference(&cn).collect();
    let (go, gn) = (group_names(old), group_names(new));
    let added_groups: Vec<&String> = gn.difference(&go).collect();
    let removed_groups: Vec<&String> = go.difference(&gn).collect();
    let d = |k: &str| new[k].as_i64().unwrap_or(0) - old[k].as_i64().unwrap_or(0);
    let mut alerts: Vec<Value> = vec![];
    for x in &new_deps { alerts.push(json!({"kind": "new_dependency", "detail": format!("{} now depends on {} ({} link{})", x["from"].as_str().unwrap_or(""), x["to"].as_str().unwrap_or(""), x["weight"], if x["weight"] == 1 { "" } else { "s" })})); }
    for c in &new_cycles { alerts.push(json!({"kind": "new_cycle", "detail": format!("dependency cycle: {c}")})); }
    let (eo, en) = (old["rules"]["errors"].as_i64(), new["rules"]["errors"].as_i64());
    if let (Some(a), Some(b)) = (eo, en) { if b > a { alerts.push(json!({"kind": "rule_errors_up", "detail": format!("rule errors went from {a} to {b} (current policy)")})); } }
    let (bo, bn) = (old["rules"]["broken_rules"].as_i64().unwrap_or(0), new["rules"]["broken_rules"].as_i64().unwrap_or(0));
    if bn > bo { alerts.push(json!({"kind": "rules_cannot_run", "detail": format!("{} rule(s) cannot run", bn)})); }
    json!({"files": d("files"), "lines": d("lines"), "symbols": d("symbols"), "links": d("links"),
        "new_deps": new_deps, "removed_deps": gone_deps, "new_cycles": new_cycles, "resolved_cycles": gone_cycles,
        "added_groups": added_groups, "removed_groups": removed_groups, "alerts": alerts})
}

/// The last `limit` commits (newest first) with a snapshot and the drift from the previous commit in the list.
/// At most `budget` missing snapshots are built per call; `pending` says how many are still to do.
pub fn history(root: &Path, reg: &Registry, limit: usize, depth: usize, budget: usize) -> Result<Value> {
    let limit = limit.clamp(1, MAX_COMMITS);
    let depth = depth.clamp(1, 4);
    if git(root, &["rev-parse", "--is-inside-work-tree"]).is_err() {
        return Ok(json!({"git": false, "commits": [], "pending": 0, "depth": depth}));
    }
    let top = git(root, &["rev-parse", "--show-toplevel"])?;
    let top = Path::new(top.trim());
    let canon_root = root.canonicalize().unwrap_or(root.to_path_buf());
    let canon_top = top.canonicalize().unwrap_or(top.to_path_buf());
    // Only the repository root can be exported as a whole tree; a project below it is not supported.
    if canon_root != canon_top {
        return Ok(json!({"git": true, "supported": false, "reason": format!("the project folder is inside a larger repository ({}); time travel needs the project to be the repository root", canon_top.display()), "commits": [], "pending": 0, "depth": depth}));
    }
    let log = match git(root, &["log", "-n", &limit.to_string(), "--format=%H%x1f%ct%x1f%an%x1f%s"]) { Ok(l) => l, Err(_) => String::new() };
    let rows: Vec<Vec<String>> = log.lines().filter(|l| !l.is_empty()).map(|l| l.split('\u{1f}').map(String::from).collect()).filter(|r: &Vec<String>| r.len() == 4).collect();
    let cfg = analyze::IndexCfg::load(root)?;
    let policy = std::fs::read(rules::policy_path(root)).unwrap_or_default();
    let ph = &blake3::hash(&policy).to_hex()[..12];
    let c = cache(root)?;
    let mut built = 0usize;
    let mut pending = 0usize;
    let mut snaps: Vec<Option<Value>> = vec![];
    let mut errs: Vec<Option<String>> = vec![];
    for r in &rows {
        let key = format!("{}|{}|{}", r[0], depth, ph);
        let hit: Option<String> = c.query_row("SELECT json FROM snaps WHERE key=?1", params![key], |x| x.get(0)).ok();
        if let Some(j) = hit { snaps.push(serde_json::from_str(&j).ok()); errs.push(None); continue; }
        if built >= budget { pending += 1; snaps.push(None); errs.push(None); continue; }
        built += 1;
        match snapshot(root, reg, &cfg, &r[0], depth) {
            Ok(v) => { c.execute("INSERT OR REPLACE INTO snaps(key,json) VALUES(?1,?2)", params![key, v.to_string()])?; snaps.push(Some(v)); errs.push(None); }
            Err(e) => { snaps.push(None); errs.push(Some(e.to_string())); }
        }
    }
    let mut commits = vec![];
    for (i, r) in rows.iter().enumerate() {
        let d = match (&snaps[i], snaps.get(i + 1).and_then(|s| s.as_ref())) { (Some(n), Some(o)) => Some(drift(o, n)), _ => None };
        commits.push(json!({
            "sha": r[0], "ts_ms": r[1].parse::<i64>().unwrap_or(0) * 1000, "author": r[2], "subject": r[3],
            "snapshot": snaps[i], "error": errs[i], "drift": d,
            "baseline": i + 1 == rows.len(),
        }));
    }
    Ok(json!({"git": true, "supported": true, "depth": depth, "commits": commits, "pending": pending, "built": built}))
}
