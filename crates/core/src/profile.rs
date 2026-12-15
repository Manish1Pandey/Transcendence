//! Adapter profiles: all agent-specific knowledge is data (TOML), never code.
use anyhow::{anyhow, Result};
use serde::Deserialize;
use serde_json::Value;
use std::collections::HashMap;
use std::path::{Path, PathBuf};

#[derive(Deserialize, Clone)]
pub struct Profile {
    pub name: String,
    #[serde(default)]
    pub detect: Vec<String>,
    pub config: ConfigSec,
    pub payload: Payload,
    #[serde(default)]
    pub kinds: HashMap<String, String>,
    pub transcripts: Option<Transcripts>,
    #[serde(default)]
    pub prompts: Prompts,
    #[serde(default)]
    pub tools: ToolsSec,
    #[serde(default)]
    pub background: BackgroundSec,
    #[serde(default)]
    pub environment: EnvironmentSec,
    #[serde(default)]
    pub agents: AgentsSec,
    /// How a budget block or warning is handed to the agent (what the hook prints). Absent: budgets are only reported.
    pub guard: Option<GuardSec>,
}

/// `{reason}` in either template becomes the message as a JSON string. `event` is the hook event the guard runs on.
#[derive(Debug, Clone, Deserialize)]
pub struct GuardSec {
    pub event: String,
    pub deny: String,
    pub warn: Option<String>,
}

/// What describes an agent beyond its events: the tool that loads a skill (and the input key naming it), the files that
/// instruct it, where its memory lives (`{project_key}` = the project path with every non-alphanumeric turned into `-`),
/// and transcript `system` records worth keeping as events (compactions, retries, model fallbacks).
#[derive(Deserialize, Clone, Default)]
pub struct AgentsSec {
    pub skill_tool: Option<String>,
    pub skill_key: Option<String>,
    #[serde(default)]
    pub instruction_files: Vec<String>,
    pub memory_glob: Option<String>,
    #[serde(default)]
    pub system_events: Vec<SystemEvent>,
}

#[derive(Deserialize, Clone)]
pub struct SystemEvent {
    pub subtype: String,
    pub kind: String,
    pub text_path: Option<String>,
    #[serde(default)]
    pub fields: HashMap<String, String>,
}

/// Files that configure this agent: `user_files` (paths, `~/` allowed) and `project_files` (relative to a project root).
#[derive(Deserialize, Clone, Default)]
pub struct EnvironmentSec {
    #[serde(default)]
    pub user_files: Vec<String>,
    #[serde(default)]
    pub project_files: Vec<String>,
}

/// How this agent shows background work: a tool input flag that starts it (`start_flag`), and the XML-like tag
/// wrapping the system notice that reports it finished (`notice_tag`). Both unset = the agent has no such thing.
#[derive(Deserialize, Clone, Default)]
pub struct BackgroundSec {
    pub start_flag: Option<String>,
    pub notice_tag: Option<String>,
}

/// How this agent names tools that come from an external server: a regex whose first group is the server name.
#[derive(Deserialize, Clone, Default)]
pub struct ToolsSec {
    pub server_pattern: Option<String>,
}

/// Prompt texts the agent injects itself: `skip` are dropped, `system` are stored as system notices (not user prompts).
#[derive(Deserialize, Clone, Default)]
pub struct Prompts {
    #[serde(default)]
    pub skip: Vec<String>,
    #[serde(default)]
    pub system: Vec<String>,
}

impl Profile {
    pub fn is_system_prompt(&self, t: &str) -> bool {
        let t = t.trim_start();
        self.prompts.system.iter().any(|p| t.starts_with(p.as_str()))
    }
    pub fn is_skipped_prompt(&self, t: &str) -> bool {
        let t = t.trim_start();
        self.prompts.skip.iter().any(|p| t.starts_with(p.as_str()))
    }
}

#[derive(Deserialize, Clone)]
pub struct ConfigSec {
    pub file: String,
    pub hooks_key: String,
    pub events: Vec<String>,
    pub matcher: String,
    pub command: String,
    pub marker: String,
}

#[derive(Deserialize, Clone, Default)]
#[serde(default)]
pub struct Payload {
    pub session: String,
    pub cwd: String,
    pub tool: String,
    pub tool_input: String,
    pub tool_output: String,
    pub tool_id: String,
    pub prompt: String,
    pub agent: String,
    pub agent_type: String,
    pub duration: String,
    pub error: String,
    pub message: String,
    pub permission_mode: String,
}

#[derive(Deserialize, Clone)]
pub struct Transcripts {
    pub globs: Vec<String>,
    pub format: String,
    pub type_key: String,
    pub session_key: String,
    pub ts_key: String,
    pub uuid_key: String,
    pub parent_key: String,
    pub sidechain_key: String,
    pub agent_key: String,
    pub cwd_key: String,
    pub model_path: String,
    pub usage_path: String,
    pub message_id_path: String,
}

const BUILTIN: &[&str] = &[include_str!("../profiles/claude-code.toml")];

pub fn expand(p: &str) -> PathBuf {
    match p.strip_prefix("~/") {
        Some(r) => PathBuf::from(std::env::var("HOME").unwrap_or_default()).join(r),
        None => PathBuf::from(p),
    }
}

/// Folder name used before the project was renamed. Spelled in pieces so a rename of the old word never rewrites it.
pub fn legacy_name() -> String {
    ["code", "radar"].concat()
}

/// `~/.transcendence`; an existing `~/.<legacy>` is still used until the new folder exists, so nothing is lost.
pub fn home_dir() -> PathBuf {
    let home = PathBuf::from(std::env::var("HOME").unwrap_or_default());
    let new = home.join(".transcendence");
    let old = home.join(format!(".{}", legacy_name()));
    if !new.exists() && old.is_dir() { old } else { new }
}

/// `<root>/.transcendence`, or the legacy folder when that is the one the project already has.
pub fn project_dir(root: &Path) -> PathBuf {
    let new = root.join(".transcendence");
    let old = root.join(format!(".{}", legacy_name()));
    if !new.exists() && old.is_dir() { old } else { new }
}

/// Built-in profiles, plus any `*.toml` in ~/.transcendence/profiles (same name overrides).
pub fn all() -> Result<Vec<Profile>> {
    let mut v: Vec<Profile> = Vec::new();
    for s in BUILTIN { v.push(toml::from_str(s)?); }
    // Profiles from enabled plugins first, then ~/.transcendence/profiles, so the user's own folder wins.
    let mut dirs = crate::plugins::contributed("profiles");
    dirs.push(home_dir().join("profiles"));
    for d in dirs {
        if let Ok(rd) = std::fs::read_dir(d) {
            for e in rd.flatten() {
                if e.path().extension().and_then(|x| x.to_str()) == Some("toml") {
                    let p: Profile = toml::from_str(&std::fs::read_to_string(e.path())?)?;
                    v.retain(|x| x.name != p.name);
                    v.push(p);
                }
            }
        }
    }
    Ok(v)
}

pub fn get(name: &str) -> Result<Profile> {
    all()?.into_iter().find(|p| p.name == name).ok_or_else(|| anyhow!("no profile '{name}' (see `transcendence profiles`)"))
}

/// Dotted-path lookup in JSON.
pub fn dig<'a>(v: &'a Value, path: &str) -> Option<&'a Value> {
    let mut cur = v;
    for k in path.split('.') {
        cur = cur.get(k)?;
    }
    Some(cur)
}

pub fn as_text(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        Value::Null => String::new(),
        o => o.to_string(),
    }
}
