#!/usr/bin/env python3
"""Bootstrap snapshot guards, including rebuilds outside a Git checkout."""
from pathlib import Path
import hashlib
import importlib.util
import io
import json
import re
import shutil
import sys
import subprocess
import tempfile
import tarfile
import unittest
from unittest.mock import patch
import package_resources as packaging
import package_permanent as permanent

_SPEC = importlib.util.spec_from_file_location("sync_public_resources", Path(__file__).resolve().parents[2] / "Windows_x64/sync_public_resources.py")
sync = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(sync)


class BootstrapSnapshotTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        (self.root / 'tools').mkdir()
        project = Path(__file__).resolve().parents[2]
        for name in ('third_party/lpac/src/version.h.in', 'third_party/lpac/cmake/git-version.cmake'):
            target = self.root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes((project / name).read_bytes())
        self.path = self.root / 'tools/dependencies.json'
        self.baseline = b'{"fixture": "pinned bootstrap"}\n'
        self.sha = hashlib.sha256(self.baseline).hexdigest()
        for name, value in [('ROOT', self.root), ('BASELINE_DEPENDENCIES_SHA', self.sha)]:
            context = patch.object(packaging, name, value)
            context.start()
            self.addCleanup(context.stop)

    def test_extracted_snapshot_requires_no_git(self):
        self.path.write_bytes(self.baseline)
        with patch.object(packaging.subprocess, 'run') as run:
            self.assertEqual(packaging.baseline_dependencies(), self.baseline)
            run.assert_not_called()

    def test_changed_current_metadata_uses_exact_pinned_ref(self):
        self.path.write_bytes(b'{"fixture": "new release"}')
        result = subprocess.CompletedProcess([], 0, stdout=self.baseline)
        with patch.object(packaging.subprocess, 'run', return_value=result) as run:
            self.assertEqual(packaging.baseline_dependencies(), self.baseline)
            self.assertEqual(run.call_args.args[0], ['git', 'show', packaging.BASELINE_REF + ':tools/dependencies.json'])
            self.assertTrue(run.call_args.kwargs['check'])

    def test_changed_ref_content_refuses(self):
        self.path.write_bytes(b'new release')
        result = subprocess.CompletedProcess([], 0, stdout=b'not pinned')
        with patch.object(packaging.subprocess, 'run', return_value=result):
            with self.assertRaises(SystemExit):
                packaging.baseline_dependencies()

    def test_missing_ref_never_falls_back_to_new_metadata(self):
        self.path.write_bytes(b'new release')
        with patch.object(packaging.subprocess, 'run', side_effect=subprocess.CalledProcessError(128, ['git'])):
            with self.assertRaises(subprocess.CalledProcessError):
                packaging.baseline_dependencies()

    def test_archive_is_identical_before_and_after_lpac_build(self):
        self.path.write_bytes(self.baseline)
        clean, _ = packaging.source_archive()
        name = 'third_party/lpac/src/version.h'
        with tarfile.open(fileobj=io.BytesIO(clean)) as archive:
            header = archive.extractfile(name).read()
        local = self.root / name
        self.assertFalse(local.exists())
        local.write_bytes(header)
        self.assertEqual(packaging.source_archive()[0], clean)
        local.write_bytes(b'incorrect build header')
        with self.assertRaises(ValueError):
            packaging.source_archive()

    def test_extracted_archive_can_run_build_pin_tests_without_checkout(self):
        project = Path(__file__).resolve().parents[2]
        self.path.write_bytes(self.baseline)
        inputs = ['tools/generate_hardware_catalog.py', 'ModemAgent/hardware/catalog.json',
                  'ModemAgent/agent/src/hardware/catalog.rs', 'ModemAgent/web-app/src/data/capabilityIds.ts',
                  'MacIMEI/Resources/DeviceBackups/reader.sh', 'tools/build.py', 'tools/test_build_pins.py', 'tools/check_cleanup_compatibility.py',
                  'ModemAgent/launcher/tests/test_esim_model.py', 'ModemAgent/launcher/tests/test_ui_interaction.py',
                  'ModemAgent/launcher/tests/test_network_name.py', 'tools/removable-euicc/device/src/target.rs',
                  'tools/removable-euicc/device/tests/stdio_headers.rs', 'docs/UNIFIED-SIM.md',
                  'MacIMEI/Tests/test_agent_absence_proof.py','MacIMEI/Sources/AccessAgentReuse.swift','Windows_x64/src/Core/AccessAgentReusePolicy.cs',
                  'MacIMEI/Tests/test_component_cleanup.py', 'MacIMEI/Tests/test_onboarding_install.py',
                  'MacIMEI/Tests/test_onboarding_startup.py', 'MacIMEI/Tests/agent_installation_test.py',
                  'tools/esim-app/test_dashboard_installer.py', 'tools/esim-app/test_dashboard_migration_contract.py',
                  'MacIMEI/Resources/Onboarding/clean-components.sh',
                  'MacIMEI/Resources/Onboarding/setup-agent.sh',
                  'MacIMEI/Resources/Onboarding/start_zte_imei_studio.sh',
                  'MacIMEI/Resources/AgentInstallation/manager.sh',
                  'MacIMEI/Resources/AgentInstallation/dashboard.sh', 'ModemAgent/agent/src/vpn.rs']
        inputs += ['MacIMEI/Resources/VPN/'+name for name in [
            'service.sh','manager.sh','firewall.sh','configure.lua','ikev2.sh','launcher-service.sh',
            'update-agent.sh','stop-owned-listener.sh','update-rc-local.sh',
            'start-dashboard.sh','dashboard-html.sh','preserve-dashboard-assets.sh']]
        # Every pre-build Python check must be present in this fixture, so adding
        # another --tests entry cannot silently escape archive membership checks.
        build_checks = re.findall(r"run\(\[sys\.executable,ROOT/'([^']+\.py)'", (project/'tools/build.py').read_text())
        self.assertTrue(build_checks)
        self.assertLessEqual(set(build_checks), set(inputs))
        for name in inputs:
            target = self.root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes((project / name).read_bytes())
        archive_bytes, _ = packaging.source_archive()
        extracted = self.root / 'extracted'
        with tarfile.open(fileobj=io.BytesIO(archive_bytes), mode='r:gz') as archive:
            for name in inputs:
                self.assertEqual(archive.extractfile(name).read(), (project / name).read_bytes())
            archive.extractall(extracted, filter='data')
        result = subprocess.run([sys.executable, 'tools/generate_hardware_catalog.py', '--check', '--agent-only'],
                                cwd=extracted, capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('verified (2 bindings)', result.stdout)
        result = subprocess.run([sys.executable, 'tools/test_build_pins.py'], cwd=extracted,
                                capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Ran 4 tests', result.stderr)
        result = subprocess.run([sys.executable, 'tools/check_cleanup_compatibility.py', '--source-only'],
                                cwd=extracted, capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('PASS', result.stdout)


class AgentUpgradeRetentionTests(unittest.TestCase):
    """Run real generator entrypoints against tiny isolated fixture resources."""
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.mac = self.root / 'MacIMEI/Resources'
        self.win = self.root / 'Windows_x64'
        self.first = '1' * 64
        self.historical = '2' * 64
        self.custom = 'f' * 64
        self.swift = self.root / 'MacIMEI/Sources/BundledAgent.swift'
        # Synthetic packaging fixtures contain no hardware catalog or probe plans.
        check = patch.object(sync, 'check_hardware_catalog')
        check.start()
        self.addCleanup(check.stop)
        self.cs = self.win / 'src/Core/AgentPackage.cs'
        self.put(self.swift, 'enum BundledAgent {\n    static let version = "1.0.0"\n    static let sha256 = "' + self.first + '"\n    static let dashboardInstallerSHA256 = "' + self.historical + '"\n    static let supportedUpgradeHashes: Set<String> = [sha256,\n        "' + self.historical + '" // reviewed fixture release\n    ]\n}\n')
        self.put(self.cs, 'public static class AgentPackage {\n    public const string Version = "1.0.0";\n    public const string Sha256 = "' + self.first + '";\n    public static readonly IReadOnlySet<string> SupportedUpgradeHashes = new[] { Sha256,\n        "' + self.historical + '",\n    }.ToFrozenSet(StringComparer.Ordinal);\n}\n')
        self.put(self.root / 'MacIMEI/Sources/VPNSettings.swift', '\n'.join('static let '+key+' = "'+self.historical+'"' for key in ['launcherHash','helperHash','dashboardIndexHash']) + '\nstatic let supportedStatusHashes: Set<String> = [helperHash, \"' + self.first + '\"]')
        for relative, fields in sync.PINS.items():
            if relative == 'src/Core/AgentPackage.cs': continue
            self.put(self.win / relative, '\n'.join('const string '+key+' = "'+self.historical+'";' for key in fields))
        vpn_cs = self.win/'src/Features/VpnFeatures.cs'
        vpn_cs.write_text(vpn_cs.read_text() + '\nprivate static readonly FrozenSet<string> SupportedVpnStatusHashes = new[] { VpnHelperHash, \"' + self.first + '\", }.ToFrozenSet(StringComparer.Ordinal);\n')
        self.put(self.root / 'ModemAgent/agent/Cargo.toml', '[package]\nname = "zte-agent"\nversion = "2.11.0"\n')
        self.put(self.root / 'ModemAgent/target/aarch64-unknown-linux-musl/release/zte-vpnctl', 'synthetic controller')
        self.put(self.root / 'ModemAgent/vpnctl/THIRD-PARTY.txt', 'synthetic license')
        self.put(self.root / 'ModemAgent/web-app/dist/index.html', 'synthetic dashboard')
        self.put(self.root / 'ModemAgent/web-app/node_modules/jsqr/LICENSE', 'synthetic license')
        self.put(self.mac / 'Onboarding/clean-components.sh', ''.join(
            'cleanup_' + kind + '_sha=' + self.first + '\n' for kind in ('controller', 'manager', 'configure')))
        self.put(self.mac / 'VPN/install.sh', 'controller_sha=' + self.first + '\n')
        for name in ['manager.sh','configure.lua','firewall.sh','nft-guard.nft','dnsmasq.conf','service.sh','ikev2.sh','ikev2-updown.sh','nft-ikev2-guard.nft','launcher.so','launcher.sha256','dashboard-uhttpd','start-dashboard.sh','dashboard-html.sh','stop-owned-listener.sh','update-rc-local.sh','preserve-dashboard-assets.sh']:
            self.put(self.mac / 'VPN' / name, 'synthetic '+name)
        self.put(self.mac / 'VPN/README.md', 'обновление агента 2.7.0-vpn.1')
        self.put(self.mac / 'VPN/upgrade-controller.sh', 'helper_sha='+self.first+'\ncase "$old" in '+self.historical+'|"$helper_sha") :;; esac\n'+''.join(key+'='+self.first+'\n' for key in ['manager_sha','configure_sha','firewall_sha','nft_guard_sha','dnsmasq_sha','service_sha','ikev2_sha','ikev2_updown_sha','nft_ikev2_sha']))
        self.put(self.mac / 'VPN/update-agent.sh', 'agent_sha='+self.first+'\ncase "$old" in '+self.historical+'|"$agent_sha") :;; esac\ndashboard_sha='+self.first+'\ndashboard_installer_sha='+self.first+'\n')
        self.put(self.mac / 'AgentInstallation/dashboard.sh', 'payload_sha='+self.first+'\n')
        self.put(self.mac / 'AgentInstallation/manager.sh', 'synthetic installer')
        self.put(self.mac / 'SSHAccounts/access-services.sh', '#!/bin/sh\n# BEGIN_REVIEWED_AGENT_HASHES\nknown_agent_hash() { return 1; }\n# END_REVIEWED_AGENT_HASHES\n')
        self.put(self.mac / 'ScreenLocalization/install.sh', 'synthetic screen installer')
        self.put(self.mac / 'FirmwareSupport/collect.sh', 'synthetic support collector')
        for group in ['SSHAccounts', 'ScreenLocalization', 'FirmwareSupport']:
            permanent.manifest(self.mac / group)
        for app in [self.mac, self.win / 'Resources']:
            self.put(app / 'Onboarding/provenance.json', json.dumps({'files':{}, 'local_changes':[]}))
        for group in ['TTL','DeviceBackups','SystemBackups']:
            self.put(self.mac/group/'fixture.sh','synthetic shared script')
            permanent.manifest(self.mac/group)
        self.put(self.mac / 'FirmwareResearch/probes.json', '{}')
        helpers = self.root / 'MacIMEI/DeviceHelpers'
        self.put(helpers / 'src/plan_io.h', 'fixture header')
        shutil.copy2(Path(__file__).resolve().parents[2] / 'MacIMEI/DeviceHelpers/build.py', helpers / 'build.py')
        entries = []
        for name in ['zte_nv', 'zte_config', 'zte_config_read']:
            source = helpers / 'src' / (name + '.c')
            self.put(source, 'synthetic source ' + name)
            binary = helpers / 'bin' / name
            binary.parent.mkdir(exist_ok=True)
            data = b'\x7fELF\x02\x01' + bytes(12) + b'\xb7\x00' + name.encode()
            binary.write_bytes(data)
            entries.append(dict(name=name, size=len(data), source_sha256=hashlib.sha256(source.read_bytes()).hexdigest(),
                                binary_sha256=hashlib.sha256(data).hexdigest()))
        self.put(helpers / 'bin/manifest.json', json.dumps(dict(helpers=entries, plan_io_sha256=hashlib.sha256(b'fixture header').hexdigest())))
        for module, name, value in [(permanent,'ROOT',self.root),(sync,'ROOT',self.root),(sync,'WINDOWS',self.win),(sync,'SOURCE',self.mac),(sync,'DEST',self.win/'Resources')]:
            context=patch.object(module,name,value);context.start();self.addCleanup(context.stop)

    def put(self, path, text):
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_text(text)

    def generate(self, contents):
        agent=self.root/'candidate-agent';agent.write_bytes(contents)
        digest=hashlib.sha256(contents).hexdigest()
        with patch.object(sys,'argv',['package_permanent.py','--agent',str(agent),'--sha256',digest]):
            permanent.main()
        # The separate eSIM packager supplies the identical RPC payload.
        self.put(self.mac/'Esim/zte-agent-esim',contents.decode())
        permanent.manifest(self.mac/'Esim')
        return digest

    def synchronize(self, check=False):
        with patch.object(sys,'argv',['sync_public_resources.py']+(['--check'] if check else [])):
            sync.main()

    def test_sync_rejects_stale_helper_before_copying_resources(self):
        for relative in ('src/zte_config.c', 'bin/zte_config', 'src/plan_io.h'):
            with self.subTest(path=relative):
                path = self.root / 'MacIMEI/DeviceHelpers' / relative
                original = path.read_bytes()
                path.write_bytes(original + b'changed')
                with self.assertRaises(subprocess.CalledProcessError):
                    self.synchronize()
                self.assertFalse((self.win / 'Resources/Helpers/zte_config').exists())
                path.write_bytes(original)

    def swift_set(self):
        text=self.swift.read_text()
        current=re.search(r'static let sha256 = "([0-9a-f]{64})"',text)[1]
        body=re.search(r'supportedUpgradeHashes: Set<String> = \[(.*?)\]',text,re.S)[1]
        return {current,*re.findall(r'"([0-9a-f]{64})"',body)}

    def windows_set(self):
        text=self.cs.read_text()
        current=re.search(r'const string Sha256 = "([0-9a-f]{64})"',text)[1]
        body=re.search(r'SupportedUpgradeHashes = new\[\] \{(.*?)\}\.ToFrozenSet',text,re.S)[1]
        return {current,*re.findall(r'"([0-9a-f]{64})"',body)}

    def access_set(self):
        script=(self.mac/'SSHAccounts/access-services.sh').read_text()
        body=script.split('# BEGIN_REVIEWED_AGENT_HASHES\n')[1].split('# END_REVIEWED_AGENT_HASHES')[0]
        return set(re.findall(r'[0-9a-f]{64}',body))

    def test_generated_version_and_target_metadata_follow_cargo(self):
        self.put(self.root / 'ModemAgent/agent/Cargo.toml', '[package]\nname="zte-agent"\nversion="2.12.3-test.4"\n')
        self.generate(b'synthetic version fixture')
        self.assertIn('static let version = "2.12.3-test.4"', self.swift.read_text())
        release = json.loads((self.mac / 'AgentDashboard/release.json').read_text())
        self.assertEqual(release['version'], '2.12.3-test.4')
        self.assertEqual(release['esim_protocol'], 2)
        self.assertEqual(release['esim_targets'], ['removable-euicc-slot1', 'internal-euicc-slot2'])
        self.assertNotIn('esim_target', release)
        for app in [self.mac, self.win / 'Resources']:
            self.assertEqual(json.loads((app / 'Onboarding/provenance.json').read_text())['local_agent_version'], '2.12.3-test.4')

    def test_two_generations_retain_source_pins_and_sync_exactly(self):
        second=self.generate(b'synthetic generation two')
        self.assertEqual(self.swift_set(),{self.first,self.historical,second})
        self.assertEqual(self.access_set(),self.swift_set())
        self.synchronize();self.assertEqual(self.windows_set(),self.swift_set())
        third=self.generate(b'synthetic generation three')
        self.assertEqual(self.swift_set(),{self.first,self.historical,second,third})
        self.assertEqual(self.access_set(),self.swift_set())
        self.synchronize();self.assertEqual(self.windows_set(),self.swift_set())
        before=self.swift.read_bytes();self.generate(b'synthetic generation three')
        self.assertEqual(self.swift.read_bytes(),before,'same generation must not duplicate history')
        self.synchronize(check=True)

    def test_controller_two_generations_keep_previous_status_hash(self):
        swift=self.root/'MacIMEI/Sources/VPNSettings.swift'
        cs=self.win/'src/Features/VpnFeatures.cs'
        helper=self.root/'ModemAgent/target/aarch64-unknown-linux-musl/release/zte-vpnctl'
        self.generate(b'synthetic agent');self.synchronize()
        old=hashlib.sha256(helper.read_bytes()).hexdigest()
        helper.write_bytes(b'second synthetic controller')
        self.generate(b'synthetic agent');self.synchronize()
        current,hashes=sync.swift_hash_registry(swift.read_text(),'helperHash','supportedStatusHashes')
        self.assertEqual(hashes,{self.first,self.historical,old,current})
        expected=sync.synchronize_hash_registry(cs.read_text(),current,hashes,'VpnHelperHash','SupportedVpnStatusHashes')
        self.assertEqual(expected,cs.read_text())
        self.synchronize(check=True)

    def test_runtime_file_changes_refresh_all_upgrade_pins(self):
        self.generate(b'synthetic agent');self.synchronize()
        for name in ['firewall.sh','nft-guard.nft','dnsmasq.conf','service.sh','ikev2.sh','ikev2-updown.sh','nft-ikev2-guard.nft']:
            (self.mac/'VPN'/name).write_text('changed '+name)
        self.generate(b'synthetic agent');self.synchronize()
        script=(self.mac/'VPN/upgrade-controller.sh').read_text()
        for key,name in [('helper_sha','vpnctl'),('manager_sha','manager.sh'),('configure_sha','configure.lua'),('firewall_sha','firewall.sh'),('nft_guard_sha','nft-guard.nft'),('dnsmasq_sha','dnsmasq.conf'),('service_sha','service.sh'),('ikev2_sha','ikev2.sh'),('ikev2_updown_sha','ikev2-updown.sh'),('nft_ikev2_sha','nft-ikev2-guard.nft')]:
            self.assertEqual(re.findall(r'(?m)^'+key+r'=(.*)$',script),[permanent.sha(self.mac/'VPN'/name)])
        self.assertEqual(script,(self.win/'Resources/VPN/upgrade-controller.sh').read_text())
        self.synchronize(check=True)

    def test_dynamic_controller_registry_fails_before_resource_changes(self):
        swift=self.root/'MacIMEI/Sources/VPNSettings.swift'
        swift.write_text(swift.read_text().replace('[helperHash,','[deviceHash, helperHash,'))
        before=(self.mac/'Onboarding/provenance.json').read_bytes()
        with self.assertRaises(ValueError):self.generate(b'synthetic agent')
        self.assertEqual((self.mac/'Onboarding/provenance.json').read_bytes(),before)
        self.assertFalse((self.mac/'AgentDashboard').exists())

    def test_dynamic_registry_refuses_before_packaging_mutates_resources(self):
        before=(self.mac/'Onboarding/provenance.json').read_bytes()
        source=self.swift.read_text().replace('Set<String> = [sha256,','Set<String> = [deviceHash, sha256,')
        self.swift.write_text(source)
        with self.assertRaises(ValueError):self.generate(b'synthetic refused generation')
        self.assertEqual(self.swift.read_text(),source)
        self.assertEqual((self.mac/'Onboarding/provenance.json').read_bytes(),before)
        self.assertFalse((self.mac/'AgentDashboard').exists())
        with self.assertRaises(ValueError):sync.swift_agent_upgrade_hashes(source)

    def test_duplicate_source_pin_and_registry_are_rejected(self):
        source=self.swift.read_text()
        for altered in [source+'\nstatic let sha256 = "'+self.first+'"\n', source+'\nstatic let supportedUpgradeHashes: Set<String> = [sha256]\n']:
            with self.assertRaises(ValueError):permanent.retain_previous_agent_hash(altered,'3'*64)
            with self.assertRaises(ValueError):sync.swift_agent_upgrade_hashes(altered)

    def test_sync_removes_windows_only_hash_and_check_detects_registry_drift(self):
        self.generate(b'synthetic generation two')
        text=self.cs.read_text().replace('new[] { Sha256,','new[] { Sha256, "'+self.custom+'",')
        self.cs.write_text(text)
        self.synchronize()
        self.assertNotIn(self.custom,self.windows_set(),'Windows cannot independently expand trusted hashes')
        self.assertEqual(self.windows_set(),self.swift_set())
        self.cs.write_text(self.cs.read_text().replace('"'+self.historical+'",',''))
        with self.assertRaises(ValueError):self.synchronize(check=True)

    def test_service_registry_drift_is_detected_and_only_reviewed_hashes_are_kept(self):
        self.generate(b'synthetic generation two')
        script=self.mac/'SSHAccounts/access-services.sh'
        script.write_text(script.read_text().replace(') return 0;;','|'+self.custom+') return 0;;'))
        permanent.manifest(script.parent)
        with self.assertRaises(ValueError):sync.synchronize_agent_access_registry(self.root,check=True)
        self.synchronize()
        self.assertEqual(self.access_set(),self.swift_set())
        self.assertNotIn(self.custom,self.access_set())
        self.assertEqual(script.read_bytes(),(self.win/'Resources/SSHAccounts/access-services.sh').read_bytes())


if __name__ == '__main__':
    unittest.main()
