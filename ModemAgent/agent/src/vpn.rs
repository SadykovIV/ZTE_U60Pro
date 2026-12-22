//! The authenticated API delegates VPN changes to the same pinned controller
//! used over SSH by the desktop. Credentials travel through stdin only.
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    fs,
    io::Read,
    os::unix::fs::{MetadataExt, OpenOptionsExt},
    process::Command,
    time::Duration,
};
const HELPER: &str = "/data/zte-vpn/vpnctl";
pub const REQUEST_LIMIT: usize = 32 * 1024 * 1024;
const HELPER_SHA: &str = "6a933802323e0d9ac88c1525c5d7bcc5538f5d56bba87f142ce9b528ac636177";

// Keep reviewed controllers usable when only the agent is updated. The build
// retains the previous source pin here; no device-provided hash is accepted.
const PREVIOUS_HELPER_SHAS: &[&str] = &[
    "76ea4ee6e471a1db60f5a8ced7f141fae58a63e21f36dae2c4f4bbb940370510",
    "f5e1c9e627e3e978ff535de79b95ff920d7318e7ea3ce713e5b174efe313ca0c",
    "cf15a6290316dd6832873e35972831a590d70cf0734eb93dbcd96aab87fab6f1",
    "b2c3fcfafeccd50fa3000ad5f8f66f1e42ff157b295cdda11dddd31571612af7",
    "fe1f6d535ccee6ec0f9333c01108b00f35006209850ed641023dbb937dd30b48",
    "82a8b6655ff6cd43938ffe3735e8841599ef6116bf33079d8d203db9415ca3f2",
    "b5f581427afd423be3931473db2ce4b496a387b685ab3c48adf26cc597000f9a",
    "e00749ed2a6273c95a4b0563212313c81e54928f6564fdbd8f9616d12a4df6ba",
    "8aaece533e2503c7a501497bb1bf191f37a0ffbba067e7a7ff3a4c6f9623673f",
    "3b572cf943d16a66dae1d62515b216eceaf77d397035320eb3c08a5db0e21fc4",
    "a35d788005d4150cd909f85afc667073a03febd24b50a708facf506b051c8a65",
    "ff5859edb44d83fad9723ccdc142f28ce918b02fae3da929667726d32746986c",
    "4e8b92cc5089200f3fced24130e47e0918bf8931989af034f709344a42cd5b0d",
    "61ccaf5fa0361178dd6fe4a0104d964168f4f79a8453a8617a80a7403240d393",
    "46257e8e24397f097b3ce3e53067ad59b265803f66aeb2da6d216b05dd2e5db7",
    "dbf07f7551415816a66ac18148d45c582649c76529282902533d154f5299c58e",
    "cbcdb1ce6b5a94f7a5868c81f1dd920831e68074fcf3c1588148b5d33b954ba8",
    "6b0012fa060b4c64707d537ec1f0fd0a1b68c11a82a1c59c843d50e8e7e5c476",
    "f855efcae795ede354bfccf33b155792dc92c84cf86cdfce170edb0949e4bcac",
    "4ac4526e643afa63bb4a9d59405c35e7496c5dba825df82fb6be7990f067be85",
    "dbe5027504366f24bf9da3e3fc7605027aae375018a365d17645c239d096ab31",
    "b29d2c2b91fa9d4e5c659473728c13577e8b1a8cae4447231be31ba382511776",
    "fb6a965a016953e6b0be10983045f9c1df1dc80a3cc19a69db8e0311728919e7",
    "bfce3f936a7fa9303cdcc7b7f2312f009a7d99cc2d4d99ed12adad1326743244",
    "9093baba3b72f62094b298d336806d2b373e9c32431785caeaa089a7ba818618",
];
fn supported_helper(hash: &str) -> bool {
    hash == HELPER_SHA || PREVIOUS_HELPER_SHAS.contains(&hash)
}

fn error(status: u16, code: &str) -> (u16, Value) {
    (
        status,
        json!({"ok":false,"code":code,"error":"VPN settings could not be updated. Refresh the status before retrying."}),
    )
}
pub(crate) fn component_present() -> Option<bool> {
    match fs::symlink_metadata(HELPER) {
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => Some(false),
        _ if verified_hash().is_some() => Some(true),
        _ => None,
    }
}

