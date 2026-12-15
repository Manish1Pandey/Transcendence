//! Related items for tools: per-tool and per-server call counts, failures and latency over a date range,
//! and the recent calls of one tool, each linked to the request (prompt) that set it off.
use crate::events::rows;
use crate::profile;
use anyhow::Result;
use regex::Regex;
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::BTreeMap;

const MAX_TOOLS: usize = 200;
const MAX_CALLS: i64 = 200;

fn range(to: &str, days: i64) -> Result<(String, String, i64)> {
    let days = days.clamp(1, 90);
    let end = chrono::NaiveDate::parse_from_str(to, "%Y-%m-%d").map_err(|_| anyhow::anyhow!("bad day: {to}"))?;
    let start = end - chrono::Duration::days(days - 1);
    Ok((start.format("%Y-%m-%d").to_string(), end.format("%Y-%m-%d").to_string(), days))
}

/// Server name for a tool, from the first profile pattern that matches. None = a built-in tool of the agent.
fn server_of(pats: &[Regex], name: &str) -> Option<String> {
    pats.iter().find_map(|r| r.captures(name).and_then(|c| c.get(1)).map(|m| m.as_str().to_string()))
}

fn patterns() -> Result<Vec<Regex>> {
    let mut v = vec![];
    for p in profile::all()? { if let Some(s) = p.tools.server_pattern { v.push(Regex::new(&s)?); } }
    Ok(v)
}

/// Nearest-rank percentile of a sorted list.
fn pct(sorted: &[i64], p: f64) -> Option<i64> {
    if sorted.is_empty() { return None; }
    let i = ((p * sorted.len() as f64).ceil() as usize).clamp(1, sorted.len()) - 1;
    Some(sorted[i])
}

/// Latency is only over calls that recorded a duration (`timed`), so a missing duration is never counted as 0.
fn stat(name: &str, calls: i64, failed: i64, abandoned: i64, ms: &mut Vec<i64>, last_ms: i64, sessions: i64) -> Value {
    ms.sort();
    let avg = if ms.is_empty() { None } else { Some(ms.iter().sum::<i64>() / ms.len() as i64) };
    json!({"name": name, "calls": calls, "failed": failed, "abandoned": abandoned, "timed": ms.len(), "avg_ms": avg, "p95_ms": pct(ms, 0.95), "max_ms": ms.last(), "last_ms": last_ms, "sessions": sessions})
}

pub fn overview(c: &Connection, to: &str, days: i64) -> Result<Value> {
    let (f, t, days) = range(to, days)?;
    let pats = patterns()?;
    let per = rows(c, "SELECT name, COUNT(*) calls, SUM(ok=0) failed, SUM(abandoned=1) abandoned, MAX(ts_ms) last_ms, COUNT(DISTINCT session) sessions
        FROM events WHERE kind='tool_call' AND day>=?1 AND day<=?2 AND name!='' GROUP BY name", &[&f, &t])?;
    let mut by_tool: BTreeMap<String, Vec<i64>> = BTreeMap::new();
    for r in rows(c, "SELECT name, ms FROM events WHERE kind='tool_call' AND day>=?1 AND day<=?2 AND ms IS NOT NULL AND done=1", &[&f, &t])? {
        by_tool.entry(r["name"].as_str().unwrap_or("").to_string()).or_default().push(r["ms"].as_i64().unwrap_or(0));
    }
    let mut tools: Vec<Value> = vec![];
    let mut servers: BTreeMap<String, (i64, i64, i64, Vec<i64>, i64, Vec<String>)> = BTreeMap::new();
    for r in &per {
        let name = r["name"].as_str().unwrap_or("");
        let mut ms = by_tool.remove(name).unwrap_or_default();
        let (calls, failed, ab, last, sess) = (r["calls"].as_i64().unwrap_or(0), r["failed"].as_i64().unwrap_or(0), r["abandoned"].as_i64().unwrap_or(0), r["last_ms"].as_i64().unwrap_or(0), r["sessions"].as_i64().unwrap_or(0));
        let server = server_of(&pats, name);
        if let Some(s) = &server {
            let e = servers.entry(s.clone()).or_default();
            e.0 += calls; e.1 += failed; e.2 += ab; e.3.extend(ms.iter().cloned()); e.4 = e.4.max(last); e.5.push(name.to_string());
        }
        let mut v = stat(name, calls, failed, ab, &mut ms, last, sess);
        v["server"] = json!(server);
        tools.push(v);
    }
    tools.sort_by_key(|v| std::cmp::Reverse(v["calls"].as_i64().unwrap_or(0)));
    let total = tools.len();
    tools.truncate(MAX_TOOLS);
    let mut srv: Vec<Value> = servers.into_iter().map(|(name, (calls, failed, ab, mut ms, last, names))| {
        let mut v = stat(&name, calls, failed, ab, &mut ms, last, 0);
        v["tools"] = json!(names.len());
        v.as_object_mut().unwrap().remove("sessions");
        v
    }).collect();
    srv.sort_by_key(|v| std::cmp::Reverse(v["calls"].as_i64().unwrap_or(0)));
    Ok(json!({"from": f, "to": t, "days": days, "tools": tools, "tool_count": total, "servers": srv}))
}

/// Recent calls of one tool, newest first, each with the request (prompt event id and day) that set it off.
pub fn calls(c: &Connection, name: &str, to: &str, days: i64, limit: i64) -> Result<Value> {
    let (f, t, _) = range(to, days)?;
    let limit = limit.clamp(1, MAX_CALLS);
    let items = rows(c, "SELECT e.id, e.ts_ms, e.day, e.session, e.actor, substr(e.input,1,200) input, substr(e.output,1,200) output, e.ok, e.ms, e.done, e.abandoned,
            (SELECT p.id FROM events p WHERE p.kind='prompt' AND p.session=e.session AND (p.ts_ms<e.ts_ms OR (p.ts_ms=e.ts_ms AND p.id<=e.id)) ORDER BY p.ts_ms DESC, p.id DESC LIMIT 1) request_id,
            (SELECT p.day FROM events p WHERE p.kind='prompt' AND p.session=e.session AND (p.ts_ms<e.ts_ms OR (p.ts_ms=e.ts_ms AND p.id<=e.id)) ORDER BY p.ts_ms DESC, p.id DESC LIMIT 1) request_day
        FROM events e WHERE e.kind='tool_call' AND e.name=?1 AND e.day>=?2 AND e.day<=?3 ORDER BY e.ts_ms DESC, e.id DESC LIMIT ?4", &[&name, &f, &t, &limit])?;
    let total: i64 = c.query_row("SELECT COUNT(*) FROM events WHERE kind='tool_call' AND name=?1 AND day>=?2 AND day<=?3", rusqlite::params![name, f, t], |r| r.get(0))?;
    Ok(json!({"name": name, "from": f, "to": t, "total": total, "items": items}))
}
