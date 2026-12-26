#!/usr/bin/env python3
"""Regenerate the public package index from the tracked lockfiles, offline."""
import argparse
import json
from pathlib import Path
import tomllib
from urllib.parse import quote

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "docs" / "PACKAGES.md"
LOCKS = {
    "Cargo": ["ModemAgent/Cargo.lock", "tools/removable-euicc/device/Cargo.lock",
              "tools/radio-inspect/Cargo.lock"],
    "npm": ["ModemAgent/web-app/package-lock.json"],
    "NuGet": ["Windows_x64/src/packages.lock.json", "Windows_x64/ui-smoke/host.packages.lock.json"],
}
REGISTRY = {"Cargo": "https://crates.io/crates/", "npm": "https://www.npmjs.com/package/",
            "NuGet": "https://www.nuget.org/packages/"}


def packages(kind, path):
    if kind == "Cargo":
        for item in tomllib.loads(path.read_text(encoding="utf-8"))["package"]:
            if "source" in item:
                if not item["source"].startswith("registry+https://github.com/rust-lang/crates.io-index"):
                    raise ValueError(f"Review source for {item['name']}")
                yield item["name"], item["version"]
    elif kind == "npm":
        for key, item in json.loads(path.read_bytes())["packages"].items():
            if key:
                yield item.get("name", key.rsplit("node_modules/", 1)[-1]), item["version"]
    else:
        for dependencies in json.loads(path.read_text(encoding="utf-8-sig"))["dependencies"].values():
            for name, item in dependencies.items():
                if item["type"] != "Project":
                    yield name, item["resolved"]


def render():
    lines = ["# Зависимости по файлам версий / Locked packages", "",
             "Спасибо авторам и сопровождающим этих пакетов. Список включает прямые и косвенные "
             "зависимости, а также пакеты для сборки, тестов и других платформ.", "",
             "Thank you to all package authors and maintainers. The index includes direct, transitive, "
             "build, test and platform-specific dependencies. Only a subset ships in each archive.", "",
             "[Другие проекты](../README.ru.md#благодарности) · [Other projects](../README.md#acknowledgements) "
             "· [Notices](../THIRD_PARTY_NOTICES.md) · [Rust licenses](../licenses/Rust-dependencies.txt)", "",
             "Обновление / Regenerate with `python3 tools/list_packages.py` (Python 3.11+).", ""]
    for kind, sources in LOCKS.items():
        by_name = {}
        for source in sources:
            for name, version in packages(kind, ROOT / source):
                by_name.setdefault(name, {}).setdefault(version, set()).add(source)
        lines.extend([f"## {kind} · {len(by_name)}", ""])
        for index, source in enumerate(sources, 1):
            lines.append(f"{index}. [{source}](../{source})")
        lines.extend(["", "| Пакет / Package | Версия / Version | Файл / File |", "| --- | --- | --- |"])
        for name in sorted(by_name, key=str.casefold):
            url = REGISTRY[kind] + quote(name, safe="@/")
            for version, origins in sorted(by_name[name].items()):
                refs = ", ".join(str(i) for i, s in enumerate(sources, 1) if s in origins)
                lines.append(f"| [{name}]({url}) | `{version}` | {refs} |")
        lines.append("")
    return "\n".join(lines)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    content = render()
    if args.check:
        if not OUT.exists() or OUT.read_text(encoding="utf-8") != content:
            raise SystemExit("Run python3 tools/list_packages.py to refresh docs/PACKAGES.md")
    else:
        OUT.write_text(content, encoding="utf-8", newline="\n")
