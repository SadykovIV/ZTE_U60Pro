use crate::process::BoundedCommand;
mod at_cmd;
mod auth;
mod cache;
mod cell;
mod charge_policy;
mod connection_logger;
mod csv_utils;
mod device_ext;
mod event_bus;
mod handlers;
mod hardware;
mod lan;
mod logging;
mod network_ext;
mod process;
mod router;
mod server;
mod signal_logger;
mod sim;
mod sms;
mod storage;
mod system;
mod ttl;
mod ubus;
mod uci_transaction;
mod usb;
mod util;
mod validate;
mod wifi;
mod vpn;
#[cfg(feature = "esim")]
mod esim;

const AGENT_VERSION: &str = env!("CARGO_PKG_VERSION");

use std::sync::Arc;

use event_bus::EventBus;
use handlers::AppState;

const DEFAULT_THREADS: usize = 4;
const STARTUP_SCRIPT: &str = "/data/zte-imei-studio/start_zte_agent.sh";
const LEGACY_STARTUP_SCRIPT: &str = "/data/local/tmp/start_zte_agent.sh";

fn main() {
    #[cfg(feature = "esim")]
    if let Some(code) = esim::early_entry() {
        std::process::exit(code);
    }

    // CLI queries and mistakes must finish before migrations, device access or
    // background controls. Only an argument-free invocation starts the daemon.
    let mut arguments = std::env::args_os().skip(1);
    match (arguments.next(), arguments.next()) {
        (None, None) => (),
        (Some(argument), None) if argument == "--version" => {
            println!("{AGENT_VERSION}");
            return;
        }
        _ => {
            eprintln!("invalid_arguments");
            std::process::exit(2);
        }
    }

    let threads: usize = std::env::var("ZTE_AGENT_THREADS")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(DEFAULT_THREADS);

    migrate_drop_removed_features();
    let state = Arc::new(AppState::new());

    // Set password from environment if provided
    if let Ok(pw) = std::env::var("ZTE_AGENT_PASSWORD") {
        state.auth.set_password(&pw);
    } else if let Some(pw) = read_startup_export("ZTE_AGENT_PASSWORD") {
        // Fallback: try reading from the startup script if executed manually
        state.auth.set_password(&pw);
    }

    let pin = std::env::var("ZTE_AGENT_PIN")
        .ok()
        .or_else(|| read_startup_export("ZTE_AGENT_PIN"));
    if let Some(pin) = pin {
        if let Err(e) = state.auth.set_pin(&pin) {
            eprintln!("[WARN] ignoring invalid ZTE_AGENT_PIN: {e}");
        }
    }

    // Each background control is tied to its own saved user request and checks
    // its device interface before applying a change.
    let event_bus = EventBus::new();
    let charger_rx = event_bus.subscribe("BSP_CHARGER_EVENT");
    event_bus.start();
    state.charge_limit.start(charger_rx);
    usb::enforce_usb_mode_on_boot();
    state.lan.recover();
    server::start(threads.clamp(1, 16), state);
}

/// Read `export KEY='value'` out of the startup script.
fn read_startup_export(key: &str) -> Option<String> {
    use std::fs::OpenOptions;
    use std::io::{ErrorKind, Read};
    use std::os::unix::fs::{MetadataExt, OpenOptionsExt};

    let open = |path| OpenOptions::new().read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK).open(path);
    let file = match open(STARTUP_SCRIPT) {
        Err(error) if error.kind() == ErrorKind::NotFound => open(LEGACY_STARTUP_SCRIPT).ok()?,
        result => result.ok()?,
    };
    let meta = file.metadata().ok()?;
    if !meta.is_file() || meta.uid() != 0 || meta.mode() & 0o022 != 0 || meta.len() > 65_536 {
        return None;
    }
    let mut script = String::new();
    file.take(65_537).read_to_string(&mut script).ok()?;
    if script.len() > 65_536 { return None; }
    startup_export(&script, key)
}

