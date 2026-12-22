using System.Text;
using System.Text.Json;

namespace ZteImeiStudio.Windows.Core;

public sealed partial class ImeiEngine
{
    // The SSH command is allowed 240 seconds. After a lost connection the
    // helper may still be running remotely, so resume must wait beyond that
    // deadline before it can issue another raw mutation.
    private static readonly TimeSpan MutationSettleTime = TimeSpan.FromSeconds(270);

    /// <summary>Start a new, journalled write of one or two active records. A fresh verified backup is mandatory.</summary>
    public Task<ImeiState> ApplyAsync(string imei1, string? imei2, CancellationToken ct = default)
    {
        var targets = string.IsNullOrEmpty(imei2) ? new[] { imei1 } : new[] { imei1, imei2 };
        if (targets.Any(x => !ImeiCodec.IsValid(x)) || targets.Distinct().Count() != targets.Length)
            throw new ArgumentException("Введите IMEI для каждой активной записи NV550.");
        return BeginAsync(targets, null, ct);
    }

    /// <summary>Restore the active NV550 records from a verified local backup.</summary>
    public Task<ImeiState> RestoreAsync(string backupId, CancellationToken ct = default)
    {
        if (!Guid.TryParse(backupId, out _)) throw new ArgumentException("Неверный ID бэкапа.", nameof(backupId));
        return BeginAsync(null, backupId, ct);
    }

    /// <summary>Explicitly reconcile an interrupted transaction; never starts a fresh write.</summary>
    public Task<ImeiState> ResumeAsync(CancellationToken ct = default) => RecoverAsync(false, ct);

    public Task<ImeiState> CancelAsync(CancellationToken ct = default) => RecoverAsync(true, ct);

    private async Task<ImeiState> RecoverAsync(bool cancel, CancellationToken ct)
    {
        if (File.Exists(Path.Combine(storageRoot, "component-cleanup-pending.json")))
            throw new InvalidOperationException("Сначала завершите очистку компонентов программы в подготовке модема.");
        if (!File.Exists(Pending)) throw new InvalidOperationException("Незавершённая операция IMEI не найдена.");
        if (File.Exists(Path.Combine(storageRoot, "adb-access-pending.json")))
            throw new InvalidOperationException("Сначала завершите включение диагностического ADB.");
        var identity = await IdentityForWriteAsync(ct);
        return await Locked(identity, token => ResumeCoreAsync(identity, token, cancel), ct);
    }

    public bool HasPendingTransaction => File.Exists(Pending);

    private async Task<ImeiState> BeginAsync(string[]? targets, string? restoreId, CancellationToken ct)
    {
        if (File.Exists(Path.Combine(storageRoot, "component-cleanup-pending.json")))
            throw new InvalidOperationException("Сначала завершите очистку компонентов программы в подготовке модема.");
        if (File.Exists(Path.Combine(storageRoot, "setup-pending.json")) || File.Exists(Path.Combine(storageRoot, "adb-access-pending.json")))
            throw new InvalidOperationException("Сначала завершите первоначальную настройку модема.");
        if (File.Exists(Pending))
            throw new InvalidOperationException("Сначала продолжите незавершённую операцию IMEI.");
        var identity = await IdentityForWriteAsync(ct);
        return await Locked(identity, async token =>
        {
            // Recheck after taking both local and device locks; another process
            // must not be able to race a backup with creation of the journal.
            if (File.Exists(Pending)) throw new InvalidOperationException("Найдена незавершённая операция IMEI.");
            var state = await InspectCoreAsync(identity, token);
            byte[][] desired;
            if (restoreId is not null)
            {
                var (source, records, _) = await LoadBackup(Path.Combine(Backups, restoreId), token);
                if (!SameDevice(source.Identity, state.Identity))
                    throw new InvalidDataException("Бэкап относится к другому модему или прошивке.");
                if (records.Length != state.Nv.Length) throw new InvalidDataException("Число активных NV550 не совпадает с бэкапом.");
                for (var i = 0; i < records.Length; i++)
                    if (!records[i].AsSpan(9).SequenceEqual(state.Nv[i].AsSpan(9)))
                        throw new InvalidDataException("Остальные байты NV отличаются от бэкапа; восстановление остановлено.");
                desired = records;
            }
            else
            {
                if (targets is null || targets.Length != state.Nv.Length) throw new ArgumentException("Число IMEI не совпадает с активными NV550.");
                desired = targets.Select((value,index) => ImeiCodec.EncodeNv550(value, state.Nv[index])).ToArray();
            }
            if (desired.Select(item => ImeiCodec.DecodeNv550(item)).Distinct().Count() != desired.Length)
                throw new InvalidDataException("Для двух слотов нужны разные IMEI.");
            if (PairEqual(desired, state.Nv))
                throw new InvalidOperationException("Эти IMEI уже записаны.");

            var backupPath = await CreateBackupCoreAsync(state, token);
            var pending = new ImeiPending(desired.Length == 1 ? 2 : 1, Guid.NewGuid().ToString(), Path.GetFileName(backupPath),
                identity, desired.Select(Convert.ToHexString).ToArray(), "prepared");
            await SaveJson(Pending, pending, token);
            return await ResumeCoreAsync(identity, token);
        }, ct);
    }

