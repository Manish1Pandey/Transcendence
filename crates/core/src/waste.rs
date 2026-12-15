//! Waste detection: an agent doing the same thing again without getting anywhere. Three patterns, all counted from
//! the event log and all thresholds in `config/waste.toml` (override per project): the same file read again and
//! again with no write to it in between, the same call failing again and again, and a long run of searches.
//! It reports what happened and when; it does not stop anything, and it cannot say how many tokens a repeat cost
//! because the log does not hold the size of each result.
use crate::radar::{cfg as radar_cfg, file_paths};
use anyhow::Result;
use rusqlite::Connection;
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::path::Path;

const MAX_FINDINGS: usize = 100;
const MAX_SAMPLES: usize = 5;

#[derive(Deserialize)]
struct Cfg {
    #[serde(default)]
    search_tools: Vec<String>,
    repeat_reads: i64,
    repeat_failures: i64,
    search_loop: i64,
}

fn cfg(root: &Path) -> Result<Cfg> {
    let user = crate::profile::project_dir(root).join("waste.toml");
    let src = if user.is_file() { std::fs::read_to_string(&user)? } else { include_str!("../config/waste.toml").to_string() };
    let c: Cfg = toml::from_str(&src).map_err(|e| anyhow::anyhow!("waste.toml is not valid: {e}"))?;
    if c.repeat_reads < 2 || c.repeat_failures < 2 || c.search_loop < 2 {
        anyhow::bail!("waste.toml: every threshold must be at least 2");
    }
    Ok(c)
}

struct Call { id: i64, ts_ms: i64, day: String, session: String, actor: String, name: String, input: String, ok: Option<i64> }

