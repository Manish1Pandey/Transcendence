use anyhow::{anyhow, Result};
use serde::Deserialize;
use std::path::{Path, PathBuf};
use tree_sitter::Language;

/// A language pack is data (TOML): extensions, grammar reference, node-kind tables.
#[derive(Deserialize)]
struct Pack {
    name: String,
    grammar: String,
    extensions: Vec<String>,
    #[serde(default)]
    defs: Vec<Def>,
    #[serde(default)]
    calls: Vec<String>,
    #[serde(default)]
    imports: Vec<String>,
}

#[derive(Deserialize)]
pub struct Def {
    pub kind: String,
    pub r#as: String,
    /// Field to follow repeatedly to reach the name (C-style `declarator` chains).
    #[serde(default)]
    pub follow: Option<String>,
    /// Only a definition when this field is present (a struct with a `body`, not a mere reference to one).
    #[serde(default)]
    pub requires: Option<String>,
}

pub struct Lang {
    pub name: String,
    pub exts: Vec<String>,
    pub grammar: Language,
    pub defs: Vec<Def>,
    pub calls: Vec<String>,
    pub imports: Vec<String>,
}

pub struct Registry {
    pub langs: Vec<Lang>,
}

/// The only place grammars are bound: compiled-in tree-sitter grammars addressed by pack `grammar` key.
fn grammar(key: &str) -> Option<Language> {
    Some(match key {
        "python" => tree_sitter_python::LANGUAGE.into(),
        "typescript" => tree_sitter_typescript::LANGUAGE_TYPESCRIPT.into(),
        "tsx" => tree_sitter_typescript::LANGUAGE_TSX.into(),
        "javascript" => tree_sitter_javascript::LANGUAGE.into(),
        "java" => tree_sitter_java::LANGUAGE.into(),
        "go" => tree_sitter_go::LANGUAGE.into(),
        "rust" => tree_sitter_rust::LANGUAGE.into(),
        "kotlin" => tree_sitter_kotlin_ng::LANGUAGE.into(),
        "dart" => tree_sitter_dart::LANGUAGE.into(),
        "c" => tree_sitter_c::LANGUAGE.into(),
        "cpp" => tree_sitter_cpp::LANGUAGE.into(),
        "csharp" => tree_sitter_c_sharp::LANGUAGE.into(),
        "ruby" => tree_sitter_ruby::LANGUAGE.into(),
        "php" => tree_sitter_php::LANGUAGE_PHP.into(),
        "swift" => tree_sitter_swift::LANGUAGE.into(),
        "scala" => tree_sitter_scala::LANGUAGE.into(),
        "bash" => tree_sitter_bash::LANGUAGE.into(),
        "lua" => tree_sitter_lua::LANGUAGE.into(),
        _ => return None,
    })
}

const BUILTIN: &[&str] = &[
    include_str!("../packs/python.toml"),
    include_str!("../packs/typescript.toml"),
    include_str!("../packs/tsx.toml"),
    include_str!("../packs/javascript.toml"),
    include_str!("../packs/java.toml"),
    include_str!("../packs/go.toml"),
    include_str!("../packs/rust.toml"),
    include_str!("../packs/kotlin.toml"),
    include_str!("../packs/dart.toml"),
    include_str!("../packs/c.toml"),
    include_str!("../packs/cpp.toml"),
    include_str!("../packs/csharp.toml"),
    include_str!("../packs/ruby.toml"),
    include_str!("../packs/php.toml"),
    include_str!("../packs/swift.toml"),
    include_str!("../packs/scala.toml"),
    include_str!("../packs/bash.toml"),
    include_str!("../packs/lua.toml"),
];

fn build(p: Pack) -> Result<Lang> {
    let g = grammar(&p.grammar).ok_or_else(|| anyhow!("pack '{}': unknown grammar '{}'", p.name, p.grammar))?;
    Ok(Lang {
        name: p.name,
        exts: p.extensions,
        grammar: g,
        defs: p.defs,
        calls: p.calls,
        imports: p.imports,
    })
}

impl Registry {
    /// Built-in packs, then any `*.toml` in `extra` (same name overrides the built-in).
    pub fn load(extra: Option<&Path>) -> Result<Registry> {
        let mut langs: Vec<Lang> = Vec::new();
        for s in BUILTIN {
            langs.push(build(toml::from_str(s)?)?);
        }
        // Packs from enabled plugins first, then the --packs folder, so the explicit folder wins.
        let mut dirs: Vec<PathBuf> = crate::plugins::contributed("packs");
        if let Some(d) = extra { dirs.push(d.to_path_buf()); }
        for dir in dirs.iter().filter(|d| d.is_dir()) {
            for e in std::fs::read_dir(dir)?.flatten() {
                if e.path().extension().and_then(|x| x.to_str()) == Some("toml") {
                    let l = build(toml::from_str(&std::fs::read_to_string(e.path())?)?)?;
                    langs.retain(|x| x.name != l.name);
                    langs.push(l);
                }
            }
        }
        Ok(Registry { langs })
    }

    pub fn for_ext(&self, ext: &str) -> Option<&Lang> {
        self.langs.iter().find(|l| l.exts.iter().any(|e| e == ext))
    }
}
