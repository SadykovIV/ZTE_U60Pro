#!/usr/bin/env python3
"""Assemble the same public eSIM runtime resources for both desktop clients."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import tomllib
import re

ROOT = Path(__file__).resolve().parents[2]
LPAC = ROOT / 'third_party/lpac'
LPAC_VERSION_HEADER = 'third_party/lpac/src/version.h'
CERT = ROOT / 'tools/removable-euicc/certs/gsma-rsp-roots.pem'
CERT_SHA = '7364a2ac4d2b5f77c1b83ee7e1c535e8fc806c67ee42e73ad97c35464d203477'
BASELINE_REF = '8ce1a853b7ddaafbc84e4227a37dab077e7989f4'
BASELINE_DEPENDENCIES_SHA = '0337b3e6e9f2b4715554e3574f5e1a758ebeedc069a84606ee61b681892e8b4c'


def sha(data):
    return hashlib.sha256(data).hexdigest()


def agent_version(root):
    """Cargo is the version authority for every generated agent payload."""
    package = tomllib.loads((Path(root) / 'ModemAgent/agent/Cargo.toml').read_text())['package']
    version = package.get('version')
    if package.get('name') != 'zte-agent' or not isinstance(version, str) or re.fullmatch(r'\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?', version) is None:
        raise ValueError('Invalid agent package/version')
    return version


def baseline_dependencies():
    """Keep the pinned bootstrap manifest, also when rebuilding an extracted archive."""
    current = (ROOT / 'tools/dependencies.json').read_bytes()
    if sha(current) == BASELINE_DEPENDENCIES_SHA:
        return current
    result = subprocess.run(['git', 'show', BASELINE_REF + ':tools/dependencies.json'],
                            cwd=ROOT, check=True, capture_output=True)
    if sha(result.stdout) != BASELINE_DEPENDENCIES_SHA:
        raise SystemExit('Baseline dependency snapshot identity mismatch')
    return result.stdout


def lpac_version_header(root):
    """Use the lpac build recipe, including when verifying a clean source tree."""
    installed = root / LPAC_VERSION_HEADER
    with tempfile.TemporaryDirectory() as temp:
        header = Path(temp) / 'version.h'
        subprocess.run(['cmake', '-DSRC=' + str(installed.with_suffix('.h.in')), '-DDST=' + str(header),
                        '-P', str(root / 'third_party/lpac/cmake/git-version.cmake')], check=True)
        data = header.read_bytes()
    if installed.exists() and installed.read_bytes() != data:
        raise ValueError('Generated lpac version.h differs from its build recipe')
    return data


def source_archive():
    """Deterministic corresponding source with no evidence, caches or build paths."""
    items = {}
    selected = ['third_party/lpac', 'third_party/lpac-build', 'tools/removable-euicc/certs',
        'tools/removable-euicc/device/src', 'tools/removable-euicc/device/tests', 'tools/removable-euicc/device/Cargo.toml',
        'tools/removable-euicc/device/Cargo.lock', 'tools/removable-euicc/device/component.json',
        'tools/removable-euicc/device/COMPONENT-NOTICE.txt',
        'tools/removable-euicc/device/.cargo', 'tools/removable-euicc/device/README.md',
        'ModemAgent/hardware/catalog.json', 'tools/generate_hardware_catalog.py', 'ModemAgent/agent/src', 'ModemAgent/agent/Cargo.toml', 'ModemAgent/agent/resources/esim',
        'ModemAgent/process-runner', 'ModemAgent/vpnctl', 'ModemAgent/launcher',
        'ModemAgent/Cargo.toml','ModemAgent/Cargo.lock','ModemAgent/.cargo','ModemAgent/LICENSE',
        'ModemAgent/scripts/build-esim-agent.sh','ModemAgent/scripts/check-api-contract.py','ModemAgent/web-app/src','ModemAgent/web-app/public',
        'ModemAgent/web-app/tools','ModemAgent/web-app/package.json','ModemAgent/web-app/package-lock.json',
        'ModemAgent/web-app/vite.config.ts','ModemAgent/web-app/tsconfig.json','ModemAgent/web-app/tsconfig.app.json',
        'ModemAgent/web-app/tsconfig.node.json','ModemAgent/web-app/index.html','ModemAgent/web-app/tailwind.config.js',
        'ModemAgent/web-app/postcss.config.js','ModemAgent/web-app/eslint.config.js',
        'tools/esim-app/fixtures', 'tools/esim-app/build_runtime.py','tools/esim-app/package_resources.py','tools/esim-app/package_permanent.py','tools/esim-app/verify_public_build.py','tools/esim-app/verify_public_release.py','tools/esim-app/test_source_packaging.py','tools/esim-app/test_agent_http.py',
        'tools/build.py','tools/test_build_pins.py','tools/check_cleanup_compatibility.py',
        'MacIMEI/Tests/test_component_cleanup.py','MacIMEI/Tests/test_onboarding_install.py','MacIMEI/Tests/test_onboarding_startup.py','MacIMEI/Tests/agent_installation_test.py',
        'MacIMEI/Tests/test_agent_absence_proof.py','MacIMEI/Sources/AccessAgentReuse.swift','Windows_x64/src/Core/AccessAgentReusePolicy.cs',
        'tools/esim-app/test_dashboard_installer.py','tools/esim-app/test_dashboard_migration_contract.py','tools/fetch_dependencies.py','tools/dependencies.json',
        'tools/radio-inspect', 'MacIMEI/DeviceHelpers/build_support.py', 'MacIMEI/DeviceHelpers/src',
        'MacIMEI/Sources/BundledAgent.swift','MacIMEI/Sources/VPNSettings.swift',
        'MacIMEI/Sources/FirmwareRadioSupport.swift','Windows_x64/src/Diagnostics/FirmwareRadioSupport.cs',
        'Windows_x64/Resources/Onboarding/provenance.json',
        'Windows_x64/sync_public_resources.py',
        'docs/UNIFIED-SIM.md','docs/ESIM-APP-CONTRACT.md','docs/ESIM-DESKTOP.md','docs/DEVICE-DISCOVERY-CONTRACT.md','third_party/ESIM-SOURCES.md','LICENSE-SCOPE.md']
    # Include local installation recipes and manifests. Pinned baseline binaries
    # are obtained with tools/fetch_dependencies.py before the modem build.
    for group in ['VPN','AgentInstallation','Onboarding','SSHAccounts','TTL','DeviceBackups','SystemBackups']:
        base=ROOT/'MacIMEI/Resources'/group
        for path in sorted(base.rglob('*')):
            if path.is_file() and (path.suffix in {'.sh','.lua','.md','.txt','.json','.conf','.nft'} or path.name=='network.stock'):
                selected.append(str(path.relative_to(ROOT)))
    for relative in selected:
        base=ROOT/relative
        if not base.exists():continue
        for path in sorted(base.rglob('*')) if base.is_dir() else [base]:
            rel=path.relative_to(ROOT)
            if not path.is_file() or path.is_symlink() or {'target','.git','node_modules','__pycache__'}.intersection(rel.parts):continue
            if path.suffix in {'.pyc','.o','.a','.so','.log'} or path.name=='.DS_Store':continue
            items[str(rel)]=path
    overrides = {'tools/dependencies.json': baseline_dependencies(), LPAC_VERSION_HEADER: lpac_version_header(ROOT)}
    for name in overrides:
        items[name] = ROOT / name
    import gzip
    output=io.BytesIO()
    with gzip.GzipFile(fileobj=output,mode='wb',filename='',mtime=0) as gz, tarfile.open(fileobj=gz,mode='w') as archive:
        for name,path in sorted(items.items()):
            data=overrides[name] if name in overrides else path.read_bytes()
            info=tarfile.TarInfo(name);info.size=len(data);info.mode=0o644;info.mtime=0
            archive.addfile(info,io.BytesIO(data))
    return output.getvalue(),len(items)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--agent', type=Path, required=True)
    parser.add_argument('--sha256', required=True)
    args = parser.parse_args()
    agent = args.agent.read_bytes()
    if sha(agent) != args.sha256 or agent[:6] != b'\x7fELF\x02\x01' or int.from_bytes(agent[18:20], 'little') != 183:
        raise SystemExit('Agent identity or ARM64 ELF validation failed')
    if sha(CERT.read_bytes()) != CERT_SHA:
        raise SystemExit('GSMA certificate identity mismatch')
    sources, count = source_archive()
    version = agent_version(ROOT)
    readme = f'''# eUICC — два явных маршрута карты

Версия агента: {version}. Программа: ZTE U60Pro Manager, протокол eSIM 2.

Единый комплект работает с одной SIM, штатной связкой физической SIM и
китайской eSIM, а также с настоящей eUICC SIM-картой, перепаянной вместо
штатной внутренней китайской eSIM. Свои профили на оригинальном чипе ZTE
не поддерживаются. Обычная SIM сохраняет штатные функции модема.

Меню eSIM обнаруживает карты и привязывает операции к явной цели:
removable-euicc-slot1 (physical1/logical1) либо internal-euicc-slot2
(physical2/logical2). При двух eUICC нужную карту выбирает пользователь.
Ошибка не запускает обращение к соседнему слоту. Автоматического сетевого
переключения SIM, переназначения слотов и dual-active нет.

Откройте eSIM, подключитесь по SSH и прочитайте профили выбранной карты.
Для загрузки используйте LPA-код, QR либо поля SM-DP+ Address и Activation code.
Новый профиль сохраняется выключенным. Переименование хранится на карте;
удалить можно только выключенный профиль с подтверждением.

Перед включением профиля выберите соответствующую SIM в штатном меню модема.
Для заменённой внутренней карты это eSIM. Агент отдельно проверяет маршрут,
сетевой выбор и совместимость радио до изменения профиля и общего радио.
На других известных прошивках неоднозначная конфигурация двух карт не даёт
разрешения на радиопереход; пустая единственная карта может получить первый
профиль после строгой проверки отсутствия других карт/подписок.
После перехода проверяются свежий ICCID и готовность USIM выбранного слота.
Регистрация и доступ в интернет проверяются отдельно.

Desktop временно запускает закреплённый агент по SSH и использует интернет
компьютера; постоянная установка для этих операций не требуется.
Веб-панель использует интернет модема и соответствующий постоянный агент.
TLS, имя сервера и production-корни GSMA проверяются; системное хранилище
доверия не меняется. Коды активации и APDU не сохраняются в диагностике.
После неизвестного результата сначала прочитайте профили заново.

Для экранного меню сначала обновите комплектный агент в разделе Агент,
затем нажмите Установить / обновить страницу eSIM. Второй шаг обновляет
Launcher, но не агент; согласованный entrypoint — --esim-launcher-v2.
Обновление сохраняет состав и порядок страниц. Старые пары отклоняются.

Предыдущие B31 проверки съёмной карты и локальной внутренней eUICC не
подтверждают новый бинарник, все изменения профилей или другие прошивки.
Текущие завершённые проверки указаны в VERIFICATION.json релиза.

Третьи стороны: lpac v2.3.0, commit c2fcf5e4b21c712d54e35a11da2ad9ad134fb821,
с закреплёнными исправлениями stdio; адаптированный QMI/ES10 и bridge.
Статус лицензии QMI/ES10: license_unspecified. MIT-лицензия базового агента
не предоставляет прав на этот компонент; существующие уведомления сохранены.
Исходники и сборочные скрипты — eSIM-sources.tar.gz; состав и лицензии —
PROVENANCE.json, LICENSE-SCOPE.md, NOTICE-QMI-ES10.txt и LICENSE-*.
'''
    payloads = {
        'zte-agent-esim': agent,
        'gsma-rsp-roots.pem': CERT.read_bytes(),
        'README.md': readme.encode(),
        'eSIM-sources.tar.gz': sources,
        'LICENSE-lpac-AGPL-3.0.txt': (LPAC / 'src/LICENSE').read_bytes(),
        'LICENSE-libeuicc-LGPL-2.1.txt': (LPAC / 'euicc/LICENSE').read_bytes(),
        'LICENSE-cJSON-MIT.txt': (LPAC / 'cjson/LICENSE').read_bytes(),
        'LICENSE-agent-MIT.txt': (ROOT / 'ModemAgent/LICENSE').read_bytes(),
        'NOTICE-QMI-ES10.txt': (ROOT / 'tools/removable-euicc/device/COMPONENT-NOTICE.txt').read_bytes(),
        'LICENSE-SCOPE.md': (ROOT / 'LICENSE-SCOPE.md').read_bytes(),
    }
    provenance = {
        'agent_version': version, 'agent_sha256': sha(agent),
        'lpac_version': '2.3.0 + pinned stdio backports',
        'lpac_commit': 'c2fcf5e4b21c712d54e35a11da2ad9ad134fb821',
        'lpac_linux_sha256': sha((ROOT/'ModemAgent/agent/resources/esim/lpac').read_bytes()),
        'qmi_bridge_sha256': sha((ROOT/'ModemAgent/agent/resources/esim/bridge').read_bytes()),
        'qmi_component': json.loads((ROOT / 'tools/removable-euicc/device/component.json').read_text()),
        'qmi_component_manifest_sha256': sha((ROOT / 'tools/removable-euicc/device/component.json').read_bytes()),
        'license_status': {'qmi_es10': 'license_unspecified'},
        'archived_dependency_snapshot': {'path': 'tools/dependencies.json', 'source_ref': BASELINE_REF, 'sha256': BASELINE_DEPENDENCIES_SHA},
        'source_archive_files': count, 'source_archive_sha256': sha(sources),
        'gsma_pem_sha256': CERT_SHA,
        'gsma_roots': json.loads((CERT.parent / 'gsma-rsp-roots.json').read_text()),
        'scope': 'MU5250 unified SIM; confirmed eUICC on explicit physical1/logical1 or physical2/logical2; no automatic remap or network selection',
        'protocol': 2, 'target_mode': 'explicit',
        'targets': ['removable-euicc-slot1', 'internal-euicc-slot2'],
        'built_in_zte_profile_management_supported': False,
        'hardware_tested': False,
        'profile_mutations_hardware_tested_in_desktop_release': False,
    }
    payloads['PROVENANCE.json'] = (json.dumps(provenance, indent=2, ensure_ascii=False) + '\n').encode()
    manifest = {name: sha(data) for name, data in payloads.items()}
    payloads['SHA256.json'] = (json.dumps(manifest, indent=2, sort_keys=True) + '\n').encode()
    for app in ['MacIMEI', 'Windows_x64']:
        destination = ROOT / app / 'Resources/Esim'
        destination.mkdir(parents=True, exist_ok=True)
        # This input moved to a common bundle; frozen release archives remain intact.
        (destination / 'gsma-rsp2-root-ci1.pem').unlink(missing_ok=True)
        for name, data in payloads.items():
            (destination / name).write_bytes(data)
        (destination / 'zte-agent-esim').chmod(0o755)
    print(json.dumps({'resources_identical': True, 'agent_sha256': sha(agent),
                      'source_files': count, 'source_archive_bytes': len(sources),
                      'files': sorted(payloads)}, indent=2))


if __name__ == '__main__':
    main()
