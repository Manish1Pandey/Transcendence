//! Generated documents: an SRS, an FRD and a DFD of the project, and a report of one day of agent activity.
//! Everything is derived from the code index, the rules file, the security tags and the event log, and every
//! derived item says where it comes from (`file:line`). What code cannot say is listed as "not derivable", and
//! can be stated in `<root>/.transcendence/docs.toml`; stated text is marked as stated, never mixed in as derived.
use anyhow::Result;
use rusqlite::Connection;
use serde::Deserialize;
use serde_json::{json, Value};
use crate::events;
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::fmt::Write as _;
use std::path::Path;

pub struct Doc {
    pub kind: String,
    pub title: String,
    pub markdown: String,
    /// A drawing for the DFD.
    pub svg: Option<String>,
}

#[derive(Deserialize)]
struct Cfg {
    title: Option<String>,
    purpose: Option<String>,
    component_depth: Option<usize>,
    #[serde(default = "d15")]
    symbols_per_component: usize,
    #[serde(default = "d25")]
    max_components: usize,
    #[serde(default = "d15")]
    max_imports: usize,
    #[serde(default = "d60")]
    max_flows: usize,
    /// Files matching any of these globs are test code: counted, but not part of the product's components or flows.
    #[serde(default)]
    test_paths: Vec<String>,
    #[serde(default)]
    requirement: Vec<Requirement>,
}
fn d15() -> usize { 15 }
fn d25() -> usize { 25 }
fn d60() -> usize { 60 }

#[derive(Deserialize)]
struct Requirement {
    id: String,
    text: String,
    priority: Option<String>,
    #[serde(default)]
    paths: Vec<String>,
}

fn cfg(root: &Path) -> Result<Cfg> {
    // The built-in values, overridden key by key by the project's file.
    let mut base: toml::Table = toml::from_str(include_str!("../config/docs.toml"))?;
    let user = crate::profile::project_dir(root).join("docs.toml");
    if user.is_file() {
        let t: toml::Table = toml::from_str(&std::fs::read_to_string(&user)?).map_err(|e| anyhow::anyhow!("docs.toml is not valid: {e}"))?;
        for (k, v) in t { base.insert(k, v); }
    }
    let src = toml::to_string(&base)?;
    let c: Cfg = toml::from_str(&src).map_err(|e| anyhow::anyhow!("docs.toml is not valid: {e}"))?;
    anyhow::ensure!(c.component_depth.map(|d| (1..=6).contains(&d)).unwrap_or(true), "docs.toml: component_depth must be 1 to 6");
    anyhow::ensure!(c.symbols_per_component > 0 && c.max_components > 0 && c.max_imports > 0 && c.max_flows > 0, "docs.toml: every limit must be above 0");
    let mut seen = BTreeSet::new();
    for p in &c.test_paths { glob::Pattern::new(p).map_err(|e| anyhow::anyhow!("docs.toml: test_paths '{p}': {e}"))?; }
    for r in &c.requirement {
        anyhow::ensure!(!r.id.trim().is_empty() && seen.insert(r.id.clone()), "docs.toml: requirement ids must be present and unique ('{}')", r.id);
        for p in &r.paths { glob::Pattern::new(p).map_err(|e| anyhow::anyhow!("docs.toml: requirement {} path '{p}': {e}", r.id))?; }
    }
    Ok(c)
}

struct Sym { name: String, kind: String, file: String, line: i64, callers: i64 }

struct Comp { name: String, files: Vec<(String, String, i64)>, symbols: i64, top: Vec<Sym>, tags: BTreeSet<String> }

struct Model {
    comps: Vec<Comp>,
    /// (from, to) component index -> (edges, all parsed)
    flows: BTreeMap<(usize, usize), (i64, bool)>,
    flows_total: usize,
    imports: Vec<(String, i64)>,
    imports_total: i64,
    external_calls: i64,
    langs: BTreeMap<String, (i64, i64)>,
    tests: (usize, i64),
    files: usize,
    lines: i64,
}

fn comp_name(path: &str, depth: usize) -> String {
    let parts: Vec<&str> = path.split('/').collect();
    let dirs = parts.len() - 1;
    if dirs == 0 { "(root)".into() } else { parts[..dirs.min(depth)].join("/") }
}

