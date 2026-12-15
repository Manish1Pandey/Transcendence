//! Event log: one row per thing any actor did. Redacts before storing. Local only.
use anyhow::Result;
use chrono::{Local, TimeZone};
use regex::Regex;
use rusqlite::{params, Connection};
use serde::Deserialize;
use serde_json::{json, Value};
use std::path::Path;

#[derive(Deserialize)]
struct RedactCfg {
    max_chars: usize,
    #[serde(default)]
    card_luhn: bool,
    #[serde(default)]
    pattern: Vec<Pat>,
}
#[derive(Deserialize)]
struct Pat {
    name: String,
    regex: String,
}

pub struct Redactor {
    max: usize,
    luhn: bool,
    pats: Vec<(String, Regex)>,
    card: Regex,
}

impl Redactor {
    pub fn load(root: Option<&Path>) -> Result<Redactor> {
        let user = root.map(|r| r.join("redact.toml")).filter(|p| p.is_file());
        let src = match user {
            Some(p) => std::fs::read_to_string(p)?,
            None => include_str!("../config/redact.toml").to_string(),
        };
        let c: RedactCfg = toml::from_str(&src)?;
        let pats = c.pattern.into_iter().map(|p| Regex::new(&p.regex).map(|r| (p.name, r))).collect::<Result<Vec<_>, _>>()?;
        Ok(Redactor { max: c.max_chars, luhn: c.card_luhn, pats, card: Regex::new(r"\b\d(?:[ -]?\d){12,18}\b")? })
    }

    /// Secrets and card numbers masked, no length limit.
    pub fn scrub(&self, s: &str) -> String {
        let mut out = s.to_string();
        for (n, r) in &self.pats {
            out = r.replace_all(&out, format!("[REDACTED:{n}]").as_str()).to_string();
        }
        if self.luhn {
            out = self.card.replace_all(&out, |c: &regex::Captures| {
                let d: Vec<u32> = c[0].chars().filter_map(|x| x.to_digit(10)).collect();
                if (13..=19).contains(&d.len()) && luhn(&d) { "[REDACTED:card]".to_string() } else { c[0].to_string() }
            }).to_string();
        }
        out
    }

    pub fn clean(&self, s: &str) -> String {
        let mut out = self.scrub(s);
        if out.chars().count() > self.max {
            out = out.chars().take(self.max).collect::<String>() + "…[truncated]";
        }
        out
    }
}

fn luhn(d: &[u32]) -> bool {
    let mut sum = 0;
    for (i, x) in d.iter().rev().enumerate() {
        let mut v = *x;
        if i % 2 == 1 { v *= 2; if v > 9 { v -= 9; } }
        sum += v;
    }
    sum % 10 == 0
}

#[derive(Default, Clone)]
pub struct Ev {
    pub uid: String,
    pub ts_ms: i64,
    pub session: String,
    pub actor: String,
    pub parent: String,
    pub kind: String,
    pub name: String,
    pub project: String,
    pub input: String,
    pub output: String,
    pub ok: Option<bool>,
    pub ms: Option<i64>,
    pub tin: i64,
    pub tout: i64,
    pub tcache: i64,
    pub model: String,
    pub source: String,
    pub meta: Value,
}

pub fn local_day(ts_ms: i64) -> String {
    Local.timestamp_millis_opt(ts_ms).single().map(|d| d.format("%Y-%m-%d").to_string()).unwrap_or_default()
}

