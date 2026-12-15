//! Local HTTP + WebSocket API for the dashboard. Loopback only, token required, strict Origin/Host checks.
use crate::events::{self};
use crate::profile::home_dir;
use crate::query::{self, Ranking};
use anyhow::Result;
use axum::{
    extract::{ws::{Message, WebSocket, WebSocketUpgrade}, Path as AxPath, Query, State},
    http::{header, StatusCode},
    middleware::{self, Next},
    response::{IntoResponse, Json, Response},
    routing::get,
    Router,
};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Arc;

#[derive(Clone)]
struct App {
    token: Arc<String>,
    /// Serve the dashboard from this directory instead of the copy inside the binary (development).
    web_dir: Option<PathBuf>,
    port: u16,
    events_db: PathBuf,
    index_db: PathBuf,
    root: PathBuf,
    rk: Ranking,
    red: Arc<events::Redactor>,
    pg: Arc<crate::pg::Pg>,
}

/// Per-install random token stored with owner-only permissions.
pub fn token() -> Result<String> {
    let p = home_dir().join("token");
    if let Ok(t) = std::fs::read_to_string(&p) { if t.trim().len() >= 32 { return Ok(t.trim().to_string()); } }
    let mut b = [0u8; 32];
    std::io::Read::read_exact(&mut std::fs::File::open("/dev/urandom")?, &mut b)?;
    let t: String = b.iter().map(|x| format!("{x:02x}")).collect();
    std::fs::create_dir_all(home_dir())?;
    std::fs::write(&p, &t)?;
    #[cfg(unix)]
    { use std::os::unix::fs::PermissionsExt; std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o600))?; }
    Ok(t)
}

fn eq(a: &str, b: &str) -> bool {
    a.len() == b.len() && a.bytes().zip(b.bytes()).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0
}

/// Reject DNS-rebinding (Host) and cross-site (Origin) requests, then require the token.
async fn guard(State(app): State<App>, req: axum::extract::Request, next: Next) -> Response {
    let h = req.headers();
    let host_ok = h.get(header::HOST).and_then(|v| v.to_str().ok()).is_some_and(|v| v == format!("127.0.0.1:{}", app.port) || v == format!("localhost:{}", app.port));
    if !host_ok { return (StatusCode::FORBIDDEN, "bad host").into_response(); }
    // The dashboard's own files hold no data and the token travels in the URL fragment (never sent to a server), so the
    // page loads without one; every request for data still needs it.
    if !req.uri().path().starts_with("/api/") && matches!(*req.method(), axum::http::Method::GET | axum::http::Method::HEAD) { return next.run(req).await; }
    if let Some(o) = h.get(header::ORIGIN).and_then(|v| v.to_str().ok()) {
        let ok = o == format!("http://127.0.0.1:{}", app.port) || o == format!("http://localhost:{}", app.port);
        if !ok { return (StatusCode::FORBIDDEN, "bad origin").into_response(); }
    }
    let q: HashMap<String, String> = req.uri().query().map(|q| url_pairs(q)).unwrap_or_default();
    let supplied = h.get(header::AUTHORIZATION).and_then(|v| v.to_str().ok()).and_then(|v| v.strip_prefix("Bearer ")).map(|s| s.to_string()).or_else(|| q.get("token").cloned()).unwrap_or_default();
    if !eq(&supplied, &app.token) { return (StatusCode::UNAUTHORIZED, "token required").into_response(); }
    next.run(req).await
}

fn url_pairs(q: &str) -> HashMap<String, String> {
    q.split('&').filter_map(|p| p.split_once('=')).map(|(k, v)| (k.to_string(), v.to_string())).collect()
}

fn err(e: anyhow::Error) -> Response { (StatusCode::BAD_REQUEST, Json(json!({"error": e.to_string()}))).into_response() }