fn build(ix: &Connection, root: &Path, c: &Cfg) -> Result<Model> {
    let mut st = ix.prepare("SELECT path, COALESCE(lang,''), COALESCE(lines,0) FROM files ORDER BY path")?;
    let all_files: Vec<(String, String, i64)> = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?.flatten().collect();
    let pats: Vec<glob::Pattern> = c.test_paths.iter().filter_map(|p| glob::Pattern::new(p).ok()).collect();
    let is_test = |p: &str| pats.iter().any(|g| g.matches(p));
    let tests = (all_files.iter().filter(|f| is_test(&f.0)).count(), all_files.iter().filter(|f| is_test(&f.0)).map(|f| f.2).sum::<i64>());
    let lang_of: HashMap<&str, &str> = all_files.iter().map(|f| (f.0.as_str(), f.1.as_str())).collect();
    let files: Vec<(String, String, i64)> = all_files.iter().filter(|f| !is_test(&f.0)).cloned().collect();
    let depth = c.component_depth.unwrap_or_else(|| {
        (1..=3).find(|d| files.iter().map(|f| comp_name(&f.0, *d)).collect::<BTreeSet<_>>().len() >= 3).unwrap_or(3)
    });
    let mut langs: BTreeMap<String, (i64, i64)> = BTreeMap::new();
    let mut by: BTreeMap<String, Comp> = BTreeMap::new();
    for f in &files {
        let l = langs.entry(f.1.clone()).or_default();
        l.0 += 1; l.1 += f.2;
        by.entry(comp_name(&f.0, depth)).or_insert_with_key(|k| Comp { name: k.clone(), files: vec![], symbols: 0, top: vec![], tags: BTreeSet::new() }).files.push(f.clone());
    }
    let mut names: Vec<String> = by.keys().cloned().collect();
    // Keep the largest components when there are too many; the rest are counted, not drawn.
    names.sort_by_key(|n| (std::cmp::Reverse(by[n].files.iter().map(|f| f.2).sum::<i64>()), n.clone()));
    names.truncate(c.max_components);
    names.sort();
    let idx: HashMap<String, usize> = names.iter().enumerate().map(|(i, n)| (n.clone(), i)).collect();
    let mut comps: Vec<Comp> = names.iter().map(|n| by.remove(n).unwrap()).collect();
    let comp_of = |file: &str| idx.get(&comp_name(file, depth)).copied();

    let mut callers: HashMap<i64, i64> = HashMap::new();
    let mut st = ix.prepare("SELECT dst, COUNT(*) FROM edges WHERE dst IS NOT NULL AND trust!='?' GROUP BY dst")?;
    for (d, n) in st.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?)))?.flatten() { callers.insert(d, n); }
    let mut st = ix.prepare("SELECT id, file, name, kind, start_line FROM symbols ORDER BY file, start_line")?;
    for (id, file, name, kind, line) in st.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?, r.get::<_, String>(3)?, r.get::<_, i64>(4)?)))?.flatten() {
        if let Some(i) = comp_of(&file) {
            comps[i].symbols += 1;
            comps[i].top.push(Sym { name, kind, file, line, callers: callers.get(&id).copied().unwrap_or(0) });
        }
    }
    for c2 in &mut comps {
        c2.top.sort_by(|a, b| b.callers.cmp(&a.callers).then(a.file.cmp(&b.file)).then(a.line.cmp(&b.line)));
        c2.top.truncate(c.symbols_per_component);
    }
    let mut flows: BTreeMap<(usize, usize), (i64, bool)> = BTreeMap::new();
    let mut st = ix.prepare("SELECT a.file, b.file, e.trust FROM edges e JOIN symbols a ON a.id=e.src JOIN symbols b ON b.id=e.dst WHERE e.dst IS NOT NULL AND e.trust!='?' AND a.file!=b.file")?;
    for (a, b, t) in st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?)))?.flatten() {
        if let (Some(x), Some(y)) = (comp_of(&a), comp_of(&b)) {
            // A call never crosses languages: a name match between them is coincidence, so it is not drawn.
            if x != y && lang_of.get(a.as_str()) == lang_of.get(b.as_str()) { let e = flows.entry((x, y)).or_insert((0, true)); e.0 += 1; e.1 &= t == "parsed"; }
        }
    }
    let flows_total = flows.len();
    let mut kept: Vec<_> = flows.into_iter().collect();
    kept.sort_by(|a, b| b.1 .0.cmp(&a.1 .0).then(a.0.cmp(&b.0)));
    kept.truncate(c.max_flows);
    let flows: BTreeMap<_, _> = kept.into_iter().collect();

    for (tag, fs) in crate::security::tagged_files(ix, root)? {
        for f in fs { if let Some(i) = comp_of(&f) { comps[i].tags.insert(tag.clone()); } }
    }
    let mut st = ix.prepare("SELECT target, COUNT(DISTINCT file) c FROM imports GROUP BY target ORDER BY c DESC, target LIMIT ?1")?;
    let imports: Vec<(String, i64)> = st.query_map([c.max_imports as i64], |r| Ok((r.get(0)?, r.get(1)?)))?.flatten().collect();
    let imports_total: i64 = ix.query_row("SELECT COUNT(DISTINCT target) FROM imports", [], |r| r.get(0))?;
    let external_calls: i64 = ix.query_row("SELECT COUNT(*) FROM edges WHERE trust='ext'", [], |r| r.get(0))?;
    Ok(Model { comps, flows, flows_total, imports, imports_total, external_calls, langs, tests, files: files.len(), lines: files.iter().map(|f| f.2).sum() })
}

fn plural(n: usize, w: &str) -> String { if n == 1 { format!("1 {w}") } else { format!("{n} {w}s") } }

fn cell(s: &str) -> String { s.replace('|', "\\|").replace('\n', " ") }

fn head(title: &str, root: &Path, c: &Cfg, doc: &str) -> String {
    let project = c.title.clone().unwrap_or_else(|| root.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_else(|| "project".into()));
    let git = std::process::Command::new("git").arg("-C").arg(root).args(["rev-parse", "--short", "HEAD"]).output().ok().filter(|o| o.status.success()).map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string());
    format!("# {project}: {title}\n\n- Document: {doc}\n- Generated: {}\n- Source: Transcendence code index{}\n\n", chrono::Local::now().format("%Y-%m-%d %H:%M"), git.map(|g| format!(", git commit {g}")).unwrap_or_default())
}

