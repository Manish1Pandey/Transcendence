use crate::lang::{Lang, Registry};
use anyhow::Result;
use rusqlite::{params, Connection, Transaction};
use std::path::Path;
use tree_sitter::{Node, Parser};

#[derive(serde::Deserialize, Clone)]
pub struct IndexCfg {
    pub ignore_dirs: Vec<String>,
    pub skip_name_kinds: Vec<String>,
}

impl IndexCfg {
    pub fn load(root: &Path) -> Result<IndexCfg> {
        let user = crate::profile::project_dir(root).join("index.toml");
        let src = if user.is_file() { std::fs::read_to_string(user)? } else { include_str!("../config/index.toml").to_string() };
        Ok(toml::from_str(&src)?)
    }
}

pub struct Stats {
    pub scanned: usize,
    pub parsed: usize,
    pub skipped: usize,
}

struct RSym {
    name: String,
    kind: String,
    start: i64,
    end: i64,
    parent: Option<usize>,
    sig: String,
    doc: String,
}

struct RCall {
    src: usize,
    callee: String,
    line: i64,
    recv: &'static str,
}

/// Everything extracted from one file, produced in parallel and written to the DB sequentially.
struct Raw {
    rel: String,
    lang: String,
    hash: String,
    lines: i64,
    syms: Vec<RSym>,
    calls: Vec<RCall>,
    imports: Vec<String>,
    doc: String,
}

enum Outcome {
    Unchanged,
    Parsed(Raw),
}

pub fn run(conn: &mut Connection, reg: &Registry, cfg: &IndexCfg, root: &Path) -> Result<Stats> {
    use rayon::prelude::*;
    let mut st = Stats { scanned: 0, parsed: 0, skipped: 0 };
    let tx = conn.transaction()?;

    // 1. walk (sequential, cheap)
    let skip = cfg.ignore_dirs.clone();
    let mut wb = ignore::WalkBuilder::new(root);
    wb.hidden(true).add_custom_ignore_filename(".transcendenceignore");
    wb.add_custom_ignore_filename(format!(".{}ignore", crate::profile::legacy_name()));
    wb.filter_entry(move |e| !(e.file_type().is_some_and(|t| t.is_dir()) && e.file_name().to_str().is_some_and(|n| skip.iter().any(|s| s == n))));
    let mut cands: Vec<(std::path::PathBuf, String, &Lang)> = Vec::new();
    for ent in wb.build().flatten() {
        let p = ent.path();
        if !p.is_file() {
            continue;
        }
        let Some(ext) = p.extension().and_then(|e| e.to_str()) else { continue };
        let Some(lang) = reg.for_ext(ext) else { continue };
        let rel = p.strip_prefix(root).unwrap_or(p).to_string_lossy().to_string();
        cands.push((p.to_path_buf(), rel, lang));
    }
    st.scanned = cands.len();

    // 2. read + hash + parse (parallel)
    let stored: std::collections::HashMap<String, String> = {
        let mut s = tx.prepare("SELECT path,hash FROM files")?;
        s.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?.flatten().collect()
    };
    let outcomes: Vec<Option<Outcome>> = cands
        .par_iter()
        .map(|(p, rel, lang)| {
            let src = std::fs::read_to_string(p).ok()?;
            let hash = blake3::hash(src.as_bytes()).to_hex().to_string();
            if stored.get(rel).map(|h| h == &hash).unwrap_or(false) {
                return Some(Outcome::Unchanged);
            }
            let (syms, calls, imports, doc) = extract(lang, cfg, &src)?;
            Some(Outcome::Parsed(Raw { rel: rel.clone(), lang: lang.name.clone(), hash, lines: src.lines().count() as i64, syms, calls, imports, doc }))
        })
        .collect();

    // 3. write (sequential)
    let mut seen: std::collections::HashSet<String> = cands.iter().map(|c| c.1.clone()).collect();
    for o in outcomes.into_iter().flatten() {
        match o {
            Outcome::Unchanged => st.skipped += 1,
            Outcome::Parsed(raw) => {
                remove_file(&tx, &raw.rel)?;
                write_raw(&tx, &raw)?;
                st.parsed += 1;
            }
        }
    }
    // files that disappeared
    let known: Vec<String> = {
        let mut s = tx.prepare("SELECT path FROM files")?;
        s.query_map([], |r| r.get(0))?.flatten().collect()
    };
    let mut removed = false;
    for k in known {
        if !seen.remove(&k) && !cands.iter().any(|c| c.1 == k) {
            remove_file(&tx, &k)?;
            removed = true;
        }
    }
    if st.parsed > 0 || removed {
        resolve(&tx)?;
    }
    tx.commit()?;
    Ok(st)
}

