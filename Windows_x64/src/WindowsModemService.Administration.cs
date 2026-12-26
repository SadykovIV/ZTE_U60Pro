using System.Text;
using System.Text.Json;
using ZteImeiStudio.Windows.Core;
using ZteImeiStudio.Windows.Features;
using ZteImeiStudio.Windows.Diagnostics;

namespace ZteImeiStudio.Windows;

public sealed partial class WindowsModemService
{
    private partial async Task<string> PrepareSshAsync(IReadOnlyDictionary<string,string>? parameters,CancellationToken ct)
    {
        var host = Param(parameters,"host",_host);
        var key = Param(parameters,"key_path",KeyPath);
        var knownHosts = Param(parameters,"known_hosts_path",KnownHostsPath);
        var webPassword = parameters?.GetValueOrDefault("web_password") ?? "";
        var agentPassword = parameters?.GetValueOrDefault("agent_password") ?? "";
        var backupKeySuffix = parameters?.GetValueOrDefault("backup_key_suffix") ?? "";
        var skipFirmware = _skipFirmwareCheck;
        var check = _setupCheck;
        _setupCheck = null;
        var mode = Param(parameters, "setup_cleanup", "");
        var cleanup = mode switch
        {
            "" => null,
            "resume" => new OnboardingEngine.WizardCleanRequest(true, null),
            "fresh" when check?.Host == host && check.Ticket.ToString("D") == Param(parameters, "setup_check", "")
                => new OnboardingEngine.WizardCleanRequest(false, check.Usb),
            _ => throw new InvalidOperationException(Localization.IsEnglish
                ? "The setup check expired. Click Connect again." : "Проверка устарела. Нажмите «Подключиться» заново.")
        };
        var onboarding = new OnboardingEngine(host,_storage,_resources,_adb,skipFirmware,
            progress: message => Log("info","Подготовка: " + message)) {
                WizardCleanup = cleanup,
                ExistingKeyPath = key, ExistingKnownHostsPath = knownHosts, ExistingPort = _port,
                ExpectedReplacementCid = System.Text.RegularExpressions.Regex.IsMatch(_snapshot.Serial ?? "", "^[0-9a-f]{32}$") ? _snapshot.Serial : null,
                ExistingSshFactory = _ssh is not null && host == _host && key == KeyPath && knownHosts == KnownHostsPath
                    ? () => _sshRead ?? _ssh : null,
            };
        var setup = cleanup is null
            ? await onboarding.ReplaceCoreAsync(webPassword,agentPassword,backupKeySuffix,ct)
            : await onboarding.PrepareAsync(webPassword,agentPassword,backupKeySuffix,ct,forceReinstall:true,cleanComponents:true);
        if (cleanup != null && (!setup.ComponentsCleaned || setup.CleanupCancelled))
            throw new InvalidOperationException("Очистка компонентов не подтверждена.");
        if (setup.CleanupCancelled)
        {
            AdoptCancelledCleanupConnection(host, setup);
            return "Очистка отменена до удаления. Агент, SSH и резервные копии сохранены.";
        }
        _host = host;
        _port = setup.Port;
        _keyPath = setup.KeyPath;
        _knownHostsPath = setup.KnownHostsPath;
        var connection = new Dictionary<string,string> {
            ["host"] = host, ["mode"] = "SSH", ["key_path"] = _keyPath,
            ["known_hosts_path"] = _knownHostsPath,
            ["skip_firmware_check"] = skipFirmware ? "true" : "false",
            ["access_only"] = setup.AccessOnly || setup.Profile == "linux-arm64-access" ? "true" : "false",
        };
        var message = await ConnectAsync(connection,ct);
        if (setup.ComponentsCleaned)
            await onboarding.AcknowledgeComponentCleanupAsync(setup.CleanupId ?? "", ct);
        if (cleanup != null) await onboarding.RecordPreparedCoreAsync(setup, ct);
        if (setup.AlreadyConfigured)
            return "Доступ SSH подтверждён; установка не выполнялась. Агент устанавливается отдельно. " + message;
        _features!.CompletedCoreReplacementId = await onboarding.CompletedCoreReplacementIdAsync(ct);
        try {
            if (!await _features.InstallDashboardForCurrentAgentAsync(ct)) throw new InvalidOperationException("Текущий агент не подтверждён; замена не повторялась.");
        }
        finally { _features.CompletedCoreReplacementId = null; }
        await onboarding.AcknowledgeCoreReplacementAsync(ct);
        // Preparation has committed and SSH has authenticated with the saved
        // host key. A USB failure must not turn it into another installation.
        try
        {
            Log("info", "SSH проверен. Отключаю ADB и его автозапуск…");
            await SetAdbEnabledAsync(new Dictionary<string,string> { ["enabled"] = "false" }, ct);
            message += " ADB отключён, отключение сохранено после перезагрузки.";
        }
        catch (Exception error) when (!ct.IsCancellationRequested)
        {
            _operationValues = new Dictionary<string, string> { ["adb_warning"] = "true" };
            var warning = "SSH готов. Отключение ADB не подтверждено: " + error.Message;
            Log("warning", warning);
            message += " " + warning;
            if (File.Exists(Path.Combine(_storage, AdbToggleTransaction.PendingName)))
                return message + " Откройте параметры подключения и нажмите «Проверить состояние ADB».";
        }
        return (cleanup != null ? "Копия компонентов проверена. Очистка и установка завершены. " :
            "Подготовка завершена. Агент, SSH и веб-панель обновлены. Пользовательские настройки сохранены. ") + message;
    }

