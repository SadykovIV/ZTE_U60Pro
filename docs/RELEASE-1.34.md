# ZTE U60Pro Manager 1.34 · Agent 2.14.0

**ZTE U60 Pro (MU5250)** · macOS 13+ Apple Silicon (85) · Windows x64 (1.34.0.0) · Linux ARM64 · VPN 1.10.0

[Русский](#русский) · [English](#english) · [Инструкция / Guide](https://github.com/SadykovIV/ZTE_U60Pro#quick-start)

## Русский

Контроллер 1.10.0 объединяет переключение сети USB из 1.8.1 с пресетами Mihomo и параметрами XHTTP из 1.9.0. Можно выбрать сервер с помощью пресета и подключить компьютер по кабелю к гостевой сети VPN. Устройства в основной сети продолжат использовать обычное подключение.

### Обновление

1. Сохраните резервную копию. Подключитесь к основному Wi-Fi модема. Перед обновлением убедитесь, что у вас есть доступ по SSH.
2. В Manager 1.34 обновите агент и веб-панель до 2.14.0. В разделе **VPN** отдельно обновите компоненты VPN до 1.10.0. Программа проверяет целостность установленной версии. Launcher обновляется отдельно.
3. Откройте веб-панель через основной Wi-Fi. Выберите **Сеть → VPN**, примените пресет и дождитесь подключения. Включите переключатель **Сеть по USB-кабелю** и подтвердите переход в гостевую сеть. На компьютере с автоматической настройкой сети обновите адрес по DHCP. Если соединение по USB не появилось, переподключите кабель.
4. Управлять модемом через гостевую сеть нельзя. Для возврата откройте панель через основной Wi-Fi, выключите переключатель и обновите адрес на компьютере. На Mac и в Windows текущая сеть показана в разделе **VPN**.

Пресеты работают с Mihomo. IKEv2 направляет через VPN только частные сети и DNS. Публичный IPv4 идёт через LTE. Пока VPN не готов, доступ через выбранную гостевую сеть USB блокируется. Если обновить только агент, на 1.8.1 останется выбор сети USB, а на 1.9.0 будут доступны пресеты.

### Проверка на одном CN B31

- С Mac обновлены агент и панель. Контроллер обновлён с 1.8.1 до 1.10.0. Сохранены все десять профилей и активный сервер. Контрольные суммы десяти файлов, которые отдаёт панель, совпали с комплектом на Mac.
- Создан и применён временный пресет с текущим профилем. Два раза через API панели выполнен переход из основной сети в гостевую и обратно. Проверены состояние пресета, подключение USB к гостевой сети и правила фильтрации на модеме.
- В первом прогоне сетевой интерфейс Mac остался неактивным. После переподключения USB и повторного запуска с DHCP Mac получил гостевой адрес. Сработали DNS и два запроса HTTPS с ответом 204. На модеме подтверждено перенаправление двух TCP-соединений в Mihomo.
- Возвращена основная сеть USB, временный пресет удалён. С исходным профилем контрольные суммы каталога, активного профиля, конфигурации VPN, Wi-Fi и запуска агента совпали с исходными.
- На Mac подтверждены условия для 14 из 17 функций. Для двух вариантов eSIM и полного восстановления нужны отдельные проверки. После обновления показаний панель подтвердила 9 из 10 пунктов. Проверка карты eSIM выполняется отдельно.

Собраны оба приложения. Прошли проверки Swift, Rust, веб-панели и 73 теста VPN на C# в macOS. Запуск EXE в Windows в этот раз не проверялся. Другие прошивки, перезагрузка модема, IKEv2 на реальной сети, операции с eSIM и принудительный разрыв туннеля в этот прогон не входили.

## English

Controller 1.10.0 combines USB network selection from 1.8.1 with the Mihomo presets and XHTTP settings from 1.9.0. Pick a server with a preset and use the guest VPN network over USB. Devices on the main network keep their usual connection.

### Upgrade

1. Back up your modem, join its main Wi-Fi and confirm SSH access.
2. In Manager 1.34, update the agent and dashboard to 2.14.0. Then update the VPN components to 1.10.0 under **VPN**. Manager verifies the installed components before upgrading. Launcher has its own update step.
3. Open the dashboard on the main Wi-Fi. Go to **Network → VPN**, apply a preset and wait for the connection. Turn on **Network over USB cable** and confirm the switch to the guest network. Renew the computer’s DHCP lease. Reconnect the cable if the USB link stays down.
4. The guest network blocks management access. To switch back, turn the option off from the main Wi-Fi and renew the USB lease. Both desktop apps show the current USB network under **VPN**.

Presets use Mihomo. IKEv2 routes private networks and DNS through the VPN. Public IPv4 uses LTE. When the VPN is unavailable the guest USB connection blocks traffic. An agent-only update keeps the existing controller. Version 1.8.1 offers USB selection and 1.9.0 offers presets.

### Verification on one CN B31 modem

- The Mac updated the agent, dashboard and controller from an installation with VPN 1.8.1. All ten profiles and the active server were preserved. All ten files served by the dashboard matched the Mac bundle.
- A temporary preset used the current profile. Two round trips between the main and guest networks via the dashboard API confirmed the active preset, USB bridge membership and packet filters on the modem.
- The Mac’s USB link stayed down on the first attempt. After reconnecting and repeating the test with DHCP, the Mac obtained a guest address. DNS worked and two HTTPS requests returned 204. The modem redirected two TCP connections to Mihomo.
- USB returned to the main network. After the original profile was restored and the test preset removed, the catalog, active profile, VPN configuration, Wi-Fi and agent startup checksums matched the originals.
- The Mac confirmed prerequisites for 14 of 17 features. Both eSIM checks and full image restoration need separate tests. The dashboard confirmed 9 of 10 checks after refreshing the readings. Card access requires a separate eSIM check.

Both desktop packages were built. Swift, Rust, dashboard and 73 C# VPN tests passed on macOS. The Windows executable was not run on Windows in this round. Other firmware, modem reboot, live IKEv2, eSIM operations and forced tunnel loss remain outside this hardware test.
