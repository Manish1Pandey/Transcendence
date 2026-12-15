//! Code and git for one day: which files each agent read and changed, the commits made that day, and the
//! uncommitted diff, with each file an agent changed tied to what git shows for it. Nothing is guessed: a
//! changed file with no difference in git is reported as exactly that (reverted, or committed on another day).
use crate::radar;
use anyhow::{Context, Result};
use chrono::{Local, NaiveDate, TimeZone};
use rusqlite::{params, Connection};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::path::Path;
use std::process::Command;

const MAX_ACTORS: usize = 50;
const MAX_FILES: usize = 100;
const MAX_COMMITS: usize = 50;
const MAX_COMMIT_FILES: usize = 50;
const MAX_WORKING: usize = 200;

fn git(root: &Path, args: &[&str]) -> Result<String> {
    let o = Command::new("git").arg("-C").arg(root).args(args).output().context("git is not available")?;
    if !o.status.success() { anyhow::bail!("{}", String::from_utf8_lossy(&o.stderr).trim()); }
    Ok(String::from_utf8_lossy(&o.stdout).to_string())
}

/// `numstat` columns; binary files print `-` and have no line counts.
fn num(s: &str) -> Value { s.parse::<i64>().map(|n| json!(n)).unwrap_or(Value::Null) }

struct Repo { branch: String, head: String }

/// None with a reason when git cannot answer for this exact folder.
fn repo(root: &Path) -> std::result::Result<Repo, String> {
    let top = git(root, &["rev-parse", "--show-toplevel"]).map_err(|_| "not a git repository".to_string())?;
    let same = std::fs::canonicalize(top.trim()).ok() == std::fs::canonicalize(root).ok();
    if !same { return Err("the project is a folder inside a larger repository; paths would not line up, so git is not read".into()); }
    let head = git(root, &["rev-parse", "--short", "HEAD"]).map(|s| s.trim().to_string()).unwrap_or_default();
    let branch = git(root, &["rev-parse", "--abbrev-ref", "HEAD"]).map(|s| s.trim().to_string()).unwrap_or_default();
    Ok(Repo { branch, head })
}

/// Commits whose author time falls on the local `day`, newest first, with their files.
fn commits(root: &Path, day: &str) -> Result<Vec<Value>> {
    let d = NaiveDate::parse_from_str(day, "%Y-%m-%d")?;
    let start = Local.from_local_datetime(&d.and_hms_opt(0, 0, 0).unwrap()).earliest().context("bad day")?.timestamp();
    let end = start + 86_400;
    let out = git(root, &["log", "--all", &format!("--since=@{start}"), &format!("--until=@{end}"), "--numstat", "--format=%x1e%H%x1f%at%x1f%an%x1f%s"])?;
    let mut v = Vec::new();
    for rec in out.split('\x1e').filter(|r| !r.trim().is_empty()) {
        let mut lines = rec.lines();
        let head: Vec<&str> = lines.next().unwrap_or("").split('\x1f').collect();
        if head.len() < 4 { continue; }
        let ts: i64 = head[1].parse().unwrap_or(0);
        if ts < start || ts >= end { continue; }
        let (mut ins, mut del, mut files) = (0i64, 0i64, Vec::new());
        let mut total = 0;
        for l in lines.filter(|l| !l.trim().is_empty()) {
            let p: Vec<&str> = l.splitn(3, '\t').collect();
            if p.len() < 3 { continue; }
            total += 1;
            ins += p[0].parse::<i64>().unwrap_or(0);
            del += p[1].parse::<i64>().unwrap_or(0);
            if files.len() < MAX_COMMIT_FILES { files.push(json!({"path": p[2], "ins": num(p[0]), "del": num(p[1])})); }
        }
        v.push(json!({"sha": head[0], "ts_ms": ts * 1000, "author": head[2], "subject": head[3], "files": total, "ins": ins, "del": del, "items": files}));
    }
    v.sort_by(|a, b| b["ts_ms"].as_i64().cmp(&a["ts_ms"].as_i64()));
    v.truncate(MAX_COMMITS);
    Ok(v)
}

/// The uncommitted state against HEAD: status letter plus line counts.
fn working(root: &Path) -> Result<Value> {
    let mut items: BTreeMap<String, (String, Value, Value)> = BTreeMap::new();
    for l in git(root, &["status", "--porcelain=v1", "--untracked-files=all"])?.lines() {
        if l.len() < 4 { continue; }
        let code = l[..2].trim().to_string();
        let path = l[3..].rsplit(" -> ").next().unwrap_or("").trim_matches('"').to_string();
        if path.starts_with(".transcendence/") { continue; } // Transcendence's own files are not the project's work
        let st = match code.as_str() { "??" => "untracked", c if c.contains('D') => "deleted", c if c.contains('A') => "added", c if c.contains('R') => "renamed", _ => "modified" };
        items.insert(path, (st.into(), Value::Null, Value::Null));
    }
    if git(root, &["rev-parse", "--verify", "HEAD"]).is_ok() {
        for l in git(root, &["diff", "HEAD", "--numstat"])?.lines() {
            let p: Vec<&str> = l.splitn(3, '\t').collect();
            if p.len() == 3 { if let Some(e) = items.get_mut(p[2]) { e.1 = num(p[0]); e.2 = num(p[1]); } }
        }
    }
    let total = items.len();
    let sum = |i: usize| items.values().map(|e| if i == 1 { e.1.as_i64() } else { e.2.as_i64() }.unwrap_or(0)).sum::<i64>();
    let (ins, del) = (sum(1), sum(2));
    let list: Vec<Value> = items.into_iter().take(MAX_WORKING).map(|(p, (s, a, d))| json!({"path": p, "status": s, "ins": a, "del": d})).collect();
    Ok(json!({"count": total, "ins": ins, "del": del, "items": list, "truncated": total > MAX_WORKING}))
}