async fn blocking<F: FnOnce() -> Result<Value> + Send + 'static>(f: F) -> Response {
    match tokio::task::spawn_blocking(f).await {
        Ok(Ok(v)) => Json(v).into_response(),
        Ok(Err(e)) => err(e),
        Err(e) => err(e.into()),
    }
}

/// `last_event_id` lets a client start (or resume) the live feed with no gap and no duplicates.
async fn health(State(a): State<App>) -> Response {
    blocking(move || Ok(json!({"ok": true, "version": env!("CARGO_PKG_VERSION"), "last_event_id": events::max_id(&events::open(&a.events_db)?)?, "postgres": a.pg.status()}))).await
}

async fn calendar(State(a): State<App>) -> Response { blocking(move || events::calendar(&events::open(&a.events_db)?)).await }
async fn day(State(a): State<App>, AxPath(d): AxPath<String>) -> Response { blocking(move || events::day_summary(&events::open(&a.events_db)?, &d)).await }
async fn day_events(State(a): State<App>, AxPath(d): AxPath<String>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || {
        let num = |k: &str| q.get(k).and_then(|v| v.parse::<i64>().ok());
        let after = match (num("after_ts"), num("after_id")) { (Some(t), Some(i)) => Some((t, i)), _ => None };
        let f = events::ListFilter {
            session: q.get("session").map(|s| s.as_str()),
            kind: q.get("kind").map(|s| s.as_str()),
            actor: q.get("actor").map(|s| s.as_str()),
            from_ms: num("from_ms"),
            to_ms: num("to_ms"),
            after,
            limit: num("limit").unwrap_or(500),
            newest_first: q.get("order").map(|o| o == "desc").unwrap_or(false),
            with_text: q.get("has_text").map(|o| o == "1").unwrap_or(false),
        };
        events::list(&events::open(&a.events_db)?, &d, &f)
    }).await
}
async fn event(State(a): State<App>, AxPath(id): AxPath<i64>) -> Response {
    match tokio::task::spawn_blocking(move || events::get(&events::open(&a.events_db)?, id)).await {
        Ok(Ok(Some(v))) => Json(v).into_response(),
        Ok(Ok(None)) => (StatusCode::NOT_FOUND, Json(json!({"error": "no such event"}))).into_response(),
        Ok(Err(e)) => err(e),
        Err(e) => err(e.into()),
    }
}
async fn day_requests(State(a): State<App>, AxPath(d): AxPath<String>) -> Response { blocking(move || events::requests(&events::open(&a.events_db)?, &d)).await }
async fn request(State(a): State<App>, AxPath(id): AxPath<i64>) -> Response {
    match tokio::task::spawn_blocking(move || events::request(&events::open(&a.events_db)?, id)).await {
        Ok(Ok(Some(v))) => Json(v).into_response(),
        Ok(Ok(None)) => (StatusCode::NOT_FOUND, Json(json!({"error": "no such request"}))).into_response(),
        Ok(Err(e)) => err(e),
        Err(e) => err(e.into()),
    }
}
async fn day_tree(State(a): State<App>, AxPath(d): AxPath<String>) -> Response { blocking(move || events::tree(&events::open(&a.events_db)?, &d)).await }
async fn day_hours(State(a): State<App>, AxPath(d): AxPath<String>) -> Response { blocking(move || events::hours(&events::open(&a.events_db)?, &d)).await }
async fn day_actors(State(a): State<App>, AxPath(d): AxPath<String>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || events::actors(&events::open(&a.events_db)?, &d, q.get("limit").and_then(|l| l.parse().ok()).unwrap_or(200))).await
}
async fn ledger(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    let to = q.get("to").cloned().unwrap_or_else(|| events::local_day(chrono::Utc::now().timestamp_millis()));
    let days = q.get("days").and_then(|l| l.parse().ok()).unwrap_or(7);
    blocking(move || events::ledger(&events::open(&a.events_db)?, &to, days)).await
}
async fn history_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    let n = |k: &str, d: usize| q.get(k).and_then(|v| v.parse::<usize>().ok()).unwrap_or(d);
    let (limit, depth, budget) = (n("limit", crate::history::DEFAULT_COMMITS), n("depth", 2), n("budget", crate::history::DEFAULT_BUDGET));
    blocking(move || crate::history::history(&a.root, &crate::lang::Registry::load(None)?, limit, depth, budget)).await
}
async fn sessions_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    let limit = q.get("limit").and_then(|v| v.parse::<i64>().ok()).unwrap_or(30);
    blocking(move || crate::compare::sessions(&events::open(&a.events_db)?, limit)).await
}
async fn compare_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    let (x, y) = (q.get("a").cloned().unwrap_or_default(), q.get("b").cloned().unwrap_or_default());
    blocking(move || crate::compare::compare(&events::open(&a.events_db)?, &a.root, &x, &y)).await
}
async fn tools_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    let (to, days) = (q.get("to").cloned().unwrap_or_default(), q.get("days").and_then(|v| v.parse::<i64>().ok()).unwrap_or(7));
    blocking(move || crate::tools::overview(&events::open(&a.events_db)?, &to, days)).await
}
async fn tool_calls_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    let (name, to) = (q.get("name").cloned().unwrap_or_default(), q.get("to").cloned().unwrap_or_default());
    let (days, limit) = (q.get("days").and_then(|v| v.parse::<i64>().ok()).unwrap_or(7), q.get("limit").and_then(|v| v.parse::<i64>().ok()).unwrap_or(50));
    blocking(move || crate::tools::calls(&events::open(&a.events_db)?, &name, &to, days, limit)).await
}
async fn hooks_config_ep() -> Response { blocking(move || crate::hooks::config()).await }
async fn hooks_firings_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    let (to, days) = (q.get("to").cloned().unwrap_or_default(), q.get("days").and_then(|v| v.parse::<i64>().ok()).unwrap_or(7));
    let limit = q.get("limit").and_then(|v| v.parse::<i64>().ok()).unwrap_or(50);
    blocking(move || crate::hooks::firings(&events::open(&a.events_db)?, &to, days, limit)).await
}
async fn day_code(State(a): State<App>, AxPath(d): AxPath<String>) -> Response { blocking(move || crate::code::day(&events::open(&a.events_db)?, &a.root, &d)).await }
async fn background_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || {
        let days = q.get("days").and_then(|v| v.parse().ok()).unwrap_or(7);
        let to = q.get("to").cloned().unwrap_or_else(|| chrono::Local::now().format("%Y-%m-%d").to_string());
        crate::background::overview(&events::open(&a.events_db)?, &to, days)
    }).await
}
async fn cost_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || {
        let days = q.get("days").and_then(|v| v.parse().ok()).unwrap_or(7);
        let to = q.get("to").cloned().unwrap_or_else(|| chrono::Local::now().format("%Y-%m-%d").to_string());
        crate::cost::overview(&events::open(&a.events_db)?, &a.root, &to, days)
    }).await
}
async fn environment_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || {
        let days = q.get("days").and_then(|v| v.parse().ok()).unwrap_or(7);
        let to = q.get("to").cloned().unwrap_or_else(|| chrono::Local::now().format("%Y-%m-%d").to_string());
        crate::environment::overview(&events::open(&a.events_db)?, &a.root, &to, days)
    }).await
}
async fn agents_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || {
        let days = q.get("days").and_then(|v| v.parse().ok()).unwrap_or(7);
        let to = q.get("to").cloned().unwrap_or_else(|| chrono::Local::now().format("%Y-%m-%d").to_string());
        crate::agents::overview(&events::open(&a.events_db)?, &a.root, &to, days)
    }).await
}
async fn waste_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || {
        let days = q.get("days").and_then(|v| v.parse().ok()).unwrap_or(7);
        let to = q.get("to").cloned().unwrap_or_else(|| chrono::Local::now().format("%Y-%m-%d").to_string());
        crate::waste::overview(&events::open(&a.events_db)?, &a.root, &to, days)
    }).await
}
async fn budgets_ep(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || {
        let days = q.get("days").and_then(|v| v.parse().ok()).unwrap_or(7);
        let to = q.get("to").cloned().unwrap_or_else(|| chrono::Local::now().format("%Y-%m-%d").to_string());
        crate::budget::overview(&events::open(&a.events_db)?, &a.root, &to, days)
    }).await
}
async fn docs_ep(State(a): State<App>, AxPath(kind): AxPath<String>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || {
        let ix = crate::store::open(&a.index_db)?;
        Ok(crate::docs::to_json(&crate::docs::make(Some(&ix), &events::open(&a.events_db)?, &a.root, &kind, q.get("day").map(|s| s.as_str()))?))
    }).await
}
/// Writes the document under `<root>/.transcendence/docs/` and says where. A POST because it changes files.
async fn docs_save_ep(State(a): State<App>, AxPath(kind): AxPath<String>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || {
        let ix = crate::store::open(&a.index_db)?;
        let day = q.get("day").map(|s| s.as_str());
        let d = crate::docs::make(Some(&ix), &events::open(&a.events_db)?, &a.root, &kind, day)?;
        let path = crate::docs::save(&d, &a.root, q.get("format").map(|s| s.as_str()).unwrap_or("md"), day)?;
        Ok(json!({"path": path}))
    }).await
}
async fn plugins_ep(State(a): State<App>) -> Response { blocking(move || Ok(crate::plugins::list(&a.root))).await }
async fn plugin_panel_ep(State(a): State<App>, AxPath((name, id)): AxPath<(String, String)>) -> Response {
    blocking(move || {
        let ix = crate::store::open(&a.index_db).ok();
        crate::plugins::panel(ix.as_ref(), &a.root, &name, &id)
    }).await
}
async fn core_ep(State(a): State<App>) -> Response { blocking(move || crate::health::report(&a.events_db, &a.index_db, &a.root, a.port)).await }
async fn rules_check(State(a): State<App>) -> Response { blocking(move || crate::rules::check(&crate::store::open(&a.index_db)?, &a.root)).await }
async fn day_security(State(a): State<App>, AxPath(d): AxPath<String>) -> Response { blocking(move || crate::security::day(&events::open(&a.events_db)?, &a.root, &d)).await }
async fn code_security(State(a): State<App>) -> Response { blocking(move || crate::security::code_tags(&crate::store::open(&a.index_db)?, &a.root)).await }
async fn day_radar(State(a): State<App>, AxPath(d): AxPath<String>) -> Response { blocking(move || crate::radar::radar(&crate::store::open(&a.index_db)?, &events::open(&a.events_db)?, &a.root, &d)).await }
async fn running(State(a): State<App>) -> Response {
    blocking(move || events::running(&events::open(&a.events_db)?, chrono::Utc::now().timestamp_millis(), 600_000)).await
}
async fn code_stats(State(a): State<App>) -> Response { blocking(move || query::stats(&crate::store::open(&a.index_db)?)).await }
async fn code_context(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || query::context(&crate::store::open(&a.index_db)?, q.get("task").map(|s| s.as_str()).unwrap_or(""), 20, &a.rk)).await
}
async fn code_impact(State(a): State<App>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || query::impact(&crate::store::open(&a.index_db)?, q.get("symbol").map(|s| s.as_str()).unwrap_or(""), 4, q.get("all").is_some())).await
}