fn scope_lines(m: &Model) -> String {
    let langs: Vec<String> = m.langs.iter().map(|(l, (f, n))| format!("{} ({} files, {} lines)", if l.is_empty() { "unknown" } else { l }, f, n)).collect();
    format!("{} product files and {} lines in {}. {}", m.files, m.lines, if langs.is_empty() { "no recognised language".into() } else { langs.join(", ") },
        if m.tests.0 == 0 { "No test files were set apart.".to_string() } else { format!("{} ({} lines) are counted apart and left out of the components and flows.", plural(m.tests.0, "test file"), m.tests.1) })
}

const NOT_DERIVABLE: &[&str] = &[
    "Business purpose, users and stakeholders (code does not state why it exists).",
    "Performance, availability and capacity targets.",
    "Acceptance criteria and which behaviour is required rather than incidental.",
    "Data stores and external systems by name: file and database access is not detected, and import statements are kept as written without being classified as internal or external.",
];

fn not_derivable(out: &mut String, n: &str) {
    let _ = writeln!(out, "## {n} Not derivable from code\n\nState these in `.transcendence/docs.toml` (title, purpose, requirements) or write them by hand:\n");
    for x in NOT_DERIVABLE { let _ = writeln!(out, "- {x}"); }
    out.push('\n');
}

fn components_table(out: &mut String, m: &Model) {
    out.push_str("| Component | Files | Lines | Symbols | Sensitive-data tags (inferred) |\n|---|---|---|---|---|\n");
    for c in &m.comps {
        let _ = writeln!(out, "| `{}` | {} | {} | {} | {} |", cell(&c.name), c.files.len(), c.files.iter().map(|f| f.2).sum::<i64>(), c.symbols, if c.tags.is_empty() { "none".into() } else { c.tags.iter().cloned().collect::<Vec<_>>().join(", ") });
    }
    out.push('\n');
}

fn rules_section(out: &mut String, ix: &Connection, root: &Path, n: &str) -> Result<()> {
    let r = crate::rules::check(ix, root)?;
    let _ = writeln!(out, "### {n} Constraints (rules)\n");
    if r["configured"] != true {
        let _ = writeln!(out, "No rules file at `{}`, so no architectural constraint is enforced.\n", r["path"].as_str().unwrap_or(""));
    } else if let Some(e) = r["error"].as_str() {
        let _ = writeln!(out, "The rules file cannot be read: {e}\n");
    } else {
        out.push_str("Enforced by `transcendence check` from the rules file:\n\n| Rule | Kind | Severity | Where | Violations now |\n|---|---|---|---|---|\n");
        for x in r["rules"].as_array().into_iter().flatten() {
            let _ = writeln!(out, "| {} | {} | {} | `{}` | {} |", cell(x["id"].as_str().unwrap_or("")), cell(x["kind"].as_str().unwrap_or("")), x["severity"].as_str().unwrap_or(""),
                cell(x["path"].as_str().unwrap_or("")), match x["error"].as_str() { Some(e) => format!("rule cannot run: {}", cell(e)), None => x["violations"].to_string() });
        }
        out.push('\n');
    }
    Ok(())
}

fn srs(ix: &Connection, root: &Path, c: &Cfg, m: &Model) -> Result<String> {
    let mut o = head("Software Requirements Specification", root, c, "SRS");
    o.push_str("Derived items are marked with where they come from. Items stated by the team are marked *stated*.\n\n## 1. Introduction\n\n### 1.1 Purpose\n\n");
    match &c.purpose { Some(p) => { let _ = writeln!(o, "{p} *(stated)*\n"); } None => o.push_str("Not stated. Add `purpose` to `.transcendence/docs.toml`.\n\n") }
    let _ = writeln!(o, "### 1.2 Scope\n\n{}\n\n### 1.3 Definitions\n\n- **Component**: a directory of the project. Components below are the directories at the depth that splits the code into at least three parts.\n- **Inferred**: found by matching names, not by following data. Never proof of behaviour.\n\n## 2. Overall description\n\n### 2.1 Product perspective\n", scope_lines(m));
    components_table(&mut o, m);
    o.push_str("### 2.2 Product functions\n\nThe functions each component provides are listed in the FRD.\n\n### 2.3 Dependencies between components\n\n");
    if m.flows.is_empty() { o.push_str("No call between components was resolved.\n\n"); } else {
        o.push_str("| From | To | Resolved calls | Trust |\n|---|---|---|---|\n");
        for ((a, b), (n, parsed)) in &m.flows { let _ = writeln!(o, "| `{}` | `{}` | {} | {} |", cell(&m.comps[*a].name), cell(&m.comps[*b].name), n, if *parsed { "parsed" } else { "includes inferred (~)" }); }
        if m.flows_total > m.flows.len() { let _ = writeln!(o, "\nThe {} heaviest of {} dependencies.", m.flows.len(), m.flows_total); }
        o.push('\n');
    }
    let _ = writeln!(o, "### 2.4 Imports\n\nImport statements as written, by the number of files using them ({} distinct in total). They are not classified as internal or external.\n", m.imports_total);
    if !m.imports.is_empty() { o.push_str("| Import | Files |\n|---|---|\n"); for (t, n) in &m.imports { let _ = writeln!(o, "| `{}` | {} |", cell(t), n); } o.push('\n'); }
    let _ = writeln!(o, "{} calls go to code outside the project (callee not defined in it).\n", m.external_calls);
    o.push_str("## 3. Specific requirements\n\n### 3.1 Functional requirements\n\nSee the FRD: one numbered requirement per function a component provides, and the requirements stated by the team.\n\n### 3.2 Stated requirements\n\n");
    if c.requirement.is_empty() { o.push_str("None stated.\n\n"); } else {
        o.push_str("| ID | Priority | Requirement |\n|---|---|---|\n");
        for r in &c.requirement { let _ = writeln!(o, "| {} | {} | {} *(stated)* |", cell(&r.id), r.priority.clone().unwrap_or_else(|| "not given".into()), cell(&r.text)); }
        o.push('\n');
    }
    o.push_str("### 3.3 Security requirements\n\nComponents that handle data named like a sensitive kind (inferred from symbol names):\n\n");
    let tagged: Vec<&Comp> = m.comps.iter().filter(|c| !c.tags.is_empty()).collect();
    if tagged.is_empty() { o.push_str("No component has a symbol named like a sensitive kind.\n\n"); } else {
        o.push_str("| Component | Tags |\n|---|---|\n");
        for c in tagged { let _ = writeln!(o, "| `{}` | {} |", cell(&c.name), c.tags.iter().cloned().collect::<Vec<_>>().join(", ")); }
        o.push('\n');
    }
    rules_section(&mut o, ix, root, "3.4")?;
    not_derivable(&mut o, "4.");
    Ok(o)
}

