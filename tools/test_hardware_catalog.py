#!/usr/bin/env python3
"""Offline invariants across desktop, agent, web and the on-device backup producer."""
from copy import deepcopy
import json
from pathlib import Path
import unittest

import generate_hardware_catalog as generator


class HardwareCatalogTests(unittest.TestCase):
    def setUp(self):
        self.catalog = json.loads((generator.ROOT / "ModemAgent/hardware/catalog.json").read_text(),
                                  object_pairs_hook=generator.unique)
        assets = generator.ROOT / "MacIMEI/Resources"
        self.spec = json.loads((assets / "FirmwareResearch/probes.json").read_text())
        self.reader = (assets / "DeviceBackups/reader.sh").read_text()

    def test_platform_plans(self):
        mac, mac_reads = generator.plan(self.spec, self.catalog, "macos")
        win, win_reads = generator.plan(self.spec, self.catalog, "windows")
        self.assertEqual(mac, [*dict.fromkeys(mac)])
        self.assertEqual([x for x in mac if x != "full-restore"], win)
        self.assertEqual((len(mac), len(win), len(mac_reads), len(win_reads)), (17, 16, 28, 27))
        self.assertEqual(set(win_reads) - set(mac_reads), set())
        self.assertFalse({"preparation", "ssh"}.intersection(mac))
        self.assertEqual(len(list(generator.bindings(self.catalog, self.spec))), 4)
        self.assertEqual(len(list(generator.bindings(self.catalog, None))), 2)

    def test_desktop_aliases_cannot_hide_new_requirements(self):
        ssh = next(feature for feature in self.spec["features"] if feature["id"] == "ssh")
        ssh["requirements"].pop()
        with self.assertRaisesRegex(ValueError, "Divergent alias"):
            generator.plan(self.spec, self.catalog, "macos")

    def test_invalid_catalogs_are_rejected(self):
        mutations = [
            lambda c: c.update(discoveryRevision=0),
            lambda c: c["web"].append("ttl"),
            lambda c: c["unknownValues"].remove("conflicting"),
            lambda c: c["destinations"].pop("vpn"),
            lambda c: c["destinations"].update(vpn="untrusted(route)"),
            lambda c: c["display"].update(architecture="armv7l"),
            lambda c: c["display"]["ui"].pop(),
            lambda c: c["display"]["service"].append("a" * 64),
            lambda c: c["display"]["service"].append("bad"),
            lambda c: c["storage"]["partitions"][0].update(device="/dev/../bad"),
            lambda c: c["storage"]["partitions"][0].update(bytes=513),
            lambda c: c["storage"]["partitions"][0].update(bytes=512),
            lambda c: c["storage"]["targets"].reverse(),
        ]
        for change in mutations:
            catalog = deepcopy(self.catalog)
            change(catalog)
            with self.subTest(catalog=catalog), self.assertRaises(ValueError):
                list(generator.bindings(catalog, self.spec))
        with self.assertRaises(ValueError):
            json.loads('{"schema": 1, "schema": 1}', object_pairs_hook=generator.unique)

    def test_reader_and_probe_have_independent_layout_guards(self):
        generator.check_storage_reader(self.catalog, self.reader)
        for previous, new in [("expected=8192", "expected=1"), ("bytes=20971520", "bytes=0"),
                              (self.catalog["storage"]["images"][0], "0" * 64)]:
            with self.assertRaises(ValueError):
                generator.check_storage_reader(self.catalog, self.reader.replace(previous, new, 1))

    def test_full_backup_requires_the_lock_used_by_both_helpers(self):
        backup = next(f for f in self.spec["features"] if f["id"] == "full-backup")
        lock = next(r for r in backup["requirements"] if r["fact"] == "tool_flock")
        self.assertEqual((lock["probe"], lock["equals"]), ("tools-packages", "1"))
        self.assertNotIn("platforms", lock)
        for platform in ("MacIMEI", "Windows_x64"):
            script = generator.ROOT / platform / "Resources/SystemBackups/device.sh"
            self.assertIn("flock -n 9 || fail HELPER_BUSY", script.read_text())

    def test_local_probe_mirrors_are_identical(self):
        source = Path("Resources/FirmwareResearch/probes.json")
        self.assertEqual((generator.ROOT / "MacIMEI" / source).read_bytes(),
                         (generator.ROOT / "Windows_x64" / source).read_bytes())


if __name__ == "__main__":
    unittest.main()
