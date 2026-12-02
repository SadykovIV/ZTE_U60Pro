//! Saved profile selectors. A preset is a name filter plus one selection mode:
//! a manual choice, a failover order, or an automatic lowest-latency choice.
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::io::{Read, Write};
use std::os::unix::fs::DirBuilderExt;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Duration;

use crate::profile;
use crate::profile::Result;

pub const PRESET_LIMIT: usize = 32;
pub const CANDIDATE_LIMIT: usize = 64;
pub const TERM_LIMIT: usize = 16;
pub const TERM_LENGTH: usize = 64;
pub const DEFAULT_INTERVAL: u64 = 300;
pub const PING_TTL: u64 = 300;
pub const DEFAULT_TEST_URL: &str = "https://www.gstatic.com/generate_204";
pub const SOCKET: &str = "/data/zte-vpn/core.sock";
const GROUP: &str = "PRESET";
const FILE_LIMIT: u64 = 128 * 1024;
const VISIBLE_FILE: &str = "presets-visible";
const PING_CACHE_FILE: &str = "ping-cache.json";
const PING_CACHE_LIMIT: u64 = 1024 * 1024;
const PING_CACHE_RETAIN: u64 = 3600;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Mode {
    #[default]
    Manual,
    Ordered,
    Fastest,
}

impl Mode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Manual => "manual",
            Self::Ordered => "ordered",
            Self::Fastest => "fastest",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Preset {
    pub id: String,
    pub name: String,
    pub include: Vec<String>,
    pub exclude: Vec<String>,
    pub mode: Mode,
    pub order: Vec<String>,
    pub test_url: String,
    pub interval: u64,
}

