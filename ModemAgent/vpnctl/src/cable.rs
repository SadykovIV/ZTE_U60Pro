//! The stock USB composition identifies the tether. eth0 can be a WAN device.
use crate::{base, manager, path, profile::Result, Lock};
use serde_json::{json, Value};
use std::{fs, path::Path};

fn detect(gadget: &Path, net: &Path) -> Option<String> {
    let mut port = None;
    for entry in fs::read_dir(gadget.join("configs/c.1")).ok()?.flatten() {
        let Ok(link) = fs::read_link(entry.path()) else { continue };
        let name = match link.file_name()?.to_str()? {
            "gsi.ecm" | "ecm.ecm" => "ecm0".to_owned(),
            "gsi.rndis" | "rndis.rndis" => "rndis0".to_owned(),
            "ncm.0" => {
                let value = fs::read_to_string(gadget.join("functions/ncm.0/ifname")).ok()?;
                match value.trim() {
                    name @ ("ncm0" | "usb0") => name.to_owned(),
                    _ => return None,
                }
            }
            _ => continue,
        };
        if port.is_some() || !net.join(&name).is_dir() { return None; }
        port = Some(name);
    }
    port
}
pub fn port() -> Option<String> {
    detect(Path::new("/sys/kernel/config/usb_gadget/g1"), Path::new("/sys/class/net"))
}
fn current_master(port: &str) -> Option<String> {
    let link = fs::read_link(Path::new("/sys/class/net").join(port).join("master")).ok()?;
    Some(link.file_name()?.to_str()?.to_owned())
}
pub fn status() -> Result<Value> {
    base()?;
    Ok(snapshot())
}

// The unified status path has already verified the complete runtime.
pub fn snapshot() -> Value {
    let port = port();
    let master = port.as_deref().and_then(current_master);
    let guest = path("cable-guest").is_file();
    let backend = fs::read_to_string(path("firewall.backend")).unwrap_or_default();
    let configured = path("configured").is_file() && !path("runtime-disabled").exists()
        && !path("catalog.delete-pending").exists()
        && Path::new("/sys/class/net/br-vpn/bridge").is_dir();
    let ready = match backend.trim() {
        "ikev2" => path("ikev2/connected").is_file() && Path::new("/sys/class/net/zvpn-ipsec").is_dir(),
        "mihomo" => Path::new("/sys/class/net/zvpn-tun").is_dir(),
        _ => false,
    };
    // A LAN selection must actually be on br-lan. Stale membership on
    // br-vpn is not proof of working LAN and must not be reported as such.
    let managed_port = master.as_deref() == Some("br-lan")
        || (guest && master.as_deref() == Some("br-vpn"));
    let attached = guest && configured && ready && master.as_deref() == Some("br-vpn")
        && path("cable-attached").is_file();
    json!({
        "schema_version": 1, "network": if guest { "guest" } else { "lan" },
        "port": port, "attached": attached, "can_enable": configured && managed_port && ready,
        "reason": if port.is_none() { "no_port" } else if !managed_port { "other_bridge" }
            else if !configured { "vpn_off" } else if !ready { "vpn_wait" } else { "" },
        "backend": match backend.trim() { "ikev2" => "ikev2", "mihomo" => "mihomo", _ => "unknown" },
    })
}
pub fn set(guest: bool) -> Result<Value> {
    base()?;
    let _lock = Lock::new()?;
    // Revalidate after taking the same lock used by preset changes.
    base()?;
    if guest {
        if ["transaction", "transaction.preparing", "catalog.delete-pending"]
            .iter().any(|name| path(name).exists())
        {
            return Err("VPN_CABLE_NOT_READY");
        }
        let initial = snapshot();
        if initial["can_enable"] != true { return Err("VPN_CABLE_NOT_READY"); }
        if initial["attached"] == true { return Ok(initial); }
        let applied = manager("cable-guest").and_then(|_| {
            let after = snapshot();
            if after["attached"] == true { Ok(after) } else { Err("VPN_CABLE_NOT_READY") }
        });
        if let Err(error) = applied {
            if initial["network"] == "lan" && path("cable-guest").exists() {
                manager("cable-main").map_err(|_| "VPN_CABLE_RESTORE_FAILED")?;
            }
            return Err(error);
        }
        return applied;
    } else if path("cable-guest").exists() {
        manager("cable-main")?;
    }
    let after = snapshot();
    if after["network"] != "lan" || after["reason"] == "other_bridge" {
        return Err("VPN_CABLE_RESTORE_FAILED");
    }
    Ok(after)
}
#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;
    #[test]
    fn only_one_active_gadget_function_identifies_a_supported_port() {
        let root = std::env::temp_dir().join(format!("zte-gadget-{}", std::process::id()));
        let links = root.join("configs/c.1");
        let net = root.join("net");
        fs::create_dir_all(&links).unwrap();
        for port in ["ecm0", "rndis0", "usb0", "eth0"] { fs::create_dir_all(net.join(port)).unwrap(); }
        fs::create_dir_all(root.join("functions/ncm.0")).unwrap();
        symlink("../../functions/mass_storage.0", links.join("f2")).unwrap();
        assert_eq!(detect(&root, &net), None);
        symlink("../../functions/gsi.ecm", links.join("f1")).unwrap();
        assert_eq!(detect(&root, &net).as_deref(), Some("ecm0"));
        symlink("../../functions/gsi.rndis", links.join("f3")).unwrap();
        assert_eq!(detect(&root, &net), None);
        fs::remove_file(links.join("f1")).unwrap();
        assert_eq!(detect(&root, &net).as_deref(), Some("rndis0"));
        fs::remove_file(links.join("f3")).unwrap();
        symlink("../../functions/ncm.0", links.join("f1")).unwrap();
        for (name, expected) in [("usb0", Some("usb0")), ("eth0", None)] {
            fs::write(root.join("functions/ncm.0/ifname"), name).unwrap();
            assert_eq!(detect(&root, &net).as_deref(), expected);
        }
        fs::remove_dir_all(root).unwrap();
    }
}
