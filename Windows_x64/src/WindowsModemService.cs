using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using ZteImeiStudio.Transport;
using ZteImeiStudio.Windows.Core;
using ZteImeiStudio.Windows.Features;
using ZteImeiStudio.Windows.Diagnostics;

namespace ZteImeiStudio.Windows;

/// <summary>Local application state. Device writes are delegated to verified feature managers.</summary>
public sealed partial class WindowsModemService : IModemService
{
    private readonly string _storage;
    private readonly string _resources;
    private readonly SemaphoreSlim _operation = new(1,1);
    private readonly List<LogEntry> _logs = [];
    private readonly DiagnosticPrivacy _diagnosticPrivacy = new();
    private bool _diagnosticJournalWriteFailed;
    private IReadOnlyDictionary<string,string>? _operationValues;
    // Keep hardware evidence local. Only a single-use ticket reaches the wizard.
    private sealed record SetupCheck(string Host, Guid Ticket, Core.DeviceIdentity? Usb);
    private SetupCheck? _setupCheck;
    private readonly AdbTransport _adb = new();
    private readonly Func<Research.IResearchTransportFactory>? _researchFactory;
    private SshTransport? _ssh;
    private IRemoteShell? _sshRead;
    private SshReadProof? _connectionProof;
    internal Func<IRemoteShell>? SshFactory { get; init; }
    private DeviceFeatureService? _features;
    private ImeiEngine? _imei;
    private DeviceSnapshot _snapshot = new(false,"Нет подключения");
    private string _host = "192.168.0.1";
    private int _port = 2222;
    private bool _skipFirmwareCheck;
    private string _keyPath;
    private string _knownHostsPath;
    private string KeyPath => _keyPath;
    private string KnownHostsPath => _knownHostsPath;

    public WindowsModemService() : this(
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ZTE IMEI Studio"),
        Path.Combine(AppContext.BaseDirectory, "Resources")) { }

