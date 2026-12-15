//! Core health: what the engine is, how big its stores are, whether the code index can be trusted, and
//! whether the hook mapping matches what was received. Every number is measured; a store that does not
//! exist yet is reported as absent, not as zero.
use anyhow::Result;
use rusqlite::Connection;
use serde_json::{json, Value};
use std::path::Path;

/// Size of a SQLite file plus its WAL (the WAL holds recent writes not yet folded in).
fn size(p: &Path) -> Option<u64> {
    let main = std::fs::metadata(p).ok()?.len();
    let wal = std::fs::metadata(format!("{}-wal", p.display())).map(|m| m.len()).unwrap_or(0);
    Some(main + wal)
}

fn mtime_ms(p: &Path) -> Option<i64> {
    let t = std::fs::metadata(p).ok()?.modified().ok()?;
    Some(t.duration_since(std::time::UNIX_EPOCH).ok()?.as_millis() as i64)
}

fn n(c: &Connection, q: &str) -> i64 { c.query_row(q, [], |r| r.get(0)).unwrap_or(0) }

pub fn report(events_db: &Path, index_db: &Path, root: &Path, port: u16) -> Result<Value> {
    let ev = crate::events::open(events_db)?;
    let (first, last): (Option<i64>, Option<i64>) = ev.query_row("SELECT MIN(ts_ms),MAX(ts_ms) FROM events", [], |r| Ok((r.get(0)?, r.get(1)?)))?;
    let events = json!({
        "path": events_db.display().to_string(), "bytes": size(events_db),
        "events": n(&ev, "SELECT COUNT(*) FROM events"), "days": n(&ev, "SELECT COUNT(DISTINCT day) FROM events"),
        "removed_days": ev.query_row("SELECT COUNT(*) FROM removed_days", [], |r| r.get::<_, i64>(0)).unwrap_or(0),
        "running": n(&ev, "SELECT COUNT(*) FROM events WHERE done=0"),
        "hook_firings": n(&ev, "SELECT COUNT(*) FROM hook_firings"),
        "first_ms": first, "last_ms": last,
        "hook_mapping": crate::events::doctor(&ev)?,
    });

    // The index file is only created by `analyze`/`serve`; if it is not there, say so.
    let index = if index_db.exists() {
        let c = crate::store::open(index_db)?;
        let files = n(&c, "SELECT COUNT(*) FROM files");
        let edges = n(&c, "SELECT COUNT(*) FROM edges");
        let resolved = n(&c, "SELECT COUNT(*) FROM edges WHERE dst IS NOT NULL");
        let ambiguous = n(&c, "SELECT COUNT(*) FROM edges WHERE trust='?'");
        let mut st = c.prepare("SELECT lang,COUNT(*),COALESCE(SUM(lines),0) FROM files GROUP BY lang ORDER BY 2 DESC")?;
        let langs: Vec<Value> = st.query_map([], |r| Ok(json!({"lang": r.get::<_, String>(0)?, "files": r.get::<_, i64>(1)?, "lines": r.get::<_, i64>(2)?})))?.flatten().collect();
        // Indexed files that no longer exist on disk: the index is behind the working tree.
        let mut gone = 0i64;
        let mut st = c.prepare("SELECT path FROM files")?;
        for p in st.query_map([], |r| r.get::<_, String>(0))?.flatten() {
            if !root.join(&p).exists() { gone += 1; }
        }
        let pct = |a: i64, b: i64| if b > 0 { Some((a as f64 / b as f64 * 1000.0).round() / 10.0) } else { None };
        json!({"present": true, "path": index_db.display().to_string(), "bytes": size(index_db), "updated_ms": mtime_ms(index_db),
            "schema": crate::store::SCHEMA, "files": files, "symbols": n(&c, "SELECT COUNT(*) FROM symbols"), "edges": edges,
            "resolved": resolved, "ambiguous": ambiguous, "resolved_pct": pct(resolved, edges), "ambiguous_pct": pct(ambiguous, edges),
            "missing_on_disk": gone, "languages": langs})
    } else {
        json!({"present": false, "path": index_db.display().to_string()})
    };

    let hist = crate::profile::project_dir(root).join("history.db");
    let history = if hist.exists() {
        let c = Connection::open(&hist)?;
        json!({"present": true, "path": hist.display().to_string(), "bytes": size(&hist),
            "snapshots": c.query_row("SELECT COUNT(*) FROM snaps", [], |r| r.get::<_, i64>(0)).unwrap_or(0)})
    } else { json!({"present": false, "path": hist.display().to_string()}) };

    let rules = if index_db.exists() {
        let r = crate::rules::check(&crate::store::open(index_db)?, root)?;
        let list = r["rules"].as_array().cloned().unwrap_or_default();
        json!({"configured": r["configured"], "path": r["path"], "error": r.get("error"), "rules": list.len(),
            "errors": r["errors"].clone(), "warnings": r["warnings"].clone(), "broken": r["broken_rules"].clone(), "files_checked": r["files_checked"].clone()})
    } else { json!({"configured": false, "path": crate::rules::policy_path(root).display().to_string(), "rules": 0}) };

    Ok(json!({
        "version": env!("CARGO_PKG_VERSION"), "port": port, "root": root.display().to_string(),
        "home": crate::profile::home_dir().display().to_string(),
        "events": events, "index": index, "history": history, "rules": rules,
        "not_tracked": ["cache hit rate: the core keeps no hit counter for its caches, so none is shown"],
    }))
}