fn write_raw(tx: &Transaction, raw: &Raw) -> Result<()> {
    let mut ids: Vec<i64> = Vec::with_capacity(raw.syms.len());
    {
        let mut ins = tx.prepare_cached("INSERT INTO symbols(file,name,kind,start_line,end_line,parent,sig,doc) VALUES(?1,?2,?3,?4,?5,?6,?7,?8)")?;
        for s in &raw.syms {
            let parent = s.parent.map(|p| ids[p]).unwrap_or(0);
            ins.execute(params![raw.rel, s.name, s.kind, s.start, s.end, parent, s.sig, s.doc])?;
            ids.push(tx.last_insert_rowid());
        }
    }
    {
        let mut ins = tx.prepare_cached("INSERT INTO edges(src,callee,line,recv,dst,trust) VALUES(?1,?2,?3,?4,NULL,'ext')")?;
        for c in &raw.calls {
            ins.execute(params![ids[c.src], c.callee, c.line, c.recv])?;
        }
    }
    {
        let mut ins = tx.prepare_cached("INSERT INTO imports(file,target) VALUES(?1,?2)")?;
        for t in &raw.imports {
            ins.execute(params![raw.rel, t])?;
        }
    }
    tx.execute("INSERT OR REPLACE INTO files(path,hash,lang,lines,doc) VALUES(?1,?2,?3,?4,?5)", params![raw.rel, raw.hash, raw.lang, raw.lines, raw.doc])?;
    Ok(())
}

fn remove_file(tx: &Transaction, rel: &str) -> Result<()> {
    tx.execute("DELETE FROM edges WHERE src IN (SELECT id FROM symbols WHERE file=?1)", [rel])?;
    tx.execute("DELETE FROM symbols WHERE file=?1", [rel])?;
    tx.execute("DELETE FROM imports WHERE file=?1", [rel])?;
    tx.execute("DELETE FROM files WHERE path=?1", [rel])?;
    Ok(())
}

fn extract(lang: &Lang, cfg: &IndexCfg, src: &str) -> Option<(Vec<RSym>, Vec<RCall>, Vec<String>, String)> {
    let mut parser = Parser::new();
    parser.set_language(&lang.grammar).ok()?;
    let tree = parser.parse(src, None)?;
    let (mut syms, mut calls, mut imports) = (Vec::new(), Vec::new(), Vec::new());
    walk(lang, cfg, src.as_bytes(), tree.root_node(), None, &mut syms, &mut calls, &mut imports);
    Some((syms, calls, imports, file_doc(tree.root_node(), src.as_bytes())))
}

/// A comment's words, without its comment markers.
fn comment_words(t: &str) -> String {
    t.lines().map(|l| l.trim().trim_start_matches(|c: char| matches!(c, '/' | '*' | '!' | '#' | '-' | ' ')).trim_end_matches("*/").trim()).filter(|l| !l.is_empty()).collect::<Vec<_>>().join(" ")
}

/// The comments directly above a definition (attributes and decorators in between are skipped).
fn doc_above(n: Node, src: &[u8]) -> String {
    let mut parts: Vec<String> = Vec::new();
    let mut cur = n.prev_sibling();
    let mut row = n.start_position().row;
    while let Some(p) = cur {
        let k = p.kind();
        if k.contains("comment") && p.end_position().row + 1 >= row {
            parts.push(comment_words(text(p, src)));
        } else if !(k.contains("attribute") || k.contains("decorator") || k.contains("annotation")) {
            break;
        }
        row = p.start_position().row;
        cur = p.prev_sibling();
    }
    parts.reverse();
    parts.join(" ").chars().take(300).collect()
}

