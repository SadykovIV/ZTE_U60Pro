using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using System.Net;
using System.Net.Sockets;

namespace ZteImeiStudio.Windows;

public sealed partial class MainWindow
{
    private SetupPlan _setup = new();
    private Guid? _setupSession;
    private Button? _setupNext;
    private TextBlock? _setupHint;
    private bool _setupAdbReady;
    private string? _setupTicket;
    private string? _setupProblem, _setupHost;
    private TextBlock? _setupIntro;
    private Button? _setupCapabilities;
    private static string SetupText(string ru, string en) => Localization.IsEnglish ? en : ru;
    private SetupPlan.Route SetupRoute => _snapshot?.PreparationPending == true ? SetupPlan.Route.Resume :
        CurrentSsh ? SetupPlan.Route.Connected : SetupPlan.Route.NewModem;

    private static string SetupLabel(ModemOperation item) => item switch
    {
        ModemOperation.PrepareSsh => SetupText("SSH, агент и веб-панель", "SSH, agent and dashboard"),
        ModemOperation.InstallVpn => SetupText("Компоненты VPN", "VPN components"),
        ModemOperation.InstallLauncher => SetupText("Плитки на экране модема", "Modem display tiles"),
        ModemOperation.InstallLocalization => SetupText("Русский интерфейс модема", "Russian modem interface"),
        _ => throw new ArgumentOutOfRangeException(nameof(item))
    };

    private string? SetupBlock()
    {
        if (_busy || _terminal?.IsConnected == true || _terminalOpening)
            return SetupText("Сначала завершите текущую операцию или закройте терминал.", "Finish the current operation or close the terminal.");
        if (!CanPrepare() && (_setup.Step != SetupPlan.Page.Connection || SetupRoute != SetupPlan.Route.NewModem))
            return SetupText("Сначала завершите прерванную операцию.", "Finish the interrupted operation first.");
        var host = Get("host");
        if (!IPAddress.TryParse(host, out var address) || address.AddressFamily != AddressFamily.InterNetwork ||
            address.ToString()!=host || address.Equals(IPAddress.Any) || address.Equals(IPAddress.Broadcast))
            return SetupText("Введите IPv4-адрес модема.", "Enter the modem’s IPv4 address.");
        if (SetupRoute == SetupPlan.Route.Connected && _snapshot?.IsRoot != true)
            return SetupText("Для установки нужны права root.", "Root access is required for installation.");
        if (_setup.Step == SetupPlan.Page.Connection) return null;
        if (_setupHost != host || _setup.Mode != SetupRoute || (!_setup.RequiresAccess && _snapshot?.SessionId != _setupSession))
            return SetupText("Подключение изменилось. Вернитесь к первому шагу.", "Connection changed. Return to the first step.");
        if (_setup.Step == SetupPlan.Page.Components && !_setup.CanReview)
            return SetupText("Выберите хотя бы один компонент.", "Select at least one component.");
        if (_setup.Step == SetupPlan.Page.Review && _setup.ResumingCleanup && !_setup.CleanupConfirmed)
            return SetupText("Для продолжения подтвердите очистку. Проверьте, что подключён тот же модем.", "Confirm cleanup to continue. Check that the same modem is connected.");
        if (_setup.Step == SetupPlan.Page.Review && _setup.Mode == SetupPlan.Route.NewModem)
        {
            if (Get("agent_password").Length == 0) return SetupText("Задайте пароль для новой веб-панели.", "Set a password for the new dashboard.");
            if (Get("web_password").Length == 0 && !_setupAdbReady)
                return SetupText("Введите пароль штатной панели модема.", "Enter the original modem admin password.");
        }
        return null;
    }

