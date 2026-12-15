use anyhow::{anyhow, Result};
use rusqlite::{params, Connection};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet, VecDeque};
use std::path::Path;

#[derive(Clone)]
pub struct Sym {
    pub id: i64,
    pub file: String,
    pub name: String,
    pub kind: String,
    pub start: i64,
    pub end: i64,
    pub sig: String,
}

fn sym_from(r: &rusqlite::Row) -> rusqlite::Result<Sym> {
    Ok(Sym { id: r.get(0)?, file: r.get(1)?, name: r.get(2)?, kind: r.get(3)?, start: r.get(4)?, end: r.get(5)?, sig: r.get(6)? })
}
const COLS: &str = "id,file,name,kind,start_line,end_line,sig";

fn loc(s: &Sym) -> String {
    format!("{}:{}-{}", s.file, s.start, s.end)
}

fn item(s: &Sym) -> Value {
    json!({"id": s.id, "name": s.name, "kind": s.kind, "at": loc(s), "sig": s.sig})
}

/// Resolve `name` or `file:name` to symbols.
pub fn find(c: &Connection, q: &str) -> Result<Vec<Sym>> {
    let (file, name) = match q.rsplit_once(':') {
        Some((f, n)) if !f.is_empty() && !n.is_empty() => (Some(f), n),
        _ => (None, q),
    };
    let mut out = Vec::new();
    if let Some(f) = file {
        let mut st = c.prepare(&format!("SELECT {COLS} FROM symbols WHERE name=?1 AND file LIKE ?2"))?;
        for r in st.query_map(params![name, format!("%{f}%")], sym_from)? { out.push(r?); }
    } else {
        let mut st = c.prepare(&format!("SELECT {COLS} FROM symbols WHERE name=?1"))?;
        for r in st.query_map([name], sym_from)? { out.push(r?); }
    }
    Ok(out)
}

fn one(c: &Connection, q: &str) -> Result<Sym> {
    let m = find(c, q)?;
    match m.len() {
        0 => Err(anyhow!("no symbol '{q}'")),
        1 => Ok(m[0].clone()),
        _ => Err(anyhow!("'{q}' is ambiguous ({} matches); use file:name. Matches:\n{}", m.len(),
            m.iter().map(|s| format!("  {} {}", s.kind, loc(s))).collect::<Vec<_>>().join("\n"))),
    }
}

pub fn source(c: &Connection, root: &Path, q: &str) -> Result<Value> {
    let s = one(c, q)?;
    let text = std::fs::read_to_string(root.join(&s.file))?;
    let body: Vec<&str> = text.lines().skip(s.start as usize - 1).take((s.end - s.start + 1) as usize).collect();
    Ok(json!({"at": loc(&s), "source": body.join("\n")}))
}

pub fn explain(c: &Connection, q: &str) -> Result<Value> {
    let s = one(c, q)?;
    let callees: i64 = c.query_row("SELECT COUNT(*) FROM edges WHERE src=?1", [s.id], |r| r.get(0))?;
    let callers: i64 = c.query_row("SELECT COUNT(*) FROM edges WHERE dst=?1", [s.id], |r| r.get(0))?;
    let parent: Option<String> = c.query_row("SELECT p.name FROM symbols p, symbols s WHERE s.id=?1 AND p.id=s.parent", [s.id], |r| r.get(0)).ok();
    Ok(json!({"symbol": item(&s), "parent": parent, "callers": callers, "callees": callees}))
}

pub fn calls(c: &Connection, q: &str) -> Result<Value> {
    let s = one(c, q)?;
    let mut out = Vec::new();
    let mut st = c.prepare("SELECT e.callee,e.line,e.trust,e.dst FROM edges e WHERE e.src=?1 ORDER BY e.line")?;
    for r in st.query_map([s.id], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?, r.get::<_, String>(2)?, r.get::<_, Option<i64>>(3)?)))? {
        let (callee, line, trust, dst) = r?;
        let at = dst.and_then(|d| sym_by_id(c, d).ok()).map(|x| loc(&x));
        out.push(json!({"dir": "calls", "name": callee, "line": line, "trust": trust, "at": at}));
    }
    let mut st = c.prepare("SELECT e.src,e.line,e.trust FROM edges e WHERE e.dst=?1 ORDER BY e.src")?;
    for r in st.query_map([s.id], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?, r.get::<_, String>(2)?)))? {
        let (src, line, trust) = r?;
        if let Ok(x) = sym_by_id(c, src) {
            out.push(json!({"dir": "called_by", "name": x.name, "line": line, "trust": trust, "at": loc(&x)}));
        }
    }
    Ok(json!({"symbol": loc(&s), "items": out}))
}

