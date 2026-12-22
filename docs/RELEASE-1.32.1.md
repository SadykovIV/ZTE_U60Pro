# ZTE U60Pro Manager 1.32.1 · Agent 2.13.0-preview.2

**Предварительный выпуск · Pre-release** · ZTE U60 Pro (MU5250)

macOS 13+ Apple Silicon · build 83 &nbsp;|&nbsp; Windows x64 · 1.32.1.0 &nbsp;|&nbsp; VPN controller · 1.7.0

[Русский и скриншоты](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.32.1/README.ru.md) · [English and screenshots](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.32.1/README.md) · [B31](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.32.1/docs/MODEM-CAPABILITIES.ru.md) · [1.32](https://github.com/SadykovIV/ZTE_U60Pro/releases/tag/v1.32)

## Русский

- Подключитесь по SSH и выберите **О модеме → Возможности → Проверить возможности**. macOS проверяет 17 функций, Windows — 16. Разверните строку, чтобы увидеть причину ограничения. Проверку можно запустить на незнакомой прошивке без записи на модем.
- В разделе **Агент** обновите агент и веб-панель вместе. На странице **Система → Возможности** появятся 10 проверок показаний и компонентов. Для проверки с компьютера постоянный агент не требуется.
- В разделе **eSIM** теперь видно, какая карта используется для мобильной связи. Профили можно прочитать на совместимой сменной или встроенной eUICC. Для переключения профиля сначала выберите эту карту в настройках модема. Загрузка своих профилей на закрытую заводскую eSIM ZTE не поддерживается.
- Установщик сохраняет проверенную версию контроллера VPN 1.8.1. С ней приложение показывает сеть USB, а веб-панель позволяет выбрать основную или гостевую сеть. У комплектной версии 1.7.0 этой функции нет. Программа повторно проверяет подключённый модем перед выводом результата TTL и блокирует конфликтующие изменения.

**Проверка на одном CN B31.** Прочитаны три профиля заменённой внутренней eUICC при выбранной физической SIM. Получен ответ HTTPS через VPN и открыт локальный адрес панели по кабелю USB. Установлены правила TTL 64 и +1. Счётчик исходящего правила вырос, срабатывание входящего не подтверждено. На одинаковых показаниях результаты всех 16 общих проверок двух приложений совпали.

В этот прогон не входили изменение профилей, перезагрузка, смена сети USB, выход Mac в интернет по USB и запуск EXE на Windows. Для других модификаций см. [таблицу совместимости](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.32.1/README.ru.md#поддерживаемые-прошивки-zte-u60-pro--mu5250).

## English

- Connect over SSH and open **About modem → Capabilities → Check capabilities**. Expand any result to see its limitations. The desktop apps check 17 features on macOS and 16 on Windows. The read-only check also runs on unfamiliar firmware.
- Update the agent and dashboard together on the **Agent** page. **System → Capabilities** now checks 10 readings and installed components. The desktop check works without a permanent agent.
- **eSIM** distinguishes the card used for mobile data from the card being inspected. Read profiles on a compatible removable or replacement internal eUICC. Select that card in the modem settings before enabling a profile. The stock ZTE eSIM does not support custom profile downloads through Manager.
- The installer preserves a verified VPN controller 1.8.1. With that build the desktop shows the USB network and the dashboard lets you choose the main or guest network. The bundled 1.7.0 lacks this feature. TTL results are tied to the connected device and conflicting changes are blocked.

**Tested on one CN B31.** With the physical SIM selected, the app read three profiles on the replacement internal eUICC. The modem received an HTTPS response over VPN. The Mac reached the local dashboard over USB. Both TTL rules (64 and +1) were present. Only the outbound counter increased. Both desktop implementations agreed on all 16 shared checks using the same readings.

Profile changes, a reboot, switching USB networks, internet access from the Mac over USB and native Windows execution were outside this run. See [firmware coverage](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.32.1/README.md#supported-zte-u60-pro--mu5250-firmware).

## Файлы и проверка · Files and verification

[Скачать / Download](https://github.com/SadykovIV/ZTE_U60Pro/releases/tag/v1.32.1) · [SHA-256](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.32.1/SHA256SUMS) · [Source](https://github.com/SadykovIV/ZTE_U60Pro/tree/v1.32.1)

Приложения уже содержат агент и панель. Сверьте SHA-256 и сделайте резервную копию перед изменениями. Для сборки клиентов используйте тег `v1.32.1`. Вложенный `eSIM-sources.tar.gz` содержит также три более ранних вспомогательных файла, перечисленных в [инструкции по сборке](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.32.1/docs/BUILD.md).

Both desktop ZIPs include the agent and dashboard. Verify SHA-256 and back up the modem before making changes. Use tag `v1.32.1` for desktop builds. The embedded `eSIM-sources.tar.gz` also contains three earlier auxiliary files listed in the [build notes](https://github.com/SadykovIV/ZTE_U60Pro/blob/v1.32.1/docs/BUILD.md).
