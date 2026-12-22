#!/usr/bin/env python3
"""Compare production Swift and C# policy decisions offline on Apple Silicon.

Requires the same compiler, .NET SDK and local package cache as the native tests.
No connection, credential or device access is needed.
"""
from pathlib import Path
import json
import os
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from generate_hardware_catalog import ROOT, plan, require, unique

MAC = ROOT / "MacIMEI"
WIN = ROOT / "Windows_x64"
HARNESS = ROOT / "tools/hardware-parity"


def samples(spec, common):
    features = [f for f in spec["features"] if f["id"] in common]
    keys = sorted({(r["probe"], r["fact"]) for f in features for r in f["requirements"]})
    for profile in [*spec["profiles"], None]:
        name = profile["id"] if profile else ""
        facts = {}
        for feature in features:
            for rule in feature["requirements"]:
                if not rule.get("profiles") or name in rule["profiles"]:
                    facts.setdefault(rule["probe"], {})[rule["fact"]] = rule["equals"]
        if profile:
            facts["identity"]["architecture"] = profile["architecture"]
            facts["firmware-hashes"]["firmware_sha256"] = profile.get("firmwareSHA256") or "absent"
            facts["firmware-hashes"]["router_sha256"] = profile["routerSHA256"]
            for rule in profile.get("identityRequirements") or []:
                facts.setdefault(rule["probe"], {})[rule["fact"]] = rule["equals"]
        else:
            facts["firmware-hashes"]["router_sha256"] = "unrecognized"
        for bound, lost in [(True, False), (False, False), (True, True)]:
            yield dict(profile=name, facts=facts, bound=bound, lost=lost)
        for probe, fact in keys:
            for value in ("unknown", "0", "1", None):
                changed = dict(facts)
                changed[probe] = dict(facts.get(probe, {}))
                if value is None:
                    changed[probe].pop(fact, None)
                else:
                    changed[probe][fact] = value
                yield dict(profile=name, probe=probe, fact=fact, value=value,
                           facts=changed, bound=True, lost=False)


def evaluate(work, cases):
    inputs = work / "samples.json"
    inputs.write_text(json.dumps(cases))
    sources = [p for p in sorted((MAC / "Sources").glob("*.swift"))
               if (not p.name.startswith(("UI", "AppModel")) or p.name == "AppModelSSHTarget.swift")
               and p.name != "Main.swift"]
    swift = work / "probe"
    subprocess.run(["/usr/bin/swiftc", "-module-cache-path", work / "modules", "-swift-version", "5",
                    "-target", "arm64-apple-macosx13.0", "-parse-as-library", "-j", "4", *sources,
                    HARNESS / "Probe.swift", "-o", swift], check=True)

    # Reuse the production source links, target framework and package versions
    # of the Windows research tests. Only the test entry point differs.
    directory = WIN / "research-tests"
    project = ET.parse(directory / "ResearchTests.csproj")
    for item in project.findall(".//Compile"):
        item.set("Include", str(directory / item.get("Include")))
    project.write(work / "Parity.csproj", encoding="utf-8")
    shutil.copyfile(HARNESS / "Program.cs", work / "Program.cs")
    packages = Path(os.environ.get("NUGET_PACKAGES", Path.home() / ".nuget/packages"))
    subprocess.run(["dotnet", "build", work / "Parity.csproj", "--source", packages,
                    "-p:UseSharedCompilation=false", "-o", work / "out"], check=True)

    def read(command):
        data = subprocess.check_output([*command, inputs], text=True)
        return [json.loads(row, object_pairs_hook=unique) for row in data.splitlines()]

    return (read([swift, MAC / "Resources"]),
            read(["dotnet", work / "out/Parity.dll", WIN / "Resources/FirmwareResearch/probes.json"]))


def compare(cases, common, mac, win):
    differences = 0
    for sample, left, right in zip(cases, mac, win, strict=True):
        description = {k: v for k, v in sample.items() if k != "facts"}
        require(set(left) == common | {"full-restore", "_profile"} and set(right) == common | {"_profile"},
                "Unexpected platform scope")
        require(left["_profile"] == right["_profile"], f"Profile mismatch for {description}")
        if "probe" not in sample:
            require(left["_profile"] == sample["profile"], f"Profile not recognized for {description}")
        if "expected" in sample:
            for key, state in sample["expected"].items():
                require(left[key] == state, f"Recorded B31 result changed for macOS {key}")
                if key in common:
                    require(right[key] == state, f"Recorded B31 result changed for Windows {key}")
        for key in common:
            if sample["lost"]:
                require(left[key] == right[key] == "unknown", f"Interrupted survey confirmed {key}")
            if not sample["bound"]:
                require("prerequisites_met" not in (left[key], right[key]), f"Partial binding confirmed {key}")
            if left[key] == right[key]:
                continue
            # The two Windows package installers implement a mkdir fallback.
            # Both system backup helpers always require flock.
            exception = (key in {"diagnostic-apps", "opkg"} and sample.get("probe") == "tools-packages"
                         and sample.get("fact") == "tool_flock" and sample.get("value") != "1"
                         and left[key] == ("blocked" if sample["value"] == "0" else "unknown")
                         and right[key] == "prerequisites_met")
            require(exception, f"{key} differs for {description}: {left[key]} / {right[key]}")
            differences += 1
    print(f"PASS {len(cases)} cases, {len(cases) * len(common)} decisions, "
          f"{differences} documented platform differences")


def main():
    spec = json.loads((MAC / "Resources/FirmwareResearch/probes.json").read_text(), object_pairs_hook=unique)
    catalog = json.loads((ROOT / "ModemAgent/hardware/catalog.json").read_text(), object_pairs_hook=unique)
    common = set(plan(spec, catalog, "windows")[0])
    cases = list(samples(spec, common))
    # A de-identified, recorded SSH survey. Only values from the public
    # manifest and the tokens "different"/"unknown" may occur as evidence.
    recorded = json.loads((HARNESS / "b31.json").read_text(), object_pairs_hook=unique)
    require(set(recorded["expected"]) == common | {"full-restore"}, "Missing recorded state")
    cases.append(recorded)
    with tempfile.TemporaryDirectory(prefix="zte-policy-") as directory:
        compare(cases, common, *evaluate(Path(directory), cases))


if __name__ == "__main__":
    main()
