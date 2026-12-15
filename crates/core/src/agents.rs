//! Agents: per agent, which models it used, how big its context got, how often it was compacted, retried or moved to
//! another model, which skills it loaded, and the permission mode it ran in. Instruction and memory files are listed
//! from where the profile says they live. Everything comes from events and files; nothing is assumed.
use crate::events::rows;
use crate::profile;
use anyhow::Result;
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::path::Path;

const MAX_ACTORS: usize = 50;
const MAX_LIST: usize = 50;
const MAX_RETRIES: usize = 20;

#[derive(Default)]
struct Actor {
    requests: i64,
    models: BTreeSet<String>,
    ctx_max: i64,
    ctx_last: i64,
    ctx_sum: i64,
    compactions: i64,
    retries: i64,
    tools: i64,
    failed: i64,
    skills: BTreeMap<String, i64>,
}

fn file_info(path: &Path, scope: &str) -> Value {
    let m = std::fs::metadata(path).ok().filter(|m| m.is_file());
    let modified = m.as_ref().and_then(|m| m.modified().ok()).and_then(|x| x.duration_since(std::time::UNIX_EPOCH).ok()).map(|d| d.as_millis() as i64);
    json!({"path": path.display().to_string(), "scope": scope, "exists": m.is_some(), "bytes": m.as_ref().map(|m| m.len()), "modified_ms": modified})
}