/// A validated preset before it receives an id.
pub struct Input {
    pub name: String,
    pub include: Vec<String>,
    pub exclude: Vec<String>,
    pub mode: Mode,
    pub order: Vec<String>,
    pub test_url: Option<String>,
    pub interval: Option<u64>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Store {
    pub schema_version: u32,
    pub presets: Vec<Preset>,
    #[serde(default)]
    pub active: String,
    #[serde(default)]
    pub selection: BTreeMap<String, String>,
    #[serde(default)]
    pub ping: Option<PingReport>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PingReport {
    pub preset_id: String,
    pub at: u64,
    pub test_url: String,
    pub results: Vec<PingResult>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PingResult {
    pub id: String,
    pub name: String,
    pub ok: bool,
    pub delay_ms: u64,
    pub code: String,
}

fn term(value: &str) -> Result<String> {
    let value = value.trim();
    if value.is_empty() || value.chars().count() > TERM_LENGTH || value.chars().any(char::is_control) {
        return Err("VPN_INVALID_NAME");
    }
    Ok(value.into())
}

fn terms(values: Vec<String>) -> Result<Vec<String>> {
    if values.len() > TERM_LIMIT {
        return Err("VPN_INVALID_REQUEST");
    }
    let mut result = Vec::new();
    for value in values {
        let value = term(&value)?;
        if !result.contains(&value) {
            result.push(value);
        }
    }
    Ok(result)
}

fn test_url(value: &str) -> Result<String> {
    let value = value.trim();
    if value.is_empty() || value.len() > 2048 || value.chars().any(char::is_control) {
        return Err("VPN_PRESET_TEST_URL");
    }
    crate::subscription::host(value).map_err(|_| "VPN_PRESET_TEST_URL")?;
    Ok(value.into())
}

pub fn build(input: Input, id: Option<&str>) -> Result<Preset> {
    let name = profile::name(&input.name)?;
    let include = terms(input.include)?;
    let exclude = terms(input.exclude)?;
    if input.order.len() > CANDIDATE_LIMIT {
        return Err("VPN_INVALID_REQUEST");
    }
    let mut order = Vec::new();
    for value in input.order {
        if !profile::valid_id(&value) {
            return Err("VPN_INVALID_PROFILE_ID");
        }
        if !order.contains(&value) {
            order.push(value);
        }
    }
    if input.mode != Mode::Manual {
        order.clear();
    }
    let test_url = test_url(input.test_url.as_deref().unwrap_or(DEFAULT_TEST_URL))?;
    let interval = input.interval.unwrap_or(DEFAULT_INTERVAL);
    if !(60..=3600).contains(&interval) {
        return Err("VPN_PRESET_INTERVAL");
    }
    let id = match id {
        Some(value) if profile::valid_id(value) => value.into(),
        Some(_) => return Err("VPN_INVALID_PROFILE_ID"),
        None => crate::new_id()?,
    };
    Ok(Preset { id, name, include, exclude, mode: input.mode, order, test_url, interval })
}

fn check_store(store: &Store) -> Result<()> {
    if store.schema_version != 1 || store.presets.len() > PRESET_LIMIT {
        return Err("VPN_INVALID_STATE");
    }
    let mut ids = BTreeSet::new();
    for preset in &store.presets {
        if !profile::valid_id(&preset.id)
            || !ids.insert(preset.id.as_str())
            || profile::name(&preset.name).is_err()
            || preset.include.len() > TERM_LIMIT
            || preset.exclude.len() > TERM_LIMIT
            || preset.order.len() > CANDIDATE_LIMIT
            || !(60..=3600).contains(&preset.interval)
            || test_url(&preset.test_url).is_err()
        {
            return Err("VPN_INVALID_STATE");
        }
        for value in preset.include.iter().chain(preset.exclude.iter()) {
            if term(value).ok().as_deref() != Some(value.as_str()) {
                return Err("VPN_INVALID_STATE");
            }
        }
        let mut ordered = BTreeSet::new();
        for value in &preset.order {
            if !profile::valid_id(value) || !ordered.insert(value.as_str()) {
                return Err("VPN_INVALID_STATE");
            }
        }
    }
    if !store.active.is_empty() && !ids.contains(store.active.as_str()) {
        return Err("VPN_INVALID_STATE");
    }
    for (preset, profile) in &store.selection {
        if !ids.contains(preset.as_str()) || !profile::valid_id(profile) {
            return Err("VPN_INVALID_STATE");
        }
    }
    if let Some(ping) = &store.ping {
        if !ids.contains(ping.preset_id.as_str())
            || ping.results.len() > CANDIDATE_LIMIT
            || ping.at == 0
            || test_url(&ping.test_url).is_err()
        {
            return Err("VPN_INVALID_STATE");
        }
        for result in &ping.results {
            if !profile::valid_id(&result.id) || result.name.chars().count() > 256 || result.delay_ms > 600_000 {
                return Err("VPN_INVALID_STATE");
            }
        }
    }
    Ok(())
}

pub fn load() -> Result<Store> {
    let file = crate::path("presets.json");
    match std::fs::symlink_metadata(&file) {
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(Store { schema_version: 1, ..Store::default() }),
        Err(_) => Err("VPN_INVALID_STATE"),
        Ok(metadata) if !metadata.is_file() => Err("VPN_INVALID_STATE"),
        Ok(_) => {
            let store: Store = serde_json::from_slice(&crate::read(&file, FILE_LIMIT)?)
                .map_err(|_| "VPN_INVALID_STATE")?;
            check_store(&store)?;
            Ok(store)
        }
    }
}

pub fn save(store: &Store) -> Result<()> {
    check_store(store)?;
    let bytes = serde_json::to_vec(store).map_err(|_| "VPN_WRITE_FAILED")?;
    if bytes.len() as u64 > FILE_LIMIT {
        return Err("VPN_WRITE_FAILED");
    }
    crate::atomic(&crate::path("presets.json"), &bytes)
}

fn visible_from_bytes(bytes: &[u8]) -> bool {
    bytes != b"0" && bytes != b"0\n"
}

/// Missing or unreadable setting is fail-open: the launcher shows the group.
pub fn launcher_visible() -> bool {
    let file = crate::path(VISIBLE_FILE);
    match std::fs::symlink_metadata(&file) {
        Ok(metadata) if metadata.is_file() => crate::read(&file, 8)
            .map(|bytes| visible_from_bytes(&bytes))
            .unwrap_or(true),
        _ => true,
    }
}

pub fn set_launcher_visible(visible: bool) -> Result<()> {
    crate::atomic(
        &crate::path(VISIBLE_FILE),
        if visible { b"1\n" } else { b"0\n" },
    )
}

impl Store {
    pub fn find(&self, id: &str) -> Result<&Preset> {
        if !profile::valid_id(id) {
            return Err("VPN_PRESET_NOT_FOUND");
        }
        self.presets.iter().find(|preset| preset.id == id).ok_or("VPN_PRESET_NOT_FOUND")
    }

    /// Returns true when the preset was created and false when it was replaced.
    pub fn upsert(&mut self, preset: Preset) -> Result<bool> {
        if let Some(existing) = self.presets.iter_mut().find(|item| item.id == preset.id) {
            *existing = preset;
            return Ok(false);
        }
        if self.presets.len() >= PRESET_LIMIT {
            return Err("VPN_PRESET_LIMIT");
        }
        self.presets.push(preset);
        Ok(true)
    }

    pub fn remove(&mut self, id: &str) {
        self.presets.retain(|preset| preset.id != id);
        self.selection.remove(id);
        if self.active == id {
            self.active.clear();
        }
        if self.ping.as_ref().is_some_and(|ping| ping.preset_id == id) {
            self.ping = None;
        }
    }
}

pub fn matches_name(preset: &Preset, name: &str) -> bool {
    let name = name.to_lowercase();
    let excluded = preset.exclude.iter().any(|value| name.contains(&value.to_lowercase()));
    let included = preset.include.is_empty()
        || preset.include.iter().any(|value| name.contains(&value.to_lowercase()));
    included && !excluded
}

/// Profiles shown by the name/country filter, sorted by name and capped for display/probing.
pub fn match_ids(preset: &Preset, profiles: &[Value]) -> (Vec<String>, usize) {
    let mut matched: Vec<&Value> = profiles
        .iter()
        .filter(|profile| {
            !crate::ikev2::is_ikev2(&profile["proxy"])
                && matches_name(preset, profile["name"].as_str().unwrap_or(""))
        })
        .collect();
    matched.sort_by_key(|profile| profile["name"].as_str().unwrap_or("").to_lowercase());
    let total = matched.len();
    let ids = matched
        .iter()
        .take(CANDIDATE_LIMIT)
        .filter_map(|profile| profile["id"].as_str().map(str::to_owned))
        .collect();
    (ids, total)
}

/// Fastest/Fallback use every filter match. Manual fallback uses only the
/// explicitly selected profiles, in click order.
pub fn candidate_ids(preset: &Preset, profiles: &[Value]) -> (Vec<String>, usize) {
    let (matched, total) = match_ids(preset, profiles);
    if preset.mode == Mode::Manual {
        let selected: Vec<String> = preset.order.iter()
            .filter(|id| matched.iter().any(|value| value == *id))
            .cloned()
            .collect();
        let count = selected.len();
        return (selected, count);
    }
    (matched, total)
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct PingCache {
    schema_version: u32,
    entries: BTreeMap<String, PingEntry>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct PingEntry {
    at: u64,
    test_url: String,
    ok: bool,
    delay_ms: u64,
    code: String,
    name: String,
}

fn load_ping_cache() -> PingCache {
    let empty = PingCache { schema_version: 1, ..PingCache::default() };
    let file = crate::path(PING_CACHE_FILE);
    let Ok(metadata) = std::fs::symlink_metadata(&file) else { return empty };
    if !metadata.is_file() {
        return empty;
    }
    let Ok(bytes) = crate::read(&file, PING_CACHE_LIMIT) else { return empty };
    let Ok(cache) = serde_json::from_slice::<PingCache>(&bytes) else { return empty };
    let valid = cache.schema_version == 1
        && cache.entries.len() <= 1024
        && cache.entries.iter().all(|(id, entry)| {
            profile::valid_id(id)
                && test_url(&entry.test_url).is_ok()
                && entry.name.chars().count() <= 256
                && entry.delay_ms <= 600_000
                && entry.code.len() <= 64
                && !entry.code.chars().any(char::is_control)
        });
    if valid { cache } else { empty }
}

fn save_ping_cache(cache: &PingCache) -> Result<()> {
    if cache.schema_version != 1 || cache.entries.len() > 1024 {
        return Err("VPN_INVALID_STATE");
    }
    let bytes = serde_json::to_vec(cache).map_err(|_| "VPN_WRITE_FAILED")?;
    if bytes.len() as u64 > PING_CACHE_LIMIT {
        return Err("VPN_WRITE_FAILED");
    }
    crate::atomic(&crate::path(PING_CACHE_FILE), &bytes)
}

pub fn remember_ping(test_url: &str, results: &[PingResult], at: u64) {
    let mut cache = load_ping_cache();
    cache.schema_version = 1;
    cache.entries.retain(|_, entry| at.saturating_sub(entry.at) <= PING_CACHE_RETAIN);
    for result in results {
        cache.entries.insert(result.id.clone(), PingEntry {
            at,
            test_url: test_url.to_owned(),
            ok: result.ok,
            delay_ms: result.delay_ms,
            code: result.code.clone(),
            name: result.name.clone(),
        });
    }
    while cache.entries.len() > 1024 {
        let Some(oldest) = cache.entries.iter().min_by_key(|(_, entry)| entry.at).map(|(id, _)| id.clone()) else { break };
        cache.entries.remove(&oldest);
    }
    let _ = save_ping_cache(&cache);
}

fn cached_from(cache: &PingCache, preset: &Preset, ids: &[String], now: u64) -> Option<(Vec<PingResult>, u64)> {
    if ids.is_empty() {
        return None;
    }
    let entry = |id: &str| cache.entries.get(id)
        .filter(|entry| now.saturating_sub(entry.at) <= PING_TTL && entry.test_url == preset.test_url);
    let first_alive = preset.mode != Mode::Fastest;
    let mut results = Vec::new();
    let mut oldest = u64::MAX;
    for id in ids {
        let entry = entry(id)?;
        oldest = oldest.min(entry.at);
        results.push(PingResult {
            id: id.clone(),
            name: entry.name.clone(),
            ok: entry.ok,
            delay_ms: entry.delay_ms,
            code: entry.code.clone(),
        });
        if first_alive && entry.ok {
            return Some((results, oldest));
        }
    }
    Some((results, oldest))
}

/// Returns fresh per-profile results; misses only when every needed profile is covered.
pub fn cached_results(preset: &Preset, ids: &[String], now: u64) -> Option<(Vec<PingResult>, u64)> {
    cached_from(&load_ping_cache(), preset, ids, now)
}

fn proxies(ids: &[String], profiles: &[Value]) -> Result<Vec<Value>> {
    let mut result = Vec::new();
    for id in ids {
        let profile = profiles
            .iter()
            .find(|profile| profile["id"].as_str() == Some(id))
            .ok_or("VPN_INVALID_STATE")?;
        let mut proxy = profile["proxy"].clone();
        if crate::ikev2::is_ikev2(&proxy) {
            return Err("VPN_IKEV2_PRESET_UNSUPPORTED");
        }
        proxy["name"] = json!(id);
        result.push(proxy);
    }
    Ok(result)
}

fn base_config(proxies: Vec<Value>, group: Value) -> Value {
    json!({
        "socks-port": 17890,
        "allow-lan": true,
        "bind-address": "*",
        "mode": "rule",
        "log-level": "warning",
        "ipv6": false,
        "proxies": proxies,
        "proxy-groups": [group],
        "rules": ["MATCH,PRESET"],
        "redir-port": 17893,
        "tun": {"enable": true, "device": "zvpn-tun", "stack": "gvisor", "auto-route": false,
                "auto-redirect": false, "auto-detect-interface": false, "dns-hijack": [], "mtu": 1500},
        "dns": {"enable": true, "listen": "0.0.0.0:17874", "ipv6": false, "enhanced-mode": "redir-host",
                "use-hosts": false, "use-system-hosts": false,
                "nameserver": ["https://1.1.1.1/dns-query#PRESET"], "fallback": [],
                "proxy-server-nameserver": ["https://1.1.1.1/dns-query"]},
        "external-controller-unix": SOCKET,
        "profile": {"store-selected": true}
    })
}

fn group_type(preset: &Preset) -> &'static str {
    match preset.mode {
        Mode::Fastest => "url-test",
        _ => "fallback",
    }
}

pub fn runtime_config(preset: &Preset, ids: &[String], profiles: &[Value]) -> Result<Value> {
    if ids.is_empty() {
        return Err("VPN_PRESET_EMPTY");
    }
    let kind = group_type(preset);
    let mut group = json!({"name": GROUP, "type": kind, "proxies": ids});
    if kind == "url-test" || kind == "fallback" {
        group["url"] = json!(preset.test_url);
        group["interval"] = json!(preset.interval);
    }
    if kind == "url-test" {
        group["tolerance"] = json!(50);
    }
    Ok(base_config(proxies(ids, profiles)?, group))
}

pub fn applied(preset: &Preset, ids: &[String], config: &Value) -> bool {
    let live: Vec<&str> = config["proxies"]
        .as_array()
        .map(|list| list.iter().filter_map(|proxy| proxy["name"].as_str()).collect())
        .unwrap_or_default();
    if live != ids.iter().map(String::as_str).collect::<Vec<_>>() {
        return false;
    }
    let group = &config["proxy-groups"][0];
    if group["type"].as_str() != Some(group_type(preset)) {
        return false;
    }
    let kind = group_type(preset);
    if kind == "url-test" || kind == "fallback" {
        group["url"].as_str() == Some(preset.test_url.as_str())
            && group["interval"].as_u64() == Some(preset.interval)
    } else {
        true
    }
}

pub fn live_proxy_for(config: &Value, id: &str) -> Option<Value> {
    if config["backend"] == "ikev2" {
        return config.get("ikev2").cloned();
    }
    let list = config["proxies"].as_array()?;
    list.iter()
        .find(|proxy| proxy["name"].as_str() == Some(id))
        .cloned()
        .or_else(|| list.first().cloned())
}

fn free_port() -> Result<u16> {
    let listener = std::net::TcpListener::bind(("127.0.0.1", 0)).map_err(|_| "VPN_CORE_NOT_READY")?;
    listener.local_addr().map(|address| address.port()).map_err(|_| "VPN_CORE_NOT_READY")
}

fn encode(value: &str) -> String {
    let mut result = String::new();
    for byte in value.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~".contains(&byte) {
            result.push(byte as char);
        } else {
            result.push_str(&format!("%{byte:02X}"));
        }
    }
    result
}

fn delay_path(test_url: &str) -> String {
    format!("/group/{GROUP}/delay?url={}&timeout=5000", encode(test_url))
}

fn dechunk(mut data: &[u8]) -> Result<Vec<u8>> {
    let mut result = Vec::new();
    loop {
        let end = data.windows(2).position(|window| window == b"\r\n").ok_or("VPN_INVALID_RESPONSE")?;
        let text = std::str::from_utf8(&data[..end]).map_err(|_| "VPN_INVALID_RESPONSE")?;
        let size = usize::from_str_radix(text.split(';').next().unwrap_or("").trim(), 16)
            .map_err(|_| "VPN_INVALID_RESPONSE")?;
        data = &data[end + 2..];
        if size == 0 {
            break;
        }
        if data.len() < size + 2 {
            return Err("VPN_INVALID_RESPONSE");
        }
        result.extend_from_slice(&data[..size]);
        data = &data[size..];
        if !data.starts_with(b"\r\n") {
            return Err("VPN_INVALID_RESPONSE");
        }
        data = &data[2..];
    }
    Ok(result)
}

fn api_at(socket: &Path, method: &str, target: &str, body: Option<&str>, timeout: Duration) -> Result<Value> {
    let mut stream = UnixStream::connect(socket).map_err(|_| "VPN_CORE_NOT_READY")?;
    let _ = stream.set_read_timeout(Some(timeout));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(2)));
    let body = body.unwrap_or("");
    let request = format!(
        "{method} {target} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{body}",
        body.len()
    );
    stream.write_all(request.as_bytes()).map_err(|_| "VPN_CORE_NOT_READY")?;
    let mut bytes = Vec::new();
    let mut buffer = [0u8; 8192];
    loop {
        match stream.read(&mut buffer) {
            Ok(0) => break,
            Ok(count) => {
                bytes.extend_from_slice(&buffer[..count]);
                if bytes.len() > 1024 * 1024 {
                    return Err("VPN_INVALID_RESPONSE");
                }
            }
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(error) if matches!(error.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => break,
            Err(_) => return Err("VPN_CORE_NOT_READY"),
        }
    }
    let split = bytes.windows(4).position(|window| window == b"\r\n\r\n").ok_or("VPN_INVALID_RESPONSE")?;
    let head = String::from_utf8_lossy(&bytes[..split]).to_ascii_lowercase();
    let status: u16 = head
        .lines()
        .next()
        .and_then(|line| line.split_whitespace().nth(1))
        .and_then(|value| value.parse().ok())
        .ok_or("VPN_INVALID_RESPONSE")?;
    if status != 200 && status != 204 {
        return Err("VPN_CORE_NOT_READY");
    }
    let mut body = bytes[split + 4..].to_vec();
    if head.contains("transfer-encoding: chunked") {
        body = dechunk(&body)?;
    }
    if body.is_empty() {
        return Ok(json!({}));
    }
    serde_json::from_slice(&body).map_err(|_| "VPN_INVALID_RESPONSE")
}

pub fn socket() -> PathBuf {
    PathBuf::from(SOCKET)
}

pub fn group_now() -> Result<String> {
    let value = api_at(&socket(), "GET", "/proxies/PRESET", None, Duration::from_millis(800))?;
    Ok(value["now"].as_str().unwrap_or("").to_owned())
}

fn results(ids: &[String], profiles: &[Value], delays: &Value) -> Vec<PingResult> {
    ids.iter()
        .map(|id| {
            let delay = delays.get(id.as_str()).and_then(Value::as_u64).unwrap_or(0);
            let name = profiles
                .iter()
                .find(|profile| profile["id"].as_str() == Some(id))
                .and_then(|profile| profile["name"].as_str())
                .unwrap_or("")
                .to_owned();
            PingResult {
                id: id.clone(),
                name,
                ok: delay > 0,
                delay_ms: delay,
                code: if delay > 0 { String::new() } else { "VPN_PROBE_FAILED".into() },
            }
        })
        .collect()
}

fn probe_config(ids: &[String], profiles: &[Value], port: u16, socket: &Path) -> Result<Value> {
    let group = json!({"name": GROUP, "type": "select", "proxies": ids});
    Ok(json!({
        "socks-port": port,
        "allow-lan": false,
        "bind-address": "127.0.0.1",
        "mode": "rule",
        "log-level": "warning",
        "ipv6": false,
        "proxies": proxies(ids, profiles)?,
        "proxy-groups": [group],
        "rules": ["MATCH,PRESET"],
        "external-controller-unix": socket.to_string_lossy(),
    }))
}

struct Probe {
    child: std::process::Child,
    directory: PathBuf,
}

impl Drop for Probe {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
        let _ = std::fs::remove_dir_all(&self.directory);
    }
}

