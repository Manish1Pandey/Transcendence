//! Session compare: two sessions side by side, from what was recorded. Differences are listed, never judged.
use crate::events::rows;
use crate::radar;
use anyhow::{bail, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

const MAX_SESSIONS: i64 = 200;
const MAX_FILES: usize = 200;

/// Recent sessions, newest first, with the first prompt as a label (as stored, already redacted).
pub fn sessions(c: &Connection, limit: i64) -> Result<Value> {
    let limit = limit.clamp(1, MAX_SESSIONS);
    let items = rows(c, "SELECT session, MAX(project) project, MIN(ts_ms) first_ms, MAX(ts_ms) last_ms, COUNT(*) events, SUM(kind='tool_call') tool_calls,
            (SELECT substr(input,1,160) FROM events p WHERE p.session=e.session AND p.kind='prompt' ORDER BY p.ts_ms LIMIT 1) first_prompt
        FROM events e WHERE session!='' GROUP BY session ORDER BY MAX(ts_ms) DESC LIMIT ?1", &[&limit])?;
    Ok(json!({"items": items}))
}

fn files(c: &Connection, root: &Path, session: &str) -> Result<(BTreeSet<String>, BTreeSet<String>, i64)> {
    let cfg = radar::cfg(root)?;
    let prefix = format!("{}/", root.to_string_lossy().trim_end_matches('/'));
    let (mut reads, mut writes, mut outside) = (BTreeSet::new(), BTreeSet::new(), 0i64);
    for r in rows(c, "SELECT name, input FROM events WHERE session=?1 AND kind='tool_call'", &[&session])? {
        let name = r["name"].as_str().unwrap_or("").to_string();
        let w = cfg.write_tools.contains(&name);
        if !w && !cfg.read_tools.contains(&name) { continue; }
        for p in radar::file_paths(r["input"].as_str().unwrap_or("")) {
            match p.strip_prefix(&prefix) {
                Some(rel) => { if w { writes.insert(rel.to_string()); } else { reads.insert(rel.to_string()); } }
                None => outside += 1,
            }
        }
    }
    Ok((reads, writes, outside))
}

fn summary(c: &Connection, root: &Path, id: &str) -> Result<Value> {
    let t = rows(c, "SELECT COUNT(*) events, MIN(ts_ms) first_ms, MAX(ts_ms) last_ms, MAX(project) project, SUM(kind='prompt') prompts, SUM(kind='tool_call') tool_calls,
            SUM(ok=0) failed, SUM(abandoned=1) abandoned, COUNT(DISTINCT CASE WHEN actor LIKE 'subagent%' THEN actor END) subagents,
            COALESCE(SUM(tin),0) tokens_in, COALESCE(SUM(tout),0) tokens_out, COALESCE(SUM(tcache),0) tokens_cache,
            COALESCE(SUM((COALESCE(tin,0)+COALESCE(tout,0)+COALESCE(tcache,0))>0),0) with_tokens FROM events WHERE session=?1", &[&id])?;
    let mut s = t.into_iter().next().unwrap_or(Value::Null);
    if s["events"].as_i64().unwrap_or(0) == 0 { return Ok(json!({"id": id, "found": false})); }
    s["id"] = json!(id);
    s["found"] = json!(true);
    s["duration_ms"] = json!(s["last_ms"].as_i64().unwrap_or(0) - s["first_ms"].as_i64().unwrap_or(0));
    s["models"] = json!(rows(c, "SELECT DISTINCT model FROM events WHERE session=?1 AND model IS NOT NULL AND model!='' ORDER BY model", &[&id])?.iter().filter_map(|m| m["model"].as_str().map(String::from)).collect::<Vec<_>>());
    let (reads, writes, outside) = files(c, root, id)?;
    s["files_read"] = json!(reads.len());
    s["files_changed"] = json!(writes.len());
    s["files_outside_project"] = json!(outside);
    s["_reads"] = json!(reads);
    s["_writes"] = json!(writes);
    Ok(s)
}

/// Both sessions' totals, a per-tool table over the union of tools, and which files only one of them touched.
pub fn compare(c: &Connection, root: &Path, a: &str, b: &str) -> Result<Value> {
    if a.is_empty() || b.is_empty() { bail!("give two sessions: ?a=<id>&b=<id>"); }
    let (mut sa, mut sb) = (summary(c, root, a)?, summary(c, root, b)?);
    let mut tools: BTreeMap<String, [(i64, i64); 2]> = BTreeMap::new();
    for (i, id) in [a, b].iter().enumerate() {
        for r in rows(c, "SELECT name, COUNT(*) n, SUM(ok=0) failed FROM events WHERE session=?1 AND kind='tool_call' GROUP BY name", &[id])? {
            let e = tools.entry(r["name"].as_str().unwrap_or("").to_string()).or_default();
            e[i] = (r["n"].as_i64().unwrap_or(0), r["failed"].as_i64().unwrap_or(0));
        }
    }
    let mut table: Vec<Value> = tools.iter().map(|(k, v)| json!({"name": k, "a": v[0].0, "a_failed": v[0].1, "b": v[1].0, "b_failed": v[1].1})).collect();
    table.sort_by_key(|r| std::cmp::Reverse(r["a"].as_i64().unwrap_or(0).max(r["b"].as_i64().unwrap_or(0))));
    let set = |v: &Value, k: &str| -> BTreeSet<String> { v[k].as_array().into_iter().flatten().filter_map(|x| x.as_str().map(String::from)).collect() };
    let (ta, tb) = (&set(&sa, "_reads") | &set(&sa, "_writes"), &set(&sb, "_reads") | &set(&sb, "_writes"));
    let cap = |s: BTreeSet<String>| -> (Vec<String>, usize) { let n = s.len(); (s.into_iter().take(MAX_FILES).collect(), n) };
    let (only_a, na) = cap(ta.difference(&tb).cloned().collect());
    let (only_b, nb) = cap(tb.difference(&ta).cloned().collect());
    for s in [&mut sa, &mut sb] { if let Some(o) = s.as_object_mut() { o.remove("_reads"); o.remove("_writes"); } }
    Ok(json!({"a": sa, "b": sb, "tools": table,
        "files": {"shared": ta.intersection(&tb).count(), "only_a": only_a, "only_a_count": na, "only_b": only_b, "only_b_count": nb}}))
}
