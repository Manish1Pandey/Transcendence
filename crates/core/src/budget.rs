//! Budget guardrails: a limit per day or per task (the current request) on tokens or tool calls. Reaching
//! `warn_at` of a limit warns once; reaching the limit blocks further tool calls when the budget's action is
//! `block`. Nothing is limited unless a budget file exists. Token counts come from imported transcripts, so they are
//! only as fresh as the last import; tool-call counts are live. How a block or warning is handed to the agent is
//! data in the agent profile (`[guard]`), not code.
use crate::events::{self, Ev, Redactor};
use crate::profile::{home_dir, Profile};
use anyhow::Result;
use rusqlite::{params, Connection};
use serde::Deserialize;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

const MAX_EVENTS: usize = 50;
const MAX_TASKS: usize = 10;

#[derive(Deserialize, Clone)]
pub struct Budget {
    pub name: String,
    pub scope: String,
    pub measure: String,
    pub limit: i64,
    pub warn_at: Option<f64>,
    #[serde(default = "block")]
    pub action: String,
}
fn block() -> String { "block".into() }

#[derive(Deserialize)]
struct File {
    #[serde(default)]
    budget: Vec<Budget>,
}

/// The file in use: the project's, else the user's, else none.
pub fn path(root: &Path) -> Option<PathBuf> {
    [crate::profile::project_dir(root).join("budget.toml"), home_dir().join("budget.toml")].into_iter().find(|p| p.is_file())
}

pub fn load(root: &Path) -> Result<Vec<Budget>> {
    let Some(p) = path(root) else { return Ok(vec![]) };
    let f: File = toml::from_str(&std::fs::read_to_string(&p)?).map_err(|e| anyhow::anyhow!("{} is not valid: {e}", p.display()))?;
    let mut seen = std::collections::HashSet::new();
    for b in &f.budget {
        anyhow::ensure!(!b.name.trim().is_empty(), "{}: a budget needs a name", p.display());
        anyhow::ensure!(seen.insert(b.name.clone()), "{}: two budgets are called '{}'", p.display(), b.name);
        anyhow::ensure!(["day", "task"].contains(&b.scope.as_str()), "{}: '{}' scope must be day or task", p.display(), b.name);
        anyhow::ensure!(["tokens", "tool_calls"].contains(&b.measure.as_str()), "{}: '{}' measure must be tokens or tool_calls", p.display(), b.name);
        anyhow::ensure!(["block", "warn"].contains(&b.action.as_str()), "{}: '{}' action must be block or warn", p.display(), b.name);
        anyhow::ensure!(b.limit > 0, "{}: '{}' limit must be above 0", p.display(), b.name);
        if let Some(w) = b.warn_at { anyhow::ensure!(w > 0.0 && w < 1.0, "{}: '{}' warn_at must be between 0 and 1", p.display(), b.name); }
    }
    Ok(f.budget)
}

impl Budget {
    fn warn_at(&self) -> f64 { self.warn_at.unwrap_or(0.8) }
    fn state(&self, used: i64) -> &'static str {
        if used >= self.limit { "over" } else if used as f64 >= self.limit as f64 * self.warn_at() { "warn" } else { "ok" }
    }
}

struct Period { used: i64, as_of_ms: Option<i64>, key: String }

