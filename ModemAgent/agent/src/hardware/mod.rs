//! Read-only agent adapter. Never start a process, acquire a modem write lock,
//! query the card, or return raw firmware, identifiers, paths or driver errors.
mod catalog;
pub(crate) mod usb;

use crate::{cache::Observed, system::FirmwareInfo};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::fs::OpenOptions;
use std::io::{self, Read};
use std::os::unix::fs::OpenOptionsExt;
use std::sync::Mutex;
use std::time::Duration;

static CHECK: Mutex<()> = Mutex::new(());

#[derive(Clone, Copy, PartialEq, Debug)]
enum Finding {
    Observed,
    Verified,
    NoSample,
    Missing,
    Unverified,
    Unsupported,
    CardCheck,
    NotBuilt,
}

impl Finding {
    fn codes(self) -> (&'static str, &'static str) {
        match self {
            Self::Observed => ("prerequisites_met", "observed"),
            Self::Verified => ("prerequisites_met", "verified"),
            Self::NoSample => ("unknown", "no_sample"),
            Self::Missing => ("blocked", "missing"),
            Self::Unverified => ("unknown", "unverified"),
            Self::Unsupported => ("blocked", "unsupported"),
            Self::CardCheck => ("unknown", "card_check"),
            Self::NotBuilt => ("blocked", "not_built"),
        }
    }

    fn reading(valid: bool) -> Self {
        if valid {
            Self::Observed
        } else {
            Self::NoSample
        }
    }

    fn component(verified: Option<bool>) -> Self {
        match verified {
            Some(true) => Self::Verified,
            Some(false) => Self::Missing,
            None => Self::Unverified,
        }
    }
}

fn battery() -> Finding {
    let mut raw = String::new();
    let result = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open("/sys/class/power_supply/battery/capacity")
        .and_then(|file| file.take(32).read_to_string(&mut raw));
    match result {
        Err(err) if err.kind() == io::ErrorKind::NotFound => Finding::Missing,
        Ok(1..=31) => Finding::reading(raw.trim().parse::<u8>().is_ok_and(|n| n <= 100)),
        _ => Finding::NoSample,
    }
}

fn display_file(path: &str, limit: u64, pins: &[&str]) -> io::Result<bool> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(path)?;
    let meta = file.metadata()?;
    if !meta.is_file() || meta.len() == 0 || meta.len() > limit {
        return Err(io::Error::from(io::ErrorKind::InvalidData));
    }
    let mut hash = Sha256::new();
    if io::copy(&mut file.take(meta.len() + 1), &mut hash)? != meta.len() {
        return Err(io::Error::from(io::ErrorKind::InvalidData));
    }
    Ok(pins.contains(&format!("{:x}", hash.finalize()).as_str()))
}

fn display() -> Finding {
    if std::env::consts::ARCH != catalog::DISPLAY_ARCH || unsafe { libc::geteuid() } != 0 {
        return Finding::Unsupported;
    }
    for (path, limit, pins) in [
        (
            "/usr/bin/zte_topsw_devui",
            16 * 1024 * 1024,
            catalog::DISPLAY_IMAGES,
        ),
        (
            "/etc/init.d/zte_topsw_devui",
            128 * 1024,
            catalog::DISPLAY_SERVICES,
        ),
    ] {
        match display_file(path, limit, pins) {
            Ok(true) => (),
            Ok(false) => return Finding::Unsupported,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Finding::Missing,
            Err(_) => return Finding::Unverified,
        }
    }
    Finding::Verified
}

fn reading_number(value: &Value) -> Option<f64> {
    value.as_f64().or_else(|| value.as_str()?.trim().parse().ok())
}

fn has_thermal(v: &Value) -> bool {
    reading_number(&v["cpuss_temp"]).is_some_and(|t| (-60.0..=160.0).contains(&t))
}

fn has_signal(v: &Value) -> bool {
    ["lte_rsrp", "nr5g_rsrp"].iter().any(|key| {
        reading_number(&v[*key]).is_some_and(|dbm| (-160.0..=-10.0).contains(&dbm))
    })
}

