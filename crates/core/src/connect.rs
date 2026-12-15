//! Connect/disconnect an agent through its profile. Dry-run unless `apply`; always backs up first.
use crate::profile::{expand, Profile};
use anyhow::{Context, Result};
use serde_json::{json, Value};

fn cmd_for(p: &Profile, exe: &str, event: &str) -> String {
    let exe = if exe.contains(' ') { format!("\"{exe}\"") } else { exe.to_string() };
    p.config.command.replace("{exe}", &exe).replace("{profile}", &p.name).replace("{event}", event)
}

fn has_marker(entry: &Value, marker: &str) -> bool {
    entry.get("hooks").and_then(|h| h.as_array()).map(|a| a.iter().any(|h| h.get("command").and_then(|c| c.as_str()).is_some_and(|c| c.contains(marker)))).unwrap_or(false)
}

fn backup_and_write(path: &std::path::Path, v: &Value) -> Result<std::path::PathBuf> {
    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
    let bak = path.with_file_name(format!("{}.transcendence.bak-{stamp}", path.file_name().unwrap().to_string_lossy()));
    std::fs::copy(path, &bak).context("backup failed; nothing was changed")?;
    let tmp = path.with_extension("transcendence.tmp");
    std::fs::write(&tmp, serde_json::to_string_pretty(v)? + "\n")?;
    std::fs::rename(&tmp, path)?;
    Ok(bak)
}

pub fn connect(p: &Profile, apply: bool) -> Result<String> {
    let path = expand(&p.config.file);
    let mut v: Value = serde_json::from_str(&std::fs::read_to_string(&path).with_context(|| format!("cannot read {}", path.display()))?)?;
    let exe = std::env::current_exe()?.to_string_lossy().to_string();
    let hooks = v.as_object_mut().unwrap().entry(p.config.hooks_key.clone()).or_insert_with(|| json!({}));
    let mut plan = Vec::new();
    for ev in &p.config.events {
        let arr = hooks.as_object_mut().unwrap().entry(ev.clone()).or_insert_with(|| json!([]));
        let list = arr.as_array_mut().unwrap();
        if list.iter().any(|e| has_marker(e, &p.config.marker)) { plan.push(format!("= {ev}: already connected")); continue; }
        let cmd = cmd_for(p, &exe, ev);
        list.push(json!({"matcher": p.config.matcher, "hooks": [{"type": "command", "command": cmd}]}));
        plan.push(format!("+ {ev}: {cmd}"));
    }
    let mut out = format!("profile '{}' -> {}\n{}\n", p.name, path.display(), plan.join("\n"));
    if apply {
        let bak = backup_and_write(&path, &v)?;
        out.push_str(&format!("APPLIED. backup: {}\n", bak.display()));
    } else {
        out.push_str("DRY RUN: nothing written. Re-run with --apply to write (a backup is made first).\n");
    }
    Ok(out)
}

pub fn disconnect(p: &Profile, apply: bool) -> Result<String> {
    let path = expand(&p.config.file);
    let mut v: Value = serde_json::from_str(&std::fs::read_to_string(&path)?)?;
    let mut removed = Vec::new();
    if let Some(h) = v.get_mut(&p.config.hooks_key).and_then(|h| h.as_object_mut()) {
        for (ev, arr) in h.iter_mut() {
            if let Some(list) = arr.as_array_mut() {
                let before = list.len();
                list.retain(|e| !has_marker(e, &p.config.marker));
                if list.len() != before { removed.push(ev.clone()); }
            }
        }
        h.retain(|_, a| a.as_array().map(|x| !x.is_empty()).unwrap_or(true));
    }
    let mut out = format!("profile '{}' -> {}\nremove hooks from: {}\n", p.name, path.display(), if removed.is_empty() { "(none found)".into() } else { removed.join(", ") });
    if apply && !removed.is_empty() {
        let bak = backup_and_write(&path, &v)?;
        out.push_str(&format!("APPLIED. backup: {}\n", bak.display()));
    } else if !apply {
        out.push_str("DRY RUN: nothing written. Re-run with --apply.\n");
    }
    Ok(out)
}

/// What a profile can detect on this machine.
pub fn detect(p: &Profile) -> Vec<(String, bool)> {
    p.detect.iter().map(|d| (d.clone(), expand(d).exists())).collect()
}