/// The comments at the top of a file (a module description).
fn file_doc(root: Node, src: &[u8]) -> String {
    let mut parts: Vec<String> = Vec::new();
    let mut c = root.walk();
    for ch in root.children(&mut c) {
        if ch.kind().contains("comment") { parts.push(comment_words(text(ch, src))); } else { break; }
    }
    parts.join(" ").chars().take(400).collect()
}

fn text<'a>(n: Node, src: &'a [u8]) -> &'a str {
    std::str::from_utf8(&src[n.byte_range()]).unwrap_or("")
}

fn name_of(n: Node, src: &[u8], skip: &[String]) -> Option<String> {
    if let Some(c) = n.child_by_field_name("name") {
        return Some(text(c, src).to_string());
    }
    // Breadth-first (depth <= 3) for the first identifier, never entering bodies.
    let mut level = vec![n];
    for _ in 0..3 {
        let mut next = Vec::new();
        for p in level {
            let mut cur = p.walk();
            for c in p.children(&mut cur) {
                let k = c.kind();
                if skip.iter().any(|s| k.contains(s.as_str())) {
                    continue;
                }
                if k.contains("identifier") {
                    return Some(text(c, src).to_string());
                }
                if !(k.contains("body") || k == "block" || k.contains("parameter") || k == "type") {
                    next.push(c);
                }
            }
        }
        level = next;
    }
    None
}

/// Name reached by following one field repeatedly (`declarator` -> `declarator` -> identifier).
fn followed_name(n: Node, src: &[u8], field: &str) -> Option<String> {
    let mut cur = n.child_by_field_name(field)?;
    while let Some(next) = cur.child_by_field_name(field) {
        cur = next;
    }
    // `Foo::bar` / `~Foo`: the last identifier-like token is the name.
    last_ident(text(cur, src))
}

/// Last identifier-like token of a callee expression: `a.b::c(` -> `c`.
fn last_ident(s: &str) -> Option<String> {
    s.split(|c: char| !(c.is_alphanumeric() || c == '_' || c == '$'))
        .filter(|t| !t.is_empty())
        .last()
        .map(|t| t.to_string())
}

/// (callee name, receiver kind): `bare` f(), `this` this.f()/self.f(), `member` x.f().
fn callee(n: Node, src: &[u8]) -> Option<(String, &'static str)> {
    let f = n
        .child_by_field_name("function")
        .or_else(|| n.child_by_field_name("name"))
        .or_else(|| n.child_by_field_name("method"))
        .or_else(|| n.child(0))?;
    let t = text(f, src);
    let name = last_ident(t)?;
    let mut recv = if t.contains('.') || t.contains("->") || t.contains("::") { "member" } else { "bare" };
    if let Some(o) = n.child_by_field_name("object").or_else(|| n.child_by_field_name("receiver")) {
        recv = if matches!(text(o, src), "this" | "self" | "super" | "$this" | "parent") { "this" } else { "member" };
    } else if ["this.", "self.", "super.", "this->", "self::", "Self::"].iter().any(|p| t.starts_with(p)) {
        recv = "this";
    }
    Some((name, recv))
}

