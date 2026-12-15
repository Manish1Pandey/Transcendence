//! Related items for hooks: which hooks the agent is configured to run, and the log of every time Transcendence's own
//! hook fired. What other hooks did (their exit status, what they blocked) is not visible to Transcendence and is not guessed.
use crate::events::{rows, Redactor};
use crate::profile::{self, expand};
use anyhow::Result;
use rusqlite::Connection;
use serde_json::{json, Value};

const MAX_FIRINGS: i64 = 200;

fn ours(entry: &Value, marker: &str) -> bool {
    entry.get("hooks").and_then(|h| h.as_array()).is_some_and(|a| a.iter().any(|h| h.get("command").and_then(|c| c.as_str()).is_some_and(|c| c.contains(marker))))
}

/// The hooks each known agent has configured in its own settings file, and which of Transcendence's are missing.
pub fn config() -> Result<Value> {
    let red = Redactor::load(Some(&profile::home_dir()))?;
    let mut out = vec![];
    for p in profile::all()? {
        let path = expand(&p.config.file);
        let file = path.display().to_string();
        let text = match std::fs::read_to_string(&path) {
            Ok(t) => t,
            Err(_) => { out.push(json!({"profile": p.name, "file": file, "status": "not_found", "events": [], "not_connected": p.config.events})); continue; }
        };
        let v: Value = match serde_json::from_str(&text) {
            Ok(v) => v,
            Err(e) => { out.push(json!({"profile": p.name, "file": file, "status": "invalid", "error": e.to_string(), "events": [], "not_connected": p.config.events})); continue; }
        };
        let mut events = vec![];
        let mut connected = std::collections::HashSet::new();
        if let Some(h) = v.get(&p.config.hooks_key).and_then(|h| h.as_object()) {
            for (ev, list) in h {
                let entries: Vec<Value> = list.as_array().into_iter().flatten().map(|e| {
                    let cmds: Vec<String> = e.get("hooks").and_then(|h| h.as_array()).into_iter().flatten()
                        .filter_map(|h| h.get("command").and_then(|c| c.as_str())).map(|c| red.clean(c)).collect();
                    let mine = ours(e, &p.config.marker);
                    if mine { connected.insert(ev.clone()); }
                    json!({"matcher": e.get("matcher").and_then(|m| m.as_str()), "commands": cmds, "ours": mine})
                }).collect();
                events.push(json!({"event": ev, "entries": entries}));
            }
        }
        let missing: Vec<&String> = p.config.events.iter().filter(|e| !connected.contains(*e)).collect();
        out.push(json!({"profile": p.name, "file": file, "status": "ok", "events": events, "not_connected": missing}));
    }
    Ok(json!({"profiles": out}))
}

/// How often Transcendence's hook fired in a range, per hook event, plus the latest firings with the request each belongs to.
pub fn firings(c: &Connection, to: &str, days: i64, limit: i64) -> Result<Value> {
    let days = days.clamp(1, 90);
    let end = chrono::NaiveDate::parse_from_str(to, "%Y-%m-%d").map_err(|_| anyhow::anyhow!("bad day: {to}"))?;
    let (f, t) = ((end - chrono::Duration::days(days - 1)).format("%Y-%m-%d").to_string(), end.format("%Y-%m-%d").to_string());
    let limit = limit.clamp(1, MAX_FIRINGS);
    let by_event = rows(c, "SELECT profile, event, COUNT(*) count, MAX(ts_ms) last_ms FROM hook_firings WHERE day>=?1 AND day<=?2 GROUP BY profile, event ORDER BY COUNT(*) DESC", &[&f, &t])?;
    let total: i64 = c.query_row("SELECT COUNT(*) FROM hook_firings WHERE day>=?1 AND day<=?2", rusqlite::params![f, t], |r| r.get(0))?;
    let first_ms: Option<i64> = c.query_row("SELECT MIN(ts_ms) FROM hook_firings", [], |r| r.get(0)).ok().flatten();
    let recent = rows(c, "SELECT h.id, h.ts_ms, h.day, h.profile, h.event, h.session, h.tool,
            (SELECT p.id FROM events p WHERE p.kind='prompt' AND p.session=h.session AND p.ts_ms<=h.ts_ms ORDER BY p.ts_ms DESC, p.id DESC LIMIT 1) request_id,
            (SELECT p.day FROM events p WHERE p.kind='prompt' AND p.session=h.session AND p.ts_ms<=h.ts_ms ORDER BY p.ts_ms DESC, p.id DESC LIMIT 1) request_day
        FROM hook_firings h WHERE h.day>=?1 AND h.day<=?2 ORDER BY h.ts_ms DESC, h.id DESC LIMIT ?3", &[&f, &t, &limit])?;
    let n = |sql: &str| -> i64 { c.query_row(sql, rusqlite::params![f, t], |r| r.get(0)).unwrap_or(0) };
    let never = n("SELECT COUNT(*) FROM events WHERE kind='tool_call' AND abandoned=1 AND day>=?1 AND day<=?2");
    let calls = n("SELECT COUNT(*) FROM events WHERE kind='tool_call' AND day>=?1 AND day<=?2");
    Ok(json!({"from": f, "to": t, "days": days, "total": total, "first_ms": first_ms, "by_event": by_event, "recent": recent,
        "never_reported": never, "tool_calls": calls}))
}
