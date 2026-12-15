//! A record of every call the engine makes or receives: API requests and responses (with bodies), WebSocket
//! connections and frames, and agent hook invocations. Everything is stored exactly as it was sent: nothing is masked.
use crate::events::{rows, Redactor};
use anyhow::Result;
use rusqlite::Connection;
use serde_json::{json, Value};

/// Longest body kept per side, in characters. Longer bodies are cut and flagged `truncated`.
pub const BODY_CAP: usize = 200_000;

#[derive(Default)]
pub struct Rec {
    pub kind: &'static str,
    pub method: String,
    pub path: String,
    pub query: String,
    pub status: Option<i64>,
    pub ms: i64,
    pub req_bytes: i64,
    pub resp_bytes: i64,
    pub conn: String,
    pub req_headers: String,
    pub resp_headers: String,
    pub req_body: String,
    pub resp_body: String,
    pub note: String,
}

pub fn now_ms() -> i64 { chrono::Utc::now().timestamp_millis() }

/// Cap the length, nothing else. Returns the text and whether it was cut.
pub fn prep(_red: &Redactor, s: &str) -> (String, bool) {
    let t = s.to_string();
    if t.chars().count() > BODY_CAP { (t.chars().take(BODY_CAP).collect(), true) } else { (t, false) }
}

/// Every header, value as sent.
pub fn headers_json(h: &axum::http::HeaderMap) -> String {
    let mut m = serde_json::Map::new();
    for (k, v) in h { m.insert(k.as_str().to_ascii_lowercase(), json!(v.to_str().unwrap_or("(binary)"))); }
    Value::Object(m).to_string()
}

/// The query string as sent.
pub fn query_masked(q: &str) -> String { q.to_string() }

pub fn record(c: &Connection, red: &Redactor, r: &Rec, ts_ms: i64) -> Result<i64> {
    let (rq, t1) = prep(red, &r.req_body);
    let (rs, t2) = prep(red, &r.resp_body);
    let day = chrono::DateTime::from_timestamp_millis(ts_ms).unwrap_or_default().with_timezone(&chrono::Local).format("%Y-%m-%d").to_string();
    c.execute(
        "INSERT INTO network(ts_ms,day,kind,method,path,query,status,ms,req_bytes,resp_bytes,conn,req_headers,resp_headers,req_body,resp_body,truncated,note)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17)",
        rusqlite::params![ts_ms, day, r.kind, r.method, r.path, r.query, r.status, r.ms, r.req_bytes, r.resp_bytes, r.conn,
            r.req_headers, r.resp_headers, rq, rs, (t1 || t2) as i64, r.note],
    )?;
    Ok(c.last_insert_rowid())
}

pub struct Filter<'a> { pub kind: Option<&'a str>, pub q: Option<&'a str>, pub failed: bool, pub after_id: Option<i64>, pub limit: i64, pub newest_first: bool }

/// A page of calls for one day (no bodies; open one with `get`).
pub fn list(c: &Connection, day: &str, f: &Filter) -> Result<Value> {
    let like = f.q.map(|q| format!("%{}%", q.replace('%', "\\%").replace('_', "\\_"))).unwrap_or_default();
    let limit = f.limit.clamp(1, 2000);
    let cmp = if f.newest_first { "<" } else { ">" };
    let ord = if f.newest_first { "DESC" } else { "ASC" };
    let sql = format!(
        "SELECT id,ts_ms,kind,method,path,query,status,ms,req_bytes,resp_bytes,conn,truncated,note FROM network
         WHERE day=?1 AND (?2='' OR kind=?2) AND (?3='' OR path LIKE ?3 ESCAPE '\\' OR query LIKE ?3 ESCAPE '\\' OR method LIKE ?3 ESCAPE '\\' OR note LIKE ?3 ESCAPE '\\')
           AND (?4=0 OR status>=400) AND id {cmp} ?5 ORDER BY id {ord} LIMIT ?6");
    let after = f.after_id.unwrap_or(if f.newest_first { i64::MAX } else { 0 });
    let items = rows(c, &sql, &[&day, &f.kind.unwrap_or(""), &like, &(f.failed as i64), &after, &limit])?;
    let total: i64 = c.query_row("SELECT COUNT(*) FROM network WHERE day=?1", [day], |r| r.get(0))?;
    let next = if items.len() as i64 == limit { items.last().and_then(|i| i["id"].as_i64()) } else { None };
    Ok(json!({"day": day, "items": items, "total": total, "next": next}))
}

/// One call with its headers and bodies.
pub fn get(c: &Connection, id: i64) -> Result<Value> {
    let mut v = rows(c, "SELECT * FROM network WHERE id=?1", &[&id])?;
    v.pop().ok_or_else(|| anyhow::anyhow!("no such call"))
}