/// Live feed: pushes events newer than `after` (event id), then polls the log. Clients catch up by id after a gap.
async fn stream(State(a): State<App>, Query(q): Query<HashMap<String, String>>, ws: WebSocketUpgrade) -> Response {
    let after: i64 = q.get("after").and_then(|s| s.parse().ok()).unwrap_or(-1);
    let conn = format!("ws-{}", crate::network::now_ms());
    ws.on_upgrade(move |s| feed(s, a, after, conn))
}

async fn feed(mut s: WebSocket, a: App, mut after: i64, conn: String) {
    let started = crate::network::now_ms();
    let mut tick = tokio::time::interval(std::time::Duration::from_millis(400));
    loop {
        tokio::select! {
            _ = tick.tick() => {
                let (db, from) = (a.events_db.clone(), after);
                let rows = tokio::task::spawn_blocking(move || events::since(&events::open(&db)?, from, 200)).await;
                if let Ok(Ok(rows)) = rows {
                    if from < 0 && rows.is_empty() { after = events::max_id(&events::open(&a.events_db).unwrap()).unwrap_or(0); }
                    for r in rows {
                        after = after.max(r["id"].as_i64().unwrap_or(after));
                        let text = r.to_string();
                        frame(&a, &conn, "SEND", &text, 0);
                        if s.send(Message::Text(text.into())).await.is_err() { frame(&a, &conn, "CLOSE", "", crate::network::now_ms() - started); return; }
                    }
                }
            }
            m = s.recv() => {
                match m {
                    Some(Ok(Message::Text(t))) => frame(&a, &conn, "RECV", t.as_str(), 0),
                    None | Some(Err(_)) | Some(Ok(Message::Close(_))) => { frame(&a, &conn, "CLOSE", "", crate::network::now_ms() - started); return; }
                    _ => {}
                }
            }
        }
    }
}