// Before the unified build, 1.8.1 exposed USB and 1.9.0 exposed presets.
// Authorize the exact capabilities of each binary during a staged upgrade.
const PRESET_HELPER: &str = "9093baba3b72f62094b298d336806d2b373e9c32431785caeaa089a7ba818618";
// Metadata and the same bounded file read drive both discovery and dispatch.
const CABLE_HELPER: &str = "76ea4ee6e471a1db60f5a8ced7f141fae58a63e21f36dae2c4f4bbb940370510";

fn verified_hash() -> Option<String> {
    let root = fs::symlink_metadata("/data/zte-vpn").ok()?;
    if !root.is_dir() || root.uid() != 0 || root.mode() & 0o777 != 0o700 {
        return None;
    }
    let mut file = fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(HELPER).ok()?;
    let m = file.metadata().ok()?;
    if !m.is_file() || m.uid() != 0 || m.mode() & 0o122 != 0o100 || m.len() > 16 * 1024 * 1024 {
        return None;
    }
    let mut hash = Sha256::new();
    if std::io::copy(&mut file.by_ref().take(m.len() + 1), &mut hash).ok()? != m.len() {
        return None;
    }
    let digest = format!("{:x}", hash.finalize());
    supported_helper(&digest).then_some(digest)
}

fn supports_action(hash: &str, action: &str) -> bool {
    supported_helper(hash) && match action {
        "cable_status" | "set_cable" => matches!(hash, HELPER_SHA | CABLE_HELPER),
        name if name.starts_with("preset_") => matches!(hash, HELPER_SHA | PRESET_HELPER),
        _ => true,
    }
}

fn execute(body: &Value) -> (u16, Value) {
    let Some(hash) = verified_hash() else {
        return error(503, "VPN_NOT_INSTALLED");
    };
    let action = body["action"].as_str().unwrap_or_default();
    if !supports_action(&hash, action) {
        return error(404, if action.starts_with("preset_") { "VPN_PRESET_UNAVAILABLE" } else { "VPN_CABLE_UNAVAILABLE" });
    }
    let input = match serde_json::to_vec(body) {
        Ok(b) if b.len() <= REQUEST_LIMIT => b,
        _ => return error(400, "VPN_INVALID_REQUEST"),
    };
    let output = match process_runner::output(
        Command::new(HELPER).arg("request"),
        Some(&input),
        Duration::from_secs(220),
        2 * 1024 * 1024,
    ) {
        Ok(o) => o,
        Err(_) => return error(504, "VPN_OPERATION_TIMEOUT"),
    };
    let Ok(reply) = serde_json::from_slice::<Value>(&output.stdout) else {
        return error(502, "VPN_INVALID_RESPONSE");
    };
    if output.status.success() && reply["ok"] == true && reply["data"]["schema_version"] == 1 {
        return (200, reply);
    }
    let code = reply["code"]
        .as_str()
        .filter(|s| public_error_code(s))
        .unwrap_or("VPN_OPERATION_FAILED");
    error(
        if code == "VPN_BUSY" || code == "VPN_OTHER_TRANSACTION" {
            409
        } else {
            400
        },
        code,
    )
}
fn public_error_code(code: &str) -> bool {
    code.starts_with("VPN_") && code.len() < 64
        && code.bytes().all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_')
}
pub fn status() -> (u16, Value) {
    if matches!(fs::symlink_metadata("/data/zte-vpn"),Err(e) if e.kind()==std::io::ErrorKind::NotFound)
    {
        return (
            200,
            json!({"ok":true,"data":{"schema_version":1,"installed":false,"profiles":[]}}),
        );
    }
    execute(&json!({"action":"status"}))
}
// Preserve the existing typed cable endpoint. An unsupported controller
// cannot establish the selected network or accept a switch request.
pub fn cable_status() -> (u16, Value) {
    if matches!(fs::symlink_metadata(HELPER), Err(e) if e.kind() == std::io::ErrorKind::NotFound) {
        return error(404, "VPN_CABLE_UNAVAILABLE");
    }
    execute(&json!({"action":"cable_status"}))
}

pub fn cable_set(bytes: &[u8]) -> (u16, Value) {
    #[derive(serde::Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Selection { guest: bool }
    let Ok(value) = serde_json::from_slice::<Selection>(bytes) else {
        return error(400, "VPN_INVALID_REQUEST");
    };
    execute(&json!({"action":"set_cable","guest":value.guest}))
}