    private void UpdateSetupAvailability()
    {
        if (_setupNext is null || _setupHint is null) return;
        if (_setup.Step == SetupPlan.Page.Connection)
        {
            _setupNext.Content = SetupBeginLabel;
            if (_setupCapabilities != null) _setupCapabilities.IsVisible = CurrentSsh;
            if (_setupIntro != null) _setupIntro.Text = SetupIntro;
        }
        if (_setup.Step == SetupPlan.Page.Review)
            _setupNext.Content = _setup.CleanupConfirmed ? SetupText("Очистить и установить", "Clean and install") : SetupText("Установить", "Install");
        var reason = SetupBlock();
        _setupNext.IsEnabled = reason is null;
        var hint = reason ?? (_setup.Step == SetupPlan.Page.Connection && !CurrentSsh ? _setupProblem : null);
        _setupHint.Text = hint ?? "";
        _setupHint.IsVisible = hint != null;
    }

    private string SetupIntro => SetupRoute switch
    {
        SetupPlan.Route.Resume when _snapshot?.CleanSetupPending == true => SetupText("Осталась незавершённая очистка. Подключите тот же модем. Перед продолжением проверьте список и подтвердите очистку.", "Cleanup was interrupted. Connect the same modem. Review the list and confirm cleanup before resuming."),
        SetupPlan.Route.Resume => SetupText("Прошлая установка не завершилась. Подключите тот же модем.", "Setup was interrupted. Connect the same modem."),
        SetupPlan.Route.Connected => SetupText("Модем подключён по SSH. Можно добавить компоненты без смены пароля.", "Connected via SSH. Add components without changing the password."),
        _ => SetupText("Для нового модема и после сброса подключите USB-кабель с передачей данных и войдите в основную сеть Wi-Fi модема. Нажмите «Подключиться». На этом шаге программа только проверит доступ.", "For a new or reset modem, connect a USB data cable and join the modem’s main Wi-Fi. Click Connect to check access. This step makes no changes.")
    };

    private Button SetupButton(string id, string label, Action click, bool primary = false)
    {
        var b = ActionButton(label, () =>
        {
            if (!_busy && !_setup.Running) { click(); RenderPage(); }
            return Task.CompletedTask;
        }, primary);
        b.Name = id;
        return b;
    }

    private void ExitSetup()
    {
        if (_busy || _setup.Running) return;
        if (_setup.Step == SetupPlan.Page.Review) { _setup.Back(); return; }
        _setup = new();
        _setupSession = null;
        _setupTicket = null;
        _setupAdbReady = false;
        _setupProblem = _setupHost = null;
        UpdateConnectionLabels();
        if (!CurrentSsh) SetStatus("Готово к подключению");
        ClearSecrets();
    }

    private string SetupBeginLabel => SetupRoute switch
    {
        SetupPlan.Route.Resume => SetupText("Продолжить установку", "Resume setup"),
        SetupPlan.Route.Connected => SetupText("Добавить компоненты", "Add components"),
        _ => SetupText("Подключиться", "Connect")
    };

    private async Task RecheckSetupAsync()
    {
        if (_setup.Step != SetupPlan.Page.Components || _setup.Mode != SetupPlan.Route.NewModem ||
            _setupAdbReady || SetupBlock() != null) return;
        var host = _setupHost;
        var options = SetupPlan.Options.Where(_setup.Selected).ToArray();
        ExitSetup();
        await BeginSetupAsync();
        if (_setupHost != host || _setup.Mode != SetupPlan.Route.NewModem || _setup.Step != SetupPlan.Page.Components) return;
        _setup.SelectAll(false);
        foreach (var item in options) _setup.Select(item, true);
        RenderPage();
    }