#[allow(clippy::too_many_arguments)]
fn walk(lang: &Lang, cfg: &IndexCfg, src: &[u8], n: Node, parent: Option<usize>, syms: &mut Vec<RSym>, calls: &mut Vec<RCall>, imports: &mut Vec<String>) {
    let kind = n.kind();
    let mut me = parent;
    if let Some(d) = lang.defs.iter().find(|d| d.kind == kind && d.requires.as_deref().map_or(true, |f| n.child_by_field_name(f).is_some())) {
        let (sk, follow) = (&d.r#as, &d.follow);
        let named = match follow {
            Some(f) => followed_name(n, src, f),
            None => name_of(n, src, &cfg.skip_name_kinds),
        };
        if let Some(name) = named {
            let mut end = n.end_position().row;
            if let Some(sib) = n.next_sibling() {
                if sib.kind() == "function_body" {
                    end = sib.end_position().row;
                }
            }
            let sig: String = text(n, src).lines().next().unwrap_or("").trim().chars().take(160).collect();
            syms.push(RSym { name, kind: sk.clone(), start: n.start_position().row as i64 + 1, end: end as i64 + 1, parent, sig, doc: doc_above(n, src) });
            me = Some(syms.len() - 1);
        }
    } else if lang.calls.iter().any(|c| c == kind) {
        if let (Some(p), Some((c, recv))) = (parent, callee(n, src)) {
            calls.push(RCall { src: p, callee: c, line: n.start_position().row as i64 + 1, recv });
        }
    } else if lang.imports.iter().any(|c| c == kind) {
        imports.push(text(n, src).split_whitespace().collect::<Vec<_>>().join(" ").chars().take(200).collect());
    }
    let mut cur = n.walk();
    for c in n.children(&mut cur) {
        walk(lang, cfg, src, c, me, syms, calls, imports);
    }
}

struct S {
    id: i64,
    file: String,
    name: String,
    kind: String,
    parent: i64,
}

/// Normalise an import string into path-like candidates (`package:a/b/c.dart` -> `a/b/c`, `a.b.C` -> `a/b/C`).
fn import_candidates(raw: &str) -> Vec<String> {
    const SKIP: &[&str] = &["import", "from", "use", "as", "static", "package", "export", "show", "hide", "type", "pub", "crate", "super", "self"];
    let mut toks: Vec<String> = Vec::new();
    if let (Some(a), Some(b)) = (raw.find(['\'', '"']), raw.rfind(['\'', '"'])) {
        if b > a {
            toks.push(raw[a + 1..b].to_string());
        }
    }
    if toks.is_empty() {
        for t in raw.split(|c: char| c.is_whitespace() || c == ';' || c == ',' || c == '{' || c == '}') {
            if !t.is_empty() && !SKIP.contains(&t) {
                toks.push(t.to_string());
            }
        }
    }
    toks.into_iter()
        .map(|t| {
            let mut t = t.replace("package:", "").replace("::", "/").replace('.', "/");
            // undo the extension damage for quoted paths: `a/b/c/dart` -> keep both forms by trimming known tail
            for ext in ["/dart", "/ts", "/tsx", "/js", "/jsx", "/py", "/kt", "/java", "/go", "/rs", "/c", "/h", "/cc", "/cpp", "/hpp", "/cs", "/rb", "/php", "/swift", "/scala", "/sh", "/lua"] {
                if let Some(x) = t.strip_suffix(ext) {
                    t = x.to_string();
                    break;
                }
            }
            t.trim_start_matches('/').to_string()
        })
        .map(|t| {
            let mut t = t.as_str();
            while let Some(x) = t.strip_prefix("//").or_else(|| t.strip_prefix("/")) {
                t = x;
            }
            t.to_string()
        })
        .filter(|t| t.len() > 1)
        .collect()
}

/// Resolve call edges with scope awareness.
/// Score: same class (+5 for bare/this calls), same file (+4), imported file (+3), same dir (+1);
/// a bare call cannot reach another class's method (-2). Trust: parsed (sure), `~` (inferred), `?` (ambiguous), ext.
fn resolve(tx: &Transaction) -> Result<()> {
    use std::collections::{HashMap, HashSet};
    let syms: Vec<S> = {
        let mut st = tx.prepare("SELECT id,file,name,kind,parent FROM symbols")?;
        st.query_map([], |r| Ok(S { id: r.get(0)?, file: r.get(1)?, name: r.get(2)?, kind: r.get(3)?, parent: r.get(4)? }))?.flatten().collect()
    };
    let by_id: HashMap<i64, usize> = syms.iter().enumerate().map(|(i, s)| (s.id, i)).collect();
    let mut by_name: HashMap<&str, Vec<usize>> = HashMap::new();
    for (i, s) in syms.iter().enumerate() {
        by_name.entry(s.name.as_str()).or_default().push(i);
    }
    // imports: file -> set of imported project files
    let files: Vec<(String, String)> = {
        let mut st = tx.prepare("SELECT path FROM files")?;
        st.query_map([], |r| r.get::<_, String>(0))?
            .flatten()
            .map(|p| {
                let stem = match p.rfind('.') { Some(i) => p[..i].to_string(), None => p.clone() };
                (p, stem)
            })
            .collect()
    };
    let mut imported: HashMap<String, HashSet<String>> = HashMap::new();
    {
        let mut st = tx.prepare("SELECT file,target FROM imports")?;
        let rows: Vec<(String, String)> = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?.flatten().collect();
        for (f, t) in rows {
            for cand in import_candidates(&t) {
                let suffix = format!("/{cand}");
                for (p, stem) in &files {
                    if stem == &cand || stem.ends_with(&suffix) {
                        imported.entry(f.clone()).or_default().insert(p.clone());
                    }
                }
            }
        }
    }
    let edges: Vec<(i64, i64, String, String)> = {
        let mut st = tx.prepare("SELECT rowid,src,callee,recv FROM edges")?;
        st.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))?.flatten().collect()
    };
    let mut upd = tx.prepare("UPDATE edges SET dst=?2, trust=?3 WHERE rowid=?1")?;
    for (rowid, src, callee, recv) in edges {
        let Some(&si) = by_id.get(&src) else { continue };
        let s = &syms[si];
        let Some(cands) = by_name.get(callee.as_str()) else {
            upd.execute(params![rowid, Option::<i64>::None, "ext"])?;
            continue;
        };
        let imp = imported.get(&s.file);
        let dir = |f: &str| f.rsplit_once('/').map(|x| x.0.to_string()).unwrap_or_default();
        let sdir = dir(&s.file);
        let mut scored: Vec<(i32, i64)> = cands
            .iter()
            .map(|&ci| {
                let c = &syms[ci];
                let mut sc = 0;
                let same_class = s.parent != 0 && c.parent == s.parent;
                if same_class && recv != "member" { sc += 5; }
                if c.file == s.file { sc += 4; }
                if imp.is_some_and(|i| i.contains(&c.file)) { sc += 3; }
                if dir(&c.file) == sdir { sc += 1; }
                if recv == "bare" && c.kind == "method" && !same_class { sc -= 2; }
                if recv == "member" && c.kind == "function" { sc -= 1; }
                (sc, c.id)
            })
            .collect();
        scored.sort_by(|a, b| b.0.cmp(&a.0).then(a.1.cmp(&b.1)));
        let (best, dst) = scored[0];
        let margin = if scored.len() > 1 { best - scored[1].0 } else { i32::MAX };
        let trust = if scored.len() == 1 {
            if best >= 3 { "parsed" } else if recv == "bare" { "~" } else { "?" }
        } else if best >= 3 && margin >= 3 {
            "parsed"
        } else if (best >= 3 || recv == "bare") && margin >= 2 {
            "~"
        } else {
            "?"
        };
        upd.execute(params![rowid, dst, trust])?;
    }
    Ok(())
}

pub fn dump(lang: &Lang, src: &str) -> Result<String> {
    let mut parser = Parser::new();
    parser.set_language(&lang.grammar)?;
    let tree = parser.parse(src, None).ok_or_else(|| anyhow::anyhow!("parse failed"))?;
    let mut out = String::new();
    fn rec(n: Node, d: usize, out: &mut String) {
        if n.is_named() {
            out.push_str(&format!("{}{}\n", "  ".repeat(d), n.kind()));
        }
        let mut c = n.walk();
        for ch in n.children(&mut c) {
            rec(ch, d + 1, out);
        }
    }
    rec(tree.root_node(), 0, &mut out);
    Ok(out)
}
