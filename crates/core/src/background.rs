//! Background work: tasks an agent started without waiting (a tool call carrying the profile's start flag) and the
//! system notices that report them finished. A start is matched to its notice by the tool-use id inside the notice.
//! A start with no notice is reported as exactly that: Transcendence cannot tell "still running" from "never reported".
use crate::events::rows;
use crate::profile;
use anyhow::Result;
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap};

const MAX_TASKS: usize = 200;
const MAX_UNMATCHED: usize = 50;

/// Text between `<name>` and `</name>`, trimmed.
fn tag(s: &str, name: &str) -> Option<String> {
    let a = s.find(&format!("<{name}>"))? + name.len() + 2;
    let b = s[a..].find(&format!("</{name}>"))? + a;
    Some(s[a..b].trim().to_string())
}

fn int(s: Option<String>) -> Option<i64> { s.and_then(|v| v.parse().ok()) }

struct Notice { ts_ms: i64, day: String, session: String, task_id: String, tool_use_id: String, status: String, summary: String, output_file: String, tokens: Option<i64>, tool_uses: Option<i64>, duration_ms: Option<i64> }

pub fn overview(c: &Connection, to: &str, days: i64) -> Result<Value> {
    let days = days.clamp(1, 90);
    let end = chrono::NaiveDate::parse_from_str(to, "%Y-%m-%d").map_err(|_| anyhow::anyhow!("bad day: {to}"))?;
    let (f, t) = ((end - chrono::Duration::days(days - 1)).format("%Y-%m-%d").to_string(), end.format("%Y-%m-%d").to_string());
    let (mut flag, mut ntag) = (None, None);
    for p in profile::all()? {
        if flag.is_none() { flag = p.background.start_flag.clone(); }
        if ntag.is_none() { ntag = p.background.notice_tag.clone(); }
    }
    let (Some(flag), Some(ntag)) = (flag, ntag) else {
        return Ok(json!({"from": f, "to": t, "days": days, "configured": false, "total": 0, "tasks": [], "unmatched": [], "by_status": {}, "by_tool": [], "subagent_tokens": 0}));
    };

    let starts = rows(c, "SELECT e.id, e.uid, e.ts_ms, e.day, e.session, e.actor, e.name, e.input, e.ok,
            (SELECT p.id FROM events p WHERE p.kind='prompt' AND p.session=e.session AND (p.ts_ms<e.ts_ms OR (p.ts_ms=e.ts_ms AND p.id<=e.id)) ORDER BY p.ts_ms DESC, p.id DESC LIMIT 1) request_id,
            (SELECT p.day FROM events p WHERE p.kind='prompt' AND p.session=e.session AND (p.ts_ms<e.ts_ms OR (p.ts_ms=e.ts_ms AND p.id<=e.id)) ORDER BY p.ts_ms DESC, p.id DESC LIMIT 1) request_day
        FROM events e WHERE e.kind='tool_call' AND e.day>=?1 AND e.day<=?2 AND e.input LIKE ?3 ORDER BY e.ts_ms, e.id", &[&f, &t, &format!("%\"{flag}\"%")])?;

    // Notices may arrive after the range ends, so they are read from its start onward.
    let raw = rows(c, "SELECT ts_ms, day, session, output FROM events WHERE kind='system_notice' AND day>=?1 AND output LIKE ?2 ORDER BY ts_ms, id", &[&f, &format!("%<{ntag}>%")])?;
    let mut seen: HashMap<(String, String), ()> = HashMap::new();
    let mut notices: Vec<Notice> = Vec::new();
    for r in raw {
        let text = r["output"].as_str().unwrap_or("");
        let usage = tag(text, "usage").unwrap_or_default();
        let n = Notice {
            ts_ms: r["ts_ms"].as_i64().unwrap_or(0), day: r["day"].as_str().unwrap_or("").into(), session: r["session"].as_str().unwrap_or("").into(),
            task_id: tag(text, "task-id").unwrap_or_default(), tool_use_id: tag(text, "tool-use-id").unwrap_or_default(),
            status: tag(text, "status").unwrap_or_default(), summary: tag(text, "summary").unwrap_or_default(), output_file: tag(text, "output-file").unwrap_or_default(),
            tokens: int(tag(&usage, "subagent_tokens")), tool_uses: int(tag(&usage, "tool_uses")), duration_ms: int(tag(&usage, "duration_ms")),
        };
        // The same notice can arrive from both the hook and the transcript: keep the earliest of each (task, status).
        if seen.insert((n.task_id.clone(), n.status.clone()), ()).is_some() && !n.task_id.is_empty() { continue; }
        notices.push(n);
    }

    let mut by_use: HashMap<&str, Vec<&Notice>> = HashMap::new();
    for n in &notices { if !n.tool_use_id.is_empty() { by_use.entry(n.tool_use_id.as_str()).or_default().push(n); } }

    let (mut tasks, mut matched_ids, mut by_status, mut by_tool) = (Vec::new(), std::collections::HashSet::new(), BTreeMap::<String, i64>::new(), BTreeMap::<String, i64>::new());
    let mut tokens = 0i64;
    for s in &starts {
        let input: Value = serde_json::from_str(s["input"].as_str().unwrap_or("")).unwrap_or(Value::Null);
        if input.get(&flag) != Some(&Value::Bool(true)) { continue; }
        let name = s["name"].as_str().unwrap_or("").to_string();
        *by_tool.entry(name.clone()).or_default() += 1;
        let uid = s["uid"].as_str().unwrap_or("");
        let started = s["ts_ms"].as_i64().unwrap_or(0);
        let notes = by_use.get(uid).cloned().unwrap_or_default();
        let last = notes.last();
        let status = if s["ok"].as_i64() == Some(0) { "failed_to_start".to_string() } else { last.map(|n| n.status.clone()).filter(|x| !x.is_empty()).unwrap_or_else(|| "no_notice".into()) };
        *by_status.entry(status.clone()).or_default() += 1;
        for n in &notes { matched_ids.insert((n.task_id.clone(), n.status.clone())); }
        // Tokens: each notice reports the agent's total so far, so the latest one is the figure; never summed across notices.
        if let Some(tk) = last.and_then(|n| n.tokens) { tokens += tk; }
        let what = input.get("description").and_then(|v| v.as_str()).or_else(|| input.get("command").and_then(|v| v.as_str())).unwrap_or("");
        tasks.push(json!({
            "id": s["id"], "tool": name, "actor": s["actor"], "session": s["session"], "started_ms": started, "day": s["day"],
            "what": what.chars().take(200).collect::<String>(), "status": status,
            "task_id": last.map(|n| n.task_id.clone()), "summary": last.map(|n| n.summary.clone()), "output_file": last.map(|n| n.output_file.clone()),
            "notice_ms": last.map(|n| n.ts_ms), "waited_ms": last.map(|n| (n.ts_ms - started).max(0)),
            "reported_ms": last.and_then(|n| n.duration_ms), "tokens": last.and_then(|n| n.tokens), "tool_uses": last.and_then(|n| n.tool_uses),
            "notices": notes.len(), "request_id": s["request_id"], "request_day": s["request_day"],
        }));
    }
    tasks.sort_by(|a, b| b["started_ms"].as_i64().cmp(&a["started_ms"].as_i64()));
    let total = tasks.len();
    tasks.truncate(MAX_TASKS);

    // Notices inside the range whose start is not in the log (started before logging began, or on an earlier day).
    let mut unmatched: Vec<Value> = notices.iter().filter(|n| n.day.as_str() <= t.as_str() && !matched_ids.contains(&(n.task_id.clone(), n.status.clone())))
        .map(|n| json!({"ts_ms": n.ts_ms, "day": n.day, "session": n.session, "task_id": n.task_id, "status": n.status, "summary": n.summary, "tokens": n.tokens})).collect();
    unmatched.reverse();
    let unmatched_total = unmatched.len();
    unmatched.truncate(MAX_UNMATCHED);

    Ok(json!({
        "from": f, "to": t, "days": days, "configured": true, "total": total, "tasks": tasks, "by_status": by_status,
        "by_tool": by_tool.into_iter().map(|(k, v)| json!({"tool": k, "count": v})).collect::<Vec<_>>(),
        "subagent_tokens": tokens, "unmatched": unmatched, "unmatched_total": unmatched_total,
    }))
}