    private async Task BeginSetupAsync()
    {
        if (_setup.Step != SetupPlan.Page.Connection || SetupBlock() != null) return;
        var host = Get("host");
        _setupProblem = null;
        _setupTicket = null;
        _setupAdbReady = false;
        if (SetupRoute == SetupPlan.Route.NewModem)
        {
            ClearSecrets();
            var parameters = new[] { "host", "username", "key_path", "known_hosts_path" }.ToDictionary(k => k, Get);
            if (CanPrepare()) parameters["detect_setup"] = "true";
            string? found = null;
            var ok = await ExecuteStepAsync(ModemOperation.Connect, parameters,
                result => {
                    found = result.Values?.GetValueOrDefault("setup_channel");
                    _setupTicket = result.Values?.GetValueOrDefault("setup_check");
                });
            if (CurrentSsh || host != Get("host")) return;
            if (!ok || found is not ("web" or "adb"))
            {
                _setupProblem = !ok && !string.IsNullOrEmpty(_status.Text) ? _status.Text : SetupText("Модем не отвечает. Проверьте адрес, подключение к основной сети Wi-Fi модема и USB-кабель. Затем нажмите «Подключиться» ещё раз.", "No response from the modem. Check the address, the modem’s main Wi-Fi and the USB cable, then click Connect again.");
                UpdateSetupAvailability();
                return;
            }
            _setupAdbReady = found == "adb";
        }
        if (_page != 0 || _sections[0] != 0 || _lifetime.IsCancellationRequested || SetupBlock() != null) return;
        _setupHost = host;
        _setupSession = _snapshot?.SessionId;
        _setup.Begin(SetupRoute, _snapshot?.CleanSetupPending == true || _snapshot?.ComponentCleanupPending == true);
        UpdateConnectionLabels();
        if (!_setup.RequiresAccess) ClearSecrets();
        RenderPage();
    }

    private void BuildSetupWizard()
    {
        var title = _setup.Step switch
        {
            SetupPlan.Page.Connection => SetupText("Мастер установки", "Setup wizard"),
            SetupPlan.Page.Components => SetupText("Что установить?", "What would you like to install?"),
            SetupPlan.Page.Review => SetupText("Проверьте выбор", "Review your selection"),
            _ when _setup.Running => SetupText("Идёт установка", "Installing"),
            _ when _setup.Error != null => SetupText("Установка остановлена", "Setup stopped"),
            _ => SetupText("Установка завершена", "Setup complete")
        };
        var stages = new[] { SetupText("Подключение", "Connection"), SetupText("Комплект", "Components"),
                            SetupText("Проверка", "Review"), SetupText("Установка", "Install") };
        AddCard(title, SetupText("Шаг ", "Step ") + ((int)_setup.Step + 1) + " / 4   ·   " + stages[(int)_setup.Step], panel =>
        {
            if (_setup.Step == SetupPlan.Page.Result) { BuildSetupResult(panel); return; }
            var row = new WrapPanel();
            _setupHint = Muted("");
            _setupHint.Foreground = Warn;
            if (_setup.Step == SetupPlan.Page.Connection)
            {
                _setupIntro = Muted(SetupIntro);
                panel.Children.Add(_setupIntro);
                panel.Children.Add(Field("Адрес модема", "host", "192.168.0.1"));
                _setupNext = ActionButton(SetupBeginLabel, BeginSetupAsync, true);
                _setupNext.Name = "SetupBegin";
                row.Children.Add(_setupNext);
                _setupCapabilities = ActionButton(SetupText("Возможности модема", "Modem capabilities"), () => NavigateAsync(7, 2), false);
                row.Children.Add(_setupCapabilities);
                row.Children.Add(OperationInfoButton(OperationHelpContent.Preparation));
            }
            else
            {
                row.Children.Add(SetupButton("SetupBack", SetupText("Назад", "Back"), ExitSetup));
                if (_setup.Step == SetupPlan.Page.Components)
                {
                    BuildSetupOptions(panel);
                    _setupNext = SetupButton("SetupNext", SetupText("Далее", "Next"), _setup.Review, true);
                }
                else
                {
                    BuildSetupReview(panel);
                    _setupNext = ActionButton(SetupText("Установить", "Install"), RunSetupAsync, true);
                    _setupNext.Name = "SetupInstall";
                }
                row.Children.Add(_setupNext);
            }
            panel.Children.Add(_setupHint);
            panel.Children.Add(row);
            UpdateSetupAvailability();
            if (_setup.Step == SetupPlan.Page.Connection)
            {
                var advanced = new StackPanel { Spacing = 10 };
                BuildAdvancedSetup(advanced);
                panel.Children.Add(new Expander { Name = "SetupAdvanced", Header = SetupText("Дополнительно · SSH, ADB и восстановление", "Advanced · SSH, ADB and repair"),
                    Content = advanced, HorizontalAlignment = HorizontalAlignment.Stretch });
            }
        });
        if (_setup.Step == SetupPlan.Page.Connection && CurrentSsh) AddSnapshotCard();
    }