    private async Task<ImeiState> ResumeCoreAsync(DeviceIdentity connected, CancellationToken ct, bool cancel = false)
    {
        var pending = JsonSerializer.Deserialize<ImeiPending>(await File.ReadAllTextAsync(Pending, ct))
            ?? throw new InvalidDataException("Повреждён журнал IMEI.");
        if (!((pending.Schema == 1 && pending.TargetHex is { Length: 2 }) || (pending.Schema == 2 && pending.TargetHex is { Length: 1 })) || !Guid.TryParse(pending.Id, out _) ||
            !Guid.TryParse(pending.BackupId, out _) ||
            pending.TargetHex.Any(value => value?.Length != 256) ||
            (pending.EnableBootBefore is not null && !Guid.TryParse(pending.EnableBootBefore, out _)) ||
            (pending.CancelBootBefore is not null && (!pending.CancellationRequested || !Guid.TryParse(pending.CancelBootBefore, out _))) ||
            pending.Phase is not ("prepared" or "enabling" or "rebooting-to-enable" or "writing" or
                "written" or "restoring-config" or "final-reboot"))
            throw new InvalidDataException("Повреждён журнал операции IMEI.");
        if (pending.CancellationRequested && !cancel)
            throw new InvalidOperationException("Отмена уже начата. Выберите «Отменить операцию IMEI».");
        if (cancel && (pending.WriteStartedAt is not null || pending.Phase is not ("prepared" or "enabling" or "rebooting-to-enable")))
            throw new InvalidOperationException("Запись NV уже началась. Выберите «Продолжить».");
        if ((pending.Phase is "enabling" or "restoring-config") && !pending.CancellationRequested ||
            pending.ConfigMutationStartedAt is not null)
        {
            if (pending.ConfigMutationStartedAt is not { } started)
                throw new InvalidDataException("В журнале нет времени изменения config. Автоматический повтор запрещён.");
            if (DateTimeOffset.UtcNow - started < MutationSettleTime)
                throw new InvalidOperationException("Предыдущая операция config могла ещё выполняться. Дождитесь 270 секунд и выберите «Продолжить».");
        }
        if (pending.Phase == "writing" && pending.WriteStartedAt is null)
            throw new InvalidDataException("В журнале нет времени начала записи. Автоматический повтор запрещён.");
        if (pending.Phase == "writing" && DateTimeOffset.UtcNow - pending.WriteStartedAt!.Value < MutationSettleTime)
            throw new InvalidOperationException("Предыдущая запись NV могла ещё выполняться. Дождитесь 270 секунд и снова выберите «Продолжить».");
        if (!SameDevice(connected, pending.Identity))
            throw new InvalidDataException("Подключён другой модем или изменена прошивка.");

        var (backup, original, originalConfig) = await LoadBackup(Path.Combine(Backups, pending.BackupId), ct);
        if (backup.Id != pending.BackupId || !SameDevice(backup.Identity, pending.Identity))
            throw new InvalidDataException("Бэкап и журнал относятся к разным устройствам.");
        var desired = pending.TargetHex.Select(Convert.FromHexString).ToArray();
        if (desired.Length != original.Length) throw new InvalidDataException("Число активных NV550 не совпадает с бэкапом.");
        for (var i = 0; i < desired.Length; i++)
        {
            _ = ImeiCodec.DecodeNv550(desired[i]);
            if (!desired[i].AsSpan(9).SequenceEqual(original[i].AsSpan(9)))
                throw new InvalidDataException("Журнал изменяет посторонние байты NV.");
        }
        if (desired.Select(item => ImeiCodec.DecodeNv550(item)).Distinct().Count() != desired.Length)
            throw new InvalidDataException("В журнале одинаковые IMEI.");
        var candidateConfig = ConfigCodec.Candidate(originalConfig);
        var configPlan = originalConfig.Concat(candidateConfig).ToArray();
        var current = await Snapshot(ct);
        CheckKnownPair(current, original, desired);
        if (pending.Phase is "written" or "restoring-config" or "final-reboot" && !PairEqual(current, desired))
            throw new InvalidDataException("После подтверждённой записи NV изменился. Повторная запись запрещена.");
        var diskConfig = await ReadConfig(ct);
        CheckKnownConfig(diskConfig, originalConfig, candidateConfig);
        if (await IdentityForWriteAsync(ct) != connected)
            throw new InvalidDataException("Во время проверки изменился модем или его загрузка.");
        if (cancel)
            return await CancelBeforeWrite(pending, connected, current, original, diskConfig, originalConfig, configPlan, ct);
        var boot = connected.BootId;

        if (!PairEqual(current, desired))
        {
            var wasWriting = pending.Phase == "writing";
            var enableBoot = pending.EnableBootBefore ?? pending.Identity.BootId;
            var candidateOnDisk = diskConfig.AsSpan().SequenceEqual(candidateConfig);
            if (!candidateOnDisk)
            {
                if (wasWriting || pending.Phase == "rebooting-to-enable" ||
                    pending.Phase == "enabling" && boot != enableBoot)
                    throw new InvalidDataException("После перезагрузки разрешение записи не подтверждено. До начала записи NV доступна отмена.");
                enableBoot = boot;
                pending = pending with { Phase = "enabling", EnableBootBefore = boot, ConfigMutationStartedAt = DateTimeOffset.UtcNow };
                await SaveJson(Pending, pending, ct);
                await Helper("zte_config", "--enable-flag", configPlan, ct);
            }
            else
            {
                if (pending.Phase == "prepared") throw new InvalidDataException("Config изменился до начала операции.");
                // Legacy journals predate the per-enable boot checkpoint. Witness a
                // fresh boot from the verified candidate instead of guessing its age.
                if (pending.EnableBootBefore is null) enableBoot = boot;
            }

            if (!wasWriting)
            {
                pending = pending with { Phase = "rebooting-to-enable", EnableBootBefore = enableBoot, ConfigMutationStartedAt = null };
                await SaveJson(Pending, pending, ct);
                if (boot == enableBoot)
                {
                    await Helper("zte_config", "--check-candidate", configPlan, ct);
                    if (await IdentityForWriteAsync(ct) != connected)
                        throw new InvalidDataException("Модем перезагрузился до подтверждения config.");
                    connected = await RebootAsync(boot, pending.Identity, ct);
                    boot = connected.BootId;
                }
            }
            diskConfig = await ReadConfig(ct);
            CheckKnownConfig(diskConfig, originalConfig, candidateConfig);
            if (!diskConfig.AsSpan().SequenceEqual(candidateConfig))
                throw new InvalidDataException("После перезагрузки разрешение записи не подтверждено. До начала записи NV доступна отмена.");
            await Helper("zte_config", "--check-candidate", configPlan, ct);
            current = await Snapshot(ct);
            CheckKnownPair(current, original, desired);
            if (await IdentityForWriteAsync(ct) != connected)
                throw new InvalidDataException("Во время проверки изменился модем или его загрузка.");
            if (!PairEqual(current, desired))
            {
                var plan = current.Concat(desired).SelectMany(record => record).ToArray();
                pending = pending with { Phase = "writing", WriteStartedAt = DateTimeOffset.UtcNow };
                await SaveJson(Pending, pending, ct);
                await Helper("zte_nv", "--apply-plan", plan, ct);
                current = await Snapshot(ct);
                if (!PairEqual(current, desired) || !(await ApiPair(desired.Length, ct)).SequenceEqual(desired.Select(item => ImeiCodec.DecodeNv550(item))))
                    throw new InvalidDataException("Проверка активных IMEI после записи не прошла.");
            }
            pending = pending with { Phase = "written" };
            await SaveJson(Pending, pending, ct);
        }
        else if (!(await ApiPair(desired.Length, ct)).SequenceEqual(desired.Select(item => ImeiCodec.DecodeNv550(item))))
            throw new InvalidDataException("Текущие IMEI в API не совпадают с журналом.");

        if (!diskConfig.AsSpan().SequenceEqual(originalConfig))
        {
            pending = pending with { Phase = "restoring-config", ConfigMutationStartedAt = DateTimeOffset.UtcNow };
            await SaveJson(Pending, pending, ct);
            await Helper("zte_config", "--restore-original-config", configPlan, ct);
        }
        var restored = await ReadConfig(ct);
        if (!restored.AsSpan().SequenceEqual(originalConfig))
            throw new InvalidDataException("Исходный config не восстановлен.");

        if (pending.Phase != "final-reboot" || pending.FinalBootBefore is null)
        {
            pending = pending with { Phase = "final-reboot", FinalBootBefore = boot };
            await SaveJson(Pending, pending, ct);
        }
        if (boot == pending.FinalBootBefore)
        {
            connected = await RebootAsync(boot, pending.Identity, ct);
            boot = connected.BootId;
        }
        if (boot == pending.FinalBootBefore)
            throw new InvalidDataException("Заключительная перезагрузка не подтверждена.");

        var finalIdentity = await IdentityForWriteAsync(ct);
        if (!SameDevice(finalIdentity, pending.Identity) || finalIdentity.BootId == pending.FinalBootBefore)
            throw new InvalidDataException("После перезагрузки подключён другой модем или не изменился boot ID.");
        var final = await InspectCoreAsync(finalIdentity, ct);
        if (!PairEqual(final.Nv, desired))
            throw new InvalidDataException("IMEI после заключительной перезагрузки не совпали.");
        await Helper("zte_config", "--check-original", configPlan, ct);
        if (!(await ReadConfig(ct)).AsSpan().SequenceEqual(originalConfig) || await IdentityForWriteAsync(ct) != finalIdentity)
            throw new InvalidDataException("После перезагрузки config или устройство изменились.");

        var complete = pending with { Phase = "complete" };
        var resultPath = Path.Combine(storageRoot, "IMEIResults", pending.Id + ".json");
        await SaveJson(resultPath, new
        {
            complete.Id, complete.BackupId, complete.Phase, complete.Identity,
            Imei1 = final.Imeis[0], Imei2 = final.Imeis.ElementAtOrDefault(1), BootId = final.Identity.BootId,
            Verified = "NV + API + original config after reboot",
        }, ct);
        File.Delete(Pending);
        return final;
    }

