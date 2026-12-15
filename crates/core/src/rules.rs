//! Policy-as-code: `<root>/.transcendence/rules.toml` is checked against the code index.
//! Every rule reports what it found or why it could not run; nothing is skipped silently.
use anyhow::Result;
use regex::Regex;
use rusqlite::Connection;
use serde::Deserialize;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

const MAX_VIOLATIONS: usize = 1000;

pub fn policy_path(root: &Path) -> PathBuf { crate::profile::project_dir(root).join("rules.toml") }

#[derive(Deserialize)]
struct Policy {
    #[serde(default)]
    rule: Vec<Rule>,
}

#[derive(Deserialize)]
struct Rule {
    id: String,
    kind: String,
    #[serde(default)]
    severity: Option<String>,
    #[serde(default)]
    message: Option<String>,
    /// Files the rule applies to (glob, relative to the project root). Default: all.
    #[serde(default)]
    path: Option<String>,
    /// forbidden_import: regex an import statement, as written in the source, must not match.
    #[serde(default)]
    import: Option<String>,
    /// naming: symbol kind (as the analyzer names it) and the regex its name must match.
    #[serde(default)]
    symbol_kind: Option<String>,
    #[serde(default)]
    pattern: Option<String>,
    /// max_lines: longest allowed file.
    #[serde(default)]
    max: Option<i64>,
}

fn glob_of(s: &Option<String>) -> Result<glob::Pattern, String> {
    glob::Pattern::new(s.as_deref().unwrap_or("**")).map_err(|e| format!("bad path glob: {e}"))
}

fn need<'a, T>(v: &'a Option<T>, field: &str, kind: &str) -> Result<&'a T, String> {
    v.as_ref().ok_or_else(|| format!("rule kind '{kind}' needs `{field}`"))
}

struct V { file: String, line: Option<i64>, detail: String }

fn run_rule(c: &Connection, r: &Rule) -> Result<Vec<V>, String> {
    let g = glob_of(&r.path)?;
    let db = |e: rusqlite::Error| e.to_string();
    let mut out = Vec::new();
    match r.kind.as_str() {
        "forbidden_import" => {
            let re = Regex::new(need(&r.import, "import", "forbidden_import")?).map_err(|e| format!("bad import regex: {e}"))?;
            let mut st = c.prepare("SELECT file, target FROM imports ORDER BY file, target").map_err(db)?;
            for row in st.query_map([], |x| Ok((x.get::<_, String>(0)?, x.get::<_, String>(1)?))).map_err(db)?.flatten() {
                if g.matches(&row.0) && re.is_match(&row.1) { out.push(V { file: row.0, line: None, detail: row.1.trim().to_string() }); }
            }
        }
        "naming" => {
            let kind = need(&r.symbol_kind, "symbol_kind", "naming")?;
            let re = Regex::new(need(&r.pattern, "pattern", "naming")?).map_err(|e| format!("bad pattern regex: {e}"))?;
            let mut st = c.prepare("SELECT file, name, start_line FROM symbols WHERE kind=?1 ORDER BY file, start_line").map_err(db)?;
            for row in st.query_map([kind], |x| Ok((x.get::<_, String>(0)?, x.get::<_, String>(1)?, x.get::<_, i64>(2)?))).map_err(db)?.flatten() {
                if g.matches(&row.0) && !re.is_match(&row.1) { out.push(V { file: row.0, line: Some(row.2), detail: format!("{} '{}' does not match {}", kind, row.1, re.as_str()) }); }
            }
        }
        "max_lines" => {
            let max = *need(&r.max, "max", "max_lines")?;
            let mut st = c.prepare("SELECT path, lines FROM files ORDER BY lines DESC").map_err(db)?;
            for row in st.query_map([], |x| Ok((x.get::<_, String>(0)?, x.get::<_, i64>(1)?))).map_err(db)?.flatten() {
                if g.matches(&row.0) && row.1 > max { out.push(V { file: row.0, line: None, detail: format!("{} lines, limit {max}", row.1) }); }
            }
        }
        other => return Err(format!("unknown rule kind '{other}' (known: forbidden_import, naming, max_lines)")),
    }
    Ok(out)
}

