using ZteImeiStudio.Windows.Research;

namespace ZteImeiStudio.Windows.Features;

internal static class DisplayHardwareAdapter
{
    internal static bool Supports(string uid, string architecture, string ui, string service) =>
        uid == "0" && architecture == HardwareCatalog.Architecture &&
        HardwareCatalog.DisplayImages.Contains(ui, StringComparer.Ordinal) &&
        HardwareCatalog.DisplayServices.Contains(service, StringComparer.Ordinal);

    internal sealed record Snapshot(bool Compatible, bool Installed, bool Pending,
        bool Owned = false, bool Integrity = false, bool ServiceMissing = false,
        string? Image = null, string? Manifest = null, bool Enabled = false);

    internal static Snapshot Parse(string raw, string cid)
    {
        static bool Digest(string s) => s == "missing" ||
            (s.Length == 64 && s.All(c => c is >= 'a' and <= 'f' or >= '0' and <= '9'));

        if (raw.Length > 2048) throw new DeviceFeatureException("Неполный ответ проверки Launcher.");
        var lines = raw.Split('\n');
        if (lines.Length is not (6 or 14) || !Digest(lines[2]) || !Digest(lines[3]) ||
            lines[^1] is not ("pending" or "clear"))
            throw new DeviceFeatureException("Неполный ответ проверки Launcher.");
        var compatible = Supports(lines[1], lines[0], lines[2], lines[3]);
        var pending = lines[^1] == "pending";
        if (lines[4] == "absent" && lines.Length == 6) return new(compatible, false, pending);
        if (lines.Length != 14 || lines[4] != "present" || !Digest(lines[8]) || !Digest(lines[9]) ||
            lines[10] is not ("enabled" or "disabled"))
            throw new DeviceFeatureException("Неполный ответ установленного Launcher.");
        return new(compatible, true, pending,
            Owned: lines[5] == "0:700" && lines[6] == "zte-native-launcher-v1" && lines[7] == cid,
            Integrity: lines[12] == "integrity-ok" && lines[11] is "service-ok" or "service-missing",
            ServiceMissing: lines[11] == "service-missing", Image: lines[8], Manifest: lines[9],
            Enabled: lines[10] == "enabled");
    }

    internal const string RuntimeProbe = "if test -f /tmp/zte-launcher/ready && test ! -L /tmp/zte-launcher/ready && pidof zte_topsw_devui >/dev/null 2>&1; then echo running; else echo stopped; fi";

    internal const string Probe = "set -eu; uname -m; id -u; " +
            "for f in /usr/bin/zte_topsw_devui /etc/init.d/zte_topsw_devui; do " +
            "if test -f \"$f\" && test ! -L \"$f\"; then sha256sum \"$f\" | cut -d ' ' -f1; else echo missing; fi; done; " +
            "if test -e /data/zte-launcher || test -L /data/zte-launcher; then echo present; else echo absent; fi; " +
            "if test -d /data/zte-launcher && test ! -L /data/zte-launcher; then " +
            "stat -c %u:%a /data/zte-launcher; cat /data/zte-launcher/owner 2>/dev/null || true; cat /data/zte-launcher/cid 2>/dev/null || true; " +
            "for f in launcher.so launcher.sha256; do if test -f /data/zte-launcher/$f && test ! -L /data/zte-launcher/$f; then sha256sum /data/zte-launcher/$f | cut -d ' ' -f1; else echo missing; fi; done; " +
            "if test -f /data/zte-launcher/enabled && test ! -e /data/zte-launcher/failed; then echo enabled; else echo disabled; fi; " +
            "if test ! -e /etc/init.d/zte_launcher && test ! -L /etc/init.d/zte_launcher; then echo service-missing; elif test -f /etc/init.d/zte_launcher && test ! -L /etc/init.d/zte_launcher && cmp -s /etc/init.d/zte_launcher /data/zte-launcher/launcher-service.sh; then echo service-ok; else echo service-bad; fi; " +
            "if (cd /data/zte-launcher && sha256sum -c launcher.sha256 >/dev/null 2>&1); then echo integrity-ok; else echo integrity-bad; fi; fi; " +
            "if test -e /data/zte-launcher-update || test -L /data/zte-launcher-update; then echo pending; else echo clear; fi";
}