fn frd(ix: &Connection, root: &Path, c: &Cfg, m: &Model) -> Result<String> {
    let _ = ix;
    let mut o = head("Functional Requirements Document", root, c, "FRD");
    let _ = writeln!(o, "Each function below is read from the code index: a defined symbol with the number of resolved calls to it. The list per component is the {} most called.\n\n## 1. Scope\n\n{}\n\n## 2. Functions by component\n", c.symbols_per_component, scope_lines(m));
    for (i, comp) in m.comps.iter().enumerate() {
        let n = i + 1;
        let _ = writeln!(o, "### 2.{n} `{}`\n\n{}, {} symbols.\n", comp.name, plural(comp.files.len(), "file"), comp.symbols);
        if comp.top.is_empty() { o.push_str("No symbol was found.\n\n"); continue; }
        o.push_str("| ID | Function | Kind | Defined at | Resolved calls to it |\n|---|---|---|---|---|\n");
        for (j, s) in comp.top.iter().enumerate() { let _ = writeln!(o, "| FR-{n}.{} | `{}` | {} | `{}:{}` | {} |", j + 1, cell(&s.name), cell(&s.kind), cell(&s.file), s.line, s.callers); }
        let out_: Vec<String> = m.flows.iter().filter(|((a, _), _)| *a == i).map(|((_, b), (w, _))| format!("`{}` ({w})", m.comps[*b].name)).collect();
        let in_: Vec<String> = m.flows.iter().filter(|((_, b), _)| *b == i).map(|((a, _), (w, _))| format!("`{}` ({w})", m.comps[*a].name)).collect();
        let _ = writeln!(o, "\nUses: {}.\nUsed by: {}.\n", if out_.is_empty() { "no other component".into() } else { out_.join(", ") }, if in_.is_empty() { "no other component".into() } else { in_.join(", ") });
    }
    o.push_str("## 3. Stated requirements and what implements them\n\n");
    if c.requirement.is_empty() { o.push_str("None stated.\n\n"); }
    let all: Vec<&str> = m.comps.iter().flat_map(|c| c.files.iter().map(|f| f.0.as_str())).collect();
    for r in &c.requirement {
        let _ = writeln!(o, "### {}{}\n\n{} *(stated)*\n", r.id, r.priority.as_ref().map(|p| format!(" ({p})")).unwrap_or_default(), r.text);
        if r.paths.is_empty() { o.push_str("Implementing files: not stated.\n\n"); continue; }
        let pats: Vec<glob::Pattern> = r.paths.iter().filter_map(|p| glob::Pattern::new(p).ok()).collect();
        let hit: Vec<&&str> = all.iter().filter(|f| pats.iter().any(|p| p.matches(f))).collect();
        if hit.is_empty() { let _ = writeln!(o, "Implementing files: none match {}. The requirement is stated but nothing in the index implements it.\n", r.paths.join(", ")); }
        else { let _ = writeln!(o, "Implementing files ({}):\n", hit.len()); for f in hit.iter().take(20) { let _ = writeln!(o, "- `{f}`"); } if hit.len() > 20 { let _ = writeln!(o, "- and {} more", hit.len() - 20); } o.push('\n'); }
    }
    not_derivable(&mut o, "4.");
    Ok(o)
}