pub fn open(path: &Path) -> Result<Connection> {
    if let Some(p) = path.parent() { std::fs::create_dir_all(p)?; }
    let c = Connection::open(path)?;
    c.busy_timeout(std::time::Duration::from_millis(200))?;
    c.execute_batch(
        "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;
         CREATE TABLE IF NOT EXISTS events(
           id INTEGER PRIMARY KEY, uid TEXT UNIQUE, ts_ms INTEGER, day TEXT, session TEXT, actor TEXT, parent TEXT,
           kind TEXT, name TEXT, project TEXT, input TEXT, output TEXT, ok INTEGER, ms INTEGER,
           tin INTEGER, tout INTEGER, tcache INTEGER, model TEXT, source TEXT, meta TEXT, done INTEGER DEFAULT 1);
         CREATE INDEX IF NOT EXISTS ev_day ON events(day, ts_ms);
         CREATE INDEX IF NOT EXISTS ev_session ON events(session, ts_ms);
         CREATE INDEX IF NOT EXISTS ev_running ON events(done) WHERE done=0;
         CREATE TABLE IF NOT EXISTS hook_firings(id INTEGER PRIMARY KEY, ts_ms INTEGER, day TEXT, profile TEXT, event TEXT, session TEXT, tool TEXT);
         CREATE INDEX IF NOT EXISTS hf_day ON hook_firings(day, ts_ms);
         CREATE TABLE IF NOT EXISTS config_snapshots(id INTEGER PRIMARY KEY, path TEXT, hash TEXT, bytes INTEGER, seen_ms INTEGER);
         CREATE INDEX IF NOT EXISTS cs_path ON config_snapshots(path, id);
         CREATE TABLE IF NOT EXISTS network(
           id INTEGER PRIMARY KEY, ts_ms INTEGER, day TEXT, kind TEXT, method TEXT, path TEXT, query TEXT, status INTEGER,
           ms INTEGER, req_bytes INTEGER, resp_bytes INTEGER, conn TEXT, req_headers TEXT, resp_headers TEXT,
           req_body TEXT, resp_body TEXT, truncated INTEGER DEFAULT 0, note TEXT);
         CREATE INDEX IF NOT EXISTS net_day ON network(day, ts_ms);",
    )?;
    // Migration: older databases lack `abandoned` (a tool call that never reported back).
    let has: bool = c.prepare("SELECT 1 FROM pragma_table_info('events') WHERE name='abandoned'")?.exists([])?;
    if !has {
        c.execute_batch("ALTER TABLE events ADD COLUMN abandoned INTEGER DEFAULT 0;")?;
    }
    Ok(c)
}

/// Insert or replace one event. `running` = a tool call that has started but not finished.
pub fn put(c: &Connection, r: &Redactor, e: &Ev, running: bool) -> Result<()> {
    c.execute(
        "INSERT INTO events(uid,ts_ms,day,session,actor,parent,kind,name,project,input,output,ok,ms,tin,tout,tcache,model,source,meta,done)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18,?19,?20)
         ON CONFLICT(uid) DO UPDATE SET output=CASE WHEN excluded.output!='' THEN excluded.output ELSE output END,
           ok=COALESCE(excluded.ok,ok), ms=COALESCE(excluded.ms,ms), done=MIN(done,excluded.done),
           tin=MAX(tin,excluded.tin), tout=MAX(tout,excluded.tout), tcache=MAX(tcache,excluded.tcache)",
        params![e.uid, e.ts_ms, local_day(e.ts_ms), e.session, e.actor, e.parent, e.kind, e.name, e.project,
            r.clean(&e.input), r.clean(&e.output), e.ok, e.ms, e.tin, e.tout, e.tcache, e.model, e.source, e.meta.to_string(), if running { 0 } else { 1 }],
    )?;
    Ok(())
}

/// Mark a started tool call finished (or insert it if its start was never seen).
pub fn finish(c: &Connection, r: &Redactor, e: &Ev) -> Result<()> {
    let start: Option<i64> = c.query_row("SELECT ts_ms FROM events WHERE uid=?1", [&e.uid], |x| x.get(0)).ok();
    let computed = start.map(|s| (e.ts_ms - s).max(0));
    let mut f = e.clone();
    f.ms = e.ms.or(computed); // the agent's own duration is more accurate than timestamp subtraction
    if start.is_none() { return put(c, r, &f, false); }
    c.execute("UPDATE events SET output=?2, ok=?3, ms=?4, done=1, abandoned=0 WHERE uid=?1", params![e.uid, r.clean(&e.output), e.ok, f.ms])?;
    Ok(())
}

pub(crate) fn rows(c: &Connection, sql: &str, p: &[&dyn rusqlite::ToSql]) -> Result<Vec<Value>> {
    let mut st = c.prepare(sql)?;
    let n = st.column_count();
    let names: Vec<String> = (0..n).map(|i| st.column_name(i).unwrap().to_string()).collect();
    let out = st.query_map(p, |r| {
        let mut o = serde_json::Map::new();
        for (i, k) in names.iter().enumerate() {
            let v: rusqlite::types::Value = r.get(i)?;
            o.insert(k.clone(), match v {
                rusqlite::types::Value::Null => Value::Null,
                rusqlite::types::Value::Integer(x) => json!(x),
                rusqlite::types::Value::Real(x) => json!(x),
                rusqlite::types::Value::Text(x) => json!(x),
                rusqlite::types::Value::Blob(_) => Value::Null,
            });
        }
        Ok(Value::Object(o))
    })?.flatten().collect();
    Ok(out)
}

