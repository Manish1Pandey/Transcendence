use anyhow::Result;
use rusqlite::Connection;
use std::path::Path;

/// Bump when the schema changes. The index is a rebuildable cache, so a mismatch recreates it.
pub const SCHEMA: i64 = 3;

pub fn open(db: &Path) -> Result<Connection> {
    if let Some(p) = db.parent() {
        std::fs::create_dir_all(p)?;
    }
    let c = Connection::open(db)?;
    let v: i64 = c.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    if v != SCHEMA {
        c.execute_batch("DROP TABLE IF EXISTS files; DROP TABLE IF EXISTS symbols; DROP TABLE IF EXISTS edges; DROP TABLE IF EXISTS imports;")?;
    }
    c.execute_batch(
        "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;
         CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY, hash TEXT, lang TEXT, lines INTEGER, doc TEXT);
         CREATE TABLE IF NOT EXISTS symbols(id INTEGER PRIMARY KEY, file TEXT, name TEXT, kind TEXT,
             start_line INTEGER, end_line INTEGER, parent INTEGER, sig TEXT, doc TEXT);
         CREATE INDEX IF NOT EXISTS sym_name ON symbols(name);
         CREATE INDEX IF NOT EXISTS sym_file ON symbols(file);
         CREATE TABLE IF NOT EXISTS edges(src INTEGER, callee TEXT, line INTEGER, recv TEXT, dst INTEGER, trust TEXT);
         CREATE INDEX IF NOT EXISTS e_src ON edges(src);
         CREATE INDEX IF NOT EXISTS e_dst ON edges(dst);
         CREATE INDEX IF NOT EXISTS e_callee ON edges(callee);
         CREATE TABLE IF NOT EXISTS imports(file TEXT, target TEXT);
         CREATE INDEX IF NOT EXISTS imp_file ON imports(file);",
    )?;
    c.execute_batch(&format!("PRAGMA user_version={SCHEMA};"))?;
    Ok(c)
}