fn dfd(c: &Cfg, root: &Path, m: &Model) -> (String, String) {
    let mut o = head("Data Flow Diagram", root, c, "DFD");
    let _ = writeln!(o, "A component-level flow diagram. Each arrow is calls resolved from one component into another; the number is how many. It shows how control and data move between parts of the code, not which data.\n\n## Level 0\n\nProcess: the project as one unit ({}).\n\nExternal entities and data stores: not derivable. Import statements are not classified and file or database access is not detected, so none are drawn.\n\n## Level 1\n", scope_lines(m));
    components_table(&mut o, m);
    o.push_str("| From | To | Calls | Trust |\n|---|---|---|---|\n");
    for ((a, b), (n, parsed)) in &m.flows { let _ = writeln!(o, "| `{}` | `{}` | {} | {} |", cell(&m.comps[*a].name), cell(&m.comps[*b].name), n, if *parsed { "parsed" } else { "includes inferred (~)" }); }
    if m.flows_total > m.flows.len() { let _ = writeln!(o, "\nThe {} heaviest of {} flows.", m.flows.len(), m.flows_total); }
    o.push_str("\nThe drawing is exported as SVG and appears in the HTML export.\n");
    (o, svg(m))
}

fn esc(s: &str) -> String { s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;") }

fn svg(m: &Model) -> String {
    let n = m.comps.len().max(1);
    let r = (n as f64 * 34.0).max(170.0);
    let (w, h) = (2.0 * r + 340.0, 2.0 * r + 160.0);
    let (cx, cy) = (w / 2.0, h / 2.0);
    let pos: Vec<(f64, f64)> = (0..m.comps.len()).map(|i| { let a = (i as f64 / n as f64) * std::f64::consts::TAU - std::f64::consts::FRAC_PI_2; (cx + r * a.cos(), cy + r * a.sin()) }).collect();
    let (bw, bh) = (170.0, 46.0);
    let mut s = format!("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {w:.0} {h:.0}\" width=\"{w:.0}\" height=\"{h:.0}\" font-family=\"Helvetica, Arial, sans-serif\" role=\"img\" aria-label=\"Data flow diagram\">\n<rect width=\"100%\" height=\"100%\" fill=\"#ffffff\"/>\n<defs><marker id=\"ar\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerUnits=\"userSpaceOnUse\" markerWidth=\"11\" markerHeight=\"11\" orient=\"auto-start-reverse\"><path d=\"M0 0L10 5L0 10z\" fill=\"#334155\"/></marker></defs>\n");
    let max = m.flows.values().map(|v| v.0).max().unwrap_or(1) as f64;
    for ((a, b), (cnt, parsed)) in &m.flows {
        let (x1, y1, x2, y2) = (pos[*a].0, pos[*a].1, pos[*b].0, pos[*b].1);
        let (dx, dy) = (x2 - x1, y2 - y1);
        let len = (dx * dx + dy * dy).sqrt().max(1.0);
        // Start and end on the boxes' edges, nudged sideways so a flow and its reverse do not overlap.
        let (ux, uy) = (dx / len, dy / len);
        let k = (bw / 2.0 / ux.abs().max(1e-6)).min(bh / 2.0 / uy.abs().max(1e-6)) + 2.0;
        let (nx, ny) = (-uy * 7.0, ux * 7.0);
        let (sx, sy, ex, ey) = (x1 + ux * k + nx, y1 + uy * k + ny, x2 - ux * (k + 7.0) + nx, y2 - uy * (k + 7.0) + ny);
        let sw = 1.0 + 3.0 * (*cnt as f64 / max);
        let _ = writeln!(s, "<line x1=\"{sx:.1}\" y1=\"{sy:.1}\" x2=\"{ex:.1}\" y2=\"{ey:.1}\" stroke=\"#334155\" stroke-width=\"{sw:.1}\" stroke-opacity=\"0.65\"{} marker-end=\"url(#ar)\"><title>{} to {}: {} calls{}</title></line>",
            if *parsed { "" } else { " stroke-dasharray=\"6 4\"" }, esc(&m.comps[*a].name), esc(&m.comps[*b].name), cnt, if *parsed { "" } else { " (includes inferred)" });
        let (mx, my) = ((sx + ex) / 2.0, (sy + ey) / 2.0);
        let lw = 10.0 + 7.0 * cnt.to_string().len() as f64;
        let _ = writeln!(s, "<rect x=\"{:.1}\" y=\"{:.1}\" width=\"{lw:.0}\" height=\"16\" rx=\"4\" fill=\"#ffffff\" stroke=\"#cbd5e1\"/><text x=\"{mx:.1}\" y=\"{:.1}\" font-size=\"11\" fill=\"#0f172a\" text-anchor=\"middle\">{cnt}</text>", mx - lw / 2.0, my - 8.0, my + 4.0);
    }
    for (i, c) in m.comps.iter().enumerate() {
        let (x, y) = (pos[i].0 - bw / 2.0, pos[i].1 - bh / 2.0);
        let sens = !c.tags.is_empty();
        let name = if c.name.chars().count() > 24 { format!("…{}", c.name.chars().skip(c.name.chars().count() - 23).collect::<String>()) } else { c.name.clone() };
        let _ = writeln!(s, "<g><title>{} · {} files · {} symbols{}</title><rect x=\"{x:.1}\" y=\"{y:.1}\" width=\"{bw}\" height=\"{bh}\" rx=\"10\" fill=\"#f1f5f9\" stroke=\"{}\" stroke-width=\"{}\"{}/>",
            esc(&c.name), c.files.len(), c.symbols, if sens { format!(" · sensitive: {}", esc(&c.tags.iter().cloned().collect::<Vec<_>>().join(", "))) } else { String::new() }, if sens { "#b45309" } else { "#64748b" }, if sens { 2 } else { 1 }, if sens { " stroke-dasharray=\"5 3\"" } else { "" });
        let _ = writeln!(s, "<text x=\"{:.1}\" y=\"{:.1}\" font-size=\"12\" font-weight=\"600\" fill=\"#0f172a\" text-anchor=\"middle\">{}</text>", pos[i].0, pos[i].1 - 3.0, esc(&name));
        let _ = writeln!(s, "<text x=\"{:.1}\" y=\"{:.1}\" font-size=\"10\" fill=\"#475569\" text-anchor=\"middle\">{}</text></g>", pos[i].0, pos[i].1 + 12.0, if sens { format!("⚠ sensitive: {}", esc(&c.tags.iter().take(2).cloned().collect::<Vec<_>>().join(", "))) } else { format!("{} files", c.files.len()) });
    }
    let _ = writeln!(s, "<text x=\"16\" y=\"{:.0}\" font-size=\"11\" fill=\"#475569\">Solid arrow: parsed calls. Dashed: includes inferred (~) calls. Dashed amber box: handles data named like a sensitive kind (inferred).</text>\n</svg>", h - 14.0);
    s
}

/// kind: srs | frd | dfd
pub fn project(ix: &Connection, root: &Path, kind: &str) -> Result<Doc> {
    let c = cfg(root)?;
    let m = build(ix, root, &c)?;
    anyhow::ensure!(m.files > 0, "the code index is empty: run `transcendence analyze` first");
    let (title, markdown, svg) = match kind {
        "srs" => ("Software Requirements Specification", srs(ix, root, &c, &m)?, None),
        "frd" => ("Functional Requirements Document", frd(ix, root, &c, &m)?, None),
        "dfd" => { let (md, sv) = dfd(&c, root, &m); ("Data Flow Diagram", md, Some(sv)) }
        _ => anyhow::bail!("unknown document '{kind}': use srs, frd or dfd"),
    };
    Ok(Doc { kind: kind.into(), title: title.into(), markdown, svg })
}

fn n(v: &Value) -> i64 { v.as_i64().unwrap_or(0) }
fn t(v: &Value) -> String { v.as_str().unwrap_or("").to_string() }

/// One day of agent activity: what was asked, what ran, what it cost in tokens, what was touched, and what went wrong.
pub fn day_report(ev: &Connection, root: &Path, day: &str) -> Result<Doc> {
    chrono::NaiveDate::parse_from_str(day, "%Y-%m-%d").map_err(|_| anyhow::anyhow!("bad day: {day}"))?;
    let sum = events::day_summary(ev, day)?;
    let tot = &sum["totals"];
    anyhow::ensure!(n(&tot["events"]) > 0, "nothing was recorded on {day}");
    let c = cfg(root)?;
    let mut o = head(&format!("Agent activity report, {day}"), root, &c, "Day report");
    let tok = |a: i64| if a >= 1_000_000 { format!("{:.1}M", a as f64 / 1e6) } else if a >= 1000 { format!("{:.1}k", a as f64 / 1e3) } else { a.to_string() };
    let tm = |ms: i64| chrono::DateTime::from_timestamp_millis(ms).map(|d| d.with_timezone(&chrono::Local).format("%H:%M:%S").to_string()).unwrap_or_default();
    let _ = writeln!(o, "## 1. Totals

| Measure | Value |
|---|---|
| Events | {} |
| Sessions | {} |
| Requests | {} |
| Tool calls | {} |
| Failed calls | {} |
| Calls that never reported | {} |
| Tokens in / out | {} / {} |
| Cache tokens | {} |
| First event | {} |
| Last event | {} |
",
        n(&tot["events"]), n(&tot["sessions"]), n(&tot["prompts"]), n(&tot["tool_calls"]), n(&tot["errors"]), n(&tot["abandoned"]), tok(n(&tot["tokens_in"])), tok(n(&tot["tokens_out"])), tok(n(&tot["tokens_cache"])), tm(n(&tot["first_ms"])), tm(n(&tot["last_ms"])));
    let thinking = n(&tot["thinking_blocks"]);
    if thinking > 0 { let _ = writeln!(o, "Reasoning: {} blocks, {} with stored text; the others were recorded as present but not stored.\n", thinking, n(&tot["thinking_with_text"])); }

    let reqs = events::requests(ev, day)?;
    let items = reqs["items"].as_array().cloned().unwrap_or_default();
    let _ = writeln!(o, "## 2. Requests\n\n{} requests began on this day.\n", items.len());
    if !items.is_empty() {
        o.push_str("| # | Time | Request | Tool calls | Errors | Tokens in / out | Model |\n|---|---|---|---|---|---|---|\n");
        for (i, r) in items.iter().take(100).enumerate() {
            let text: String = t(&r["prompt"]).chars().take(120).collect();
            let _ = writeln!(o, "| {} | {} | {} | {} | {} | {} / {} | {} |", i + 1, tm(n(&r["ts_ms"])), cell(&text), n(&r["tool_calls"]), n(&r["errors"]), tok(n(&r["tokens_in"])), tok(n(&r["tokens_out"])), cell(&t(&r["model"])));
        }
        if items.len() > 100 { let _ = writeln!(o, "\nThe first 100 of {} requests.", items.len()); }
        o.push('\n');
    }
    o.push_str("## 3. Tools\n\n");
    let tools = sum["tools"].as_array().cloned().unwrap_or_default();
    if tools.is_empty() { o.push_str("No tool was called.\n\n"); } else {
        o.push_str("| Tool | Calls | Failed | Average ms |\n|---|---|---|---|\n");
        for x in &tools { let _ = writeln!(o, "| {} | {} | {} | {} |", cell(&t(&x["name"])), n(&x["calls"]), n(&x["errors"]), if x["avg_ms"].is_null() { "not recorded".into() } else { n(&x["avg_ms"]).to_string() }); }
        o.push('\n');
    }
    o.push_str("## 4. Actors\n\n| Role | Agents | Events | Tokens in / out |\n|---|---|---|---|\n");
    for x in sum["actors"].as_array().into_iter().flatten() { let _ = writeln!(o, "| {} | {} | {} | {} / {} |", cell(&t(&x["actor"])), n(&x["agents"]), n(&x["events"]), tok(n(&x["tokens_in"])), tok(n(&x["tokens_out"]))); }
    o.push('\n');
    o.push_str("## 5. Code touched\n\n");
    match crate::code::day(ev, root, day) {
        Ok(cv) => { let x = &cv["totals"]; let _ = writeln!(o, "Files read: {}. Files changed: {}. Paths outside the project: {}. Changed by an agent and still uncommitted: {}.\n", n(&x["files_read"]), n(&x["files_changed"]), n(&x["outside_project"]), n(&x["changed_agents_uncommitted"])); }
        Err(e) => { let _ = writeln!(o, "Not available: {e}\n"); }
    }
    let sec = crate::security::day(ev, root, day)?;
    let _ = writeln!(o, "## 6. Security\n\n- Redactions: {} in {} events.\n- Calls that mentioned a sensitive name: {}.\n- Calls outside the project: {}.\n- Calls that never reported: {}.\n", n(&sec["redactions"]["total"]), n(&sec["redactions"]["events"]), n(&sec["sensitive_paths"]["count"]), n(&sec["outside_project"]["count"]), n(&sec["never_reported"]["count"]));
    for l in sec["limits"].as_array().into_iter().flatten() { let _ = writeln!(o, "Limit: {}\n", t(l)); }
    let w = crate::waste::overview(ev, root, day, 1)?;
    o.push_str("## 7. Waste\n\n");
    if n(&w["total"]) == 0 { o.push_str("Nothing flagged.\n\n"); } else {
        o.push_str("| Finding | Agent | What | Times |\n|---|---|---|---|\n");
        for f in w["findings"].as_array().into_iter().flatten() { let _ = writeln!(o, "| {} | {} | `{}` | {} |", cell(&t(&f["kind"])), cell(&t(&f["actor"])), cell(&t(&f["target"])), n(&f["count"])); }
        o.push('\n');
    }
    let b = crate::budget::overview(ev, root, day, 1)?;
    o.push_str("## 8. Budgets\n\n");
    if b["budgets"].as_array().map(|a| a.is_empty()).unwrap_or(true) { o.push_str("No budget is set.\n\n"); }
    if b["events"].as_array().map(|a| a.is_empty()).unwrap_or(true) { if !b["budgets"].as_array().map(|a| a.is_empty()).unwrap_or(true) { o.push_str("No warning and no refusal.\n\n"); } } else {
        for e in b["events"].as_array().into_iter().flatten() { let _ = writeln!(o, "- {} {}: {}", tm(n(&e["ts_ms"])), t(&e["state"]), t(&e["text"])); }
        o.push('\n');
    }
    Ok(Doc { kind: "day".into(), title: format!("Agent activity report, {day}"), markdown: o, svg: None })
}

fn inline(s: &str) -> String {
    let mut out = String::new();
    let (mut code, mut bold, mut ital) = (false, false, false);
    let chars: Vec<char> = s.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        let ch = chars[i];
        if ch == '\\' && i + 1 < chars.len() && chars[i + 1] == '|' { out.push('|'); i += 2; continue; }
        if ch == '`' { out.push_str(if code { "</code>" } else { "<code>" }); code = !code; i += 1; continue; }
        if !code && ch == '*' && chars.get(i + 1) == Some(&'*') { out.push_str(if bold { "</strong>" } else { "<strong>" }); bold = !bold; i += 2; continue; }
        if !code && ch == '*' { out.push_str(if ital { "</em>" } else { "<em>" }); ital = !ital; i += 1; continue; }
        out.push_str(&esc(&ch.to_string()));
        i += 1;
    }
    if code { out.push_str("</code>"); }
    if bold { out.push_str("</strong>"); }
    if ital { out.push_str("</em>"); }
    out
}