pub fn overview(c: &Connection, root: &Path, to: &str, days: i64) -> Result<Value> {
    let days = days.clamp(1, 90);
    let end = chrono::NaiveDate::parse_from_str(to, "%Y-%m-%d").map_err(|_| anyhow::anyhow!("bad day: {to}"))?;
    let (f, t) = ((end - chrono::Duration::days(days - 1)).format("%Y-%m-%d").to_string(), end.format("%Y-%m-%d").to_string());
    let profiles = profile::all()?;
    let (mut skill_tool, mut skill_key) = (None, None);
    for p in &profiles {
        if skill_tool.is_none() { skill_tool = p.agents.skill_tool.clone(); }
        if skill_key.is_none() { skill_key = p.agents.skill_key.clone(); }
    }

    let mut actors: HashMap<(String, String), Actor> = HashMap::new();
    let mut models: BTreeMap<String, [i64; 4]> = BTreeMap::new(); // requests, in, out, cache
    for r in rows(c, "SELECT session, actor, model, COALESCE(tin,0) tin, COALESCE(tout,0) tout, COALESCE(tcache,0) tcache FROM events
        WHERE day>=?1 AND day<=?2 AND model IS NOT NULL AND model<>'' AND COALESCE(tin,0)+COALESCE(tout,0)+COALESCE(tcache,0)>0 ORDER BY ts_ms, id", &[&f, &t])? {
        let (tin, tout, tc) = (r["tin"].as_i64().unwrap_or(0), r["tout"].as_i64().unwrap_or(0), r["tcache"].as_i64().unwrap_or(0));
        let model = r["model"].as_str().unwrap_or("").to_string();
        let m = models.entry(model.clone()).or_default();
        m[0] += 1; m[1] += tin; m[2] += tout; m[3] += tc;
        let a = actors.entry((r["session"].as_str().unwrap_or("").into(), r["actor"].as_str().unwrap_or("").into())).or_default();
        a.requests += 1;
        a.models.insert(model);
        let ctx = tin + tc; // what the request carried in: fresh input plus everything read from or written to the cache
        a.ctx_max = a.ctx_max.max(ctx); a.ctx_last = ctx; a.ctx_sum += ctx;
    }

    // Tool calls, failures and skills per agent.
    let mut skills: BTreeMap<String, (i64, i64)> = BTreeMap::new();
    for r in rows(c, "SELECT session, actor, name, input, ok, ts_ms FROM events WHERE kind='tool_call' AND day>=?1 AND day<=?2", &[&f, &t])? {
        let a = actors.entry((r["session"].as_str().unwrap_or("").into(), r["actor"].as_str().unwrap_or("").into())).or_default();
        a.tools += 1;
        if r["ok"].as_i64() == Some(0) { a.failed += 1; }
        if skill_tool.as_deref() == Some(r["name"].as_str().unwrap_or("\u{0}")) {
            let key = skill_key.as_deref().unwrap_or("");
            let name = serde_json::from_str::<Value>(r["input"].as_str().unwrap_or("")).ok().and_then(|v| v.get(key).and_then(|x| x.as_str()).map(String::from));
            if let Some(n) = name {
                *a.skills.entry(n.clone()).or_default() += 1;
                let e = skills.entry(n).or_default(); e.0 += 1; e.1 = e.1.max(r["ts_ms"].as_i64().unwrap_or(0));
            }
        }
    }

    // What kind of agent each subagent is, from its start event.
    let mut types: HashMap<(String, String), String> = HashMap::new();
    for r in rows(c, "SELECT session, actor, json_extract(meta,'$.agent_type') agent_type FROM events WHERE kind='agent_start' AND day>=?1 AND day<=?2", &[&f, &t])? {
        if let Some(ty) = r["agent_type"].as_str().filter(|s| !s.is_empty()) { types.insert((r["session"].as_str().unwrap_or("").into(), r["actor"].as_str().unwrap_or("").into()), ty.into()); }
    }

    // Compactions, retries, fallbacks and refusals (kept from transcript system records).
    let compactions = rows(c, "SELECT ts_ms, day, session, actor, meta FROM events WHERE kind='compaction' AND day>=?1 AND day<=?2 ORDER BY ts_ms DESC, id DESC", &[&f, &t])?;
    let mut comp_out = Vec::new();
    for r in &compactions {
        let m: Value = serde_json::from_str(r["meta"].as_str().unwrap_or("")).unwrap_or(Value::Null);
        actors.entry((r["session"].as_str().unwrap_or("").into(), r["actor"].as_str().unwrap_or("").into())).or_default().compactions += 1;
        if comp_out.len() < MAX_LIST {
            comp_out.push(json!({"ts_ms": r["ts_ms"], "day": r["day"], "session": r["session"], "actor": r["actor"], "trigger": m["trigger"], "pre_tokens": m["pre_tokens"], "post_tokens": m["post_tokens"], "duration_ms": m["duration_ms"]}));
        }
    }
    let retry_rows = rows(c, "SELECT ts_ms, session, actor, output, meta FROM events WHERE kind='api_retry' AND day>=?1 AND day<=?2 ORDER BY ts_ms DESC, id DESC", &[&f, &t])?;
    let mut by_source: BTreeMap<String, i64> = BTreeMap::new();
    let mut retry_out = Vec::new();
    for r in &retry_rows {
        let m: Value = serde_json::from_str(r["meta"].as_str().unwrap_or("")).unwrap_or(Value::Null);
        actors.entry((r["session"].as_str().unwrap_or("").into(), r["actor"].as_str().unwrap_or("").into())).or_default().retries += 1;
        *by_source.entry(m["source"].as_str().unwrap_or("unknown").to_string()).or_default() += 1;
        if retry_out.len() < MAX_RETRIES {
            retry_out.push(json!({"ts_ms": r["ts_ms"], "session": r["session"], "actor": r["actor"], "attempt": m["attempt"], "max": m["max"], "wait_ms": m["wait_ms"], "source": m["source"], "message": r["output"]}));
        }
    }
    let fallbacks: Vec<Value> = rows(c, "SELECT ts_ms, session, meta FROM events WHERE kind='model_fallback' AND day>=?1 AND day<=?2 ORDER BY ts_ms DESC, id DESC LIMIT 50", &[&f, &t])?
        .into_iter().map(|r| { let m: Value = serde_json::from_str(r["meta"].as_str().unwrap_or("")).unwrap_or(Value::Null); json!({"ts_ms": r["ts_ms"], "session": r["session"], "from": m["from"], "to": m["to"], "trigger": m["trigger"], "scope": m["scope"]}) }).collect();
    let refusals: i64 = c.query_row("SELECT COUNT(*) FROM events WHERE kind='model_refusal' AND day>=?1 AND day<=?2", rusqlite::params![f, t], |r| r.get(0))?;

    // Permission mode, as the agent's hooks reported it.
    let modes = rows(c, "SELECT json_extract(meta,'$.permission_mode') mode, COUNT(*) events, MAX(ts_ms) last_ms FROM events WHERE day>=?1 AND day<=?2 AND json_extract(meta,'$.permission_mode') IS NOT NULL GROUP BY mode ORDER BY events DESC", &[&f, &t])?;

    // Instruction and memory files.
    let mut instructions = Vec::new();
    let mut memory_glob = None;
    for p in &profiles {
        for i in &p.agents.instruction_files {
            let (path, scope) = if i.starts_with("~/") || i.starts_with('/') { (profile::expand(i), "user") } else { (root.join(i), "project") };
            instructions.push(file_info(&path, scope));
        }
        if memory_glob.is_none() { memory_glob = p.agents.memory_glob.clone(); }
    }
    let mut memory_files = Vec::new();
    let mut memory_pattern = Value::Null;
    if let Some(g) = &memory_glob {
        let key: String = root.to_string_lossy().chars().map(|ch| if ch.is_ascii_alphanumeric() { ch } else { '-' }).collect();
        let pat = profile::expand(&g.replace("{project_key}", &key)).display().to_string();
        memory_pattern = json!(pat);
        let mut found: Vec<_> = glob::glob(&pat)?.flatten().collect();
        found.sort();
        for p in found.iter().take(MAX_LIST) { memory_files.push(file_info(p, "memory")); }
    }

    let mut actor_rows: Vec<Value> = actors.iter().map(|((session, actor), a)| {
        json!({"session": session, "actor": actor, "agent_type": types.get(&(session.clone(), actor.clone())), "requests": a.requests, "models": a.models,
            "context": {"max": a.ctx_max, "last": a.ctx_last, "avg": if a.requests > 0 { a.ctx_sum / a.requests } else { 0 }},
            "compactions": a.compactions, "retries": a.retries, "tool_calls": a.tools, "failed_calls": a.failed,
            "skills": a.skills.iter().map(|(n, k)| json!({"name": n, "uses": k})).collect::<Vec<_>>()})
    }).collect();
    actor_rows.sort_by(|a, b| b["requests"].as_i64().cmp(&a["requests"].as_i64()).then(b["tool_calls"].as_i64().cmp(&a["tool_calls"].as_i64())).then(a["actor"].as_str().cmp(&b["actor"].as_str())).then(a["session"].as_str().cmp(&b["session"].as_str())));
    let actors_total = actor_rows.len();
    actor_rows.truncate(MAX_ACTORS);

    Ok(json!({
        "from": f, "to": t, "days": days,
        "models": models.iter().map(|(m, v)| json!({"model": m, "requests": v[0], "tokens_in": v[1], "tokens_out": v[2], "tokens_cache": v[3]})).collect::<Vec<_>>(),
        "actors": actor_rows, "actors_total": actors_total,
        "skills": skills.iter().map(|(n, (k, last))| json!({"name": n, "uses": k, "last_ms": last})).collect::<Vec<_>>(),
        "compactions": comp_out, "compactions_total": compactions.len(),
        "retries": {"total": retry_rows.len(), "by_source": by_source.iter().map(|(s, n)| json!({"source": s, "count": n})).collect::<Vec<_>>(), "latest": retry_out},
        "fallbacks": fallbacks, "refusals": refusals,
        "permission_modes": modes,
        "instructions": instructions,
        "memory": {"pattern": memory_pattern, "files": memory_files},
        "not_available": [
            "which instruction files an agent actually loaded for a request: only the files that exist are listed",
            "the permission mode of events recorded before the hook began reporting it",
            "context size for a request with no token counts (hook events carry none; only transcripts do)",
        ],
    }))
}