fn startup_export(script: &str, key: &str) -> Option<String> {
    let prefix = format!("export {key}=");
    let mut matches = script.lines().filter_map(|line| line.strip_prefix(&prefix));
    let value = matches.next()?;
    if matches.next().is_some() || value.chars().any(char::is_control) { return None; }
    if value.starts_with('\'') {
        let inner = value.strip_prefix('\'')?.strip_suffix('\'')?;
        let parts: Vec<_> = inner.split("'\\''").collect();
        return parts.iter().all(|part| !part.contains('\'')).then(|| parts.join("'"));
    }
    // Older launchers also used double quotes or a simple unquoted value.
    if value.starts_with('"') {
        let mut characters = value.strip_prefix('"')?.strip_suffix('"')?.chars().peekable();
        let mut decoded = String::new();
        while let Some(ch) = characters.next() {
            match ch {
                '$' | '`' | '"' => return None,
                '\\' if matches!(characters.peek(), Some('\\' | '$' | '`' | '"')) => {
                    decoded.push(characters.next()?);
                }
                '\\' if characters.peek().is_none() => return None,
                _ => decoded.push(ch),
            }
        }
        return Some(decoded);
    }
    value.bytes().all(|b| b.is_ascii_alphanumeric() || b"_-./:=+@%,".contains(&b))
        .then(|| value.to_owned())
}

/// One-shot cleanup for features removed from the agent (DoH proxy, SMS
/// forwarder, job scheduler).
///
/// The DoH part matters: enabling DoH pointed dnsmasq at the agent's own
/// resolver on 127.0.0.1:5353, and the module that undid that is gone. Without
/// this, a device that had DoH enabled would come back up forwarding DNS to a
/// port nothing listens on. Safe to run when DoH was never enabled — the config
/// file only exists if it was configured at least once.
fn migrate_drop_removed_features() {
    const DOH_CONFIG: &str = "/data/local/tmp/doh_config.json";

    if std::path::Path::new(DOH_CONFIG).is_file()
        && legacy_doh_redirect(
            ubus::uci_get("dhcp.lan_dns.server").ok().as_deref(),
            ubus::uci_get("dhcp.lan_dns.noresolv").ok().as_deref(),
        )
    {
        eprintln!("[migrate] DoH was configured on this device — restoring dnsmasq defaults");
        let result = std::process::Command::new("sh")
            .args([
                "-c",
                "rm -f /tmp/dnsmasq.d/doh.conf && \
                 uci delete dhcp.lan_dns.server && \
                 uci delete dhcp.lan_dns.noresolv && \
                 uci commit dhcp && \
                 /etc/init.d/dnsmasq restart",
            ])
            .bounded_output();
        if result.is_ok_and(|output| output.status.success()) {
            let _ = std::fs::remove_file(DOH_CONFIG);
        }
    }

    for orphan in [
        "/data/local/tmp/sms_forward.json",
        "/data/local/tmp/sms_forward_state.json",
        "/data/local/tmp/scheduler.json",
    ] {
        let _ = std::fs::remove_file(orphan);
    }
}

// A leftover legacy settings file does not authorise resetting unrelated DNS.
fn legacy_doh_redirect(server: Option<&str>, noresolv: Option<&str>) -> bool {
    matches!(server, Some("127.0.0.1#5353") | Some("127.0.0.1:5353")) && noresolv == Some("1")
}

#[cfg(test)]
mod startup_tests {
    #[test]
    fn reads_literal_startup_values_and_rejects_ambiguous_assignments() {
        let read = |line| super::startup_export(line, "K");
        assert_eq!(read(r"export K=''\''alpha'\''beta'\'''").as_deref(), Some("'alpha'beta'"));
        assert_eq!(read("export K=' $HOME '").as_deref(), Some(" $HOME "));
        assert_eq!(read(r#"export K="a\$b\"c""#).as_deref(), Some("a$b\"c"));
        assert_eq!(read("export K=1234").as_deref(), Some("1234"));
        for value in ["export K='bad' suffix", "export K='x'\nexport K='y'", "export K=\"$HOME\"", "unset K"] {
            assert_eq!(read(value), None);
        }
    }
    #[test]
    fn removed_doh_cleanup_requires_its_exact_active_redirect() {
        assert!(super::legacy_doh_redirect(Some("127.0.0.1#5353"), Some("1")));
        for server in [None, Some("8.8.8.8"), Some("127.0.0.1#5353 8.8.8.8"), Some("127.0.0.1#53")] {
            assert!(!super::legacy_doh_redirect(server, Some("1")));
        }
        assert!(!super::legacy_doh_redirect(Some("127.0.0.1#5353"), None));
        assert!(!super::legacy_doh_redirect(Some("127.0.0.1#5353"), Some("0")));
    }
}