/// The markdown this module writes (headings, tables, lists, paragraphs, code) as HTML.
fn md_html(md: &str) -> String {
    let mut o = String::new();
    let lines: Vec<&str> = md.lines().collect();
    let (mut i, mut in_list, mut para) = (0, false, String::new());
    let flush = |o: &mut String, para: &mut String| { if !para.is_empty() { let _ = writeln!(o, "<p>{}</p>", inline(para.trim())); para.clear(); } };
    while i < lines.len() {
        let l = lines[i];
        if !l.starts_with("- ") && in_list { o.push_str("</ul>\n"); in_list = false; }
        if let Some(rest) = l.strip_prefix("- ") {
            flush(&mut o, &mut para);
            if !in_list { o.push_str("<ul>\n"); in_list = true; }
            let _ = writeln!(o, "<li>{}</li>", inline(rest));
        } else if l.starts_with('#') {
            flush(&mut o, &mut para);
            let lvl = l.chars().take_while(|c| *c == '#').count().min(6);
            let _ = writeln!(o, "<h{lvl}>{}</h{lvl}>", inline(l[lvl..].trim()));
        } else if l.starts_with('|') {
            flush(&mut o, &mut para);
            let cells = |r: &str| -> Vec<String> { let r = r.trim().trim_start_matches('|').trim_end_matches('|'); let mut v = vec![]; let mut cur = String::new(); let cs: Vec<char> = r.chars().collect(); let mut k = 0; while k < cs.len() { if cs[k] == '\\' && cs.get(k + 1) == Some(&'|') { cur.push_str("\\|"); k += 2; } else if cs[k] == '|' { v.push(cur.trim().to_string()); cur.clear(); k += 1; } else { cur.push(cs[k]); k += 1; } } v.push(cur.trim().to_string()); v };
            o.push_str("<table>\n<thead><tr>");
            for c in cells(l) { let _ = write!(o, "<th>{}</th>", inline(&c)); }
            o.push_str("</tr></thead>\n<tbody>\n");
            i += 2; // header and separator
            while i < lines.len() && lines[i].starts_with('|') {
                o.push_str("<tr>");
                for c in cells(lines[i]) { let _ = write!(o, "<td>{}</td>", inline(&c)); }
                o.push_str("</tr>\n");
                i += 1;
            }
            o.push_str("</tbody></table>\n");
            continue;
        } else if l.trim().is_empty() { flush(&mut o, &mut para); }
        else { if !para.is_empty() { para.push(' '); } para.push_str(l.trim()); }
        i += 1;
    }
    flush(&mut o, &mut para);
    if in_list { o.push_str("</ul>\n"); }
    o
}

