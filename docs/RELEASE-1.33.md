# ZTE U60Pro Manager 1.33 · Agent 2.13.0

**ZTE U60 Pro / MU5250** · macOS 13+ Apple Silicon (84) · Windows x64 (1.33.0.0) · Linux ARM64 · VPN 1.9.0

[macOS ZIP](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.33/ZTE-U60Pro-Manager-1.33-macOS-arm64.zip) · [Windows ZIP](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.33/ZTE-U60Pro-Manager-1.33-Windows-x64-portable.zip) · [Agent + dashboard](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.33/ZTE-Agent-2.13.0-aarch64-linux-musl.tar.gz) · [SHA-256](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.33/SHA256SUMS)

## Что нового

- Вкладка **О модеме → Возможности** теперь в стабильной версии. По SSH программа проверяет 17 функций на Mac и 16 в Windows. В веб-панели откройте **Система → Возможности** для 10 проверок показаний и компонентов. Для eSIM отдельно выберите карту, с которой нужно прочитать профили.
- **VPN.** Сохраните [пресет](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.33/docs/VPN-PRESETS.md) в веб-панели. Задайте порядок профилей вручную, включите переключение на доступный сервер или выбор по задержке. При восстановлении программа согласованно возвращает конфигурацию, профиль и пресет. Изменения адреса сервера учитываются даже при прежнем идентификаторе профиля.
- **XHTTP.** Расширен импорт ссылок VLESS с параметрами передачи данных и повторного использования соединений. Некорректные диапазоны отклоняются.
- **Восстановление связи.** После перезагрузки во время операции с IMEI оба клиента ждут два последовательных подтверждения того же устройства и новой загрузки. Блокировки других операций сохраняются.
- **Архив eSIM.** Обновлены три устаревшие копии исходников и описаний зависимостей. При упаковке сверяются все 540 файлов.

### Обновление и проверка

Сверьте SHA-256, распакуйте весь ZIP и сохраните резервную копию модема. Клиенты включают агент и панель. Обновите их вместе в разделе **Агент**. Компоненты VPN и расширение экрана Launcher обновляются отдельно. **Проверенный контроллер 1.8.1 сохраняется для выбора сети USB**. На нём нет пресетов, а в комплектном 1.9.0 нет выбора сети USB.

В Windows 11 ARM под Parallels проверены запуск, отклик окна и закрытие x64 EXE из ZIP. Тесты охватили 9 страниц, 20 подразделов на русском и английском, VPN, eSIM и восстановление связи. Проверки использовали тестовые данные. В этом выпуске не проверялись физический модем, драйвер USB ADB и работа на отдельном ПК с процессором x64. [Результаты на CN B31](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.33/docs/MODEM-CAPABILITIES.ru.md) получены на 1.32.1. [Поддерживаемые прошивки и ограничения](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.33/README.ru.md).

## What's new

- **About modem → Capabilities** is now stable. Check 17 features on macOS and 16 on Windows over SSH. **System → Capabilities** in the dashboard checks 10 readings and components. Select the eUICC separately to read its profiles.
- **VPN presets** in the dashboard support manual priority, ordered failover and latency-based selection. Recovery restores the configuration, profile and preset together. Applying a preset detects changed endpoints even when profile IDs stay the same.
- **VLESS XHTTP** imports support additional upload and connection reuse settings. Invalid ranges are rejected.
- **Reconnection after a reboot** during an IMEI transaction requires two consecutive checks of device identity and the new boot session. Both clients preserve locks held by other operations.
- **eSIM source archive.** Three outdated copies were refreshed. Packaging now verifies all 540 files against the build inputs.

### Updating and verification

Verify the checksums, extract the full ZIP and back up your modem. Both desktop apps include the agent and dashboard. Update them together under **Agent**. Update the VPN components and Launcher separately. Manager preserves the verified **1.8.1 controller for USB network selection**. That controller lacks presets. Bundled 1.9.0 supports presets and lacks the USB selector.

The portable x64 EXE launched, responded and closed normally on Windows 11 ARM in Parallels. Fixture tests covered 9 pages and 20 sections in English and Russian, VPN, eSIM and recovery. No physical modem, USB ADB driver or separate x64 PC was tested for 1.33. Earlier CN B31 results apply to 1.32.1. [Firmware compatibility and limitations](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.33/README.md).

### Contributors

Thanks to [disposablebody](https://github.com/disposablebody) for [#4](https://github.com/SadykovIV/ZTE_U60Pro/pull/4) and [#7](https://github.com/SadykovIV/ZTE_U60Pro/pull/7), and [mythics91](https://github.com/mythics91) for [#5](https://github.com/SadykovIV/ZTE_U60Pro/pull/5). The B04 recovery changes were adapted to preserve transaction safeguards. The XHTTP draft was integrated in a separate commit with additional validation and anonymized fixtures.