    private void BuildSetupOptions(StackPanel panel)
    {
        if (_setup.Mode == SetupPlan.Route.NewModem)
            panel.Children.Add(Muted(_setupAdbReady ? SetupText("Модем найден по USB. ADB готов. Понадобится только новый пароль для веб-панели Manager.", "Modem found over USB. ADB is ready. You only need a new Manager dashboard password.") : SetupText("Панель ZTE доступна. USB ADB пока не обнаружен. Подключите кабель для передачи данных. На следующем шаге понадобятся пароль панели ZTE и новый пароль для Manager.", "The ZTE panel is available. USB ADB was not detected. Connect a data cable. Next, enter the ZTE admin password and choose a new Manager password.")));
        if (_setup.Mode == SetupPlan.Route.NewModem && !_setupAdbReady)
        {
            var recheck = ActionButton(SetupText("Повторить проверку USB", "Check USB again"), RecheckSetupAsync, false);
            recheck.Name = "SetupRecheckUsb";
            panel.Children.Add(recheck);
        }
        if (_setup.ResumingCleanup) panel.Children.Add(Muted(SetupText("Осталась незавершённая очистка. Подключите тот же модем. Перед продолжением проверьте список и подтвердите очистку.", "Cleanup was interrupted. Connect the same modem. Review the list and confirm cleanup before resuming.")));
        var choices = new WrapPanel();
        choices.Children.Add(SetupButton("SetupFull", SetupText("Полная установка", "Full installation"), () => _setup.SelectAll(true), _setup.Full));
        choices.Children.Add(SetupButton("SetupCustom", SetupText("Выборочная", "Custom"), () => _setup.SelectAll(false), !_setup.Full));
        panel.Children.Add(choices);
        panel.Children.Add(Muted(_setup.RequiresAccess
            ? SetupLabel(ModemOperation.PrepareSsh) + SetupText(" · обязательно", " · required")
            : SetupText("SSH уже настроен. Агент и панель обновляются на вкладке «Установка агента».", "SSH is configured. Update the agent and dashboard on the Agent tab.")));
        foreach (var item in SetupPlan.Options)
        {
            var box = new CheckBox { Name = "Setup" + item, Content = SetupLabel(item), IsChecked = _setup.Selected(item), IsEnabled = !_busy, Foreground = Foreground };
            box.IsCheckedChanged += (_, _) =>
            {
                if (_busy || _setup.Step != SetupPlan.Page.Components) return;
                _setup.Select(item, box.IsChecked == true);
                RenderPage();
            };
            panel.Children.Add(box);
            panel.Children.Add(Muted(item switch
            {
                ModemOperation.InstallVpn => SetupText("Установит контроллер и ядро. Профиль вы выберете позже.", "Install the controller and VPN core. Choose a profile later."),
                ModemOperation.InstallLauncher => SetupText("Launcher добавит страницы на дисплей. Порядок можно изменить позже.", "Launcher adds pages to the modem display. Reorder them later."),
                _ => SetupText("Включит перевод на совместимом дисплее. Язык приложения останется прежним.", "Translate the modem screen where supported. The desktop language stays the same.")
            }));
        }
    }

