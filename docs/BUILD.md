# Сборка ZTE U60Pro Manager 1.36


Сборка не использует приватный рабочий проект, бэкапы или подключённый модем.
Готовое приложение не требует перечисленных инструментов — они нужны только
разработчику. Точный список источников и лицензий: [THIRD_PARTY_NOTICES](../THIRD_PARTY_NOTICES.md).

## Инструменты

- Для `.app`: macOS 13+, Apple Silicon, Xcode Command Line Tools (`swiftc`, `codesign`, `ditto`).
- Python 3.11+ для сборочных скриптов, без сторонних Python-пакетов.
- Rust через rustup с target `aarch64-unknown-linux-musl`; релиз проверен с Rust 1.98.1.
- `aarch64-linux-musl-gcc` в PATH (или `ZTE_CROSS_CC` для C-компонентов); Rust linker задаётся в `ModemAgent/.cargo/config.toml`.
- Node.js `^20.19.0 || >=22.12.0`, npm; CMake и Ninja для lpac. Зависимости закреплены package-lock.json.

## Полная сборка

Из корня репозитория:

```sh
rustup target add aarch64-unknown-linux-musl
python3 tools/fetch_dependencies.py
(cd ModemAgent && cargo fetch --locked)
(cd tools/removable-euicc/device && cargo fetch --locked)
python3 tools/build.py
```

`fetch_dependencies.py` загружает только закреплённый архив **из Releases этого
репозитория**, проверяет SHA-256 архива и каждого бинарника и распаковывает
разрешённые обычные файлы. Манифест — `tools/dependencies.json`. Это ADB, OpenSSH, Dropbear, OpenDoas, uhttpd, официальный Mihomo,
диагностические пакеты, изолированный opkg и публичные модемные помощники.
SSClash в нём нет. Лицензии входят в комплект, соответствующие исходники
опубликованы отдельно в `Third-party-sources-1.29.tar.gz`. Каталоги кэша и сборки
исключены из Git.

`build.py` последовательно собирает runtime eSIM (lpac/bridge), расширение экрана, VPN-контроллер, агент eSIM,
веб-панель, C-помощники и `zte-timeout`, обновляет зависимые SHA-256 и собирает `.app`/ZIP. Три помощника IMEI компилируются из текущих C-исходников до синхронизации Windows. Команда `python3 MacIMEI/DeviceHelpers/build.py --check` сверяет исходники, общий заголовок и файлы ELF с манифестом сборки. Оба клиента упаковывают помощники с одним набором SHA-256.
Пути домашнего каталога в Rust и Swift переназначаются перед компиляцией.
Результат: `MacIMEI/dist/ZTE-U60Pro-Manager-1.36-arm64.zip` и `build-manifest.json`.
Rust-рецепт использует offline-сборку после `cargo fetch --locked`; для первой сборки нужен доступ к закреплённым crates. Сборка подписывается ad-hoc; сертификат разработчика и нотарификация не требуются.

Проверка ABI расширения на исходном UI необязательна для повторной сборки:
укажите `ZTE_STOCK_UI` и `ZTE_RUSSIAN_UI` для её выполнения. Полные файлы прошивки
в Git не включайте. При установке и запуске на устройстве проверки SHA-256
штатного UI остаются обязательными независимо от этой сборочной проверки.

## Windows x64

На Windows нужен .NET SDK 10, Python 3 для получения зависимостей и PowerShell.
После сборки модемных компонентов командой `python3 tools/build.py --modem-only` на macOS или Linux перенесите подготовленное дерево на Windows. Для сборки из исходников на одном компьютере с Windows можно также извлечь каталог `Resources` из соответствующего portable ZIP 1.34 в `Windows_x64/Resources`. В обоих случаях сборочный скрипт сверяет файлы с манифестами.

```powershell
.\Windows_x64\build.cmd
```

Результат — `Windows_x64/dist/ZTE-U60Pro-Manager-1.36-Windows-x64-portable.zip`.
Готовому приложению SDK, Python и отдельно установленная .NET не нужны.
Не удаляйте `Resources` рядом с EXE. Для USB ADB может понадобиться драйвер ZTE.
EXE не подписан сертификатом. Версии NuGet закреплены lock-файлами.

Исходники Windows полностью находятся в `Windows_x64`. Модемные ARM64 ELF и
Windows ADB/OpenSSH загружаются из закреплённого архива зависимостей, поэтому
обычная Windows-сборка не требует Mac или ARM64-компилятора. Если вы изменили
код агента, сначала пересоберите цепь на Mac/Linux; после публичной полной
сборки выполните `python3 Windows_x64/sync_public_resources.py`, затем `build.cmd`.
Синхронизация обновляет хэши C# и ресурсов, не использует частный проект.

На Mac для кросс-сборки выполните `pwsh -File Windows_x64/build.ps1`.
Пакет 1.36 собрали на Mac, затем запустили из ZIP в Windows 11 ARM с эмуляцией x64. Первый запуск был медленным. При повторном запуске окно ответило на три последовательные проверки и штатно закрылось. В Windows также прошли 534 проверки Avalonia с имитацией ответов модема.

## Только агент / панель

```sh
cd ModemAgent
cargo build --locked --release --target aarch64-unknown-linux-musl -p zte-agent --features esim --bin zte-agent-esim
cd web-app
npm ci
npm run build
```