pub fn day(ev: &Connection, root: &Path, day: &str) -> Result<Value> {
    NaiveDate::parse_from_str(day, "%Y-%m-%d").map_err(|_| anyhow::anyhow!("bad day: {day}"))?;
    let cfg = radar::cfg(root)?;
    let prefix = format!("{}/", root.to_string_lossy().trim_end_matches('/'));

    // actor -> path -> (reads, writes, last_ms); `outside` marks paths not under the project.
    let mut per: BTreeMap<String, HashMap<String, (i64, i64, i64)>> = BTreeMap::new();
    let mut st = ev.prepare("SELECT actor, name, input, ts_ms FROM events WHERE day=?1 AND kind='tool_call' ORDER BY ts_ms")?;
    for (actor, name, input, ts) in st.query_map(params![day], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, Option<String>>(2)?.unwrap_or_default(), r.get::<_, i64>(3)?)))?.flatten() {
        let w = cfg.write_tools.contains(&name);
        if !w && !cfg.read_tools.contains(&name) { continue; }
        for p in radar::file_paths(&input) {
            let e = per.entry(actor.clone()).or_default().entry(p).or_default();
            if w { e.1 += 1 } else { e.0 += 1 }
            e.2 = e.2.max(ts);
        }
    }

    let (repo_info, commit_list, work) = match repo(root) {
        Ok(r) => {
            let c = commits(root, day);
            let w = working(root);
            (Ok(r), c, w)
        }
        Err(e) => (Err(e), Ok(vec![]), Ok(json!(null))),
    };
    let git_ok = repo_info.is_ok();
    let commit_list = commit_list.unwrap_or_default();
    let work_v = work.unwrap_or(Value::Null);
    let in_work: BTreeSet<String> = work_v["items"].as_array().map(|a| a.iter().filter_map(|i| i["path"].as_str().map(String::from)).collect()).unwrap_or_default();
    let in_commits: BTreeSet<String> = commit_list.iter().flat_map(|c| c["items"].as_array().cloned().unwrap_or_default()).filter_map(|i| i["path"].as_str().map(String::from)).collect();

    let (mut read_all, mut changed_all, mut outside_all): (BTreeSet<String>, BTreeSet<String>, BTreeSet<String>) = Default::default();
    let mut agent_changed: BTreeSet<String> = BTreeSet::new();
    let mut actors: Vec<Value> = Vec::new();
    for (actor, files) in &per {
        let mut rows: Vec<(String, bool, i64, i64, i64)> = files.iter().map(|(p, (r, w, t))| match p.strip_prefix(&prefix) {
            Some(rel) => (rel.to_string(), true, *r, *w, *t),
            None => (p.clone(), false, *r, *w, *t),
        }).collect();
        rows.sort_by(|a, b| (b.3 > 0).cmp(&(a.3 > 0)).then(b.4.cmp(&a.4)).then(a.0.cmp(&b.0)));
        let reads = rows.iter().filter(|r| r.2 > 0).count();
        let changes = rows.iter().filter(|r| r.3 > 0).count();
        for r in &rows {
            let key = r.0.clone();
            if !r.1 { outside_all.insert(key.clone()); }
            if r.2 > 0 { read_all.insert(key.clone()); }
            if r.3 > 0 { changed_all.insert(key.clone()); if r.1 { agent_changed.insert(key); } }
        }
        let total = rows.len();
        let list: Vec<Value> = rows.into_iter().take(MAX_FILES).map(|(p, inp, r, w, t)| {
            let state = if w == 0 || !inp || !git_ok { Value::Null }
                else if in_work.contains(&p) { json!("uncommitted") }
                else if in_commits.contains(&p) { json!("committed") }
                else { json!("no_difference") };
            json!({"path": p, "in_project": inp, "reads": r, "writes": w, "last_ms": t, "state": state})
        }).collect();
        actors.push(json!({"actor": actor, "reads": reads, "changes": changes, "files": list, "truncated": total > MAX_FILES}));
    }
    actors.sort_by(|a, b| b["changes"].as_i64().cmp(&a["changes"].as_i64()).then(b["reads"].as_i64().cmp(&a["reads"].as_i64())).then(a["actor"].as_str().cmp(&b["actor"].as_str())));
    let actors_total = actors.len();
    actors.truncate(MAX_ACTORS);

    let gitv = match &repo_info {
        Ok(r) => json!({"available": true, "supported": true, "branch": r.branch, "head": r.head, "commits": commit_list, "working": work_v}),
        Err(reason) => json!({"available": reason != "not a git repository", "supported": false, "reason": reason, "commits": [], "working": null}),
    };
    Ok(json!({
        "day": day, "git": gitv, "actors": actors, "actors_total": actors_total,
        "totals": {"files_read": read_all.len(), "files_changed": changed_all.len(), "outside_project": outside_all.len(), "changed_agents_uncommitted": agent_changed.iter().filter(|p| in_work.contains(*p)).count()},
    }))
}
