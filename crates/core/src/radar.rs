//! Radar map data: the code index as a file-level graph, with the files agents touched on a day marked.
use anyhow::Result;
use rusqlite::{params, Connection};
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::path::Path;

const MAX_NODES: usize = 600;
const MAX_EDGES: usize = 4000;

#[derive(Deserialize)]
pub(crate) struct Cfg {
    #[serde(default)]
    pub(crate) write_tools: Vec<String>,
    #[serde(default)]
    pub(crate) read_tools: Vec<String>,
}

pub(crate) fn cfg(root: &Path) -> Result<Cfg> {
    let user = crate::profile::project_dir(root).join("radar.toml");
    let src = if user.is_file() { std::fs::read_to_string(user)? } else { include_str!("../config/radar.toml").to_string() };
    Ok(toml::from_str(&src)?)
}

pub(crate) fn file_paths(input: &str) -> Vec<String> {
    let Ok(v) = serde_json::from_str::<Value>(input) else { return vec![] };
    ["file_path", "path", "notebook_path"].iter().filter_map(|k| v.get(k).and_then(|p| p.as_str())).map(String::from).collect()
}

pub fn radar(ix: &Connection, ev: &Connection, root: &Path, day: &str) -> Result<Value> {
    let cfg = cfg(root)?;
    let prefix = format!("{}/", root.to_string_lossy().trim_end_matches('/'));

    // Files the agents touched that day: path -> (reads, writes, last_ms).
    let mut touched: HashMap<String, (i64, i64, i64)> = HashMap::new();
    let (mut outside, mut not_indexed) = (0i64, 0i64);
    let known: HashSet<String> = { let mut st = ix.prepare("SELECT path FROM files")?; st.query_map([], |r| r.get::<_, String>(0))?.flatten().collect() };
    let mut st = ev.prepare("SELECT name, input, ts_ms FROM events WHERE day=?1 AND kind='tool_call'")?;
    for (name, input, ts) in st.query_map(params![day], |r| Ok((r.get::<_, String>(0)?, r.get::<_, Option<String>>(1)?.unwrap_or_default(), r.get::<_, i64>(2)?)))?.flatten() {
        let is_w = cfg.write_tools.contains(&name);
        if !is_w && !cfg.read_tools.contains(&name) { continue; }
        for p in file_paths(&input) {
            let Some(rel) = p.strip_prefix(&prefix) else { outside += 1; continue };
            if !known.contains(rel) { not_indexed += 1; continue; }
            let e = touched.entry(rel.to_string()).or_default();
            if is_w { e.1 += 1 } else { e.0 += 1 }
            e.2 = e.2.max(ts);
        }
    }

    // File-level edges from resolved symbol links (`?` ambiguous links are left out).
    let mut agg: HashMap<(String, String), (i64, bool)> = HashMap::new();
    let mut st = ix.prepare("SELECT a.file, b.file, e.trust FROM edges e JOIN symbols a ON a.id=e.src JOIN symbols b ON b.id=e.dst WHERE e.dst IS NOT NULL AND e.trust!='?' AND a.file!=b.file")?;
    for (a, b, t) in st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?)))?.flatten() {
        let e = agg.entry((a, b)).or_insert((0, true));
        e.0 += 1;
        e.1 &= t == "parsed";
    }
    let mut degree: HashMap<&str, i64> = HashMap::new();
    for ((a, b), (n, _)) in &agg { *degree.entry(a).or_default() += n; *degree.entry(b).or_default() += n; }

    let mut st = ix.prepare("SELECT f.path, f.lang, f.lines, (SELECT COUNT(*) FROM symbols s WHERE s.file=f.path) FROM files f ORDER BY f.path")?;
    let mut files: Vec<(String, String, i64, i64)> = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))?.flatten().collect();
    let total = files.len();
    // Keep every touched file, then the most connected ones.
    files.sort_by_key(|f| (std::cmp::Reverse(touched.contains_key(&f.0)), std::cmp::Reverse(degree.get(f.0.as_str()).copied().unwrap_or(0)), f.0.clone()));
    files.truncate(MAX_NODES);
    files.sort_by(|a, b| a.0.cmp(&b.0));
    let keep: HashSet<&str> = files.iter().map(|f| f.0.as_str()).collect();

    let nodes: Vec<Value> = files.iter().map(|(p, lang, lines, syms)| {
        let t = touched.get(p);
        json!({"path": p, "lang": lang, "lines": lines, "symbols": syms, "reads": t.map(|x| x.0).unwrap_or(0), "writes": t.map(|x| x.1).unwrap_or(0), "last_ms": t.map(|x| x.2)})
    }).collect();
    let mut edges: Vec<(&(String, String), &(i64, bool))> = agg.iter().filter(|(k, _)| keep.contains(k.0.as_str()) && keep.contains(k.1.as_str())).collect();
    edges.sort_by(|a, b| b.1 .0.cmp(&a.1 .0).then(a.0.cmp(b.0)));
    let edge_total = edges.len();
    edges.truncate(MAX_EDGES);
    let edges: Vec<Value> = edges.iter().map(|(k, v)| json!({"from": k.0, "to": k.1, "weight": v.0, "trust": if v.1 { "parsed" } else { "~" }})).collect();
    Ok(json!({
        "day": day, "files_indexed": total, "nodes": nodes, "edges": edges,
        "truncated": total > nodes.len() || edge_total > edges.len(),
        "touched": touched.len(), "touched_outside_root": outside, "touched_not_indexed": not_indexed,
    }))
}
