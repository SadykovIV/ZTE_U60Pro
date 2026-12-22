using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using ZteImeiStudio.Windows.Research;

namespace ZteImeiStudio.Windows;

public sealed partial class MainWindow
{
    private ModemCapabilities? _capabilities;
    private CancellationTokenSource? _capabilityCheck;
    private string _capabilityFilter = "all";
    private string _capabilityMessage = "";
    private Button? _capabilityButton;
    private bool CurrentSsh => _snapshot is { IsConnected: true, ConnectionMode: "SSH" } && SelectedConnectionMatches();
    private bool CanCheckCapabilities => CurrentSsh && !_busy && _capabilityCheck is null && !_terminalOpening && _terminal?.IsConnected != true;

    private CardReadiness? _cardReadiness;
    private Guid? _cardSession;
    private CardReadiness? CurrentCardRead => _cardSession is not null && _snapshot?.SessionId == _cardSession ? _cardReadiness : null;

    private void SetCardRead(CardReadiness? read)
    {
        _cardReadiness = read;
        _cardSession = read == null ? null : _snapshot?.SessionId;
    }

    private bool CanReadCapabilityCards => CanCheckCapabilities && _snapshot is { IsRoot: true, SessionId: not null } &&
        _capabilities is { BindingComplete: true } && _capabilities.Features.Any(CardReadiness.Applies);

    private async Task CheckCardCapabilitiesAsync()
    {
        if (!CanReadCapabilityCards) return;
        var active = _snapshot!;
        ClearCardSelection();
        SetCardRead(null);
        _capabilityFilter = "all";
        _capabilityMessage = "";
        SetBusy(true);
        SetStatus(SetupText("Проверяю SIM и eSIM…", "Checking SIM and eSIM…"));
        RenderPage();
        try
        {
            // Read only. Do not select a card or authorize any eSIM operation.
            var result = await _service.RunEsimAsync(new Esim.EsimRequest { Operation = "discover" }, null, _lifetime.Token);
            var latest = await _service.GetDeviceSnapshotAsync(_lifetime.Token);
            if (!CurrentSsh || latest.SessionId != active.SessionId || _snapshot?.SessionId != active.SessionId ||
                latest.Serial != active.Serial || latest.IpAddress != active.IpAddress ||
                !latest.IsConnected || latest.ConnectionMode != "SSH" || !result.Ok)
                throw new InvalidOperationException();
            SetCardRead(CardReadiness.FromDiscovery(result));
            SetStatus(SetupText("Проверка карт завершена.", "Card check complete."));
        }
        catch (Exception)
        {
            if (_snapshot?.SessionId == active.SessionId) SetCardRead(CardReadiness.Failure());
            _capabilityMessage = SetupText("Чтение карт не завершено. Проверьте подключение и повторите попытку.", "Card read incomplete. Check your connection and retry.");
            SetStatus(_capabilityMessage, true);
            await ReloadFailedOperationSnapshotAsync(true);
        }
        finally { SetBusy(false); RenderPage(); }
    }

    private void ResetCapabilities()
    {
        _capabilityCheck?.Cancel();
        _capabilities = null;
        _capabilityFilter = "all";
        _capabilityMessage = "";
    }

    private async Task CheckCapabilitiesAsync()
    {
        if (!CanCheckCapabilities) return;
        var session = _snapshot!.SessionId;
        ResetCapabilities();
        using var check = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        _capabilityCheck = check;
        SetBusy(true);
        RenderPage();
        SetStatus(Localization.IsEnglish ? "Checking modem capabilities…" : "Проверяю возможности модема…");
        try
        {
            var progress = new Progress<ResearchProgress>(item =>
            {
                if (ReferenceEquals(check, _capabilityCheck) && !check.IsCancellationRequested)
                    SetStatus($"{item.Completed}/{item.Total} · {item.Title.Text(Localization.IsEnglish)}");
            });
            var value = await _service.CheckCapabilitiesAsync(progress, check.Token);
            check.Token.ThrowIfCancellationRequested();
            var latest = await _service.GetDeviceSnapshotAsync(check.Token);
            if (!CurrentSsh || latest.SessionId != session || latest.Serial != _snapshot?.Serial ||
                latest.IpAddress != _snapshot?.IpAddress || !latest.IsConnected || latest.ConnectionMode != "SSH")
                throw new InvalidOperationException("Настройки подключения изменились; начните сбор заново.");
            _capabilities = value;
            SetStatus(Localization.IsEnglish ? "Modem capability check complete." : "Возможности модема проверены.");
        }
        catch (OperationCanceledException)
        {
            _capabilityMessage = Localization.IsEnglish ? "Check cancelled." : "Проверка отменена.";
            SetStatus(_capabilityMessage);
        }
        catch (Exception error)
        {
            await ReloadFailedOperationSnapshotAsync(true);
            _capabilityMessage = Localization.Translate(error.Message);
            SetStatus(_capabilityMessage, true);
        }
        finally
        {
            _capabilityCheck = null;
            SetBusy(false);
            if (!_lifetime.IsCancellationRequested) RenderPage();
        }
    }