pub fn request(bytes: &[u8]) -> (u16, Value) {
    if bytes.len() > REQUEST_LIMIT {
        return error(400, "VPN_INVALID_REQUEST");
    }
    let Ok(body) = serde_json::from_slice::<Value>(bytes) else {
        return error(400, "VPN_INVALID_REQUEST");
    };
    let Some(action) = body["action"].as_str() else {
        return error(400, "VPN_INVALID_REQUEST");
    };
    if !public_action(action) {
        return error(400, "VPN_INVALID_REQUEST");
    }
    if action == "subscription_delete" && body["cascade"] != true {
        return error(409, "VPN_DELETE_CONFIRMATION_REQUIRED");
    }
    execute(&body)
}
fn public_action(action: &str) -> bool {
    [
        "import",
        "import_config",
        "save_ikev2",
        "subscription_import",
        "subscription_update",
        "subscription_delete",
        "subscription_details",
        "activate",
        "delete",
        "delete_profiles",
        "rename",
        "details",
        "screen_open",
        "screen_close",
        "set_enabled",
        "preset_save",
        "preset_delete",
        "preset_activate",
        "preset_deactivate",
        "preset_ping",
        "preset_preview",
        "preset_launcher",
        "configure_wifi",
        "recover",
    ]
    .contains(&action)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn structured_ikev2_save_is_a_public_action() {
        assert!(public_action("delete_profiles"));
        assert_eq!(request(br#"{"action":"subscription_delete","id":"old-client"}"#).1["code"],
            "VPN_DELETE_CONFIRMATION_REQUIRED");
        assert!(public_action("save_ikev2"));
        assert!(supports_action(HELPER_SHA, "preset_ping"));
        assert!(!supports_action(CABLE_HELPER, "preset_ping"));
        assert!(supports_action(PRESET_HELPER, "preset_save"));
        for hash in PREVIOUS_HELPER_SHAS {
            assert_eq!(supports_action(hash, "preset_save"), *hash == PRESET_HELPER);
            assert_eq!(supports_action(hash, "cable_status"), *hash == CABLE_HELPER);
        }
        assert!(public_action("preset_ping"));
        assert!(public_action("preset_preview"));
        assert!(public_action("preset_launcher"));
        assert!(!public_action("preset_select"));
        assert!(!public_action("ipsec"));
        assert!(!public_action("shell"));
        assert!(public_error_code("VPN_IKEV2_INVALID_CERTIFICATE"));
        assert!(!public_error_code("VPN_IKEV2_error: password"));
    }
    #[test]
    fn cable_support_depends_on_the_exact_installed_controller() {
        for action in ["set_cable", "cable_status"] {
            assert!(supports_action(CABLE_HELPER, action));
            assert!(supports_action(HELPER_SHA, action));
            assert!(!supports_action(PRESET_HELPER, action));
            assert!(!supports_action(&"f".repeat(64), action));
            assert!(!public_action(action));
        }
        assert!(supports_action(HELPER_SHA, "status"));
        assert!(supports_action(CABLE_HELPER, "status"));
        assert_eq!(cable_set(br#"{"guest":"yes"}"#).0, 400);
        assert_eq!(cable_set(br#"{"guest":false,"extra":1}"#).0, 400);
    }
    #[test]
    fn previous_b31_controller_remains_supported_after_agent_update() {
        assert!(supported_helper(HELPER_SHA));
        for previous in PREVIOUS_HELPER_SHAS {
            assert!(supported_helper(previous));
        }
        // Agent-only upgrades must retain the delivered 1.24.22 controller and
        // the first reviewed 1.25 candidate already installed on the test modem.
        assert!(supported_helper("b5f581427afd423be3931473db2ce4b496a387b685ab3c48adf26cc597000f9a"));
        assert!(supported_helper("e00749ed2a6273c95a4b0563212313c81e54928f6564fdbd8f9616d12a4df6ba"));
        assert!(!supported_helper(&"f".repeat(64)));
        assert!(!supported_helper(""));
        assert!(!supported_helper(&HELPER_SHA.to_uppercase()));
    }
    #[test]
    fn rejects_internal_commands_before_execution() {
        for action in ["integrity", "hook-network", "shell", ""] {
            let (s, b) = request(&serde_json::to_vec(&json!({"action":action})).unwrap());
            assert_eq!(s, 400);
            assert_eq!(b["code"], "VPN_INVALID_REQUEST");
        }
    }
    #[test]
    fn public_error_never_contains_profile() {
        let (_, b) = error(400, "VPN_INVALID_KEY");
        assert!(!b.to_string().contains("vless://"));
    }
}
