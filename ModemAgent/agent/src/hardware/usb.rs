//! Preserve the bridge selected by the installed USB controller on restarts.
// If the marker is temporarily unreadable, keep traffic off the main LAN.
use std::fs;

const GUEST_CABLE: &str = "/data/zte-vpn/cable-guest";

pub(crate) fn cable_bridge() -> &'static str {
    match fs::symlink_metadata(GUEST_CABLE) {
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => "br-lan",
        _ => "br-vpn",
    }
}