    private void BuildSetupReview(StackPanel panel)
    {
        panel.Children.Add(Muted(Get("host") + "   ·   " + string.Join(" + ", _setup.Tasks.Select(SetupLabel))));
        if (!_setup.RequiresAccess)
        {
            panel.Children.Add(Muted(SetupText("Программа проверит компоненты перед установкой. Не отключайте питание и сеть.", "Components will be checked before installation. Keep power and the network connected.")));
            return;
        }
        var password = Field(SetupText("Пароль новой панели", "New dashboard password"), "agent_password", SetupText("Для входа в веб-панель", "For dashboard sign-in"), secret:true);
        if (_setupAdbReady) panel.Children.Add(password);
        else panel.Children.Add(FieldPair(
            Field(SetupText("Пароль модема", "Modem password"), "web_password", SetupText("Для штатной панели", "Stock dashboard"), secret:true), password));
        panel.Children.Add(Muted(_setup.Mode == SetupPlan.Route.Resume
            ? SetupText("Укажите прежние пароли, если их запросил установщик.", "Use the same passwords if requested by the installer.")
            : _setupAdbReady ? SetupText("Модем доступен по USB. Задайте и сохраните пароль для новой веб-панели.", "Modem found over USB. Choose and save a password for the new dashboard.")
            : SetupText("Пароль модема указан для входа в штатную панель ZTE. Он может отличаться от пароля Wi-Fi. Пароль новой панели придумайте и сохраните.", "Use the ZTE admin password, which may differ from your Wi-Fi password. Choose and save a separate password for the new dashboard.")));
        if (_setup.OffersCleanup)
        {
            var clean = new CheckBox {
                Name = "SetupCleanup", Foreground = Foreground, IsChecked = _setup.CleanupConfirmed,
                Content = _setup.ResumingCleanup ? SetupText("Подтверждаю продолжение очистки компонентов Manager", "Confirm resuming Manager component cleanup") : SetupText("После сброса очистить прежние компоненты Manager", "Remove previous Manager components after a reset")
            };
            var note = Muted("");
            void UpdateCleanup()
            {
                var warn = _setup.CleanupConfirmed || _setup.ResumingCleanup;
                note.Text = warn ? SetupText("Сначала программа сохранит и проверит копию компонентов на компьютере. Старые профили VPN, плитки и настройки этих компонентов будут убраны. Штатные данные ZTE, IMEI и профили SIM/eSIM сохранятся.", "Manager saves and verifies a local component backup first. Previous VPN profiles, display tiles and their settings will be removed. ZTE data, IMEI and SIM/eSIM profiles are kept.") : SetupText("При первой установке оставьте этот пункт выключенным. Обычная установка сохраняет настройки дополнительных компонентов.", "Leave this off for first setup. Normal installation keeps existing add-on settings.");
                note.Foreground = warn ? Warn : Secondary;
            }
            clean.IsCheckedChanged += (_, _) =>
            {
                if (_busy || _setup.Step != SetupPlan.Page.Review) return;
                _setup.ConfirmCleanup(clean.IsChecked == true);
                UpdateCleanup();
                UpdateSetupAvailability();
            };
            UpdateCleanup();
            panel.Children.Add(clean);
            panel.Children.Add(note);
        }
        panel.Children.Add(Muted(SetupText("Подготовка может перезагрузить модем. Сохраните копию настроек ZTE. Оставьте питание, Wi-Fi и USB подключёнными.", "Setup may restart the modem. Save a copy of your ZTE settings. Keep power, Wi-Fi and USB connected.")));
    }

