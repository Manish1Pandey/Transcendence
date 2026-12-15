use crate::query::{self, Ranking};
use anyhow::Result;
use rusqlite::Connection;
use serde::Deserialize;
use serde_json::{json, Value};
use std::path::Path;

#[derive(Deserialize)]
struct Tasks {
    task: Vec<Task>,
}

#[derive(Deserialize)]
struct Task {
    name: String,
    query: String,
    expect: Vec<String>,
}

fn tok(s: &str) -> usize {
    s.len().div_ceil(4)
}

fn words(q: &str) -> Vec<String> {
    let mut w: Vec<String> = q.to_lowercase().split(|c: char| !c.is_alphanumeric()).filter(|x| x.len() >= 3).map(String::from).collect();
    w.sort();
    w.dedup();
    w
}

fn matches(file: &str, expect: &[String]) -> Option<usize> {
    expect.iter().position(|e| file.contains(e.as_str()))
}

fn median(mut v: Vec<f64>) -> f64 {
    if v.is_empty() { return 0.0; }
    v.sort_by(|a, b| a.partial_cmp(b).unwrap());
    v[v.len() / 2]
}

/// Compares Transcendence (`context` top-10 + source of top-3) with two simulated grep baselines:
/// (A) read the 5 best-matching files in full, (B) the first 200 grep-matching lines.
/// The baselines are simulations, not live agent runs.
pub fn run(c: &Connection, root: &Path, tasks_file: &Path, rk: &Ranking) -> Result<Value> {
    let t: Tasks = toml::from_str(&std::fs::read_to_string(tasks_file)?)?;
    let files: Vec<String> = {
        let mut s = c.prepare("SELECT path FROM files")?;
        s.query_map([], |r| r.get(0))?.flatten().collect()
    };
    let contents: Vec<(String, String)> = files.iter().filter_map(|f| std::fs::read_to_string(root.join(f)).ok().map(|x| (f.clone(), x.to_lowercase()))).collect();
    let mut rows = Vec::new();
    let (mut s_a, mut s_b, mut hit1, mut hit5, mut hit10, mut grep5, mut rec10) = (vec![], vec![], 0, 0, 0, 0, 0.0);
    for task in &t.task {
        let out = query::context(c, &task.query, 10, rk)?;
        let items = out["items"].as_array().cloned().unwrap_or_default();
        let first = items.iter().position(|i| matches(i["at"].as_str().unwrap_or(""), &task.expect).is_some());
        let found: std::collections::HashSet<usize> = items.iter().filter_map(|i| matches(i["at"].as_str().unwrap_or(""), &task.expect)).collect();
        let recall = found.len() as f64 / task.expect.len() as f64;
        // Transcendence flow: rendered context + source of the top 3 symbols
        let mut flow = tok(&query::render(&out, usize::MAX));
        for it in items.iter().take(3) {
            let at = it["at"].as_str().unwrap_or("");
            if let Some((f, r)) = at.rsplit_once(':') {
                let (a, b) = r.split_once('-').unwrap_or(("1", "1"));
                let (a, b): (usize, usize) = (a.parse().unwrap_or(1), b.parse().unwrap_or(1));
                if let Ok(txt) = std::fs::read_to_string(root.join(f)) {
                    flow += tok(&txt.lines().skip(a - 1).take(b - a + 1).collect::<Vec<_>>().join("\n"));
                }
            }
        }
        // baselines
        let w = words(&task.query);
        let mut ranked: Vec<(usize, &(String, String))> = contents.iter().map(|x| (w.iter().filter(|k| x.1.contains(k.as_str())).count(), x)).filter(|x| x.0 > 0).collect();
        ranked.sort_by(|a, b| b.0.cmp(&a.0).then(a.1 .0.cmp(&b.1 .0)));
        let top5: Vec<&(String, String)> = ranked.iter().take(5).map(|x| x.1).collect();
        let base_a: usize = top5.iter().map(|x| tok(&x.1)).sum();
        let g_hit = top5.iter().any(|x| matches(&x.0, &task.expect).is_some());
        let mut lines = 0usize;
        let mut base_b = 0usize;
        'o: for (f, body) in &contents {
            for l in body.lines() {
                if w.iter().any(|k| l.contains(k.as_str())) {
                    base_b += tok(l) + tok(f) + 2;
                    lines += 1;
                    if lines >= 200 { break 'o; }
                }
            }
        }
        if first == Some(0) { hit1 += 1; }
        if first.is_some_and(|p| p < 5) { hit5 += 1; }
        if first.is_some() { hit10 += 1; }
        if g_hit { grep5 += 1; }
        rec10 += recall;
        s_a.push(100.0 * (1.0 - flow as f64 / base_a.max(1) as f64));
        s_b.push(100.0 * (1.0 - flow as f64 / base_b.max(1) as f64));
        rows.push(json!({"task": task.name, "rank_first_hit": first.map(|p| p + 1), "recall10": (recall * 100.0).round() / 100.0,
            "transcendence_tokens": flow, "baseline_read5_tokens": base_a, "baseline_grep200_tokens": base_b, "grep_top5_has_expected": g_hit}));
    }
    let n = t.task.len() as f64;
    Ok(json!({
        "tasks": t.task.len(),
        "transcendence": {"hit@1": hit1, "hit@5": hit5, "hit@10": hit10, "mean_recall@10": (rec10 / n * 100.0).round() / 100.0},
        "grep_baseline_top5_files_contain_expected": grep5,
        "median_token_saving_vs_read5_pct": median(s_a).round(),
        "median_token_saving_vs_grep200_pct": median(s_b).round(),
        "note": "baselines are simulated (agent reads top-5 matching files / first 200 grep lines); not live agent runs",
        "items": rows,
    }))
}
