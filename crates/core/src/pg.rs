//! A complete copy of the event log, and of every API answer the server gives, in a local PostgreSQL database.
//! The SQLite files stay the primary store and the dashboard's Hive copy is unchanged; this only adds a second,
//! fuller store. Nothing is deleted from PostgreSQL when the retention policy prunes SQLite.
use postgres::types::ToSql;
use postgres::{Client, NoTls};
use rusqlite::types::Value as Sv;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::mpsc::{sync_channel, RecvTimeoutError, SyncSender};
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// (table, columns); `i` is an integer column, `t` a text column. The first column is the id.
const TABLES: &[(&str, &[(&str, char)])] = &[
    ("events", &[("id", 'i'), ("uid", 't'), ("ts_ms", 'i'), ("day", 't'), ("session", 't'), ("actor", 't'), ("parent", 't'), ("kind", 't'), ("name", 't'), ("project", 't'), ("input", 't'), ("output", 't'), ("ok", 'i'), ("ms", 'i'), ("tin", 'i'), ("tout", 'i'), ("tcache", 'i'), ("model", 't'), ("source", 't'), ("meta", 't'), ("done", 'i'), ("abandoned", 'i')]),
    ("hook_firings", &[("id", 'i'), ("ts_ms", 'i'), ("day", 't'), ("profile", 't'), ("event", 't'), ("session", 't'), ("tool", 't')]),
    ("config_snapshots", &[("id", 'i'), ("path", 't'), ("hash", 't'), ("bytes", 'i'), ("seen_ms", 'i')]),
    ("network", &[("id", 'i'), ("ts_ms", 'i'), ("day", 't'), ("kind", 't'), ("method", 't'), ("path", 't'), ("query", 't'), ("status", 'i'), ("ms", 'i'), ("req_bytes", 'i'), ("resp_bytes", 'i'), ("conn", 't'), ("req_headers", 't'), ("resp_headers", 't'), ("req_body", 't'), ("resp_body", 't'), ("truncated", 'i'), ("note", 't')]),
];

#[derive(Default, Clone)]
pub struct Status {
    pub enabled: bool,
    pub connected: bool,
    pub error: String,
    pub last_sync_ms: i64,
    pub rows: Vec<(String, i64)>,
    pub mirrored: i64,
}

struct Mirror { key: String, json: String, at_ms: i64 }

pub struct Pg { tx: Option<SyncSender<Mirror>>, status: Arc<Mutex<Status>> }

impl Pg {
    pub fn status(&self) -> Value {
        let s = self.status.lock().unwrap().clone();
        json!({"enabled": s.enabled, "connected": s.connected, "error": s.error, "last_sync_ms": s.last_sync_ms,
               "rows": s.rows.into_iter().map(|(t, n)| (t, json!(n))).collect::<serde_json::Map<_, _>>(), "api_answers": s.mirrored})
    }

    /// Keep one API answer (the same thing Hive keeps on the dashboard side).
    pub fn mirror(&self, key: String, json: String, at_ms: i64) {
        if let Some(t) = &self.tx { let _ = t.try_send(Mirror { key, json, at_ms }); }
    }
}

/// `TRANSCENDENCE_PG`, else the first line of `~/.transcendence/postgres`, else the local default database (used only
/// for the real event log, not for a database given with `--events-db`). `off` in either turns it off.
pub fn url(events_db: &std::path::Path) -> Option<String> {
    let v = std::env::var("TRANSCENDENCE_PG").ok().or_else(|| std::fs::read_to_string(crate::profile::home_dir().join("postgres")).ok().map(|s| s.lines().next().unwrap_or("").trim().to_string())).filter(|s| !s.is_empty());
    match v.as_deref() {
        Some("off") => None,
        Some(u) => Some(u.to_string()),
        None if events_db != crate::profile::home_dir().join("events.db") => None,
        None => Some(format!("host=localhost user={} dbname=transcendence", std::env::var("USER").unwrap_or_else(|_| "postgres".into()))),
    }
}

pub fn start(events_db: PathBuf) -> Pg {
    let status = Arc::new(Mutex::new(Status::default()));
    let Some(url) = url(&events_db) else { return Pg { tx: None, status } };
    status.lock().unwrap().enabled = true;
    let (tx, rx) = sync_channel::<Mirror>(2000);
    let st = status.clone();
    std::thread::spawn(move || worker(url, events_db, rx, st));
    Pg { tx: Some(tx), status }
}