    private static string CapabilityLabel(string state) => state switch
    {
        "prerequisites_met" => Localization.IsEnglish ? "Prerequisites met" : "Условия выполнены",
        "blocked" => Localization.IsEnglish ? "Requirements unmet" : "Есть ограничения",
        "needs_check" => SetupText("Нужна проверка", "Check separately"),
        "unknown" => Localization.IsEnglish ? "Insufficient data" : "Мало данных",
        _ => Localization.IsEnglish ? "All" : "Все"
    };

    private void BuildCapabilities()
    {
        var english = Localization.IsEnglish;
        var result = CurrentSsh && _capabilities != null ? CardReadiness.Present(_capabilities, CurrentCardRead) : null;
        string description = !CurrentSsh
            ? (english ? "Connect over SSH. Unknown firmware can also be checked." : "Подключитесь по SSH. Проверка доступна и для неизвестной прошивки.")
            : result is null
                ? (english ? "This may take a few minutes. The check reads over SSH without installing an agent or changing settings." : "Проверка займёт несколько минут. Программа прочитает сведения по SSH без установки агента и изменения настроек.")
                : (english ? "Results describe the last check. Each operation verifies its own requirements again before making changes." : "Результаты относятся к моменту проверки. Перед изменениями программа заново проверит требования выбранной операции.");
        AddCard(english ? "Modem capabilities" : "Возможности модема", description, panel =>
        {
            if (_capabilityCheck is { } check)
            {
                var cancel = new Button { Name = "CancelCapabilityCheck", Content = english ? "Cancel" : "Отменить" };
                cancel.Click += (_, _) => { if (ReferenceEquals(check, _capabilityCheck)) check.Cancel(); };
                panel.Children.Add(cancel);
            }
            else if (!CurrentSsh)
                panel.Children.Add(ActionButton(english ? "Connection settings" : "К подключению", () => NavigateAsync(0, 0), true));
            else
            {
                _capabilityButton = ActionButton(english ? "Check capabilities" : "Проверить возможности", CheckCapabilitiesAsync, true);
                _capabilityButton.Name = "CheckCapabilities";
                _capabilityButton.IsEnabled = CanCheckCapabilities;
                panel.Children.Add(_capabilityButton);
                if (_terminalOpening || _terminal?.IsConnected == true)
                    panel.Children.Add(Muted(english ? "Close the terminal to start the check." : "Закройте терминал, чтобы начать проверку."));
            }
            if (_capabilityMessage.Length > 0) panel.Children.Add(Muted(_capabilityMessage));
            if (result is null) return;
            panel.Children.Add(ValueLine(english ? "Firmware profile" : "Профиль прошивки", result.Profile?.ToUpperInvariant() ?? (english ? "Unknown" : "Не определён")));
            panel.Children.Add(ValueLine(english ? "Last check" : "Время проверки", result.CheckedAt.ToLocalTime().ToString("g")));
            if (!result.BindingComplete)
                panel.Children.Add(Muted(english ? "Device or boot identity is incomplete. Results are limited." : "Не удалось подтвердить устройство или сеанс загрузки. Выводы ограничены."));
            else if (result.Partial)
                panel.Children.Add(Muted(english ? "Some checks did not finish. Expand a row for details." : "Часть проверок не завершилась. Разверните строку, чтобы увидеть причину."));
            if (_capabilities is { BindingComplete: true } && _capabilities.Features.Any(CardReadiness.Applies))
            {
                var sim = ActionButton(SetupText("Проверить SIM и eSIM", "Check SIM and eSIM"), CheckCardCapabilitiesAsync, CurrentCardRead == null);
                sim.Name = "CheckCapabilityCards";
                sim.IsEnabled = CanReadCapabilityCards;
                panel.Children.Add(sim);
                if (CurrentCardRead is { } cards)
                    panel.Children.Add(ValueLine(SetupText("Карты проверены", "Cards checked"), cards.CheckedAt.ToLocalTime().ToString("T")));
                panel.Children.Add(Muted(SetupText("Отдельная проверка временно запускает агент на модеме и читает обе карты. Активная SIM и профили не меняются.", "This separate check runs a temporary agent on the modem and reads both cards. The active SIM and profiles stay unchanged.")));
            }
            var filters = new WrapPanel();
            foreach (var filter in new[] { "all", "prerequisites_met", "blocked", "needs_check", "unknown" })
            {
                var count = result.Features.Count(f => filter == "all" || f.State == filter);
                var button = ActionButton($"{CapabilityLabel(filter)} · {count}", () =>
                {
                    _capabilityFilter = filter;
                    RenderPage();
                    return Task.CompletedTask;
                }, filter == _capabilityFilter);
                button.Name = "Capabilities_" + filter;
                filters.Children.Add(button);
            }
            panel.Children.Add(filters);
        });
        if (result is null) return;
        var items = result.Features.Where(f => _capabilityFilter == "all" || _capabilityFilter == f.State).ToList();
        if (items.Count == 0) _body.Children.Add(Muted(english ? "No results for this filter." : "Нет результатов для этого фильтра."));
        foreach (var item in items)
        {
            var header = new StackPanel { Spacing = 5, Margin = new Thickness(10, 8) };
            header.Children.Add(new TextBlock { Text = item.Title.Text(english), FontWeight = FontWeight.SemiBold, TextWrapping = TextWrapping.Wrap, Foreground = Foreground });
            header.Children.Add(new TextBlock { Text = CapabilityLabel(item.State), FontSize = 12,
                Foreground = item.State switch { "prerequisites_met" => Brushes.Aquamarine, "blocked" => Warn, _ => Secondary } });
            if (item.Id is "physical-euicc" or "native-esim" && item.Reasons.Length > 0)
                header.Children.Add(Muted(item.Reasons[0].Text(english)));
            var content = new StackPanel { Spacing = 9, Margin = new Thickness(12) };
            foreach (var reason in item.Reasons) content.Children.Add(Muted("• " + reason.Text(english)));
            content.Children.Add(Muted(item.Limitations.Text(english)));
            var target = FeatureTarget(item.Id);
            content.Children.Add(ActionButton(english ? "Open section" : "Открыть раздел", () => NavigateAsync(target.Page, target.Section), false));
            _body.Children.Add(new Expander { Name = "Capability_" + item.Id, Header = header, Content = content,
                Background = Surface, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch });
        }
        _body.Children.Add(ActionButton(english ? "Open diagnostics" : "Открыть диагностику", () => NavigateAsync(0, 1), false));
    }

    internal static (int Page, int Section) FeatureTarget(string id)
    {
        if (!HardwareCatalog.Destinations.TryGetValue(id, out var route)) return (0, 1);
        return route switch
        {
            Destination.Connection => (0, 0), Destination.Agent => (0, 2), Destination.Localization => (0, 3),
            Destination.Display => (1, 0), Destination.Imei => (2, 0), Destination.Ttl => (3, 0),
            Destination.Vpn => (4, 0), Destination.Catalog => (5, 1), Destination.Accounts => (6, 0),
            Destination.Backups => (6, 1), Destination.Esim => (8, 0),
            _ => (0, 1)
        };
    }

    private async Task NavigateAsync(int page, int section)
    {
        if (_page != page || _sections[page] != section) _terminalAutoAttempted = false;
        _page = page;
        _sections[page] = section;
        RenderSidebar();
        RenderPage();
        await LoadPageDataAsync();
    }
}