/// Usage of one budget for `day`, or for the current request of `session` (the latest prompt and everything after it).
fn usage(c: &Connection, b: &Budget, day: &str, session: Option<&str>) -> Result<Period> {
    let (filter, key): (String, String) = if b.scope == "day" {
        (format!("day='{}'", day.replace('\'', "")), day.to_string())
    } else {
        let Some(s) = session else { return Ok(Period { used: 0, as_of_ms: None, key: String::new() }) };
        let p: Option<(i64, i64)> = c.query_row("SELECT id, ts_ms FROM events WHERE kind='prompt' AND session=?1 ORDER BY ts_ms DESC, id DESC LIMIT 1", [s], |r| Ok((r.get(0)?, r.get(1)?))).ok();
        let Some((pid, pts)) = p else { return Ok(Period { used: 0, as_of_ms: None, key: String::new() }) };
        (format!("session='{}' AND ts_ms>={pts}", s.replace('\'', "")), pid.to_string())
    };
    let (used, as_of): (i64, Option<i64>) = if b.measure == "tool_calls" {
        c.query_row(&format!("SELECT COUNT(*), MAX(ts_ms) FROM events WHERE kind='tool_call' AND {filter}"), [], |r| Ok((r.get(0)?, r.get(1)?)))?
    } else {
        c.query_row(&format!("SELECT COALESCE(SUM(COALESCE(tin,0)+COALESCE(tout,0)),0), MAX(CASE WHEN COALESCE(tin,0)+COALESCE(tout,0)>0 THEN ts_ms END) FROM events WHERE {filter}"), [], |r| Ok((r.get(0)?, r.get(1)?)))?
    };
    Ok(Period { used, as_of_ms: if b.measure == "tokens" { as_of } else { None }, key })
}

fn reason(b: &Budget, used: i64, over: bool) -> String {
    let what = if b.measure == "tokens" { "tokens" } else { "tool calls" };
    let per = if b.scope == "day" { "today" } else { "for this request" };
    if over && b.action == "warn" {
        format!("Transcendence budget '{}': the limit of {} {what} is reached ({used} used {per}). This budget only warns; nothing is blocked.", b.name, b.limit)
    } else if over {
        format!("Transcendence budget '{}' reached: {used} of {} {what} used {per}. Tool calls are blocked until the budget is raised or a new {} starts.", b.name, b.limit, if b.scope == "day" { "day" } else { "request" })
    } else {
        format!("Transcendence budget '{}': {used} of {} {what} used {per} ({}% warning).", b.name, b.limit, (b.warn_at() * 100.0).round())
    }
}

/// Called by the hook before a tool call is recorded. Returns the text to print for the agent, if any. A warning is
/// printed once per budget per day or request; a block is printed every time the agent tries.
pub fn guard(c: &Connection, r: &Redactor, p: &Profile, root: &Path, session: &str, now_ms: i64) -> Result<Option<String>> {
    let Some(g) = &p.guard else { return Ok(None) };
    let budgets = load(root)?;
    if budgets.is_empty() { return Ok(None); }
    let day = events::local_day(now_ms);
    let mut deny: Option<String> = None;
    let mut warns: Vec<String> = vec![];
    for b in &budgets {
        let u = usage(c, b, &day, Some(session))?;
        if u.key.is_empty() { continue; }
        let state = b.state(u.used);
        if state == "ok" { continue; }
        let blocking = state == "over" && b.action == "block";
        let text = reason(b, u.used, state == "over");
        let (uid, kind_state) = if blocking { (format!("budget:{}:{}:{session}:block:{now_ms}", b.name, u.key), "block") } else { (format!("budget:{}:{}:{session}:{}", b.name, u.key, state), if state == "over" { "over" } else { "warn" }) };
        let fresh = blocking || !c.prepare("SELECT 1 FROM events WHERE uid=?1")?.exists([&uid])?;
        if fresh {
            events::put(c, r, &Ev { uid, ts_ms: now_ms, session: session.into(), actor: "system".into(), kind: "budget".into(), name: b.name.clone(), output: text.clone(), source: "guard".into(),
                meta: json!({"state": kind_state, "scope": b.scope, "measure": b.measure, "used": u.used, "limit": b.limit}), ..Default::default() }, false)?;
        }
        if blocking { deny.get_or_insert(text); } else if fresh { warns.push(text); }
    }
    let fill = |tpl: &str, text: &str| tpl.replace("{reason}", &Value::String(text.to_string()).to_string());
    Ok(match (deny, warns.is_empty()) {
        (Some(t), _) => Some(fill(&g.deny, &t)),
        (None, false) => g.warn.as_ref().map(|w| fill(w, &warns.join(" "))),
        _ => None,
    })
}

