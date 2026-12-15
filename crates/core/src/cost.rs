//! Cost: where the tokens went (per agent, per request, per week) and, only when the user supplies prices,
//! what they cost. Prices come from `<project>/.transcendence/prices.toml` or `~/.transcendence/prices.toml`; none are built in,
//! so without that file spend is "not available" rather than a guess. Savings versus raw reads cannot be measured
//! from the log and are listed as not available.
use crate::events::rows;
use crate::profile::home_dir;
use anyhow::Result;
use chrono::{Datelike, NaiveDate};
use rusqlite::Connection;
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap};
use std::path::Path;

const MAX_ACTORS: usize = 50;
const MAX_REQUESTS: usize = 30;

#[derive(Deserialize)]
struct Prices {
    currency: Option<String>,
    #[serde(default)]
    model: Vec<Price>,
}

/// Rates are per million tokens. `matches` is a substring of the model id; the first entry that matches wins.
#[derive(Deserialize)]
struct Price {
    matches: String,
    input: f64,
    output: f64,
    cache: Option<f64>,
}

fn load_prices(root: &Path) -> Result<Option<(Prices, String)>> {
    for p in [crate::profile::project_dir(root).join("prices.toml"), home_dir().join("prices.toml")] {
        if let Ok(text) = std::fs::read_to_string(&p) {
            let pr: Prices = toml::from_str(&text).map_err(|e| anyhow::anyhow!("{} is not valid: {e}", p.display()))?;
            return Ok(Some((pr, p.display().to_string())));
        }
    }
    Ok(None)
}

#[derive(Default, Clone)]
struct Sum { tin: i64, tout: i64, tcache: i64, events: i64, spend: f64, unpriced: i64 }

impl Sum {
    fn add(&mut self, tin: i64, tout: i64, tc: i64, cost: Option<f64>) {
        self.tin += tin; self.tout += tout; self.tcache += tc; self.events += 1;
        match cost { Some(c) => self.spend += c, None => self.unpriced += 1 }
    }
    fn json(&self, priced: bool) -> Value {
        json!({"tokens_in": self.tin, "tokens_out": self.tout, "tokens_cache": self.tcache, "events": self.events,
            "spend": if priced { json!(round(self.spend)) } else { Value::Null }, "unpriced_events": if priced { self.unpriced } else { 0 }})
    }
}

fn round(x: f64) -> f64 { (x * 1e8).round() / 1e8 }

fn week_start(day: &str) -> String {
    NaiveDate::parse_from_str(day, "%Y-%m-%d").map(|d| (d - chrono::Duration::days(d.weekday().num_days_from_monday() as i64)).format("%Y-%m-%d").to_string()).unwrap_or_default()
}