fn sym_by_id(c: &Connection, id: i64) -> Result<Sym> {
    Ok(c.query_row(&format!("SELECT {COLS} FROM symbols WHERE id=?1"), [id], sym_from)?)
}

fn adj(c: &Connection, reverse: bool, all: bool) -> Result<HashMap<i64, Vec<(i64, String)>>> {
    let f = if all { "" } else { " AND trust != '?'" };
    let q = if reverse { format!("SELECT dst,src,trust FROM edges WHERE dst IS NOT NULL{f}") } else { format!("SELECT src,dst,trust FROM edges WHERE dst IS NOT NULL{f}") };
    let mut m: HashMap<i64, Vec<(i64, String)>> = HashMap::new();
    let mut st = c.prepare(&q)?;
    for r in st.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?, r.get::<_, String>(2)?)))? {
        let (a, b, t) = r?;
        m.entry(a).or_default().push((b, t));
    }
    Ok(m)
}

pub fn impact(c: &Connection, q: &str, depth: usize, all: bool) -> Result<Value> {
    let s = one(c, q)?;
    let g = adj(c, true, all)?;
    let mut seen: HashSet<i64> = HashSet::from([s.id]);
    let mut dq = VecDeque::from([(s.id, 0usize)]);
    let mut out = Vec::new();
    while let Some((n, d)) = dq.pop_front() {
        if d == depth { continue; }
        for (m, t) in g.get(&n).cloned().unwrap_or_default() {
            if seen.insert(m) {
                if let Ok(x) = sym_by_id(c, m) {
                    out.push(json!({"depth": d + 1, "name": x.name, "at": loc(&x), "trust": t}));
                }
                dq.push_back((m, d + 1));
            }
        }
    }
    let amb: i64 = c.query_row("SELECT COUNT(*) FROM edges WHERE dst=?1 AND trust='?'", [s.id], |r| r.get(0)).unwrap_or(0);
    let note = if all || amb == 0 { Value::Null } else { json!(format!("{amb} direct ambiguous (?) caller link(s) excluded; use --all")) };
    Ok(json!({"symbol": loc(&s), "affected": out.len(), "note": note, "items": out}))
}

pub fn path(c: &Connection, a: &str, b: &str, all: bool) -> Result<Value> {
    let (sa, sb) = (one(c, a)?, one(c, b)?);
    let g = adj(c, false, all)?;
    let mut prev: HashMap<i64, i64> = HashMap::new();
    let mut dq = VecDeque::from([sa.id]);
    let mut seen: HashSet<i64> = HashSet::from([sa.id]);
    while let Some(n) = dq.pop_front() {
        if n == sb.id { break; }
        for (m, _) in g.get(&n).cloned().unwrap_or_default() {
            if seen.insert(m) { prev.insert(m, n); dq.push_back(m); }
        }
    }
    if !seen.contains(&sb.id) { return Ok(json!({"found": false, "items": []})); }
    let mut chain = vec![sb.id];
    while let Some(p) = prev.get(chain.last().unwrap()) { chain.push(*p); }
    chain.reverse();
    let items: Vec<Value> = chain.iter().filter_map(|i| sym_by_id(c, *i).ok()).map(|x| json!({"name": x.name, "at": loc(&x)})).collect();
    Ok(json!({"found": true, "hops": items.len() - 1, "items": items}))
}

pub fn deps(c: &Connection, file: &str) -> Result<Value> {
    let mut st = c.prepare("SELECT file,target FROM imports WHERE file LIKE ?1")?;
    let items: Vec<Value> = st.query_map([format!("%{file}%")], |r| Ok(json!({"file": r.get::<_, String>(0)?, "import": r.get::<_, String>(1)?})))?.flatten().collect();
    Ok(json!({"items": items}))
}

/// Light suffix stemmer so `monitoring`/`monitors` meet `monitor` and `changes` meets `change`.
fn stem(w: &str) -> String {
    for suf in ["ing", "ed", "es", "s"] {
        if let Some(b) = w.strip_suffix(suf) {
            if b.len() >= 4 && w.len() > 4 {
                return b.to_string();
            }
        }
    }
    w.to_string()
}