pub async fn run(port: u16, events_db: PathBuf, index_db: PathBuf, root: PathBuf, rk: Ranking, web_dir: Option<PathBuf>) -> Result<()> {
    let pg = Arc::new(crate::pg::start(events_db.clone()));
    let app = App { token: Arc::new(token()?), web_dir, port, events_db, index_db, root, rk, red: Arc::new(events::Redactor::load(Some(&home_dir()))?), pg };
    let _ = &app.root;
    let app_has_web = app.web_dir.is_some() || !web::FILES.is_empty();
    let r = Router::new()
        .route("/api/health", get(health))
        .route("/api/calendar", get(calendar))
        .route("/api/day/{d}", get(day))
        .route("/api/day/{d}/events", get(day_events))
        .route("/api/day/{d}/actors", get(day_actors))
        .route("/api/day/{d}/hours", get(day_hours))
        .route("/api/day/{d}/tree", get(day_tree))
        .route("/api/day/{d}/requests", get(day_requests))
        .route("/api/request/{id}", get(request))
        .route("/api/event/{id}", get(event))
        .route("/api/ledger", get(ledger))
        .route("/api/rules", get(rules_check))
        .route("/api/hooks/config", get(hooks_config_ep))
        .route("/api/hooks/firings", get(hooks_firings_ep))
        .route("/api/tools", get(tools_ep))
        .route("/api/tool-calls", get(tool_calls_ep))
        .route("/api/sessions", get(sessions_ep))
        .route("/api/compare", get(compare_ep))
        .route("/api/history", get(history_ep))
        .route("/api/core", get(core_ep))
        .route("/api/cost", get(cost_ep))
        .route("/api/environment", get(environment_ep))
        .route("/api/agents", get(agents_ep))
        .route("/api/waste", get(waste_ep))
        .route("/api/budgets", get(budgets_ep))
        .route("/api/plugins", get(plugins_ep))
        .route("/api/plugins/{name}/panels/{id}", get(plugin_panel_ep))
        .route("/api/docs/{kind}", get(docs_ep).post(docs_save_ep))
        .route("/api/background", get(background_ep))
        .route("/api/day/{d}/code", get(day_code))
        .route("/api/day/{d}/security", get(day_security))
        .route("/api/security/code", get(code_security))
        .route("/api/day/{d}/radar", get(day_radar))
        .route("/api/running", get(running))
        .route("/api/code/stats", get(code_stats))
        .route("/api/code/context", get(code_context))
        .route("/api/code/impact", get(code_impact))
        .route("/api/stream", get(stream))
        .route("/api/day/{d}/network", get(network_list))
        .route("/api/network/{id}", get(network_get))
        .fallback(static_ep)
        .layer(middleware::from_fn_with_state(app.clone(), guard))
        .layer(middleware::from_fn_with_state(app.clone(), net_log))
        .with_state(app);
    let l = tokio::net::TcpListener::bind(("127.0.0.1", port)).await?;
    eprintln!("transcendence API on http://127.0.0.1:{port} (token: {})", home_dir().join("token").display());
    eprintln!("dashboard: {}; `transcendence url` prints the address with the token", if app_has_web { format!("http://127.0.0.1:{port}/") } else { "not included in this build".into() });
    axum::serve(l, r).await?;
    Ok(())
}