    private void AdoptCancelledCleanupConnection(string host, OnboardingResult setup)
    {
        // Onboarding saved these metadata atomically before clearing its journals.
        // The next connection remains an explicit action through fresh SSH proofs.
        _host = host; _port = setup.Port; _keyPath = setup.KeyPath; _knownHostsPath = setup.KnownHostsPath;
        DisconnectSsh("SSH не подключён; проверьте доступ или выполните предварительную подготовку.");
    }

    private async Task<string> VerifyBackupKeyAsync(IReadOnlyDictionary<string,string>? parameters,CancellationToken ct)
    {
        var onboarding = new OnboardingEngine(Param(parameters,"host",_host),_storage,_resources,_adb,
            progress: message => Log("info",message));
        var result = await onboarding.VerifyBackupKeyAsync(parameters?.GetValueOrDefault("web_password") ?? "",
            parameters?.GetValueOrDefault("backup_key_suffix") ?? "",ct);
        _operationValues = new Dictionary<string,string> { ["backup_firmware"]=result.Firmware,["backup_inner"]=result.InnerVersion,
            ["backup_entries"]=result.Entries.ToString(System.Globalization.CultureInfo.InvariantCulture),["backup_sha256"]=result.EncryptedSha256 };
        return "Ключ и формат бэкапа подтверждены. Это не разрешает восстановление или установку компонентов.";
    }

    private async Task<string> EnableDiagnosticAdbAsync(IReadOnlyDictionary<string,string>? parameters, CancellationToken ct)
    {
        // An existing SSH connection must never fall back to Web backup/restore,
        // USB composition changes or a reboot, including on runtime refusal.
        if (_ssh is not null)
            throw new InvalidOperationException("SSH уже подключён. Используйте переключатель ADB для текущего SSH-модема.");
        var host = Param(parameters, "host", _host);
        var password = parameters?.GetValueOrDefault("web_password") ?? "";
        var backupKeySuffix = parameters?.GetValueOrDefault("backup_key_suffix") ?? "";
        var resuming = File.Exists(Path.Combine(_storage,"adb-access-pending.json"));
        if (string.IsNullOrEmpty(password) && !resuming) throw new ArgumentException("Для включения диагностического ADB введите пароль Web. Пароль агента не нужен.");
        var onboarding = new OnboardingEngine(host, _storage, _resources, _adb,
            _skipFirmwareCheck, message => Log("info", "Подготовка: " + message));
        var result = await onboarding.EnableDiagnosticAdbAsync(password, backupKeySuffix, null, null, ct);
        ClearAdbState(); // USB bootstrap proof is not a runtime capability grant.
        return result.AlreadyAvailable ? "Диагностический ADB уже доступен; модем не изменялся." : "Диагностический ADB включён и проверен. Для обычной работы используется SSH.";
    }