fn words(s: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut cur = String::new();
    let mut prev_lower = false;
    for ch in s.chars() {
        if ch.is_alphanumeric() {
            if ch.is_uppercase() && prev_lower && !cur.is_empty() { out.push(std::mem::take(&mut cur)); }
            prev_lower = ch.is_lowercase();
            cur.extend(ch.to_lowercase());
        } else {
            if !cur.is_empty() { out.push(std::mem::take(&mut cur)); }
            prev_lower = false;
        }
    }
    if !cur.is_empty() { out.push(cur); }
    out.into_iter().filter(|w| w.len() >= 3).map(|w| stem(&w)).collect()
}

#[derive(serde::Deserialize, Clone)]
pub struct Ranking {
    pub deprioritize: Vec<String>,
    pub penalty: f64,
    pub centrality: f64,
    #[serde(default)]
    pub stopwords: Vec<String>,
}

impl Ranking {
    pub fn load(root: &Path) -> Result<Ranking> {
        let user = crate::profile::project_dir(root).join("ranking.toml");
        let src = if user.is_file() { std::fs::read_to_string(user)? } else { include_str!("../config/ranking.toml").to_string() };
        Ok(toml::from_str(&src)?)
    }
}

/// Rank symbols for a task: IDF-weighted word matches on name / signature / path, coverage of
/// distinct query words, centrality (callers), and a penalty for tests/generated/build paths.
pub fn context(c: &Connection, task: &str, limit: usize, rk: &Ranking) -> Result<Value> {
    let toks: Vec<String> = { let mut v: Vec<String> = words(task).into_iter().filter(|w| !rk.stopwords.contains(w)).collect(); v.sort(); v.dedup(); v };
    if toks.is_empty() { return Ok(json!({"task": task, "items": []})); }
    let mut st = c.prepare(&format!("SELECT {COLS} FROM symbols"))?;
    let all: Vec<Sym> = st.query_map([], sym_from)?.flatten().collect();
    let mut callers: HashMap<i64, i64> = HashMap::new();
    {
        let mut st = c.prepare("SELECT dst,COUNT(*) FROM edges WHERE dst IS NOT NULL AND trust!='?' GROUP BY dst")?;
        for r in st.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?)))? { let (d, n) = r?; callers.insert(d, n); }
    }
    let docs: HashMap<i64, HashSet<String>> = {
        let mut st = c.prepare("SELECT id, doc FROM symbols WHERE doc IS NOT NULL AND doc != ''")?;
        st.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)))?.flatten().map(|(i, d)| (i, words(&d).into_iter().collect())).collect()
    };
    let file_docs: HashMap<String, HashSet<String>> = {
        let mut st = c.prepare("SELECT path, doc FROM files WHERE doc IS NOT NULL AND doc != ''")?;
        st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?.flatten().map(|(p, d)| (p, words(&d).into_iter().collect())).collect()
    };
    // A word counts as present when it is there, or (for longer words) when a described word starts with it:
    // "postgres" finds "postgresql".
    let has = |set: &HashSet<String>, t: &str| set.contains(t) || (t.len() >= 5 && set.iter().any(|w| w.len() > t.len() && w.starts_with(t)));
    let prepped: Vec<(HashSet<String>, HashSet<String>, HashSet<String>, String, String)> = all.iter().map(|s| {
        let stem = std::path::Path::new(&s.file).file_stem().and_then(|x| x.to_str()).unwrap_or("").to_lowercase();
        (words(&s.name).into_iter().collect(), words(&s.sig).into_iter().collect(), words(&s.file).into_iter().collect(), s.name.to_lowercase(), stem)
    }).collect();
    let n = all.len() as f64;
    let mut idf: HashMap<&str, f64> = HashMap::new();
    for t in &toks {
        let df = prepped.iter().filter(|p| p.0.contains(t) || p.3.contains(t.as_str())).count() as f64;
        idf.insert(t.as_str(), (1.0 + n / (1.0 + df)).ln());
    }
    let mut scored: Vec<(f64, usize)> = Vec::new();
    for (i, s) in all.iter().enumerate() {
        let (nw, sw, fw, lname, stem) = &prepped[i];
        let (mut sc, mut hit) = (0.0, 0usize);
        for t in &toks {
            let w = idf[t.as_str()];
            let mut m = 0.0;
            if nw.contains(t) { m += 5.0 * w; } else if lname.contains(t.as_str()) { m += 2.0 * w; }
            if sw.contains(t) { m += 1.0 * w; }
            if fw.contains(t) { m += 1.5 * w; }
            if stem == t { m += 3.0 * w; }
            if docs.get(&s.id).is_some_and(|d| has(d, t)) { m += 1.5 * w; }
            if file_docs.get(&s.file).is_some_and(|d| has(d, t)) { m += 1.0 * w; }
            if m > 0.0 { hit += 1; sc += m; }
        }
        if sc == 0.0 { continue; }
        sc *= 0.5 + hit as f64 / toks.len() as f64;
        sc *= 1.0 + rk.centrality * (1.0 + *callers.get(&s.id).unwrap_or(&0) as f64).ln();
        let p = format!("/{}", s.file.to_lowercase());
        if rk.deprioritize.iter().any(|d| p.contains(&d.to_lowercase())) { sc *= rk.penalty; }
        scored.push((sc, i));
    }
    scored.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap().then(all[a.1].file.cmp(&all[b.1].file)));
    // Spread the answer over files: at most three symbols of one file first, the rest only if there is room.
    {
        let (mut first, mut rest): (Vec<(f64, usize)>, Vec<(f64, usize)>) = (vec![], vec![]);
        let mut per: HashMap<&str, usize> = HashMap::new();
        for x in scored.drain(..) {
            let n = per.entry(all[x.1].file.as_str()).or_insert(0);
            *n += 1;
            if *n <= 3 { first.push(x); } else { rest.push(x); }
        }
        first.extend(rest);
        scored = first;
    }
    scored.truncate(limit);
    let mut items = Vec::new();
    for (sc, i) in &scored {
        let s = &all[*i];
        let callees: i64 = c.query_row("SELECT COUNT(*) FROM edges WHERE src=?1", [s.id], |r| r.get(0))?;
        items.push(json!({"score": (sc * 10.0).round() / 10.0, "name": s.name, "kind": s.kind, "at": loc(s), "sig": s.sig,
            "callers": callers.get(&s.id).unwrap_or(&0), "callees": callees}));
    }
    Ok(json!({"task": task, "items": items}))
}