/// A single self-contained page: no script, no remote file; prints cleanly.
pub fn html(d: &Doc) -> String {
    let body = md_html(&d.markdown);
    let svg = d.svg.as_ref().map(|s| format!("<figure>{s}</figure>\n")).unwrap_or_default();
    // The drawing goes after the Level 1 heading's tables, at the end of the document body.
    format!("<!DOCTYPE html>\n<html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>{}</title>\n<style>body{{font:15px/1.55 Helvetica,Arial,sans-serif;color:#0f172a;max-width:980px;margin:32px auto;padding:0 20px}}h1{{font-size:26px}}h2{{margin-top:32px;border-bottom:1px solid #cbd5e1;padding-bottom:4px}}table{{border-collapse:collapse;width:100%;margin:12px 0;font-size:13px}}th,td{{border:1px solid #cbd5e1;padding:5px 8px;text-align:left;vertical-align:top}}th{{background:#f1f5f9}}code{{font:12px ui-monospace,Menlo,monospace;background:#f1f5f9;padding:1px 4px;border-radius:3px}}figure{{margin:20px 0;overflow:auto;border:1px solid #cbd5e1}}svg{{max-width:100%;height:auto}}@media print{{body{{max-width:none}}}}</style></head><body>\n{}{}</body></html>\n", esc(&d.title), body, svg)
}

