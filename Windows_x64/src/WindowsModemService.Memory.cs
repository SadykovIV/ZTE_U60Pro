using System.Globalization;
using System.Text;

namespace ZteImeiStudio.Windows;

public sealed partial class WindowsModemService
{
    // One bounded, read-only request. RAM and the filesystem containing /data
    // are independent. MemFree is not a substitute for MemAvailable.
    internal const string MemoryCommand = """
        export LC_ALL=C
        if test -r /proc/meminfo; then
          awk 'NR<=64 && ($1=="MemTotal:" || $1=="MemAvailable:" || $1=="MemFree:") && NF==3 && $3=="kB" {print $1, $2}' /proc/meminfo
        fi
        if test -d /data && output=$(df -Pk /data 2>/dev/null); then
          printf '%s\n' "$output" | awk 'NR==2 && NF>=6 {print "DataTotal:", $2; print "DataAvailable:", $4}'
        fi
        """;

    internal static MemorySnapshot ParseMemory(byte[] output)
    {
        if (output.Length > 1024) throw new InvalidDataException("Некорректные сведения о памяти.");
        var fields = new Dictionary<string, long?>(StringComparer.Ordinal);
        foreach (var line in Encoding.ASCII.GetString(output).Split('\n', StringSplitOptions.RemoveEmptyEntries))
        {
            var pair = line.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            if (pair.Length == 0) continue;
            var key = pair[0];
            if (fields.ContainsKey(key) || pair.Length != 2 ||
                !long.TryParse(pair[1].TrimEnd('\r'), NumberStyles.None, CultureInfo.InvariantCulture, out var value))
                fields[key] = null;
            else fields.Add(key, value);
        }
        long? Positive(string key) => fields.GetValueOrDefault(key) is > 0 and var size ? size : null;
        long? Within(string key, long? total) => fields.GetValueOrDefault(key) is long size && size <= total ? size : null;
        var ram = Positive("MemTotal:");
        var data = Positive("DataTotal:");
        if (ram is null && data is null) throw new InvalidDataException("Не удалось прочитать сведения о памяти.");
        return new(DateTimeOffset.UtcNow, ram, Within("MemAvailable:", ram), Within("MemFree:", ram),
            data, Within("DataAvailable:", data));
    }

    private async Task<string> RefreshMemoryAsync(CancellationToken ct)
    {
        RequireSsh();
        _snapshot = _snapshot with { Memory = null };
        var shell = _sshRead ?? _ssh!;
        var expected = _connectionProof ?? throw new InvalidOperationException("Сначала подключитесь по SSH.");
        var before = await VerifySessionAsync(shell, expected, ct);
        var reading = await shell.RunAsync(MemoryCommand, timeout: TimeSpan.FromSeconds(15), ct: ct);
        if (!reading.Success) throw new IOException("Не удалось прочитать сведения о памяти.");
        var memory = ParseMemory(reading.Stdout);
        await VerifySessionAsync(shell, before, ct);
        _snapshot = _snapshot with { Memory = memory };
        return memory.TotalKiB is null || memory.DataAvailableKiB is null
            ? "Получена часть сведений о памяти." : "Сведения о памяти обновлены.";
    }
}