    internal WindowsModemService(string storage, string resources, Func<Research.IResearchTransportFactory>? researchFactory = null)
    {
        _storage = Path.GetFullPath(storage);
        _resources = Path.GetFullPath(resources);
        _researchFactory = researchFactory;
        _keyPath = Path.Combine(_storage,"SSH","id_ed25519");
        _knownHostsPath = Path.Combine(_storage,"SSH","known_hosts");
        Directory.CreateDirectory(_storage);
        var settings = Path.Combine(_storage,"connection.json");
        if (File.Exists(settings))
        {
            try
            {
                using var doc = JsonDocument.Parse(File.ReadAllBytes(settings));
                var root = doc.RootElement;
                var host = root.GetProperty("host").GetString();
                if (System.Net.IPAddress.TryParse(host,out var address) && address.AddressFamily == AddressFamily.InterNetwork) _host = host!;
                if (root.TryGetProperty("port",out var value) && value.TryGetInt32(out var port) && port is >= 1 and <= 65535) _port = port;
                if (root.TryGetProperty("key_path",out var key) && key.GetString() is { } kp && Path.IsPathFullyQualified(kp)) _keyPath = kp;
                if (root.TryGetProperty("known_hosts_path",out var hosts) && hosts.GetString() is { } hp && Path.IsPathFullyQualified(hp)) _knownHostsPath = hp;
            }
            catch { /* invalid saved settings do not grant a connection */ }
        }
    }
    private void Log(string level,string message)
    {
        lock (_logs)
        {
            var entry = new LogEntry(DateTimeOffset.Now,level,_diagnosticPrivacy.Clean(message));
            _logs.Add(entry);
            if (_logs.Count > 2000) _logs.RemoveRange(0,_logs.Count-2000);
            PersistDiagnosticActivity(new(entry.Timestamp, entry.Level, entry.Message));
        }
    }
    private void PersistDiagnosticActivity(DiagnosticActivity entry)
    {
        try { DiagnosticsExporter.Append(_storage, entry, _diagnosticPrivacy); }
        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or ArgumentException or System.Security.SecurityException)
        { _diagnosticJournalWriteFailed = true; }
    }
    private void TraceDiagnosticOperation(ModemOperation operation, string outcome, long? duration = null)
    {
        lock (_logs) PersistDiagnosticActivity(new(DateTimeOffset.Now,
            outcome == "failed" ? "error" : "info", operation + ": " + outcome,
            "operation", operation.ToString(), outcome, duration));
    }
    public ConnectionSettingsSnapshot GetConnectionSettings() => new(_host, _port, "root", _keyPath, _knownHostsPath);
    public Task<DeviceSnapshot> GetDeviceSnapshotAsync(CancellationToken cancellationToken = default) => Task.FromResult(_snapshot with { AdbActivationPending = File.Exists(Path.Combine(_storage, "adb-access-pending.json")) || File.Exists(Path.Combine(_storage, AdbToggleTransaction.PendingName)), PreparationPending = File.Exists(Path.Combine(_storage, "setup-pending.json")) || File.Exists(Path.Combine(_storage, OnboardingEngine.ReplacementPendingName)) || File.Exists(Path.Combine(_storage, OnboardingEngine.CleanupPendingName)), ComponentCleanupPending = OnboardingEngine.HasComponentCleanupPending(_storage), CleanSetupPending = OnboardingEngine.HasCleanupIntent(_storage) });
    public Task<IReadOnlyList<LogEntry>> GetLogsAsync(CancellationToken cancellationToken = default)
    {
        lock (_logs) return Task.FromResult<IReadOnlyList<LogEntry>>(_logs.ToArray());
    }
    public Task<IReadOnlyList<BackupInfo>> ListBackupsAsync(CancellationToken cancellationToken = default)
    {
        var list = new List<BackupInfo>();
        var directory = Path.Combine(_storage,"Backups","IMEI");
        if (Directory.Exists(directory)) foreach (var path in Directory.EnumerateDirectories(directory))
        {
            try
            {
                var manifest = JsonSerializer.Deserialize<ImeiBackupManifest>(File.ReadAllText(Path.Combine(path,"manifest.json")));
                if (manifest is not null && ((manifest.Schema == 1 && manifest.Imeis.Length == 2) || (manifest.Schema == 2 && manifest.Imeis.Length == 1)) && Guid.TryParse(manifest.Id,out _))
                    list.Add(new BackupInfo(manifest.Id, "IMEI " + string.Join(" / ",manifest.Imeis), "IMEI",manifest.Created,path,
                        new DirectoryInfo(path).EnumerateFiles().Sum(file => file.Length)));
            }
            catch { /* damaged backup never appears selectable */ }
        }
        foreach (var item in DeviceBackupManager.List(_storage))
            list.Add(new BackupInfo(item.Manifest.Id,DeviceBackupManager.Title(item.Manifest.Kind), "Устройство",
                item.Manifest.CreatedAt,item.Path,item.Bytes));
        foreach (var item in SystemBackupManager.List(_storage))
            list.Add(new BackupInfo(item.Id, "Образ системы · " + item.Capture,
                "Система", item.Created, item.Path, item.Bytes));
        return Task.FromResult<IReadOnlyList<BackupInfo>>(list.OrderByDescending(x => x.CreatedAt).ToArray());
    }
    public async Task<IReadOnlyList<ModemAppInfo>> ListApplicationsAsync(CancellationToken cancellationToken = default)
    {
        if (!await _operation.WaitAsync(0, cancellationToken)) throw new InvalidOperationException("Другая операция уже выполняется.");
        try
        {
            await VerifySelectedSshAsync(cancellationToken);
            return await ListApplicationsCoreAsync(cancellationToken);
        }
        finally { _operation.Release(); }
    }

    private static LauncherPages ParseLauncherPages(string value)
    {
        var pages = new LauncherPages(value.Length == 0 ? [] : value.Split(','));
        _ = pages.Encode();
        return pages;
    }

    private static string Param(IReadOnlyDictionary<string,string>? values,string name,string fallback="")
        => values?.TryGetValue(name,out var value) == true ? value.Trim() : fallback;
    private void RequireSsh(bool allowAdbPending = false)
    {
        if (!allowAdbPending && (File.Exists(Path.Combine(_storage, AdbToggleTransaction.PendingName)) || Directory.Exists(Path.Combine(_storage, AdbToggleTransaction.PendingName))))
            throw new InvalidOperationException(AdbToggleTransaction.Unknown);
        if (_ssh is null || _features is null || _imei is null) throw new InvalidOperationException("Для этого действия сначала подключитесь к модему по SSH.");
    }
    internal static bool CanRunWithoutConnection(ModemOperation operation) => operation is
        ModemOperation.VerifyDeviceBackup or ModemOperation.VerifySystemBackup or ModemOperation.ExportDiagnostics;

    internal static bool UsesSavedSsh(ModemOperation operation) => !CanRunWithoutConnection(operation) && operation is not (
        ModemOperation.DiscoverConnections or ModemOperation.Connect or ModemOperation.PrepareSsh or
        ModemOperation.EnableDiagnosticAdb or ModemOperation.VerifyBackupKey or ModemOperation.CancelComponentCleanup);

    internal static bool IsInspection(ModemOperation operation) => operation is
        ModemOperation.RefreshDevice or ModemOperation.RefreshMemory or ModemOperation.RefreshAgent or ModemOperation.RefreshLocalization or
        ModemOperation.RefreshLauncher or ModemOperation.ReadImei or ModemOperation.RefreshTtl or
        ModemOperation.RefreshVpn or ModemOperation.RefreshVpnWifi or ModemOperation.LoadVpnIkev2 or
        ModemOperation.RefreshApplications or ModemOperation.RefreshOpkg or ModemOperation.LoadOpkgFeeds or
        ModemOperation.RefreshAccess or ModemOperation.CollectFirmwareAdaptation or
        ModemOperation.RefreshDiagnostics or ModemOperation.RefreshAdbState;

    private void DisconnectSsh(string reason)
    {
        _ssh = null;
        _sshRead = null;
        _connectionProof = null;
        _imei = null;
        _features = null;
        _opkgFeedsGeneration = null;
        _snapshot = new DeviceSnapshot(false, reason, IpAddress: _host);
    }

    private async Task<SshReadProof> VerifySessionAsync(IRemoteShell shell, SshReadProof expected, CancellationToken ct)
    {
        var current = await SshReadProof.ReadSessionAsync(shell, ct);
        try { expected.Verify(current); }
        catch (InvalidDataException error)
        {
            DisconnectSsh(error.Message);
            throw;
        }
        return current;
    }

    private async Task VerifySelectedSshAsync(CancellationToken ct)
    {
        if (_connectionProof is { } selected && (_sshRead ?? _ssh) is { } shell)
            await VerifySessionAsync(shell, selected, ct);
    }

    private async Task CheckDeviceOperationAsync(ModemOperation operation, CancellationToken cancellationToken)
    {
        if ((File.Exists(Path.Combine(_storage,OnboardingEngine.ReplacementPendingName)) || Directory.Exists(Path.Combine(_storage,OnboardingEngine.ReplacementPendingName))) &&
            !IsInspection(operation) && operation is not (ModemOperation.PrepareSsh or ModemOperation.InstallAgent or
                ModemOperation.Connect or ModemOperation.DiscoverConnections or ModemOperation.VerifyBackupKey))
            throw new InvalidOperationException("Сначала продолжите подготовку модема или установку агента.");
        // Bind the new operation to the session selected in the UI before any
        // manager runs, including reconciliation of a pending ADB operation.
        if (UsesSavedSsh(operation) && operation != ModemOperation.CollectFirmwareAdaptation)
        {
            if (_snapshot.IsRoot == false && !IsInspection(operation))
                throw new InvalidOperationException("Для изменения настроек нужны права root.");
            if (operation is not (ModemOperation.RefreshDevice or ModemOperation.RefreshMemory)) await VerifySelectedSshAsync(cancellationToken);
        }
        if (HasAdbTogglePending && operation is not
            (ModemOperation.RefreshAdbState or ModemOperation.Connect or ModemOperation.DiscoverConnections or ModemOperation.CollectFirmwareAdaptation or ModemOperation.VerifyBackupKey))
        {
            await ReconcileAdbPendingAsync(cancellationToken);
            if (HasAdbTogglePending) throw new InvalidOperationException(AdbToggleTransaction.Unknown);
        }
    }

    public async Task<OperationResult> RunAsync(OperationRequest request,CancellationToken cancellationToken = default)
    {
        if (!await _operation.WaitAsync(0,cancellationToken)) return new OperationResult(false,"Другая операция уже выполняется.");
        var diagnosticStarted = System.Diagnostics.Stopwatch.StartNew();
        var diagnosticOutcome = "failed";
        try
        {
            _diagnosticPrivacy.RememberParameters(request.Parameters);
            TraceDiagnosticOperation(request.Operation, "started");
            _operationValues = null;
            if (request.Operation != ModemOperation.PrepareSsh) _setupCheck = null;
            var p = request.Parameters;
            if (!CanRunWithoutConnection(request.Operation))
            {
                UpdateFirmwarePolicy(p);
                await CheckDeviceOperationAsync(request.Operation, cancellationToken);
            }
            string result;
            switch (request.Operation)
            {
                case ModemOperation.VerifyDeviceBackup:
                {
                    var manifest = await DeviceBackupManager.VerifyStoredAsync(_storage,Param(p,"id"),cancellationToken);
                    result = "Бэкап проверен: " + manifest.Files.Length + " файлов, " +
                        manifest.Files.Sum(x => x.Bytes).ToString("N0") + " байт.";
                    break;
                }
                case ModemOperation.VerifySystemBackup:
                {
                    var manifest = await SystemBackupManager.VerifyStoredAsync(_storage, Param(p, "id"), cancellationToken);
                    result = "Образ системы проверен: " + manifest.Files.Length + " областей eMMC, " +
                        manifest.Files.Sum(x => x.Bytes).ToString("N0") + " байт; " + manifest.Capture + ".";
                    break;
                }
                case ModemOperation.ExportDiagnostics:
                    result = await ExportLocalDiagnosticsAsync(Param(p, "local_only") == "true", cancellationToken); break;
                case ModemOperation.DiscoverConnections: result = await DiscoverAsync(p,cancellationToken); break;
                case ModemOperation.Connect:
                    result = Param(p, "detect_setup") == "true"
                        ? await DiscoverAsync(p, cancellationToken, forSetup: true)
                        : await ConnectAsync(p, cancellationToken);
                    break;
                case ModemOperation.VerifyBackupKey: result = await VerifyBackupKeyAsync(p,cancellationToken); break;
                case ModemOperation.CollectFirmwareAdaptation:
                {
                    var capture = await CollectFirmwareAdaptationAsync(p, cancellationToken);
                    var message = (capture.Complete ? "Данные для адаптации прошивки проверены: " : "Сбор для адаптации прошивки неполный; сведения о файлах и проверках указаны в manifest.json: ") + capture.Path;
                    diagnosticOutcome = capture.Complete ? "completed" : "failed";
                    Log(capture.Complete ? "ok" : "warning", "CollectFirmwareAdaptation: " + (capture.Complete ? "complete" : "incomplete"));
                    return new OperationResult(capture.Complete, message, Values: new Dictionary<string,string> { ["capture_outcome"] = capture.Complete ? "complete" : "incomplete", ["capture_path"] = capture.Path });
                }
                case ModemOperation.PrepareSsh: result = await PrepareSshAsync(p,cancellationToken); break;
                case ModemOperation.CancelComponentCleanup:
                {
                    var host = Param(p,"host",_host);
                    var cancelled = await new OnboardingEngine(host,_storage,_resources,_adb).CancelComponentCleanupAsync(cancellationToken);
                    AdoptCancelledCleanupConnection(host, cancelled);
                    result = "Очистка отменена до удаления. Агент, SSH и резервные копии сохранены.";
                    break;
                }
                case ModemOperation.EnableDiagnosticAdb: result = await EnableDiagnosticAdbAsync(p,cancellationToken); break;
                case ModemOperation.RefreshAdbState: result = await RefreshAdbStateAsync(cancellationToken); break;
                case ModemOperation.SetAdbEnabled: result = await SetAdbEnabledAsync(p,cancellationToken); break;
                case ModemOperation.RefreshDevice: result = await RefreshDeviceAsync(cancellationToken); break;
                case ModemOperation.RefreshMemory: result = await RefreshMemoryAsync(cancellationToken); break;
                case ModemOperation.ReadImei:
                    RequireSsh();
                    var state = await _imei!.ReadImeiAsync(cancellationToken);
                    _snapshot = _snapshot with { ImeiRecordCount = state.Secondary is null ? 1 : 2, Imei = state.Secondary is null ? state.Primary + " / IMEI 2: NV не активна" : state.Primary + " / " + state.Secondary, Serial = state.Identity.Cid };
                    result = state.Detail;
                    break;
                case ModemOperation.CreateImeiBackup:
                    RequireSsh(); result = "Проверенный бэкап IMEI: " + await _imei!.CreateBackupAsync(cancellationToken); break;
                case ModemOperation.RefreshLauncher:
                    RequireSsh(); var launcher = await _features!.GetLauncherStatusAsync(cancellationToken);
                    _snapshot = _snapshot with { Launcher = launcher.State,
                        LauncherStyle = launcher.Layout?.Style,
                        LauncherMetrics = launcher.Layout is null ? null : string.Join(',', launcher.Layout.Metrics.Where(x => x.Enabled).Select(x => x.Id)),
                        LauncherMetricOrder = launcher.Layout is null ? null : string.Join(',', launcher.Layout.Metrics.Select(x => x.Id)),
                        LauncherPages = launcher.Pages is null ? null : string.Join(',', launcher.Pages.Order) };
                    result = launcher.Detail ?? launcher.State; break;
                case ModemOperation.InstallLauncher:
                case ModemOperation.InstallEsimLauncher:
                    RequireSsh(); launcher = request.Operation == ModemOperation.InstallEsimLauncher
                        ? await _features!.InstallEsimLauncherAsync(cancellationToken)
                        : p?.ContainsKey("pages") == true
                            ? await _features!.InstallLauncherPagesAsync(ParseLauncherPages(p["pages"]), cancellationToken)
                            : await _features!.InstallLauncherAsync(cancellationToken);
                    _snapshot = _snapshot with { Launcher = launcher.State,
                        LauncherStyle = launcher.Layout?.Style,
                        LauncherMetrics = launcher.Layout is null ? null : string.Join(',', launcher.Layout.Metrics.Where(x => x.Enabled).Select(x => x.Id)),
                        LauncherMetricOrder = launcher.Layout is null ? null : string.Join(',', launcher.Layout.Metrics.Select(x => x.Id)),
                        LauncherPages = launcher.Pages is null ? null : string.Join(',', launcher.Pages.Order) };
                    _operationValues = new Dictionary<string,string> {
                        ["launcher_ready"] = launcher.State == "ready" && launcher.Running ? "true" : "false"
                    };
                    result = launcher.Detail ?? (request.Operation == ModemOperation.InstallEsimLauncher ? "Страница eSIM установлена на экран модема. Профили не изменены." : launcher.State); break;
                case ModemOperation.ApplyLauncherPages:
                    RequireSsh();
                    if (p?.ContainsKey("pages") != true) throw new InvalidDataException("Выбор страниц не передан.");
                    launcher = await _features!.ApplyLauncherPagesAsync(ParseLauncherPages(p["pages"]), cancellationToken);
                    _snapshot = _snapshot with { Launcher = launcher.State, LauncherPages = string.Join(',', launcher.Pages!.Order) };
                    result = "Выбор и порядок страниц сохранены. Перезапуск экрана не требуется."; break;
                case ModemOperation.ApplyLauncherLayout:
                    RequireSsh();
                    var style = Param(p,"style","list").ToLowerInvariant() switch
                    {
                        "плитки" or "tiles" => "tiles",
                        "список" or "list" => "list",
                        _ => throw new InvalidDataException("Неизвестный стиль экрана модема."),
                    };
                    var metricIds = LauncherLayout.MetricIds;
                    var order = Param(p,"metric_order",_snapshot.LauncherMetricOrder ?? string.Join(',',metricIds))
                        .Split(',',StringSplitOptions.TrimEntries|StringSplitOptions.RemoveEmptyEntries);
                    if (order.Length != metricIds.Length ||
                        !order.ToHashSet(StringComparer.Ordinal).SetEquals(metricIds) ||
                        order.Distinct(StringComparer.Ordinal).Count() != metricIds.Length)
                        throw new InvalidDataException("Порядок показателей должен содержать все 12 пунктов ровно один раз.");
                    var selected = Param(p,"metrics","cpu,signal,network,carriers,cpu_temp,modem_temp")
                        .Split(',',StringSplitOptions.TrimEntries|StringSplitOptions.RemoveEmptyEntries);
                    var enabled = selected.ToHashSet(StringComparer.Ordinal);
                    if (selected.Length != enabled.Count || enabled.Count is < 1 or > 12 ||
                        !enabled.IsSubsetOf(metricIds))
                        throw new InvalidDataException("Выберите от 1 до 12 известных показателей без повторов.");
                    var layout = new LauncherLayout(style,
                        order.Select(id => new LauncherMetric(id,enabled.Contains(id))).ToArray());
                    launcher = await _features!.ApplyLauncherLayoutAsync(layout,cancellationToken);
                    _snapshot = _snapshot with { Launcher = launcher.State, LauncherStyle = style,
                        LauncherMetrics = string.Join(',', layout.Metrics.Where(x => x.Enabled).Select(x => x.Id)),
                        LauncherMetricOrder = string.Join(',', layout.Metrics.Select(x => x.Id)) };
                    result = launcher.Detail ?? launcher.State; break;
                case ModemOperation.RefreshTtl:
                    RequireSsh(); var ttl = await _features!.GetTtlStatusAsync(cancellationToken);
                    _snapshot = _snapshot with { Ttl = ttl.State }; result = ttl.Detail ?? ttl.State; break;
                case ModemOperation.ApplyTtl:
                    RequireSsh();
                    int? outbound = int.TryParse(Param(p,"outbound_ttl"),out var o) ? o : null;
                    int? inbound = int.TryParse(Param(p,"incoming_delta"),out var i) ? i : null;
                    ttl = await _features!.SetTtlAsync(outbound,inbound,cancellationToken);
                    _snapshot = _snapshot with { Ttl = ttl.State }; result = ttl.Detail ?? ttl.State; break;
                case ModemOperation.RefreshVpn:
                    RequireSsh(); var vpn = await _features!.GetVpnStatusAsync(cancellationToken);
                    _snapshot = _snapshot with { Vpn = VpnSummary(vpn), VpnPage = VpnPage(vpn),
                        VpnSsid = vpn.Ssid, VpnPasswordMode = vpn.PasswordMode?.ToString().ToLowerInvariant() };
                    result = _snapshot.Vpn!; break;
                case ModemOperation.ImportVpnProfile:
                case ModemOperation.SaveVpnIkev2:
                case ModemOperation.ImportVpnConfig:
                case ModemOperation.ImportVpnSubscription:
                case ModemOperation.UpdateVpnSubscription:
                case ModemOperation.DeleteVpnSubscription:
                case ModemOperation.ActivateVpnProfile:
                case ModemOperation.RenameVpnProfile:
                case ModemOperation.DeleteVpnProfile:
                case ModemOperation.DeleteVpnProfiles:
                case ModemOperation.SetVpnEnabled:
                case ModemOperation.SetPresetLauncherVisible:
                    RequireSsh();
                    vpn = request.Operation switch
                    {
                        ModemOperation.ImportVpnProfile => await _features!.ImportVpnProfileAsync(Param(p,"vpn_secret_uri"), p?.GetValueOrDefault("vpn_profile_name"), cancellationToken),
                        ModemOperation.SaveVpnIkev2 => await _features!.SaveVpnIkev2Async(string.IsNullOrEmpty(Param(p,"vpn_ikev2_id")) ? null : Param(p,"vpn_ikev2_id"), Param(p,"vpn_ikev2_name"), new(Param(p,"vpn_ikev2_server"), Param(p,"vpn_ikev2_server_id"), Param(p,"vpn_ikev2_username"), Param(p,"vpn_ikev2_password"), Param(p,"vpn_ikev2_ca"), Param(p,"vpn_ikev2_dns")), cancellationToken),
                        ModemOperation.ImportVpnConfig => await _features!.ImportVpnConfigAsync(Param(p,"vpn_secret_uri"), p?.GetValueOrDefault("vpn_profile_name"), cancellationToken),
                        ModemOperation.ImportVpnSubscription => await _features!.ImportVpnSubscriptionAsync(Param(p,"vpn_subscription_url"), p?.GetValueOrDefault("vpn_subscription_name"), cancellationToken),
                        ModemOperation.UpdateVpnSubscription => await _features!.UpdateVpnSubscriptionAsync(Param(p,"vpn_subscription_id"), cancellationToken),
                        ModemOperation.DeleteVpnSubscription => await _features!.DeleteVpnSubscriptionAsync(Param(p,"vpn_subscription_id"), cancellationToken),
                        ModemOperation.ActivateVpnProfile => await _features!.ActivateVpnProfileAsync(Param(p,"vpn_profile_id"), cancellationToken),
                        ModemOperation.RenameVpnProfile => await _features!.RenameVpnProfileAsync(Param(p,"vpn_profile_id"), Param(p,"vpn_profile_name"), cancellationToken),
                        ModemOperation.DeleteVpnProfile => await _features!.DeleteVpnProfileAsync(Param(p,"vpn_profile_id"), cancellationToken),
                        ModemOperation.DeleteVpnProfiles => await _features!.DeleteVpnProfilesAsync(Param(p,"vpn_profile_ids").Split(','), cancellationToken),
                        ModemOperation.SetPresetLauncherVisible => await _features!.SetPresetLauncherVisibleAsync(Param(p,"preset_launcher_visible") == "true", cancellationToken),
                        _ => await _features!.SetVpnEnabledAsync(Param(p,"vpn_enabled") == "true", cancellationToken),
                    };
                    _snapshot = _snapshot with { Vpn = VpnSummary(vpn), VpnPage = VpnPage(vpn),
                        VpnSsid = vpn.DesiredSsid ?? vpn.Ssid, VpnPasswordMode = vpn.PasswordMode };
                    result = request.Operation switch
                    {
                        ModemOperation.ImportVpnProfile or ModemOperation.ImportVpnConfig => "Профиль VPN импортирован",
                        ModemOperation.SaveVpnIkev2 => "Профиль IKEv2 сохранён. Выберите «Сделать активным», чтобы применить настройки.",
                        ModemOperation.ImportVpnSubscription or ModemOperation.UpdateVpnSubscription => "Подписка VPN обновлена",
                        ModemOperation.DeleteVpnSubscription => "Подписка VPN и её профили удалены",
                        ModemOperation.ActivateVpnProfile => "Активный профиль VPN изменён",
                        ModemOperation.RenameVpnProfile => "Название профиля VPN сохранено",
                        ModemOperation.DeleteVpnProfile => "Профиль VPN удалён",
                        ModemOperation.DeleteVpnProfiles => "Выбранные профили VPN удалены",
                        ModemOperation.SetPresetLauncherVisible => "Группа «VPN пресеты» на экране модема обновлена",
                        _ => vpn.Enabled ? "Wi-Fi с VPN включён" : "Wi-Fi с VPN выключен",
                    };
                    break;
                case ModemOperation.LoadVpnIkev2:
                    RequireSsh();
                    var ikev2 = await _features!.GetVpnIkev2Async(Param(p,"vpn_profile_id"), cancellationToken);
                    _operationValues = new Dictionary<string,string> { ["vpn_ikev2_id"] = ikev2.Id, ["vpn_ikev2_name"] = ikev2.Name, ["vpn_ikev2_server"] = ikev2.Configuration.Server, ["vpn_ikev2_server_id"] = ikev2.Configuration.ServerId, ["vpn_ikev2_username"] = ikev2.Configuration.Username, ["vpn_ikev2_ca"] = ikev2.Configuration.CaCertificate, ["vpn_ikev2_dns"] = ikev2.Configuration.Dns };
                    result = "Настройки IKEv2 прочитаны. Пароль сохранён на модеме.";
                    break;
                case ModemOperation.InstallVpn:
                    RequireSsh(); vpn = await _features!.InstallVpnAsync(cancellationToken);
                    _snapshot = _snapshot with { Vpn = VpnSummary(vpn), VpnPage = VpnPage(vpn),
                        VpnSsid = vpn.Ssid, VpnPasswordMode = vpn.PasswordMode?.ToString().ToLowerInvariant() };
                    result = _snapshot.Vpn!; break;
                case ModemOperation.SaveVpnWifi:
                    RequireSsh();
                    var ssid = Param(p,"ssid"); var mode = Param(p,"password_mode","main") switch { "custom" => VpnPasswordMode.Custom,"preserve" => VpnPasswordMode.Preserve,_ => VpnPasswordMode.Main };
                    var password = p?.GetValueOrDefault("custom_password");
                    if (mode == VpnPasswordMode.Custom && password != p?.GetValueOrDefault("confirm_password")) throw new InvalidDataException("Пароли Wi-Fi не совпадают.");
                    vpn = await _features!.ConfigureVpnWifiAsync(ssid,mode,password,cancellationToken);
                    _snapshot = _snapshot with { Vpn = VpnSummary(vpn), VpnPage = VpnPage(vpn),
                        VpnSsid = vpn.Ssid, VpnPasswordMode = vpn.PasswordMode?.ToString().ToLowerInvariant() };
                    result = "Настройки VPN Wi-Fi сохранены. Сеть остаётся выключенной."; break;
                case ModemOperation.RefreshVpnWifi:
                    RequireSsh(); vpn = await _features!.GetVpnStatusAsync(cancellationToken);
                    _snapshot = _snapshot with { Vpn = VpnSummary(vpn), VpnPage = VpnPage(vpn),
                        VpnSsid = vpn.Ssid, VpnPasswordMode = vpn.PasswordMode?.ToString().ToLowerInvariant() };
                    _operationValues = new Dictionary<string,string> { ["ssid"] = vpn.DesiredSsid ?? vpn.Ssid ?? "", ["password_mode"] = vpn.PasswordMode?.ToString().ToLowerInvariant() ?? "main" };
                    result = "Guest SSID: " + vpn.Ssid; break;
                case ModemOperation.RefreshApplications: result = "Приложения обновлены: " + (await ListApplicationsCoreAsync(cancellationToken)).Count; break;
                default: result = await RunExtendedAsync(request,cancellationToken); break;
            }
            Log("ok",request.Operation + ": " + result);
            diagnosticOutcome = "completed";
            return new OperationResult(true,result,Values:_operationValues);
        }
        catch (Exception error)
        {
            diagnosticOutcome = error is OperationCanceledException ? "cancelled" : "failed";
            var message = error is OperationCanceledException ? "Операция отменена. Проверьте состояние модема перед повтором." : error.Message;
            Log("error",request.Operation + ": " + message);
            return new OperationResult(false,message);
        }
        finally
        {
            try { TraceDiagnosticOperation(request.Operation, diagnosticOutcome, diagnosticStarted.ElapsedMilliseconds); }
            finally { _operation.Release(); }
        }
    }

    private async Task<string> DiscoverAsync(IReadOnlyDictionary<string,string>? parameters,CancellationToken ct, bool forSetup = false)
    {
        var host = Param(parameters,"host",_host);
        if (!System.Net.IPAddress.TryParse(host,out var address) || address.AddressFamily != AddressFamily.InterNetwork) throw new ArgumentException("Введите IPv4-адрес модема.");
        var status = new List<string>();
        var sshOpen = false;
        var sshReady = false;
        var trustRejected = false;
        var adbReady = false;
        using (var tcp = new TcpClient())
        {
            try { await tcp.ConnectAsync(host,_port,ct).AsTask().WaitAsync(TimeSpan.FromSeconds(3),ct); sshOpen = true; }
            catch { status.Add("SSH: недоступен"); }
        }
        if (forSetup)
        {
            // A responding SSH endpoint must either pass normal session verification
            // or report the access error. Never reinterpret it as a new installation.
            if (sshOpen)
            {
                if (!File.Exists(Param(parameters, "key_path", _keyPath)) ||
                    !File.Exists(Param(parameters, "known_hosts_path", _knownHostsPath)))
                    throw new InvalidOperationException(Localization.IsEnglish ? "SSH responded, but sign-in was not verified. Check the address and keys under Advanced." : "Модем отвечает по SSH, но вход не подтверждён. Проверьте адрес и ключи в разделе «Дополнительно».");
                return await ConnectAsync(parameters, ct);
            }
            ct.ThrowIfCancellationRequested();
            DisconnectSsh("Нет подключения");
            AdbUsbInventory inventory;
            try
            {
                inventory = await _adb.InspectUsbAsync(ct);
                if (inventory.SetupProblem == AdbUsbInventory.SetupIssue.Offline)
                {
                    await Task.Delay(TimeSpan.FromMilliseconds(800), ct);
                    var retry = await _adb.InspectUsbAsync(ct);
                    if (retry.ObservedDevices.Count > 1 || retry.ObservedDevices.FirstOrDefault()?.Serial == inventory.ObservedDevices[0].Serial)
                        inventory = retry;
                }
            }
            catch (Exception e) when (e is not OperationCanceledException)
            {
                throw new InvalidOperationException((Localization.IsEnglish ? "The USB ADB check failed. Check the cable and application files, then click Connect." : "Не удалось проверить USB ADB. Проверьте кабель и комплектность приложения, затем нажмите «Подключиться»."), e);
            }
            if (inventory.SetupProblem is { } problem)
                throw new InvalidOperationException(problem switch
                {
                    AdbUsbInventory.SetupIssue.Offline => (Localization.IsEnglish ? "The modem is visible over USB but ADB is offline. Wait for startup, reconnect the cable and click Connect." : "Модем виден по USB, но ADB не отвечает. Дождитесь загрузки модема, переподключите кабель и нажмите «Подключиться»."),
                    AdbUsbInventory.SetupIssue.Authorization => (Localization.IsEnglish ? "This computer is not authorized for ADB. If the modem displays a prompt, approve it and click Connect." : "Компьютер не авторизован для ADB. Если модем показывает запрос, подтвердите его и нажмите «Подключиться»."),
                    AdbUsbInventory.SetupIssue.Permissions => (Localization.IsEnglish ? "No USB access. Check device permissions and try again." : "Нет доступа к USB. Проверьте разрешение на подключение устройства и повторите попытку."),
                    AdbUsbInventory.SetupIssue.Multiple => (Localization.IsEnglish ? "Multiple USB devices detected. Leave only the intended modem connected and try again." : "Обнаружено несколько USB-устройств. Оставьте подключённым только нужный модем и повторите попытку."),
                    _ => (Localization.IsEnglish ? "A USB device was found, but ADB could not verify the modem and access rights. Connect only the intended modem and retry." : "USB-устройство найдено, но ADB не подтвердил модем и права доступа. Подключите только нужный модем и повторите проверку.")
                });

            Core.DeviceIdentity? usbProof = null;
            if (inventory.ReadyDevices.Count == 1)
            {
                try
                {
                    usbProof = await new OnboardingEngine(host, _storage, _resources, _adb)
                        .ReadAdbIdentityAsync(inventory.ReadyDevices[0].Serial, null, ct);
                    adbReady = true;
                }
                catch (Exception e) when (e is not OperationCanceledException)
                {
                    throw new InvalidOperationException((Localization.IsEnglish ? "A USB device was found, but ADB could not verify the modem and access rights. Connect only the intended modem and retry." : "USB-устройство найдено, но ADB не подтвердил модем и права доступа. Подключите только нужный модем и повторите проверку."), e);
                }
            }
            if (!adbReady)
            {
                using var web = new ModemWebClient(host);
                using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
                limit.CancelAfter(TimeSpan.FromSeconds(6));
                try { await web.ProbeAsync(limit.Token); }
                catch (Exception) when (!ct.IsCancellationRequested)
                {
                    throw new InvalidOperationException(Localization.IsEnglish ? "No response from the modem. Check the address, the modem’s main Wi-Fi and the USB cable, then click Connect again." : "Модем не отвечает. Проверьте адрес, подключение к основной сети Wi-Fi модема и USB-кабель. Затем нажмите «Подключиться» ещё раз.");
                }
            }
            ct.ThrowIfCancellationRequested();
            _setupCheck = new(host, Guid.NewGuid(), usbProof);
            _operationValues = new Dictionary<string, string> {
                ["setup_channel"] = adbReady ? "adb" : "web", ["setup_check"] = _setupCheck.Ticket.ToString("D")
            };
            return Localization.IsEnglish ? "Modem found." : "Модем найден.";
        }
        if (sshOpen)
        {
            var key = Param(parameters,"key_path",_keyPath);
            var known = Param(parameters,"known_hosts_path",_knownHostsPath);
            if (!File.Exists(key) || !File.Exists(known)) status.Add("SSH: порт доступен, требуется подготовка ключа");
            else
            {
                try
                {
                    var ssh = new SshTransport(host,_port,key,known);
                    var reply = await ssh.RunAsync("id -u",timeout:TimeSpan.FromSeconds(10),ct:ct);
                    sshReady = reply.Success && Encoding.UTF8.GetString(reply.Stdout).Trim() == "0";
                    status.Add(sshReady ? "SSH: доступен, root подтверждён" : "SSH: вход не подтверждён");
                }
                catch (SshTrustException) { trustRejected = true; status.Add("SSH: ключ сервера изменился"); }
                catch (Renci.SshNet.Common.SshAuthenticationException) { status.Add("SSH: ключ пользователя не принят"); }
                catch (Exception) { status.Add("SSH: порт доступен, вход не подтверждён"); }
            }
        }
        try
        {
            var inventory = await _adb.InspectUsbAsync(ct);
            var devices = inventory.ReadyDevices;
            if (devices.Count == 1)
            {
                var probe = await _adb.ShellAsync(devices[0].Serial,"id -u",TimeSpan.FromSeconds(10),ct);
                adbReady = probe.Success && Encoding.UTF8.GetString(probe.Stdout).Trim() == "0";
                status.Add(adbReady ? "ADB: доступен, root подтверждён" : "ADB: доступен, root не подтверждён");
            }
            else status.Add(devices.Count == 0 ? "ADB: " + inventory.UnavailableReason : "ADB: несколько USB-устройств");
        }
        catch (Exception e) { status.Add("ADB: " + e.Message); }
        _operationValues = new Dictionary<string,string> {
            ["ssh_rejected"] = trustRejected ? "true" : "false",
            ["ssh_ready"] = sshReady ? "true" : "false", ["adb_ready"] = adbReady ? "true" : "false"
        };
        return string.Join(" · ",status);
    }

    private void UpdateFirmwarePolicy(IReadOnlyDictionary<string,string>? values)
    {
        // Ignore legacy override requests. Component contracts decide eligibility.
        _skipFirmwareCheck = false;
    }

    private async Task<string> ConnectAsync(IReadOnlyDictionary<string,string>? values,CancellationToken ct)
    {
        DisconnectSsh("SSH не подключён; проверьте доступ или выполните предварительную подготовку.");
        var host = Param(values,"host",_host);
        if (!System.Net.IPAddress.TryParse(host,out var address) || address.AddressFamily != AddressFamily.InterNetwork ||
            address.ToString() != host) throw new ArgumentException("Введите IPv4-адрес модема.");
        _host = host;
        if (!string.IsNullOrWhiteSpace(Param(values,"key_path"))) _keyPath = Param(values,"key_path");
        if (!string.IsNullOrWhiteSpace(Param(values,"known_hosts_path"))) _knownHostsPath = Param(values,"known_hosts_path");
        UpdateFirmwarePolicy(values);
        _snapshot = _snapshot with { IpAddress = host };
        var transport = new SshTransport(host,_port,KeyPath,KnownHostsPath);
        IRemoteShell ssh = SshFactory?.Invoke() ?? transport;
        var imei = new ImeiEngine(ssh,_storage,_resources,_skipFirmwareCheck);
        var identity = await SshReadProof.ReadSessionAsync(ssh,ct);
        identity.Verify(await SshReadProof.ReadSessionAsync(ssh,ct));
        _ssh = transport; _sshRead = ssh; _imei = imei; _features = new DeviceFeatureService(ssh,_resources,_storage,_skipFirmwareCheck);
        var settings = Path.Combine(_storage, "connection.json");
        var temporary = settings + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            await ReconcileAdbPendingAsync(ct);
            await File.WriteAllTextAsync(temporary, JsonSerializer.Serialize(new { host, port = _port, key_path = _keyPath, known_hosts_path = _knownHostsPath }), ct);
            ct.ThrowIfCancellationRequested();
            File.Move(temporary, settings, overwrite: true);
        }
        catch
        {
            DisconnectSsh("SSH не подключён; проверьте доступ или выполните предварительную подготовку.");
            throw;
        }
        finally { try { File.Delete(temporary); } catch (IOException) { } catch (UnauthorizedAccessException) { } }
        _connectionProof = identity;
        bool? root = identity.Uid is null ? null : identity.Uid == "0";
        _snapshot = new DeviceSnapshot(true, root == false ? "SSH без прав root" : "Подключено по SSH · доступ подтверждён; функции проверяются отдельно",
            IpAddress:host, ConnectionMode:"SSH", Serial:identity.Cid, SessionId:Guid.NewGuid(), IsRoot:root);
        return "SSH подключён. Проверки компонентов выполняются по запросу.";
    }
    // ubus reports the OS distribution. The modem firmware is a separate
    // measurement and must not be inferred from release.description.
    internal static (string? Model, Dictionary<string,string> Details)? ParseBoard(byte[] data)
    {
        if (data.Length is 0 or > 32768) return null;
        static string? Field(JsonElement root, string key) =>
            root.ValueKind == JsonValueKind.Object && root.TryGetProperty(key, out var item) &&
            item.ValueKind == JsonValueKind.String && item.GetString()?.Trim() is { Length: > 0 and <= 256 } text &&
            !text.Any(char.IsControl) ? text : null;
        try
        {
            using var doc = JsonDocument.Parse(data, new JsonDocumentOptions { MaxDepth = 8 });
            var board = doc.RootElement;
            if (board.ValueKind != JsonValueKind.Object) return null;
            var model = Field(board, "model");
            var details = new Dictionary<string, string>();
            foreach (var (name, key) in new[] { ("Система", "system"), ("Ядро", "kernel"), ("Версия", "version") })
                if (Field(board, key) is string value) details[name] = value;
            if (board.TryGetProperty("release", out var release) &&
                (Field(release, "description") ?? Field(board, "release")) is string os) details["Версия ОС"] = os;
            return model is null && details.Count == 0 ? null : (model, details);
        }
        catch (JsonException) { return null; }
    }

    private async Task<string> RefreshDeviceAsync(CancellationToken ct)
    {
        RequireSsh();
        var shell = _sshRead ?? _ssh!;
        var proof = await VerifySessionAsync(shell, _connectionProof ?? throw new InvalidOperationException("Сначала подключитесь по SSH."), ct);
        var info = await shell.RunAsync("ubus call system board",timeout:TimeSpan.FromSeconds(20),ct:ct);
        if (!info.Success || ParseBoard(info.Stdout) is not { } board)
        {
            var basic=await shell.RunAsync("uname -s; uname -r; uname -m",timeout:TimeSpan.FromSeconds(15),ct:ct);
            if(!basic.Success||basic.Stdout.Length>4096)throw new IOException("Не удалось прочитать сведения о модеме.");
            var fields=AdbShellOutput.NormalizeText(new UTF8Encoding(false,true).GetString(basic.Stdout)).TrimEnd('\n').Split('\n');
            if(fields.Length!=3||fields.Any(x=>x.Length==0||x.Length>256||x.Any(char.IsControl)))throw new InvalidDataException("Некорректные сведения системы.");
            await VerifySessionAsync(shell, proof, ct);
            _snapshot=_snapshot with {Model=null,Firmware=null,Details=new Dictionary<string,string>{{"Система",fields[0]},{"Ядро",fields[1]},{"Архитектура",fields[2]}}};
            return "Сведения о модеме обновлены.";
        }
        await VerifySessionAsync(shell, proof, ct);
        _snapshot = _snapshot with { Model = board.Model, Firmware = null, Details = board.Details };
        return "Сведения о модеме обновлены.";
    }

    private static string VpnSummary(VpnStatus status) => status.Installed
        ? status.Enabled ? "Установлен · включён" : "Установлен · выключен"
        : "Не установлен";

    private static VpnPageSnapshot VpnPage(VpnStatus status)
    {
        var active = status.Profiles.FirstOrDefault(profile =>
            profile.Active || (status.ActiveProfile.Length > 0 && profile.Id == status.ActiveProfile))?.Name;
        return new VpnPageSnapshot(status.Installed,
            status.HelperReady,
            status.Configured, status.Enabled,
            status.CoreRunning, status.Ssid, status.Profiles.Select(profile => profile.Name).ToArray(), active,
            status.Profiles.Select(p => new VpnProfileSnapshot(p.Id, p.Name, p.Transport, p.Active, p.Protocol, p.SubscriptionId, p.UpdateAvailable, p.RemovedFromSubscription, p.Warnings)).ToArray(), status.SettingsSupported, status.Subscriptions, status.LastImport, status.Ikev2Connected, status.Ikev2State, status.CableNetwork, status.UsesCableController, status.NetworkOk, status.PresetLauncherVisible, status.LegacyCableController);
    }
    private async Task<IReadOnlyList<ModemAppInfo>> ListApplicationsCoreAsync(CancellationToken ct)
    {
        if (_features is null) return [];
        return await ListApplicationsExtendedAsync(ct);
    }
    private partial Task<IReadOnlyList<ModemAppInfo>> ListApplicationsExtendedAsync(CancellationToken ct);
    private partial Task<string> RunExtendedAsync(OperationRequest request,CancellationToken ct);
    private partial Task<string> PrepareSshAsync(IReadOnlyDictionary<string,string>? parameters,CancellationToken ct);
    public async Task<ITerminalSession> OpenTerminalAsync(CancellationToken cancellationToken = default)
    {
        if (!await _operation.WaitAsync(0, cancellationToken)) throw new InvalidOperationException("Другая операция уже выполняется.");
        try
        {
            await VerifySelectedSshAsync(cancellationToken);
            return await OpenTerminalCoreAsync(cancellationToken);
        }
        finally { _operation.Release(); }
    }
    private partial Task<ITerminalSession> OpenTerminalCoreAsync(CancellationToken ct);
}