pub fn overview(c: &Connection, root: &Path, to: &str, days: i64) -> Result<Value> {
    let days = days.clamp(1, 90);
    let end = NaiveDate::parse_from_str(to, "%Y-%m-%d").map_err(|_| anyhow::anyhow!("bad day: {to}"))?;
    let (f, t) = ((end - chrono::Duration::days(days - 1)).format("%Y-%m-%d").to_string(), end.format("%Y-%m-%d").to_string());
    let prices = load_prices(root)?;
    let priced = prices.is_some();
    let cost_of = |model: &str, tin: i64, tout: i64, tc: i64| -> Option<f64> {
        let (p, _) = prices.as_ref()?;
        let m = p.model.iter().find(|m| model.contains(&m.matches))?;
        // A cache rate is only applied when the user gave one; cache tokens with no rate make the event unpriced.
        let cache = if tc > 0 { m.cache? * tc as f64 } else { 0.0 };
        Some((m.input * tin as f64 + m.output * tout as f64 + cache) / 1_000_000.0)
    };

    let evs = rows(c, "SELECT id, ts_ms, day, session, actor, COALESCE(model,'') model, COALESCE(tin,0) tin, COALESCE(tout,0) tout, COALESCE(tcache,0) tcache
        FROM events WHERE day>=?1 AND day<=?2 AND (COALESCE(tin,0)+COALESCE(tout,0)+COALESCE(tcache,0))>0 ORDER BY session, ts_ms, id", &[&f, &t])?;
    let prompts = rows(c, "SELECT id, ts_ms, day, session, substr(input,1,120) text FROM events WHERE kind='prompt' AND day>=?1 AND day<=?2 ORDER BY session, ts_ms, id", &[&f, &t])?;
    let mut by_session: HashMap<&str, Vec<&Value>> = HashMap::new();
    for p in &prompts { by_session.entry(p["session"].as_str().unwrap_or("")).or_default().push(p); }

    let mut total = Sum::default();
    let mut actors: BTreeMap<(String, String), Sum> = BTreeMap::new();
    let mut reqs: BTreeMap<i64, Sum> = BTreeMap::new();
    let mut weeks: BTreeMap<String, Sum> = BTreeMap::new();
    let mut unattributed = Sum::default();
    let mut unpriced_models: BTreeMap<String, i64> = BTreeMap::new();
    for e in &evs {
        let g = |k: &str| e[k].as_i64().unwrap_or(0);
        let (tin, tout, tc, ts) = (g("tin"), g("tout"), g("tcache"), g("ts_ms"));
        let model = e["model"].as_str().unwrap_or("");
        let cost = cost_of(model, tin, tout, tc);
        if priced && cost.is_none() { *unpriced_models.entry(if model.is_empty() { "unknown".into() } else { model.to_string() }).or_default() += 1; }
        total.add(tin, tout, tc, cost);
        actors.entry((e["session"].as_str().unwrap_or("").into(), e["actor"].as_str().unwrap_or("").into())).or_default().add(tin, tout, tc, cost);
        weeks.entry(week_start(e["day"].as_str().unwrap_or(""))).or_default().add(tin, tout, tc, cost);
        // The request is the latest prompt in the same session at or before this event.
        let pr = by_session.get(e["session"].as_str().unwrap_or("")).and_then(|v| v.iter().rev().find(|p| p["ts_ms"].as_i64().unwrap_or(0) <= ts || (p["ts_ms"].as_i64() == Some(ts) && p["id"].as_i64() <= e["id"].as_i64())));
        match pr { Some(p) => reqs.entry(p["id"].as_i64().unwrap_or(0)).or_default().add(tin, tout, tc, cost), None => unattributed.add(tin, tout, tc, cost) }
    }

    let weight = |s: &Sum| s.tin + s.tout;
    let mut actor_list: Vec<_> = actors.into_iter().collect();
    actor_list.sort_by(|a, b| weight(&b.1).cmp(&weight(&a.1)).then(a.0.cmp(&b.0)));
    let actors_total = actor_list.len();
    let actor_json: Vec<Value> = actor_list.into_iter().take(MAX_ACTORS).map(|((s, a), v)| {
        let mut j = v.json(priced);
        j["session"] = json!(s); j["actor"] = json!(a);
        j
    }).collect();
    let pinfo: HashMap<i64, &Value> = prompts.iter().filter_map(|p| p["id"].as_i64().map(|i| (i, p))).collect();
    let mut req_list: Vec<_> = reqs.into_iter().collect();
    req_list.sort_by(|a, b| weight(&b.1).cmp(&weight(&a.1)).then(a.0.cmp(&b.0)));
    let requests_total = req_list.len();
    let req_json: Vec<Value> = req_list.into_iter().take(MAX_REQUESTS).map(|(id, v)| {
        let mut j = v.json(priced);
        j["id"] = json!(id);
        j["day"] = pinfo.get(&id).map(|p| p["day"].clone()).unwrap_or(Value::Null);
        j["text"] = pinfo.get(&id).map(|p| p["text"].clone()).unwrap_or(Value::Null);
        j
    }).collect();
    let week_json: Vec<Value> = weeks.into_iter().map(|(w, v)| { let mut j = v.json(priced); j["week"] = json!(w); j }).collect();

    let prices_json = match &prices {
        Some((p, path)) => json!({"present": true, "path": path, "currency": p.currency.clone().unwrap_or_default(), "models": p.model.len()}),
        None => json!({"present": false, "path": crate::profile::project_dir(root).join("prices.toml").display().to_string()}),
    };
    Ok(json!({
        "from": f, "to": t, "days": days, "totals": total.json(priced), "prices": prices_json,
        "actors": actor_json, "actors_total": actors_total, "requests": req_json, "requests_total": requests_total,
        "unattributed": unattributed.json(priced), "weeks": week_json,
        "unpriced_models": unpriced_models.into_iter().map(|(m, n)| json!({"model": m, "events": n})).collect::<Vec<_>>(),
        "not_available": [
            "savings versus raw reads: the log does not hold what a raw read would have cost",
            "usage against a weekly cap: no source for the cap is available",
        ],
    }))
}