/// The rules file's checks plus the checks of enabled plugins, in one report. A plugin that fails is a broken rule.
pub fn check(c: &Connection, root: &Path) -> Result<Value> {
    let mut v = check_policy(c, root)?;
    let plugin = crate::plugins::run_checks(c, root);
    if plugin.is_empty() || v["error"].is_string() { return Ok(v); }
    v["configured"] = json!(true);
    let (mut errors, mut warnings, mut broken) = (v["errors"].as_u64().unwrap_or(0), v["warnings"].as_u64().unwrap_or(0), v["broken_rules"].as_u64().unwrap_or(0));
    let mut rules = v["rules"].as_array().cloned().unwrap_or_default();
    let mut viol = v["violations"].as_array().cloned().unwrap_or_default();
    let mut truncated = v["truncated"] == true;
    for r in plugin {
        errors += r.errors as u64; warnings += r.warnings as u64; if r.broken { broken += 1; }
        rules.push(r.rule);
        for x in r.violations { if viol.len() >= MAX_VIOLATIONS { truncated = true; break; } viol.push(x); }
    }
    v["errors"] = json!(errors); v["warnings"] = json!(warnings); v["broken_rules"] = json!(broken);
    v["rules"] = json!(rules); v["violations"] = json!(viol); v["truncated"] = json!(truncated);
    Ok(v)
}

fn check_policy(c: &Connection, root: &Path) -> Result<Value> {
    let path = policy_path(root);
    let shown = path.display().to_string();
    let Ok(text) = std::fs::read_to_string(&path) else {
        return Ok(json!({"configured": false, "path": shown, "rules": [], "violations": []}));
    };
    let policy: Policy = match toml::from_str(&text) {
        Ok(p) => p,
        Err(e) => return Ok(json!({"configured": true, "path": shown, "error": format!("rules.toml is not valid: {e}"), "rules": [], "violations": []})),
    };
    let files: i64 = c.query_row("SELECT COUNT(*) FROM files", [], |r| r.get(0))?;
    let (mut rules, mut viol, mut truncated) = (Vec::new(), Vec::new(), false);
    let (mut errors, mut warnings, mut broken) = (0usize, 0usize, 0usize);
    let mut seen = std::collections::HashSet::new();
    for r in &policy.rule {
        let sev = r.severity.clone().unwrap_or_else(|| "error".into());
        let mut entry = json!({"id": r.id, "kind": r.kind, "severity": sev, "message": r.message, "path": r.path.clone().unwrap_or_else(|| "**".into())});
        let res = if sev != "error" && sev != "warn" { Err(format!("severity must be 'error' or 'warn', not '{sev}'")) }
            else if !seen.insert(r.id.clone()) { Err("duplicate rule id".to_string()) }
            else { run_rule(c, r) };
        match res {
            Ok(vs) => {
                entry["violations"] = json!(vs.len());
                if sev == "error" { errors += vs.len() } else { warnings += vs.len() }
                for v in vs {
                    if viol.len() >= MAX_VIOLATIONS { truncated = true; break; }
                    viol.push(json!({"rule": r.id, "severity": sev, "file": v.file, "line": v.line, "detail": v.detail}));
                }
            }
            Err(e) => { broken += 1; entry["violations"] = json!(0); entry["error"] = json!(e); }
        }
        rules.push(entry);
    }
    Ok(json!({"configured": true, "path": shown, "files_checked": files, "errors": errors, "warnings": warnings, "broken_rules": broken,
        "rules": rules, "violations": viol, "truncated": truncated}))
}

/// True when the check should block (git hook / CI): an error-severity violation, or a rule that could not run.
pub fn blocks(v: &Value) -> bool {
    v["error"].is_string() || v["errors"].as_u64().unwrap_or(0) > 0 || v["broken_rules"].as_u64().unwrap_or(0) > 0
}
