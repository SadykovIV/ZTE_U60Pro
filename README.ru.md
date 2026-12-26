# ZTE U60Pro Manager

[English](README.md) · **Русский** &nbsp; · &nbsp; [Скачать](#скачать) · [Совместимость](#поддерживаемые-прошивки-zte-u60-pro--mu5250) · [Быстрый старт](#быстрый-старт) · [Скриншоты](#скриншоты) · [Благодарности](#благодарности)

Управляйте **ZTE U60 Pro (MU5250)** с Mac, из Windows или в браузере. Проверьте возможности прошивки, настройте отдельную сеть с VPN и правила IPv4 TTL, посмотрите профили eSIM или сохраните резервную копию модема.

**[Стабильный выпуск 1.36](https://github.com/SadykovIV/ZTE_U60Pro/releases/tag/v1.36)** · [Сборка из исходников](docs/BUILD.md) · [Изменения](CHANGELOG.md) · [Все выпуски](https://github.com/SadykovIV/ZTE_U60Pro/releases)

**Мастер 1.36** · Нажмите **Подключиться**. Manager проверит SSH, USB ADB и доступность панели ZTE. Если кабель подключили позже, нажмите **Повторить проверку USB** на шаге выбора компонентов.

**После сброса** прежние компоненты могут остаться на модеме. Чтобы начать заново, на шаге **Проверка** отметьте очистку и нажмите **Очистить и установить**. Сначала Manager сохранит и проверит копию компонентов на компьютере. Для первой установки оставьте очистку выключенной.

[Инструкция со скриншотами](docs/SETUP.ru.md) · [PDF на русском](docs/setup/Setup-1.36-ru.pdf) · [Как добавить только VPN](docs/setup/add-vpn-4k.png)

![Подключение в ZTE U60Pro Manager 1.36 для Mac](docs/images/1.36/macos-setup-start-ru.png)

## Скачать

Выберите ZIP для своего компьютера. В нём уже есть мастер, агент, веб-панель и компоненты VPN. Отдельный архив агента нужен только для ручного обновления.

| Платформа | Стабильная 1.36 |
| --- | --- |
| macOS 13+ · Apple Silicon | [ZIP · сборка 88](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/ZTE-U60Pro-Manager-1.36-macOS-arm64.zip) |
| Windows x64 · portable | [ZIP · 1.36.0.0](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/ZTE-U60Pro-Manager-1.36-Windows-x64-portable.zip) |
| Агент и веб-панель · Linux ARM64 | [2.14.0](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/ZTE-Agent-2.14.0-aarch64-linux-musl.tar.gz) |
| Инструкция | [PDF на русском](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/Setup-1.36-ru.pdf) |
| SHA-256 | [SHA256SUMS](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/SHA256SUMS) |

Сверьте SHA-256 перед запуском. Сборка macOS подписана локально без нотарификации Apple. Windows EXE поставляется без цифровой подписи, .NET 10 включён. Для USB ADB в Windows может потребоваться драйвер.

## Быстрый старт

1. Распакуйте ZIP и откройте **ZTE U60Pro Manager**. В Windows оставьте папку `Resources` рядом с EXE.
2. Подключитесь к основной сети Wi-Fi модема. Для первой установки подключите ещё и USB-кабель с передачей данных. Нажмите **Подключиться** и следуйте [подсказкам мастера](docs/SETUP.ru.md).
3. Откройте **О модеме → Возможности → Проверить возможности**. Нажмите **Проверить SIM и eSIM**, чтобы уточнить тип карт и поддержку загрузки профилей. До изменения настроек сохраните резервную копию.
4. Для доступа из браузера обновите **агент и веб-панель вместе**. Пароль задаёт владелец. По умолчанию панель доступна по адресу `http://192.168.0.1:8080`. Откройте **Система → Возможности**. Оставьте панель и API (порт 9090) в доверенной локальной сети.

### Как включить VPN по USB

![Пресет VPN и выбор сети по USB](docs/images/1.34/web-vpn-ru.png)

*Веб-панель 2.14.0 и контроллер 1.10.0. Демонстрационные данные.*

1. В приложении обновите **агент и веб-панель** до 2.14.0. Затем откройте **VPN → Установить / обновить компоненты VPN**. Убедитесь, что версия контроллера стала **1.10.0**.
2. Подключитесь к **основному Wi-Fi** модема. Откройте веб-панель и выберите **Сеть → VPN**. Примените [пресет](docs/VPN-PRESETS.md) и дождитесь подключения.
3. Включите переключатель **Сеть по USB-кабелю** и подтвердите переход в гостевую сеть. На компьютере выберите автоматическое получение IP-адреса по DHCP. Если соединение не появилось, переподключите кабель. Управление по USB из гостевой сети недоступно. Для возврата откройте панель по основному Wi-Fi и выключите переключатель.

Если доступна только одна функция, проверьте версию контроллера. В 1.8.1 есть выбор сети USB, в 1.9.0 есть пресеты. Установка одного агента оставляет прежний контроллер.

## Поддерживаемые прошивки ZTE U60 Pro / MU5250

Подтверждена одна модель — **ZTE U60 Pro (MU5250)**. В таблице приведены варианты её ПО. Сверьте обе строки версии в сведениях о модеме. Один и тот же номер B29 может встречаться у устройств с разными компонентами.

| Вариант | Версия ПО | Версия модема | Что проверено |
| --- | --- | --- | --- |
| **CN B31** | `CN_ZTE_MU5250V1.0.0B31` | `BD_CNMU5250V1.0.0B31` | С 1.35.1 проверены подключение и обе карты. С 1.34 проверены обновление, пресет VPN, переключение USB в обе стороны, DHCP, DNS и HTTPS через USB. Ранее с 1.32.1 проверены чтение eUICC и исходящий TTL. |
| **FLY B11 / B27** | `FLY_CN_MU5250V1.0.0B11` | `BD_FLYMODEMMU5250V1.0.0B27` | Подготовка и агент подтверждены на устройстве в прошлом выпуске. Адаптеры проверены локально. |
| **FLY B13 / B28** | `FLY_CN_MU5250V1.0.0B13` | `BD_FLYMODEMMU5250V1.0.0B28` | Адаптер VPN проверен на сохранённых компонентах прошивки. |
| **FLY B14 / B29** | `FLY_CN_MU5250V1.0.0B14` | `BD_FLYMODEMMU5250V1.0.0B29` | VPN, IPv4 TTL и русификация дисплея проверены по файлам прошивки. |
| **XCBZ HK B04** | `XCBZ_HK_MU5250V1.0.0B04` | `BD_XCBZHKMU5250V1.0.0B04` | В отчётах подтверждены агент и Launcher. VPN проверен локально. Запись IMEI на устройстве не проверена. |
| **STD PL B02** | `STD_PL_MU5250V1.0.0B02` | `BD_STDPLMU5250V1.0.0B02` | Ограниченная поддержка подготовки и диагностики. VPN недоступен. |

На другой прошивке начните с проверки по SSH без записи. Перед изменениями программа заново проверяет условия выбранной операции. [Совместимость по функциям](docs/FIRMWARE-COMPATIBILITY.md) · [Проверка на B31](docs/MODEM-CAPABILITIES.ru.md).

По SSH доступны 17 проверок в macOS и 16 в Windows. Дополнительная проверка в macOS касается восстановления полного образа. Агент проверяет 10 показаний и установленных компонентов. Результат чтения карт виден в сводке возможностей. Для просмотра и изменения профилей откройте **eSIM**.

## Требования к модему

- **Питание и доступ.** Работайте при стабильном питании и достаточном месте в `/data`. Обычные операции с компьютера выполняются по SSH. Постоянный агент нужен для веб-панели. Для страниц дисплея обновите Launcher отдельно.
- **SIM и eSIM.** Поддержаны обычная SIM, съёмная eUICC (слот 1) и совместимая eUICC, установленная взамен заводской (слот 2). Загрузка своих профилей на закрытый чип ZTE не поддерживается. При двух eUICC выберите карту явно. Перед активацией профиля выберите эту же SIM для сети в штатных настройках. [Варианты карт](docs/UNIFIED-SIM.md).
- **VPN и USB.** Для гостевой сети нужны свободные гостевые интерфейсы Wi-Fi. Отключите Mesh и конфликтующие прокси. Для VPN и TTL нужен программный путь обработки пакетов. Пресеты работают с Mihomo. IKEv2 направляет через VPN только частные сети и DNS. Публичный IPv4 идёт через LTE.
- **Резервные копии.** Изменения могут привести к потере данных или повреждению устройства. Windows создаёт и проверяет образы eMMC. Восстановление возможно с Mac в отдельной среде восстановления, которая не входит в комплект. Снимки работающей системы неатомарны, RPMB и OTP в них не входят.

**Что проверено** · [Мастер 1.36](docs/RELEASE-1.36.md) · [Модем B31 и Windows 11](docs/RELEASE-1.35.1.md) · [VPN и сеть USB](docs/RELEASE-1.34.md). Перед отправкой диагностического архива проверьте, остались ли в нём личные данные.

## Скриншоты

<details>
<summary>Предыдущие версии для macOS, Windows и браузера</summary>

Окна Manager 1.32.1 и панель агента 2.13.0-preview.2 с демонстрационными данными. Нажмите на снимок, чтобы рассмотреть детали. [English screenshots](README.md#screenshots).

| macOS · проверка возможностей | Windows · проверка возможностей |
| :---: | :---: |
| ![macOS · проверка возможностей](docs/images/1.32.1/macos-capabilities-ru.png) | ![Windows · проверка возможностей](docs/images/1.32.1/windows-capabilities-ru.png) |

| macOS · выбор eUICC и профили | macOS · правила IPv4 TTL |
| :---: | :---: |
| ![macOS · выбор eUICC и профили](docs/images/1.32.1/macos-esim-ru.png) | ![macOS · правила IPv4 TTL](docs/images/1.32.1/macos-ttl-ru.png) |

| Windows · диагностика | Веб-панель · показания и компоненты |
| :---: | :---: |
| ![Windows · диагностика](docs/images/1.32.1/windows-diagnostics-ru.png) | ![Веб-панель · показания и компоненты](docs/images/1.32.1/web-capabilities-ru.png) |

</details>

## Документация и исходники

[macOS · SwiftUI](MacIMEI/) · [Windows · Avalonia](Windows_x64/) · [Agent · Rust / React](ModemAgent/) · [Сборка](docs/BUILD.md) · [Архитектура](docs/DEVICE-DISCOVERY-CONTRACT.md) · [Изменения](CHANGELOG.md)

Проект распространяется по [лицензии MIT](LICENSE). У сторонних компонентов свои условия, включая GPLv3 для Mihomo, AGPLv3 для lpac и LGPLv2.1 для libeuicc. [Границы лицензии](LICENSE-SCOPE.md) · [Компоненты и лицензии](THIRD_PARTY_NOTICES.md).

## Благодарности

Спасибо **Jesther Silvestre** за [open-u60-pro](https://github.com/jesther-ai/open-u60-pro) и исследование MU5250, **David Klasens** за [MU5250-OpenUI](https://github.com/dklasens/MU5250-OpenUI), основу агента и веб-панели, и **MlgmXyysd** за [openadb_MU5250](https://github.com/MlgmXyysd/openadb_MU5250). Последний проект служил ориентиром для работы с ADB. В Manager используется собственная проверка USB, файлы openadb_MU5250 в сборку не входят.

Благодарим команды, которые развивают компоненты Manager и инструменты разработки.

| Задача | Проекты |
| --- | --- |
| Работа с модемом | [Android Debug Bridge](https://developer.android.com/tools/adb), [OpenSSH](https://www.openssh.com/), [Win32-OpenSSH](https://github.com/PowerShell/Win32-OpenSSH), [Dropbear](https://github.com/mkj/dropbear), [LibTomCrypt](https://github.com/libtom/libtomcrypt), [LibTomMath](https://github.com/libtom/libtommath), [OpenDoas](https://github.com/Duncaen/OpenDoas) |
| VPN и eSIM | [MetaCubeX/Mihomo](https://github.com/MetaCubeX/mihomo), [lpac и libeuicc](https://github.com/estkme-group/lpac), [jsQR](https://github.com/cozmo/jsQR), [ZXing.Net](https://github.com/micjahn/ZXing.Net) |
| Сервисы модема | [OpenWrt](https://openwrt.org/) · uhttpd, netifd, UCI, ubus, opkg, uclient, usign, libubox, ca-bundle · [BusyBox](https://busybox.net/), [Mbed TLS](https://github.com/Mbed-TLS/mbedtls), [musl](https://musl.libc.org/), [GCC](https://gcc.gnu.org/), [ncurses](https://invisible-island.net/ncurses/) |
| Диагностика | [htop](https://github.com/htop-dev/htop), [mtr](https://github.com/traviscross/mtr), [iPerf3](https://github.com/esnet/iperf), [tcpdump и libpcap](https://www.tcpdump.org/), [xterm.js и addon-fit](https://github.com/xtermjs/xterm.js) |
| Приложения | [Swift](https://www.swift.org/), [.NET](https://github.com/dotnet/runtime), [Avalonia](https://github.com/AvaloniaUI/Avalonia), [SSH.NET](https://github.com/sshnet/SSH.NET), [SkiaSharp](https://github.com/mono/SkiaSharp), [HarfBuzz](https://github.com/harfbuzz/harfbuzz), [Bouncy Castle](https://github.com/bcgit/bc-csharp) |
| Агент и веб-панель | [Rust](https://www.rust-lang.org/), [React, React DOM, Scheduler](https://github.com/facebook/react), [TypeScript](https://github.com/microsoft/TypeScript), [Vite](https://vite.dev/), [Tailwind CSS](https://tailwindcss.com/), [Roboto](https://github.com/googlefonts/roboto) |
| Сборка и инструкции | [Python](https://www.python.org/), [PowerShell](https://github.com/PowerShell/PowerShell), [Node.js](https://nodejs.org/), [ReportLab](https://www.reportlab.com/), [pypdf](https://github.com/py-pdf/pypdf), [Onest](https://fonts.google.com/specimen/Onest), [Poppler](https://poppler.freedesktop.org/) |

[Все пакеты Cargo, npm и NuGet с версиями](docs/PACKAGES.md) · [Лицензии Rust](licenses/Rust-dependencies.txt) · [Исходники eSIM](third_party/ESIM-SOURCES.md) · [Уведомления и лицензии](THIRD_PARTY_NOTICES.md)

<details>
<summary>Проекты ZTE, ссылки на версии и дополнительные источники</summary>

Разработка опирается на следующие проекты и материалы по ZTE. Ссылки на источники
не означают поддержку этой сборки их авторами.

1. **[jesther-ai/open-u60-pro](https://github.com/jesther-ai/open-u60-pro)** — исходное исследование U60 Pro, API, доступ к устройству и основа агента. Автор — **Jesther Silvestre**. Ключ резервного копирования обсуждают в **[issue #8](https://github.com/jesther-ai/open-u60-pro/issues/8)**.
2. **[dklasens/MU5250-OpenUI](https://github.com/dklasens/MU5250-OpenUI)** — основа Rust-агента, веб-панели, безопасного запуска процессов и процедуры подготовки устройства. Автор — **David Klasens**. Использована база **[v2.4](https://github.com/dklasens/MU5250-OpenUI/releases/tag/v2.4)**, commit `fabaf8b53678dc50e3c3fa2fa3de8b51061967cc`. Протокол ADB-подготовки сверялся с **[zunlock.py](https://github.com/dklasens/MU5250-OpenUI/blob/v2.4/scripts/zunlock.py)**. MIT-уведомления сохранены.
3. **[4PDA · ZTE U60 Pro MU5250 5G](https://4pda.to/forum/index.php?showtopic=1108605)** — тематическое обсуждение модема. Конкретный рецепт установки SSClash из этой темы не подтверждён. Наш установщик не выдаётся за копию форумного решения.
4. **[OpenWrt 23.05.4](https://downloads.openwrt.org/releases/23.05.4/)** — пакеты Dropbear и uhttpd, документация UCI/ubus и сетевых служб. [Полный список зависимостей, версий и лицензий](THIRD_PARTY_NOTICES.md).
5. Для VPN используется **[MetaCubeX/Mihomo v1.19.31](https://github.com/MetaCubeX/mihomo/tree/v1.19.31)**. **[SSClash-Go](https://github.com/zerolabnet/SSClash-Go)** — отдельное необязательное приложение. Оно пока не входит в проверенный каталог. Исполняемый файл не включён в публикацию.
6. Для eSIM используется **[estkme-group/lpac v2.3.0](https://github.com/estkme-group/lpac/tree/c2fcf5e4b21c712d54e35a11da2ad9ad134fb821)** с закреплёнными исправлениями stdio. [Сборка компонентов eSIM](third_party/ESIM-SOURCES.md), [лицензии](THIRD_PARTY_NOTICES.md).

Формат NV550/EFS, ограничения прошивки B31, русификация и интеграция страниц
экрана дополнительно исследованы на собственном устройстве. Использовался также
предоставленный локальный инструмент «ZTE U60 Pro (MU5250) — Professional Device
Manager» как справочный материал по API. Его автор и первичная ссылка не были
установлены, поэтому его код и архив не распространяются здесь. Прошивка ZTE,
полные исполняемые файлы штатного интерфейса и дампы устройства не публикуются.

</details>