pub fn ping_probe(preset: &Preset, ids: &[String], profiles: &[Value]) -> Result<Vec<PingResult>> {
    let directory = std::env::temp_dir().join(format!(
        "zte-vpn-probe-{}-{}",
        std::process::id(),
        crate::timestamp()
    ));
    std::fs::DirBuilder::new()
        .mode(0o700)
        .create(&directory)
        .map_err(|_| "VPN_WRITE_FAILED")?;
    let socket = directory.join("core.sock");
    let port = free_port()?;
    let config = probe_config(ids, profiles, port, &socket)?;
    if let Err(error) = crate::validate_config(config.clone()) {
        let _ = std::fs::remove_dir_all(&directory);
        return Err(error);
    }
    let file = directory.join("config.json");
    if std::fs::write(&file, serde_json::to_vec(&config).map_err(|_| "VPN_INVALID_STATE")?).is_err() {
        let _ = std::fs::remove_dir_all(&directory);
        return Err("VPN_WRITE_FAILED");
    }
    let child = Command::new(crate::path("mihomo"))
        .arg("-d")
        .arg(&directory)
        .arg("-f")
        .arg(&file)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| {
            let _ = std::fs::remove_dir_all(&directory);
            "VPN_CORE_NOT_READY"
        })?;
    let mut probe = Probe { child, directory: directory.clone() };
    let mut ready = false;
    for _ in 0..100 {
        if UnixStream::connect(&socket).is_ok() {
            ready = true;
            break;
        }
        if probe.child.try_wait().ok().flatten().is_some() {
            return Err("VPN_PROBE_FAILED");
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    if !ready {
        return Err("VPN_PROBE_FAILED");
    }
    let mut last = Err("VPN_PROBE_FAILED");
    for _ in 0..2 {
        match api_at(&socket, "GET", &delay_path(&preset.test_url), None, Duration::from_secs(20)) {
            Ok(delays) => return Ok(results(ids, profiles, &delays)),
            Err(error) => {
                last = Err(error);
                std::thread::sleep(Duration::from_millis(200));
            }
        }
    }
    last
}

#[cfg(test)]
mod tests {
    use super::*;

    fn preset() -> Preset {
        Preset {
            id: "10000000-0000-0000-0000-000000000000".into(),
            name: "CN".into(),
            include: vec!["cn".into()],
            exclude: vec!["backup".into()],
            mode: Mode::Fastest,
            order: vec![],
            test_url: DEFAULT_TEST_URL.into(),
            interval: 300,
        }
    }

    fn profile(id: &str, name: &str, kind: &str) -> Value {
        json!({"id": id, "name": name, "proxy": {"type": kind, "server": "example.test", "port": 443}})
    }

    #[test]
    fn matching_uses_case_insensitive_substrings_and_exclude_wins() {
        let mut p = preset();
        assert!(matches_name(&p, "CN-HK-01"));
        assert!(!matches_name(&p, "US-01"));
        assert!(!matches_name(&p, "CN backup"));
        p.include.clear();
        assert!(matches_name(&p, "anything"));
        assert!(!matches_name(&p, "backup"));
        p.exclude.clear();
        assert!(matches_name(&p, "backup"));
    }

    #[test]
    fn fallback_ignores_stored_order_and_skips_ikev2() {
        let mut p = preset();
        p.mode = Mode::Ordered;
        let profiles = vec![
            profile("20000000-0000-0000-0000-000000000001", "CN-A", "vless"),
            profile("20000000-0000-0000-0000-000000000002", "CN-B", "hysteria2"),
            profile("20000000-0000-0000-0000-000000000003", "CN-C", "ikev2"),
        ];
        p.order = vec![
            "20000000-0000-0000-0000-000000000002".into(),
            "20000000-0000-0000-0000-000000000003".into(),
            "20000000-0000-0000-0000-000000000001".into(),
        ];
        let (ids, total) = candidate_ids(&p, &profiles);
        assert_eq!(total, 2);
        assert_eq!(ids, vec![
            "20000000-0000-0000-0000-000000000001",
            "20000000-0000-0000-0000-000000000002"
        ]);
        p.include = vec!["missing".into()];
        assert_eq!(candidate_ids(&p, &profiles), (Vec::new(), 0));
    }

    #[test]
    fn fastest_ignores_stored_order_and_uses_every_match() {
        let mut p = preset();
        let profiles = vec![
            profile("20000000-0000-0000-0000-000000000001", "CN-A", "vless"),
            profile("20000000-0000-0000-0000-000000000002", "CN-B", "hysteria2"),
            profile("20000000-0000-0000-0000-000000000003", "US-A", "vless"),
        ];
        p.order = vec!["20000000-0000-0000-0000-000000000002".into()];
        let (ids, total) = candidate_ids(&p, &profiles);
        assert_eq!(total, 2);
        assert_eq!(ids.len(), 2);
        p.order = vec!["40000000-0000-0000-0000-000000000000".into()];
        assert_eq!(candidate_ids(&p, &profiles), (ids, total));
        p.order.clear();
        assert_eq!(candidate_ids(&p, &profiles).1, 2);
    }

    #[test]
    fn fastest_candidates_use_the_name_filter() {
        let p = preset();
        let profiles = vec![
            profile("20000000-0000-0000-0000-000000000001", "CN-A", "vless"),
            profile("20000000-0000-0000-0000-000000000002", "CN-B", "hysteria2"),
            profile("20000000-0000-0000-0000-000000000003", "CN-C", "ikev2"),
            profile("20000000-0000-0000-0000-000000000004", "CN backup", "vless"),
            profile("20000000-0000-0000-0000-000000000005", "US-A", "vless"),
        ];
        let (ids, total) = match_ids(&p, &profiles);
        assert_eq!(total, 2);
        assert_eq!(ids, vec![
            "20000000-0000-0000-0000-000000000001",
            "20000000-0000-0000-0000-000000000002"
        ]);
        assert_eq!(candidate_ids(&p, &profiles), (ids, total));
    }

    #[test]
    fn runtime_config_names_proxies_by_id_and_builds_the_mode_group() {
        let p = preset();
        let profiles = vec![
            profile("20000000-0000-0000-0000-000000000001", "CN-A", "vless"),
            profile("20000000-0000-0000-0000-000000000002", "CN-B", "hysteria2"),
        ];
        let ids = vec![
            "20000000-0000-0000-0000-000000000001".to_string(),
            "20000000-0000-0000-0000-000000000002".to_string(),
        ];
        let config = runtime_config(&p, &ids, &profiles).unwrap();
        assert_eq!(config["proxies"][0]["name"], ids[0].as_str());
        assert_eq!(config["proxy-groups"][0]["type"], "url-test");
        assert_eq!(config["proxy-groups"][0]["url"], DEFAULT_TEST_URL);
        assert_eq!(config["proxy-groups"][0]["interval"], 300);
        assert_eq!(config["rules"], json!(["MATCH,PRESET"]));
        assert_eq!(config["dns"]["nameserver"], json!(["https://1.1.1.1/dns-query#PRESET"]));
        assert_eq!(config["external-controller-unix"], SOCKET);
        assert!(applied(&p, &ids, &config));
        let mut other = config.clone();
        other["proxy-groups"][0]["interval"] = json!(600);
        assert!(!applied(&p, &ids, &other));
        for mode in [Mode::Manual, Mode::Ordered] {
            let mut fallback = p.clone();
            fallback.mode = mode;
            let auto = runtime_config(&fallback, &ids, &profiles).unwrap();
            assert_eq!(auto["proxy-groups"][0]["type"], "fallback");
            assert_eq!(auto["proxy-groups"][0]["url"], DEFAULT_TEST_URL);
            assert_eq!(auto["proxy-groups"][0]["interval"], 300);
            assert!(applied(&fallback, &ids, &auto));
            let mut stale = auto.clone();
            stale["proxy-groups"][0]["interval"] = json!(600);
            assert!(!applied(&fallback, &ids, &stale));
        }
    }

    #[test]
    fn store_validation_rejects_duplicates_and_dangling_state() {
        let mut store = Store { schema_version: 1, ..Store::default() };
        assert!(store.upsert(preset()).unwrap());
        assert!(check_store(&store).is_ok());
        assert!(!store.upsert(preset()).unwrap());
        store.active = preset().id;
        assert!(check_store(&store).is_ok());
        store.selection.insert(preset().id.clone(), "20000000-0000-0000-0000-000000000001".into());
        assert!(check_store(&store).is_ok());
        store.active = "30000000-0000-0000-0000-000000000000".into();
        assert!(check_store(&store).is_err());
        store.active.clear();
        store.presets[0].test_url = "http://example.test".into();
        assert!(check_store(&store).is_err());
    }

    #[test]
    fn build_validates_terms_url_interval_and_ids() {
        let input = Input {
            name: "CN".into(),
            include: vec![" cn ".into(), "cn".into()],
            exclude: vec![],
            mode: Mode::Manual,
            order: vec!["20000000-0000-0000-0000-000000000001".into()],
            test_url: None,
            interval: None,
        };
        let preset = build(input, None).unwrap();
        assert_eq!(preset.include, vec!["cn"]);
        assert_eq!(preset.test_url, DEFAULT_TEST_URL);
        assert_eq!(preset.interval, DEFAULT_INTERVAL);
        let bad = |url: &str| {
            build(Input { name: "x".into(), include: vec![], exclude: vec![], mode: Mode::Manual,
                order: vec![], test_url: Some(url.into()), interval: None }, None)
        };
        assert!(bad("http://example.test").is_err());
        assert!(bad("https://example.test").is_ok());
        assert!(build(Input { name: "x".into(), include: vec![], exclude: vec![], mode: Mode::Manual,
            order: vec!["bad".into()], test_url: None, interval: None }, None).is_err());
    }

    #[test]
    fn manual_fallback_uses_only_selected_profiles_in_click_order() {
        let profiles = vec![
            profile("20000000-0000-0000-0000-000000000001", "CN-A", "vless"),
            profile("20000000-0000-0000-0000-000000000002", "CN-B", "vless"),
            profile("20000000-0000-0000-0000-000000000003", "Work", "ikev2"),
        ];
        let mut preset = preset();
        preset.mode = Mode::Manual;
        preset.include.clear();
        preset.exclude.clear();
        preset.order = vec![
            "20000000-0000-0000-0000-000000000002".into(),
            "20000000-0000-0000-0000-000000000001".into(),
            "20000000-0000-0000-0000-000000000003".into(),
        ];
        let (ids, total) = candidate_ids(&preset, &profiles);
        assert_eq!(ids, vec![preset.order[0].clone(), preset.order[1].clone()]);
        assert_eq!(total, 2);
        preset.order.clear();
        assert_eq!(candidate_ids(&preset, &profiles), (Vec::new(), 0));
        preset.mode = Mode::Ordered;
        preset.order = vec!["20000000-0000-0000-0000-000000000002".into()];
        let (ordered, total) = candidate_ids(&preset, &profiles);
        assert_eq!(ordered, vec!["20000000-0000-0000-0000-000000000001".to_string(), "20000000-0000-0000-0000-000000000002".to_string()]);
        assert_eq!(total, 2);
        let built = build(Input { name: "x".into(), include: vec![], exclude: vec![], mode: Mode::Fastest,
            order: vec!["20000000-0000-0000-0000-000000000001".into()], test_url: None, interval: None }, None).unwrap();
        assert!(built.order.is_empty());
    }

    #[test]
    fn activation_ping_cache_is_per_mode_and_per_profile() {
        let mut preset = preset();
        let ids = vec![
            "30000000-0000-0000-0000-000000000001".to_string(),
            "30000000-0000-0000-0000-000000000002".to_string(),
            "30000000-0000-0000-0000-000000000003".to_string(),
        ];
        let mut cache = PingCache { schema_version: 1, ..PingCache::default() };
        for (id, name, ok, delay) in [(&ids[0], "A", false, 0u64), (&ids[1], "B", true, 87u64)] {
            cache.entries.insert(id.clone(), PingEntry {
                at: 100, test_url: preset.test_url.clone(), ok, delay_ms: delay,
                code: if ok { String::new() } else { "VPN_PROBE_FAILED".into() }, name: name.into(),
            });
        }
        preset.mode = Mode::Ordered;
        let ordered = cached_from(&cache, &preset, &ids, 200).unwrap();
        assert_eq!(ordered.0.len(), 2);
        assert_eq!(ordered.1, 100);
        assert!(cached_from(&cache, &preset, &ids, 401).is_none());
        preset.mode = Mode::Fastest;
        assert!(cached_from(&cache, &preset, &ids[..2], 200).is_some());
        assert!(cached_from(&cache, &preset, &ids, 200).is_none());
        preset.mode = Mode::Manual;
        assert!(cached_from(&cache, &preset, &ids[..2], 200).is_some());
        assert_eq!(cached_from(&cache, &preset, &ids, 200).unwrap().0.len(), 2);
        assert!(cached_from(&cache, &preset, &ids[2..], 200).is_none());
        preset.test_url = "https://other.example/generate_204".into();
        assert!(cached_from(&cache, &preset, &ids[..2], 200).is_none());
    }

    #[test]
    fn launcher_visibility_only_hides_for_explicit_zero() {
        assert!(visible_from_bytes(b"1"));
        assert!(visible_from_bytes(b"1\n"));
        assert!(!visible_from_bytes(b"0"));
        assert!(!visible_from_bytes(b"0\n"));
        assert!(visible_from_bytes(b"unexpected"));
        assert!(visible_from_bytes(b""));
    }

    #[test]
    fn chunked_api_bodies_are_decoded() {
        assert_eq!(dechunk(b"3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n").unwrap(), b"abcde");
        assert!(dechunk(b"5\r\nabc").is_err());
    }
}