    private async Task<ImeiState> CancelBeforeWrite(ImeiPending pending, DeviceIdentity connected, byte[][] current,
        byte[][] original, byte[] diskConfig, byte[] originalConfig, byte[] configPlan, CancellationToken ct)
    {
        var imeis = original.Select(record => ImeiCodec.DecodeNv550(record)).ToArray();
        if (!PairEqual(current, original) || !(await ApiPair(original.Length, ct)).SequenceEqual(imeis))
            throw new InvalidDataException("Отмена остановлена. Исходные NV и IMEI модема должны совпадать с бэкапом.");
        var originalOnDisk = diskConfig.AsSpan().SequenceEqual(originalConfig);
        if (!originalOnDisk && (pending.Phase == "prepared" || pending.CancelBootBefore is not null))
            throw new InvalidDataException("Config изменился вне подтверждённого этапа операции.");
        if (await IdentityForWriteAsync(ct) != connected)
            throw new InvalidDataException("Во время проверки изменился модем или его загрузка.");

        var directory = Path.Combine(storageRoot, "IMEIResults");
        Directory.CreateDirectory(directory);
        var archive = Path.Combine(directory, pending.Id + ".cancelled.json");
        if (File.Exists(archive)) throw new IOException("Архив операции с этим ID уже существует.");
        if (pending.Phase != "prepared")
        {
            if (!originalOnDisk)
            {
                pending = pending with { CancellationRequested = true, ConfigMutationStartedAt = DateTimeOffset.UtcNow };
                await SaveJson(Pending, pending, ct);
                await Helper("zte_config", "--restore-original-config", configPlan, ct);
            }
            await Helper("zte_config", "--check-original", configPlan, ct);
            if (await IdentityForWriteAsync(ct) != connected)
                throw new InvalidDataException("Во время проверки изменился модем или его загрузка.");
            if (pending.CancelBootBefore is null)
            {
                pending = pending with { CancellationRequested = true, CancelBootBefore = connected.BootId, ConfigMutationStartedAt = null };
                await SaveJson(Pending, pending, ct);
            }
            if (connected.BootId == pending.CancelBootBefore)
                connected = await RebootAsync(connected.BootId, pending.Identity, ct);
        }
        var state = await InspectCoreAsync(connected, ct);
        await Helper("zte_config", "--check-original", configPlan, ct);
        if (!PairEqual(state.Nv, original) || await IdentityForWriteAsync(ct) != connected)
            throw new InvalidDataException("Отмена остановлена. Состояние модема изменилось при проверке.");
        File.Move(Pending, archive);
        return state;
    }

