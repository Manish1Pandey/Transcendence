use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

fn proj(name: &str, files: &[(&str, &str)]) -> PathBuf {
    let d = Path::new(env!("CARGO_TARGET_TMPDIR")).join(name);
    let _ = fs::remove_dir_all(&d);
    for (p, c) in files {
        let f = d.join(p);
        fs::create_dir_all(f.parent().unwrap()).unwrap();
        fs::write(f, c).unwrap();
    }
    d
}

fn run(root: &Path, args: &[&str]) -> String {
    let o = Command::new(env!("CARGO_BIN_EXE_transcendence")).arg("--root").arg(root).args(args).output().unwrap();
    assert!(o.status.success(), "{}", String::from_utf8_lossy(&o.stderr));
    String::from_utf8_lossy(&o.stdout).to_string()
}

#[test]
fn python_calls_and_impact() {
    let d = proj("py", &[("a.py", "class Pay:\n    def charge(self, a):\n        return validate(a)\n\ndef validate(x):\n    return x > 0\n\ndef run():\n    Pay().charge(5)\n")]);
    run(&d, &["analyze"]);
    let out = run(&d, &["impact", "validate"]);
    assert!(out.contains("name=charge") && out.contains("name=run"), "{out}");
}

#[test]
fn dart_names_calls_and_annotations() {
    let d = proj("dart", &[("f.dart", "class Bloc {\n  @override\n  void emitState() {\n    helper();\n  }\n  void helper() {}\n}\nvoid main() {\n  Bloc().emitState();\n}\n")]);
    run(&d, &["analyze"]);
    let stats = run(&d, &["stats", "--json"]);
    assert!(stats.contains("\"symbols\": 4"), "{stats}"); // Bloc, emitState, helper, main (no `override`)
    let out = run(&d, &["impact", "helper"]);
    assert!(out.contains("name=emitState") && out.contains("name=main"), "{out}");
}

#[test]
fn kotlin_and_java_and_go_and_ts() {
    let d = proj("poly", &[
        ("e.kt", "class Repo {\n    fun load() {\n        parse()\n    }\n    fun parse() {}\n}\n"),
        ("S.java", "class Svc { void go() { helper(); } void helper() {} }\n"),
        ("d.go", "package main\nfunc Run() { helper() }\nfunc helper() {}\n"),
        ("b.ts", "export class Auth { login(u: string) { return check(u); } }\nfunction check(u: string) { return u.length > 0; }\n"),
    ]);
    run(&d, &["analyze"]);
    for (sym, caller) in [("parse", "load"), ("S.java:helper", "go"), ("d.go:helper", "Run"), ("check", "login")] {
        let out = run(&d, &["impact", sym]);
        assert!(out.contains(&format!("name={caller}")), "{sym}: {out}");
    }
}

#[test]
fn more_languages_name_symbols_and_resolve_calls() {
    let d = proj("morelang", &[
        ("a.c", "#include \"util.h\"\nstruct Foo { int x; };\nstruct Foo *make(void) { return 0; }\nint helper(int a) { return a; }\nint run(void) { return helper(1); }\n"),
        ("b.cpp", "namespace ns {\nclass W { public: void go(); int val() { return 1; } };\nvoid W::go() { val(); }\n}\n"),
        ("c.cs", "class Svc {\n  public void Go() { Helper(); }\n  void Helper() {}\n}\n"),
        ("d.rb", "class Svc\n  def go\n    helper(1)\n  end\n  def helper(x); x; end\nend\n"),
        ("e.php", "<?php\nfunction helper() { return 1; }\nclass Svc { function go() { helper(); $this->other(); } function other() {} }\n"),
        ("f.swift", "class Svc {\n  func go() { helper() }\n  func helper() {}\n}\n"),
        ("g.scala", "object Main {\n  def go(): Unit = helper()\n  def helper(): Int = 1\n}\n"),
        ("h.sh", "helper() { echo hi; }\ngo() { helper; }\n"),
        ("i.lua", "local function helper() return 1 end\nfunction go() return helper() end\n"),
    ]);
    run(&d, &["analyze"]);
    for (sym, caller) in [("a.c:helper", "run"), ("val", "go"), ("c.cs:Helper", "Go"), ("d.rb:helper", "go"), ("e.php:helper", "go"), ("e.php:other", "go"), ("f.swift:helper", "go"), ("g.scala:helper", "go"), ("h.sh:helper", "go"), ("i.lua:helper", "go")] {
        let out = run(&d, &["impact", sym]);
        assert!(out.contains(&format!("name={caller}")), "{sym}: {out}");
    }
    // `struct Foo *make()` mentions Foo but does not define it a second time; a C function is named by its declarator, not its return type.
    let c = run(&d, &["source", "a.c:make"]);
    assert!(c.contains("make"), "{c}");
    let stats = run(&d, &["stats", "--json"]);
    // a.c 4 (Foo, make, helper, run) + b.cpp 3 (ns, W, val, go = 4) + c.cs 3 (Svc, Go, Helper) + d.rb 3 + e.php 4 + f.swift 3 + g.scala 3 + h.sh 2 + i.lua 2
    assert!(stats.contains("\"symbols\": 28"), "{stats}");
}

#[test]
fn an_older_project_folder_keeps_working_and_new_projects_use_the_new_name() {
    let old = format!(".{}", ["code", "radar"].concat());
    let d = proj("legacyname", &[("a.py", "def f():\n    pass\n")]);
    fs::create_dir_all(d.join(&old)).unwrap();
    run(&d, &["analyze"]);
    assert!(d.join(&old).join("index.db").is_file(), "an existing older folder is kept in use");
    assert!(!d.join(".transcendence").exists(), "no second folder appears beside it");
    let n = proj("freshname", &[("a.py", "def f():\n    pass\n")]);
    run(&n, &["analyze"]);
    assert!(n.join(".transcendence").join("index.db").is_file());
    assert!(!n.join(&old).exists());
}

