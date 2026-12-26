# Скриншоты интерфейса

## Manager 1.36 · мастер установки

[Инструкция](../SETUP.ru.md) · [English instructions](../SETUP.md) · [PDF](../setup/Setup-1.36-ru.pdf)

В интерфейсах SwiftUI и Avalonia использованы демонстрационные данные. Экраны мастера для Windows получены в Avalonia Headless на Windows 11 ARM с эмуляцией x64.

| Экран / Screen | macOS | Windows |
| --- | --- | --- |
| Подключение / Connect | [RU](1.36/macos-setup-start-ru.png) · [EN](1.36/macos-setup-start-en.png) | [RU](1.36/windows-setup-start-ru.png) · [EN](1.36/windows-setup-start-en.png) |
| Полный комплект / Full | [RU](1.36/macos-setup-options-ru.png) · [EN](1.36/macos-setup-options-en.png) | [RU](1.36/windows-setup-options-ru.png) · [EN](1.36/windows-setup-options-en.png) |
| Выборочная / Custom | [RU](1.36/macos-setup-custom-ru.png) · [EN](1.36/macos-setup-custom-en.png) | [RU](1.36/windows-setup-custom-ru.png) · [EN](1.36/windows-setup-custom-en.png) |
| Проверка / Review | [RU](1.36/macos-setup-review-ru.png) · [EN](1.36/macos-setup-review-en.png) | [RU](1.36/windows-setup-review-ru.png) · [EN](1.36/windows-setup-review-en.png) |
| После сброса / After a reset | [RU](1.36/macos-setup-reset-ru.png) · [EN](1.36/macos-setup-reset-en.png) | [RU](1.36/windows-setup-reset-ru.png) · [EN](1.36/windows-setup-reset-en.png) |
| Результат / Result | [RU](1.36/macos-setup-result-ru.png) · [EN](1.36/macos-setup-result-en.png) | [RU](1.36/windows-setup-result-ru.png) · [EN](1.36/windows-setup-result-en.png) |
| Подключено / Connected | [RU](1.36/macos-setup-connected-ru.png) · [EN](1.36/macos-setup-connected-en.png) | [RU](1.36/windows-setup-connected-ru.png) · [EN](1.36/windows-setup-connected-en.png) |

## Manager 1.35.1 · предыдущая версия мастера

[Снимки / Screenshots](1.35.1/) · [PDF](../setup/Setup-1.35.1-ru.pdf)

## Manager 1.34 · Agent 2.14.0

Веб-панель с демонстрационными данными. Видны пресет и переключатель сети USB в одном разделе.

[Сеть → VPN](1.34/web-vpn-ru.png) · [Network → VPN](1.34/web-vpn-en.png)

## Manager 1.32.1 · Agent 2.13.0-preview.2

Окна SwiftUI на Mac, тестовый запуск Avalonia на macOS и локальная копия веб-панели в Chrome. Снимки используют демонстрационные данные. Результаты реальных проверок приведены [отдельно](../MODEM-CAPABILITIES.ru.md).

These are the SwiftUI views on Mac, Avalonia.Headless on macOS and the bundled web dashboard in Chrome with simulated API responses. The examples use synthetic data. Native Windows execution remains unverified.

| Платформа / Platform | Русский | English |
| --- | --- | --- |
| macOS | [Возможности модема](1.32.1/macos-capabilities-ru.png) | [Capabilities](1.32.1/macos-capabilities-en.png) |
| macOS | [VPN и USB](1.32.1/macos-vpn-ru.png) | [VPN and USB](1.32.1/macos-vpn-en.png) |
| macOS | [Профили eUICC](1.32.1/macos-esim-ru.png) | [eUICC profiles](1.32.1/macos-esim-en.png) |
| macOS | [IPv4 TTL](1.32.1/macos-ttl-ru.png) | [IPv4 TTL](1.32.1/macos-ttl-en.png) |
| Windows | [Возможности модема](1.32.1/windows-capabilities-ru.png) | [Capabilities](1.32.1/windows-capabilities-en.png) |
| Windows | [Диагностика](1.32.1/windows-diagnostics-ru.png) | [Diagnostics](1.32.1/windows-diagnostics-en.png) |
| Web | [Возможности агента](1.32.1/web-capabilities-ru.png) | [Agent checks](1.32.1/web-capabilities-en.png) |

## Диагностика 1.24.4

Исторические снимки **macOS build 41 / Windows 1.24.4.0**. В следующем
кандидате build 42 / 1.24.4.1 диагностика объединена на одной странице,
а способы подключения перенесены в компактный блок вкладки «Подключение».
Эти PNG не показывают новый интерфейс и сохранены как история.