    private static void CheckKnownPair(byte[][] current, byte[][] original, byte[][] desired)
    {
        if (current.Length != original.Length || desired.Length != original.Length) throw new InvalidDataException("Число активных NV550 изменилось.");
        for (var i = 0; i < current.Length; i++)
            if (!current[i].AsSpan().SequenceEqual(original[i]) && !current[i].AsSpan().SequenceEqual(desired[i]))
                throw new InvalidDataException("Текущий NV не совпал ни с исходным, ни с целевым. Операция остановлена.");
    }

    private static void CheckKnownConfig(byte[] current, byte[] original, byte[] candidate)
    {
        if (!current.AsSpan().SequenceEqual(original) && !current.AsSpan().SequenceEqual(candidate))
            throw new InvalidDataException("Config изменился посторонним образом. Операция остановлена.");
    }

    private async Task<DeviceIdentity> RebootAsync(string priorBoot, DeviceIdentity expected, CancellationToken ct)
    {
        try
        {
            // Send once: SSH loss is expected during a successful reboot.
            await Raw("ubus call zwrt_mc.device.manager device_reboot '{\"moduleName\":\"web\"}'",
                timeout: TimeSpan.FromSeconds(15), ct: ct);
        }
        catch when (!ct.IsCancellationRequested) { }

        var deadline = DateTimeOffset.UtcNow.AddMinutes(4);
        string? candidateBoot = null;
        while (DateTimeOffset.UtcNow < deadline)
        {
            await Task.Delay(TimeSpan.FromSeconds(3), ct);
            DeviceIdentity? current;
            try { current = await IdentityForWriteAsync(ct); }
            catch when (!ct.IsCancellationRequested) { candidateBoot = null; continue; }
            if (!SameDevice(current, expected))
                throw new InvalidDataException("После перезагрузки подключён другой модем.");
            // A transient first SSH response is insufficient. Verify the same
            // device and new boot twice before reacquiring our own lock.
            if (current.BootId == priorBoot) { candidateBoot = null; continue; }
            if (candidateBoot != current.BootId) { candidateBoot = current.BootId; continue; }
            if (lockToken is not { } token) throw new InvalidOperationException("Утерян токен блокировки IMEI.");
            await AcquireRemoteToken(token, ct);
            return current;
        }
        throw new TimeoutException("Перезагрузка пока не подтверждена. Дождитесь подключения и выберите «Продолжить»; запись не повторяется автоматически.");
    }

    private async Task<DeviceIdentity> IdentityForWriteAsync(CancellationToken ct)
    {
        var identity = await MeasuredIdentityAsync(ct);
        // Confirmed image absence is preserved in the CID-bound journal and
        // compared on every resume; it cannot bypass the router/NV/config checks.
        if (identity.RouterHash != RouterHash)
            throw new InvalidDataException("Чтение NV требует совместимый diag-router. Соберите данные для адаптации прошивки.");
        // NV topology/encoding, EFS schema/CRC and native file modes are
        // checked on the actual device before mutation, independently of name.
        var routerLine = await Text("sha256sum /usr/bin/diag-router", ct);
        var fields = routerLine.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (fields.Length != 2 || fields[1] != "/usr/bin/diag-router" || fields[0] != RouterHash)
            throw new InvalidDataException("Diag-router отличается от проверенной B31. Запись IMEI остановлена.");
        return identity;
    }
}