#[test]
fn api_day_events_can_be_limited_to_those_with_text() {
    use std::io::{Read, Write};
    use std::net::TcpStream;
    let h = home("h_hastext");
    cr(&h, &["hook", "--profile", "claude-code", "UserPromptSubmit"], Some(r#"{"session_id":"t1","prompt":"has words"}"#));
    cr(&h, &["hook", "--profile", "claude-code", "Stop"], Some(r#"{"session_id":"t1"}"#));
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let root = proj("api3", &[("a.py", "def f():\n    pass\n")]);
    let port = 20000 + (std::process::id() % 1000) as u16;
    let mut child = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", &h)
        .args(["--root", root.to_str().unwrap(), "--events-db", h.join("ev.db").to_str().unwrap(), "serve", "--port", &port.to_string()])
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().unwrap();
    let tokfile = h.join(".transcendence/token");
    for _ in 0..50 { if tokfile.exists() && TcpStream::connect(("127.0.0.1", port)).is_ok() { break; } std::thread::sleep(std::time::Duration::from_millis(100)); }
    let token = fs::read_to_string(&tokfile).unwrap();
    let get = |path: &str| -> serde_json::Value {
        let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
        write!(s, "GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nAuthorization: Bearer {}\r\nConnection: close\r\n\r\n", token.trim()).unwrap();
        let mut o = String::new();
        s.read_to_string(&mut o).unwrap();
        serde_json::from_str(o.split("\r\n\r\n").nth(1).unwrap_or("").trim()).unwrap_or(serde_json::Value::Null)
    };
    let all = get(&format!("/api/day/{day}/events"));
    let texty = get(&format!("/api/day/{day}/events?has_text=1"));
    let _ = child.kill();
    assert!(all["total"].as_i64().unwrap() >= 2, "{all}");
    assert_eq!(texty["total"], 1, "only the prompt has text: {texty}");
    assert_eq!(texty["items"][0]["input"], "has words");
}

#[test]
fn build_dirs_ignored_and_incremental() {
    let d = proj("inc", &[("a.py", "def f():\n    pass\n"), ("build/x.py", "def junk():\n    pass\n")]);
    let first = run(&d, &["analyze"]);
    assert!(first.contains("scanned: 1"), "{first}");
    let second = run(&d, &["analyze"]);
    assert!(second.contains("unchanged: 1") && second.contains("parsed: 0"), "{second}");
    fs::write(d.join("a.py"), "def f():\n    pass\ndef g():\n    f()\n").unwrap();
    let third = run(&d, &["analyze"]);
    assert!(third.contains("parsed: 1"), "{third}");
    assert!(run(&d, &["impact", "f"]).contains("name=g"));
}

#[test]
fn context_deprioritizes_tests() {
    let d = proj("ctx", &[
        ("lib/auth/login.py", "def refresh_token():\n    pass\n"),
        ("test/login_test.py", "def refresh_token_helper():\n    pass\n"),
    ]);
    run(&d, &["analyze"]);
    let out = run(&d, &["context", "refresh token"]);
    let first = out.lines().find(|l| l.contains("name=")).unwrap();
    assert!(first.contains("lib/auth/login.py"), "{out}");
}

#[test]
fn ambiguous_links_excluded_by_default() {
    let d = proj("amb", &[
        ("a.py", "class A:\n    def go(self):\n        pass\n"),
        ("b.py", "class B:\n    def go(self):\n        pass\n"),
        ("c.py", "def use(x):\n    x.go()\n"),
    ]);
    run(&d, &["analyze"]);
    let def = run(&d, &["impact", "a.py:go"]);
    assert!(!def.contains("name=use"), "{def}");
    let all = run(&d, &["impact", "a.py:go", "--all"]);
    assert!(all.contains("name=use"), "{all}");
}

#[test]
fn mcp_server_roundtrip() {
    use std::io::Write;
    use std::process::Stdio;
    let d = proj("mcp", &[("a.py", "def validate(x):\n    return x\n\ndef run():\n    validate(1)\n")]);
    let mut child = Command::new(env!("CARGO_BIN_EXE_transcendence")).arg("--root").arg(&d).arg("mcp")
        .stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap();
    {
        let si = child.stdin.as_mut().unwrap();
        writeln!(si, r#"{{"jsonrpc":"2.0","id":1,"method":"initialize","params":{{"protocolVersion":"2025-03-26"}}}}"#).unwrap();
        writeln!(si, r#"{{"jsonrpc":"2.0","method":"notifications/initialized"}}"#).unwrap();
        writeln!(si, r#"{{"jsonrpc":"2.0","id":2,"method":"tools/list"}}"#).unwrap();
        writeln!(si, r#"{{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{{"name":"impact","arguments":{{"symbol":"validate"}}}}}}"#).unwrap();
        writeln!(si, r#"{{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{{"name":"source","arguments":{{"symbol":"missing"}}}}}}"#).unwrap();
    }
    drop(child.stdin.take());
    let o = child.wait_with_output().unwrap();
    let out = String::from_utf8_lossy(&o.stdout);
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(lines.len(), 4, "notifications get no reply: {out}");
    assert!(lines[1].contains("\"context\"") && lines[1].contains("\"impact\""));
    assert!(lines[2].contains("name=run"), "{}", lines[2]);
    assert!(lines[3].contains("\"isError\":true"), "{}", lines[3]);
}

// ---------- event log / agent adapter ----------

fn home(name: &str) -> PathBuf {
    let h = Path::new(env!("CARGO_TARGET_TMPDIR")).join(name);
    let _ = fs::remove_dir_all(&h);
    fs::create_dir_all(h.join(".claude/projects/p")).unwrap();
    fs::write(h.join(".claude/settings.json"), r#"{"theme":"dark","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"python3 guard.py"}]}]}}"#).unwrap();
    h
}

fn cr(home: &Path, args: &[&str], stdin: Option<&str>) -> (i32, String) {
    use std::io::Write;
    use std::process::Stdio;
    let mut c = Command::new(env!("CARGO_BIN_EXE_transcendence"));
    c.env("HOME", home).arg("--events-db").arg(home.join("ev.db")).args(args).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped());
    let mut ch = c.spawn().unwrap();
    if let Some(s) = stdin { ch.stdin.as_mut().unwrap().write_all(s.as_bytes()).unwrap(); }
    drop(ch.stdin.take());
    let o = ch.wait_with_output().unwrap();
    (o.status.code().unwrap_or(-1), String::from_utf8_lossy(&o.stdout).to_string())
}

#[test]
fn hook_records_redacts_pairs_and_fails_open() {
    let h = home("h1");
    let pre = r#"{"session_id":"s1","cwd":"/p","tool_name":"Bash","tool_use_id":"t1","tool_input":{"command":"echo 4111111111111111 sk-abcdefghijklmnopqrstuv password=hunter2hunter2"}}"#;
    assert_eq!(cr(&h, &["hook", "--profile", "claude-code", "PreToolUse"], Some(pre)).0, 0);
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let (_, running) = cr(&h, &["running"], None);
    assert!(running.contains("name=Bash"), "{running}");
    assert!(running.contains("[REDACTED:card]") && running.contains("[REDACTED:api-key]") && running.contains("[REDACTED:assignment-secret]"), "{running}");
    assert!(!running.contains("4111111111111111") && !running.contains("hunter2"), "{running}");
    let post = r#"{"session_id":"s1","tool_name":"Bash","tool_use_id":"t1","tool_response":{"stdout":"done"}}"#;
    cr(&h, &["hook", "--profile", "claude-code", "PostToolUse"], Some(post));
    assert!(!cr(&h, &["running"], None).1.contains("name=Bash"), "tool should no longer be running");
    let (_, d) = cr(&h, &["day", &day, "--json"], None);
    assert!(d.contains("\"tool_calls\": 1"), "{d}");
    // fail open: garbage payload, unknown profile event, unwritable db -> still exit 0, no stdout
    let (code, out) = cr(&h, &["hook", "--profile", "claude-code", "PreToolUse"], Some("not json"));
    assert_eq!((code, out.as_str()), (0, ""));
    let (code, out) = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", &h).args(["--events-db", "/nonexistent/x/y.db", "hook", "--profile", "claude-code", "Stop"])
        .output().map(|o| (o.status.code().unwrap_or(-1), String::from_utf8_lossy(&o.stdout).to_string())).unwrap();
    assert_eq!((code, out.as_str()), (0, ""));
}

#[test]
fn import_reads_transcripts_idempotently() {
    let h = home("h2");
    let recs = [
        r#"{"type":"user","uuid":"u1","sessionId":"s9","timestamp":"2026-12-01T10:00:00.000Z","cwd":"/p","isSidechain":false,"message":{"role":"user","content":[{"type":"text","text":"fix login, my password=hunter2hunter2"}]}}"#,
        r#"{"type":"assistant","uuid":"a1","sessionId":"s9","timestamp":"2026-12-01T10:00:01.000Z","isSidechain":false,"message":{"id":"m1","model":"m","usage":{"input_tokens":10,"output_tokens":20,"cache_read_input_tokens":5},"content":[{"type":"thinking","thinking":"","signature":"x"},{"type":"tool_use","id":"tu1","name":"Read","input":{"file_path":"/a"}}]}}"#,
        r#"{"type":"user","uuid":"u2","sessionId":"s9","timestamp":"2026-12-01T10:00:03.000Z","isSidechain":false,"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu1","content":"file body","is_error":false}]}}"#,
        r#"{"type":"assistant","uuid":"a2","sessionId":"s9","timestamp":"2026-12-01T10:00:04.000Z","isSidechain":true,"message":{"id":"m2","usage":{"input_tokens":1,"output_tokens":2},"content":[{"type":"text","text":"sub says hi"}]}}"#,
        r#"{"type":"queue-operation","sessionId":"s9"}"#,
    ].join("\n");
    fs::write(h.join(".claude/projects/p/s9.jsonl"), recs).unwrap();
    let (_, first) = cr(&h, &["import", "--profile", "claude-code", "--json"], None);
    assert!(first.contains("\"files\": 1"), "{first}");
    cr(&h, &["import", "--profile", "claude-code"], None); // again: must not duplicate
    let (_, d) = cr(&h, &["day", "2026-12-01", "--json"], None);
    let v: serde_json::Value = serde_json::from_str(&d).unwrap();
    let t = &v["totals"];
    assert_eq!(t["prompts"], 1, "{d}");
    assert_eq!(t["tool_calls"], 1, "{d}");
    assert_eq!(t["thinking_blocks"], 1, "{d}");
    assert_eq!(t["thinking_with_text"], 0, "empty thinking is counted as not stored: {d}");
    assert_eq!(t["tokens_in"], 11, "tokens counted once per message: {d}");
    assert_eq!(t["events"], 4, "prompt, thinking, tool call+result as one, subagent text: {d}");
    let actors = v["actors"].to_string();
    assert!(actors.contains("subagent") && actors.contains("user") && actors.contains("agent"), "{actors}");
    assert_eq!(v["actors"].as_array().unwrap().len(), 3, "summary is by role, not one row per subagent: {actors}");
    let (_, per) = cr(&h, &["actors", "2026-12-01", "--json"], None);
    assert!(per.contains("\"actor\": \"subagent\"") || per.contains("subagent"), "{per}");
    let (_, ev) = cr(&h, &["events", "2026-12-01", "--kind", "prompt"], None);
    assert!(ev.contains("[REDACTED:assignment-secret]") && !ev.contains("hunter2"), "{ev}");
    let (_, tools) = cr(&h, &["events", "2026-12-01", "--kind", "tool_call"], None);
    assert!(tools.contains("name=Read") && tools.contains("ms=2000"), "tool duration from result timestamp: {tools}");
}

#[test]
fn connect_is_dry_by_default_backs_up_and_disconnect_keeps_other_hooks() {
    let h = home("h3");
    let settings = h.join(".claude/settings.json");
    let before = fs::read_to_string(&settings).unwrap();
    let (_, dry) = cr(&h, &["connect", "claude-code"], None);
    assert!(dry.contains("DRY RUN") && dry.contains("+ PostToolUse"), "{dry}");
    assert_eq!(fs::read_to_string(&settings).unwrap(), before, "dry run must not write");
    let (_, applied) = cr(&h, &["connect", "claude-code", "--apply"], None);
    assert!(applied.contains("APPLIED. backup:"), "{applied}");
    let baks = fs::read_dir(h.join(".claude")).unwrap().flatten().filter(|e| e.file_name().to_string_lossy().contains("transcendence.bak")).count();
    assert_eq!(baks, 1);
    let now: serde_json::Value = serde_json::from_str(&fs::read_to_string(&settings).unwrap()).unwrap();
    assert_eq!(now["theme"], "dark", "other settings kept");
    assert_eq!(now["hooks"]["PreToolUse"].as_array().unwrap().len(), 2, "existing hook kept, ours added");
    assert!(cr(&h, &["connect", "claude-code"], None).1.contains("= PreToolUse: already connected"), "idempotent");
    cr(&h, &["disconnect", "claude-code", "--apply"], None);
    let after: serde_json::Value = serde_json::from_str(&fs::read_to_string(&settings).unwrap()).unwrap();
    assert_eq!(after["hooks"]["PreToolUse"].as_array().unwrap().len(), 1, "only ours removed");
    assert_eq!(after["hooks"]["PreToolUse"][0]["hooks"][0]["command"], "python3 guard.py");
    assert!(after["hooks"].get("PostToolUse").is_none(), "empty event lists pruned");
}

#[test]
fn api_requires_token_host_and_origin() {
    use std::io::{Read, Write};
    use std::net::TcpStream;
    let h = home("h4");
    let root = proj("api", &[("a.py", "def f():\n    pass\n")]);
    let port = 18000 + (std::process::id() % 1000) as u16;
    let mut child = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", &h)
        .args(["--root", root.to_str().unwrap(), "--events-db", h.join("ev.db").to_str().unwrap(), "serve", "--port", &port.to_string()])
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().unwrap();
    let tokfile = h.join(".transcendence/token");
    for _ in 0..50 { if tokfile.exists() && TcpStream::connect(("127.0.0.1", port)).is_ok() { break; } std::thread::sleep(std::time::Duration::from_millis(100)); }
    let token = fs::read_to_string(&tokfile).unwrap();
    let get = |host: &str, extra: &str| -> String {
        let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
        write!(s, "GET /api/health HTTP/1.1\r\nHost: {host}\r\n{extra}Connection: close\r\n\r\n").unwrap();
        let mut o = String::new();
        s.read_to_string(&mut o).unwrap();
        o.lines().next().unwrap_or("").to_string()
    };
    let me = format!("127.0.0.1:{port}");
    let auth = format!("Authorization: Bearer {}\r\n", token.trim());
    let r = (get(&me, ""), get(&me, "Authorization: Bearer wrong\r\n"), get("evil.com", &auth), get(&me, &format!("{auth}Origin: http://evil.com\r\n")), get(&me, &auth));
    let _ = child.kill();
    assert!(r.0.contains("401") && r.1.contains("401"), "{r:?}");
    assert!(r.2.contains("403"), "bad host: {r:?}");
    assert!(r.3.contains("403"), "bad origin: {r:?}");
    assert!(r.4.contains("200"), "{r:?}");
    #[cfg(unix)]
    { use std::os::unix::fs::PermissionsExt; assert_eq!(fs::metadata(&tokfile).unwrap().permissions().mode() & 0o777, 0o600); }
}

#[test]
fn card_redaction_keeps_surrounding_text_and_ignores_non_cards() {
    let h = home("h5");
    let p = r#"{"session_id":"s","prompt":"pay 4111 1111 1111 1111 now, also 4111-1111-1111-1111 ok, order 1234567890123 phone 9876543210 ref 12345"}"#;
    cr(&h, &["hook", "--profile", "claude-code", "UserPromptSubmit"], Some(p));
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let (_, out) = cr(&h, &["events", &day, "--kind", "prompt"], None);
    assert!(out.contains("pay [REDACTED:card] now, also [REDACTED:card] ok, order 1234567890123 phone 9876543210 ref 12345"), "{out}");
}

#[test]
fn hook_and_transcript_prompt_are_stored_once() {
    let h = home("h6");
    let ts = chrono::Utc::now();
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let stamp = |d: chrono::Duration| (ts + d).to_rfc3339_opts(chrono::SecondsFormat::Millis, true);
    // live hook first
    cr(&h, &["hook", "--profile", "claude-code", "UserPromptSubmit"], Some(r#"{"session_id":"sx","prompt":"do the thing"}"#));
    let rec = |uuid: &str, when: String, text: &str| format!(r#"{{"type":"user","uuid":"{uuid}","sessionId":"sx","timestamp":"{when}","isSidechain":false,"message":{{"role":"user","content":[{{"type":"text","text":"{text}"}}]}}}}"#);
    let lines = [rec("u1", stamp(chrono::Duration::seconds(1)), "do the thing"),
                 rec("u2", stamp(chrono::Duration::minutes(5)), "do the thing")].join("\n"); // same text, much later: a genuinely new prompt
    fs::write(h.join(".claude/projects/p/sx.jsonl"), lines).unwrap();
    cr(&h, &["import", "--profile", "claude-code"], None);
    cr(&h, &["import", "--profile", "claude-code"], None);
    let (_, d) = cr(&h, &["day", &day, "--json"], None);
    let v: serde_json::Value = serde_json::from_str(&d).unwrap();
    assert_eq!(v["totals"]["prompts"], 2, "hook copy merged with first transcript prompt; later identical prompt kept: {d}");
}

#[test]
fn doctor_flags_wrong_mapping_and_accepts_good_payloads() {
    let h = home("h7");
    cr(&h, &["hook", "--profile", "claude-code", "PreToolUse"], Some(r#"{"session_id":"s","tool_name":"Bash","tool_use_id":"t9","tool_input":{}}"#));
    let (_, ok) = cr(&h, &["doctor", "--json"], None);
    assert!(ok.contains("\"status\": \"ok\""), "{ok}");
    // a payload whose keys do not match the profile: session/tool/id all missing
    cr(&h, &["hook", "--profile", "claude-code", "PreToolUse"], Some(r#"{"sessionId":"s","toolName":"Bash","toolUseId":"t10"}"#));
    let (_, bad) = cr(&h, &["doctor", "--json"], None);
    assert!(bad.contains("mapping suspect") && bad.contains("empty payload.session") && bad.contains("empty payload.tool:") && bad.contains("empty payload.tool_id"), "{bad}");
    assert!(bad.contains("toolUseId"), "seen keys listed so the profile can be fixed: {bad}");
}

#[test]
fn prune_is_dry_by_default_and_calendar_marks_removed_days() {
    let h = home("h8");
    let rec = |uuid: &str, when: &str| format!(r#"{{"type":"user","uuid":"{uuid}","sessionId":"sp","timestamp":"{when}","message":{{"role":"user","content":[{{"type":"text","text":"hello {uuid}"}}]}}}}"#);
    fs::write(h.join(".claude/projects/p/sp.jsonl"), [rec("a", "2026-01-10T12:00:00.000Z"), rec("b", "2026-06-10T12:00:00.000Z")].join("\n")).unwrap();
    cr(&h, &["import", "--profile", "claude-code"], None);
    let (_, dry) = cr(&h, &["prune", "--older-than-days", "100000", "--json"], None);
    assert!(dry.contains("\"events\": 0"), "nothing is that old: {dry}");
    let (_, dry) = cr(&h, &["prune", "--older-than-days", "1", "--json"], None);
    assert!(dry.contains("\"applied\": false") && dry.contains("\"events\": 2"), "{dry}");
    assert!(cr(&h, &["calendar", "--json"], None).1.contains("2026-01-10"), "dry run deleted nothing");
    let (_, done) = cr(&h, &["prune", "--older-than-days", "1", "--apply", "--json"], None);
    assert!(done.contains("\"applied\": true"), "{done}");
    let (_, cal) = cr(&h, &["calendar", "--json"], None);
    let v: serde_json::Value = serde_json::from_str(&cal).unwrap();
    assert_eq!(v["items"].as_array().unwrap().len(), 0, "{cal}");
    assert_eq!(v["removed_days"].as_array().unwrap().len(), 2, "removed days remembered, not shown as empty: {cal}");
}

// ---------- real captured payloads (tests/fixtures/hooks, sanitized) ----------

fn fx(name: &str) -> String {
    fs::read_to_string(Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/hooks").join(format!("{name}.json"))).unwrap()
}

fn fxv(name: &str) -> serde_json::Value {
    serde_json::from_str(&fx(name)).unwrap()
}

fn hk(h: &Path, event: &str, payload: &str) {
    assert_eq!(cr(h, &["hook", "--profile", "claude-code", event], Some(payload)).0, 0);
}

fn today() -> String {
    chrono::Local::now().format("%Y-%m-%d").to_string()
}

fn items(h: &Path, args: &[&str]) -> Vec<serde_json::Value> {
    let mut a = args.to_vec();
    a.push("--json");
    let v: serde_json::Value = serde_json::from_str(&cr(h, &a, None).1).unwrap();
    v["items"].as_array().cloned().unwrap_or_default()
}

#[test]
fn real_agent_payloads_tell_the_whole_story() {
    let h = home("r1");
    hk(&h, "SessionStart", &fx("session_start"));
    hk(&h, "UserPromptSubmit", &fx("prompt_user"));
    hk(&h, "PreToolUse", &fx("pre_bash"));
    assert_eq!(items(&h, &["running"]).len(), 1, "started but not finished");
    hk(&h, "PostToolUse", &fx("post_bash"));
    hk(&h, "PreToolUse", &fx("pre_bash_failing"));
    hk(&h, "PostToolUseFailure", &fx("post_failure"));
    hk(&h, "UserPromptSubmit", &fx("prompt_task_notification"));
    hk(&h, "PreToolUse", &fx("pre_subagent_bash"));
    hk(&h, "PostToolUse", &fx("post_subagent_bash"));
    hk(&h, "SubagentStart", &fx("subagent_start"));
    hk(&h, "SubagentStop", &fx("subagent_stop"));
    hk(&h, "Stop", &fx("stop"));
    hk(&h, "SessionEnd", &fx("session_end"));

    let d = today();
    assert!(items(&h, &["running"]).is_empty(), "nothing may be left running");
    let tools = items(&h, &["events", &d, "--kind", "tool_call"]);
    assert_eq!(tools.len(), 3, "{tools:?}");
    let by_input = |needle: &str| tools.iter().find(|t| t["input"].as_str().unwrap_or("").contains(needle)).unwrap_or_else(|| panic!("no tool with {needle}: {tools:?}")).clone();

    let ok = by_input("echo livehook-ok");
    assert_eq!(ok["ok"], 1);
    assert_eq!(ok["ms"], fxv("post_bash")["duration_ms"], "the agent's own duration is used");
    assert_eq!(ok["actor"], "agent");

    let failed = by_input("no_such_file_here");
    assert_eq!(failed["ok"], 0, "PostToolUseFailure must record an error, not leave the call running");
    assert!(failed["output"].as_str().unwrap().contains("No such file or directory"), "{failed}");
    assert_eq!(failed["ms"], fxv("post_failure")["duration_ms"]);

    let sub = by_input("echo sub-ok");
    assert_eq!(sub["actor"], format!("subagent:{}", fxv("pre_subagent_bash")["agent_id"].as_str().unwrap()));

    let prompts = items(&h, &["events", &d, "--kind", "prompt"]);
    assert_eq!(prompts.len(), 1, "only the typed prompt counts as a user prompt: {prompts:?}");
    let sys = items(&h, &["events", &d, "--kind", "system_notice"]);
    assert_eq!(sys.len(), 1);
    assert_eq!(sys[0]["actor"], "system");

    let ends = items(&h, &["events", &d, "--kind", "agent_end"]);
    assert!(ends[0]["output"].as_str().unwrap().starts_with("The command"), "subagent's final message kept: {ends:?}");

    let (_, doc) = cr(&h, &["doctor", "--json"], None);
    assert!(doc.contains("\"status\": \"ok\""), "{doc}");
    let (_, sum) = cr(&h, &["day", &d, "--json"], None);
    let v: serde_json::Value = serde_json::from_str(&sum).unwrap();
    assert_eq!(v["totals"]["abandoned"], 0, "{sum}");
    assert_eq!(v["totals"]["errors"], 1, "{sum}");
}

#[test]
fn blocked_tool_is_closed_at_turn_end_and_never_stays_running() {
    let h = home("r2");
    hk(&h, "PreToolUse", &fx("pre_bash"));
    assert_eq!(items(&h, &["running"]).len(), 1);
    hk(&h, "Stop", &fx("stop")); // same session id as pre_bash
    assert!(items(&h, &["running"]).is_empty(), "a call that never reports back must not stay running");
    let t = &items(&h, &["events", &today(), "--kind", "tool_call"])[0];
    assert!(t["ok"].is_null() && t["abandoned"] == 1, "{t}");
    assert!(t["output"].as_str().unwrap().contains("no result received"), "{t}");
    let (_, sum) = cr(&h, &["day", &today(), "--json"], None);
    assert!(sum.contains("\"abandoned\": 1"), "{sum}");
}

#[test]
fn turn_end_only_closes_the_main_agent_and_subagent_end_closes_its_own() {
    let h = home("r3");
    let mut main_pre = fxv("pre_subagent_bash");
    main_pre.as_object_mut().unwrap().remove("agent_id");
    main_pre.as_object_mut().unwrap().remove("agent_type");
    main_pre["tool_use_id"] = "main-call-1".into();
    hk(&h, "PreToolUse", &main_pre.to_string());
    hk(&h, "PreToolUse", &fx("pre_subagent_bash")); // same session, owned by the subagent
    assert_eq!(items(&h, &["running"]).len(), 2);
    let mut stop = fxv("stop");
    stop["session_id"] = fxv("pre_subagent_bash")["session_id"].clone();
    hk(&h, "Stop", &stop.to_string());
    let left = items(&h, &["running"]);
    assert_eq!(left.len(), 1, "main agent's call closed, subagent's still in flight: {left:?}");
    assert!(left[0]["actor"].as_str().unwrap().starts_with("subagent:"));
    hk(&h, "SubagentStop", &fx("subagent_stop"));
    assert!(items(&h, &["running"]).is_empty());
}

#[test]
fn running_calls_become_stale_after_the_threshold() {
    let h = home("r4");
    hk(&h, "PreToolUse", &fx("pre_bash"));
    std::thread::sleep(std::time::Duration::from_millis(40));
    assert_eq!(items(&h, &["running"])[0]["state"], "running");
    assert_eq!(items(&h, &["running", "--stale-secs", "0"])[0]["state"], "stale");
}

#[test]
fn nested_subagent_transcripts_are_imported_with_their_agent_id() {
    let h = home("r5");
    let sub = h.join(".claude/projects/p/sess1/subagents");
    fs::create_dir_all(sub.join("workflows/wf_1")).unwrap();
    let rec = |ty: &str, uuid: &str, when: &str, content: &str| format!(
        r#"{{"type":"{ty}","uuid":"{uuid}","sessionId":"sess1","agentId":"ab12","isSidechain":true,"timestamp":"{when}","message":{{"id":"m-{uuid}","role":"{ty}","content":{content}}}}}"#);
    let lines = [
        rec("user", "s1", "2026-12-01T10:00:00.000Z", r#"[{"type":"text","text":"Task: list the files"}]"#),
        rec("assistant", "s2", "2026-12-01T10:00:01.000Z", r#"[{"type":"tool_use","id":"tu-sub","name":"Bash","input":{"command":"ls"}}]"#),
        rec("user", "s3", "2026-12-01T10:00:02.000Z", r#"[{"type":"tool_result","tool_use_id":"tu-sub","content":"a.txt"}]"#),
    ].join("\n");
    fs::write(sub.join("agent-ab12.jsonl"), &lines).unwrap();
    fs::write(sub.join("workflows/wf_1/agent-cd34.jsonl"), lines.replace("ab12", "cd34").replace("tu-sub", "tu-wf").replace("\"s1\"", "\"w1\"").replace("\"s2\"", "\"w2\"").replace("\"s3\"", "\"w3\"").replace("m-s", "m-w")).unwrap();
    fs::write(sub.join("workflows/wf_1/journal.jsonl"), r#"{"type":"user","uuid":"j1","sessionId":"sess1","timestamp":"2026-12-01T10:00:00.000Z","message":{"content":"journal must be ignored"}}"#).unwrap();
    cr(&h, &["import", "--profile", "claude-code"], None);
    let tools = items(&h, &["events", "2026-12-01", "--kind", "tool_call"]);
    let actors: Vec<&str> = tools.iter().map(|t| t["actor"].as_str().unwrap()).collect();
    assert!(actors.contains(&"subagent:ab12") && actors.contains(&"subagent:cd34"), "{actors:?}");
    assert!(tools.iter().all(|t| t["ms"] == 1000 && t["output"] == "a.txt"), "{tools:?}");
    let tasks = items(&h, &["events", "2026-12-01", "--kind", "task_input"]);
    assert_eq!(tasks.len(), 2, "the task handed to a subagent is not a user prompt: {tasks:?}");
    assert!(items(&h, &["events", "2026-12-01", "--kind", "prompt"]).is_empty());
    let all = cr(&h, &["events", "2026-12-01"], None).1;
    assert!(!all.contains("journal must be ignored"), "workflow journals are a different format and are skipped");
}

#[test]
fn api_day_events_page_filter_and_hours() {
    use std::io::{Read, Write};
    use std::net::TcpStream;
    let h = home("h9");
    for i in 1..=7 {
        let text = if i == 7 { "long ".repeat(200) } else { format!("question number {i}") };
        let p = format!(r#"{{"session_id":"s{}","prompt":"{text}"}}"#, i % 2);
        cr(&h, &["hook", "--profile", "claude-code", "UserPromptSubmit"], Some(&p));
    }
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let root = proj("api2", &[("a.py", "def f():\n    pass\n")]);
    let port = 19000 + (std::process::id() % 1000) as u16;
    let mut child = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", &h)
        .args(["--root", root.to_str().unwrap(), "--events-db", h.join("ev.db").to_str().unwrap(), "serve", "--port", &port.to_string()])
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().unwrap();
    let tokfile = h.join(".transcendence/token");
    for _ in 0..50 { if tokfile.exists() && TcpStream::connect(("127.0.0.1", port)).is_ok() { break; } std::thread::sleep(std::time::Duration::from_millis(100)); }
    let token = fs::read_to_string(&tokfile).unwrap();
    let get = |path: &str| -> serde_json::Value {
        let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
        write!(s, "GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nAuthorization: Bearer {}\r\nConnection: close\r\n\r\n", token.trim()).unwrap();
        let mut o = String::new();
        s.read_to_string(&mut o).unwrap();
        serde_json::from_str(o.split("\r\n\r\n").nth(1).unwrap_or("").trim()).unwrap_or(serde_json::Value::Null)
    };
    let exact = get(&format!("/api/day/{day}/events?limit=7"));
    let p1 = get(&format!("/api/day/{day}/events?limit=3"));
    let p2 = get(&format!("/api/day/{day}/events?limit=3&after_ts={}&after_id={}", p1["next"]["ts_ms"], p1["next"]["id"]));
    let p3 = get(&format!("/api/day/{day}/events?limit=3&after_ts={}&after_id={}", p2["next"]["ts_ms"], p2["next"]["id"]));
    let d1 = get(&format!("/api/day/{day}/events?limit=3&order=desc"));
    let d2 = get(&format!("/api/day/{day}/events?limit=3&order=desc&after_ts={}&after_id={}", d1["next"]["ts_ms"], d1["next"]["id"]));
    let d3 = get(&format!("/api/day/{day}/events?limit=3&order=desc&after_ts={}&after_id={}", d2["next"]["ts_ms"], d2["next"]["id"]));
    let sess = get(&format!("/api/day/{day}/events?session=s1"));
    let none = get(&format!("/api/day/{day}/events?actor=subagent"));
    let hours = get(&format!("/api/day/{day}/hours"));
    let long_id = exact["items"].as_array().unwrap().iter().find(|e| e["input_len"] == 1000).expect("long prompt listed")["id"].as_i64().unwrap();
    let full = get(&format!("/api/event/{long_id}"));
    let missing = get("/api/event/999999");
    let _ = child.kill();
    assert_eq!(exact["items"].as_array().unwrap().iter().find(|e| e["id"] == long_id).unwrap()["input"].as_str().unwrap().len(), 300, "list is truncated");
    assert_eq!(full["input"].as_str().unwrap().len(), 1000, "detail is complete");
    assert!(full["meta"].is_object() || full["meta"].is_null());
    assert!(missing["error"].is_string(), "unknown id is an error: {missing}");
    assert!(exact["next"].is_null(), "a full last page has no cursor");
    assert_eq!(exact["items"].as_array().unwrap().len(), 7);
    assert_eq!(p1["total"], 7);
    assert_eq!(p1["items"].as_array().unwrap().len(), 3);
    assert_eq!(p2["items"].as_array().unwrap().len(), 3);
    assert_eq!(p3["items"].as_array().unwrap().len(), 1);
    assert!(p3["next"].is_null(), "last page has no cursor");
    let ids: Vec<i64> = [&p1, &p2, &p3].iter().flat_map(|p| p["items"].as_array().unwrap().iter().map(|e| e["id"].as_i64().unwrap())).collect();
    assert_eq!(ids.len(), 7);
    assert_eq!(ids.iter().collect::<std::collections::BTreeSet<_>>().len(), 7, "no repeats across pages: {ids:?}");
    assert!(ids.windows(2).all(|w| w[0] < w[1]), "stable order");
    // Newest first: the same seven events, latest first, no repeats, and the cursor walks backwards.
    let dids: Vec<i64> = [&d1, &d2, &d3].iter().flat_map(|p| p["items"].as_array().unwrap().iter().map(|e| e["id"].as_i64().unwrap())).collect();
    assert_eq!(dids.len(), 7, "{dids:?}");
    assert!(dids.windows(2).all(|w| w[0] > w[1]), "latest first across pages: {dids:?}");
    let mut asc = dids.clone();
    asc.reverse();
    assert_eq!(asc, ids, "same events as the oldest-first walk");
    assert_eq!(d1["items"].as_array().unwrap().len(), 3);
    assert!(d3["next"].is_null(), "last page has no cursor");
    assert_eq!(sess["total"], 4);
    assert_eq!(none["total"], 0);
    let hs = hours["items"].as_array().unwrap();
    assert_eq!(hs.len(), 24);
    assert_eq!(hs.iter().map(|x| x["events"].as_i64().unwrap()).sum::<i64>(), 7);
}

#[test]
fn agent_tree_groups_by_session_and_marks_what_is_inferred() {
    use std::io::{Read, Write};
    use std::net::TcpStream;
    let h = home("h10");
    let nap = || std::thread::sleep(std::time::Duration::from_millis(15));
    let s = "tree-s1";
    let pl = |extra: &str| format!(r#"{{"session_id":"{s}","cwd":"/w/proj"{extra}}}"#);
    hk(&h, "UserPromptSubmit", &pl(r#","prompt":"review the diff""#));
    hk(&h, "PreToolUse", &pl(r#","tool_name":"Agent","tool_input":{"d":"one"},"tool_use_id":"main-task-1""#));
    nap();
    hk(&h, "SubagentStart", &pl(r#","agent_id":"A1","agent_type":"reviewer""#));
    hk(&h, "PreToolUse", &pl(r#","agent_id":"A1","tool_name":"Bash","tool_input":{"command":"ls"},"tool_use_id":"sub-1""#));
    hk(&h, "PostToolUse", &pl(r#","agent_id":"A1","tool_name":"Bash","tool_input":{"command":"ls"},"tool_use_id":"sub-1","tool_response":{"stdout":"x"}"#));
    nap();
    hk(&h, "SubagentStop", &pl(r#","agent_id":"A1","agent_type":"reviewer","last_assistant_message":"done""#));
    nap();
    hk(&h, "PostToolUse", &pl(r#","tool_name":"Agent","tool_input":{"d":"one"},"tool_use_id":"main-task-1","tool_response":{"ok":1}"#));
    nap();
    hk(&h, "PreToolUse", &pl(r#","tool_name":"Agent","tool_input":{"d":"two"},"tool_use_id":"main-task-2""#));
    nap();
    hk(&h, "SubagentStart", &pl(r#","agent_id":"A2","agent_type":"tester""#));
    hk(&h, "PreToolUse", &pl(r#","agent_id":"A2","tool_name":"Bash","tool_input":{"command":"make"},"tool_use_id":"sub-2""#));
    hk(&h, "UserPromptSubmit", r#"{"session_id":"tree-s2","cwd":"/w/other","prompt":"other session"}"#);
    hk(&h, "PreToolUse", r#"{"session_id":"tree-s2","cwd":"/w/other","tool_name":"Read","tool_input":{"f":"a"},"tool_use_id":"s2-1"}"#);

    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let root = proj("api3", &[("a.py", "def f():\n    pass\n")]);
    let port = 20000 + (std::process::id() % 1000) as u16;
    let mut child = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", &h)
        .args(["--root", root.to_str().unwrap(), "--events-db", h.join("ev.db").to_str().unwrap(), "serve", "--port", &port.to_string()])
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().unwrap();
    let tokfile = h.join(".transcendence/token");
    for _ in 0..50 { if tokfile.exists() && TcpStream::connect(("127.0.0.1", port)).is_ok() { break; } std::thread::sleep(std::time::Duration::from_millis(100)); }
    let token = fs::read_to_string(&tokfile).unwrap();
    let mut sck = TcpStream::connect(("127.0.0.1", port)).unwrap();
    write!(sck, "GET /api/day/{day}/tree HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nAuthorization: Bearer {}\r\nConnection: close\r\n\r\n", token.trim()).unwrap();
    let mut o = String::new();
    sck.read_to_string(&mut o).unwrap();
    let _ = child.kill();
    let t: serde_json::Value = serde_json::from_str(o.split("\r\n\r\n").nth(1).unwrap().trim()).unwrap();
    let sessions = t["sessions"].as_array().unwrap();
    assert_eq!(sessions.len(), 2, "{t}");
    let s1 = sessions.iter().find(|x| x["session"] == s).unwrap();
    assert_eq!(s1["prompts"], 1);
    let ag = s1["agents"].as_array().unwrap();
    assert_eq!(ag.len(), 3, "main + two subagents: {s1}");
    let find = |id: &str| ag.iter().find(|a| a["agent_id"] == id).unwrap_or_else(|| panic!("no {id}: {s1}")).clone();
    let main = ag.iter().find(|a| a["role"] == "main").unwrap();
    assert!(main["parent"].is_null() && main["spawned_by"].is_null());
    let (a1, a2) = (find("A1"), find("A2"));
    assert_eq!(a1["agent_type"], "reviewer");
    assert_eq!(a1["status"], "finished");
    assert_eq!(a1["parent"], "agent");
    assert_eq!(a1["tool_calls"], 1);
    assert_eq!(a1["spawned_by"]["link"], "inferred", "{a1}");
    assert_eq!(a2["agent_type"], "tester");
    assert_eq!(a2["status"], "running", "its call never reported back and no stop was seen: {a2}");
    assert_eq!(a2["spawned_by"]["link"], "inferred", "{a2}");
    assert_ne!(a1["spawned_by"]["id"], a2["spawned_by"]["id"], "each spawn call is claimed once");
    let s2 = sessions.iter().find(|x| x["session"] == "tree-s2").unwrap();
    assert_eq!(s2["agents"].as_array().unwrap().len(), 1, "no subagents invented for a plain session");
}

/// Start the core on `h`, fetch each path once, stop it.
fn serve_fetch(h: &Path, port: u16, paths: &[String]) -> Vec<serde_json::Value> {
    let root = proj(&format!("srv{port}"), &[("a.py", "def f():\n    pass\n")]);
    serve_fetch_in(h, port, &root, paths)
}

fn serve_fetch_in(h: &Path, port: u16, root: &Path, paths: &[String]) -> Vec<serde_json::Value> {
    use std::io::{Read, Write};
    use std::net::TcpStream;
    let mut child = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", h).env("GIT_CEILING_DIRECTORIES", env!("CARGO_TARGET_TMPDIR"))
        .args(["--root", root.to_str().unwrap(), "--events-db", h.join("ev.db").to_str().unwrap(), "serve", "--port", &port.to_string()])
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().unwrap();
    let tokfile = h.join(".transcendence/token");
    for _ in 0..50 { if tokfile.exists() && TcpStream::connect(("127.0.0.1", port)).is_ok() { break; } std::thread::sleep(std::time::Duration::from_millis(100)); }
    let token = fs::read_to_string(&tokfile).unwrap();
    let out = paths.iter().map(|p| {
        let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
        write!(s, "GET {p} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nAuthorization: Bearer {}\r\nConnection: close\r\n\r\n", token.trim()).unwrap();
        let mut o = String::new();
        s.read_to_string(&mut o).unwrap();
        serde_json::from_str(o.split("\r\n\r\n").nth(1).unwrap_or("").trim()).unwrap_or(serde_json::Value::Null)
    }).collect();
    let _ = child.kill();
    out
}

#[test]
fn requests_group_a_prompt_with_everything_it_set_off() {
    let h = home("h11");
    let recs = [
        r#"{"type":"user","uuid":"u1","sessionId":"s9","timestamp":"2026-12-01T10:00:00.000Z","cwd":"/p","isSidechain":false,"message":{"role":"user","content":[{"type":"text","text":"first question"}]}}"#,
        r#"{"type":"assistant","uuid":"a1","sessionId":"s9","timestamp":"2026-12-01T10:00:01.000Z","isSidechain":false,"message":{"id":"m1","model":"model-x","usage":{"input_tokens":10,"output_tokens":20},"content":[{"type":"thinking","thinking":"I will read it","signature":"x"},{"type":"tool_use","id":"tu1","name":"Read","input":{"file_path":"/a"}}]}}"#,
        r#"{"type":"user","uuid":"u2","sessionId":"s9","timestamp":"2026-12-01T10:00:03.000Z","isSidechain":false,"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu1","content":"file body","is_error":false}]}}"#,
        r#"{"type":"assistant","uuid":"a2","sessionId":"s9","timestamp":"2026-12-01T10:00:04.000Z","isSidechain":false,"message":{"id":"m2","model":"model-x","usage":{"input_tokens":5,"output_tokens":6},"content":[{"type":"text","text":"answer one"}]}}"#,
        r#"{"type":"assistant","uuid":"a3","sessionId":"s9","timestamp":"2026-12-01T10:00:05.000Z","isSidechain":true,"message":{"id":"m3","usage":{"input_tokens":1,"output_tokens":2},"content":[{"type":"text","text":"sub says hi"}]}}"#,
        r#"{"type":"user","uuid":"u3","sessionId":"s8","timestamp":"2026-12-01T10:00:30.000Z","cwd":"/q","isSidechain":false,"message":{"role":"user","content":[{"type":"text","text":"other session"}]}}"#,
        r#"{"type":"user","uuid":"u4","sessionId":"s9","timestamp":"2026-12-01T10:01:00.000Z","cwd":"/p","isSidechain":false,"message":{"role":"user","content":[{"type":"text","text":"second question"}]}}"#,
        r#"{"type":"assistant","uuid":"a4","sessionId":"s9","timestamp":"2026-12-01T10:01:02.000Z","isSidechain":false,"message":{"id":"m4","model":"model-x","usage":{"input_tokens":3,"output_tokens":4},"content":[{"type":"text","text":"answer two"}]}}"#,
    ].join("\n");
    fs::write(h.join(".claude/projects/p/s9.jsonl"), recs).unwrap();
    cr(&h, &["import", "--profile", "claude-code"], None);
    let port = 21000 + (std::process::id() % 1000) as u16;
    let list = serve_fetch(&h, port, &["/api/day/2026-12-01/requests".to_string()]).remove(0);
    let items = list["items"].as_array().unwrap();
    assert_eq!(items.len(), 3, "{list}");
    let by = |p: &str| items.iter().find(|r| r["prompt"] == p).unwrap_or_else(|| panic!("no {p}: {list}")).clone();
    let (first, other, second) = (by("first question"), by("other session"), by("second question"));
    assert_eq!(first["events"], 5, "prompt, thinking, tool call, reply, subagent text: {first}");
    assert_eq!(first["tool_calls"], 1);
    assert_eq!(first["thinking"], 1);
    assert_eq!(first["subagents"], 1);
    assert_eq!(first["reply"], "answer one", "the main agent's last reply, not the subagent's");
    assert_eq!(first["model"], "model-x");
    assert_eq!(first["end_ms"].as_i64().unwrap() - first["ts_ms"].as_i64().unwrap(), 5000);
    assert_eq!(first["tokens_in"], 16);
    assert_eq!(second["events"], 2, "the second prompt starts a new request: {second}");
    assert_eq!(second["reply"], "answer two");
    assert_eq!(other["events"], 1, "another session never leaks in: {other}");
    assert!(other["reply"].is_null());

    let id = first["id"].as_i64().unwrap();
    let paths = [format!("/api/request/{id}"), "/api/request/999999".to_string(), format!("/api/request/{}", items.iter().map(|r| r["id"].as_i64().unwrap()).max().unwrap() + 1)];
    let got = serve_fetch(&h, port + 1, &paths);
    let kinds: Vec<&str> = got[0]["items"].as_array().unwrap().iter().map(|e| e["kind"].as_str().unwrap()).collect();
    assert_eq!(kinds, ["prompt", "thinking", "tool_call", "assistant_text", "assistant_text"], "{}", got[0]);
    assert_eq!(got[0]["request"]["id"], id);
    assert_eq!(got[0]["truncated"], false);
    assert!(got[1]["error"].is_string() && got[2]["error"].is_string(), "unknown id is an error: {:?}", got);
}

#[test]
fn ledger_adds_up_what_was_recorded_and_fills_empty_days() {
    let h = home("h12");
    let recs = [
        r#"{"type":"user","uuid":"u1","sessionId":"s9","timestamp":"2026-12-01T10:00:00.000Z","cwd":"/p","isSidechain":false,"message":{"role":"user","content":[{"type":"text","text":"q"}]}}"#,
        r#"{"type":"assistant","uuid":"a1","sessionId":"s9","timestamp":"2026-12-01T10:00:01.000Z","isSidechain":false,"message":{"id":"m1","model":"model-x","usage":{"input_tokens":10,"output_tokens":20,"cache_read_input_tokens":100},"content":[{"type":"text","text":"a"}]}}"#,
        r#"{"type":"assistant","uuid":"a3","sessionId":"s9","timestamp":"2026-12-01T10:00:05.000Z","isSidechain":true,"message":{"id":"m3","usage":{"input_tokens":1,"output_tokens":2},"content":[{"type":"text","text":"sub"}]}}"#,
        r#"{"type":"assistant","uuid":"a4","sessionId":"s8","timestamp":"2026-12-03T10:01:02.000Z","isSidechain":false,"message":{"id":"m4","model":"model-y","usage":{"input_tokens":3,"output_tokens":4},"content":[{"type":"text","text":"b"}]}}"#,
    ].join("\n");
    fs::write(h.join(".claude/projects/p/s9.jsonl"), recs).unwrap();
    cr(&h, &["import", "--profile", "claude-code"], None);
    let port = 22000 + (std::process::id() % 1000) as u16;
    let got = serve_fetch(&h, port, &["/api/ledger?to=2026-12-03&days=3".to_string(), "/api/ledger?to=nope".to_string(), "/api/ledger?to=2026-12-03&days=999".to_string()]);
    let l = &got[0];
    assert_eq!((l["from"].as_str(), l["to"].as_str(), l["days"].as_i64()), (Some("2026-12-01"), Some("2026-12-03"), Some(3)), "{l}");
    assert_eq!(l["totals"]["tokens_in"], 14, "{l}");
    assert_eq!(l["totals"]["tokens_out"], 26);
    assert_eq!(l["totals"]["tokens_cache"], 100);
    let d: Vec<(String, i64)> = l["by_day"].as_array().unwrap().iter().map(|x| (x["day"].as_str().unwrap().to_string(), x["tokens_in"].as_i64().unwrap())).collect();
    assert_eq!(d, [("2026-12-01".into(), 11), ("2026-12-02".into(), 0), ("2026-12-03".into(), 3)], "empty days are present with zeros");
    let m: Vec<&str> = l["by_model"].as_array().unwrap().iter().map(|x| x["model"].as_str().unwrap()).collect();
    assert!(m.contains(&"model-x") && m.contains(&"model-y"), "{l}");
    let roles: Vec<&str> = l["by_role"].as_array().unwrap().iter().map(|x| x["role"].as_str().unwrap()).collect();
    assert!(roles.contains(&"agent") && roles.contains(&"subagent"), "{l}");
    assert_eq!(l["by_session"][0]["session"], "s9", "biggest session first: {l}");
    assert!(got[1]["error"].is_string(), "bad day is an error: {}", got[1]);
    assert_eq!(got[2]["days"], 90, "days is capped");
    assert_eq!(l["totals"]["with_tokens"], 3, "events that carry a count, not every event: {l}");
    assert_eq!(l["totals"]["events"], 4);
}

#[test]
fn rules_report_violations_say_why_a_rule_cannot_run_and_block_on_errors() {
    let h = home("h13");
    let root = proj("rules1", &[
        ("ui/screen.py", "import data.db\nimport os\n\ndef Render():\n    pass\n\nclass bad_name:\n    pass\n"),
        ("data/db.py", "def q():\n    pass\n"),
        ("big.py", &"x = 1\n".repeat(30)),
        (".transcendence/rules.toml", r#"
[[rule]]
id = "ui-not-data"
kind = "forbidden_import"
path = "ui/**"
import = "\\bdata\\b"
message = "UI must go through a repository"

[[rule]]
id = "class-names"
kind = "naming"
symbol_kind = "class"
pattern = "^[A-Z]"
severity = "warn"

[[rule]]
id = "small-files"
kind = "max_lines"
max = 20

[[rule]]
id = "broken-regex"
kind = "forbidden_import"
import = "("

[[rule]]
id = "mystery"
kind = "telepathy"

[[rule]]
id = "small-files"
kind = "max_lines"
max = 5
"#),
    ]);
    run(&root, &["analyze"]);
    let out = Command::new(env!("CARGO_BIN_EXE_transcendence")).arg("--root").arg(&root).args(["--json", "check"]).output().unwrap();
    assert_eq!(out.status.code(), Some(1), "error-level violations block");
    let v: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap();
    let by = |id: &str, n: usize| v["rules"].as_array().unwrap().iter().filter(|r| r["id"] == id).nth(n).unwrap_or_else(|| panic!("no rule {id}: {v}")).clone();
    assert_eq!(by("ui-not-data", 0)["violations"], 1, "{v}");
    assert_eq!(by("class-names", 0)["violations"], 1, "bad_name is not capitalised");
    assert_eq!(by("small-files", 0)["violations"], 1, "only big.py exceeds 20 lines");
    assert!(by("broken-regex", 0)["error"].as_str().unwrap().contains("regex"), "a bad rule says why it cannot run: {v}");
    assert!(by("mystery", 0)["error"].as_str().unwrap().contains("unknown rule kind"));
    assert!(by("small-files", 1)["error"].as_str().unwrap().contains("duplicate"));
    assert_eq!(v["errors"], 2, "ui-not-data + small-files");
    assert_eq!(v["warnings"], 1);
    assert_eq!(v["broken_rules"], 3);
    let hit = v["violations"].as_array().unwrap().iter().find(|x| x["rule"] == "class-names").unwrap();
    assert_eq!((hit["file"].as_str(), hit["line"].as_i64()), (Some("ui/screen.py"), Some(7)), "{hit}");

    let port = 23000 + (std::process::id() % 1000) as u16;
    let got = serve_fetch_in(&h, port, &root, &["/api/rules".to_string()]);
    assert_eq!(got[0]["violations"].as_array().unwrap().len(), 3, "{}", got[0]);

    // No policy file: configured=false, exit 0. A file that is not TOML: an error, and it blocks.
    let bare = proj("rules2", &[("a.py", "def f():\n    pass\n")]);
    run(&bare, &["analyze"]);
    let o = Command::new(env!("CARGO_BIN_EXE_transcendence")).arg("--root").arg(&bare).args(["--json", "check"]).output().unwrap();
    assert_eq!(o.status.code(), Some(0));
    assert_eq!(serde_json::from_slice::<serde_json::Value>(&o.stdout).unwrap()["configured"], false);
    fs::create_dir_all(bare.join(".transcendence")).unwrap();
    fs::write(bare.join(".transcendence/rules.toml"), "[[rule\nid=").unwrap();
    let o = Command::new(env!("CARGO_BIN_EXE_transcendence")).arg("--root").arg(&bare).args(["--json", "check"]).output().unwrap();
    assert_eq!(o.status.code(), Some(1));
    assert!(serde_json::from_slice::<serde_json::Value>(&o.stdout).unwrap()["error"].as_str().unwrap().contains("not valid"));
}

#[test]
fn git_hook_blocks_a_commit_that_breaks_an_error_rule_and_never_touches_a_foreign_hook() {
    let root = proj("gh1", &[
        ("a.py", "x = 1\ny = 2\nz = 3\n"),
        (".transcendence/rules.toml", "[[rule]]\nid = \"tiny\"\nkind = \"max_lines\"\nmax = 2\n"),
    ]);
    let git = |args: &[&str]| {
        let o = Command::new("git").arg("-C").arg(&root).args(["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"]).args(args).output().unwrap();
        (o.status.code(), String::from_utf8_lossy(&o.stderr).to_string() + &String::from_utf8_lossy(&o.stdout))
    };
    assert_eq!(git(&["init", "-q"]).0, Some(0));
    let hook = root.join(".git/hooks/pre-commit");

    let dry = run(&root, &["git-hook"]);
    assert!(dry.contains("DRY RUN") && !hook.exists(), "a dry run writes nothing: {dry}");
    assert!(run(&root, &["git-hook", "--apply"]).contains("APPLIED"));
    assert!(hook.exists());

    git(&["add", "-A"]);
    let (code, msg) = git(&["commit", "-q", "-m", "first"]);
    assert_ne!(code, Some(0), "the commit is blocked: {msg}");
    assert!(msg.contains("blocked") && msg.contains("tiny"), "it says why: {msg}");

    fs::write(root.join("a.py"), "x = 1\n").unwrap();
    git(&["add", "-A"]);
    let (code, msg) = git(&["commit", "-q", "-m", "second"]);
    assert_eq!(code, Some(0), "a clean change commits: {msg}");

    // Re-install refreshes our own hook; a foreign hook is refused and kept byte for byte.
    assert!(run(&root, &["git-hook", "--apply"]).contains("already installed"));
    assert!(run(&root, &["git-unhook"]).contains("DRY RUN") && hook.exists());
    assert!(run(&root, &["git-unhook", "--apply"]).contains("REMOVED") && !hook.exists());
    fs::write(&hook, "#!/bin/sh\necho mine\n").unwrap();
    for args in [["git-hook", "--apply"], ["git-unhook", "--apply"]] {
        let o = Command::new(env!("CARGO_BIN_EXE_transcendence")).arg("--root").arg(&root).args(args).output().unwrap();
        assert_ne!(o.status.code(), Some(0));
        assert!(String::from_utf8_lossy(&o.stderr).contains("not written by Transcendence") || String::from_utf8_lossy(&o.stderr).contains("was not written"), "{}", String::from_utf8_lossy(&o.stderr));
    }
    assert_eq!(fs::read_to_string(&hook).unwrap(), "#!/bin/sh\necho mine\n");

    // Not a git repository: says so.
    let plain = proj("gh2", &[("a.py", "x = 1\n")]);
    let o = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("GIT_CEILING_DIRECTORIES", plain.parent().unwrap()).arg("--root").arg(&plain).arg("git-hook").output().unwrap();
    assert_ne!(o.status.code(), Some(0));
    assert!(String::from_utf8_lossy(&o.stderr).contains("not inside a git repository"), "{}", String::from_utf8_lossy(&o.stderr));
}

#[test]
fn security_reports_only_what_was_recorded_and_tags_code_by_name() {
    let h = home("h14");
    let pl = |extra: &str| format!(r#"{{"session_id":"sec1","cwd":"/w/proj"{extra}}}"#);
    hk(&h, "UserPromptSubmit", &pl(r#","prompt":"use password=hunter2hunter2 for the db""#));
    hk(&h, "PreToolUse", &pl(r#","tool_name":"Read","tool_input":{"file_path":"/w/proj/.env"},"tool_use_id":"t1""#));
    hk(&h, "PostToolUse", &pl(r#","tool_name":"Read","tool_input":{"file_path":"/w/proj/.env"},"tool_use_id":"t1","tool_response":{"ok":1}"#));
    hk(&h, "PostToolUse", &pl(r#","tool_name":"Read","tool_input":{"file_path":"/etc/hosts"},"tool_use_id":"t2","tool_response":{"ok":1}"#));
    hk(&h, "PostToolUse", &pl(r#","tool_name":"Read","tool_input":{"file_path":"/w/proj/src/a.py"},"tool_use_id":"t3","tool_response":{"ok":1}"#));
    hk(&h, "PostToolUse", &pl(r#","tool_name":"Bash","tool_input":{"command":"cat ~/.ssh/id_rsa"},"tool_use_id":"t4","tool_response":{"ok":1}"#));
    hk(&h, "PreToolUse", &pl(r#","tool_name":"Bash","tool_input":{"command":"rm -rf build"},"tool_use_id":"t5""#));
    hk(&h, "SessionEnd", &pl(""));

    let root = proj("sec2", &[("a.py", "def card_number():\n    pass\n\nclass UserToken:\n    pass\n\ndef expand():\n    pass\n\ndef verifyOtpCode():\n    pass\n")]);
    run(&root, &["analyze"]);
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let port = 24000 + (std::process::id() % 1000) as u16;
    let got = serve_fetch_in(&h, port, &root, &[format!("/api/day/{day}/security"), "/api/security/code".to_string(), "/api/day/2020-01-01/security".to_string()]);
    let d = &got[0];
    assert_eq!(d["redactions"]["events"], 1, "{d}");
    assert_eq!(d["redactions"]["by_pattern"][0]["name"], "assignment-secret");
    let sens: Vec<&str> = d["sensitive_paths"]["items"].as_array().unwrap().iter().map(|x| x["pattern"].as_str().unwrap()).collect();
    assert!(sens.contains(&"env-file") && sens.contains(&"private-key-file"), "{d}");
    assert_eq!(d["sensitive_paths"]["items"].as_array().unwrap().iter().filter(|x| x["pattern"] == "env-file").count(), 1, "the Pre and the Post record of one call are one event: {d}");
    assert_eq!(d["sensitive_paths"]["count"], 2);
    let outside = d["outside_project"]["items"].as_array().unwrap();
    assert_eq!(outside.len(), 1, "only /etc/hosts leaves /w/proj: {d}");
    assert_eq!(outside[0]["path"], "/etc/hosts");
    assert_eq!(d["never_reported"]["count"], 1, "{d}");
    assert_eq!(d["never_reported"]["items"][0]["tool"], "Bash");
    assert_eq!(got[2]["events"], 0, "a day with nothing recorded reports nothing");
    assert_eq!(got[2]["redactions"]["total"], 0);

    let tags = got[1]["tags"].as_array().unwrap();
    let tag = |n: &str| tags.iter().find(|t| t["tag"] == n).unwrap().clone();
    assert_eq!(tag("card")["symbols"], 1, "card_number is tagged, `expand` is not: {}", got[1]);
    assert_eq!(tag("token")["symbols"], 2, "UserToken and verifyOtpCode");
    assert_eq!(tag("card")["trust"], "inferred");
    assert_eq!(tag("identity")["symbols"], 0);
}

#[test]
fn radar_links_files_and_marks_what_agents_touched() {
    let h = home("h15");
    let root = proj("radar1", &[
        ("a.py", "from b import helper\n\ndef run():\n    helper()\n"),
        ("b.py", "def helper():\n    pass\n"),
        ("c.py", "def lonely():\n    pass\n"),
    ]);
    run(&root, &["analyze"]);
    let rp = fs::canonicalize(&root).unwrap();
    let r = rp.to_string_lossy().to_string();
    let pl = |extra: &str| format!(r#"{{"session_id":"rd1","cwd":"{r}"{extra}}}"#);
    let call = |tool: &str, path: &str, id: &str| hk(&h, "PostToolUse", &pl(&format!(r#","tool_name":"{tool}","tool_input":{{"file_path":"{path}"}},"tool_use_id":"{id}","tool_response":{{"ok":1}}"#)));
    call("Read", &format!("{r}/a.py"), "x1");
    call("Read", &format!("{r}/a.py"), "x2");
    call("Edit", &format!("{r}/b.py"), "x3");
    call("Read", "/somewhere/else.py", "x4");
    call("Read", &format!("{r}/notes.md"), "x5");
    call("Grep", &format!("{r}/c.py"), "x6");
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let port = 25000 + (std::process::id() % 1000) as u16;
    let got = serve_fetch_in(&h, port, &root, &[format!("/api/day/{day}/radar"), "/api/day/2020-01-01/radar".to_string()]);
    let g = &got[0];
    let node = |p: &str| g["nodes"].as_array().unwrap().iter().find(|n| n["path"] == p).unwrap_or_else(|| panic!("no node {p}: {g}")).clone();
    assert_eq!((node("a.py")["reads"].as_i64(), node("a.py")["writes"].as_i64()), (Some(2), Some(0)), "{g}");
    assert_eq!((node("b.py")["reads"].as_i64(), node("b.py")["writes"].as_i64()), (Some(0), Some(1)));
    assert_eq!(node("c.py")["reads"], 0, "Grep is not a configured file tool, so c.py is not lit");
    assert_eq!(g["touched"], 2);
    assert_eq!(g["touched_outside_root"], 1, "/somewhere/else.py");
    assert_eq!(g["touched_not_indexed"], 1, "notes.md is in the project but not in the index");
    let e = g["edges"].as_array().unwrap();
    assert!(e.iter().any(|x| x["from"] == "a.py" && x["to"] == "b.py"), "a.py calls helper in b.py: {g}");
    assert_eq!(g["files_indexed"], 3);
    assert_eq!(g["truncated"], false);
    assert_eq!(got[1]["touched"], 0, "a quiet day lights nothing but the map is still there");
    assert_eq!(got[1]["nodes"].as_array().unwrap().len(), 3);
}

#[test]
fn history_snapshots_each_commit_and_flags_drift_between_them() {
    let h = home("h16");
    let root = proj("hist1", &[
        ("a/x.py", "def fa():\n    return 1\n"),
        ("b/y.py", "def fb():\n    return 2\n"),
        (".transcendence/rules.toml", "[[rule]]\nid = \"tiny\"\nkind = \"max_lines\"\nmax = 2\n"),
    ]);
    let git = |args: &[&str]| {
        let o = Command::new("git").arg("-C").arg(&root).args(["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"]).args(args).output().unwrap();
        assert!(o.status.success(), "{}", String::from_utf8_lossy(&o.stderr));
    };
    let commit = |m: &str| { git(&["add", "-A", "--", ".", ":!.transcendence"]); git(&["commit", "-q", "-m", m]); };
    git(&["init", "-q"]);
    commit("one");
    fs::write(root.join("a/x.py"), "def fa():\n    return fb()\n").unwrap();
    commit("a uses b");
    fs::write(root.join("b/y.py"), "def fb():\n    return fa()\n").unwrap();
    fs::write(root.join("b/big.py"), "x = 1\ny = 2\nz = 3\nw = 4\n").unwrap();
    commit("b uses a, and a long file");

    let out = serve_fetch_in(&h, 7931, &root, &["/api/history?limit=10".into(), "/api/history?limit=10&budget=1".into(), "/api/history?limit=10".into()]);
    let v = &out[0];
    assert_eq!(v["git"], true);
    let c = v["commits"].as_array().unwrap();
    assert_eq!(c.len(), 3);
    assert_eq!(c[0]["subject"], "b uses a, and a long file", "newest first");
    assert_eq!(c[2]["baseline"], true);
    assert!(c[2]["drift"].is_null(), "the oldest commit has nothing to compare with");
    assert_eq!(c[2]["snapshot"]["files"], 2);
    assert_eq!(c[0]["snapshot"]["files"], 3);

    // commit 2: a -> b appears; commit 3: b -> a closes a cycle and the long file breaks the (current) rule.
    let d1 = &c[1]["drift"];
    assert_eq!(d1["new_deps"][0]["from"], "a");
    assert_eq!(d1["new_deps"][0]["to"], "b");
    assert!(d1["new_cycles"].as_array().unwrap().is_empty());
    assert!(d1["alerts"].as_array().unwrap().iter().any(|a| a["kind"] == "new_dependency"), "{d1}");
    let d0 = &c[0]["drift"];
    assert_eq!(d0["new_cycles"][0], "a <-> b");
    assert_eq!(c[0]["snapshot"]["rules"]["errors"], 1);
    assert_eq!(c[1]["snapshot"]["rules"]["errors"], 0);
    let kinds: Vec<&str> = d0["alerts"].as_array().unwrap().iter().filter_map(|a| a["kind"].as_str()).collect();
    assert!(kinds.contains(&"new_cycle") && kinds.contains(&"rule_errors_up") && kinds.contains(&"new_dependency"), "{kinds:?}");
    assert_eq!(d0["files"], 1);

    // Cached: a second call, even with a budget of 1, serves everything; nothing is pending.
    assert_eq!(out[1]["pending"], 0);
    assert_eq!(out[2]["built"], 0);

    // A repository that is not a git repository says so.
    let plain = proj("hist2", &[("a.py", "x = 1\n")]);
    let o = serve_fetch_in(&h, 7932, &plain, &["/api/history".into()]);
    assert_eq!(o[0]["git"], false);

    // A project folder below the repository root cannot be exported as a tree: it says so.
    let o = serve_fetch_in(&h, 7933, &root.join("a"), &["/api/history".into()]);
    assert_eq!(o[0]["supported"], false);
    assert!(o[0]["reason"].as_str().unwrap().contains("repository root"), "{}", o[0]);
}

#[test]
fn compare_puts_two_sessions_side_by_side_and_lists_only_what_differs() {
    let h = home("h17");
    let root = proj("cmp1", &[("a.py", "x = 1\n"), ("b.py", "y = 1\n"), ("c.py", "z = 1\n")]);
    run(&root, &["analyze"]);
    let rp = fs::canonicalize(&root).unwrap();
    let r = rp.to_string_lossy().to_string();
    let pl = |s: &str, extra: &str| format!(r#"{{"session_id":"{s}","cwd":"{r}"{extra}}}"#);
    let call = |s: &str, tool: &str, path: &str, id: &str| hk(&h, "PostToolUse", &pl(s, &format!(r#","tool_name":"{tool}","tool_input":{{"file_path":"{path}"}},"tool_use_id":"{id}","tool_response":{{"ok":1}}"#)));
    hk(&h, "UserPromptSubmit", &pl("s1", r#","prompt":"fix the bug in a""#));
    call("s1", "Read", &format!("{r}/a.py"), "p1");
    call("s1", "Read", &format!("{r}/a.py"), "p2");
    call("s1", "Edit", &format!("{r}/b.py"), "p3");
    call("s1", "Bash", &format!("{r}/b.py"), "p4");
    hk(&h, "PostToolUseFailure", &pl("s1", r#","tool_name":"Bash","tool_input":{"command":"false"},"tool_use_id":"p5","error":"exit 1""#));
    hk(&h, "UserPromptSubmit", &pl("s2", r#","prompt":"look at c""#));
    call("s2", "Read", &format!("{r}/a.py"), "q1");
    call("s2", "Read", &format!("{r}/c.py"), "q2");
    call("s2", "Grep", &format!("{r}/c.py"), "q3");
    call("s2", "Read", "/elsewhere/x.py", "q4");

    let got = serve_fetch_in(&h, 7934, &root, &["/api/sessions".into(), "/api/compare?a=s1&b=s2".into(), "/api/compare?a=s1&b=nope".into(), "/api/compare?a=s1".into()]);
    let ids: Vec<&str> = got[0]["items"].as_array().unwrap().iter().filter_map(|i| i["session"].as_str()).collect();
    assert!(ids.contains(&"s1") && ids.contains(&"s2"), "{}", got[0]);
    let s1 = got[0]["items"].as_array().unwrap().iter().find(|i| i["session"] == "s1").unwrap();
    assert_eq!(s1["first_prompt"], "fix the bug in a");

    let c = &got[1];
    assert_eq!(c["a"]["found"], true);
    assert_eq!(c["a"]["prompts"], 1);
    assert_eq!(c["a"]["tool_calls"], 5);
    assert_eq!(c["b"]["tool_calls"], 4);
    assert_eq!((c["a"]["files_read"].as_i64(), c["a"]["files_changed"].as_i64()), (Some(1), Some(1)), "{c}");
    assert_eq!(c["b"]["files_read"], 2);
    assert_eq!(c["b"]["files_outside_project"], 1);
    assert!(c["a"].get("_reads").is_none(), "internal fields are not exposed");
    let tool = |n: &str| c["tools"].as_array().unwrap().iter().find(|t| t["name"] == n).unwrap_or_else(|| panic!("no {n}: {c}")).clone();
    assert_eq!((tool("Read")["a"].as_i64(), tool("Read")["b"].as_i64()), (Some(2), Some(3)));
    assert_eq!((tool("Bash")["a"].as_i64(), tool("Bash")["b"].as_i64()), (Some(2), Some(0)));
    assert_eq!(tool("Bash")["a_failed"], 1);
    assert_eq!((tool("Grep")["a"].as_i64(), tool("Grep")["b"].as_i64()), (Some(0), Some(1)), "a tool only one session used still has a row");
    // s1 touched a.py, b.py; s2 touched a.py, c.py -> shared 1, only_a [b.py], only_b [c.py]
    assert_eq!(c["files"]["shared"], 1);
    assert_eq!(c["files"]["only_a"], serde_json::json!(["b.py"]));
    assert_eq!(c["files"]["only_b"], serde_json::json!(["c.py"]));

    assert_eq!(got[2]["b"]["found"], false, "an unknown session says so");
    assert_eq!(got[2]["a"]["found"], true);
    assert!(got[3]["error"].is_string(), "{}", got[3]);
}

#[test]
fn tools_overview_counts_latency_and_servers_and_links_calls_to_their_request() {
    let h = home("h18");
    let root = proj("tools1", &[("a.py", "x = 1\n")]);
    let pl = |s: &str, extra: &str| format!(r#"{{"session_id":"{s}"{extra}}}"#);
    let ok = |s: &str, tool: &str, id: &str, ms: i64| hk(&h, "PostToolUse", &pl(s, &format!(r#","tool_name":"{tool}","tool_input":{{"file_path":"/x/{id}"}},"tool_use_id":"{id}","tool_response":{{"ok":1}},"duration_ms":{ms}"#)));
    hk(&h, "UserPromptSubmit", &pl("t1", r#","prompt":"first ask""#));
    ok("t1", "Read", "r1", 100);
    ok("t1", "Read", "r2", 300);
    hk(&h, "PostToolUseFailure", &pl("t1", r#","tool_name":"Read","tool_input":{"file_path":"/x/r3"},"tool_use_id":"r3","error":"nope""#));
    ok("t1", "mcp__figma__get_screenshot", "m1", 1000);
    ok("t1", "mcp__figma__whoami", "m2", 50);
    hk(&h, "UserPromptSubmit", &pl("t1", r#","prompt":"second ask""#));
    ok("t1", "mcp__figma__get_screenshot", "m3", 2000);
    ok("t1", "mcp__other__ping", "m4", 10);
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let got = serve_fetch_in(&h, 7935, &root, &[
        format!("/api/tools?to={day}&days=7"), format!("/api/tool-calls?name=mcp__figma__get_screenshot&to={day}&days=7"),
        format!("/api/day/{day}/requests"), "/api/tools?to=nope".into(), format!("/api/tools?to=2020-01-01&days=1"),
    ]);
    let tools = got[0]["tools"].as_array().unwrap();
    let t = |n: &str| tools.iter().find(|x| x["name"] == n).unwrap_or_else(|| panic!("no {n}: {}", got[0])).clone();
    assert_eq!(t("Read")["calls"], 3);
    assert_eq!(t("Read")["failed"], 1);
    assert_eq!(t("Read")["server"], serde_json::Value::Null, "a built-in tool has no server");
    assert_eq!(t("Read")["avg_ms"], 200, "only the two calls that recorded a duration are averaged");
    assert_eq!(t("Read")["timed"], 2);
    assert_eq!(t("mcp__figma__get_screenshot")["server"], "figma");
    assert_eq!(t("mcp__figma__get_screenshot")["max_ms"], 2000);
    let srv = got[0]["servers"].as_array().unwrap();
    let figma = srv.iter().find(|s| s["name"] == "figma").unwrap();
    assert_eq!((figma["calls"].as_i64(), figma["tools"].as_i64()), (Some(3), Some(2)));
    assert_eq!(figma["max_ms"], 2000);
    assert!(srv.iter().any(|s| s["name"] == "other") && srv.len() == 2, "{srv:?}");

    // Calls are linked to the prompt that set them off: m1 -> first ask, m3 -> second ask.
    let reqs = got[2]["items"].as_array().unwrap();
    let id_of = |p: &str| reqs.iter().find(|r| r["prompt"] == p).unwrap()["id"].clone();
    let calls = got[1]["items"].as_array().unwrap();
    assert_eq!(got[1]["total"], 2);
    assert_eq!(calls[0]["request_id"], id_of("second ask"), "newest call first");
    assert_eq!(calls[1]["request_id"], id_of("first ask"));
    assert_eq!(calls[0]["request_day"], day.as_str());
    assert!(got[3]["error"].is_string());
    assert_eq!(got[4]["tools"].as_array().unwrap().len(), 0, "a quiet range has no tools");
}

#[test]
fn hooks_panel_shows_configured_hooks_and_the_firing_log_without_guessing_exit_status() {
    let h = home("h19");
    let root = proj("hooks1", &[("a.py", "x = 1\n")]);
    let pl = |s: &str, extra: &str| format!(r#"{{"session_id":"{s}"{extra}}}"#);
    hk(&h, "UserPromptSubmit", &pl("k1", r#","prompt":"first""#));
    hk(&h, "PreToolUse", &pl("k1", r#","tool_name":"Read","tool_input":{"file_path":"/x/a"},"tool_use_id":"a1""#));
    hk(&h, "PostToolUse", &pl("k1", r#","tool_name":"Read","tool_input":{"file_path":"/x/a"},"tool_use_id":"a1","tool_response":{"ok":1}"#));
    hk(&h, "PreToolUse", &pl("k1", r#","tool_name":"Bash","tool_input":{"command":"x"},"tool_use_id":"a2""#));
    hk(&h, "Stop", &pl("k1", ""));
    hk(&h, "UserPromptSubmit", &pl("k1", r#","prompt":"second""#));
    hk(&h, "Notification", &pl("k1", ""));
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let first = serve_fetch_in(&h, 7936, &root, &["/api/hooks/config".into(), format!("/api/hooks/firings?to={day}&days=7"), format!("/api/day/{day}/requests"), "/api/hooks/firings?to=nope".into()]);

    // Config: the scratch settings has one foreign hook; none of ours are installed yet.
    let p = &first[0]["profiles"].as_array().unwrap().iter().find(|p| p["profile"] == "claude-code").unwrap().clone();
    assert_eq!(p["status"], "ok");
    let ev = p["events"].as_array().unwrap();
    assert_eq!(ev.len(), 1, "{p}");
    assert_eq!(ev[0]["event"], "PreToolUse");
    assert_eq!(ev[0]["entries"][0]["matcher"], "Bash");
    assert_eq!(ev[0]["entries"][0]["ours"], false);
    assert_eq!(ev[0]["entries"][0]["commands"][0], "python3 guard.py");
    assert_eq!(p["not_connected"].as_array().unwrap().len(), 9, "all of Transcendence's events are still to connect");

    // Firing log.
    let f = &first[1];
    assert_eq!(f["total"], 7);
    let count = |e: &str| f["by_event"].as_array().unwrap().iter().find(|x| x["event"] == e).map(|x| x["count"].as_i64().unwrap()).unwrap_or(0);
    assert_eq!((count("UserPromptSubmit"), count("PreToolUse"), count("PostToolUse"), count("Stop"), count("Notification")), (2, 2, 1, 1, 1), "an unmapped hook event is logged too: {f}");
    assert_eq!(f["never_reported"], 1, "the Bash call started and never reported");
    assert_eq!(f["tool_calls"], 2);
    let recent = f["recent"].as_array().unwrap();
    assert_eq!(recent[0]["event"], "Notification", "newest first");
    let reqs = first[2]["items"].as_array().unwrap();
    let rid = |p: &str| reqs.iter().find(|r| r["prompt"] == p).unwrap()["id"].clone();
    let tool_firing = recent.iter().find(|r| r["event"] == "PostToolUse").unwrap();
    assert_eq!(tool_firing["request_id"], rid("first"));
    assert_eq!(tool_firing["tool"], "Read");
    assert_eq!(recent[0]["request_id"], rid("second"));
    assert!(first[3]["error"].is_string());

    // After connecting (scratch HOME only), our hooks show up, marked ours, and nothing is left to connect.
    let (code, _) = cr(&h, &["connect", "claude-code", "--apply"], None);
    assert_eq!(code, 0);
    let second = serve_fetch_in(&h, 7937, &root, &["/api/hooks/config".into()]);
    let p2 = second[0]["profiles"].as_array().unwrap().iter().find(|p| p["profile"] == "claude-code").unwrap().clone();
    assert_eq!(p2["not_connected"].as_array().unwrap().len(), 0, "{p2}");
    let pre = p2["events"].as_array().unwrap().iter().find(|e| e["event"] == "PreToolUse").unwrap();
    assert_eq!(pre["entries"].as_array().unwrap().len(), 2);
    assert_eq!(pre["entries"].as_array().unwrap().iter().filter(|e| e["ours"] == true).count(), 1);
}

#[test]
fn core_health_reports_stores_index_trust_and_says_what_it_does_not_track() {
    let h = home("h20");
    let root = proj("health1", &[
        ("a.py", "def f():\n    return g()\n\ndef g():\n    return 1\n"),
        ("b.py", "def h():\n    return 2\n"),
        (".transcendence/rules.toml", "[[rule]]\nid = \"small\"\nkind = \"max_lines\"\nmax = 3\nseverity = \"warn\"\n"),
    ]);
    // Before anything is analysed or received: stores are absent, not zero.
    let empty = proj("health0", &[("a.py", "x = 1\n")]);
    let pre = serve_fetch_in(&home("h20b"), 7938, &empty, &["/api/core".into()]);
    assert_eq!(pre[0]["events"]["events"], 0, "{}", pre[0]);
    assert!(pre[0]["version"].as_str().unwrap().contains('.'));
    assert_eq!(pre[0]["events"]["hook_mapping"]["status"], "no hook events yet");

    run(&root, &["analyze"]);
    let hook = |e: &str, p: &str| { hk(&h, e, p); };
    hook("UserPromptSubmit", r#"{"session_id":"c1","prompt":"hi"}"#);
    hook("PreToolUse", r#"{"session_id":"c1","tool_name":"Read","tool_input":{"file_path":"/x"},"tool_use_id":"t1"}"#);
    fs::remove_file(root.join("b.py")).unwrap();
    let got = serve_fetch_in(&h, 7939, &root, &["/api/core".into()]);
    let v = &got[0];
    assert_eq!(v["events"]["events"], 2, "{v}");
    assert_eq!(v["events"]["hook_firings"], 2);
    assert_eq!(v["events"]["running"], 1, "the Read never finished");
    assert!(v["events"]["bytes"].as_u64().unwrap() > 0);
    assert_eq!(v["index"]["present"], true);
    assert_eq!(v["index"]["files"], 2);
    assert_eq!(v["index"]["missing_on_disk"], 1, "b.py was deleted after indexing: {v}");
    assert!(v["index"]["symbols"].as_i64().unwrap() >= 3);
    assert!(v["index"]["resolved"].as_i64().unwrap() <= v["index"]["edges"].as_i64().unwrap());
    assert!(v["index"]["resolved_pct"].as_f64().unwrap() <= 100.0);
    assert_eq!(v["history"]["present"], false, "no git history was ever read");
    assert_eq!(v["rules"]["configured"], true);
    assert_eq!(v["rules"]["rules"], 1);
    assert_eq!(v["rules"]["warnings"], 1, "a.py has 5 lines, max 3: {v}");
    assert!(v["not_tracked"][0].as_str().unwrap().contains("cache hit rate"));
}

#[test]
fn code_day_ties_each_agent_change_to_what_git_shows_and_reports_non_repos_plainly() {
    let h = home("h21");
    let root = proj("code1", &[("a.py", "a = 1\n"), ("b.py", "b = 1\n"), ("c.py", "c = 1\n"), ("d.py", "d = 1\n")]);
    let git = |args: &[&str]| {
        let o = Command::new("git").arg("-C").arg(&root).args(["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"]).args(args).output().unwrap();
        assert!(o.status.success(), "{}", String::from_utf8_lossy(&o.stderr));
    };
    git(&["init", "-q"]);
    git(&["add", "-A"]);
    let o = Command::new("git").arg("-C").arg(&root).args(["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "base"])
        .env("GIT_AUTHOR_DATE", "2020-01-01T00:00:00").env("GIT_COMMITTER_DATE", "2020-01-01T00:00:00").output().unwrap();
    assert!(o.status.success());
    // a.py: changed and left uncommitted. b.py: changed and committed today. c.py: "changed" by the agent, but identical.
    fs::write(root.join("a.py"), "a = 1\na2 = 2\n").unwrap();
    fs::write(root.join("b.py"), "b = 2\n").unwrap();
    git(&["add", "b.py"]);
    git(&["commit", "-q", "-m", "second"]);
    fs::write(root.join("new.py"), "n = 1\n").unwrap();
    fs::create_dir_all(root.join(".transcendence")).unwrap();
    fs::write(root.join(".transcendence/x.db"), "z").unwrap();
    let r = root.display();
    let tool = |name: &str, id: &str, path: &str| {
        hk(&h, "PreToolUse", &format!(r#"{{"session_id":"g1","tool_name":"{name}","tool_input":{{"file_path":"{path}"}},"tool_use_id":"{id}"}}"#));
        hk(&h, "PostToolUse", &format!(r#"{{"session_id":"g1","tool_name":"{name}","tool_input":{{"file_path":"{path}"}},"tool_use_id":"{id}","tool_response":{{"ok":1}}}}"#));
    };
    hk(&h, "UserPromptSubmit", r#"{"session_id":"g1","prompt":"go"}"#);
    tool("Edit", "e1", &format!("{r}/a.py"));
    tool("Edit", "e2", &format!("{r}/b.py"));
    tool("Edit", "e3", &format!("{r}/c.py"));
    tool("Read", "e4", &format!("{r}/d.py"));
    tool("Read", "e5", "/somewhere/else.py");
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let got = serve_fetch_in(&h, 7940, &root, &[format!("/api/day/{day}/code"), "/api/day/nope/code".into()]);
    let v = &got[0];
    assert_eq!(v["git"]["supported"], true, "{v}");
    let commits = v["git"]["commits"].as_array().unwrap();
    assert_eq!(commits.len(), 1, "the base commit is from 2020: {v}");
    assert_eq!(commits[0]["subject"], "second");
    assert_eq!((commits[0]["files"].as_i64(), commits[0]["ins"].as_i64(), commits[0]["del"].as_i64()), (Some(1), Some(1), Some(1)));
    let work: Vec<(String, String)> = v["git"]["working"]["items"].as_array().unwrap().iter().map(|i| (i["path"].as_str().unwrap().into(), i["status"].as_str().unwrap().into())).collect();
    assert_eq!(work, vec![("a.py".to_string(), "modified".to_string()), ("new.py".to_string(), "untracked".to_string())], "Transcendence's own folder is left out");
    assert_eq!(v["git"]["working"]["items"][0]["ins"], 1);
    let a = &v["actors"].as_array().unwrap()[0];
    let st = |p: &str| a["files"].as_array().unwrap().iter().find(|f| f["path"] == p).unwrap_or_else(|| panic!("no {p}: {a}")).clone();
    assert_eq!(st("a.py")["state"], "uncommitted");
    assert_eq!(st("b.py")["state"], "committed");
    assert_eq!(st("c.py")["state"], "no_difference", "the agent edited it but git shows no change");
    assert!(st("d.py")["state"].is_null(), "a read has no state");
    assert_eq!(st("/somewhere/else.py")["in_project"], false);
    assert_eq!((a["reads"].as_i64(), a["changes"].as_i64()), (Some(2), Some(3)));
    assert_eq!(v["totals"]["files_changed"], 3);
    assert_eq!(v["totals"]["outside_project"], 1);
    assert_eq!(v["totals"]["changed_agents_uncommitted"], 1);
    assert!(got[1].is_null() || got[1]["error"].is_string(), "a bad day is rejected");

    // Not a repository: agent activity is still listed, git says so, no state is claimed.
    let plain = proj("code2", &[("a.py", "a = 1\n")]);
    let h2 = home("h21b");
    hk(&h2, "PostToolUse", &format!(r#"{{"session_id":"g2","tool_name":"Edit","tool_input":{{"file_path":"{}/a.py"}},"tool_use_id":"p1","tool_response":{{"ok":1}}}}"#, plain.display()));
    let p = serve_fetch_in(&h2, 7941, &plain, &[format!("/api/day/{day}/code")]);
    assert_eq!(p[0]["git"]["supported"], false, "{}", p[0]);
    assert_eq!(p[0]["git"]["reason"], "not a git repository");
    assert!(p[0]["actors"][0]["files"][0]["state"].is_null());
}

#[test]
fn background_work_matches_each_start_to_its_notice_and_does_not_guess_the_rest() {
    let h = home("h22");
    let root = proj("bg1", &[("a.py", "x = 1\n")]);
    let pre = |name: &str, id: &str, input: &str| hk(&h, "PreToolUse", &format!(r#"{{"session_id":"b1","tool_name":"{name}","tool_input":{input},"tool_use_id":"{id}"}}"#));
    let post = |name: &str, id: &str, input: &str| hk(&h, "PostToolUse", &format!(r#"{{"session_id":"b1","tool_name":"{name}","tool_input":{input},"tool_use_id":"{id}","tool_response":{{"ok":1}}}}"#));
    let notice = |id: &str, task: &str, status: &str, tokens: i64| {
        let text = format!("<task-notification>\\n<task-id>{task}</task-id>\\n<tool-use-id>{id}</tool-use-id>\\n<output-file>/tmp/{task}.output</output-file>\\n<status>{status}</status>\\n<summary>Agent {task} {status}</summary>\\n<usage><subagent_tokens>{tokens}</subagent_tokens><tool_uses>3</tool_uses><duration_ms>907</duration_ms></usage>\\n</task-notification>");
        hk(&h, "UserPromptSubmit", &format!(r#"{{"session_id":"b1","prompt":"{text}"}}"#));
    };
    hk(&h, "UserPromptSubmit", r#"{"session_id":"b1","prompt":"run things"}"#);
    for (name, id, input) in [("Bash", "bg1", r#"{"command":"sleep 5","run_in_background":true}"#), ("Agent", "bg2", r#"{"description":"explore","run_in_background":true}"#),
        ("Bash", "fg1", r#"{"command":"ls"}"#), ("Bash", "bg3", r#"{"command":"tail -f x","run_in_background":true}"#), ("Bash", "no1", r#"{"command":"echo","run_in_background":false}"#)] {
        pre(name, id, input);
        post(name, id, input);
    }
    notice("bg1", "t1", "completed", 100);
    std::thread::sleep(std::time::Duration::from_millis(5));
    notice("bg1", "t1", "completed", 100); // the same notice arriving twice
    notice("bg2", "t2", "failed", 250);
    notice("gone", "t9", "completed", 5); // its start is not in the log
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let got = serve_fetch_in(&h, 7942, &root, &[format!("/api/background?to={day}&days=7"), "/api/background?to=nope".into(), "/api/background?to=2001-01-01&days=1".into()]);
    let v = &got[0];
    assert_eq!(v["configured"], true, "{v}");
    assert_eq!(v["total"], 3, "only calls with the flag set to true: {v}");
    let task = |id: &str| v["tasks"].as_array().unwrap().iter().find(|t| t["task_id"] == id).unwrap_or_else(|| panic!("no {id}: {v}")).clone();
    assert_eq!(task("t1")["status"], "completed");
    assert_eq!(task("t1")["notices"], 1, "a repeated notice counts once");
    assert_eq!(task("t1")["tokens"], 100);
    assert_eq!(task("t1")["reported_ms"], 907);
    assert!(task("t1")["waited_ms"].as_i64().unwrap() >= 0);
    assert!(task("t1")["request_id"].is_i64(), "linked to the prompt that set it off");
    assert_eq!(task("t2")["status"], "failed");
    assert_eq!(task("t2")["tool"], "Agent");
    let silent = v["tasks"].as_array().unwrap().iter().find(|t| t["what"] == "tail -f x").unwrap();
    assert_eq!(silent["status"], "no_notice");
    assert!(silent["task_id"].is_null());
    assert_eq!(v["by_status"]["completed"], 1);
    assert_eq!(v["by_status"]["failed"], 1);
    assert_eq!(v["by_status"]["no_notice"], 1);
    assert_eq!(v["subagent_tokens"], 350);
    assert_eq!(v["unmatched_total"], 1, "{v}");
    assert_eq!(v["unmatched"][0]["task_id"], "t9");
    assert!(got[1]["error"].is_string());
    assert_eq!(got[2]["total"], 0);
}

#[test]
fn cost_splits_tokens_by_agent_request_and_week_and_prices_only_what_the_user_priced() {
    let h = home("h23");
    let root = proj("cost1", &[(".transcendence/prices.toml", "currency = \"USD\"\n[[model]]\nmatches = \"model-x\"\ninput = 3.0\noutput = 15.0\n")]);
    let recs = [
        r#"{"type":"user","uuid":"u1","sessionId":"s9","timestamp":"2026-12-01T10:00:00.000Z","cwd":"/p","isSidechain":false,"message":{"role":"user","content":[{"type":"text","text":"first question"}]}}"#,
        r#"{"type":"assistant","uuid":"a1","sessionId":"s9","timestamp":"2026-12-01T10:00:01.000Z","isSidechain":false,"message":{"id":"m1","model":"model-x","usage":{"input_tokens":10,"output_tokens":20},"content":[{"type":"text","text":"one"}]}}"#,
        r#"{"type":"assistant","uuid":"a3","sessionId":"s9","timestamp":"2026-12-01T10:00:05.000Z","isSidechain":true,"message":{"id":"m3","usage":{"input_tokens":1,"output_tokens":2},"content":[{"type":"text","text":"sub"}]}}"#,
        r#"{"type":"user","uuid":"u4","sessionId":"s9","timestamp":"2026-12-01T10:01:00.000Z","cwd":"/p","isSidechain":false,"message":{"role":"user","content":[{"type":"text","text":"second question"}]}}"#,
        r#"{"type":"assistant","uuid":"a4","sessionId":"s9","timestamp":"2026-12-01T10:01:02.000Z","isSidechain":false,"message":{"id":"m4","model":"model-x","usage":{"input_tokens":3,"output_tokens":4},"content":[{"type":"text","text":"two"}]}}"#,
        r#"{"type":"user","uuid":"u5","sessionId":"s7","timestamp":"2026-12-08T09:00:00.000Z","cwd":"/p","isSidechain":false,"message":{"role":"user","content":[{"type":"text","text":"next week"}]}}"#,
        r#"{"type":"assistant","uuid":"a5","sessionId":"s7","timestamp":"2026-12-08T09:00:02.000Z","isSidechain":false,"message":{"id":"m5","model":"model-x","usage":{"input_tokens":100,"output_tokens":50},"content":[{"type":"text","text":"three"}]}}"#,
    ].join("\n");
    fs::write(h.join(".claude/projects/p/s9.jsonl"), recs).unwrap();
    cr(&h, &["import", "--profile", "claude-code"], None);
    let got = serve_fetch_in(&h, 7943, &root, &["/api/cost?to=2026-12-09&days=14".into(), "/api/cost?to=2026-12-09&days=3".into(), "/api/cost?to=nope".into()]);
    let v = &got[0];
    assert_eq!((v["totals"]["tokens_in"].as_i64(), v["totals"]["tokens_out"].as_i64()), (Some(114), Some(76)), "{v}");
    assert_eq!(v["prices"]["present"], true);
    assert_eq!(v["totals"]["spend"], 0.001449, "10*3+20*15, 3*3+4*15, 100*3+50*15 per million: {v}");
    assert_eq!(v["totals"]["unpriced_events"], 1, "the subagent reply has no model, so it is not priced: {v}");
    assert_eq!(v["unpriced_models"][0]["model"], "unknown");
    let weeks = v["weeks"].as_array().unwrap();
    assert_eq!(weeks.iter().map(|w| w["week"].as_str().unwrap()).collect::<Vec<_>>(), ["2026-11-30", "2026-12-07"], "weeks start on Monday");
    assert_eq!(weeks[0]["tokens_in"], 14);
    let reqs = v["requests"].as_array().unwrap();
    assert_eq!(reqs.len(), 3);
    assert_eq!(reqs[0]["text"], "next week", "heaviest request first");
    let first = reqs.iter().find(|r| r["text"] == "first question").unwrap();
    assert_eq!((first["tokens_in"].as_i64(), first["tokens_out"].as_i64()), (Some(11), Some(22)), "the subagent's tokens belong to the prompt that set it off");
    assert_eq!(v["actors"].as_array().unwrap().len(), 3, "main in two sessions plus the subagent");
    assert_eq!(v["unattributed"]["events"], 0);
    assert!(v["not_available"].as_array().unwrap().iter().any(|s| s.as_str().unwrap().contains("raw reads")));
    // A narrow range holds only the later week.
    assert_eq!(got[1]["totals"]["tokens_in"], 100);
    assert!(got[2]["error"].is_string());

    // No prices file anywhere: tokens are shown, spend is absent rather than zero.
    let bare = proj("cost2", &[]);
    fs::create_dir_all(&bare).unwrap();
    let b = serve_fetch_in(&h, 7944, &bare, &["/api/cost?to=2026-12-09&days=14".into()]);
    assert_eq!(b[0]["prices"]["present"], false);
    assert!(b[0]["totals"]["spend"].is_null());
    assert_eq!(b[0]["totals"]["tokens_in"], 114);
}

#[test]
fn environment_finds_toolchains_from_manifests_and_commands_and_watches_config_files() {
    let h = home("h24");
    let root = proj("env1", &[("Cargo.toml", "[package]\nname=\"x\"\n"), ("pubspec.yaml", "name: x\n"), ("CLAUDE.md", "rules v1\n"), ("a.rs", "fn main(){}\n")]);
    let pre = |id: &str, name: &str, input: &str| hk(&h, "PreToolUse", &format!(r#"{{"session_id":"e1","tool_name":"{name}","tool_input":{input},"tool_use_id":"{id}"}}"#));
    hk(&h, "UserPromptSubmit", r#"{"session_id":"e1","prompt":"set things up"}"#);
    let settings = h.join(".claude/settings.json");
    let claude_md = root.join("CLAUDE.md");
    let calls = [
        ("c1", "Bash", r#"{"command":"cargo test && flutter analyze | tail -5"}"#.to_string()),
        ("c2", "Bash", r#"{"command":"FOO=1 /usr/bin/git status; make build"}"#.to_string()),
        ("c3", "Edit", format!(r#"{{"file_path":"{}"}}"#, claude_md.display())),
        ("c4", "Edit", format!(r#"{{"file_path":"{}"}}"#, root.join("a.rs").display())),
        ("c5", "Write", format!(r#"{{"file_path":"{}"}}"#, settings.display())),
    ];
    for (id, name, input) in &calls { pre(id, name, input); }
    let day = today();
    let path = format!("/api/environment?to={day}&days=7");
    let first = serve_fetch_in(&h, 7945, &root, &[path.clone(), "/api/environment?to=nope".into()]);
    let v = &first[0];
    let tcs = v["toolchains"].as_array().unwrap();
    let get = |n: &str| tcs.iter().find(|t| t["name"] == n).unwrap_or_else(|| panic!("{n} missing: {v}"));
    assert_eq!(get("Rust")["in_project"], true);
    assert_eq!(get("Rust")["runs"], 1);
    assert!(get("Rust")["version"].as_str().unwrap().starts_with("rustc"), "{v}");
    assert_eq!(get("Dart / Flutter")["runs"], 1, "flutter analyze counted once");
    assert_eq!(get("Dart / Flutter")["manifests"][0], "pubspec.yaml");
    assert_eq!(get("Git")["runs"], 1, "a leading VAR=value and a full path are looked through");
    assert!(tcs.iter().all(|t| t["name"] != "Go" && t["name"] != "Node"), "toolchains with no manifest and no commands are left out: {v}");
    let other: Vec<&str> = v["other_commands"].as_array().unwrap().iter().map(|o| o["name"].as_str().unwrap()).collect();
    assert!(other.contains(&"make") && other.contains(&"tail"), "{v}");
    assert_eq!(v["shell_calls"], 2);

    // Config files: the two that exist are watched from now; the rest are reported as absent.
    let cfg = v["config"].as_array().unwrap();
    let c = |suffix: &str| cfg.iter().find(|f| f["path"].as_str().unwrap().ends_with(suffix)).unwrap_or_else(|| panic!("{suffix} missing: {v}"));
    assert_eq!((c("CLAUDE.md")["exists"].clone(), c("CLAUDE.md")["scope"].clone(), c("CLAUDE.md")["changes"].clone()), (json_true(), "project".into(), 0.into()));
    let user_settings = settings.display().to_string();
    assert_eq!(c(&user_settings)["scope"], "user");
    assert_eq!(c(".mcp.json")["exists"], false);
    assert_eq!(c(".mcp.json")["removed_since_watched"], false);
    // Agent edits to those files are dated exactly; an edit to any other file is not listed.
    let edits = v["edits"].as_array().unwrap();
    assert_eq!(v["edits_total"], 2);
    assert!(edits.iter().any(|e| e["path"].as_str().unwrap().ends_with("CLAUDE.md") && e["tool"] == "Edit"), "{v}");
    assert!(edits.iter().any(|e| e["path"].as_str().unwrap().ends_with("settings.json") && e["tool"] == "Write" && e["request_id"].is_number()), "{v}");
    assert!(v["not_available"].as_array().unwrap().len() >= 2);
    assert!(first[1]["error"].is_string());

    // The next look sees the changed file, and an unchanged one stays at zero.
    fs::write(&claude_md, "rules v2, longer\n").unwrap();
    let second = serve_fetch_in(&h, 7946, &root, &[path]);
    let cfg2 = second[0]["config"].as_array().unwrap();
    let c2 = |suffix: &str| cfg2.iter().find(|f| f["path"].as_str().unwrap().ends_with(suffix)).unwrap();
    assert_eq!(c2("CLAUDE.md")["changes"], 1, "{}", second[0]);
    assert_eq!(c2("CLAUDE.md")["history"][0]["bytes"], 17);
    assert_eq!(c2(&settings.display().to_string())["changes"], 0);

    // A project can add its own toolchain.
    let root2 = proj("env2", &[(".transcendence/environment.toml", "[[toolchain]]\nname = \"Zig\"\nmanifests = [\"build.zig\"]\ncommands = [\"zig\"]\nversion = [\"zig-not-installed-here\", \"version\"]\n"), ("build.zig", "x\n")]);
    let third = serve_fetch_in(&h, 7947, &root2, &[format!("/api/environment?to={day}&days=1")]);
    let zig = third[0]["toolchains"].as_array().unwrap().iter().find(|t| t["name"] == "Zig").expect("custom toolchain");
    assert!(zig["version"].is_null() && zig["version_error"].as_str().unwrap().contains("could not run"), "{zig}");
}

fn json_true() -> serde_json::Value { serde_json::Value::Bool(true) }

#[test]
fn agents_report_models_context_compactions_retries_skills_modes_and_files() {
    let h = home("h25");
    let root = proj("ag1", &[("CLAUDE.md", "be careful\n")]);
    let key: String = root.to_string_lossy().chars().map(|c| if c.is_ascii_alphanumeric() { c } else { '-' }).collect();
    let mem = h.join(".claude/projects").join(&key).join("memory");
    fs::create_dir_all(&mem).unwrap();
    fs::write(mem.join("note.md"), "remember this\n").unwrap();
    fs::write(h.join(".claude/CLAUDE.md"), "global rules\n").unwrap();
    let day = today();
    let ts = |hms: &str| format!("{day}T{hms}.000Z");
    let recs = [
        format!(r#"{{"type":"user","uuid":"u1","sessionId":"ag1","timestamp":"{}","cwd":"/p","isSidechain":false,"message":{{"role":"user","content":[{{"type":"text","text":"go"}}]}}}}"#, ts("12:00:00")),
        format!(r#"{{"type":"assistant","uuid":"a1","sessionId":"ag1","timestamp":"{}","isSidechain":false,"message":{{"id":"m1","model":"model-a","usage":{{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":90}},"content":[{{"type":"text","text":"one"}}]}}}}"#, ts("12:00:01")),
        format!(r#"{{"type":"assistant","uuid":"a2","sessionId":"ag1","timestamp":"{}","isSidechain":false,"message":{{"id":"m2","model":"model-a","usage":{{"input_tokens":20,"output_tokens":5,"cache_read_input_tokens":400,"cache_creation_input_tokens":80}},"content":[{{"type":"text","text":"two"}}]}}}}"#, ts("12:00:02")),
        format!(r#"{{"type":"system","subtype":"compact_boundary","uuid":"s1","sessionId":"ag1","timestamp":"{}","isSidechain":false,"compactMetadata":{{"trigger":"auto","preTokens":500,"postTokens":40,"durationMs":300}}}}"#, ts("12:00:03")),
        format!(r#"{{"type":"assistant","uuid":"a3","sessionId":"ag1","timestamp":"{}","isSidechain":false,"message":{{"id":"m3","model":"model-b","usage":{{"input_tokens":5,"output_tokens":2,"cache_read_input_tokens":45}},"content":[{{"type":"text","text":"three"}}]}}}}"#, ts("12:00:04")),
        format!(r#"{{"type":"system","subtype":"api_error","uuid":"s2","sessionId":"ag1","timestamp":"{}","isSidechain":false,"error":{{"message":"Connection error."}},"retryAttempt":1,"maxRetries":10,"retryInMs":500,"source":"connection_retry"}}"#, ts("12:00:05")),
        format!(r#"{{"type":"system","subtype":"api_error","uuid":"s3","sessionId":"ag1","timestamp":"{}","isSidechain":false,"error":{{"message":"Connection error."}},"retryAttempt":2,"maxRetries":10,"retryInMs":900,"source":"connection_retry"}}"#, ts("12:00:06")),
        format!(r#"{{"type":"system","subtype":"model_refusal_fallback","uuid":"s4","sessionId":"ag1","timestamp":"{}","isSidechain":false,"originalModel":"model-b","fallbackModel":"model-a","trigger":"refusal","scope":"session"}}"#, ts("12:00:07")),
        format!(r#"{{"type":"system","subtype":"something_else","uuid":"s5","sessionId":"ag1","timestamp":"{}","isSidechain":false}}"#, ts("12:00:08")),
        format!(r#"{{"type":"assistant","uuid":"a9","sessionId":"ag1","agentId":"x1","timestamp":"{}","isSidechain":true,"message":{{"id":"m9","model":"model-c","usage":{{"input_tokens":7,"output_tokens":1}},"content":[{{"type":"text","text":"sub"}}]}}}}"#, ts("12:00:09")),
    ].join("\n");
    fs::write(h.join(".claude/projects/p/ag1.jsonl"), recs).unwrap();
    cr(&h, &["import", "--profile", "claude-code"], None);
    // Hooks: a permission mode, two skill loads, a subagent that says what kind it is.
    hk(&h, "UserPromptSubmit", r#"{"session_id":"ag1","prompt":"hello","permission_mode":"plan"}"#);
    for (i, sk) in ["run", "run", "figma:use"].iter().enumerate() {
        let p = format!(r#"{{"session_id":"ag1","tool_name":"Skill","tool_input":{{"skill":"{sk}"}},"tool_use_id":"sk{i}","permission_mode":"default"}}"#);
        hk(&h, "PreToolUse", &p);
        hk(&h, "PostToolUse", &format!(r#"{{"session_id":"ag1","tool_name":"Skill","tool_input":{{"skill":"{sk}"}},"tool_use_id":"sk{i}","tool_response":{{"ok":1}},"permission_mode":"default"}}"#));
    }
    hk(&h, "SubagentStart", r#"{"session_id":"ag1","agent_id":"x1","agent_type":"Explore","permission_mode":"default"}"#);

    let got = serve_fetch_in(&h, 7948, &root, &[format!("/api/agents?to={day}&days=3"), "/api/agents?to=nope".into()]);
    let v = &got[0];
    let models: Vec<&str> = v["models"].as_array().unwrap().iter().map(|m| m["model"].as_str().unwrap()).collect();
    assert_eq!(models, ["model-a", "model-b", "model-c"], "{v}");
    assert_eq!(v["models"][0]["requests"], 2);
    let actors = v["actors"].as_array().unwrap();
    let main = actors.iter().find(|a| a["actor"] == "agent").unwrap();
    assert_eq!(main["requests"], 3);
    assert_eq!(main["models"], serde_json::json!(["model-a", "model-b"]));
    assert_eq!((main["context"]["max"].as_i64(), main["context"]["last"].as_i64(), main["context"]["avg"].as_i64()), (Some(500), Some(50), Some(216)), "context = fresh input + cache tokens per request: {main}");
    assert_eq!(main["compactions"], 1);
    assert_eq!(main["retries"], 2);
    assert_eq!(main["skills"], serde_json::json!([{"name": "figma:use", "uses": 1}, {"name": "run", "uses": 2}]));
    let sub = actors.iter().find(|a| a["actor"] == "subagent:x1").unwrap();
    assert_eq!(sub["agent_type"], "Explore");
    assert_eq!(sub["context"]["max"], 7);
    assert_eq!(v["skills"].as_array().unwrap().len(), 2);
    assert_eq!(v["skills"][1]["uses"], 2);
    assert_eq!(v["compactions_total"], 1);
    assert_eq!((v["compactions"][0]["pre_tokens"].as_i64(), v["compactions"][0]["post_tokens"].as_i64(), v["compactions"][0]["trigger"].as_str()), (Some(500), Some(40), Some("auto")));
    assert_eq!(v["retries"]["total"], 2);
    assert_eq!(v["retries"]["by_source"][0]["source"], "connection_retry");
    assert_eq!(v["retries"]["latest"][0]["attempt"], 2, "newest first");
    assert_eq!(v["retries"]["latest"][0]["message"], "Connection error.");
    assert_eq!((v["fallbacks"][0]["from"].as_str(), v["fallbacks"][0]["to"].as_str()), (Some("model-b"), Some("model-a")));
    let modes: Vec<(&str, i64)> = v["permission_modes"].as_array().unwrap().iter().map(|m| (m["mode"].as_str().unwrap(), m["events"].as_i64().unwrap())).collect();
    assert!(modes.iter().any(|m| m.0 == "plan" && m.1 == 1) && modes.iter().any(|m| m.0 == "default" && m.1 == 4), "{modes:?}");
    let inst = v["instructions"].as_array().unwrap();
    assert!(inst.iter().any(|i| i["scope"] == "user" && i["exists"] == true && i["path"].as_str().unwrap().ends_with(".claude/CLAUDE.md")), "{v}");
    assert!(inst.iter().any(|i| i["scope"] == "project" && i["exists"] == true && i["bytes"] == 11), "{v}");
    assert_eq!(v["memory"]["files"][0]["path"].as_str().unwrap().ends_with("memory/note.md"), true, "{v}");
    assert!(v["not_available"].as_array().unwrap().len() >= 2);
    assert!(got[1]["error"].is_string());

    // Importing again keeps one of each system event.
    cr(&h, &["import", "--profile", "claude-code"], None);
    let again = serve_fetch_in(&h, 7949, &root, &[format!("/api/agents?to={day}&days=3")]);
    assert_eq!((again[0]["compactions_total"].as_i64(), again[0]["retries"]["total"].as_i64()), (Some(1), Some(2)));
}

#[test]
fn waste_finds_repeated_reads_repeated_failures_and_search_loops() {
    let h = home("h26");
    let root = proj("wa1", &[("a.rs", "fn a() {}\n")]);
    let day = today();
    let n = std::cell::Cell::new(0);
    // One completed call: pre then post (or a failure).
    let call = |sess: &str, tool: &str, input: &str, fail: bool| {
        n.set(n.get() + 1);
        let id = format!("w{}", n.get());
        hk(&h, "PreToolUse", &format!(r#"{{"session_id":"{sess}","tool_name":"{tool}","tool_input":{input},"tool_use_id":"{id}"}}"#));
        if fail {
            hk(&h, "PostToolUseFailure", &format!(r#"{{"session_id":"{sess}","tool_name":"{tool}","tool_input":{input},"tool_use_id":"{id}","error":"exit 1"}}"#));
        } else {
            hk(&h, "PostToolUse", &format!(r#"{{"session_id":"{sess}","tool_name":"{tool}","tool_input":{input},"tool_use_id":"{id}","tool_response":{{"ok":1}}}}"#));
        }
    };
    hk(&h, "UserPromptSubmit", r#"{"session_id":"w1","prompt":"fix it"}"#);
    // x.rs read 3 times with no write: waste. y.rs read 3 times but written in between: not waste. z.rs read twice: below the limit.
    for _ in 0..3 { call("w1", "Read", r#"{"file_path":"/p/x.rs"}"#, false); }
    call("w1", "Read", r#"{"file_path":"/p/y.rs"}"#, false);
    call("w1", "Read", r#"{"file_path":"/p/y.rs"}"#, false);
    call("w1", "Edit", r#"{"file_path":"/p/y.rs"}"#, false);
    call("w1", "Read", r#"{"file_path":"/p/y.rs"}"#, false);
    for _ in 0..2 { call("w1", "Read", r#"{"file_path":"/p/z.rs"}"#, false); }
    // Three reads of different parts of one file are not a repeat.
    for o in 0..3 { call("w1", "Read", &format!(r#"{{"file_path":"/p/big.rs","offset":{}}}"#, o * 100), false); }
    // The same command failing 3 times; a different command failing once.
    for _ in 0..3 { call("w1", "Bash", r#"{"command":"cargo test"}"#, true); }
    call("w1", "Bash", r#"{"command":"ls"}"#, true);
    // Six searches in a row, then a read, then four searches (below the limit of five).
    for i in 0..6 { call("w1", "Grep", &format!(r#"{{"pattern":"foo{i}"}}"#), false); }
    call("w1", "Read", r#"{"file_path":"/p/q.rs"}"#, false);
    for i in 0..4 { call("w1", "Glob", &format!(r#"{{"pattern":"*.{i}"}}"#), false); }
    // Another session reading x.rs once more must not add to the first one's count.
    call("w2", "Read", r#"{"file_path":"/p/x.rs"}"#, false);

    let got = serve_fetch_in(&h, 7950, &root, &[format!("/api/waste?to={day}&days=2"), "/api/waste?to=nope".into()]);
    let v = &got[0];
    let f = v["findings"].as_array().unwrap();
    assert_eq!(v["total"], 3, "{v}");
    let by = |k: &str| f.iter().find(|x| x["kind"] == k).unwrap_or_else(|| panic!("no {k} in {v}"));
    let r = by("repeated_read");
    assert_eq!((r["target"].as_str(), r["count"].as_i64()), (Some("/p/x.rs"), Some(3)), "{v}");
    assert_eq!(r["session"], "w1");
    assert!(r["request_id"].as_i64().is_some(), "linked to the request that caused it: {v}");
    let fl = by("repeated_failure");
    assert_eq!((fl["target"].as_str(), fl["count"].as_i64()), (Some("Bash: cargo test"), Some(3)), "{v}");
    let sl = by("search_loop");
    assert_eq!(sl["count"], 6, "{v}");
    assert_eq!(sl["samples"].as_array().unwrap().len(), 5);
    assert_eq!(sl["samples"][0], "Grep: foo0");
    let kinds: Vec<(String, i64, i64)> = v["kinds"].as_array().unwrap().iter().map(|k| (k["kind"].as_str().unwrap().into(), k["findings"].as_i64().unwrap(), k["repeat_calls"].as_i64().unwrap())).collect();
    assert_eq!(kinds, [("repeated_read".to_string(), 1, 2), ("repeated_failure".to_string(), 1, 2), ("search_loop".to_string(), 1, 6)]);
    assert_eq!(v["rules"]["search_loop"], 5);
    assert!(v["not_available"].as_array().unwrap().iter().any(|s| s.as_str().unwrap().contains("no call is blocked")));
    assert!(got[1].get("error").is_some(), "a bad day is an error, not an empty report: {}", got[1]);
}

#[test]
fn waste_thresholds_come_from_the_project_file_and_bad_ones_are_refused() {
    let h = home("h27");
    let root = proj("wa2", &[(".transcendence/waste.toml", "search_tools=[\"Grep\"]\nrepeat_reads=2\nrepeat_failures=2\nsearch_loop=2\n")]);
    let day = today();
    for i in 0..2 {
        let id = format!("r{i}");
        hk(&h, "PreToolUse", &format!(r#"{{"session_id":"w9","tool_name":"Read","tool_input":{{"file_path":"/p/a.rs"}},"tool_use_id":"{id}"}}"#));
        hk(&h, "PostToolUse", &format!(r#"{{"session_id":"w9","tool_name":"Read","tool_input":{{"file_path":"/p/a.rs"}},"tool_use_id":"{id}","tool_response":{{"ok":1}}}}"#));
    }
    let got = serve_fetch_in(&h, 7951, &root, &[format!("/api/waste?to={day}&days=1")]);
    assert_eq!(got[0]["total"], 1, "two reads are waste under this project's limit of 2: {}", got[0]);
    assert_eq!(got[0]["rules"]["repeat_reads"], 2);
    let bad = proj("wa3", &[(".transcendence/waste.toml", "search_tools=[]\nrepeat_reads=1\nrepeat_failures=3\nsearch_loop=5\n")]);
    let got = serve_fetch_in(&h, 7952, &bad, &[format!("/api/waste?to={day}&days=1")]);
    assert!(got[0]["error"].as_str().unwrap().contains("at least 2"), "{}", got[0]);
}

fn pre(h: &Path, root: &Path, sess: &str, id: &str) -> String {
    let p = format!(r#"{{"session_id":"{sess}","cwd":"{}","tool_name":"Read","tool_input":{{"file_path":"/x/{id}"}},"tool_use_id":"{id}"}}"#, root.display());
    let (code, out) = cr(h, &["hook", "--profile", "claude-code", "PreToolUse"], Some(&p));
    assert_eq!(code, 0, "a hook must always exit 0");
    out
}

#[test]
fn budgets_warn_once_then_block_every_call_and_start_fresh_per_request() {
    let h = home("h28");
    let root = proj("bu1", &[(".transcendence/budget.toml", "[[budget]]\nname=\"calls\"\nscope=\"day\"\nmeasure=\"tool_calls\"\nlimit=4\nwarn_at=0.5\n\n[[budget]]\nname=\"per request\"\nscope=\"task\"\nmeasure=\"tool_calls\"\nlimit=3\naction=\"warn\"\n")]);
    let day = today();
    let prompt = |t: &str| hk(&h, "UserPromptSubmit", &format!(r#"{{"session_id":"b1","cwd":"{}","prompt":"{t}"}}"#, root.display()));
    prompt("first");
    let outs: Vec<String> = (1..=6).map(|i| pre(&h, &root, "b1", &format!("c{i}"))).collect();
    assert_eq!(outs[0].trim(), "", "{outs:?}");
    assert_eq!(outs[1].trim(), "");
    assert!(outs[2].contains("additionalContext") && outs[2].contains("'calls'") && outs[2].contains("2 of 4"), "day warning before the 3rd call: {}", outs[2]);
    assert!(outs[3].contains("per request") && outs[3].contains("only warns") && !outs[3].contains("permissionDecision"), "task limit with action warn never blocks: {}", outs[3]);
    assert!(outs[4].contains(r#""permissionDecision":"deny""#) && outs[4].contains("'calls' reached"), "the day limit blocks: {}", outs[4]);
    assert!(outs[5].contains(r#""permissionDecision":"deny""#), "and blocks again: {}", outs[5]);
    let v: serde_json::Value = serde_json::from_str(outs[4].trim()).expect("the hook prints valid JSON");
    assert_eq!(v["hookSpecificOutput"]["hookEventName"], "PreToolUse");
    // A new request resets a task budget but not the day.
    prompt("second");
    let o = pre(&h, &root, "b1", "c7");
    assert!(o.contains("deny") && o.contains("'calls'"), "{o}");

    let got = serve_fetch_in(&h, 7953, &root, &[format!("/api/budgets?to={day}&days=1"), "/api/budgets?to=nope".into()]);
    let v = &got[0];
    let b = v["budgets"].as_array().unwrap();
    assert_eq!(b[0]["name"], "calls");
    assert_eq!((b[0]["used"].as_i64().unwrap() >= 4, b[0]["state"].as_str()), (true, Some("over")), "{v}");
    let tasks = b[1]["tasks"].as_array().unwrap();
    assert_eq!(tasks.len(), 2, "one entry per request of the day: {v}");
    assert_eq!(tasks.iter().map(|t| t["used"].as_i64().unwrap()).collect::<Vec<_>>(), [6, 1], "heaviest first; the second request starts at zero and has made 1 call: {v}");
    assert_eq!(tasks[0]["state"], "over");
    let states: Vec<&str> = v["events"].as_array().unwrap().iter().map(|e| e["state"].as_str().unwrap()).collect();
    assert_eq!(states.iter().filter(|s| **s == "block").count(), 3, "every refusal is on record: {states:?}");
    assert_eq!(states.iter().filter(|s| **s == "warn").count(), 1, "the day warning is recorded once: {states:?}");
    assert!(v["file"].as_str().unwrap().ends_with("budget.toml"));
    assert!(got[1].get("error").is_some());
}

#[test]
fn token_budgets_count_imported_tokens_say_how_fresh_they_are_and_nothing_is_limited_without_a_file() {
    let h = home("h29");
    let root = proj("bu2", &[(".transcendence/budget.toml", "[[budget]]\nname=\"tokens\"\nscope=\"day\"\nmeasure=\"tokens\"\nlimit=100\n")]);
    let bare = proj("bu3", &[("a.txt", "x")]);
    let day = today();
    let rec = |id: &str, t: &str, i: i64, o: i64| format!(r#"{{"type":"assistant","uuid":"{id}","sessionId":"b2","timestamp":"{day}T{t}.000Z","isSidechain":false,"message":{{"id":"m{id}","model":"model-a","usage":{{"input_tokens":{i},"output_tokens":{o},"cache_read_input_tokens":9000}},"content":[{{"type":"text","text":"x"}}]}}}}"#);
    fs::write(h.join(".claude/projects/p/b2.jsonl"), [rec("a1", "12:00:01", 30, 20), rec("a2", "12:00:02", 10, 10)].join("\n")).unwrap();
    cr(&h, &["import", "--profile", "claude-code"], None);
    // 60 tokens used (cache tokens are not counted): below 80% of the limit of 100.
    assert_eq!(pre(&h, &root, "b2", "t1").trim(), "");
    fs::write(h.join(".claude/projects/p/b2.jsonl"), [rec("a1", "12:00:01", 30, 20), rec("a2", "12:00:02", 10, 10), rec("a3", "12:00:03", 25, 5)].join("\n")).unwrap();
    cr(&h, &["import", "--profile", "claude-code"], None);
    let o = pre(&h, &root, "b2", "t2");
    assert!(o.contains("deny") && o.contains("100 of 100 tokens"), "100 tokens used = the limit: {o}");
    // No budget file: nothing printed, whatever was used.
    assert_eq!(pre(&h, &bare, "b2", "t3").trim(), "");
    // A broken budget file never stops the agent, and the API says why.
    let broken = proj("bu4", &[(".transcendence/budget.toml", "[[budget]]\nname=\"x\"\nscope=\"week\"\nmeasure=\"tokens\"\nlimit=1\n")]);
    assert_eq!(pre(&h, &broken, "b2", "t4").trim(), "");
    let got = serve_fetch_in(&h, 7954, &root, &[format!("/api/budgets?to={day}&days=1")]);
    let b = &got[0]["budgets"][0];
    assert_eq!((b["used"].as_i64(), b["state"].as_str()), (Some(100), Some("over")), "{}", got[0]);
    assert!(b["as_of_ms"].as_i64().is_some(), "says how fresh the token count is");
    assert!(got[0]["not_available"].as_array().unwrap().iter().any(|s| s.as_str().unwrap().contains("last transcript import")));
    let got = serve_fetch_in(&h, 7955, &broken, &[format!("/api/budgets?to={day}&days=1")]);
    assert!(got[0]["error"].as_str().unwrap().contains("scope must be day or task"), "{}", got[0]);
    let got = serve_fetch_in(&h, 7956, &bare, &[format!("/api/budgets?to={day}&days=1")]);
    assert_eq!(got[0]["budgets"].as_array().unwrap().len(), 0);
    assert!(got[0]["file"].is_null());
}

fn serve_post_in(h: &Path, port: u16, root: &Path, path: &str) -> serde_json::Value {
    use std::io::{Read, Write};
    use std::net::TcpStream;
    let mut child = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", h).env("GIT_CEILING_DIRECTORIES", env!("CARGO_TARGET_TMPDIR"))
        .args(["--root", root.to_str().unwrap(), "--events-db", h.join("ev.db").to_str().unwrap(), "serve", "--port", &port.to_string()])
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().unwrap();
    let tokfile = h.join(".transcendence/token");
    for _ in 0..50 { if tokfile.exists() && TcpStream::connect(("127.0.0.1", port)).is_ok() { break; } std::thread::sleep(std::time::Duration::from_millis(100)); }
    let token = fs::read_to_string(&tokfile).unwrap();
    let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
    write!(s, "POST {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nAuthorization: Bearer {}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", token.trim()).unwrap();
    let mut o = String::new();
    s.read_to_string(&mut o).unwrap();
    let _ = child.kill();
    serde_json::from_str(o.split("\r\n\r\n").nth(1).unwrap_or("").trim()).unwrap_or(serde_json::Value::Null)
}

const DOCS_TOML: &str = "title = \"Demo <shop> & co\"\npurpose = \"Takes payments.\"\n[[requirement]]\nid = \"REQ-1\"\ntext = \"A charge is refused when the amount is not positive.\"\npriority = \"must\"\npaths = [\"app/billing/**\"]\n[[requirement]]\nid = \"REQ-2\"\ntext = \"Refunds are possible.\"\npaths = [\"app/refunds/**\"]\n";

fn docs_proj(name: &str) -> PathBuf {
    let d = proj(name, &[
        ("app/billing/validate.py", "def validate(amount):\n    return amount > 0\n"),
        ("app/billing/charge.py", "from app.billing.validate import validate\n\ndef charge_card(card_number, amount):\n    if validate(amount):\n        return amount\n    return 0\n"),
        ("app/api/routes.py", "from app.billing.charge import charge_card\n\ndef pay(req):\n    return charge_card(req.card_number, req.amount)\n"),
        ("app/store/db.py", "def save(row):\n    return row\n"),
        ("tests/test_billing.py", "from app.billing.charge import charge_card\n\ndef test_charge():\n    assert charge_card(\"4111\", 5) == 5\n"),
        (".transcendence/docs.toml", DOCS_TOML),
    ]);
    run(&d, &["analyze"]);
    d
}

#[test]
fn docs_srs_frd_dfd_are_derived_from_the_index_and_say_what_they_cannot_know() {
    let d = docs_proj("dc1");
    let h = home("h30");
    let doc = |k: &str| -> String { let (c, o) = cr_in(&h, &d, &["docs", k]); assert_eq!(c, 0, "{o}"); o };
    let frd = doc("frd");
    assert!(frd.starts_with("# Demo <shop> & co: Functional Requirements Document"), "{frd}");
    assert!(frd.contains("1 test file (4 lines) are counted apart"), "tests are set apart, with the default test_paths kept although the project file names other keys:\n{frd}");
    assert!(!frd.contains("test_charge"), "test code is not a product function");
    assert!(frd.contains("| FR-2.1 | `charge_card` | function | `app/billing/charge.py:3` | 2 |"), "the most called function comes first, with where it is defined:\n{frd}");
    assert!(frd.contains("Used by: `app/api` (1)."), "{frd}");
    assert!(frd.contains("### REQ-1 (must)") && frd.contains("- `app/billing/charge.py`") && frd.contains("*(stated)*"), "{frd}");
    assert!(frd.contains("none match app/refunds/**. The requirement is stated but nothing in the index implements it."), "{frd}");
    assert!(frd.contains("## 4. Not derivable from code"));

    let srs = doc("srs");
    assert!(srs.contains("Takes payments. *(stated)*"), "{srs}");
    assert!(srs.contains("| `app/api` | `app/billing` | 1 | parsed |"), "{srs}");
    assert!(srs.contains("No rules file at") && srs.contains("no architectural constraint is enforced"), "{srs}");
    assert!(srs.contains("| REQ-2 | not given | Refunds are possible. *(stated)* |"), "{srs}");
    assert!(srs.contains("| `from app.billing.charge import charge_card` | 2 |"), "imports are listed as written, unclassified: {srs}");
    assert!(srs.contains("| `app/billing` | 2 | 8 | 2 | card |"), "a symbol with a card-like parameter name is tagged as inferred, and the table says so: {srs}");

    let dfd = doc("dfd");
    assert!(dfd.contains("External entities and data stores: not derivable"), "{dfd}");
    let (_, svg) = cr_in(&h, &d, &["docs", "dfd", "--format", "svg"]);
    assert!(svg.starts_with("<svg") && svg.contains("app/billing") && svg.contains("marker-end"), "{svg}");
    assert!(!svg.contains("<script"));
    let (_, page) = cr_in(&h, &d, &["docs", "dfd", "--format", "html"]);
    assert!(page.contains("<svg") && page.contains("<table>") && !page.contains("<script") && !page.contains("src=") && !page.contains("href="), "one self-contained page: no script, no remote file");
    assert!(page.contains("Demo &lt;shop&gt; &amp; co"), "titles are escaped: {}", &page[..400.min(page.len())]);
    assert!(!page.contains("Demo <shop>"));
    let (c, e) = cr_in(&h, &d, &["docs", "nope"]);
    assert_ne!(c, 0, "{e}");
    let empty = proj("dc2", &[("a.txt", "x")]);
    run(&empty, &["analyze"]);
    let (c, _) = cr_in(&h, &empty, &["docs", "srs"]);
    assert_ne!(c, 0, "an empty index is refused, not documented as empty");
    let bad = proj("dc3", &[("a.py", "def a():\n  pass\n"), (".transcendence/docs.toml", "component_depth = 9\n")]);
    run(&bad, &["analyze"]);
    let (c, e) = cr_in(&h, &bad, &["docs", "srs"]);
    assert_ne!(c, 0, "{e}");
}

/// Exit code and stdout, whatever the code (a failing `check` or `validate` still prints its report on stdout).
fn cr_out(h: &Path, root: &Path, args: &[&str]) -> (i32, String) {
    let o = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", h).arg("--root").arg(root).arg("--events-db").arg(h.join("ev.db")).args(args).output().unwrap();
    (o.status.code().unwrap_or(-1), String::from_utf8_lossy(&o.stdout).to_string())
}

/// Like `cr` but in a project root; returns the exit code and stdout, or stderr when it fails.
fn cr_in(h: &Path, root: &Path, args: &[&str]) -> (i32, String) {
    let o = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", h).arg("--root").arg(root).arg("--events-db").arg(h.join("ev.db")).args(args).output().unwrap();
    let code = o.status.code().unwrap_or(-1);
    (code, if code == 0 { String::from_utf8_lossy(&o.stdout).to_string() } else { String::from_utf8_lossy(&o.stderr).to_string() })
}

#[test]
fn docs_day_report_and_saving_through_the_api() {
    let h = home("h31");
    let d = docs_proj("dc4");
    let day = today();
    hk(&h, "UserPromptSubmit", r#"{"session_id":"d1","prompt":"fix the <b>login</b> | page"}"#);
    for i in 0..3 {
        hk(&h, "PreToolUse", &format!(r#"{{"session_id":"d1","tool_name":"Read","tool_input":{{"file_path":"/p/x.rs"}},"tool_use_id":"d{i}"}}"#));
        hk(&h, "PostToolUse", &format!(r#"{{"session_id":"d1","tool_name":"Read","tool_input":{{"file_path":"/p/x.rs"}},"tool_use_id":"d{i}","tool_response":{{"ok":1}}}}"#));
    }
    let (c, rep) = cr_in(&h, &d, &["docs", "day", "--day", &day]);
    assert_eq!(c, 0, "{rep}");
    assert!(rep.contains(&format!("Agent activity report, {day}")), "{rep}");
    assert!(rep.contains("| Requests | 1 |") && rep.contains("| Tool calls | 3 |"), "{rep}");
    assert!(rep.contains("fix the <b>login</b> \\| page"), "a table cell keeps the pipe escaped: {rep}");
    assert!(rep.contains("| Read | 3 | 0 |"), "{rep}");
    assert!(rep.contains("repeated_read") && rep.contains("/p/x.rs") && rep.contains("| 3 |"), "waste appears in the report: {rep}");
    let (_, page) = cr_in(&h, &d, &["docs", "day", "--day", &day, "--format", "html"]);
    assert!(page.contains("fix the &lt;b&gt;login&lt;/b&gt; | page") && !page.contains("<b>login"), "prompt text cannot inject markup into the page");
    let (c, _) = cr_in(&h, &d, &["docs", "day", "--day", "2020-01-01"]);
    assert_ne!(c, 0, "a day with nothing recorded is an error, not an empty report");
    let (c, _) = cr_in(&h, &d, &["docs", "day"]);
    assert_ne!(c, 0, "the day report needs a day");

    let got = serve_fetch_in(&h, 7957, &d, &[format!("/api/docs/srs"), format!("/api/docs/day?day={day}"), "/api/docs/zzz".into()]);
    assert!(got[0]["markdown"].as_str().unwrap().contains("Software Requirements Specification") && got[0]["html"].as_str().unwrap().contains("<html"), "{}", got[0]);
    assert!(got[1]["markdown"].as_str().unwrap().contains("| Tool calls | 3 |"));
    assert!(got[2].get("error").is_some());
    let saved = serve_post_in(&h, 7958, &d, "/api/docs/dfd?format=svg");
    let p = saved["path"].as_str().unwrap_or_else(|| panic!("{saved}"));
    assert!(p.ends_with(".transcendence/docs/dfd.svg") && fs::read_to_string(p).unwrap().starts_with("<svg"), "{saved}");
    let saved = serve_post_in(&h, 7959, &d, &format!("/api/docs/day?format=html&day={day}"));
    assert!(saved["path"].as_str().unwrap().ends_with(&format!("day-{day}.html")), "{saved}");
    let bad = serve_post_in(&h, 7960, &d, "/api/docs/srs?format=exe");
    assert!(bad["error"].as_str().unwrap().contains("unknown format"), "{bad}");
}

#[test]
fn docs_do_not_draw_flows_between_languages() {
    let h = home("h32");
    let d = proj("dc5", &[
        ("py/a.py", "def run():\n    return helper_thing()\n"),
        ("py/b.py", "def other():\n    return 1\n"),
        ("js/c.js", "function helper_thing() { return 1; }\n"),
        ("js/d.js", "function more() { return helper_thing(); }\n"),
    ]);
    run(&d, &["analyze"]);
    let (c, srs) = cr_in(&h, &d, &["docs", "srs"]);
    assert_eq!(c, 0, "{srs}");
    assert!(srs.contains("| `js` | `js` |") == false);
    let flows: Vec<&str> = srs.lines().filter(|l| l.starts_with("| `py` | `js`") || l.starts_with("| `js` | `py`")).collect();
    assert!(flows.is_empty(), "a Python call matched a JS definition by name only; it must not be a flow: {flows:?}");
}

/// One raw HTTP request; returns the status line + headers and the body.
fn raw_http(port: u16, req: &str) -> (String, String) {
    use std::io::{Read, Write};
    let mut s = std::net::TcpStream::connect(("127.0.0.1", port)).unwrap();
    s.write_all(req.as_bytes()).unwrap();
    let mut o = String::new();
    s.read_to_string(&mut o).unwrap();
    let (h, b) = o.split_once("\r\n\r\n").unwrap_or((&o, ""));
    (h.to_string(), b.to_string())
}

#[test]
fn web_dashboard_files_load_without_a_token_but_data_still_needs_one() {
    let h = home("h33");
    let root = proj("wb1", &[("a.py", "def a():\n    pass\n")]);
    let web = proj("wb2", &[("index.html", "<!doctype html><title>dash</title>"), ("main.dart.js", "console.log(1)"), ("assets/x.wasm", "\0asm"), ("secret.txt", "no")]);
    let port = 7961;
    let mut child = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", &h).env("GIT_CEILING_DIRECTORIES", env!("CARGO_TARGET_TMPDIR"))
        .args(["--root", root.to_str().unwrap(), "--events-db", h.join("ev.db").to_str().unwrap(), "serve", "--port", &port.to_string(), "--web", web.to_str().unwrap()])
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().unwrap();
    for _ in 0..50 { if std::net::TcpStream::connect(("127.0.0.1", port)).is_ok() { break; } std::thread::sleep(std::time::Duration::from_millis(100)); }
    let get = |path: &str, host: &str| raw_http(port, &format!("GET {path} HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n"));
    let me = format!("127.0.0.1:{port}");

    let (hd, body) = get("/", &me);
    assert!(hd.starts_with("HTTP/1.1 200") && hd.to_lowercase().contains("text/html") && body.contains("<title>dash</title>"), "{hd}\n{body}");
    assert!(hd.to_lowercase().contains("nosniff") && hd.to_lowercase().contains("no-cache"));
    let (hd, _) = get("/main.dart.js", &me);
    assert!(hd.starts_with("HTTP/1.1 200") && hd.to_lowercase().contains("text/javascript"), "{hd}");
    let (hd, _) = get("/assets/x.wasm", &me);
    assert!(hd.to_lowercase().contains("application/wasm"), "{hd}");
    assert!(get("/nothing.js", &me).0.starts_with("HTTP/1.1 404"));
    assert!(get("/../Cargo.toml", &me).0.starts_with("HTTP/1.1 404"), "no path traversal");
    assert!(get("/%2e%2e/secret", &me).0.starts_with("HTTP/1.1 404"));
    assert!(get("/a//b", &me).0.starts_with("HTTP/1.1 404"));
    // The Host check still applies to the page, so a DNS-rebinding page cannot load it.
    assert!(get("/", "evil.example").0.starts_with("HTTP/1.1 403"));
    // Data needs the token, and only the page's files are exempt.
    assert!(get("/api/health", &me).0.starts_with("HTTP/1.1 401"));
    let (hd, _) = raw_http(port, &format!("POST /index.html HTTP/1.1\r\nHost: {me}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"));
    assert!(hd.starts_with("HTTP/1.1 401"), "only GET of a page is exempt: {hd}");
    let tok = fs::read_to_string(h.join(".transcendence/token")).unwrap();
    let (hd, body) = raw_http(port, &format!("GET /api/health HTTP/1.1\r\nHost: {me}\r\nAuthorization: Bearer {}\r\nConnection: close\r\n\r\n", tok.trim()));
    assert!(hd.starts_with("HTTP/1.1 200") && body.contains("\"ok\":true"), "{hd}");
    let _ = child.kill();

    // `url` prints the token only after the #, and never creates an index.
    let cwd = proj("wb3", &[]);
    fs::create_dir_all(&cwd).unwrap();
    let o = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", &h).current_dir(&cwd).args(["url", "--port", "7999"]).output().unwrap();
    let u = String::from_utf8_lossy(&o.stdout);
    assert_eq!(u.trim(), format!("http://127.0.0.1:7999/#token={}", tok.trim()));
    assert!(!cwd.join(".transcendence").exists(), "asking for the address must not create an index");
    let o = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", &h).current_dir(&cwd).args(["--json", "about"]).output().unwrap();
    let v: serde_json::Value = serde_json::from_slice(&o.stdout).unwrap();
    assert_eq!((v["license"].as_str(), v["index_schema"].as_i64()), (Some("Apache-2.0"), Some(3)), "{v}");
    assert!(v["web_dashboard_included"].is_boolean() && !cwd.join(".transcendence").exists());
}

#[test]
fn every_shipped_example_is_accepted_by_the_program() {
    let ex = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples");
    let h = home("h34");
    let d = proj("ex1", &[("src/ui/a.py", "import src.data\ndef Bad():\n    pass\n"), ("src/transfer/t.py", "def move():\n    return 1\n")]);
    fs::create_dir_all(d.join(".transcendence")).unwrap();
    for f in ["budget.toml", "docs.toml", "rules.toml", "waste.toml", "prices.toml"] {
        fs::copy(ex.join(f), d.join(".transcendence").join(f)).unwrap_or_else(|e| panic!("example {f}: {e}"));
    }
    run(&d, &["analyze"]);
    let day = today();
    let got = serve_fetch_in(&h, 7962, &d, &[
        format!("/api/budgets?to={day}&days=1"), format!("/api/waste?to={day}&days=1"), format!("/api/cost?to={day}&days=1"), "/api/rules".into(),
    ]);
    for (i, what) in ["budgets", "waste", "cost", "rules"].iter().enumerate() {
        assert!(got[i].get("error").is_none() && !got[i].is_null(), "the {what} example is rejected: {}", got[i]);
    }
    assert_eq!(got[0]["budgets"].as_array().unwrap().len(), 2, "{}", got[0]);
    assert_eq!(got[3]["rules"].as_array().unwrap().len(), 3);
    assert!(got[3]["rules"].as_array().unwrap().iter().all(|r| r.get("error").is_none()), "every example rule can run: {}", got[3]);
    assert!(got[2]["prices"]["present"] == true, "{}", got[2]);
    let (c, srs) = cr_in(&h, &d, &["docs", "srs"]);
    assert_eq!(c, 0, "{srs}");
    assert!(srs.contains("Moves money between wallets. *(stated)*") && srs.contains("REQ-1"), "{srs}");
}

/// Writes a plugin folder: `files` are (path, content).
fn plugin_dir(base: &Path, name: &str, files: &[(&str, &str)]) -> PathBuf {
    let d = base.join(name);
    for (p, c) in files {
        let f = d.join(p);
        fs::create_dir_all(f.parent().unwrap()).unwrap();
        fs::write(f, c).unwrap();
    }
    d
}

fn manifest(name: &str, extra: &str) -> String { format!("name = \"{name}\"\nversion = \"1.0.0\"\napi = 1\n{extra}") }

const ONE_VIOLATION: &str = "cat >/dev/null\ntouch \"$TRANSCENDENCE_ROOT/ran.flag\"\nprintf '{\"violations\":[{\"file\":\"x.bak\",\"line\":3,\"detail\":\"backup file\"}]}'\n";

#[test]
fn plugin_checks_run_only_when_enabled_and_pinned_and_a_changed_plugin_is_disabled_again() {
    let h = home("h35");
    let root = proj("pl1", &[("a.py", "def a():\n    pass\n")]);
    run(&root, &["analyze"]);
    let plugins = h.join(".transcendence/plugins");
    let d = plugin_dir(&plugins, "baks", &[
        ("plugin.toml", &manifest("baks", "[[check]]\nid = \"no-backups\"\nrun = [\"sh\", \"check.sh\"]\nseverity = \"error\"\nmessage = \"no backups\"\n")),
        ("check.sh", ONE_VIOLATION),
    ]);
    let check = |args: &[&str]| cr_out(&h, &root, &[&["check", "--json"], args].concat());
    let flag = root.join("ran.flag");

    let (c, out) = check(&[]);
    assert_eq!(c, 0, "no rules file and the plugin is not enabled: nothing to enforce. {out}");
    assert!(!flag.exists(), "a plugin that is not enabled must not run");
    let (_, list) = cr_in(&h, &root, &["plugin", "list", "--json"]);
    let l: serde_json::Value = serde_json::from_str(&list).unwrap();
    assert_eq!((l["items"][0]["name"].as_str(), l["items"][0]["status"].as_str(), l["items"][0]["scope"].as_str()), (Some("baks"), Some("disabled"), Some("user")), "{list}");

    let (c, e) = cr_in(&h, &root, &["plugin", "enable", "baks"]);
    assert_eq!(c, 0, "{e}");
    let (c, out) = check(&[]);
    assert_eq!(c, 1, "an error-severity plugin violation blocks the check: {out}");
    let v: serde_json::Value = serde_json::from_str(&out).unwrap();
    assert_eq!(v["errors"], 1);
    assert_eq!(v["rules"][0]["id"], "plugin:baks:no-backups");
    assert_eq!((v["violations"][0]["rule"].as_str(), v["violations"][0]["file"].as_str(), v["violations"][0]["line"].as_i64()), (Some("plugin:baks:no-backups"), Some("x.bak"), Some(3)), "{out}");
    assert!(flag.exists());

    // One byte changed in the plugin's folder: it is disabled until enabled again.
    fs::remove_file(&flag).unwrap();
    fs::write(d.join("check.sh"), format!("{ONE_VIOLATION}# edited\n")).unwrap();
    let (_, list) = cr_in(&h, &root, &["plugin", "list", "--json"]);
    assert!(list.contains("\"status\": \"changed\""), "{list}");
    let (c, _) = check(&[]);
    assert_eq!(c, 0);
    assert!(!flag.exists(), "a changed plugin must not run");
    cr_in(&h, &root, &["plugin", "enable", "baks"]);
    assert_eq!(check(&[]).0, 1);
    let (c, _) = cr_in(&h, &root, &["plugin", "disable", "baks"]);
    assert_eq!(c, 0);
    fs::remove_file(&flag).unwrap();
    assert_eq!(check(&[]).0, 0);
    assert!(!flag.exists());
    assert_ne!(cr_in(&h, &root, &["plugin", "disable", "baks"]).0, 0, "disabling what is not enabled is said, not silent");
    assert_ne!(cr_in(&h, &root, &["plugin", "enable", "nope"]).0, 0);
}

#[test]
fn plugin_failures_are_reported_as_broken_rules_and_the_environment_is_scrubbed() {
    let h = home("h36");
    let root = proj("pl2", &[("a.py", "def a():\n    pass\n")]);
    run(&root, &["analyze"]);
    let base = h.join(".transcendence/plugins");
    plugin_dir(&base, "crash", &[("plugin.toml", &manifest("crash", "[[check]]\nid = \"c\"\nrun = [\"sh\", \"c.sh\"]\n")), ("c.sh", "echo 'boom: disk on fire' >&2\nexit 3\n")]);
    plugin_dir(&base, "junk", &[("plugin.toml", &manifest("junk", "[[check]]\nid = \"j\"\nrun = [\"sh\", \"j.sh\"]\n")), ("j.sh", "echo not json\n")]);
    plugin_dir(&base, "shape", &[("plugin.toml", &manifest("shape", "[[check]]\nid = \"s\"\nrun = [\"sh\", \"s.sh\"]\n")), ("s.sh", "echo '{\"violations\":[{\"file\":\"a\"}]}'\n")]);
    plugin_dir(&base, "slow", &[("plugin.toml", &manifest("slow", "[[check]]\nid = \"z\"\nrun = [\"sh\", \"z.sh\"]\n")), ("z.sh", "sleep 5\n")]);
    plugin_dir(&base, "big", &[("plugin.toml", &manifest("big", "[[check]]\nid = \"b\"\nrun = [\"sh\", \"b.sh\"]\n")), ("b.sh", "head -c 1200000 /dev/zero | tr '\\0' a\n")]);
    plugin_dir(&base, "env", &[("plugin.toml", &manifest("env", "[[check]]\nid = \"e\"\nrun = [\"sh\", \"e.sh\"]\nseverity = \"warn\"\n")),
        ("e.sh", "printf '{\"violations\":[{\"file\":\"f\",\"detail\":\"secret=%s api=%s root=%s\"}]}' \"${SECRET_TOKEN:-unset}\" \"$TRANSCENDENCE_PLUGIN_API\" \"$(basename \"$TRANSCENDENCE_ROOT\")\"\n")]);
    for n in ["crash", "junk", "shape", "slow", "big", "env"] { assert_eq!(cr_in(&h, &root, &["plugin", "enable", n]).0, 0); }
    let o = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", &h).env("SECRET_TOKEN", "hunter2").env("TRANSCENDENCE_PLUGIN_TIMEOUT_SECS", "1")
        .arg("--root").arg(&root).arg("--events-db").arg(h.join("ev.db")).args(["check", "--json"]).output().unwrap();
    assert_eq!(o.status.code(), Some(1), "broken plugins block the check, like broken rules");
    let v: serde_json::Value = serde_json::from_slice(&o.stdout).unwrap();
    assert_eq!(v["broken_rules"], 5, "{v}");
    let err = |id: &str| v["rules"].as_array().unwrap().iter().find(|r| r["id"] == id).unwrap_or_else(|| panic!("no {id}: {v}"))["error"].as_str().unwrap_or("").to_string();
    assert!(err("plugin:crash:c").contains("exited with 3") && err("plugin:crash:c").contains("boom: disk on fire"), "stderr is shown: {}", err("plugin:crash:c"));
    assert!(err("plugin:junk:j").contains("not JSON"));
    assert!(err("plugin:shape:s").contains("needs a string \"detail\""));
    assert!(err("plugin:slow:z").contains("did not finish within 1 seconds"));
    assert!(err("plugin:big:b").contains("not JSON") || err("plugin:big:b").contains("more than"), "{}", err("plugin:big:b"));
    let d = v["violations"].as_array().unwrap().iter().find(|x| x["rule"] == "plugin:env:e").unwrap()["detail"].as_str().unwrap().to_string();
    assert_eq!(d, "secret=unset api=1 root=pl2", "the parent's secrets are not passed on: {d}");
}

#[test]
fn plugin_panels_return_tables_over_the_api_and_bad_ones_say_why() {
    let h = home("h37");
    let root = proj("pl3", &[("a.py", "def a():\n    pass\n"), ("b.py", "def b():\n    pass\n")]);
    run(&root, &["analyze"]);
    let (c, o) = cr_in(&h, &root, &["plugin", "new", "tab", "--kind", "panel"]);
    assert_eq!(c, 0, "{o}");
    assert!(h.join(".transcendence/plugins/tab/plugin.toml").is_file() && h.join(".transcendence/plugins/tab/panel.sh").is_file());
    let base = h.join(".transcendence/plugins");
    plugin_dir(&base, "files", &[
        ("plugin.toml", &manifest("files", "[[panel]]\nid = \"count\"\ntitle = \"Files\"\nrun = [\"sh\", \"p.sh\"]\n\n[[panel]]\nid = \"ragged\"\ntitle = \"Ragged\"\nrun = [\"sh\", \"r.sh\"]\n")),
        ("p.sh", "n=$(cat | grep -o '\"path\"' | wc -l | tr -d ' ')\nprintf '{\"columns\":[\"What\",\"How many\"],\"rows\":[[\"files in the request\",%s],[\"truth\",true],[\"nothing\",null]]}' \"$n\"\n"),
        ("r.sh", "cat >/dev/null; echo '{\"columns\":[\"a\",\"b\"],\"rows\":[[\"only one\"]]}'\n"),
    ]);
    for n in ["tab", "files"] { assert_eq!(cr_in(&h, &root, &["plugin", "enable", n]).0, 0); }
    let (c, out) = cr_in(&h, &root, &["plugin", "run", "files", "count", "--json"]);
    assert_eq!(c, 0, "{out}");
    let t: serde_json::Value = serde_json::from_str(&out).unwrap();
    assert_eq!(t["columns"], serde_json::json!(["What", "How many"]));
    assert_eq!(t["rows"], serde_json::json!([["files in the request", "2"], ["truth", "true"], ["nothing", ""]]), "the request carries the indexed files, and cells become text: {out}");

    let got = serve_fetch_in(&h, 7963, &root, &["/api/plugins".into(), "/api/plugins/files/panels/count".into(), "/api/plugins/files/panels/ragged".into(), "/api/plugins/files/panels/none".into(), "/api/plugins/nobody/panels/x".into()]);
    let names: Vec<&str> = got[0]["items"].as_array().unwrap().iter().map(|i| i["name"].as_str().unwrap()).collect();
    assert_eq!(names, ["files", "tab"], "{}", got[0]);
    assert_eq!(got[0]["items"][0]["panels"][0]["title"], "Files");
    assert_eq!(got[1]["rows"][0][1], "2");
    assert!(got[2]["error"].as_str().unwrap().contains("row 0 has 1 cells but there are 2 columns"), "{}", got[2]);
    assert!(got[3]["error"].as_str().unwrap().contains("no panel 'none'"));
    assert!(got[4]["error"].as_str().unwrap().contains("not enabled"));
}

#[test]
fn plugins_with_bad_manifests_are_listed_with_the_reason_and_never_enabled_and_validate_runs_every_command() {
    let h = home("h38");
    let root = proj("pl4", &[("a.py", "def a():\n    pass\n")]);
    let base = h.join(".transcendence/plugins");
    plugin_dir(&base, "newer", &[("plugin.toml", "name = \"newer\"\nversion = \"1\"\napi = 2\n")]);
    plugin_dir(&base, "badname", &[("plugin.toml", &manifest("Bad Name", ""))]);
    plugin_dir(&base, "escape", &[("plugin.toml", &manifest("escape", "packs = \"../x\"\n"))]);
    plugin_dir(&base, "twin-a", &[("plugin.toml", &manifest("twin", ""))]);
    plugin_dir(&base, "twin-b", &[("plugin.toml", &manifest("twin", ""))]);
    plugin_dir(&base, "emptyrun", &[("plugin.toml", &manifest("emptyrun", "[[check]]\nid = \"a\"\nrun = []\n"))]);
    plugin_dir(&base, "garbage", &[("plugin.toml", "this is = = not toml")]);
    let (_, list) = cr_in(&h, &root, &["plugin", "list", "--json"]);
    let l: serde_json::Value = serde_json::from_str(&list).unwrap();
    let find = |dir: &str| l["items"].as_array().unwrap().iter().find(|i| i["path"].as_str().unwrap().ends_with(&format!("/{dir}"))).unwrap_or_else(|| panic!("{dir} not listed: {list}")).clone();
    assert!(find("newer")["error"].as_str().unwrap().contains("written for plugin api 2"));
    assert!(find("badname")["error"].as_str().unwrap().contains("must be 1 to 48 characters"));
    assert!(find("escape")["error"].as_str().unwrap().contains("must stay inside the plugin folder"));
    assert_eq!(find("twin-a")["status"], "disabled");
    assert!(find("twin-b")["error"].as_str().unwrap().contains("already called 'twin'"));
    assert!(find("emptyrun")["error"].as_str().unwrap().contains("empty run"));
    assert!(find("garbage")["error"].as_str().unwrap().contains("not valid"));
    for d in ["newer", "badname", "escape", "twin-b", "emptyrun", "garbage"] { assert_eq!(find(d)["status"], "invalid", "{d}"); }
    assert_ne!(cr_in(&h, &root, &["plugin", "enable", "newer"]).0, 0, "an invalid plugin cannot be enabled");

    let good = plugin_dir(&h.join("work"), "ok", &[("plugin.toml", &manifest("ok", "[[check]]\nid = \"c\"\nrun = [\"sh\", \"c.sh\"]\n\n[[panel]]\nid = \"p\"\ntitle = \"P\"\nrun = [\"sh\", \"p.sh\"]\n")), ("c.sh", "cat >/dev/null; echo '{\"violations\":[]}'\n"), ("p.sh", "cat >/dev/null; echo '{\"columns\":[\"a\"],\"rows\":[[1],[2]]}'\n")]);
    let (c, out) = cr_in(&h, &root, &["plugin", "validate", good.to_str().unwrap(), "--json"]);
    assert_eq!(c, 0, "{out}");
    let v: serde_json::Value = serde_json::from_str(&out).unwrap();
    assert_eq!((v["ok"].clone(), v["results"][0]["detail"].as_str(), v["results"][1]["detail"].as_str()), (serde_json::json!(true), Some("0 violations"), Some("2 rows")), "{out}");
    fs::write(good.join("p.sh"), "echo '{\"columns\":[]}'\n").unwrap();
    let (c, out) = cr_out(&h, &root, &["plugin", "validate", good.to_str().unwrap(), "--json"]);
    assert_eq!(c, 1, "validate fails on a bad answer: {out}");
    assert!(out.contains("at least one column") || out.contains("needs a \\\"rows\\\""), "{out}");
}

#[test]
fn plugins_can_add_language_packs_and_agent_profiles_but_only_when_enabled_and_never_from_a_project() {
    let h = home("h39");
    let root = proj("pl5", &[("a.pyx", "def a():\n    return 1\n"), ("b.py", "def b():\n    return 2\n")]);
    let base = h.join(".transcendence/plugins");
    let pack = fs::read_to_string(Path::new(env!("CARGO_MANIFEST_DIR")).join("packs/python.toml")).unwrap().replace("name = \"python\"", "name = \"pyx\"").replace("extensions = [\"py\"]", "extensions = [\"pyx\"]");
    let prof = fs::read_to_string(Path::new(env!("CARGO_MANIFEST_DIR")).join("profiles/claude-code.toml")).unwrap().replace("name = \"claude-code\"", "name = \"demo-agent\"");
    plugin_dir(&base, "more", &[("plugin.toml", &manifest("more", "packs = \"packs\"\nprofiles = \"profiles\"\n")), ("packs/pyx.toml", &pack), ("profiles/demo.toml", &prof)]);
    let files = |h: &Path, r: &Path| -> i64 { let o: serde_json::Value = serde_json::from_str(&cr_out(h, r, &["--json", "stats"]).1).unwrap(); o["files"].as_i64().unwrap() };
    assert_eq!(cr_out(&h, &root, &["analyze"]).0, 0);
    assert_eq!(files(&h, &root), 1, "only b.py is a language the program knows");
    let profiles = |h: &Path| cr(h, &["profiles", "--json"], None).1;
    assert!(!profiles(&h).contains("demo-agent"));
    assert_eq!(cr_in(&h, &root, &["plugin", "enable", "more"]).0, 0);
    fs::remove_dir_all(root.join(".transcendence")).unwrap();
    assert_eq!(cr_out(&h, &root, &["analyze"]).0, 0);
    assert_eq!(files(&h, &root), 2, "the plugin's pack teaches it .pyx once enabled");
    assert!(profiles(&h).contains("demo-agent"), "the plugin's profile is listed once enabled");

    // A plugin that lives inside a project may add checks and panels once enabled, never packs or profiles.
    let h2 = home("h40");
    let root2 = proj("pl6", &[("a.pyx", "def a():\n    return 1\n"), (".transcendence/plugins/inproj/plugin.toml", &manifest("inproj", "packs = \"packs\"\nprofiles = \"profiles\"\n")), (".transcendence/plugins/inproj/packs/pyx.toml", &pack), (".transcendence/plugins/inproj/profiles/demo.toml", &prof)]);
    let (c, o) = cr_in(&h2, &root2, &["plugin", "enable", "inproj"]);
    assert_eq!(c, 0, "{o}");
    assert_eq!(cr_out(&h2, &root2, &["analyze"]).0, 0);
    assert_eq!(files(&h2, &root2), 0, "a repository cannot teach the program a language by shipping a plugin");
    assert!(!cr(&h2, &["profiles", "--json"], None).1.contains("demo-agent"), "nor add an agent profile");
}

#[test]
fn the_example_plugins_validate_and_do_what_they_say() {
    let h = home("h41");
    let root = proj("pl7", &[("a.py", "def a():\n    pass\n\n\n"), ("b.py", "def b():\n    pass\n"), ("c.rs", "fn c() {}\n"), ("old.bak", "x"), ("notes.txt~", "y"), ("dir/\"odd\".bak", "z")]);
    cr_out(&h, &root, &["analyze"]);
    let ex = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/plugins");
    for name in ["stale-backups", "language-mix"] {
        let (c, out) = cr_out(&h, &root, &["plugin", "validate", ex.join(name).to_str().unwrap(), "--json"]);
        assert_eq!(c, 0, "{name} does not validate: {out}");
        fs::create_dir_all(h.join(".transcendence/plugins")).unwrap();
        let dest = h.join(".transcendence/plugins").join(name);
        fs::create_dir_all(&dest).unwrap();
        for f in fs::read_dir(ex.join(name)).unwrap().flatten() { fs::copy(f.path(), dest.join(f.file_name())).unwrap(); }
        assert_eq!(cr_out(&h, &root, &["plugin", "enable", name]).0, 0);
    }
    let (c, out) = cr_out(&h, &root, &["check", "--json"]);
    assert_eq!(c, 0, "warn-level violations do not block: {out}");
    let v: serde_json::Value = serde_json::from_str(&out).unwrap();
    let mut files: Vec<String> = v["violations"].as_array().unwrap().iter().map(|x| x["file"].as_str().unwrap().to_string()).collect();
    files.sort();
    assert_eq!(files, ["dir/\"odd\".bak", "notes.txt~", "old.bak"], "{out}");
    assert_eq!(v["warnings"], 3);
    let (_, t) = cr_out(&h, &root, &["plugin", "run", "language-mix", "mix", "--json"]);
    let t: serde_json::Value = serde_json::from_str(&t).unwrap();
    let mut rows: Vec<(String, String, String)> = t["rows"].as_array().unwrap().iter().map(|r| (r[0].as_str().unwrap().into(), r[1].as_str().unwrap().into(), r[2].as_str().unwrap().into())).collect();
    rows.sort();
    assert_eq!(rows, [("python".to_string(), "2".to_string(), "6".to_string()), ("rust".to_string(), "1".to_string(), "1".to_string())], "{t}");
}

#[test]
fn network_log_keeps_calls_with_bodies_unmasked() {
    let h = home("h_network");
    cr(&h, &["hook", "--profile", "claude-code", "UserPromptSubmit"], Some(r#"{"session_id":"n1","prompt":"hello net"}"#));
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let port = 21000 + (std::process::id() % 1000) as u16;
    let out = serve_fetch(&h, port, &["/api/health".to_string(), "/api/nothing".to_string(), format!("/api/day/{day}/events"),
        format!("/api/day/{day}/network"), "/api/network/1".to_string(), format!("/api/day/{day}/network?kind=hook"), format!("/api/day/{day}/network?failed=1")]);
    let all = &out[3];
    let items = all["items"].as_array().unwrap();
    assert!(items.iter().any(|i| i["kind"] == "hook" && i["method"] == "UserPromptSubmit"), "{all}");
    assert!(items.iter().any(|i| i["kind"] == "http" && i["path"] == "/api/health" && i["status"] == 200), "{all}");
    assert!(items.iter().any(|i| i["path"] == "/api/nothing" && i["status"] == 404), "{all}");
    assert!(!items.iter().any(|i| i["path"].as_str().unwrap().contains("network")), "the log's own reads are not recorded");
    assert!(items[0]["id"].as_i64() > items[items.len() - 1]["id"].as_i64(), "latest first");
    assert_eq!(out[4]["kind"], "hook");
    assert!(out[4]["req_body"].as_str().unwrap().contains("hello net"), "{}", out[4]);
    let hooks = out[5]["items"].as_array().unwrap();
    assert!(!hooks.is_empty() && hooks.iter().all(|i| i["kind"] == "hook"));
    assert!(out[6]["items"].as_array().unwrap().iter().all(|i| i["status"].as_i64().unwrap() >= 400));
}

#[test]
fn postgres_holds_a_full_copy_of_the_log_and_the_api_answers() {
    use postgres::{Client, NoTls};
    let user = std::env::var("USER").unwrap();
    let db = format!("tr_test_{}", std::process::id());
    let mut admin = Client::connect(&format!("host=localhost user={user} dbname=postgres"), NoTls).expect("a local PostgreSQL is needed for this test");
    admin.batch_execute(&format!("DROP DATABASE IF EXISTS {db}")).unwrap();
    admin.batch_execute(&format!("CREATE DATABASE {db}")).unwrap();
    let h = home("h_pg");
    cr(&h, &["hook", "--profile", "claude-code", "UserPromptSubmit"], Some(r#"{"session_id":"p1","prompt":"into postgres"}"#));
    cr(&h, &["hook", "--profile", "claude-code", "PreToolUse"], Some(r#"{"session_id":"p1","tool_name":"Bash","tool_use_id":"t1","tool_input":{"command":"ls"}}"#));
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let root = proj("pgsrv", &[("a.py", "def f():\n    pass\n")]);
    let port = 22000 + (std::process::id() % 1000) as u16;
    let mut child = Command::new(env!("CARGO_BIN_EXE_transcendence")).env("HOME", &h).env("TRANSCENDENCE_PG", format!("host=localhost user={user} dbname={db}"))
        .args(["--root", root.to_str().unwrap(), "--events-db", h.join("ev.db").to_str().unwrap(), "serve", "--port", &port.to_string()])
        .stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().unwrap();
    let tokfile = h.join(".transcendence/token");
    use std::io::{Read, Write};
    for _ in 0..50 { if tokfile.exists() && std::net::TcpStream::connect(("127.0.0.1", port)).is_ok() { break; } std::thread::sleep(std::time::Duration::from_millis(100)); }
    let token = fs::read_to_string(&tokfile).unwrap();
    let get = |path: &str| -> String {
        let mut s = std::net::TcpStream::connect(("127.0.0.1", port)).unwrap();
        write!(s, "GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nAuthorization: Bearer {}\r\nConnection: close\r\n\r\n", token.trim()).unwrap();
        let mut o = String::new();
        s.read_to_string(&mut o).unwrap();
        o.split("\r\n\r\n").nth(1).unwrap_or("").to_string()
    };
    let answer = get(&format!("/api/day/{day}/events?limit=50"));
    let mut pg = Client::connect(&format!("host=localhost user={user} dbname={db}"), NoTls).unwrap();
    let lite = rusqlite::Connection::open(h.join("ev.db")).unwrap();
    let want: i64 = lite.query_row("SELECT COUNT(*) FROM events", [], |r| r.get(0)).unwrap();
    let mut got = 0i64;
    for _ in 0..50 { got = pg.query_one("SELECT COUNT(*) FROM events", &[]).map(|r| r.get(0)).unwrap_or(-1); if got == want && want > 0 { break; } std::thread::sleep(std::time::Duration::from_millis(200)); }
    assert_eq!(got, want, "every event is in PostgreSQL");
    // A late change (the tool call finishing) reaches PostgreSQL too.
    cr(&h, &["hook", "--profile", "claude-code", "PostToolUse"], Some(r#"{"session_id":"p1","tool_name":"Bash","tool_use_id":"t1","tool_response":{"stdout":"done"}}"#));
    for _ in 0..50 {
        let open: i64 = pg.query_one("SELECT COUNT(*) FROM events WHERE done=0", &[]).map(|r| r.get(0)).unwrap_or(-1);
        let lopen: i64 = lite.query_row("SELECT COUNT(*) FROM events WHERE done=0", [], |r| r.get(0)).unwrap();
        if open == lopen { break; }
        std::thread::sleep(std::time::Duration::from_millis(200));
    }
    let a: i64 = pg.query_one("SELECT COUNT(*) FROM events WHERE done=0", &[]).unwrap().get(0);
    let b: i64 = lite.query_row("SELECT COUNT(*) FROM events WHERE done=0", [], |r| r.get(0)).unwrap();
    assert_eq!(a, b, "open tool calls agree");
    let text: String = pg.query_one("SELECT input FROM events WHERE kind='prompt'", &[]).unwrap().get(0);
    assert_eq!(text, "into postgres");
    let mut mirrored = 0i64;
    for _ in 0..50 { mirrored = pg.query_one("SELECT COUNT(*) FROM mirror WHERE key LIKE '/api/day/%'", &[]).map(|r| r.get(0)).unwrap_or(-1); if mirrored > 0 { break; } std::thread::sleep(std::time::Duration::from_millis(200)); }
    assert_eq!(mirrored, 1, "the answer the server gave is kept");
    let kept: String = pg.query_one("SELECT json FROM mirror WHERE key LIKE '/api/day/%'", &[]).unwrap().get(0);
    assert_eq!(kept.trim(), answer.trim(), "kept byte for byte");
    assert!(get("/api/health").contains("\"postgres\""), "health reports PostgreSQL");
    let _ = child.kill();
    drop(pg);
    admin.batch_execute(&format!("DROP DATABASE {db}")).unwrap();
}

#[test]
fn context_uses_comments_file_names_and_spreads_over_files() {
    let d = proj("rank1", &[
        ("pg_sync.py", "# Copies the whole log into a local PostgreSQL database.\ndef worker():\n    pass\n\ndef upsert():\n    pass\n"),
        ("noise.py", "def postgres_helper_unrelated_a():\n    pass\n"),
        ("billing.py", "def widget_a():\n    pass\n\ndef widget_b():\n    pass\n\ndef widget_c():\n    pass\n\ndef widget_d():\n    pass\n\ndef widget_e():\n    pass\n"),
        ("shop.py", "def widget_z():\n    pass\n"),
        ("invoice.py", "# Builds the invoice totals.\n\n# Adds up the tax on every line.\ndef compute():\n    pass\n"),
    ]);
    run(&d, &["analyze"]);
    // A word in a comment ("PostgreSQL") finds the code by its stem ("postgres"), even when no name has it.
    let a = run(&d, &["context", "copy log into postgres"]);
    assert!(a.lines().find(|l| l.starts_with("score=")).unwrap().contains("pg_sync.py"), "{a}");
    // A file's name counts: "invoice" finds invoice.py though no symbol there says so.
    let b = run(&d, &["context", "invoice"]);
    assert!(b.lines().find(|l| l.starts_with("score=")).unwrap().contains("invoice.py"), "{b}");
    // One file with many matches does not fill the answer: the other file shows up before its fourth symbol.
    let c = run(&d, &["context", "widget"]);
    let first4: Vec<&str> = c.lines().filter(|l| l.starts_with("score=")).take(4).collect();
    assert!(first4.iter().any(|l| l.contains("shop.py")), "{c}");
}