fn now_ms() -> i64 { chrono::Utc::now().timestamp_millis() }

fn worker(url: String, events_db: PathBuf, rx: std::sync::mpsc::Receiver<Mirror>, st: Arc<Mutex<Status>>) {
    let fail = |e: String| { let mut s = st.lock().unwrap(); s.connected = false; s.error = e; };
    let mut conn: Option<(Client, rusqlite::Connection)> = None;
    loop {
        if conn.is_none() {
            let r = (|| -> Result<(Client, rusqlite::Connection), String> {
                let mut c = Client::connect(&url, NoTls).map_err(|e| format!("cannot connect to PostgreSQL: {e}"))?;
                schema(&mut c).map_err(|e| format!("cannot prepare the PostgreSQL schema: {e}"))?;
                let s = crate::events::open(&events_db).map_err(|e| e.to_string())?;
                Ok((c, s))
            })();
            match r {
                Ok(x) => { conn = Some(x); let mut s = st.lock().unwrap(); s.connected = true; s.error.clear(); }
                Err(e) => { fail(e); std::thread::sleep(Duration::from_secs(5)); continue; }
            }
        }
        let (pg, lite) = conn.as_mut().unwrap();
        let mut batch = vec![];
        match rx.recv_timeout(Duration::from_millis(1000)) {
            Ok(m) => { batch.push(m); while let Ok(m) = rx.try_recv() { batch.push(m); if batch.len() >= 500 { break; } } }
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => return,
        }
        let r = (|| -> Result<(), String> {
            sync_all(pg, lite).map_err(|e| e.to_string())?;
            if !batch.is_empty() { write_mirror(pg, &batch).map_err(|e| e.to_string())?; }
            Ok(())
        })();
        match r {
            Ok(()) => {
                let counts = TABLES.iter().filter_map(|(t, _)| pg.query_one(&format!("SELECT COUNT(*) FROM {t}"), &[]).ok().map(|r| (t.to_string(), r.get::<_, i64>(0)))).collect();
                let m: i64 = pg.query_one("SELECT COUNT(*) FROM mirror", &[]).map(|r| r.get(0)).unwrap_or(0);
                let mut s = st.lock().unwrap(); s.last_sync_ms = now_ms(); s.rows = counts; s.mirrored = m;
            }
            Err(e) => { fail(e); conn = None; }
        }
    }
}