    private partial async Task<string> RunOtherExtendedAsync(OperationRequest request,CancellationToken ct)
    {
        var p = request.Parameters;
        switch (request.Operation)
        {
            case ModemOperation.RefreshAgent:
            {
                _snapshot = _snapshot with { Agent = null };
                var status = await _features!.GetAgentStatusAsync(ct);
                _snapshot = _snapshot with { Agent = await DescribeAgentWithWebAsync(status, ct) };
                return _snapshot.Agent!;
            }
            case ModemOperation.InstallAgent:
            {
                _snapshot = _snapshot with { Agent = null, Vpn = null, VpnPage = null };
                if (await _features!.RefreshDashboardIfCurrentAsync(ct))
                {
                    var current = await _features.GetAgentStatusAsync(ct);
                    _snapshot = _snapshot with { Agent = await DescribeAgentWithWebAsync(current, ct) };
                    return "Веб-панель обновлена. Агент уже актуален и продолжает работать. " + _snapshot.Agent!;
                }
                var installer = new OnboardingEngine(_host,_storage,_resources,_adb,_skipFirmwareCheck,
                    progress: message => Log("info","Подготовка: " + message)) {
                    ExistingKeyPath = KeyPath, ExistingKnownHostsPath = KnownHostsPath, ExistingPort = _port,
                    ExpectedReplacementCid = System.Text.RegularExpressions.Regex.IsMatch(_snapshot.Serial ?? "", "^[0-9a-f]{32}$") ? _snapshot.Serial : null,
                    ExistingSshFactory = () => _sshRead ?? _ssh!,
                };
                var replacement = await installer.ReplaceCoreAsync("","","",ct,preserveSettings:true);
                if (_port!=replacement.Port || KeyPath!=replacement.KeyPath || KnownHostsPath!=replacement.KnownHostsPath)
                {
                    _port=replacement.Port;_keyPath=replacement.KeyPath;_knownHostsPath=replacement.KnownHostsPath;
                    await ConnectAsync(new Dictionary<string,string>{{"host",_host},{"key_path",_keyPath},{"known_hosts_path",_knownHostsPath},{"access_only","true"}},ct);
                }
                _features!.CompletedCoreReplacementId = await installer.CompletedCoreReplacementIdAsync(ct);
                AgentInstallationStatus status;
                try {
                    if (!await _features.InstallDashboardForCurrentAgentAsync(ct)) throw new InvalidOperationException("Текущий агент не подтверждён; замена не повторялась.");
                    status = await _features.GetAgentStatusAsync(ct);
                }
                finally { _features.CompletedCoreReplacementId = null; }
                await installer.AcknowledgeCoreReplacementAsync(ct);
                _snapshot = _snapshot with { Agent = await DescribeAgentWithWebAsync(status, ct) };
                return "Постоянный агент eSIM и веб-панель установлены. " + _snapshot.Agent!;
            }
            case ModemOperation.InstallCustomAgent:
            {
                if (!_snapshot.IsConnected || _snapshot.ConnectionMode != "SSH" ||
                    Param(p,"host") != _host || Param(p,"port") != _port.ToString(System.Globalization.CultureInfo.InvariantCulture) ||
                    Param(p,"key_path") != KeyPath || Param(p,"known_hosts_path") != KnownHostsPath)
                    throw new InvalidOperationException("Настройки подключения изменились. Подключитесь к выбранному модему заново.");
                if (!long.TryParse(Param(p,"agent_bytes"), System.Globalization.NumberStyles.None,
                    System.Globalization.CultureInfo.InvariantCulture, out var bytes))
                    throw new InvalidDataException("Выберите файл агента заново.");
                var candidate = AgentCandidate.FromSelection(Param(p,"agent_path"), bytes, Param(p,"agent_sha256"));
                _snapshot = _snapshot with { Agent = null, Vpn = null, VpnPage = null };
                var status = await _features!.InstallCustomAgentAsync(candidate, ct);
                _snapshot = _snapshot with { Agent = await DescribeAgentWithWebAsync(status, ct) };
                return "Выбранный агент установлен и запущен. Веб-панель, VPN и дополнительные страницы не изменялись.";
            }
            case ModemOperation.RestoreAgent:
            {
                var status = await _features!.RestoreAgentAsync(ct);
                _snapshot = _snapshot with { Agent = await DescribeAgentWithWebAsync(status, ct) };
                return _snapshot.Agent!;
            }
            case ModemOperation.RefreshLocalization:
                _snapshot = _snapshot with { ScreenLocalization = null };
                _snapshot = _snapshot with { ScreenLocalization = DescribeLocalization(await _features!.GetLocalizationStatusAsync(ct)) };
                return _snapshot.ScreenLocalization!;
            case ModemOperation.InstallLocalization:
                _snapshot = _snapshot with { ScreenLocalization = DescribeLocalization(await _features!.InstallLocalizationAsync(ct)) };
                return _snapshot.ScreenLocalization!;
            case ModemOperation.RestoreLocalization:
                _snapshot = _snapshot with { ScreenLocalization = DescribeLocalization(await _features!.RestoreLocalizationAsync(ct)) };
                return _snapshot.ScreenLocalization!;
            case ModemOperation.ApplyImei:
            {
                var first = Param(p,"imei1"); var second = p?.GetValueOrDefault("imei2");
                if (!ImeiCodec.IsValid(first) || (!string.IsNullOrEmpty(second) && (!ImeiCodec.IsValid(second) || first == second)))
                    throw new InvalidDataException("Введите два разных IMEI с верной контрольной цифрой.");
                var result = await _imei!.ApplyAsync(first,second,ct);
                _snapshot = _snapshot with { Imei = string.Join(" / ",result.Imeis), ImeiRecordCount = result.Imeis.Length };
                return "Активные IMEI подтверждены после перезагрузки по NV и API.";
            }
            case ModemOperation.RestoreImeiBackup:
            {
                var result = await _imei!.RestoreAsync(Param(p,"id"),ct);
                _snapshot = _snapshot with { Imei = string.Join(" / ",result.Imeis), ImeiRecordCount = result.Imeis.Length };
                return "IMEI восстановлены из проверенной копии и подтверждены после перезагрузки.";
            }
            case ModemOperation.ResumeImei:
            {
                var result = await _imei!.ResumeAsync(ct);
                _snapshot = _snapshot with { Imei = string.Join(" / ",result.Imeis), ImeiRecordCount = result.Imeis.Length };
                return "Незавершённая операция IMEI продолжена и проверена.";
            }
            case ModemOperation.CancelImei:
            {
                var result = await _imei!.CancelAsync(ct);
                _snapshot = _snapshot with { Imei = string.Join(" / ",result.Imeis), ImeiRecordCount = result.Imeis.Length };
                return "Операция IMEI отменена. Журнал и резервная копия сохранены.";
            }
            case ModemOperation.RefreshAccess:
            {
                var status = await _features!.GetAccessStatusAsync(_host,ct);
                return "Службы: " + string.Join(", ",status.Services.Select(x => x.Id + "=" + x.State)) +
                    "; SSH-пользователей: " + status.Accounts.Accounts.Count +
                    (status.Accounts.RecoveryPending ? "; требуется восстановление учётных записей" : "");
            }
            case ModemOperation.CreateSshAccount:
            {
                var state = await _features!.CreateSshAccountAsync(Param(p,"username"),p?.GetValueOrDefault("password") ?? "",_host,ct);
                return "SSH-пользователь создан; порт " + state.Port + ". Всего: " + state.Accounts.Count + ".";
            }
            case ModemOperation.RemoveSshAccount:
            {
                var state = await _features!.DeleteSshAccountAsync(Param(p,"username"),_host,ct);
                return "SSH-пользователь удалён. Осталось: " + state.Accounts.Count + ".";
            }
            case ModemOperation.ChangeAccessService:
            {
                var status = await _features!.ChangeAccessServiceAsync(Param(p,"service"),Param(p,"service_action"),_host,ct);
                var service = status.Services.Single(x => x.Id == Param(p,"service"));
                return "Служба " + service.Id + ": " + service.State + ".";
            }
            case ModemOperation.CreateDeviceBackup:
            {
                var backup = new DeviceBackupManager(_ssh!,_features!,_storage);
                var path = await backup.CreateAsync(ct, Param(p,"backup_kind","all"));
                return "Бэкап данных модема создан и проверен: " + path;
            }
            case ModemOperation.CreateSystemBackup:
            {
                var backup = await new SystemBackupManager(_ssh!, _features!, _storage).CreateAsync(ct);
                return "Образ системы создан и проверен: " + backup.Path +
                    ". Снимок работающего модема не атомарен; восстановление через приложение недоступно.";
            }
            case ModemOperation.RestoreDeviceBackup:
                throw new NotSupportedException("Автоматическое восстановление этой копии не предусмотрено. Файлы сохранены для ручного восстановления.");
            case ModemOperation.RefreshDiagnostics:
            {
                var diag = await _features!.GetDiagnosticToolsStatusAsync(ct);
                return "Диагностические утилиты: " + (diag.Selected.Count == 0 ? "не установлены" : string.Join(", ",diag.Selected)) +
                    "; свободно на /data: " + (diag.FreeKiB/1024) + " МиБ.";
            }
            case ModemOperation.RebootDevice:
            {
                foreach (var name in new[] { "imei-pending.json", "pending.json", "setup-pending.json", OnboardingEngine.CleanupPendingName, "adb-access-pending.json", "system-restore-pending.json" })
                    if (File.Exists(Path.Combine(_storage,name)))
                        throw new InvalidOperationException("Сначала завершите незавершённую операцию; перезагрузка сейчас запрещена.");
                using var local = new FileStream(Path.Combine(_storage,"operation.lock"),FileMode.OpenOrCreate,
                    FileAccess.ReadWrite,FileShare.None);
                foreach (var name in new[] { "imei-pending.json", "pending.json", "setup-pending.json", OnboardingEngine.CleanupPendingName, "adb-access-pending.json", "system-restore-pending.json" })
                    if (File.Exists(Path.Combine(_storage,name)))
                        throw new InvalidOperationException("Сначала завершите незавершённую операцию; перезагрузка сейчас запрещена.");
                var token = Guid.NewGuid().ToString("D");
                var owner = "/tmp/zte-imei-app.lock/owner";
                var acquire = await _ssh!.RunAsync("set -eu; umask 077; mkdir /tmp/zte-imei-app.lock; printf '%s' " +
                    VerifiedHash.ShellQuote(token) + " > " + owner,
                    timeout:TimeSpan.FromSeconds(10),ct:ct);
                if (!acquire.Success) throw new InvalidOperationException("Модем занят другой операцией. Перезагрузка остановлена.");
                try
                {
                    var command = "set -eu; test \"$(cat " + owner + ")\" = " + VerifiedHash.ShellQuote(token) +
                        "; for p in /data/zte-imei-studio/installations/active /data/local/tmp/zte-imei-installations/active /data/local/tmp/open-u60-transactions/active /tmp/fota_install_processing /data/zte-vpn/transaction; do test ! -e \"$p\" && test ! -L \"$p\"; done; " +
                        "ubus call zwrt_mc.device.manager device_reboot '{\"moduleName\":\"web\"}'";
                    var response = await _ssh.RunAsync(command,timeout:TimeSpan.FromSeconds(15),ct:ct);
                    if (!response.Success) throw new IOException("Модем не подтвердил команду перезагрузки. Перед повтором проверьте его состояние.");
                }
                finally
                {
                    try { _ = await _ssh.RunAsync("test \"$(cat " + owner + " 2>/dev/null)\" = " +
                        VerifiedHash.ShellQuote(token) + " && rm " + owner + " && rmdir /tmp/zte-imei-app.lock",
                        timeout:TimeSpan.FromSeconds(5),ct:CancellationToken.None); }
                    catch { /* The modem may already be rebooting. */ }
                }
                DisconnectSsh("Перезагрузка модема; подключитесь снова");
                return "Команда перезагрузки отправлена один раз. Дождитесь появления модема.";
            }
            default:
                throw new NotSupportedException("Эта операция в Windows-сборке не реализована: " + request.Operation);
        }
    }