mod web {
    include!(concat!(env!("OUT_DIR"), "/web_bundle.rs"));
}

pub fn has_embedded_web() -> bool { !web::FILES.is_empty() }

fn mime(path: &str) -> &'static str {
    match path.rsplit('.').next().unwrap_or("") {
        "html" => "text/html; charset=utf-8",
        "js" | "mjs" => "text/javascript; charset=utf-8",
        "json" | "map" => "application/json",
        "css" => "text/css; charset=utf-8",
        "wasm" => "application/wasm",
        "png" => "image/png",
        "svg" => "image/svg+xml",
        "ico" => "image/x-icon",
        "otf" => "font/otf",
        "ttf" => "font/ttf",
        "woff2" => "font/woff2",
        "txt" => "text/plain; charset=utf-8",
        _ => "application/octet-stream",
    }
}

/// The dashboard's own files: from `--web <dir>` when given, otherwise the copy embedded in the binary.
async fn static_ep(State(a): State<App>, uri: axum::http::Uri) -> Response {
    let rel = uri.path().trim_start_matches('/');
    let rel = if rel.is_empty() { "index.html" } else { rel };
    if rel.split('/').any(|s| s == ".." || s.is_empty() || s.contains('\\')) { return (StatusCode::NOT_FOUND, "not found").into_response(); }
    let body: Option<Vec<u8>> = match &a.web_dir {
        Some(d) => std::fs::read(d.join(rel)).ok(),
        None => web::FILES.iter().find(|(n, _)| *n == rel).map(|(_, b)| b.to_vec()),
    };
    match body {
        Some(b) => ([(header::CONTENT_TYPE, mime(rel)), (header::CACHE_CONTROL, "no-cache"), (header::X_CONTENT_TYPE_OPTIONS, "nosniff")], b).into_response(),
        None if a.web_dir.is_none() && web::FILES.is_empty() => (StatusCode::NOT_FOUND, "this build of transcendence has no web dashboard; use the desktop app, or the API at /api").into_response(),
        None => (StatusCode::NOT_FOUND, "not found").into_response(),
    }
}