    private void BuildSetupResult(StackPanel panel)
    {
        var index = 0;
        foreach (var op in _setup.Tasks)
        {
            var text = index < _setup.Completed ? SetupText("Готово", "Ready") :
                       index > _setup.Completed ? SetupText("Не начато", "Pending") :
                       _setup.Running ? SetupText("Установка", "Installing") : SetupText("Ошибка", "Failed");
            panel.Children.Add(ValueLine(text, op == ModemOperation.PrepareSsh && _setup.CleanupConfirmed
                ? SetupText("Доступ, резервная копия и очистка компонентов", "Access, component backup and cleanup") : SetupLabel(op)));
            index++;
        }
        if (_setup.AdbWarning)
        {
            var warning = Muted(SetupText("Отключение ADB не подтверждено. Откройте «Дополнительно» и проверьте состояние ADB.", "ADB may still be enabled. Check its status under Advanced."));
            warning.Foreground = Warn;
            panel.Children.Add(warning);
        }
        if (_setup.Running) { panel.Children.Add(new ProgressBar { IsIndeterminate = true }); return; }
        if (_setup.Error != null)
        {
            var error = Muted(_setup.Error); error.Foreground = Warn; panel.Children.Add(error);
            panel.Children.Add(Muted(SetupText("Готовые компоненты остались на модеме. Вернитесь к подключению и выберите только оставшиеся.", "Completed components remain on the modem. Return to the connection step to select the remaining ones.")));
        }
        else panel.Children.Add(Muted(SetupText("Проверьте результат в разделе «Возможности модема». Профили настраиваются отдельно в разделе VPN.", "Check Modem capabilities. Configure profiles separately under VPN.")));
        var row = new WrapPanel();
        row.Children.Add(SetupButton("SetupDone", _setup.Error == null ? SetupText("Готово", "Done") : SetupText("К подключению", "Back to connection"), ExitSetup, true));
        if (_setup.RequiresAccess && _setup.Completed > 0 && CurrentSsh && _setupSession == _snapshot?.SessionId)
            row.Children.Add(ActionButton(SetupText("Открыть веб-панель", "Open dashboard"), () => OpenConnectionBrowserAsync(true), false));
        panel.Children.Add(row);
    }

    private async Task RunSetupAsync()
    {
        if (_setup.Step != SetupPlan.Page.Review || SetupBlock() != null) return;
        var parameters = _setup.RequiresAccess ? new[] { "host", "username", "web_password", "agent_password", "backup_key_suffix", "key_path", "known_hosts_path" }
            .ToDictionary(k => k, Get) : null;
        if (parameters != null)
        {
            if (_setupAdbReady) parameters.Remove("web_password");
            if (_setup.CleanupConfirmed)
            {
                parameters["setup_cleanup"] = _setup.ResumingCleanup ? "resume" : "fresh";
                if (!_setup.ResumingCleanup) parameters["setup_check"] = _setupTicket ?? "";
            }
        }
        _setup.Start();
        try
        {
            foreach (var item in _setup.Tasks)
            {
                RenderPage();
                if (item != ModemOperation.PrepareSsh && (!CurrentSsh || _snapshot?.SessionId != _setupSession ||
                    _snapshot is not { IsRoot: true, PreparationPending: false }))
                {
                    _setup.Stop(SetupText("Подключение изменилось. Проверьте права root и подключитесь заново.", "Check root access and reconnect to the modem."));
                    break;
                }
                bool launcherReady = false;
                if (!await ExecuteStepAsync(item, item == ModemOperation.PrepareSsh ? parameters : null,
                    result => {
                        launcherReady = result.Values?.GetValueOrDefault("launcher_ready") == "true";
                        if (result.Values?.GetValueOrDefault("adb_warning") == "true") _setup.AdbWarning = true;
                    }))
                {
                    _setup.Stop(_status.Text ?? SetupText("Проверьте подключение.", "Check the connection."));
                    break;
                }
                if (item == ModemOperation.InstallLauncher && !launcherReady)
                {
                    _setup.Stop(SetupText("Проверьте запуск плиток в разделе Launcher.", "Check the display tiles in Launcher."));
                    break;
                }
                if (item == ModemOperation.PrepareSsh)
                {
                    parameters?.Clear();
                    ClearSecrets();
                    if (!CurrentSsh || _snapshot?.PreparationPending != false)
                    {
                        _setup.Stop(SetupText("Подключение по SSH не подтверждено.", "SSH connection unconfirmed."));
                        break;
                    }
                    _setupSession = _snapshot.SessionId;
                }
                _setup.Confirm(item);
            }
        }
        finally
        {
            parameters?.Clear();
            ClearSecrets();
            if (_setup.Running) _setup.Stop(SetupText("Установка прервана. Проверьте подключение.", "Setup interrupted. Check the connection."));
            if (!_lifetime.IsCancellationRequested) RenderPage();
        }
    }
}