Новые снимки показывают «Подготовка модема → Диагностика» на синтетических
данных. macOS использует нативный SwiftUI, Windows UI — Avalonia на macOS.
Модем не подключался; эти снимки не подтверждают запуск в Windows.
Остальные иллюстрации ниже сохранены от 1.23.2.
Хеши и источники восьми новых PNG: [manifest.json](diagnostics-1.24.4/manifest.json).

| Экран | macOS · RU | macOS · EN | Windows UI · RU | Windows UI · EN |
| --- | --- | --- | --- | --- |
| Подключение и ADB | [PNG](diagnostics-1.24.4/macos-connection-ru.png) | [PNG](diagnostics-1.24.4/macos-connection-en.png) | [PNG](diagnostics-1.24.4/windows-connection-ru.png) | [PNG](diagnostics-1.24.4/windows-connection-en.png) |
| Сбор и экспорт | [PNG](diagnostics-1.24.4/macos-reports-ru.png) | [PNG](diagnostics-1.24.4/macos-reports-en.png) | [PNG](diagnostics-1.24.4/windows-reports-ru.png) | [PNG](diagnostics-1.24.4/windows-reports-en.png) |

## История: скриншоты интерфейса 1.23.2

Свежие снимки настоящих компонентов интерфейса с **синтетическими данными**, без подключения к модему. Это иллюстрации функций, а не квитанции аппаратных испытаний.

- **macOS:** нативный SwiftUI на macOS ARM64. Модель отключена от модема; discovery и исследование прошивки блокируются preview-обвязкой.
- **Windows:** настоящий интерфейс Avalonia из сборки 1.23.2, отрисованный headless на macOS ARM64 с подставным сервисом. **Запуск в Windows этими снимками не проверялся.** Надпись «Подключено» отражает только синтетическое состояние модели.
- Профили, EID/ICCID и адреса — примеры. Реальных QR, Matching ID, паролей или ключей нет. Поля кодов оставлены пустыми; никакой профиль не загружался и не переключался.

| Экран | macOS · RU | macOS · EN | Windows UI · RU | Windows UI · EN |
|---|---|---|---|---|
| Подключение: адрес, SSH и подготовка модема | [PNG](macos-connection-ru.png) | [PNG](macos-connection-en.png) | [PNG](windows-connection-ru.png) | [PNG](windows-connection-en.png) |
| eSIM: активный и выключенный профили, SM-DP+ Address и Activation code | [PNG](macos-esim-ru.png) | [PNG](macos-esim-en.png) | [PNG](windows-esim-ru.png) | [PNG](windows-esim-en.png) |
| Launcher: чекбоксы страниц и стрелки порядка; eSIM и информация выбраны, VPN выключен | [PNG](macos-launcher-ru.png) | [PNG](macos-launcher-en.png) | [PNG](windows-launcher-ru.png) | [PNG](windows-launcher-en.png) |

Исходные компоненты UI соответствуют проверенной версии 1.23.2. PNG получены непосредственным захватом отрисованных окон, без генерации изображений или дорисовки. Хеши, размеры и происхождение: [screenshots-manifest.json](screenshots-manifest.json).

## English

These are fresh captures of the actual 1.23.2 UI using synthetic fixtures. No modem was contacted. macOS images use native SwiftUI; Windows UI images use the production Avalonia assembly in a macOS headless host, **not a verified Windows OS session**. The simulated connection indicator does not represent a live connection. Profiles and identifiers are synthetic; activation and confirmation fields are empty.

## Подключение и единая диагностика 1.24.4 build 42

Снимки созданы настоящими SwiftUI/Avalonia-компонентами с отдельными тестовыми данными. Они не содержат сведений реального модема. RU/EN проверены визуально; версии кандидата — macOS 1.24.4 build 42 и Windows 1.24.4.1. Windows UI отрисован на macOS; запуск на Windows этим не подтверждён.

| Экран | macOS RU | macOS EN | Windows UI RU | Windows UI EN |
| --- | --- | --- | --- | --- |
| Способы подключения | [PNG](1.24.4-build42/macos-connection-methods-ru.png) | [PNG](1.24.4-build42/macos-connection-methods-en.png) | [PNG](1.24.4-build42/windows-connection-methods-ru.png) | [PNG](1.24.4-build42/windows-connection-methods-en.png) |
| Единая диагностика | [PNG](1.24.4-build42/macos-diagnostics-ru.png) | [PNG](1.24.4-build42/macos-diagnostics-en.png) | [PNG](1.24.4-build42/windows-diagnostics-ru.png) | [PNG](1.24.4-build42/windows-diagnostics-en.png) |

[SHA-256 и источники снимков](1.24.4-build42/manifest.json).