/// Filters for listing one day's events. Everything optional; `actor` matches by prefix (`subagent` matches every subagent).
#[derive(Default, Clone)]
pub struct ListFilter<'a> {
    pub session: Option<&'a str>,
    pub kind: Option<&'a str>,
    pub actor: Option<&'a str>,
    pub from_ms: Option<i64>,
    pub to_ms: Option<i64>,
    /// Resume after this (ts_ms, id): the cursor returned as `next` by the previous page.
    pub after: Option<(i64, i64)>,
    pub limit: i64,
    /// Newest first. The cursor then continues backwards in time instead of forwards.
    pub newest_first: bool,
    /// Only events that carry text (for reasoning: the blocks whose text was actually stored).
    pub with_text: bool,
}

pub fn list(c: &Connection, day: &str, f: &ListFilter) -> Result<Value> {
    let s = f.session.unwrap_or("%");
    let k = f.kind.unwrap_or("%");
    let a = match f.actor { Some(x) => format!("{}%", x.replace('%', "").replace('_', "")), None => "%".to_string() };
    let (from, to) = (f.from_ms.unwrap_or(i64::MIN), f.to_ms.unwrap_or(i64::MAX));
    let (a_ts, a_id) = f.after.unwrap_or(if f.newest_first { (i64::MAX, i64::MAX) } else { (i64::MIN, i64::MIN) });
    let (past, order) = if f.newest_first { ("(ts_ms<?7 OR (ts_ms=?7 AND id<?8))", "ORDER BY ts_ms DESC,id DESC") } else { ("(ts_ms>?7 OR (ts_ms=?7 AND id>?8))", "ORDER BY ts_ms,id") };
    let limit = f.limit.clamp(1, 5000);
    let where_ = format!("day=?1 AND session LIKE ?2 AND kind LIKE ?3 AND actor LIKE ?4 AND ts_ms>=?5 AND ts_ms<?6{}", if f.with_text { " AND length(input)>0" } else { "" });
    let total: i64 = c.query_row(&format!("SELECT COUNT(*) FROM events WHERE {where_}"), params![day, s, k, a, from, to], |r| r.get(0))?;
    let items = rows(c, &format!("SELECT id,uid,ts_ms,session,actor,kind,name,project,substr(input,1,300) input,substr(output,1,300) output,length(input) input_len,length(output) output_len,ok,ms,tin,tout,tcache,model,source,done,abandoned
        FROM events WHERE {where_} AND {past} {order} LIMIT ?9"), &[&day, &s, &k, &a, &from, &to, &a_ts, &a_id, &(limit + 1)])?;
    // One row of lookahead: a cursor only when another page really exists.
    let more = items.len() as i64 > limit;
    let items: Vec<Value> = items.into_iter().take(limit as usize).collect();
    let next = if more { items.last().map(|l| json!({"ts_ms": l["ts_ms"], "id": l["id"]})) } else { None };
    Ok(json!({"day": day, "total": total, "items": items, "next": next}))
}

/// Events and errors per local hour (00-23) of a day: shows where activity happened and where nothing was captured.
pub fn hours(c: &Connection, day: &str) -> Result<Value> {
    let mut ev = [0i64; 24];
    let mut er = [0i64; 24];
    let mut st = c.prepare("SELECT ts_ms, ok FROM events WHERE day=?1")?;
    let it = st.query_map(params![day], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, Option<i64>>(1)?)))?;
    for row in it.flatten() {
        if let Some(d) = Local.timestamp_millis_opt(row.0).single() {
            use chrono::Timelike;
            let h = d.hour() as usize;
            ev[h] += 1;
            if row.1 == Some(0) { er[h] += 1; }
        }
    }
    let items: Vec<Value> = (0..24).map(|h| json!({"hour": h, "events": ev[h], "errors": er[h]})).collect();
    Ok(json!({"day": day, "items": items}))
}