    private async Task<string> DescribeAgentWithWebAsync(AgentInstallationStatus status, CancellationToken ct)
    {
        var web = await AgentWebDiagnostics.CollectAsync(_host, async (command, token) => {
            var result = await (_sshRead ?? _ssh!).RunAsync(command, timeout: TimeSpan.FromSeconds(8), ct: token);
            if (!result.Success) throw new IOException("Проверка через SSH недоступна");
            return Encoding.UTF8.GetString(result.Stdout);
        }, ct: ct);
        Log(web.Computer.Available ? "info" : "warning", web.Log);
        return DescribeAgent(status) + "\n" + web.Summary;
    }

    private static string DescribeAgent(AgentInstallationStatus status)
        => (status.Warning == "OWNER" ? "Состояние агента прочитано, но каталог его установщика требует проверки (AGENT_OWNER)." :
            status.RecoveryPending ? "Требуется восстановление агента" :
            status.Hash == "absent" ? "Агент не установлен" :
            status.Version is null ? (status.Running ? "Неизвестная сборка агента · запущен" : "Неизвестная сборка агента · не запущен") :
            status.IsCurrent ? (status.Running ? $"Агент {status.Version} · запущен" : $"Агент {status.Version} · не запущен") :
            $"Агент {status.Version} · предыдущая сборка. Нажмите «Установить / обновить», чтобы агент мог управлять новыми компонентами VPN и TTL. Обновление программы на компьютере само по себе не обновляет агент.");
    private static string DescribeLocalization(ScreenLocalizationStatus status)
        => status.State switch {
            "enabled" => "Русификация включена (" + status.Language + ").",
            "disabled" => "Штатный интерфейс восстановлен.",
            "absent" => "Русификация не установлена.",
            _ => DeviceFeatureService.ScreenFailureDescription(status.Reason),
        };

