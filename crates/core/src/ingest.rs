//! Turn agent hook payloads and transcripts into events, via an adapter profile.
use crate::events::{self, Ev, Redactor};
use crate::profile::{as_text, dig, expand, Profile};
use anyhow::Result;
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::HashSet;
use std::io::BufRead;

fn now_ms() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as i64).unwrap_or(0)
}

pub fn get_s(v: &Value, path: &str) -> String {
    if path.is_empty() { return String::new(); }
    dig(v, path).map(as_text).unwrap_or_default()
}

fn get_i(v: &Value, path: &str) -> Option<i64> {
    if path.is_empty() { return None; }
    dig(v, path).and_then(|x| x.as_i64().or_else(|| x.as_str().and_then(|s| s.parse().ok())))
}

/// One hook invocation. Observer only: caller prints nothing and always exits 0.
pub fn hook(c: &Connection, r: &Redactor, p: &Profile, event: &str, payload: &Value) -> Result<()> {
    let pl = &p.payload;
    let ts = now_ms();
    let agent = get_s(payload, &pl.agent);
    let session = get_s(payload, &pl.session);
    let agent_actor = format!("subagent:{agent}");
    // The firing log: every time the agent ran our hook, whatever it turns into.
    c.execute("INSERT INTO hook_firings(ts_ms,day,profile,event,session,tool) VALUES(?1,?2,?3,?4,?5,?6)", rusqlite::params![ts, events::local_day(ts), p.name, event, session, get_s(payload, &pl.tool)])?;
    let mut e = Ev {
        ts_ms: ts,
        meta: json!({"keys": payload.as_object().map(|o| o.keys().cloned().collect::<Vec<_>>()).unwrap_or_default()}),
        session: session.clone(),
        project: get_s(payload, &pl.cwd),
        actor: if agent.is_empty() { "agent".into() } else { agent_actor.clone() },
        source: "hook".into(),
        ..Default::default()
    };
    let agent_type = get_s(payload, &pl.agent_type);
    if !agent_type.is_empty() { e.meta["agent_type"] = json!(agent_type); }
    let mode = get_s(payload, &pl.permission_mode);
    if !mode.is_empty() { e.meta["permission_mode"] = json!(mode); }
    let kind = p.kinds.get(event).map(|s| s.as_str()).unwrap_or("other");
    let uid_fallback = |e: &Ev| format!("hook:{}:{}:{ts}", e.session, e.name);
    match kind {
        "prompt" => {
            let text = get_s(payload, &pl.prompt);
            e.uid = format!("hook:{session}:{event}:{ts}");
            if p.is_system_prompt(&text) {
                e.actor = "system".into();
                e.kind = "system_notice".into();
                e.output = text;
            } else {
                e.actor = "user".into();
                e.kind = "prompt".into();
                e.input = text;
                if events::dup_prompt(c, r, &e.session, ts, &e.input, "hook") { return Ok(()); }
            }
            events::put(c, r, &e, false)
        }
        "tool_start" => {
            e.kind = "tool_call".into();
            e.name = get_s(payload, &pl.tool);
            e.input = get_s(payload, &pl.tool_input);
            e.uid = get_s(payload, &pl.tool_id);
            if e.uid.is_empty() { e.uid = uid_fallback(&e); }
            events::put(c, r, &e, true)
        }
        "tool_end" | "tool_fail" => {
            e.kind = "tool_call".into();
            e.name = get_s(payload, &pl.tool);
            e.input = get_s(payload, &pl.tool_input);
            e.uid = get_s(payload, &pl.tool_id);
            if e.uid.is_empty() { e.uid = uid_fallback(&e); }
            e.ms = get_i(payload, &pl.duration);
            if kind == "tool_fail" {
                e.ok = Some(false);
                e.output = get_s(payload, &pl.error);
            } else {
                e.output = get_s(payload, &pl.tool_output);
                let failed = dig(payload, &pl.tool_output).and_then(|o| o.get("is_error")).and_then(|b| b.as_bool()).unwrap_or(false);
                e.ok = Some(!failed);
            }
            events::finish(c, r, &e)
        }
        "turn_end" | "agent_end" | "session_end" => {
            // Whatever is still open will never report back: close it as abandoned.
            match kind {
                "turn_end" => { events::close_open(c, &session, Some("agent"), ts)?; }
                "agent_end" if !agent.is_empty() => { events::close_open(c, &session, Some(&agent_actor), ts)?; }
                "session_end" => { events::close_open(c, &session, None, ts)?; }
                _ => {}
            }
            e.kind = kind.into();
            e.name = event.to_string();
            e.output = get_s(payload, &pl.message);
            e.uid = format!("hook:{session}:{event}:{ts}");
            events::put(c, r, &e, false)
        }
        _ => {
            e.kind = if kind == "other" { "event".into() } else { kind.into() };
            e.name = event.to_string();
            e.uid = format!("hook:{session}:{event}:{ts}");
            events::put(c, r, &e, false)
        }
    }
}