fn schema(c: &mut Client) -> Result<(), postgres::Error> {
    for (t, cols) in TABLES {
        let defs: Vec<String> = cols.iter().enumerate().map(|(i, (n, k))| format!("\"{n}\" {}{}", if *k == 'i' { "BIGINT" } else { "TEXT" }, if i == 0 { " PRIMARY KEY" } else { "" })).collect();
        c.batch_execute(&format!("CREATE TABLE IF NOT EXISTS {t}({})", defs.join(",")))?;
    }
    c.batch_execute("CREATE INDEX IF NOT EXISTS pg_ev_day ON events(day, ts_ms);
        CREATE INDEX IF NOT EXISTS pg_ev_session ON events(session, ts_ms);
        CREATE INDEX IF NOT EXISTS pg_net_day ON network(day, ts_ms);
        CREATE TABLE IF NOT EXISTS removed_days(day TEXT PRIMARY KEY);
        CREATE TABLE IF NOT EXISTS mirror(key TEXT PRIMARY KEY, json TEXT, at_ms BIGINT);")
}

fn clean(s: String) -> String { if s.contains('\0') { s.replace('\0', "") } else { s } }

fn upsert(pg: &mut Client, table: &str, cols: &[(&str, char)], rows: Vec<Vec<Sv>>) -> Result<(), postgres::Error> {
    if rows.is_empty() { return Ok(()); }
    let names: Vec<String> = cols.iter().map(|(n, _)| format!("\"{n}\"")).collect();
    let ph: Vec<String> = (1..=cols.len()).map(|i| format!("${i}")).collect();
    let set: Vec<String> = names.iter().skip(1).map(|n| format!("{n}=EXCLUDED.{n}")).collect();
    let sql = format!("INSERT INTO {table}({}) VALUES({}) ON CONFLICT(\"id\") DO UPDATE SET {}", names.join(","), ph.join(","), set.join(","));
    let mut tx = pg.transaction()?;
    let st = tx.prepare(&sql)?;
    for r in rows {
        let vals: Vec<Box<dyn ToSql + Sync>> = r.into_iter().zip(cols).map(|(v, (_, k))| -> Box<dyn ToSql + Sync> {
            if *k == 'i' { Box::new(match v { Sv::Integer(i) => Some(i), Sv::Real(f) => Some(f as i64), Sv::Text(t) => t.parse::<i64>().ok(), _ => None }) }
            else { Box::new(match v { Sv::Text(t) => Some(clean(t)), Sv::Integer(i) => Some(i.to_string()), Sv::Real(f) => Some(f.to_string()), _ => None }) }
        }).collect();
        let refs: Vec<&(dyn ToSql + Sync)> = vals.iter().map(|b| b.as_ref()).collect();
        tx.execute(&st, &refs)?;
    }
    tx.commit()
}

fn fetch(lite: &rusqlite::Connection, table: &str, cols: &[(&str, char)], where_: &str, args: &[&dyn rusqlite::ToSql], limit: i64) -> Result<Vec<Vec<Sv>>, String> {
    let names: Vec<String> = cols.iter().map(|(n, _)| format!("\"{n}\"")).collect();
    let sql = format!("SELECT {} FROM {table} WHERE {where_} ORDER BY id LIMIT {limit}", names.join(","));
    let mut st = lite.prepare(&sql).map_err(|e| e.to_string())?;
    let n = cols.len();
    let rows = st.query_map(args, |r| (0..n).map(|i| r.get::<_, Sv>(i)).collect::<Result<Vec<_>, _>>()).map_err(|e| e.to_string())?;
    rows.collect::<Result<Vec<_>, _>>().map_err(|e| e.to_string())
}

fn sync_all(pg: &mut Client, lite: &rusqlite::Connection) -> Result<(), String> {
    let e = |x: postgres::Error| x.to_string();
    for (t, cols) in TABLES {
        // New rows, in pages.
        loop {
            let cursor: i64 = pg.query_one(&format!("SELECT COALESCE(MAX(id),0) FROM {t}"), &[]).map_err(e)?.get(0);
            let rows = fetch(lite, t, cols, "id>?1", &[&cursor], 2000)?;
            let n = rows.len();
            upsert(pg, t, cols, rows).map_err(e)?;
            if n < 2000 { break; }
        }
    }
    // Events change after they are written (a tool call finishes, or is marked abandoned): refresh what was open
    // and the most recent rows.
    let (_, cols) = &TABLES[0];
    let open: Vec<i64> = pg.query("SELECT id FROM events WHERE done=0", &[]).map_err(e)?.iter().map(|r| r.get(0)).collect();
    for chunk in open.chunks(500) {
        let ids = chunk.iter().map(|i| i.to_string()).collect::<Vec<_>>().join(",");
        let rows = fetch(lite, "events", cols, &format!("id IN ({ids})"), &[], 500)?;
        upsert(pg, "events", cols, rows).map_err(e)?;
    }
    let max: i64 = pg.query_one("SELECT COALESCE(MAX(id),0) FROM events", &[]).map_err(e)?.get(0);
    let rows = fetch(lite, "events", cols, "id>?1", &[&(max - 300)], 1000)?;
    upsert(pg, "events", cols, rows).map_err(e)?;
    // Days the retention policy removed from SQLite stay in PostgreSQL; the marker is copied for reference.
    if let Ok(mut st) = lite.prepare("SELECT day FROM removed_days") {
        let days: Vec<String> = st.query_map([], |r| r.get(0)).map_err(|x| x.to_string())?.flatten().collect();
        for d in days { pg.execute("INSERT INTO removed_days(day) VALUES($1) ON CONFLICT DO NOTHING", &[&d]).map_err(e)?; }
    }
    Ok(())
}

fn write_mirror(pg: &mut Client, batch: &[Mirror]) -> Result<(), postgres::Error> {
    let mut tx = pg.transaction()?;
    let st = tx.prepare("INSERT INTO mirror(key,json,at_ms) VALUES($1,$2,$3) ON CONFLICT(key) DO UPDATE SET json=EXCLUDED.json, at_ms=EXCLUDED.at_ms")?;
    for m in batch { tx.execute(&st, &[&m.key, &clean(m.json.clone()), &m.at_ms])?; }
    tx.commit()
}
