## Мастер установки после сброса

[macOS · Apple Silicon](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/ZTE-U60Pro-Manager-1.36-macOS-arm64.zip) · [Windows x64](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/ZTE-U60Pro-Manager-1.36-Windows-x64-portable.zip) · [Инструкция в PDF](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/Setup-1.36-ru.pdf) · [SHA256SUMS](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/SHA256SUMS)

1. Подключитесь к основной сети Wi-Fi модема. Для первой установки подключите и USB-кабель с передачей данных. Откройте **Подготовка модема** и нажмите **Подключиться**. Если доступ по SSH настроен, сразу откроется управление.
2. Если найдена только панель ZTE, подключите кабель и нажмите **Повторить проверку USB**. При успешной проверке выбранные компоненты сохранятся. Мастер отдельно сообщает об ожидании загрузки, авторизации, правах доступа и нескольких устройствах.
3. **При первой установке оставьте очистку выключенной.** Если после штатного сброса остались старые файлы Manager и мастер предлагает установку, можно отметить очистку. Проверьте адрес и список, затем нажмите **Очистить и установить**.

Перед удалением программа сохраняет и проверяет локальную копию компонентов. Очистка убирает прежние профили VPN, плитки и их настройки. Она сохраняет штатные данные ZTE, IMEI и профили SIM/eSIM. Кнопка сброса ZTE работает по правилам прошивки. Manager не запускает сброс и не стирает файлы при подключении.

Если установка прервалась, подключите тот же модем. После очистки проверьте результат каждого шага. Если отключение ADB не подтверждено, откройте **Дополнительно** и проверьте состояние ADB.

[Инструкция со снимками](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.36/docs/SETUP.ru.md) · [Прошивки и благодарности](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.36/README.ru.md) · [Исходники и лицензии](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.36/THIRD_PARTY_NOTICES.md)

### Обновление и проверки

- Для обновления настольной программы распакуйте ZIP своей платформы. В Windows оставьте папку `Resources` рядом с EXE. Агент 2.14.0 и контроллер VPN 1.10.0 не изменились. Если они уже установлены, повторная подготовка не нужна. [Архив агента](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/ZTE-Agent-2.14.0-aarch64-linux-musl.tar.gz) предназначен для ручного обновления.
- На Mac проверен запуск сборки 88. В Windows 11 ARM под Parallels с эмуляцией x64 проверен запуск версии 1.36.0.0 из ZIP и пройдены 534 проверки интерфейса. При первом запуске окно Windows отвечало с задержкой. При повторном запуске оно ответило три раза подряд и штатно закрылось. Сценарии мастера проверены на тестовых данных. Аппаратный сброс, чистую установку и драйвер ADB на физическом модеме в этом выпуске не проверяли. [Предыдущие проверки на CN B31](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.35.1/docs/RELEASE-1.35.1.md).
- Сверьте SHA-256. Сборка macOS подписана локально без нотарификации Apple. EXE для Windows без цифровой подписи, .NET 10 включён. Для ADB в Windows может понадобиться драйвер.

## USB checks and setup after a reset

[English setup guide](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.36/docs/SETUP.md) · [Supported firmware and acknowledgements](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.36/README.md) · [Package index](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.36/docs/PACKAGES.md)

- Click **Connect**. Working SSH opens management. If only the ZTE panel is detected, connect a USB data cable and click **Check USB again**. A successful recheck keeps your selection. The wizard distinguishes offline, unauthorized, inaccessible and multiple devices.
- Leave cleanup off for first setup. A ZTE factory reset can leave Manager files behind. If the wizard offers setup and you want to start over, enable cleanup on the review page and click **Clean and install**. Manager verifies a local component backup before removing old VPN profiles, display tiles and their settings. It keeps ZTE data, IMEI and SIM/eSIM profiles. The hardware reset behavior is unchanged.
- Resume interrupted cleanup on the same modem and confirm again. Check ADB under **Advanced** if the wizard cannot confirm shutdown.

Update the desktop app from the matching ZIP. Keep `Resources` next to the Windows executable. Agent 2.14.0 and VPN controller 1.10.0 are unchanged. Existing installations of those versions need no modem update.

We checked Mac build 88 and the portable Windows 1.36.0.0 EXE. The first Windows launch was slow to respond. On a subsequent launch, the window responded to three consecutive checks and closed normally. The 534 UI checks ran on Windows 11 ARM under x64 emulation with simulated modem responses. This release was tested without a physical factory reset, fresh hardware installation or a real Windows USB ADB driver. Verify SHA-256 before use. The Mac app is ad hoc signed without Apple notarization. The unsigned Windows EXE includes .NET 10.
