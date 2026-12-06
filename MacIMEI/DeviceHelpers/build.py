#!/usr/bin/env python3
"""Build modem-side Linux arm64 helpers, without accessing a modem."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parent
NAMES = ("zte_nv", "zte_config", "zte_config_read")

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def entry(name):
    source, binary = ROOT / "src" / (name + ".c"), ROOT / "bin" / name
    data = binary.read_bytes()
    if binary.is_symlink() or data[:6] != b"\x7fELF\x02\x01" or data[18:20] != b"\xb7\x00":
        raise SystemExit(f"{name}: expected a regular Linux AArch64 ELF")
    return {"name": name, "source_sha256": sha(source),
            "binary_sha256": hashlib.sha256(data).hexdigest(), "size": len(data)}

def build():
    compiler = os.environ.get("ZTE_CROSS_CC") or shutil.which("aarch64-linux-musl-gcc")
    if not compiler:
        raise SystemExit("Install aarch64-linux-musl-gcc, or set ZTE_CROSS_CC")
    (ROOT / "bin").mkdir(exist_ok=True)
    for name in NAMES:
        source, output = ROOT / "src" / (name + ".c"), ROOT / "bin" / name
        command = [compiler, "-std=c11", "-Os", "-Wall", "-Wextra", "-Werror",
                   "-fstack-protector-strong", "-s", f"-ffile-prefix-map={ROOT}=DeviceHelpers",
                   str(source), "-ldl", "-pthread", "-o", str(output)]
        subprocess.run(command, check=True)
    manifest = {"platform": "Linux aarch64 musl (modem-side, not macOS)",
                "compiler": subprocess.check_output([compiler, "--version"], text=True).splitlines()[0],
                "plan_io_sha256": sha(ROOT / "src/plan_io.h"),
                "private_device_data_embedded": False, "helpers": [entry(name) for name in NAMES]}
    (ROOT / "bin/manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")

def verify():
    receipt = json.loads((ROOT / "bin/manifest.json").read_text())
    if receipt["plan_io_sha256"] != sha(ROOT / "src/plan_io.h") or receipt["helpers"] != [entry(n) for n in NAMES]:
        raise SystemExit("IMEI helper build receipt differs from current sources or binaries. Rebuild DeviceHelpers.")
    print("Verified three AArch64 IMEI helpers against their sources and build receipt.")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Verify the existing build without a cross compiler")
    if not parser.parse_args().check:
        build()
    verify()