fn ts_of(v: &Value, key: &str) -> i64 {
    v.get(key).and_then(|t| t.as_str()).and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok()).map(|d| d.timestamp_millis()).unwrap_or(0)
}

fn block_text(c: &Value) -> String {
    match c {
        Value::String(s) => s.clone(),
        Value::Array(a) => a.iter().filter_map(|b| b.get("text").and_then(|t| t.as_str())).collect::<Vec<_>>().join("\n"),
        _ => String::new(),
    }
}

pub struct ImportStats {
    pub files: usize,
    pub events: usize,
}

/// Import past sessions from transcript files. Idempotent (events keyed by record id).
pub fn import(c: &Connection, r: &Redactor, p: &Profile, since_ms: i64) -> Result<ImportStats> {
    let t = p.transcripts.as_ref().ok_or_else(|| anyhow::anyhow!("profile '{}' has no transcripts section", p.name))?;
    anyhow::ensure!(t.format == "blocks-v1", "unsupported transcript format '{}'", t.format);
    let mut paths: Vec<std::path::PathBuf> = Vec::new();
    for g in &t.globs {
        paths.extend(glob::glob(&expand(g).to_string_lossy())?.flatten());
    }
    paths.sort();
    paths.dedup();
    let (mut files, mut n) = (0, 0);
    c.execute_batch("BEGIN")?;
    for path in paths {
        if path.metadata().and_then(|m| m.modified()).ok().and_then(|m| m.duration_since(std::time::UNIX_EPOCH).ok()).map(|d| (d.as_millis() as i64) < since_ms).unwrap_or(false) {
            continue;
        }
        files += 1;
        let mut seen_msg: HashSet<String> = HashSet::new();
        let f = std::fs::File::open(&path)?;
        for line in std::io::BufReader::new(f).lines().map_while(|l| l.ok()) {
            let Ok(rec) = serde_json::from_str::<Value>(&line) else { continue };
            let ty = get_s(&rec, &t.type_key);
            if ty == "system" {
                // System records the profile names (compactions, retries, model fallbacks) become events of their own kind.
                let sub = rec.get("subtype").and_then(|x| x.as_str()).unwrap_or("");
                let Some(se) = p.agents.system_events.iter().find(|x| x.subtype == sub) else { continue };
                let ts = ts_of(&rec, &t.ts_key);
                let uuid = get_s(&rec, &t.uuid_key);
                if ts < since_ms || uuid.is_empty() { continue; }
                let side = dig(&rec, &t.sidechain_key).and_then(|b| b.as_bool()).unwrap_or(false);
                let aid = get_s(&rec, &t.agent_key);
                let mut meta = serde_json::Map::new();
                for (k, path) in &se.fields { if let Some(v) = dig(&rec, path) { meta.insert(k.clone(), v.clone()); } }
                let e = Ev {
                    uid: format!("{uuid}:sys"), ts_ms: ts, session: get_s(&rec, &t.session_key), parent: get_s(&rec, &t.parent_key), project: get_s(&rec, &t.cwd_key),
                    source: "transcript".into(), kind: se.kind.clone(), name: se.subtype.clone(),
                    actor: match (side, aid.is_empty()) { (true, false) => format!("subagent:{aid}"), (true, true) => "subagent".into(), _ => "agent".into() },
                    output: se.text_path.as_ref().map(|tp| get_s(&rec, tp)).unwrap_or_default(),
                    meta: Value::Object(meta), ..Default::default()
                };
                events::put(c, r, &e, false)?;
                n += 1;
                continue;
            }
            if ty != "user" && ty != "assistant" { continue; }
            let ts = ts_of(&rec, &t.ts_key);
            if ts < since_ms { continue; }
            let uuid = get_s(&rec, &t.uuid_key);
            let base = Ev {
                ts_ms: ts,
                session: get_s(&rec, &t.session_key),
                parent: get_s(&rec, &t.parent_key),
                project: get_s(&rec, &t.cwd_key),
                model: get_s(&rec, &t.model_path),
                source: "transcript".into(),
                actor: {
                    let side = dig(&rec, &t.sidechain_key).and_then(|b| b.as_bool()).unwrap_or(false);
                    let aid = get_s(&rec, &t.agent_key);
                    match (side, aid.is_empty()) {
                        (true, false) => format!("subagent:{aid}"),
                        (true, true) => "subagent".into(),
                        _ if ty == "user" => "user".into(),
                        _ => "agent".into(),
                    }
                },
                ..Default::default()
            };
            let content = rec.get("message").and_then(|m| m.get("content")).cloned().unwrap_or(Value::Null);
            let usage = dig(&rec, &t.usage_path).cloned().unwrap_or(Value::Null);
            let mid = get_s(&rec, &t.message_id_path);
            let first_of_msg = ty == "assistant" && !mid.is_empty() && seen_msg.insert(mid);
            let (tin, tout, tcache) = if first_of_msg {
                let g = |k: &str| usage.get(k).and_then(|x| x.as_i64()).unwrap_or(0);
                (g("input_tokens"), g("output_tokens"), g("cache_read_input_tokens") + g("cache_creation_input_tokens"))
            } else { (0, 0, 0) };
            let blocks: Vec<Value> = match &content {
                Value::Array(a) => a.clone(),
                Value::String(s) => vec![json!({"type": "text", "text": s})],
                _ => vec![],
            };
            let mut used_tokens = false;
            for (i, b) in blocks.iter().enumerate() {
                let bt = b.get("type").and_then(|x| x.as_str()).unwrap_or("");
                let mut e = base.clone();
                e.uid = format!("{uuid}:{i}");
                if !used_tokens && (tin + tout + tcache) > 0 { e.tin = tin; e.tout = tout; e.tcache = tcache; used_tokens = true; }
                match (ty.as_str(), bt) {
                    ("user", "text") => {
                        let txt = b.get("text").and_then(|x| x.as_str()).unwrap_or("");
                        if txt.trim().is_empty() || p.is_skipped_prompt(txt) { continue; }
                        if p.is_system_prompt(txt) {
                            e.actor = "system".into();
                            e.kind = "system_notice".into();
                            e.output = txt.to_string();
                        } else if e.actor.starts_with("subagent") {
                            e.kind = "task_input".into(); // the task the main agent handed to a subagent, not a user prompt
                            e.input = txt.to_string();
                        } else {
                            if events::dup_prompt(c, r, &e.session, e.ts_ms, txt, "transcript") { continue; }
                            e.kind = "prompt".into();
                            e.input = txt.to_string();
                        }
                        events::put(c, r, &e, false)?;
                    }
                    ("user", "tool_result") => {
                        e.uid = b.get("tool_use_id").and_then(|x| x.as_str()).unwrap_or("").to_string();
                        if e.uid.is_empty() { continue; }
                        e.kind = "tool_call".into();
                        e.output = block_text(b.get("content").unwrap_or(&Value::Null));
                        e.ok = Some(!b.get("is_error").and_then(|x| x.as_bool()).unwrap_or(false));
                        events::finish(c, r, &e)?;
                    }
                    ("assistant", "text") => {
                        e.kind = "assistant_text".into();
                        e.output = b.get("text").and_then(|x| x.as_str()).unwrap_or("").to_string();
                        events::put(c, r, &e, false)?;
                    }
                    ("assistant", "thinking") => {
                        let txt = b.get("thinking").and_then(|x| x.as_str()).unwrap_or("");
                        e.kind = "thinking".into();
                        e.input = txt.to_string();
                        e.meta = json!({"stored": !txt.trim().is_empty(), "duration_ms": rec.get("thinkingDurationMs")});
                        events::put(c, r, &e, false)?;
                    }
                    ("assistant", "tool_use") => {
                        e.uid = b.get("id").and_then(|x| x.as_str()).unwrap_or(&e.uid).to_string();
                        e.kind = "tool_call".into();
                        e.name = b.get("name").and_then(|x| x.as_str()).unwrap_or("").to_string();
                        e.input = b.get("input").map(|x| x.to_string()).unwrap_or_default();
                        events::put(c, r, &e, false)?;
                    }
                    _ => continue,
                }
                n += 1;
            }
        }
    }
    c.execute_batch("COMMIT")?;
    Ok(ImportStats { files, events: n })
}