/// Per-day rollup: counts, tokens, tools, errors, sessions, time range.
pub fn day_summary(c: &Connection, day: &str) -> Result<Value> {
    let one = rows(c, "SELECT COUNT(*) events, COUNT(DISTINCT session) sessions, COALESCE(SUM(tin),0) tokens_in, COALESCE(SUM(tout),0) tokens_out,
        COALESCE(SUM(tcache),0) tokens_cache, SUM(kind='prompt') prompts, SUM(kind='tool_call') tool_calls, SUM(ok=0) errors, SUM(abandoned=1) abandoned,
        SUM(kind='thinking') thinking_blocks, SUM(kind='thinking' AND input!='') thinking_with_text, MIN(ts_ms) first_ms, MAX(ts_ms) last_ms
        FROM events WHERE day=?1", &[&day])?;
    let tools = rows(c, "SELECT name, COUNT(*) calls, SUM(ok=0) errors, CAST(AVG(ms) AS INTEGER) avg_ms FROM events WHERE day=?1 AND kind='tool_call' GROUP BY name ORDER BY calls DESC LIMIT 15", &[&day])?;
    // By role (user / agent / subagent / system); individual agents are listed by `actors()`.
    let actors = rows(c, "SELECT CASE WHEN actor LIKE 'subagent%' THEN 'subagent' ELSE actor END actor, COUNT(*) events, COUNT(DISTINCT actor) agents,
        COALESCE(SUM(tin),0) tokens_in, COALESCE(SUM(tout),0) tokens_out FROM events WHERE day=?1 GROUP BY 1 ORDER BY events DESC", &[&day])?;
    Ok(json!({"day": day, "totals": one.first().cloned().unwrap_or(Value::Null), "tools": tools, "actors": actors}))
}

/// Token ledger over `days` calendar days ending at `to` (inclusive). Only what the log recorded:
/// no prices are stored, so no cost is shown; `cache` is cached-input tokens as the agent reported them.
pub fn ledger(c: &Connection, to: &str, days: i64) -> Result<Value> {
    let days = days.clamp(1, 90);
    let end = chrono::NaiveDate::parse_from_str(to, "%Y-%m-%d").map_err(|_| anyhow::anyhow!("bad day: {to}"))?;
    let start = end - chrono::Duration::days(days - 1);
    let (f, t) = (start.format("%Y-%m-%d").to_string(), end.format("%Y-%m-%d").to_string());
    let sums = "COALESCE(SUM(tin),0) tokens_in, COALESCE(SUM(tout),0) tokens_out, COALESCE(SUM(tcache),0) tokens_cache";
    let totals = rows(c, &format!("SELECT {sums}, COUNT(*) events, SUM((COALESCE(tin,0)+COALESCE(tout,0)+COALESCE(tcache,0))>0) with_tokens, COUNT(DISTINCT session) sessions FROM events WHERE day>=?1 AND day<=?2"), &[&f, &t])?;
    let per_day = rows(c, &format!("SELECT day, {sums} FROM events WHERE day>=?1 AND day<=?2 GROUP BY day"), &[&f, &t])?;
    let by_day: Vec<Value> = (0..days).map(|i| {
        let d = (start + chrono::Duration::days(i)).format("%Y-%m-%d").to_string();
        let r = per_day.iter().find(|r| r["day"] == d.as_str());
        let g = |k: &str| r.and_then(|r| r[k].as_i64()).unwrap_or(0);
        json!({"day": d, "tokens_in": g("tokens_in"), "tokens_out": g("tokens_out"), "tokens_cache": g("tokens_cache")})
    }).collect();
    let by_model = rows(c, &format!("SELECT COALESCE(NULLIF(model,''),'unknown') model, {sums}, COUNT(*) events FROM events WHERE day>=?1 AND day<=?2 AND (COALESCE(tin,0)+COALESCE(tout,0)+COALESCE(tcache,0))>0 GROUP BY 1 ORDER BY COALESCE(SUM(tin),0)+COALESCE(SUM(tout),0) DESC LIMIT 20"), &[&f, &t])?;
    let by_role = rows(c, &format!("SELECT CASE WHEN actor LIKE 'subagent%' THEN 'subagent' ELSE actor END role, {sums}, COUNT(DISTINCT actor) agents FROM events WHERE day>=?1 AND day<=?2 AND (COALESCE(tin,0)+COALESCE(tout,0)+COALESCE(tcache,0))>0 GROUP BY 1 ORDER BY COALESCE(SUM(tin),0)+COALESCE(SUM(tout),0) DESC"), &[&f, &t])?;
    let by_session = rows(c, &format!("SELECT session, MAX(project) project, MIN(day) day, {sums} FROM events WHERE day>=?1 AND day<=?2 AND (COALESCE(tin,0)+COALESCE(tout,0)+COALESCE(tcache,0))>0 GROUP BY session ORDER BY COALESCE(SUM(tin),0)+COALESCE(SUM(tout),0) DESC LIMIT 10"), &[&f, &t])?;
    Ok(json!({"from": f, "to": t, "days": days, "totals": totals.first().cloned().unwrap_or(Value::Null),
        "by_day": by_day, "by_model": by_model, "by_role": by_role, "by_session": by_session}))
}

pub fn calendar(c: &Connection) -> Result<Value> {
    let removed: Vec<String> = c.prepare("SELECT day FROM removed_days ORDER BY day").ok()
        .map(|mut st| st.query_map([], |r| r.get(0)).map(|it| it.flatten().collect()).unwrap_or_default()).unwrap_or_default();
    Ok(json!({"removed_days": removed, "items": rows(c, "SELECT day, COUNT(*) events, COALESCE(SUM(tin+tout),0) tokens, SUM(ok=0) errors FROM events GROUP BY day ORDER BY day", &[])?}))
}

/// Tools that started but have not finished. `state` is "stale" once a call has run longer than `stale_ms`.
pub fn running(c: &Connection, now_ms: i64, stale_ms: i64) -> Result<Value> {
    Ok(json!({"stale_after_ms": stale_ms, "items": rows(c,
        "SELECT session,actor,name,project,substr(input,1,200) input,?1-ts_ms AS elapsed_ms,
                CASE WHEN ?1-ts_ms > ?2 THEN 'stale' ELSE 'running' END AS state
         FROM events WHERE done=0 ORDER BY ts_ms", &[&now_ms, &stale_ms])?}))
}

/// A turn, subagent or session ended: any of its tool calls still open will never report back
/// (blocked by a permission rule, denied, or interrupted). Close them as abandoned instead of leaving them "running".
/// `actor` = only that actor's calls; `None` = every call of the session.
pub fn close_open(c: &Connection, session: &str, actor: Option<&str>, now_ms: i64) -> Result<usize> {
    let msg = "(no result received: the tool was blocked, denied or interrupted)";
    let n = match actor {
        Some(a) => c.execute("UPDATE events SET done=1, abandoned=1, ok=NULL, output=?3, ms=?4-ts_ms WHERE done=0 AND session=?1 AND actor=?2", params![session, a, msg, now_ms])?,
        None => c.execute("UPDATE events SET done=1, abandoned=1, ok=NULL, output=?2, ms=?3-ts_ms WHERE done=0 AND session=?1", params![session, msg, now_ms])?,
    };
    Ok(n)
}

/// Events with id greater than `after`, oldest first (feed + catch-up). `after < 0` returns nothing (start at "now").
pub fn since(c: &Connection, after: i64, limit: i64) -> Result<Vec<Value>> {
    if after < 0 { return Ok(vec![]); }
    rows(c, "SELECT id,uid,ts_ms,day,session,actor,kind,name,project,substr(input,1,300) input,substr(output,1,300) output,length(input) input_len,length(output) output_len,ok,ms,tin,tout,tcache,model,source,done,abandoned
        FROM events WHERE id>?1 ORDER BY id LIMIT ?2", &[&after, &limit])
}

/// One event in full (untruncated input/output and its meta). `None` when the id does not exist.
pub fn get(c: &Connection, id: i64) -> Result<Option<Value>> {
    let mut v = rows(c, "SELECT id,uid,ts_ms,day,session,actor,parent,kind,name,project,input,output,length(input) input_len,length(output) output_len,ok,ms,tin,tout,tcache,model,source,meta,done,abandoned FROM events WHERE id=?1", &[&id])?;
    let Some(mut e) = v.pop() else { return Ok(None) };
    let meta = e["meta"].as_str().and_then(|m| serde_json::from_str::<Value>(m).ok()).unwrap_or(Value::Null);
    e["meta"] = meta;
    Ok(Some(e))
}

/// Who ran what on a day: per session, the main agent and every subagent with their own counts and state.
///
/// What is known is stated, what is guessed is marked: a subagent always belongs to its session's main agent
/// (`parent`), but which tool call spawned it is only inferred from timing (`link` = "inferred", or "ambiguous"
/// when several calls fit). Deeper nesting is not recorded by the agents, so none is drawn.
pub fn tree(c: &Connection, day: &str) -> Result<Value> {
    let agents = rows(c, "SELECT session, actor, MAX(project) project, COUNT(*) events, SUM(kind='tool_call') tool_calls, SUM(ok=0) errors,
            SUM(abandoned=1) abandoned, SUM(done=0 AND abandoned=0) running, COALESCE(SUM(tin),0) tokens_in, COALESCE(SUM(tout),0) tokens_out,
            MIN(ts_ms) first_ms, MAX(ts_ms) last_ms, MAX(kind='agent_start') started, MAX(kind='agent_end') ended,
            MAX(CASE WHEN kind='agent_start' THEN json_extract(meta,'$.agent_type') END) agent_type
        FROM events WHERE day=?1 AND session!='' AND actor NOT IN ('user','system') GROUP BY session, actor ORDER BY MIN(ts_ms), actor", &[&day])?;
    let prompts = rows(c, "SELECT session, COUNT(*) n FROM events WHERE day=?1 AND kind='prompt' GROUP BY session", &[&day])?;
    let calls = rows(c, "SELECT id, session, ts_ms, ms, name, done FROM events WHERE day=?1 AND actor='agent' AND kind='tool_call' ORDER BY ts_ms", &[&day])?;

    let mut order: Vec<String> = vec![];
    for a in &agents {
        let s = a["session"].as_str().unwrap_or("").to_string();
        if !order.contains(&s) { order.push(s); }
    }
    let mut claimed: std::collections::HashSet<i64> = Default::default();
    let mut sessions = vec![];
    for s in order {
        let mut out = vec![];
        let (mut ev, mut tin, mut tout, mut first, mut last, mut project) = (0i64, 0i64, 0i64, i64::MAX, 0i64, String::new());
        for a in agents.iter().filter(|a| a["session"] == s.as_str()) {
            let actor = a["actor"].as_str().unwrap_or("");
            let sub = actor.starts_with("subagent");
            let (f, l) = (a["first_ms"].as_i64().unwrap_or(0), a["last_ms"].as_i64().unwrap_or(0));
            ev += a["events"].as_i64().unwrap_or(0);
            tin += a["tokens_in"].as_i64().unwrap_or(0);
            tout += a["tokens_out"].as_i64().unwrap_or(0);
            first = first.min(f);
            last = last.max(l);
            if project.is_empty() { project = a["project"].as_str().unwrap_or("").to_string(); }
            let status = if a["running"].as_i64().unwrap_or(0) > 0 { "running" }
                else if sub && a["ended"].as_i64().unwrap_or(0) == 1 { "finished" }
                else if sub { "no stop seen" } else { "main" };
            let mut node = a.clone();
            node["role"] = json!(if sub { "subagent" } else { "main" });
            node["agent_id"] = json!(actor.strip_prefix("subagent:").unwrap_or(""));
            node["status"] = json!(status);
            node["parent"] = if sub { json!("agent") } else { Value::Null };
            node["spawned_by"] = Value::Null;
            if sub {
                // Main-agent calls in this session that began before the subagent and were still open when it ended.
                let fits: Vec<&Value> = calls.iter().filter(|c| c["session"] == s.as_str()
                    && c["ts_ms"].as_i64().unwrap_or(i64::MAX) <= f
                    && (c["done"].as_i64() == Some(0) || c["ts_ms"].as_i64().unwrap_or(0) + c["ms"].as_i64().unwrap_or(0) >= l)
                    && !claimed.contains(&c["id"].as_i64().unwrap_or(-1))).collect();
                if let Some(c) = fits.last() {
                    claimed.insert(c["id"].as_i64().unwrap_or(-1));
                    node["spawned_by"] = json!({"id": c["id"], "name": c["name"], "ts_ms": c["ts_ms"], "link": if fits.len() == 1 { "inferred" } else { "ambiguous" }});
                }
            }
            if let Some(o) = node.as_object_mut() { for k in ["session", "project", "running", "started", "ended"] { o.remove(k); } }
            out.push(node);
        }
        let n_prompts = prompts.iter().find(|p| p["session"] == s.as_str()).and_then(|p| p["n"].as_i64()).unwrap_or(0);
        sessions.push(json!({"session": s, "project": project, "first_ms": first, "last_ms": last, "prompts": n_prompts, "events": ev, "tokens_in": tin, "tokens_out": tout, "agents": out}));
    }
    Ok(json!({"day": day, "sessions": sessions}))
}

/// The events of one request: everything one prompt set off, up to the next prompt of the same session.
const WINDOW: &str = "session=?1 AND (ts_ms>?2 OR (ts_ms=?2 AND id>=?3)) AND (ts_ms<?4 OR (ts_ms=?4 AND id<?5))";

fn window(c: &Connection, id: i64) -> Result<Option<(String, i64, i64, i64, i64)>> {
    let Ok((session, ts)) = c.query_row("SELECT session, ts_ms FROM events WHERE id=?1 AND kind='prompt'", [id], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?))) else { return Ok(None) };
    let (end_ts, end_id) = c.query_row(
        "SELECT ts_ms, id FROM events WHERE kind='prompt' AND session=?1 AND (ts_ms>?2 OR (ts_ms=?2 AND id>?3)) ORDER BY ts_ms, id LIMIT 1",
        params![session, ts, id], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?))).unwrap_or((i64::MAX, i64::MAX));
    Ok(Some((session, ts, id, end_ts, end_id)))
}

fn request_summary(c: &Connection, id: i64) -> Result<Option<Value>> {
    let Some((s, ts, pid, et, ei)) = window(c, id)? else { return Ok(None) };
    let mut v = rows(c, &format!("SELECT COUNT(*) events, SUM(kind='tool_call') tool_calls, SUM(ok=0) errors, SUM(abandoned=1) abandoned, SUM(kind='thinking') thinking,
            COUNT(DISTINCT CASE WHEN actor LIKE 'subagent%' THEN actor END) subagents, SUM(kind='assistant_text') replies,
            COALESCE(SUM(tin),0) tokens_in, COALESCE(SUM(tout),0) tokens_out, COALESCE(SUM(tcache),0) tokens_cache,
            MAX(ts_ms) end_ms, SUM(done=0 AND abandoned=0) running FROM events WHERE {WINDOW}"), &[&s, &ts, &pid, &et, &ei])?;
    let Some(mut o) = v.pop() else { return Ok(None) };
    let head = rows(c, "SELECT id, ts_ms, day, session, project, substr(input,1,300) prompt, length(input) prompt_len FROM events WHERE id=?1", &[&id])?;
    let reply = rows(c, &format!("SELECT substr(output,1,300) reply, length(output) reply_len FROM events WHERE {WINDOW} AND kind='assistant_text' AND actor='agent' ORDER BY ts_ms DESC, id DESC LIMIT 1"), &[&s, &ts, &pid, &et, &ei])?;
    let model = rows(c, &format!("SELECT model FROM events WHERE {WINDOW} AND model!='' ORDER BY ts_ms DESC, id DESC LIMIT 1"), &[&s, &ts, &pid, &et, &ei])?;
    if let (Some(h), Some(m)) = (head.first().and_then(|h| h.as_object()), o.as_object_mut()) { for (k, x) in h { m.insert(k.clone(), x.clone()); } }
    o["reply"] = reply.first().map(|r| r["reply"].clone()).unwrap_or(Value::Null);
    o["reply_len"] = reply.first().map(|r| r["reply_len"].clone()).unwrap_or(json!(0));
    o["model"] = model.first().map(|r| r["model"].clone()).unwrap_or(Value::Null);
    Ok(Some(o))
}

/// Every request (prompt and what followed) that began on a day, oldest first.
pub fn requests(c: &Connection, day: &str) -> Result<Value> {
    let ids: Vec<i64> = c.prepare("SELECT id FROM events WHERE day=?1 AND kind='prompt' ORDER BY ts_ms, id LIMIT 2000")?.query_map([day], |r| r.get(0))?.flatten().collect();
    let mut items = vec![];
    for id in ids { if let Some(r) = request_summary(c, id)? { items.push(r); } }
    Ok(json!({"day": day, "items": items}))
}

/// One request in full: its summary and every event it set off, in order.
pub fn request(c: &Connection, id: i64) -> Result<Option<Value>> {
    let Some(summary) = request_summary(c, id)? else { return Ok(None) };
    let (s, ts, pid, et, ei) = window(c, id)?.unwrap();
    let mut items = rows(c, &format!("SELECT id,uid,ts_ms,session,actor,kind,name,project,substr(input,1,300) input,substr(output,1,300) output,length(input) input_len,length(output) output_len,ok,ms,tin,tout,tcache,model,source,done,abandoned
        FROM events WHERE {WINDOW} ORDER BY ts_ms, id LIMIT 5001"), &[&s, &ts, &pid, &et, &ei])?;
    let truncated = items.len() > 5000;
    items.truncate(5000);
    Ok(Some(json!({"request": summary, "items": items, "truncated": truncated})))
}

pub fn max_id(c: &Connection) -> Result<i64> {
    Ok(c.query_row("SELECT COALESCE(MAX(id),0) FROM events", [], |r| r.get(0))?)
}

/// True if a prompt with the same session and text already exists from a different source within `window_ms`.
/// Keeps hook-captured and transcript-imported copies of the same prompt from being stored twice.
pub fn dup_prompt(c: &Connection, r: &Redactor, session: &str, ts_ms: i64, text: &str, own_source: &str) -> bool {
    let cleaned = r.clean(text);
    c.query_row(
        "SELECT 1 FROM events WHERE kind='prompt' AND session=?1 AND source!=?2 AND ABS(ts_ms-?3)<15000 AND input=?4 LIMIT 1",
        params![session, own_source, ts_ms, cleaned],
        |_| Ok(()),
    ).is_ok()
}

/// Checks the hook mapping against what was actually received. A wrong profile field name otherwise fails silently.
pub fn doctor(c: &Connection) -> Result<Value> {
    let total: i64 = c.query_row("SELECT COUNT(*) FROM events WHERE source='hook'", [], |r| r.get(0))?;
    let n = |sql: &str| -> i64 { c.query_row(sql, [], |r| r.get(0)).unwrap_or(0) };
    let no_session = n("SELECT COUNT(*) FROM events WHERE source='hook' AND session=''");
    let no_tool = n("SELECT COUNT(*) FROM events WHERE source='hook' AND kind='tool_call' AND name=''");
    let no_id = n("SELECT COUNT(*) FROM events WHERE source='hook' AND kind='tool_call' AND uid LIKE 'hook:%'");
    let no_prompt = n("SELECT COUNT(*) FROM events WHERE source='hook' AND kind='prompt' AND input=''");
    let mut keys: std::collections::BTreeSet<String> = Default::default();
    let mut st = c.prepare("SELECT meta FROM events WHERE source='hook' ORDER BY id DESC LIMIT 300")?;
    for m in st.query_map([], |r| r.get::<_, String>(0))?.flatten() {
        if let Some(a) = serde_json::from_str::<Value>(&m).ok().and_then(|v| v.get("keys").cloned()).and_then(|k| k.as_array().cloned()) {
            for k in a { if let Some(s) = k.as_str() { keys.insert(s.to_string()); } }
        }
    }
    let problems: Vec<String> = [(no_session, "payload.session"), (no_tool, "payload.tool"), (no_id, "payload.tool_id"), (no_prompt, "payload.prompt")]
        .iter().filter(|(k, _)| *k > 0).map(|(k, f)| format!("{k} hook events have an empty {f}: that profile field name does not match the payload")).collect();
    Ok(json!({"hook_events": total, "status": if total == 0 { "no hook events yet" } else if problems.is_empty() { "ok" } else { "mapping suspect" },
        "problems": problems, "payload_keys_seen": keys.into_iter().collect::<Vec<_>>()}))
}

/// Delete whole local days older than `before_day` (exclusive). Removed days are remembered so the calendar
/// can show them as "removed", not "empty". Dry run unless `apply`.
pub fn prune(c: &Connection, before_day: &str, apply: bool) -> Result<Value> {
    let days: Vec<(String, i64)> = {
        let mut st = c.prepare("SELECT day,COUNT(*) FROM events WHERE day<?1 GROUP BY day ORDER BY day")?;
        st.query_map([before_day], |r| Ok((r.get(0)?, r.get(1)?)))?.flatten().collect()
    };
    let total: i64 = days.iter().map(|d| d.1).sum();
    if apply && !days.is_empty() {
        c.execute_batch("CREATE TABLE IF NOT EXISTS removed_days(day TEXT PRIMARY KEY)")?;
        for (d, _) in &days {
            c.execute("INSERT OR IGNORE INTO removed_days(day) VALUES(?1)", [d])?;
        }
        c.execute("DELETE FROM events WHERE day<?1", [before_day])?;
        c.execute("DELETE FROM hook_firings WHERE day<?1", [before_day])?;
        c.execute("DELETE FROM network WHERE day<?1", [before_day])?;
        c.execute_batch("VACUUM")?;
    }
    Ok(json!({"before": before_day, "days": days.len(), "events": total, "applied": apply && !days.is_empty(),
        "note": if apply { "removed days stay on the calendar marked removed" } else { "DRY RUN: nothing deleted; add --apply" }}))
}

/// Every actor of a day with its own totals, busiest first (the actor tree's data).
pub fn actors(c: &Connection, day: &str, limit: i64) -> Result<Value> {
    Ok(json!({"day": day, "items": rows(c,
        "SELECT actor, session, COUNT(*) events, SUM(kind='tool_call') tool_calls, SUM(ok=0) errors, SUM(abandoned=1) abandoned,
                COALESCE(SUM(tin),0) tokens_in, COALESCE(SUM(tout),0) tokens_out, MIN(ts_ms) first_ms, MAX(ts_ms) last_ms
         FROM events WHERE day=?1 GROUP BY actor, session ORDER BY events DESC LIMIT ?2", &[&day, &limit])?}))
}
