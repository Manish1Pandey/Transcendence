//! Local git pre-commit hook that runs `transcendence check`. Dry-run unless `apply`.
//! It never overwrites a hook it did not write, and removes only its own.
use anyhow::{bail, Context, Result};
use std::path::{Path, PathBuf};
use std::process::Command;

const MARKER: &str = "# transcendence-githook v1";

fn hooks_dir(root: &Path) -> Result<PathBuf> {
    let o = Command::new("git").arg("-C").arg(root).args(["rev-parse", "--git-path", "hooks"]).output().context("git is not available")?;
    if !o.status.success() { bail!("{} is not inside a git repository", root.display()); }
    let p = PathBuf::from(String::from_utf8_lossy(&o.stdout).trim());
    Ok(if p.is_absolute() { p } else { root.join(p) })
}

fn q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn script(exe: &str, root: &Path) -> String {
    let (e, r) = (q(exe), q(&root.to_string_lossy()));
    format!("#!/bin/sh\n{MARKER}\n# Blocks the commit when an error-level rule is broken. Skip once with: git commit --no-verify\n\
{e} --root {r} analyze >/dev/null 2>&1 || {{ echo 'transcendence: could not index the code, so the rules were not checked' >&2; exit 1; }}\n\
{e} --root {r} check || {{ echo 'transcendence: commit blocked by the rules above' >&2; exit 1; }}\n")
}

pub fn install(root: &Path, apply: bool) -> Result<String> {
    let path = hooks_dir(root)?.join("pre-commit");
    let mut out = format!("git pre-commit hook -> {}\n", path.display());
    if let Ok(existing) = std::fs::read_to_string(&path) {
        if !existing.contains(MARKER) {
            bail!("{} already exists and was not written by Transcendence; it was left untouched. Add `transcendence check` to it yourself.", path.display());
        }
        out.push_str("= already installed (will be refreshed)\n");
    } else {
        out.push_str("+ new hook: indexes the code, then runs `transcendence check`; a failing check blocks the commit\n");
    }
    if apply {
        std::fs::create_dir_all(path.parent().unwrap())?;
        std::fs::write(&path, script(&std::env::current_exe()?.to_string_lossy(), root))?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755))?;
        }
        out.push_str("APPLIED.\n");
    } else {
        out.push_str("DRY RUN: nothing written. Re-run with --apply to write.\n");
    }
    Ok(out)
}

pub fn uninstall(root: &Path, apply: bool) -> Result<String> {
    let path = hooks_dir(root)?.join("pre-commit");
    let mut out = format!("git pre-commit hook -> {}\n", path.display());
    match std::fs::read_to_string(&path) {
        Err(_) => out.push_str("= no pre-commit hook here, nothing to remove\n"),
        Ok(t) if !t.contains(MARKER) => bail!("{} was not written by Transcendence; it was left untouched.", path.display()),
        Ok(_) if apply => { std::fs::remove_file(&path)?; out.push_str("REMOVED.\n"); }
        Ok(_) => out.push_str("- would remove the Transcendence hook\nDRY RUN: nothing removed. Re-run with --apply.\n"),
    }
    Ok(out)
}