pub fn stats(c: &Connection) -> Result<Value> {
    let n = |q: &str| -> i64 { c.query_row(q, [], |r| r.get(0)).unwrap_or(0) };
    let mut st = c.prepare("SELECT lang,COUNT(*) FROM files GROUP BY lang")?;
    let langs: Vec<Value> = st.query_map([], |r| Ok(json!({"lang": r.get::<_, String>(0)?, "files": r.get::<_, i64>(1)?})))?.flatten().collect();
    Ok(json!({"files": n("SELECT COUNT(*) FROM files"), "symbols": n("SELECT COUNT(*) FROM symbols"),
        "edges": n("SELECT COUNT(*) FROM edges"), "resolved": n("SELECT COUNT(*) FROM edges WHERE dst IS NOT NULL"),
        "ambiguous": n("SELECT COUNT(*) FROM edges WHERE trust='?'"), "items": langs}))
}

/// Compact text render, cut to ~budget tokens (chars/4).
pub fn render(v: &Value, budget: usize) -> String {
    let mut out = String::new();
    if let Value::Object(m) = v {
        for (k, val) in m {
            if k == "items" { continue; }
            if k == "source" { out.push_str(&format!("{}\n", val.as_str().unwrap_or(""))); continue; }
            out.push_str(&format!("{k}: {}\n", val.as_str().map(|s| s.to_string()).unwrap_or_else(|| val.to_string())));
        }
        if let Some(Value::Array(items)) = m.get("items") {
            for it in items {
                let line = match it {
                    Value::Object(o) => o.iter().filter(|(_, x)| !x.is_null()).map(|(k, x)| format!("{k}={}", x.as_str().map(|s| s.to_string()).unwrap_or_else(|| x.to_string()))).collect::<Vec<_>>().join(" "),
                    o => o.to_string(),
                };
                if (out.len() + line.len()) / 4 > budget { out.push_str("… (budget reached)\n"); break; }
                out.push_str(&line); out.push('\n');
            }
        }
    }
    out
}