Для пересборки всей модемной цепи без `.app` выполните из корня `python3 tools/build.py --modem-only --tests`. Этот запуск также проверяет чистую переустановку и восстановление прерванной подготовки на изолированных файловых системах. Отдельная сборка агента использует текущие закреплённые runtime eSIM и хэш VPN-контроллера.
Архив `Esim/eSIM-sources.tar.gz` также содержит клиентские файлы, нужные для проверки соответствия, в том числе `VPNSettings.swift` и `FirmwareRadioSupport.cs`. После изменений этих файлов обновите архив и его манифесты через `tools/esim-app/package_resources.py` с агентом и сверенным SHA-256. Заголовок версии lpac собирается из шаблона через CMake. Команды `python3 Windows_x64/sync_public_resources.py --check` и `python3 tools/esim-app/verify_public_release.py` проверяют обе копии и соответствие исходному дереву перед сборкой клиентов.

Если меняете контроллер или его встроенные shell-ресурсы, выполняйте полную
сборку из корня, чтобы обновить всю цепочку хэшей. Пересборка иной версией
компилятора может изменить бинарные хэши; это не бит-в-бит воспроизводимый релиз.

## Локальные проверки без устройства

```sh
python3 MacIMEI/tools/check_diagnostics.py
python3 MacIMEI/tools/check_diagnostics.py FirmwareResearchTests BackupPatchTests
python3 MacIMEI/Tests/test_component_cleanup.py
python3 MacIMEI/Tests/test_onboarding_install.py
python3 MacIMEI/Tests/test_onboarding_startup.py
python3 tools/check_cleanup_compatibility.py
python3 MacIMEI/Tests/agent_installation_test.py
python3 MacIMEI/Tests/test_agent_absence_proof.py
python3 tools/esim-app/test_dashboard_installer.py
python3 tools/esim-app/test_dashboard_migration_contract.py
python3 MacIMEI/Tests/test_vpn_controller_upgrade.py
python3 MacIMEI/Tests/test_vpn_lifecycle.py
python3 MacIMEI/Tests/test_launcher_install.py
python3 MacIMEI/DeviceHelpers/tests/run_tests.py
(cd ModemAgent && cargo test --workspace --locked --features esim)
(cd ModemAgent/web-app && npm test && npm run lint)
python3 tools/esim-app/verify_public_release.py
python3 tools/audit_public.py
```

Для Windows клиентские сценарии и навигация перечислены в [public-tests](../Windows_x64/public-tests/README.md). Для замера обработки отчёта запустите `dotnet run --project Windows_x64/research-tests/ResearchTests.csproj -- --measure-observations`. Команда выводит число прочитанных элементов и SHA-256 результата.

При изменении спецификации исследования сверьте её копии в ресурсах обоих клиентов и обновите закреплённый SHA-256 в Swift и C#. Сборка macOS проверяет соответствие файла исходному коду. Сверка Windows входит в `python3 Windows_x64/sync_public_resources.py --check`.

Для shell-тестов очистки нужен Lua 5.3 или 5.4 в PATH; UCI, службы и файловая система модема заменены изолированными тестовыми реализациями. Тесты используют синтетические IMEI, EFS, CID и VPN-ссылки example.com.
`ModemApplicationsTests` дополнительно требует `ZTE_SSCLASH_TEST_ASSET` с путём к
самостоятельно загруженному официальному SSClash v6.4.1; этот файл нельзя включать
в Git/релиз. Экранные испытания, которым нужны штатные ELF, не входят в обычный
набор локальных тестов и требуют собственных файлов устройства.

Для проверки секретов можно дополнительно запустить **Gitleaks 8.30.1+** на
снимке отслеживаемых файлов с `.gitleaks.toml`. Не сканируйте/не публикуйте кэш,
бэкапы и рабочую папку исходного частного проекта вместе с публичным деревом.

## Упаковка релиза

Соберите обе версии из одного чистого коммита, проверьте манифесты и добавьте инструкцию в комплект выпуска.

```sh
python3 tools/package_release.py --apps-and-agent --output-dir release/1.36 --previous-release v1.35.1 --build-source-commit "$(git rev-parse HEAD)"
cp docs/setup/Setup-1.36-ru.pdf release/1.36/
(cd release/1.36 && shasum -a 256 ZTE-* Setup-*.pdf > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
python3 tools/audit_public.py --artifacts --artifact-dir release/1.36
```

В пустой каталог записываются два ZIP программы и архив агента. Упаковщик проверяет хэши исходников, ресурсов и обеих сборок. Сохраните идентификатор коммита, из которого собраны архивы. Закреплённые сборочные зависимости и исходники сторонних библиотек остаются доступны в [выпуске 1.29](https://github.com/SadykovIV/ZTE_U60Pro/releases/tag/v1.29).

### Архив исходников eSIM

Сборка формирует `Esim/eSIM-sources.tar.gz` из файлов текущего дерева и закреплённых зависимостей.
Команда `python3 tools/esim-app/verify_public_release.py` сравнивает состав и содержимое архива с исходными файлами. Проверяются в том числе `MacIMEI/Sources/VPNSettings.swift`, `Windows_x64/sync_public_resources.py` и `tools/dependencies.json`, которые устарели в архиве 1.32.1. При расхождении сборка или упаковка прекращается. После правок пересоберите модемные компоненты и оба клиента.