pub fn to_json(d: &Doc) -> Value { json!({"kind": d.kind, "title": d.title, "markdown": d.markdown, "svg": d.svg, "html": html(d)}) }

/// Build any document by name: srs, frd, dfd (need the code index) or day (needs a day).
pub fn make(ix: Option<&Connection>, ev: &Connection, root: &Path, kind: &str, day: Option<&str>) -> Result<Doc> {
    match kind {
        "day" => day_report(ev, root, day.ok_or_else(|| anyhow::anyhow!("the day report needs a day (YYYY-MM-DD)"))?),
        _ => project(ix.ok_or_else(|| anyhow::anyhow!("no code index"))?, root, kind),
    }
}

/// Write a document under `<root>/.transcendence/docs/`. `format`: md, html, svg (dfd only) or json.
pub fn save(d: &Doc, root: &Path, format: &str, day: Option<&str>) -> Result<String> {
    let (ext, body) = match format {
        "md" => ("md", d.markdown.clone()),
        "html" => ("html", html(d)),
        "json" => ("json", serde_json::to_string_pretty(&to_json(d))?),
        "svg" => ("svg", d.svg.clone().ok_or_else(|| anyhow::anyhow!("only the dfd has a drawing"))?),
        _ => anyhow::bail!("unknown format '{format}': use md, html, svg or json"),
    };
    let dir = crate::profile::project_dir(root).join("docs");
    std::fs::create_dir_all(&dir)?;
    let file = dir.join(format!("{}{}.{ext}", d.kind, day.map(|x| format!("-{x}")).unwrap_or_default()));
    std::fs::write(&file, body)?;
    Ok(file.display().to_string())
}