    private async Task<string> ExportLocalDiagnosticsAsync(bool localOnly, CancellationToken ct)
    {
        var directory = Path.Combine(_storage,"Diagnostics");
        var path = Path.Combine(directory,"report-" + DateTimeOffset.UtcNow.ToString("yyyyMMdd-HHmmss") + "-" + Guid.NewGuid().ToString("N") + ".zip");
        var modemLogs = !localOnly && _snapshot.IsConnected && _snapshot.ConnectionMode == "SSH" && (_sshRead ?? _ssh) is { } shell && _connectionProof is { } proof
            ? await ModemLogCollector.CollectAsync(shell, proof, ct)
            : ModemLogCollection.Skipped("Нет активного SSH-подключения; сохранены локальные журналы.");
        var logs = await GetLogsAsync(ct);
        var system = new DiagnosticSystemSnapshot(localOnly ? null : _snapshot.ConnectionMode, localOnly ? null : _snapshot.Model, localOnly ? null : _snapshot.Firmware,
            typeof(WindowsModemService).Assembly.GetName().Version?.ToString() ?? "unknown");
        var result = DiagnosticsExporter.Export(_storage, path, system,
            logs.Select(x => new DiagnosticActivity(x.Timestamp, x.Level, x.Message)),
            _diagnosticPrivacy, _diagnosticJournalWriteFailed, ct, modemLogs);
        return "Логи и журналы сохранены: " + result.Path +
            (modemLogs.Status == "complete" ? ". Добавлены свежие журналы модема." : ". Доступные локальные журналы сохранены; результат чтения журналов модема указан в manifest.json.") +
            (result.Omissions == 0 ? "" : " Часть сохранённых данных пропущена; причины указаны в manifest.json.");
    }
}