pub fn overview(c: &Connection, root: &Path, to: &str, days: i64) -> Result<Value> {
    let days = days.clamp(1, 90);
    let end = chrono::NaiveDate::parse_from_str(to, "%Y-%m-%d").map_err(|_| anyhow::anyhow!("bad day: {to}"))?;
    let (f, t) = ((end - chrono::Duration::days(days - 1)).format("%Y-%m-%d").to_string(), end.format("%Y-%m-%d").to_string());
    let file = path(root);
    let budgets = load(root)?;
    let mut list = vec![];
    for b in &budgets {
        let mut j = json!({"name": b.name, "scope": b.scope, "measure": b.measure, "limit": b.limit, "warn_at": b.warn_at(), "action": b.action});
        if b.scope == "day" {
            let u = usage(c, b, &t, None)?;
            j["used"] = json!(u.used); j["state"] = json!(b.state(u.used)); j["as_of_ms"] = json!(u.as_of_ms);
        } else {
            // One entry per request of the selected day, heaviest first.
            let mut st = c.prepare("SELECT id, session, ts_ms, substr(COALESCE(input,''),1,120) FROM events WHERE kind='prompt' AND day=?1 ORDER BY ts_ms")?;
            let ps: Vec<(i64, String, i64, String)> = st.query_map([&t], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))?.flatten().collect();
            let mut tasks = vec![];
            for (i, (id, sess, ts, text)) in ps.iter().enumerate() {
                let next = ps.iter().skip(i + 1).find(|x| x.1 == *sess).map(|x| x.2);
                let filter = format!("session=?1 AND ts_ms>=?2 AND (?3 IS NULL OR ts_ms<?3)");
                let (used, as_of): (i64, Option<i64>) = if b.measure == "tool_calls" {
                    c.query_row(&format!("SELECT COUNT(*), NULL FROM events WHERE kind='tool_call' AND {filter}"), params![sess, ts, next], |r| Ok((r.get(0)?, r.get(1)?)))?
                } else {
                    c.query_row(&format!("SELECT COALESCE(SUM(COALESCE(tin,0)+COALESCE(tout,0)),0), MAX(CASE WHEN COALESCE(tin,0)+COALESCE(tout,0)>0 THEN ts_ms END) FROM events WHERE {filter}"), params![sess, ts, next], |r| Ok((r.get(0)?, r.get(1)?)))?
                };
                tasks.push((used, json!({"request_id": id, "request_day": t, "text": text, "session": sess, "used": used, "state": b.state(used), "as_of_ms": as_of})));
            }
            tasks.sort_by(|a, b| b.0.cmp(&a.0));
            let total = tasks.len();
            j["tasks"] = json!(tasks.into_iter().take(MAX_TASKS).map(|x| x.1).collect::<Vec<_>>());
            j["tasks_total"] = json!(total);
        }
        list.push(j);
    }
    let evs = events::rows(c, "SELECT ts_ms, day, session, name, output, meta FROM events WHERE kind='budget' AND day>=?1 AND day<=?2 ORDER BY ts_ms DESC, id DESC LIMIT 500", &[&f, &t])?;
    let total = evs.len();
    let recent: Vec<Value> = evs.into_iter().take(MAX_EVENTS).map(|e| {
        let m: Value = e["meta"].as_str().and_then(|s| serde_json::from_str(s).ok()).unwrap_or(Value::Null);
        json!({"ts_ms": e["ts_ms"], "day": e["day"], "session": e["session"], "name": e["name"], "state": m["state"], "used": m["used"], "limit": m["limit"], "scope": m["scope"], "measure": m["measure"], "text": e["output"]})
    }).collect();
    Ok(json!({"from": f, "to": t, "days": days,
        "file": file.as_ref().map(|p| p.display().to_string()),
        "suggested_file": crate::profile::project_dir(root).join("budget.toml").display().to_string(),
        "budgets": list, "events": recent, "events_total": total,
        "not_available": ["Money budgets: spend needs prices for every model used, so only tokens and tool calls can be limited.",
            "Token counts are as of the last transcript import; a token budget can overshoot until the next import."]}))
}
