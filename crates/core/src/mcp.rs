//! Minimal MCP server over stdio (newline-delimited JSON-RPC 2.0). Exposes the engine tools.
use crate::analyze::{self, IndexCfg};
use crate::lang::Registry;
use crate::query::{self, Ranking};
use anyhow::Result;
use rusqlite::Connection;
use serde_json::{json, Value};
use std::io::{BufRead, Write};
use std::path::Path;
use std::time::{Duration, Instant};

fn tools() -> Value {
    let s = |props: Value, req: &[&str]| json!({"type": "object", "properties": props, "required": req});
    let sym = json!({"symbol": {"type": "string", "description": "symbol name, or file:name when ambiguous"}});
    let budget = json!({"type": "integer", "description": "max output tokens (default 1500)"});
    json!([
        {"name": "context", "description": "Relevant code for a task or question, ranked, within a token budget. Call this first, before grep or reading files.",
         "inputSchema": s(json!({"task": {"type": "string"}, "limit": {"type": "integer"}, "budget": budget}), &["task"])},
        {"name": "source", "description": "Source lines of exactly one symbol (not the whole file).", "inputSchema": s(sym.clone(), &["symbol"])},
        {"name": "explain", "description": "Signature, parent, caller and callee counts for a symbol.", "inputSchema": s(sym.clone(), &["symbol"])},
        {"name": "calls", "description": "What a symbol calls and who calls it, with trust marks (parsed, ~ inferred, ? ambiguous).", "inputSchema": s(json!({"symbol": {"type": "string"}, "budget": budget}), &["symbol"])},
        {"name": "impact", "description": "Everything affected if a symbol changes (reverse call graph). Ambiguous (?) links excluded unless all=true.",
         "inputSchema": s(json!({"symbol": {"type": "string"}, "depth": {"type": "integer"}, "all": {"type": "boolean"}, "budget": budget}), &["symbol"])},
        {"name": "path", "description": "Shortest call chain between two symbols.", "inputSchema": s(json!({"from": {"type": "string"}, "to": {"type": "string"}, "all": {"type": "boolean"}}), &["from", "to"])},
        {"name": "deps", "description": "Imports of a file (path substring).", "inputSchema": s(json!({"file": {"type": "string"}, "budget": budget}), &["file"])},
        {"name": "stats", "description": "Index health: files, symbols, edges, ambiguity.", "inputSchema": s(json!({}), &[])},
        {"name": "analyze", "description": "Refresh the index now (incremental).", "inputSchema": s(json!({}), &[])}
    ])
}

fn arg<'a>(a: &'a Value, k: &str) -> Result<&'a str> {
    a.get(k).and_then(|v| v.as_str()).ok_or_else(|| anyhow::anyhow!("missing argument '{k}'"))
}

fn call(conn: &mut Connection, reg: &Registry, cfg: &IndexCfg, rk: &Ranking, root: &Path, name: &str, a: &Value) -> Result<(String, usize)> {
    let budget = a.get("budget").and_then(|v| v.as_u64()).unwrap_or(1500) as usize;
    let all = a.get("all").and_then(|v| v.as_bool()).unwrap_or(false);
    let v = match name {
        "context" => query::context(conn, arg(a, "task")?, a.get("limit").and_then(|v| v.as_u64()).unwrap_or(12) as usize, rk)?,
        "source" => query::source(conn, root, arg(a, "symbol")?)?,
        "explain" => query::explain(conn, arg(a, "symbol")?)?,
        "calls" => query::calls(conn, arg(a, "symbol")?)?,
        "impact" => query::impact(conn, arg(a, "symbol")?, a.get("depth").and_then(|v| v.as_u64()).unwrap_or(4) as usize, all)?,
        "path" => query::path(conn, arg(a, "from")?, arg(a, "to")?, all)?,
        "deps" => query::deps(conn, arg(a, "file")?)?,
        "stats" => query::stats(conn)?,
        "analyze" => {
            let s = analyze::run(conn, reg, cfg, root)?;
            json!({"scanned": s.scanned, "parsed": s.parsed, "unchanged": s.skipped})
        }
        other => anyhow::bail!("unknown tool '{other}'"),
    };
    Ok((query::render(&v, budget), budget))
}

pub fn serve(conn: &mut Connection, reg: &Registry, cfg: &IndexCfg, rk: &Ranking, root: &Path, refresh_secs: u64) -> Result<()> {
    analyze::run(conn, reg, cfg, root)?;
    let mut last = Instant::now();
    let stdin = std::io::stdin();
    let mut out = std::io::stdout();
    for line in stdin.lock().lines() {
        let line = line?;
        if line.trim().is_empty() { continue; }
        let Ok(req): Result<Value, _> = serde_json::from_str(&line) else { continue };
        let id = req.get("id").cloned();
        let method = req.get("method").and_then(|m| m.as_str()).unwrap_or("");
        let params = req.get("params").cloned().unwrap_or(Value::Null);
        let result: Option<Result<Value, (i64, String)>> = match method {
            "initialize" => Some(Ok(json!({
                "protocolVersion": params.get("protocolVersion").and_then(|v| v.as_str()).unwrap_or("2025-03-26"),
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "transcendence", "version": env!("CARGO_PKG_VERSION")}}))),
            "ping" => Some(Ok(json!({}))),
            "tools/list" => Some(Ok(json!({"tools": tools()}))),
            "tools/call" => {
                if refresh_secs > 0 && last.elapsed() > Duration::from_secs(refresh_secs) {
                    let _ = analyze::run(conn, reg, cfg, root);
                    last = Instant::now();
                }
                let name = params.get("name").and_then(|v| v.as_str()).unwrap_or("");
                let args = params.get("arguments").cloned().unwrap_or(json!({}));
                Some(Ok(match call(conn, reg, cfg, rk, root, name, &args) {
                    Ok((text, _)) => json!({"content": [{"type": "text", "text": text}]}),
                    Err(e) => json!({"isError": true, "content": [{"type": "text", "text": e.to_string()}]}),
                }))
            }
            m if m.starts_with("notifications/") => None,
            _ if id.is_some() => Some(Err((-32601, format!("method not found: {method}")))),
            _ => None,
        };
        if let (Some(id), Some(res)) = (id, result) {
            let msg = match res {
                Ok(r) => json!({"jsonrpc": "2.0", "id": id, "result": r}),
                Err((code, m)) => json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": m}}),
            };
            writeln!(out, "{msg}")?;
            out.flush()?;
        }
    }
    Ok(())
}