struct Finding { kind: &'static str, call_id: i64, day: String, session: String, actor: String, name: String, target: String, count: i64, first_ms: i64, last_ms: i64, samples: Vec<String> }

pub fn overview(c: &Connection, root: &Path, to: &str, days: i64) -> Result<Value> {
    let days = days.clamp(1, 90);
    let end = chrono::NaiveDate::parse_from_str(to, "%Y-%m-%d").map_err(|_| anyhow::anyhow!("bad day: {to}"))?;
    let (f, t) = ((end - chrono::Duration::days(days - 1)).format("%Y-%m-%d").to_string(), end.format("%Y-%m-%d").to_string());
    let (wc, rc) = (cfg(root)?, radar_cfg(root)?);

    let mut st = c.prepare("SELECT id, ts_ms, day, session, actor, name, COALESCE(input,''), ok FROM events
        WHERE kind='tool_call' AND day>=?1 AND day<=?2 ORDER BY session, actor, ts_ms, id")?;
    let calls: Vec<Call> = st.query_map([&f, &t], |r| Ok(Call { id: r.get(0)?, ts_ms: r.get(1)?, day: r.get(2)?, session: r.get(3)?, actor: r.get(4)?, name: r.get(5)?, input: r.get(6)?, ok: r.get(7)? }))?.flatten().collect();

    let mut found: Vec<Finding> = vec![];
    let mut i = 0;
    while i < calls.len() {
        let mut j = i;
        while j < calls.len() && calls[j].session == calls[i].session && calls[j].actor == calls[i].actor { j += 1; }
        scan(&calls[i..j], &wc, &rc, &mut found);
        i = j;
    }
    found.sort_by(|a, b| b.last_ms.cmp(&a.last_ms).then(b.count.cmp(&a.count)));

    let total = found.len();
    let mut by_kind: HashMap<&str, (i64, i64)> = HashMap::new();
    for x in &found {
        let e = by_kind.entry(x.kind).or_default();
        e.0 += 1;
        e.1 += if x.kind == "search_loop" { x.count } else { x.count - 1 };
    }
    let kinds: Vec<Value> = ["repeated_read", "repeated_failure", "search_loop"].iter()
        .map(|k| { let (n, w) = by_kind.get(k).copied().unwrap_or((0, 0)); json!({"kind": k, "findings": n, "repeat_calls": w}) }).collect();

    let mut items = vec![];
    for x in found.iter().take(MAX_FINDINGS) {
        let req: Option<(i64, String)> = c.query_row(
            "SELECT p.id, p.day FROM events p WHERE p.kind='prompt' AND p.session=?1 AND (p.ts_ms<?2 OR (p.ts_ms=?2 AND p.id<=?3)) ORDER BY p.ts_ms DESC, p.id DESC LIMIT 1",
            rusqlite::params![x.session, x.first_ms, x.call_id], |r| Ok((r.get(0)?, r.get(1)?))).ok();
        items.push(json!({"kind": x.kind, "day": x.day, "session": x.session, "actor": x.actor, "name": x.name, "target": x.target,
            "count": x.count, "first_ms": x.first_ms, "last_ms": x.last_ms, "samples": x.samples,
            "request_id": req.as_ref().map(|r| r.0), "request_day": req.map(|r| r.1)}));
    }
    Ok(json!({"from": f, "to": t, "days": days,
        "rules": {"repeat_reads": wc.repeat_reads, "repeat_failures": wc.repeat_failures, "search_loop": wc.search_loop, "search_tools": wc.search_tools,
            "read_tools": rc.read_tools, "write_tools": rc.write_tools},
        "kinds": kinds, "total": total, "findings": items,
        "not_available": ["Tokens or time lost to a repeat: the log holds the number of calls, not the size of each result.",
            "Stopping an agent: this only reports; no call is blocked."]}))
}

/// One agent's calls in time order.
fn scan(calls: &[Call], wc: &Cfg, rc: &crate::radar::Cfg, out: &mut Vec<Finding>) {
    let mk = |kind: &'static str, c: &Call, target: String, count: i64, first: i64, last: i64, samples: Vec<String>| Finding {
        kind, call_id: c.id, day: c.day.clone(), session: c.session.clone(), actor: c.actor.clone(), name: c.name.clone(), target, count, first_ms: first, last_ms: last, samples };

    // The identical read (same file, same range) since the last write to that file. Reading other parts of a
    // file is not a repeat.
    type Run = (i64, i64, i64, usize); // count, first ms, last ms, index of the first call
    let mut reads: HashMap<(String, &str), Run> = HashMap::new();
    let flush = |path: &str, v: Run, out: &mut Vec<Finding>| {
        if v.0 >= wc.repeat_reads { out.push(mk("repeated_read", &calls[v.3], path.to_string(), v.0, v.1, v.2, vec![])); }
    };
    for (n, c) in calls.iter().enumerate() {
        if rc.write_tools.contains(&c.name) {
            let written = file_paths(&c.input);
            let hit: Vec<(String, &str)> = reads.keys().filter(|k| written.contains(&k.0)).cloned().collect();
            for k in hit { if let Some(v) = reads.remove(&k) { flush(&k.0, v, out); } }
        } else if rc.read_tools.contains(&c.name) {
            for p in file_paths(&c.input) {
                let e = reads.entry((p, c.input.as_str())).or_insert((0, c.ts_ms, c.ts_ms, n));
                e.0 += 1; e.2 = c.ts_ms;
            }
        }
    }
    for (k, v) in reads { flush(&k.0, v, out); }

    // The same call failing again and again.
    let mut fails: HashMap<(&str, &str), (i64, i64, i64, usize)> = HashMap::new();
    for (n, c) in calls.iter().enumerate() {
        if c.ok == Some(0) {
            let e = fails.entry((c.name.as_str(), c.input.as_str())).or_insert((0, c.ts_ms, c.ts_ms, n));
            e.0 += 1; e.2 = c.ts_ms;
        }
    }
    for ((name, input), v) in fails {
        if v.0 >= wc.repeat_failures { out.push(mk("repeated_failure", &calls[v.3], describe(name, input), v.0, v.1, v.2, vec![])); }
    }

    // A run of searches with nothing else between them.
    let mut k = 0;
    while k < calls.len() {
        if !wc.search_tools.contains(&calls[k].name) { k += 1; continue; }
        let mut e = k;
        while e < calls.len() && wc.search_tools.contains(&calls[e].name) { e += 1; }
        let n = (e - k) as i64;
        if n >= wc.search_loop {
            let samples = calls[k..e].iter().take(MAX_SAMPLES).map(|c| describe(&c.name, &c.input)).collect();
            out.push(mk("search_loop", &calls[k], format!("{n} searches in a row"), n, calls[k].ts_ms, calls[e - 1].ts_ms, samples));
        }
        k = e;
    }
}

/// A short human line for a call: the tool and its main argument.
fn describe(name: &str, input: &str) -> String {
    let v: Value = serde_json::from_str(input).unwrap_or(Value::Null);
    for k in ["command", "pattern", "file_path", "path", "query", "url"] {
        if let Some(s) = v.get(k).and_then(|x| x.as_str()) {
            let s: String = s.chars().take(120).collect();
            return format!("{name}: {s}");
        }
    }
    name.to_string()
}