/// Store one WebSocket frame (or the close) without holding up the connection.
fn frame(a: &App, conn: &str, dir: &str, text: &str, ms: i64) {
    let (db, red) = (a.events_db.clone(), a.red.clone());
    let rec = crate::network::Rec { kind: "ws", method: dir.into(), path: "/api/stream".into(), conn: conn.into(), ms,
        resp_bytes: if dir == "SEND" { text.len() as i64 } else { 0 }, req_bytes: if dir == "RECV" { text.len() as i64 } else { 0 },
        resp_body: if dir == "SEND" { text.into() } else { String::new() }, req_body: if dir == "RECV" { text.into() } else { String::new() },
        note: if dir == "CLOSE" { "connection closed".into() } else { String::new() }, ..Default::default() };
    tokio::task::spawn_blocking(move || { if let Ok(c) = events::open(&db) { let _ = crate::network::record(&c, &red, &rec, crate::network::now_ms()); } });
}

/// Record every request that reaches the server, rejected ones included. The network log's own reads are left out
/// so looking at the log does not grow it.
async fn net_log(State(a): State<App>, req: axum::extract::Request, next: Next) -> Response {
    use crate::network::{headers_json, query_masked, Rec};
    let started = std::time::Instant::now();
    let ts = crate::network::now_ms();
    let (method, path) = (req.method().to_string(), req.uri().path().to_string());
    if path.contains("/network") { return next.run(req).await; }
    let query = query_masked(req.uri().query().unwrap_or(""));
    let is_api = path.starts_with("/api/");
    let (parts, body) = req.into_parts();
    let req_headers = headers_json(&parts.headers);
    let (req_bytes, req) = if is_api {
        match axum::body::to_bytes(body, 16 << 20).await {
            Ok(b) => (b.clone(), axum::extract::Request::from_parts(parts, axum::body::Body::from(b))),
            Err(_) => return (StatusCode::PAYLOAD_TOO_LARGE, "request too large").into_response(),
        }
    } else { (Default::default(), axum::extract::Request::from_parts(parts, body)) };
    let resp = next.run(req).await;
    let status = resp.status().as_u16() as i64;
    let (rparts, rbody) = resp.into_parts();
    let resp_headers = headers_json(&rparts.headers);
    let upgrade = status == 101;
    let (resp_bytes, resp) = if is_api && !upgrade {
        match axum::body::to_bytes(rbody, 256 << 20).await {
            Ok(b) => (b.clone(), Response::from_parts(rparts, axum::body::Body::from(b))),
            Err(_) => return (StatusCode::INTERNAL_SERVER_ERROR, "response too large").into_response(),
        }
    } else { (Default::default(), Response::from_parts(rparts, rbody)) };
    let rec = Rec { kind: if upgrade { "ws" } else { "http" }, method, path, query, status: Some(status), ms: started.elapsed().as_millis() as i64,
        req_bytes: req_bytes.len() as i64, resp_bytes: resp_bytes.len() as i64, req_headers, resp_headers,
        req_body: String::from_utf8_lossy(&req_bytes).into_owned(), resp_body: String::from_utf8_lossy(&resp_bytes).into_owned(),
        note: if upgrade { "WebSocket opened".into() } else if !is_api { "dashboard file: body not stored".into() } else { String::new() }, ..Default::default() };
    if is_api && !upgrade && rec.method == "GET" && status == 200 && !rec.path.ends_with("/health") {
        let q: Vec<&str> = rec.query.split('&').filter(|p| !p.starts_with("token=") && !p.is_empty()).collect();
        a.pg.mirror(if q.is_empty() { rec.path.clone() } else { format!("{}?{}", rec.path, q.join("&")) }, rec.resp_body.clone(), ts);
    }
    let (db, red) = (a.events_db.clone(), a.red.clone());
    tokio::task::spawn_blocking(move || { if let Ok(c) = events::open(&db) { let _ = crate::network::record(&c, &red, &rec, ts); } });
    resp
}

async fn network_list(State(a): State<App>, AxPath(d): AxPath<String>, Query(q): Query<HashMap<String, String>>) -> Response {
    blocking(move || {
        let f = crate::network::Filter {
            kind: q.get("kind").map(|s| s.as_str()).filter(|s| !s.is_empty()),
            q: q.get("q").map(|s| s.as_str()).filter(|s| !s.is_empty()),
            failed: q.get("failed").map(|v| v == "1").unwrap_or(false),
            after_id: q.get("after_id").and_then(|v| v.parse().ok()),
            limit: q.get("limit").and_then(|v| v.parse().ok()).unwrap_or(200),
            newest_first: q.get("order").map(|o| o == "desc").unwrap_or(true),
        };
        crate::network::list(&events::open(&a.events_db)?, &d, &f)
    }).await
}
async fn network_get(State(a): State<App>, AxPath(id): AxPath<i64>) -> Response { blocking(move || crate::network::get(&events::open(&a.events_db)?, id)).await }
