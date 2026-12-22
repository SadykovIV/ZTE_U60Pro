## Мастер установки и проверка SIM

[Скачать для macOS · Apple Silicon](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.35.1/ZTE-U60Pro-Manager-1.35.1-macOS-arm64.zip) · [Скачать для Windows x64](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.35.1/ZTE-U60Pro-Manager-1.35.1-Windows-x64-portable.zip) · [Инструкция в PDF](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.35.1/Setup-1.35.1-ru.pdf) · [SHA-256](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.35.1/SHA256SUMS)

**ZTE U60 Pro / MU5250.** Сверьте [модель и версии прошивки](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.35.1/README.ru.md#поддерживаемые-прошивки-zte-u60-pro--mu5250). Доступность функций зависит от комплектации и прошивки.

1. Распакуйте ZIP полностью. В Windows оставьте папку `Resources` рядом с EXE. Подключитесь к основной сети Wi-Fi модема. При первой установке подключите USB-кабель с передачей данных и сохраните резервную копию настроек.
2. Нажмите **Подключиться**. Если SSH уже работает, программа сразу откроет управление. Для нового модема мастер предложит полную или выборочную установку. Сверьте адрес и комплект до нажатия **Установить**.
3. Откройте **Возможности модема → Проверить возможности**. Для проверки карт нажмите **Проверить SIM и eSIM**. Программа прочитает оба слота без переключения сети. Она отдельно покажет, разрешена ли загрузка профиля по QR-коду.

[Инструкция со снимками](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.35.1/docs/SETUP.ru.md) · [Как читать результаты](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.35.1/docs/MODEM-CAPABILITIES.ru.md) · [Настройка VPN и сети USB](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.35.1/README.ru.md#как-включить-vpn-по-usb)

**Обновление.** Повторная подготовка настроенного модема не нужна. В комплекте агент и панель 2.14.0, контроллер VPN 1.10.0 с пресетами и выбором сети USB. При переходе со старых версий обновите агент с панелью вместе, затем отдельно компоненты VPN. Для проверки карт достаточно обновить настольное приложение.

**Что проверили**

- macOS 13+ на Apple Silicon, сборка 87. На одном CN B31 проверили подключение и чтение обеих карт. Из 17 проверок 15 подтвердили выполнение условий. В слоте 1 стояла обычная SIM, а полное восстановление было заблокировано на работающей прошивке. Установленная в слоте 2 eUICC поддерживала загрузку профилей. Это свойство конкретной карты.
- Windows x64, версия 1.35.1.0. В Windows 11 ARM под Parallels с эмуляцией x64 запустили EXE из ZIP и проверили отклик окна. Все 507 проверок интерфейса с тестовыми данными прошли, включая 24 сочетания способов подключения и компонентов.
- В этом выпуске не проверяли установку на модем с заводскими настройками, USB ADB с физическим модемом под Windows, загрузку профиля оператора или запись полного образа.

Сверьте SHA-256 перед запуском. Подпись macOS локальная, без нотарификации Apple. EXE для Windows без цифровой подписи. Для USB ADB может понадобиться драйвер.

---

## Setup wizard and SIM checks

[English setup guide with screenshots](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.35.1/docs/SETUP.md) · [Firmware support](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.35.1/README.md#supported-zte-u60-pro--mu5250-firmware) · [Checksums](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.35.1/SHA256SUMS)

Extract the complete ZIP for your platform. Join the modem’s main Wi-Fi and click **Connect**. Existing SSH access takes you straight to the controls. For first setup, connect a USB data cable, back up your settings and review the full or custom installation plan before clicking **Install**.

Open **Modem capabilities → Check capabilities**. Choose **Check SIM and eSIM** to read both slots without changing the active SIM. Slot 1 reports removable eUICC access. Slot 2 checks whether the card allows profile downloads. Full image restore on Mac requires a dedicated recovery environment and a verified local image.

The desktop ZIP includes agent and dashboard 2.14.0 and VPN controller 1.10.0 with presets and USB network selection. To upgrade older modem components, update the agent and dashboard together, then update VPN components separately. The desktop card check works without reinstalling the resident agent.

On one CN B31 device, macOS build 87 confirmed 15 of 17 prerequisites. The two limitations were an ordinary SIM in slot 1 and full restore being unavailable under normal firmware. The eUICC in slot 2 reported download support. On Windows 11 ARM with x64 emulation, the portable EXE opened and responded. All 507 UI checks passed with simulated responses, including 24 setup combinations. Factory-state installation, a physical Windows USB ADB connection, profile download and full image writes were not tested in this run.

Verify SHA-256 before running. The Mac app is ad hoc signed and not notarized. The Windows EXE is unsigned and includes .NET 10. USB ADB may require a driver.

[Лицензии компонентов / Component licenses](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.35.1/LICENSE-SCOPE.md) · [Third-party notices](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.35.1/THIRD_PARTY_NOTICES.md)
