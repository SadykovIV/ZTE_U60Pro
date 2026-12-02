mod awg;
mod catalog;
mod compatibility;
mod legacy_runtime;
mod ikev2;
mod presets;
mod profile;
mod screen;
mod subscription;
mod wifi;
use profile::Result;
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    fs::{self, DirBuilder, File, OpenOptions},
    io::{Read, Write},
    os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt, PermissionsExt},
    path::{Path, PathBuf},
    process::Command,
    time::Duration,
};

const ROOT: &str = "/data/zte-vpn";
const OWNER: &str = "zte-vpn-v1";
const CORE_SHA: &str = "1b315bc038d05f84ee86d232f3c3d2b020b5044e9b971bb8fe215b6e6a2148f3";
const FILES: &[(&str, &[u8])] = &[
    (
        "manager.sh",
        include_bytes!("../../../MacIMEI/Resources/VPN/manager.sh"),
    ),
    (
        "firewall.sh",
        include_bytes!("../../../MacIMEI/Resources/VPN/firewall.sh"),
    ),
    (
        "configure.lua",
        include_bytes!("../../../MacIMEI/Resources/VPN/configure.lua"),
    ),
    (
        "nft-guard.nft",
        include_bytes!("../../../MacIMEI/Resources/VPN/nft-guard.nft"),
    ),
    (
        "dnsmasq.conf",
        include_bytes!("../../../MacIMEI/Resources/VPN/dnsmasq.conf"),
    ),
    (
        "service.sh",
        include_bytes!("../../../MacIMEI/Resources/VPN/service.sh"),
    ),
    ("ikev2.sh", include_bytes!("../../../MacIMEI/Resources/VPN/ikev2.sh")),
    ("ikev2-updown.sh", include_bytes!("../../../MacIMEI/Resources/VPN/ikev2-updown.sh")),
    ("nft-ikev2-guard.nft", include_bytes!("../../../MacIMEI/Resources/VPN/nft-ikev2-guard.nft")),
];
fn path(s: &str) -> PathBuf {
    Path::new(ROOT).join(s)
}
fn hash(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}
fn read(p: &Path, max: u64) -> Result<Vec<u8>> {
    let mut f = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW)
        .open(p)
        .map_err(|_| "VPN_FILE_UNAVAILABLE")?;
    let m = f.metadata().map_err(|_| "VPN_FILE_UNAVAILABLE")?;
    if !m.is_file()
        || m.uid() != unsafe { libc::geteuid() }
        || m.permissions().mode() & 0o022 != 0
        || m.len() > max
    {
        return Err("VPN_UNSAFE_FILE");
    }
    let mut b = Vec::new();
    std::io::Read::by_ref(&mut f)
        .take(max + 1)
        .read_to_end(&mut b)
        .map_err(|_| "VPN_FILE_UNAVAILABLE")?;
    if b.len() as u64 > max {
        return Err("VPN_UNSAFE_FILE");
    }
    Ok(b)
}
fn atomic(p: &Path, b: &[u8]) -> Result<()> {
    let tmp = p.with_extension(format!("tmp-{}", std::process::id()));
    let mut f = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(&tmp)
        .map_err(|_| "VPN_WRITE_FAILED")?;
    let result = (|| {
        f.write_all(b).map_err(|_| "VPN_WRITE_FAILED")?;
        f.sync_all().map_err(|_| "VPN_WRITE_FAILED")?;
        fs::rename(&tmp, p).map_err(|_| "VPN_WRITE_FAILED")?;
        File::open(p.parent().unwrap())
            .and_then(|f| f.sync_all())
            .map_err(|_| "VPN_WRITE_FAILED")
    })();
    if result.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    result
}
fn write_json(p: &Path, v: &Value) -> Result<()> {
    atomic(p, &serde_json::to_vec(v).map_err(|_| "VPN_WRITE_FAILED")?)
}
fn json_file(p: &Path) -> Result<Value> {
    serde_json::from_slice(&read(p, 128 * 1024)?).map_err(|_| "VPN_INVALID_STATE")
}
fn owner_and_device() -> Result<()> {
    let m = fs::symlink_metadata(ROOT).map_err(|_| "VPN_NOT_INSTALLED")?;
    if !m.is_dir()
        || m.uid() != 0
        || m.permissions().mode() & 0o777 != 0o700
        || read(&path("owner"), 64)? != OWNER.as_bytes()
    {
        return Err("VPN_INTEGRITY");
    }
    let expected = read(&path("cid"), 64)?;
    let actual = fs::read("/sys/block/mmcblk0/device/cid").map_err(|_| "VPN_DEVICE_CHANGED")?;
    if expected != actual {
        return Err("VPN_DEVICE_CHANGED");
    }
    Ok(())
}
fn base() -> Result<()> {
    owner_and_device()?;
    for (name, bytes) in FILES {
        if read(&path(name), 1024 * 1024)? != *bytes {
            return Err("VPN_INTEGRITY");
        }
    }
    Ok(())
}
fn core_integrity() -> Result<()> {
    if hash(&read(&path("mihomo"), 200 * 1024 * 1024)?) != CORE_SHA {
        return Err("VPN_CORE_INTEGRITY");
    }
    Ok(())
}
fn integrity() -> Result<()> {
    base()?;
    core_integrity()?;
    compatibility::verify()?;
    Ok(())
}
fn previous_payload_integrity() -> Result<()> {
    owner_and_device()?;
    core_integrity()?;
    let controller = hash(&read(&path("vpnctl"), 16 * 1024 * 1024)?);
    legacy_runtime::verify(&controller, |name| Ok(hash(&read(&path(name), 1024 * 1024)?)))
}
fn run(program: &str, args: &[&str], seconds: u64) -> Result<Vec<u8>> {
    let output = process_runner::output(
        Command::new(program).args(args),
        None,
        Duration::from_secs(seconds),
        128 * 1024,
    )
    .map_err(|_| "VPN_OPERATION_TIMEOUT")?;
    if !output.status.success() {
        let text = String::from_utf8_lossy(&output.stderr);
        for line in text.lines() {
            if ERRORS.contains(&line) {
                return Err(ERRORS.iter().copied().find(|s| *s == line).unwrap());
            }
        }
        return Err("VPN_OPERATION_FAILED");
    }
    Ok(output.stdout)
}
const ERRORS: &[&str] = &[
    "VPN_RPC_UNSUPPORTED",
    "VPN_UNSUPPORTED_PLATFORM",
    "VPN_IKEV2_UNAVAILABLE",
    "VPN_IKEV2_CONFLICT",
    "VPN_IKEV2_NOT_READY",
    "VPN_IKEV2_ROUTE_CONFLICT",
    "VPN_IKEV2_LTE_UNAVAILABLE",
    "VPN_MESH_CONFLICT",
    "VPN_IPA_ENABLED",
    "VPN_IPA_UNSUPPORTED",
    "VPN_IPA_NOT_RUNNING",
    "VPN_IPA_PREPARE_FAILED",
    "VPN_IPA_RESTORE_FAILED",
    "VPN_IPA_STATE_INVALID",
    "VPN_GUEST_IN_USE",
    "VPN_OTHER_PROXY",
    "VPN_SUBNET_CONFLICT",
    "VPN_ROUTE_CONFLICT",
    "VPN_PENDING_CHANGES",
    "VPN_BRIDGE_NOT_READY",
    "VPN_CORE_NOT_READY",
    "VPN_DHCP_NOT_READY",
    "VPN_WIFI_NOT_READY",
    "VPN_CONFIGURATION_PENDING",
    "VPN_NO_ACTIVE_PROFILE",
    "VPN_WIFI_SETTINGS_ENABLED",
    "VPN_WIFI_NOT_CONFIGURED",
    "VPN_WIFI_CONFIGURATION_CHANGED",
    "VPN_INVALID_WIFI_SSID",
    "VPN_INVALID_WIFI_PASSWORD",
    "VPN_INVALID_WIFI_SETTINGS",
    "VPN_WIFI_SETTINGS_PENDING",
];
fn manager(action: &str) -> Result<()> {
    run("/bin/sh", &["/data/zte-vpn/manager.sh", action], 170).map(|_| ())
}
fn recover_runtime(stop_requested: bool, mut action: impl FnMut(&str) -> Result<()>) -> Result<()> {
    // A request to turn Wi-Fi OFF must take precedence over transaction repair.
    if stop_requested { action("disable")?; }
    action("recover")
}
fn connect_profile(mut action: impl FnMut(&str) -> Result<()>) -> Result<()> {
    // Activate is the explicit Connect action; profile saves are separate.
    let result = action("activate").and_then(|_| action("enable"));
    if let Err(error) = result {
        // Stop first, then restore the old profile without an automatic PUSH.
        // The durable runtime-disabled fence survives a failed UCI commit.
        let _ = action("disable");
        let _ = action("recover");
        return Err(error);
    }
    Ok(())
}
struct Lock {
    token: Vec<u8>,
    owned: bool,
}
impl Lock {
    fn check_transactions() -> Result<()> {
        Self::check_transactions_at(Path::new("/"))
    }
    fn check_transactions_at(root: &Path) -> Result<()> {
        // Current operations coordinate through the shared application lock.
        // A saved legacy SSH/agent deployment journal does not own VPN files.
        match fs::symlink_metadata(root.join("tmp/fota_install_processing")) {
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
            _ => Err("VPN_OTHER_TRANSACTION"),
        }
    }
    fn borrowed(token: &str) -> Result<Self> {
        Self::check_transactions()?;
        Self::borrowed_at(Path::new("/tmp/zte-imei-app.lock"), token, 0)
    }
    fn borrowed_at(directory: &Path, token: &str, uid: u32) -> Result<Self> {
        if !profile::valid_id(token) {
            return Err("VPN_BUSY");
        }
        let owner_path = directory.join("owner");
        let root = fs::symlink_metadata(directory).map_err(|_| "VPN_BUSY")?;
        let owner = fs::symlink_metadata(&owner_path).map_err(|_| "VPN_BUSY")?;
        if !root.is_dir()
            || root.uid() != uid
            || root.mode() & 0o777 != 0o700
            || !owner.is_file()
            || owner.uid() != uid
            || owner.mode() & 0o777 != 0o600
            || owner.nlink() != 1
            || read(&owner_path, 64)? != token.as_bytes()
        {
            return Err("VPN_BUSY");
        }
        Ok(Self {
            token: token.as_bytes().to_vec(),
            owned: false,
        })
    }
    fn new() -> Result<Self> {
        Self::check_transactions()?;
        let token = fs::read("/proc/sys/kernel/random/uuid").map_err(|_| "VPN_BUSY")?;
        DirBuilder::new()
            .mode(0o700)
            .create("/tmp/zte-imei-app.lock")
            .map_err(|_| "VPN_BUSY")?;
        if atomic(Path::new("/tmp/zte-imei-app.lock/owner"), &token).is_err() {
            let _ = fs::remove_dir("/tmp/zte-imei-app.lock");
            return Err("VPN_BUSY");
        }
        Ok(Self { token, owned: true })
    }
}
impl Drop for Lock {
    fn drop(&mut self) {
        if !self.owned {
            return;
        }
        let p = Path::new("/tmp/zte-imei-app.lock/owner");
        if fs::read(p).ok().as_deref() == Some(&self.token) {
            let _ = fs::remove_file(p);
            let _ = fs::remove_dir("/tmp/zte-imei-app.lock");
        }
    }
}
fn active() -> Result<String> {
    active_at(&path("active"))
}
fn active_at(file: &Path) -> Result<String> {
    match fs::symlink_metadata(file) {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(String::new()),
        Err(_) => return Err("VPN_INVALID_STATE"),
        Ok(_) => (),
    }
    let value = String::from_utf8(read(file, 64)?).map_err(|_| "VPN_INVALID_STATE")?;
    let value = value.trim();
    if !profile::valid_id(value) { return Err("VPN_INVALID_STATE"); }
    Ok(value.into())
}
fn legacy_profiles() -> Result<Vec<Value>> {
    let mut result = Vec::new();
    for entry in fs::read_dir(path("profiles")).map_err(|_| "VPN_INVALID_STATE")? {
        let entry = entry.map_err(|_| "VPN_INVALID_STATE")?;
        let p = entry.path();
        if p.extension().is_some_and(|s| s == "json") {
            let v = json_file(&p)?;
            result.push(v);
        }
        if result.len() > subscription::PROFILE_LIMIT {
            return Err("VPN_PROFILE_LIMIT");
        }
    }
    result.sort_by_key(|p| p["name"].as_str().unwrap_or("").to_lowercase());
    Ok(result)
}
fn catalog() -> Result<catalog::Catalog> {
    let value = match fs::symlink_metadata(path("catalog.json")) {
        Ok(_) => return read_catalog(&path("catalog.json")),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => catalog::Catalog::legacy(legacy_profiles()?),
        Err(_) => return Err("VPN_INVALID_STATE"),
    };
    value.check()?;
    Ok(value)
}
fn read_catalog(file: &Path) -> Result<catalog::Catalog> {
    let value: catalog::Catalog = serde_json::from_slice(&read(file, 32 * 1024 * 1024)?)
        .map_err(|_| "VPN_INVALID_STATE")?;
    value.check()?;
    Ok(value)
}
fn save_catalog(catalog: &catalog::Catalog) -> Result<()> {
    write_catalog(&path("catalog.json"), catalog)
}
fn write_catalog(file: &Path, catalog: &catalog::Catalog) -> Result<()> {
    catalog.check()?;
    let data = serde_json::to_vec(catalog).map_err(|_| "VPN_WRITE_FAILED")?;
    if data.len() > 32 * 1024 * 1024 { return Err("VPN_PROFILE_LIMIT"); }
    atomic(file, &data)
}
const DELETION_PENDING: &str = "catalog.delete-pending";
fn finish_deletion(root: &Path, disable: impl FnOnce() -> Result<()>) -> Result<()> {
    let pending = root.join(DELETION_PENDING);
    match fs::symlink_metadata(&pending) {
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Ok(metadata) if metadata.is_file() => (),
        _ => return Err("VPN_INVALID_STATE"),
    }
    read_catalog(&pending)?;
    disable()?;
    for name in ["config.json", "active"] {
        match fs::remove_file(root.join(name)) {
            Ok(()) => (),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => (),
            Err(_) => return Err("VPN_WRITE_FAILED"),
        }
    }
    let dir = File::open(root).map_err(|_| "VPN_WRITE_FAILED")?;
    dir.sync_all().map_err(|_| "VPN_WRITE_FAILED")?;
    fs::rename(pending, root.join("catalog.json")).map_err(|_| "VPN_WRITE_FAILED")?;
    dir.sync_all().map_err(|_| "VPN_WRITE_FAILED")
}
fn commit_deletion(catalog: &catalog::Catalog, targets: &std::collections::BTreeSet<String>,
    root: &Path, disable: impl FnOnce() -> Result<()>) -> Result<()> {
    if !targets.contains(&active_at(&root.join("active"))?) {
        return write_catalog(&root.join("catalog.json"), catalog);
    }
    // Persist the entire next catalog before touching the live connection.
    // The manager's startup fence also covers a reboot between these steps.
    write_catalog(&root.join(DELETION_PENDING), catalog)?;
    finish_deletion(root, disable)
}
pub(crate) fn new_id() -> Result<String> {
    let id = fs::read_to_string("/proc/sys/kernel/random/uuid").map_err(|_| "VPN_WRITE_FAILED")?;
    let id = id.trim();
    if !profile::valid_id(id) { return Err("VPN_WRITE_FAILED"); }
    Ok(id.into())
}
fn import_profile(mut p: Value) -> Result<()> {
    let mut catalog = catalog()?;
    if catalog.profiles.iter().any(|old| old["proxy"] == p["proxy"]) { return Err("VPN_PROFILE_EXISTS"); }
    if catalog.profiles.len() >= subscription::PROFILE_LIMIT { return Err("VPN_PROFILE_LIMIT"); }
    validate(p["proxy"].clone())?;
    let id = new_id()?; p["id"] = json!(id);
    audit("import", &id)?;
    catalog.profiles.push(p);
    save_catalog(&catalog)
}
fn auto_ping(preset: &presets::Preset, ids: &[String], profiles: &[Value]) -> Result<()> {
    if ids.is_empty() {
        return Ok(());
    }
    let (results, at) = if let Some((results, at)) = presets::cached_results(preset, ids, timestamp()) {
        (results, at)
    } else {
        let results = presets::ping_probe(preset, ids, profiles)?;
        let at = timestamp();
        presets::remember_ping(&preset.test_url, &results, at);
        (results, at)
    };
    let mut store = presets::load()?;
    store.ping = Some(presets::PingReport {
        preset_id: preset.id.clone(),
        at,
        test_url: preset.test_url.clone(),
        results,
    });
    presets::save(&store)
}
fn activate_preset(id: &str) -> Result<()> {
    let store = presets::load()?;
    let preset = store.find(id)?.clone();
    let catalog = catalog()?;
    let (ids, total) = presets::candidate_ids(&preset, &catalog.profiles);
    if total == 0 {
        return Err("VPN_PRESET_EMPTY");
    }
    if total > presets::CANDIDATE_LIMIT {
        return Err("VPN_PRESET_TOO_MANY");
    }
    let config = presets::runtime_config(&preset, &ids, &catalog.profiles)?;
    validate_config(config.clone())?;
    let live = json_file(&path("config.json")).ok();
    if store.active == id
        && live.as_ref().is_some_and(|value| presets::applied(&preset, &ids, value))
        && path("config.json").is_file()
    {
        manager("enable")?;
        audit("preset_activated", id)?;
        return Ok(());
    }
    // Publish a complete rollback snapshot before changing either live file.
    DirBuilder::new()
        .mode(0o700)
        .create(path("transaction.preparing"))
        .map_err(|_| "VPN_WRITE_FAILED")?;
    for file in ["config.json", "active"] {
        if path(file).exists() {
            atomic(
                &path(&format!("transaction.preparing/{file}")),
                &read(&path(file), 128 * 1024)?,
            )?;
        }
    }
    fs::rename(path("transaction.preparing"), path("transaction"))
        .map_err(|_| "VPN_WRITE_FAILED")?;
    File::open(ROOT)
        .and_then(|file| file.sync_all())
        .map_err(|_| "VPN_WRITE_FAILED")?;
    write_json(&path("config.json"), &config)?;
    connect_profile(manager)?;
    atomic(&path("active"), ids[0].as_bytes())?;
    fs::rename(path("transaction"), path("transaction.done"))
        .map_err(|_| "VPN_WRITE_FAILED")?;
    File::open(ROOT)
        .and_then(|file| file.sync_all())
        .map_err(|_| "VPN_WRITE_FAILED")?;
    fs::remove_dir_all(path("transaction.done")).map_err(|_| "VPN_WRITE_FAILED")?;
    let mut store = presets::load()?;
    store.active = id.to_owned();
    store.selection.remove(id);
    presets::save(&store)?;
    if let Err(code) = auto_ping(&preset, &ids, &catalog.profiles) {
        let _ = audit_event("preset_ping_pending", id, Some(code));
    }
    audit("preset_activated", id)?;
    Ok(())
}
fn ping_preset(id: &str) -> Result<()> {
    let store = presets::load()?;
    let preset = store.find(id)?.clone();
    let catalog = catalog()?;
    let (ids, total) = presets::match_ids(&preset, &catalog.profiles);
    if total == 0 {
        return Err("VPN_PRESET_EMPTY");
    }
    if total > presets::CANDIDATE_LIMIT {
        return Err("VPN_PRESET_TOO_MANY");
    }
    let results = presets::ping_probe(&preset, &ids, &catalog.profiles)?;
    let at = timestamp();
    presets::remember_ping(&preset.test_url, &results, at);
    let mut store = presets::load()?;
    store.ping = Some(presets::PingReport {
        preset_id: id.to_owned(),
        at,
        test_url: preset.test_url.clone(),
        results,
    });
    presets::save(&store)?;
    audit("preset_pinged", id)?;
    Ok(())
}
fn sync_preset_active() -> Result<()> {
    let mut store = presets::load()?;
    if store.active.is_empty() {
        return Ok(());
    }
    if let Ok(now) = presets::group_now() {
        if !now.is_empty() && store.selection.get(&store.active) != Some(&now) {
            let active = store.active.clone();
            store.selection.insert(active, now.clone());
            presets::save(&store)?;
            atomic(&path("active"), now.as_bytes())?;
        }
    }
    Ok(())
}
fn clear_preset_selection() -> Result<()> {
    let mut store = presets::load()?;
    if !store.active.is_empty() {
        store.selection.remove(&store.active);
        store.active.clear();
        store.ping = None;
        presets::save(&store)?;
    }
    Ok(())
}
fn clear_preset_if_gone() -> Result<()> {
    let mut store = presets::load()?;
    if !store.active.is_empty() && active()?.is_empty() {
        store.selection.remove(&store.active);
        store.active.clear();
        store.ping = None;
        presets::save(&store)?;
    }
    Ok(())
}
fn runtime_config(proxy: &Value) -> Value {
    if ikev2::is_ikev2(proxy) { json!({"backend":"ikev2","ikev2":proxy}) }
    else { profile::config(proxy.clone(), false) }
}
fn backend() -> Result<&'static str> {
    if !path("config.json").exists() { return Ok("mihomo"); }
    let config = json_file(&path("config.json"))?;
    if config["backend"] == "ikev2" { Ok("ikev2") }
    else if config.get("backend").is_none() && config["proxies"].is_array() { Ok("mihomo") }
    else { Err("VPN_INVALID_STATE") }
}
fn prepare_ikev2() -> Result<()> {
    let config = json_file(&path("config.json"))?;
    if config["backend"] != "ikev2" { return Err("VPN_IKEV2_INVALID_PROFILE"); }
    let proxy = ikev2::validate(&config["ikev2"])?;
    ikev2::check_certificate(&proxy)?;
    let directory = Path::new(ikev2::DIRECTORY);
    match fs::symlink_metadata(directory) {
        Ok(m) if m.is_dir() && m.uid() == 0 && m.mode() & 0o777 == 0o700 => (),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            DirBuilder::new().mode(0o700).create(directory).map_err(|_| "VPN_WRITE_FAILED")?;
        }
        _ => return Err("VPN_UNSAFE_FILE"),
    }
    for (name, data) in ikev2::files(&proxy)? { atomic(&directory.join(name), data.as_bytes())?; }
    Ok(())
}
fn core_running() -> bool {
    if backend().ok() == Some("ikev2") {
        return run("/bin/sh", &["/data/zte-vpn/ikev2.sh", "running"], 5).is_ok();
    }
    let Some(pid) = fs::read_to_string(path("core.pid"))
        .ok()
        .and_then(|s| s.trim().parse::<u32>().ok())
    else {
        return false;
    };
    fs::read(format!("/proc/{pid}/cmdline"))
        .ok()
        .is_some_and(|b| {
            b.split(|x| *x == 0)
                .any(|arg| arg == b"/data/zte-vpn/mihomo")
        })
}
fn network_status() -> Result<Value> {
    serde_json::from_slice(&run("lua", &["/data/zte-vpn/configure.lua", "status"], 10)?)
        .map_err(|_| "VPN_INVALID_STATE")
}
fn wifi_settings() -> Result<Option<wifi::Settings>> {
    let file = path("wifi-settings.json");
    let metadata = match fs::symlink_metadata(&file) {
        Ok(m) => m,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(_) => return Err("VPN_INVALID_WIFI_SETTINGS"),
    };
    if !metadata.is_file()
        || metadata.uid() != 0
        || metadata.nlink() != 1
        || metadata.mode() & 0o777 != 0o600
    {
        return Err("VPN_UNSAFE_FILE");
    }
    let settings: wifi::Settings =
        serde_json::from_slice(&read(&file, 4096)?).map_err(|_| "VPN_INVALID_WIFI_SETTINGS")?;
    settings.validate(path("configured").is_file())?;
    Ok(Some(settings))
}
fn configure_wifi(settings: wifi::Settings) -> Result<()> {
    let configured = path("configured").is_file();
    settings.validate(configured)?;
    let network = network_status()?;
    if configured {
        if network["any_enabled"] == true {
            return Err("VPN_WIFI_SETTINGS_ENABLED");
        }
        if network["network_ok"] != true {
            return Err("VPN_WIFI_CONFIGURATION_CHANGED");
        }
    }
    let previous = wifi_settings()?;
    persist_wifi_settings(
        Path::new(ROOT),
        &settings,
        previous.as_ref(),
        configured,
        || run("lua", &["/data/zte-vpn/configure.lua", "wifi-settings"], 10).map(|_| ()),
    )?;
    audit("wifi_settings_saved", "")
}
// The file transaction is separate from UCI so failures can be injected without
// accessing a modem or invoking network commands.
fn persist_wifi_settings(
    directory: &Path,
    settings: &wifi::Settings,
    previous: Option<&wifi::Settings>,
    configured: bool,
    apply: impl FnOnce() -> Result<()>,
) -> Result<()> {
    let preferences = directory.join("wifi-settings.json");
    let pending = directory.join("wifi-settings.pending");
    if configured {
        atomic(&pending, b"1")?;
    }
    write_json(
        &preferences,
        &serde_json::to_value(settings).map_err(|_| "VPN_INVALID_WIFI_SETTINGS")?,
    )?;
    if configured {
        if let Err(error) = apply() {
            if let Some(previous) = previous {
                write_json(
                    &preferences,
                    &serde_json::to_value(previous).map_err(|_| "VPN_INVALID_WIFI_SETTINGS")?,
                )?;
            } else {
                fs::remove_file(&preferences).map_err(|_| "VPN_WRITE_FAILED")?;
            }
            // UCI may have left partial saved deltas before reporting an error.
            // Keep activation blocked until an explicit settings save succeeds.
            return Err(error);
        }
        fs::remove_file(pending).map_err(|_| "VPN_WRITE_FAILED")?;
        File::open(directory)
            .and_then(|f| f.sync_all())
            .map_err(|_| "VPN_WRITE_FAILED")?;
    }
    Ok(())
}
fn status() -> Result<Value> {
    base()?;
    let network = network_status()?;
    let configured = path("configured").is_file();
    let settings = wifi_settings()?;
    let desired_ssid = settings
        .as_ref()
        .map(|s| s.ssid.as_str())
        .unwrap_or_else(|| {
            if configured {
                network["ssid"].as_str().unwrap_or("")
            } else {
                "ZTE-VPN"
            }
        });
    let password_mode = settings
        .as_ref()
        .map(|s| s.password_mode)
        .unwrap_or(if configured {
            wifi::PasswordMode::Preserve
        } else {
            wifi::PasswordMode::Main
        });
    let mut active = active()?;
    let store = presets::load()?;
    let catalog = catalog()?;
    let live = json_file(&path("config.json")).ok();
    let running = core_running();
    if !store.active.is_empty() && running {
        if let Ok(now) = presets::group_now() {
            if !now.is_empty() {
                active = now;
            }
        }
    }
    let mut preset_rows = Vec::new();
    let now = timestamp();
    let fresh_ping = store.ping.as_ref()
        .filter(|ping| now.saturating_sub(ping.at) <= presets::PING_TTL);
    for preset in &store.presets {
        let (ids, total) = presets::candidate_ids(preset, &catalog.profiles);
        let is_active = preset.id == store.active;
        let selected = if is_active {
            active.clone()
        } else {
            store.selection.get(&preset.id).cloned().unwrap_or_default()
        };
        let selected_name = catalog.profiles.iter()
            .find(|profile| profile["id"].as_str() == Some(selected.as_str()))
            .and_then(|profile| profile["name"].as_str())
            .unwrap_or("")
            .to_owned();
        let delay = fresh_ping
            .filter(|ping| ping.preset_id == preset.id)
            .and_then(|ping| ping.results.iter().find(|result| result.id == selected && result.ok))
            .map(|result| result.delay_ms);
        let mut entry = serde_json::to_value(preset).map_err(|_| "VPN_INVALID_STATE")?;
        entry["mode"] = json!(preset.mode.as_str());
        entry["active"] = json!(is_active);
        entry["applied"] = json!(is_active && live.as_ref().is_some_and(|value| presets::applied(preset, &ids, value)));
        entry["candidate_count"] = json!(total);
        entry["candidate_limit"] = json!(presets::CANDIDATE_LIMIT);
        entry["selected_profile"] = json!(selected);
        entry["selected_name"] = json!(selected_name);
        entry["delay_ms"] = json!(delay);
        preset_rows.push(entry);
    }
    let mut list = Vec::new();
    for p in &catalog.profiles {
        let selected = p["id"].as_str()==Some(active.as_str());
        let live_proxy = live.as_ref().and_then(|value| presets::live_proxy_for(value, p["id"].as_str().unwrap_or("")));
        list.push(json!({"id":p["id"],"name":p["name"],"transport":p["proxy"]["network"].as_str().unwrap_or(""),"protocol":subscription::protocol(&p["proxy"]),"warnings":p["warnings"],"active":selected,"subscription_id":p["subscription_id"],"update_available":selected&&live_proxy.as_ref().is_some_and(|value| Some(value)!=Some(&p["proxy"])),"removed_from_subscription":p["removed_from_subscription"]==true}));
    }
    list.sort_by_key(|p| p["name"].as_str().unwrap_or("").to_lowercase());
    let ike_active = live.as_ref().is_some_and(|v| v["backend"] == "ikev2");
    let ike_available = Path::new("/usr/lib/ipsec/charon").is_file() && Path::new("/usr/sbin/swanctl").is_file();
    let ike_connected = ike_active && run("/bin/sh", &["/data/zte-vpn/ikev2.sh", "connected"], 5).is_ok();
    let ike_state = if ike_connected { "connected" } else {
        match fs::read_to_string(path("ikev2/auth-state")).ok().as_deref().map(str::trim) {
            Some("waiting") | Some("connecting") if ike_active => "waiting",
            _ => "disconnected",
        }
    };
    let enabled = configured && network["enabled"] == true && !path("runtime-disabled").exists();
    let subscriptions: Vec<Value> = catalog.subscriptions.iter().map(|s| json!({"id":s["id"],"name":s["name"],"host":s["host"],"updated_at":s["updated_at"],"profile_count":catalog.profiles.iter().filter(|p|p["subscription_id"]==s["id"]).count()})).collect();
    Ok(
        json!({"schema_version":1,"installed":true,"version":env!("CARGO_PKG_VERSION"),"core_version":if ike_active {"strongSwan"} else {"1.19.31"},"core_available":if ike_active {ike_available} else {path("mihomo").is_file()},"backend":if ike_active {"ikev2"} else {"mihomo"},"ikev2_available":ike_available,"ikev2_connected":ike_connected,"ikev2_state":ike_state,"routing_mode":if ike_active {"private_vpn_public_lte"} else {"vpn"},"configured":configured,"enabled":enabled,"core_running":running,"network_ok":configured&&network["network_ok"]==true,"mesh_conflict":network["mesh"],"ssid":network["ssid"],"ssid_2g":network["ssid_2g"],"ssid_5g":network["ssid_5g"],"main_ssid":network["main_ssid"],"desired_ssid":desired_ssid,"password_mode":password_mode,"wifi_settings_pending":!configured||path("wifi-settings.pending").exists(),"settings_supported":true,"profile_deletion_supported":true,"profiles":list,"presets":preset_rows,"active_preset":store.active,"preset_ping":fresh_ping,"preset_launcher_visible":presets::launcher_visible(),"subscriptions":subscriptions,"active_profile":active,"screen":screen::status(),"recovery_pending":path("transaction").exists()||path(DELETION_PENDING).exists()}),
    )
}
fn validate(proxy: Value) -> Result<()> {
    if ikev2::is_ikev2(&proxy) {
        let p = ikev2::validate(&proxy)?;
        return ikev2::check_certificate(&p);
    }
    validate_config(profile::config(proxy, true))
}
pub(crate) fn validate_config(config: Value) -> Result<()> {
    let p = path("validate.json");
    write_json(&p, &config)?;
    let out = process_runner::output(
        Command::new(path("mihomo")).args(["-t", "-d", ROOT, "-f", p.to_str().unwrap()]),
        None,
        Duration::from_secs(30),
        128 * 1024,
    )
    .map_err(|_| "VPN_VALIDATION_FAILED");
    let _ = fs::remove_file(p);
    let out = out?;
    let mut logs = out.stdout;
    logs.extend(out.stderr);
    atomic(&path("last-validation.log"), &logs)?;
    if !out.status.success() {
        return Err("VPN_VALIDATION_FAILED");
    }
    Ok(())
}
fn audit(action: &str, id: &str) -> Result<()> {
    audit_event(action, id, None)
}
fn audit_event(action: &str, id: &str, code: Option<&str>) -> Result<()> {
    let mut f = OpenOptions::new()
        .append(true)
        .create(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(path("profile-actions.jsonl"))
        .map_err(|_| "VPN_AUDIT_FAILED")?;
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    let mut event = json!({"time":now,"action":action,"profile_id":id});
    if let Some(code) = code { event["code"] = json!(code); }
    writeln!(f, "{}", event)
        .map_err(|_| "VPN_AUDIT_FAILED")?;
    f.sync_all().map_err(|_| "VPN_AUDIT_FAILED")
}
#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "snake_case", deny_unknown_fields)]
enum Request {
    Status,
    Import {
        uri: String,
        name: Option<String>,
    },
    ImportConfig { config: String, name: Option<String> },
    SaveIkev2 { id: Option<String>, name: String, ikev2: ikev2::Input },
    SubscriptionImport { url: String, name: Option<String>, documents: Option<Vec<String>> },
    SubscriptionUpdate { id: String, documents: Option<Vec<String>> },
    SubscriptionDelete { id: String, #[serde(default)] cascade: bool },
    SubscriptionDetails { id: String },
    Activate {
        id: String,
    },
    Delete {
        id: String,
    },
    DeleteProfiles { ids: Vec<String> },
    Rename {
        id: String,
        name: String,
    },
    Details {
        id: String,
    },
    SetEnabled {
        enabled: bool,
    },
    PresetSave {
        id: Option<String>,
        name: String,
        #[serde(default)]
        include: Vec<String>,
        #[serde(default)]
        exclude: Vec<String>,
        #[serde(default)]
        mode: presets::Mode,
        #[serde(default)]
        order: Vec<String>,
        #[serde(default)]
        test_url: Option<String>,
        #[serde(default)]
        interval: Option<u64>,
    },
    PresetDelete {
        id: String,
    },
    PresetActivate {
        id: String,
    },
    PresetDeactivate {
        id: String,
    },
    PresetPing {
        id: String,
    },
    PresetLauncher {
        visible: bool,
    },
    ConfigureWifi {
        ssid: String,
        password_mode: wifi::PasswordMode,
        password: Option<String>,
        lock_token: Option<String>,
    },
    Recover,
    ScreenOpen {
        page: String,
    },
    ScreenClose,
}
fn dispatch(req: Request) -> Result<Value> {
    let updating = match &req {
        Request::SubscriptionUpdate { id, .. } if profile::valid_id(id) => Some(id.clone()),
        _ => None,
    };
    let result = dispatch_inner(req);
    if let (Some(id), Err(code)) = (updating, &result) {
        if base().is_ok() {
            let _ = audit_event("subscription_update_failed", &id, Some(code));
        }
    }
    result
}
fn dispatch_inner(req: Request) -> Result<Value> {
    if matches!(req, Request::Status) {
        return status();
    }
    if let Request::Details { id } = req {
        base()?;
        let catalog = catalog()?;
        let p = catalog.profile(&id)?;
        return Ok(json!({"schema_version":1,"profile":ikev2::redacted(p),"active":active()?==id}));
    }
    if let Request::SubscriptionDetails { id } = req {
        base()?;
        let catalog = catalog()?;
        return Ok(json!({"schema_version":1,"subscription":catalog.subscription(&id)?}));
    }
    if let Request::ScreenOpen { page } = req {
        return screen::open(&page);
    }
    if matches!(req, Request::ScreenClose) {
        return screen::close();
    }
    integrity()?;
    let _ = wifi_settings()?;
    let _lock = match &req {
        Request::ConfigureWifi {
            lock_token: Some(token),
            ..
        } => Lock::borrowed(token)?,
        _ => Lock::new()?,
    };
    if path("transaction").exists()
        || path("transaction.preparing").exists()
        || path("transaction.done").exists()
    {
        recover_runtime(matches!(req, Request::SetEnabled { enabled: false }), manager)?;
    }
    finish_deletion(Path::new(ROOT), || manager("disable"))?;
    if matches!(&req, Request::Delete { .. } | Request::DeleteProfiles { .. }) {
        sync_preset_active()?;
    }
    let mut summary = None;
    match req {
        Request::ConfigureWifi {
            ssid,
            password_mode,
            password,
            ..
        } => {
            configure_wifi(wifi::Settings {
                ssid,
                password_mode,
                password,
            })?;
        }
        Request::Import { uri, name } => {
            let (name, proxy, warnings) = profile::parse(&uri, name.as_deref())?;
            import_profile(json!({"name":name,"protocol":subscription::protocol(&proxy),"proxy":proxy,"warnings":warnings,"source_uri":uri}))?;
        }
        Request::SaveIkev2 { id, name, ikev2 } => {
            let name = profile::name(&name)?;
            let mut catalog = catalog()?;
            let previous = id.as_ref().map(|id| catalog.profile(id)).transpose()?;
            if previous.is_some_and(|p| !crate::ikev2::is_ikev2(&p["proxy"])) {
                return Err("VPN_IKEV2_INVALID_PROFILE");
            }
            let proxy = ikev2.into_proxy(previous.map(|p| &p["proxy"]))?;
            validate(proxy.clone())?;
            if let Some(id) = id {
                audit("ikev2_saved", &id)?;
                *catalog.profiles.iter_mut().find(|p| p["id"] == id).unwrap() =
                    json!({"id":id,"name":name,"protocol":"ikev2","proxy":proxy,"warnings":[]});
                save_catalog(&catalog)?;
            } else {
                import_profile(json!({"name":name,"protocol":"ikev2","proxy":proxy,"warnings":[]}))?;
            }
        }
        Request::ImportConfig { config, name } => {
            let parsed = awg::parse(&config)?;
            let name = profile::name(name.as_deref().unwrap_or(parsed.protocol))?;
            import_profile(json!({"name":name,"protocol":parsed.protocol,"proxy":parsed.proxy,"warnings":parsed.warnings,"source_config":config}))?;
        }
        Request::SubscriptionImport { url, name, documents } => {
            let host = subscription::host(&url)?;
            let mut catalog = catalog()?;
            if catalog.subscriptions.iter().any(|s| s["url"] == url) { return Err("VPN_SUBSCRIPTION_EXISTS"); }
            let name = profile::name(name.as_deref().unwrap_or(&host))?;
            let id = new_id()?;
            let parsed = subscription_input(&url, documents)?;
            summary = Some(catalog.update(json!({"id":id,"url":url,"host":host,"name":name,"updated_at":timestamp()}), parsed, &active()?, new_id)?);
            audit("subscription_import", &id)?;
            save_catalog(&catalog)?;
        }
        Request::SubscriptionUpdate { id, documents } => {
            let mut catalog = catalog()?;
            let mut sub = catalog.subscription(&id)?.clone();
            let url = sub["url"].as_str().ok_or("VPN_INVALID_STATE")?;
            let parsed = subscription_input(url, documents)?;
            sub["updated_at"] = json!(timestamp());
            summary = Some(catalog.update(sub, parsed, &active()?, new_id)?);
            audit("subscription_update", &id)?;
            save_catalog(&catalog)?;
        }
        Request::SubscriptionDelete { id, cascade } => {
            // Old clients promised to keep the profiles in their confirmation.
            if !cascade { return Err("VPN_DELETE_CONFIRMATION_REQUIRED"); }
            let mut catalog = catalog()?;
            let targets = catalog.delete_subscription(&id)?;
            audit("subscription_delete_requested", &id)?;
            commit_deletion(&catalog, &targets, Path::new(ROOT), || manager("disable"))?;
            clear_preset_if_gone()?;
        }
        Request::DeleteProfiles { ids } => {
            let mut catalog = catalog()?;
            let targets = catalog.delete_profiles(&ids)?;
            audit("delete_profiles_requested", "")?;
            commit_deletion(&catalog, &targets, Path::new(ROOT), || manager("disable"))?;
            clear_preset_if_gone()?;
        }
        Request::Rename { id, name } => {
            let mut catalog = catalog()?;
            let mut p = catalog.profile(&id)?.clone();
            profile::rename(&mut p, &name)?;
            p["custom_name"] = json!(true);
            audit("rename", &id)?;
            *catalog.profiles.iter_mut().find(|old| old["id"] == id).unwrap() = p;
            save_catalog(&catalog)?;
        }
        Request::Delete { id } => {
            if active()? == id {
                return Err("VPN_ACTIVE_PROFILE_DELETE");
            }
            let mut catalog = catalog()?;
            catalog.profile(&id)?;
            catalog.delete_profiles(std::slice::from_ref(&id))?;
            audit("delete", &id)?;
            save_catalog(&catalog)?;
        }
        Request::Activate { id } => {
            let catalog = catalog()?;
            let p = catalog.profile(&id)?;
            validate(p["proxy"].clone())?;
            if ikev2::is_ikev2(&p["proxy"]) {
                run("/bin/sh", &["/data/zte-vpn/ikev2.sh", "check"], 10)?;
            }
            audit("activate_requested", &id)?;
            // Publish a complete rollback snapshot before changing either live file.
            DirBuilder::new()
                .mode(0o700)
                .create(path("transaction.preparing"))
                .map_err(|_| "VPN_WRITE_FAILED")?;
            for file in ["config.json", "active"] {
                if path(file).exists() {
                    atomic(
                        &path(&format!("transaction.preparing/{file}")),
                        &read(&path(file), 128 * 1024)?,
                    )?;
                }
            }
            fs::rename(path("transaction.preparing"), path("transaction"))
                .map_err(|_| "VPN_WRITE_FAILED")?;
            File::open(ROOT)
                .and_then(|f| f.sync_all())
                .map_err(|_| "VPN_WRITE_FAILED")?;
            write_json(
                &path("config.json"),
                &runtime_config(&p["proxy"]),
            )?;
            connect_profile(manager)?;
            atomic(&path("active"), id.as_bytes())?;
            // One durable rename commits the pair. Interrupted cleanup cannot trigger rollback.
            fs::rename(path("transaction"), path("transaction.done"))
                .map_err(|_| "VPN_WRITE_FAILED")?;
            File::open(ROOT)
                .and_then(|f| f.sync_all())
                .map_err(|_| "VPN_WRITE_FAILED")?;
            fs::remove_dir_all(path("transaction.done")).map_err(|_| "VPN_WRITE_FAILED")?;
            clear_preset_selection()?;
            audit("activated", &id)?;
        }
        Request::SetEnabled { enabled } => {
            if enabled && path("wifi-settings.pending").exists() {
                return Err("VPN_WIFI_SETTINGS_PENDING");
            }
            if enabled {
                let store = presets::load()?;
                if !store.active.is_empty() {
                    let active_preset = store.active.clone();
                    activate_preset(&active_preset)?;
                } else {
                    audit("enable", &active()?)?;
                    manager("enable")?;
                }
            } else {
                audit("disable", &active()?)?;
                manager("disable")?;
            }
        }
        Request::PresetSave { id, name, include, exclude, mode, order, test_url, interval } => {
            let mut store = presets::load()?;
            let preset = presets::build(
                presets::Input { name, include, exclude, mode, order, test_url, interval },
                id.as_deref(),
            )?;
            if id.is_some() && !store.presets.iter().any(|item| item.id == preset.id) {
                return Err("VPN_PRESET_NOT_FOUND");
            }
            let preset_id = preset.id.clone();
            let catalog = catalog()?;
            let (_, total) = presets::candidate_ids(&preset, &catalog.profiles);
            if total == 0 {
                return Err("VPN_PRESET_EMPTY");
            }
            let created = store.upsert(preset)?;
            presets::save(&store)?;
            audit(if created { "preset_created" } else { "preset_saved" }, &preset_id)?;
        }
        Request::PresetDelete { id } => {
            let mut store = presets::load()?;
            store.find(&id)?;
            if store.active == id {
                manager("disable")?;
                for name in ["config.json", "active"] {
                    match fs::remove_file(path(name)) {
                        Ok(()) => (),
                        Err(error) if error.kind() == std::io::ErrorKind::NotFound => (),
                        Err(_) => return Err("VPN_WRITE_FAILED"),
                    }
                }
            }
            store.remove(&id);
            presets::save(&store)?;
            audit("preset_deleted", &id)?;
        }
        Request::PresetActivate { id } => activate_preset(&id)?,
        Request::PresetDeactivate { id } => {
            let store = presets::load()?;
            if store.active != id {
                return Err("VPN_PRESET_NOT_ACTIVE");
            }
            manager("disable")?;
            audit("preset_deactivated", &id)?;
        }
        Request::PresetPing { id } => ping_preset(&id)?,
        Request::PresetLauncher { visible } => {
            presets::set_launcher_visible(visible)?;
            audit(if visible { "preset_launcher_shown" } else { "preset_launcher_hidden" }, "")?;
        }
        Request::Recover => {
            manager("recover")?;
        }
        Request::Status
        | Request::Details { .. }
        | Request::SubscriptionDetails { .. }
        | Request::ScreenOpen { .. }
        | Request::ScreenClose => unreachable!(),    }
    let mut status = status()?;
    if let Some(summary) = summary { status["last_import"] = summary; }
    Ok(status)
}

pub(crate) fn timestamp() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_secs()
}
fn subscription_input(url: &str, documents: Option<Vec<String>>) -> Result<subscription::Parsed> {
    let parsed = if let Some(documents) = documents { subscription::select(&documents)? } else { subscription::fetch(url)? };
    // One parser-only core invocation checks an entire feed without connecting.
    let mut config = profile::config(parsed.profiles[0]["proxy"].clone(), true);
    config["proxies"] = Value::Array(parsed.profiles.iter().enumerate().map(|(i,p)| {
        let mut proxy = p["proxy"].clone(); if i != 0 { proxy["name"] = json!(format!("Node-{i}")); } proxy
    }).collect());
    // Do not multiply a failed 30-second validation by the number of nodes.
    // Any core rejection leaves the entire existing catalog unchanged.
    validate_config(config)?;
    Ok(parsed)
}

fn network_hook(controller: &Path) -> Result<String> {
    let helper_hash = hash(&read(controller, 16 * 1024 * 1024)?);
    let manager_hash = hash(FILES[0].1);

    let block = format!(
        r#"
    # BEGIN zte-vpn-v1: guard before the existing queued S11 network service.
    if [ -f /data/zte-vpn/configured ]; then
        if [ "$(sha256sum /data/zte-vpn/manager.sh 2>/dev/null | awk '{{print $1}}')" = {manager_hash} ] &&
           [ "$(sha256sum /data/zte-vpn/vpnctl 2>/dev/null | awk '{{print $1}}')" = {helper_hash} ] &&
           /bin/sh /data/zte-vpn/manager.sh early; then :; else
            uci -q set wireless.guest_2g.disabled=1
            uci -q set wireless.guest_5g.disabled=1
            uci -q commit wireless
        fi
    fi
    # END zte-vpn-v1
"#
    );
    let text = include_str!("../../../MacIMEI/Resources/VPN/network.stock");
    if text.matches("start_service() {").count() != 1 {
        return Err("VPN_NETWORK_INIT_CHANGED");
    }
    let patched = text.replacen(
        "start_service() {",
        &format!("start_service() {{{block}"),
        1,
    );
    Ok(patched)
}
fn hook_network() -> Result<()> {
    base()?;
    let p = Path::new("/etc/init.d/network");
    let original = include_bytes!("../../../MacIMEI/Resources/VPN/network.stock");
    let current = read(p, 128 * 1024)?;
    if current != original {
        return Err("VPN_NETWORK_INIT_CHANGED");
    }
    let patched = network_hook(&path("vpnctl"))?;
    atomic(p, patched.as_bytes())?;
    fs::set_permissions(p, fs::Permissions::from_mode(0o755)).map_err(|_| "VPN_WRITE_FAILED")?;
    atomic(
        &path("network-init.sha256"),
        hash(patched.as_bytes()).as_bytes(),
    )
}
fn main() {
    unsafe {
        libc::umask(0o077);
    }
    let result = (|| -> Result<Value> {
        if unsafe { libc::geteuid() } != 0 {
            return Err("VPN_ROOT_REQUIRED");
        }
        match std::env::args().nth(1).as_deref() {
            Some("compatibility") => {
                let report = compatibility::verify()?;
                Ok(serde_json::to_value(report).map_err(|_| "VPN_INVALID_STATE")?)
            }
            Some("install-preflight") => {
                let report = compatibility::verify()?;
                compatibility::stock_network()?;
                let executable = std::env::current_exe().map_err(|_| "VPN_INTEGRITY")?;
                let stage = executable.parent().ok_or("VPN_INTEGRITY")?;
                for (name, bytes) in FILES {
                    if read(&stage.join(name), 1024 * 1024)? != *bytes { return Err("VPN_INTEGRITY"); }
                }
                Ok(serde_json::to_value(report).map_err(|_| "VPN_INVALID_STATE")?)
            }
            Some("previous-payload-integrity") => {
                previous_payload_integrity()?;
                Ok(json!({"verified":true}))
            }
            Some("integrity") => {
                integrity()?;
                Ok(json!({"verified":true}))
            }
            Some("backend") => {
                base()?;
                println!("{}", backend()?);
                std::process::exit(0);
            }
            Some("prepare-ikev2") => {
                integrity()?;
                prepare_ikev2()?;
                Ok(json!({"prepared":true}))
            }
            Some("plan-network-hook") => {
                compatibility::stock_network()?;
                let executable = std::env::current_exe().map_err(|_| "VPN_INTEGRITY")?;
                print!("{}", network_hook(&executable)?);
                std::process::exit(0);
            }
            Some("hook-network") => {
                hook_network()?;
                Ok(json!({"installed":true}))
            }
            Some("request") => {
                let mut input = Vec::new();
                std::io::stdin()
                    .take(subscription::REQUEST_LIMIT as u64 + 1)
                    .read_to_end(&mut input)
                    .map_err(|_| "VPN_INVALID_REQUEST")?;
                if input.len() > subscription::REQUEST_LIMIT {
                    return Err("VPN_REQUEST_TOO_LARGE");
                }
                let req: Request =
                    serde_json::from_slice(&input).map_err(|_| "VPN_INVALID_REQUEST")?;
                dispatch(req)
            }
            _ => Err("VPN_INVALID_REQUEST"),
        }
    })();
    match result {
        Ok(data) => println!("{}", json!({"ok":true,"data":data})),
        Err(code) => {
            println!("{}", json!({"ok":false,"code":code}));
            std::process::exit(1);
        }
    }
}

#[cfg(test)]
mod wifi_request_tests {
    use super::*;
    #[test]
    fn explicit_connect_enables_previously_disabled_wifi_once() {
        let mut enabled = false;
        let mut connections = 0;
        connect_profile(|action| {
            match action {
                "activate" => assert!(!enabled),
                "enable" => { enabled = true; connections += 1; }
                _ => panic!("unexpected recovery on successful Connect"),
            }
            Ok(())
        }).unwrap();
        assert!(enabled);
        assert_eq!(connections, 1);
    }
    #[test]
    fn failed_connect_restores_profile_only_after_stopping_runtime() {
        for failed_action in ["activate", "enable"] {
            let mut enabled = true;
            let mut restored = false;
            let error = connect_profile(|action| {
                if action == failed_action { return Err("VPN_CORE_NOT_READY"); }
                match action {
                    "disable" => enabled = false,
                    "recover" => { assert!(!enabled, "rollback must not issue a PUSH"); restored = true; }
                    _ => (),
                }
                Ok(())
            });
            assert_eq!(error, Err("VPN_CORE_NOT_READY"));
            assert!(!enabled);
            assert!(restored);
        }
    }
    #[test]
    fn off_request_dominates_pending_profile_recovery() {
        let mut enabled = true;
        let mut restored = false;
        recover_runtime(true, |action| {
            match action {
                "disable" => enabled = false,
                "recover" => { assert!(!enabled); restored = true; }
                _ => unreachable!(),
            }
            Ok(())
        }).unwrap();
        assert!(restored);
        assert_eq!(recover_runtime(true, |action| {
            assert_eq!(action, "disable", "failed OFF must not proceed to recovery");
            Err("VPN_OPERATION_FAILED")
        }), Err("VPN_OPERATION_FAILED"));
    }
    #[test]
    fn legacy_deployment_journals_do_not_block_vpn_but_firmware_update_does() {
        let root = std::env::temp_dir().join(format!("zte-vpn-transactions-{}", std::process::id()));
        fs::create_dir_all(root.join("tmp")).unwrap();
        for legacy in ["data/local/tmp/zte-imei-installations", "data/local/tmp/open-u60-transactions"] {
            fs::create_dir_all(root.join(legacy)).unwrap();
            fs::write(root.join(legacy).join("active"), b"saved-deployment").unwrap();
        }
        assert!(Lock::check_transactions_at(&root).is_ok());
        let fota = root.join("tmp/fota_install_processing");
        fs::write(&fota, b"active").unwrap();
        assert_eq!(Lock::check_transactions_at(&root), Err("VPN_OTHER_TRANSACTION"));
        fs::remove_file(&fota).unwrap();
        std::os::unix::fs::symlink("missing-update-state", &fota).unwrap();
        assert_eq!(Lock::check_transactions_at(&root), Err("VPN_OTHER_TRANSACTION"));
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn active_deletion_recovers_without_a_dangling_profile_or_running_config() {
        let root = std::env::temp_dir().join(format!("zte-vpn-delete-{}", std::process::id()));
        DirBuilder::new().mode(0o700).create(&root).unwrap();
        let id = "20000000-0000-0000-0000-000000000000".to_string();
        let mut c = catalog::Catalog::legacy(vec![json!({"id":id,"name":"One","proxy":{}})]);
        write_catalog(&root.join("catalog.json"), &c).unwrap();
        atomic(&root.join("config.json"), b"runtime").unwrap();
        atomic(&root.join("active"), id.as_bytes()).unwrap();
        commit_deletion(&c, &Default::default(), &root, || panic!("unrelated deletion stopped VPN")).unwrap();
        atomic(&root.join(DELETION_PENDING), b"{}").unwrap();
        assert_eq!(finish_deletion(&root, || panic!("corrupt intent stopped VPN")), Err("VPN_INVALID_STATE"));
        fs::remove_file(root.join(DELETION_PENDING)).unwrap();
        let targets = c.delete_profiles(std::slice::from_ref(&id)).unwrap();
        assert_eq!(commit_deletion(&c, &targets, &root, || Err("VPN_BUSY")), Err("VPN_BUSY"));
        assert!(root.join(DELETION_PENDING).is_file());
        assert_eq!(json_file(&root.join("catalog.json")).unwrap()["profiles"][0]["id"], id);
        assert_eq!(active_at(&root.join("active")).unwrap(), id);
        // The modem may stop between unlinking the config and committing the catalog.
        fs::remove_file(root.join("config.json")).unwrap();
        finish_deletion(&root, || Ok(())).unwrap();
        finish_deletion(&root, || panic!("committed deletion executed again")).unwrap();
        assert!(json_file(&root.join("catalog.json")).unwrap()["profiles"].as_array().unwrap().is_empty());
        for file in [DELETION_PENDING, "config.json", "active"] { assert!(!root.join(file).exists()); }
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn unreadable_or_corrupt_active_profile_is_not_treated_as_missing() {
        let root = std::env::temp_dir().join(format!("zte-vpn-active-{}", std::process::id()));
        DirBuilder::new().mode(0o700).create(&root).unwrap();
        let file = root.join("active");
        assert_eq!(active_at(&file).unwrap(), "");
        for bytes in [b"".as_slice(), b"invalid", &[255,254]] {
            atomic(&file,bytes).unwrap(); assert!(active_at(&file).is_err());
        }
        atomic(&file,b"20000000-0000-0000-0000-000000000000\n").unwrap();
        assert_eq!(active_at(&file).unwrap(), "20000000-0000-0000-0000-000000000000");
        fs::set_permissions(&file, fs::Permissions::from_mode(0o666)).unwrap();
        assert!(active_at(&file).is_err());
        fs::remove_file(&file).unwrap();
        std::os::unix::fs::symlink("missing", &file).unwrap();
        assert!(active_at(&file).is_err());
        fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn strict_wifi_request_accepts_explicit_modes_without_revealing_password() {
        let req: Request = serde_json::from_str(
            r#"{"action":"configure_wifi","ssid":"ZTE-VPN","password_mode":"main"}"#,
        )
        .unwrap();
        assert!(matches!(
            req,
            Request::ConfigureWifi {
                password_mode: wifi::PasswordMode::Main,
                password: None,
                lock_token: None,
                ..
            }
        ));
        for bad in [
            r#"{"action":"configure_wifi","ssid":"ZTE-VPN","password_mode":"unknown"}"#,
            r#"{"action":"configure_wifi","ssid":"ZTE-VPN","password_mode":"main","shell":"run"}"#,
            r#"{"action":"configure_wifi","ssid":"ZTE-VPN","use_main_password":true}"#,
        ] {
            assert!(serde_json::from_str::<Request>(bad).is_err());
        }
    }
    #[test]
    fn borrowed_lock_requires_exact_private_metadata_and_never_removes_owner() {
        let base = std::env::temp_dir().join(format!("zte-vpn-borrow-lock-{}", std::process::id()));
        DirBuilder::new().mode(0o700).create(&base).unwrap();
        let token = "01234567-89ab-cdef-0123-456789abcdef";
        let owner = base.join("owner");
        atomic(&owner, token.as_bytes()).unwrap();
        let uid = unsafe { libc::geteuid() };
        let borrowed = Lock::borrowed_at(&base, token, uid).unwrap();
        drop(borrowed);
        assert!(owner.exists());
        assert!(Lock::borrowed_at(&base, "11234567-89ab-cdef-0123-456789abcdef", uid).is_err());
        assert!(Lock::borrowed_at(&base, "invalid", uid).is_err());
        fs::set_permissions(&owner, fs::Permissions::from_mode(0o644)).unwrap();
        assert!(Lock::borrowed_at(&base, token, uid).is_err());
        fs::set_permissions(&owner, fs::Permissions::from_mode(0o600)).unwrap();
        fs::hard_link(&owner, base.join("extra")).unwrap();
        assert!(Lock::borrowed_at(&base, token, uid).is_err());
        fs::remove_file(base.join("extra")).unwrap();
        fs::rename(&owner, base.join("real-owner")).unwrap();
        std::os::unix::fs::symlink("real-owner", &owner).unwrap();
        assert!(Lock::borrowed_at(&base, token, uid).is_err());
        fs::remove_file(&owner).unwrap();
        fs::rename(base.join("real-owner"), &owner).unwrap();
        fs::set_permissions(&base, fs::Permissions::from_mode(0o755)).unwrap();
        assert!(Lock::borrowed_at(&base, token, uid).is_err());
        fs::set_permissions(&base, fs::Permissions::from_mode(0o700)).unwrap();
        fs::remove_dir_all(base).unwrap();
    }
    #[test]
    fn wifi_file_transaction_retains_failure_guard_until_explicit_success() {
        let directory =
            std::env::temp_dir().join(format!("zte-wifi-transaction-{}", std::process::id()));
        let _ = fs::remove_dir_all(&directory);
        DirBuilder::new().mode(0o700).create(&directory).unwrap();
        let old = wifi::Settings {
            ssid: "Existing".into(),
            password_mode: wifi::PasswordMode::Preserve,
            password: None,
        };
        let desired = wifi::Settings::default();
        let preferences = directory.join("wifi-settings.json");
        let pending = directory.join("wifi-settings.pending");
        assert_eq!(
            persist_wifi_settings(&directory, &desired, Some(&old), true, || {
                assert!(pending.exists());
                assert_eq!(
                    serde_json::from_slice::<Value>(&fs::read(&preferences).unwrap()).unwrap()
                        ["ssid"],
                    "ZTE-VPN"
                );
                Err("VPN_OPERATION_FAILED")
            }),
            Err("VPN_OPERATION_FAILED")
        );
        assert!(pending.exists());
        assert_eq!(
            serde_json::from_slice::<Value>(&fs::read(&preferences).unwrap()).unwrap()["ssid"],
            "Existing"
        );
        assert!(persist_wifi_settings(&directory, &desired, Some(&old), true, || Ok(())).is_ok());
        assert!(!pending.exists());
        assert_eq!(fs::metadata(&preferences).unwrap().mode() & 0o777, 0o600);
        assert_eq!(
            persist_wifi_settings(&directory, &desired, None, true, || Err(
                "VPN_INVALID_WIFI_PASSWORD"
            )),
            Err("VPN_INVALID_WIFI_PASSWORD")
        );
        assert!(pending.exists());
        assert!(!preferences.exists());
        assert!(persist_wifi_settings(&directory, &desired, None, true, || Ok(())).is_ok());
        assert!(!pending.exists());
        fs::remove_dir_all(directory).unwrap();
    }
    #[test]
    fn new_wifi_preferences_do_not_apply_network_settings() {
        let directory = std::env::temp_dir().join(format!("zte-wifi-new-{}", std::process::id()));
        let _ = fs::remove_dir_all(&directory);
        DirBuilder::new().mode(0o700).create(&directory).unwrap();
        assert!(persist_wifi_settings(
            &directory,
            &wifi::Settings::default(),
            None,
            false,
            || panic!("must not configure network")
        )
        .is_ok());
        assert!(!directory.join("wifi-settings.pending").exists());
        assert!(directory.join("wifi-settings.json").exists());
        fs::remove_dir_all(directory).unwrap();
    }
}