fn report(mut inspect: impl FnMut(&str) -> Finding) -> Value {
    let features: Vec<_> = catalog::WEB
        .iter()
        .map(|id| {
            let (state, reason) = inspect(id).codes();
            json!({"id":id, "state":state, "reason":reason})
        })
        .collect();
    json!({"ok":true, "data":{
        "schema":1, "scope":"agent", "agent_version":crate::AGENT_VERSION, "features":features
    }})
}

pub fn snapshot(
    firmware: &Observed<FirmwareInfo>,
    radio: &Observed<Value>,
    wan: &Observed<Value>,
    thermal: &Observed<Value>,
) -> (u16, Value) {
    // Limit expensive file checks to one reader. Never block dashboard polling.
    let Ok(_check) = CHECK.try_lock() else {
        return (503, json!({"ok":false,"code":"CAPABILITIES_BUSY"}));
    };
    let recent = Duration::from_secs(45);
    let response = report(|id| match id {
        "memory" => Finding::reading(
            crate::system::read_meminfo()
                .is_some_and(|m| m.total_kb > 0 && m.available_kb <= m.total_kb),
        ),
        "battery" => battery(),
        "firmware" => Finding::reading(firmware.confirms(Duration::from_secs(300), |f| {
            f.integrate_version.is_some() || f.wa_inner_version.is_some()
        })),
        "signal" => Finding::reading(radio.confirms(recent, has_signal)),
        "wan" => Finding::reading(wan.confirms(recent, |v| v["up"].is_boolean())),
        "thermal" => Finding::reading(thermal.confirms(recent, has_thermal)),
        "vpn" => Finding::component(crate::vpn::component_present()),
        "ttl" => Finding::component(crate::ttl::component_present()),
        "launcher" => display(),
        "esim" if cfg!(feature = "esim") => Finding::CardCheck,
        "esim" => Finding::NotBuilt,
        _ => Finding::Unverified,
    });
    (200, response)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn report_is_ordered_minimal_and_never_grants_write_access() {
        let data = report(|_| Finding::Verified);
        let rows = data["data"]["features"].as_array().unwrap();
        assert_eq!(rows.len(), 10);
        for (row, id) in rows.iter().zip(catalog::WEB) {
            assert_eq!(
                row,
                &json!({"id":id,"state":"prerequisites_met","reason":"verified"})
            );
        }
        assert_eq!(Finding::component(None).codes(), ("unknown", "unverified"));
        assert_eq!(
            Finding::component(Some(false)).codes(),
            ("blocked", "missing")
        );
        assert_eq!(
            Finding::component(Some(true)).codes(),
            ("prerequisites_met", "verified")
        );
        assert!(!has_signal(&json!({"network_type":"5G","lte_rsrp":"0"})));
        assert!(has_signal(&json!({"nr5g_rsrp":"-95"})));
    }

    #[test]
    fn accepts_numeric_telemetry_and_rejects_empty_or_out_of_range_samples() {
        assert!(has_signal(&json!({"lte_rsrp":-103,"nr5g_rsrp":0})));
        assert!(has_thermal(&json!({"cpuss_temp":39})));
        assert!(has_thermal(&json!({"cpuss_temp":" 39.5 "})));
        for sample in [json!(""), json!("0x10"), json!("39C"), json!("NaN"), json!(161), Value::Null] {
            assert!(!has_thermal(&json!({"cpuss_temp":sample})));
        }
    }

    #[test]
    fn component_reader_rejects_symlinks_wrong_pins_and_oversize() {
        let dir = std::env::temp_dir().join(format!("zte-display-{}", std::process::id()));
        std::fs::create_dir(&dir).unwrap();
        let image = dir.join("component");
        let link = dir.join("link");
        std::fs::write(&image, b"example").unwrap();
        std::os::unix::fs::symlink(&image, &link).unwrap();
        let pins = [format!("{:x}", Sha256::digest(b"example"))];
        let pins = [pins[0].as_str()];
        assert!(display_file(image.to_str().unwrap(), 7, &pins).unwrap());
        assert!(!display_file(image.to_str().unwrap(), 7, &["wrong"]).unwrap());
        assert!(display_file(link.to_str().unwrap(), 7, &pins).is_err());
        assert!(display_file(image.to_str().unwrap(), 6, &pins).is_err());
        std::fs::remove_dir_all(dir).unwrap();
    }
}
