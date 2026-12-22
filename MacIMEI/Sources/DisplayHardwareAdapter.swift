import Foundation

/// The display ABI is established by both installed components, independent
/// of the firmware label. The manager still owns the transaction and locks.
enum DisplayHardwareAdapter {
    static func supports(uid: String?, architecture: String?, ui: String?, service: String?) -> Bool {
        guard uid == "0", architecture == HardwareCatalog.architecture,
              let ui, let service else { return false }
        return HardwareCatalog.displayImages.contains(ui) && HardwareCatalog.displayServices.contains(service)
    }

    static func read(_ engine: ModemEngine) throws -> [String: String] {
        try parse(engine.text(probeCommand))
    }

    static let probeCommand = #"""
    set -eu
    hash_file() { if test -f "$1" && test ! -L "$1"; then sha256sum "$1" | awk '{print $1}'; else printf '%s\n' missing; fi; }
    uid=$(id -u); arch=$(uname -m)
    ui=$(hash_file /usr/bin/zte_topsw_devui)
    init=$(hash_file /etc/init.d/zte_topsw_devui)
    root=/data/zte-launcher
    root_state=0; integrity=0; enabled=0; failure=0; service=0; startup=0; running=0; transaction=0; installed=missing; manifest=missing
    if test -e /data/zte-launcher-update || test -L /data/zte-launcher-update; then
        transaction=2
        if test -d /data/zte-launcher-update && test ! -L /data/zte-launcher-update && test "$(stat -c %u:%a /data/zte-launcher-update)" = 0:700 &&
           test "$(cat /data/zte-launcher-update/owner 2>/dev/null)" = zte-launcher-update-v1 &&
           test "$(cat /data/zte-launcher-update/cid 2>/dev/null)" = "$(cat /sys/block/mmcblk0/device/cid)"; then transaction=1; fi
    fi
    if test -e "$root" || test -L "$root"; then
        root_state=2
        if test -d "$root" && test ! -L "$root" && test "$(stat -c %u:%a "$root")" = 0:700 &&
           test "$(cat "$root/owner" 2>/dev/null)" = zte-native-launcher-v1 &&
           test "$(cat "$root/cid" 2>/dev/null)" = "$(cat /sys/block/mmcblk0/device/cid)"; then
            root_state=1; integrity=1
            for file in launcher.so launcher-run.sh launcher-watch.sh launcher-service.sh launcher-start.sh launcher.sha256; do
                if ! test -f "$root/$file" || test -L "$root/$file" || test "$(stat -c %u "$root/$file")" != 0; then integrity=0; break; fi
                mode=$(stat -c %a "$root/$file"); test "$((0$mode & 022))" = 0 || integrity=0
            done
            if test "$integrity" = 1; then (cd "$root" && sha256sum -c launcher.sha256 >/dev/null 2>&1) || integrity=0; fi
            installed=$(hash_file "$root/launcher.so"); manifest=$(hash_file "$root/launcher.sha256")
            test ! -f "$root/enabled" || test -L "$root/enabled" || enabled=1
            if test -e "$root/failed" || test -L "$root/failed"; then failure=1; fi
            if test ! -e /etc/init.d/zte_launcher && test ! -L /etc/init.d/zte_launcher; then service=2
            elif test -f /etc/init.d/zte_launcher && test ! -L /etc/init.d/zte_launcher && cmp -s /etc/init.d/zte_launcher "$root/launcher-service.sh"; then service=1; fi
            if test -f /etc/rc.local && test ! -L /etc/rc.local && grep -qFx 'sh /data/zte-launcher/launcher-start.sh' /etc/rc.local; then startup=1; fi
            pid=$(pidof zte_topsw_devui 2>/dev/null || true)
            case "$pid" in ''|*[!0-9]*) ;; *)
                if test "$integrity" = 1 && test "$enabled" = 1 && test "$failure" = 0 &&
                   test -d /tmp/zte-launcher && test ! -L /tmp/zte-launcher && test "$(stat -c %u:%a /tmp/zte-launcher)" = 0:700 &&
                   test -f /tmp/zte-launcher/ready && test ! -L /tmp/zte-launcher/ready && test "$(cat /tmp/zte-launcher/ready)" = "$pid" &&
                   awk -v path="$root/launcher.so" -v inode="$(stat -c %i "$root/launcher.so")" '$5==inode && $6==path && NF==6 {found=1} END {exit !found}' "/proc/$pid/maps"; then running=1; fi;;
            esac
        fi
    elif test -e /etc/init.d/zte_launcher || test -L /etc/init.d/zte_launcher; then root_state=2; fi
    printf 'MODEM_DISPLAY uid=%s arch=%s ui=%s init=%s root=%s integrity=%s enabled=%s failure=%s service=%s startup=%s running=%s transaction=%s installed=%s manifest=%s\n' "$uid" "$arch" "$ui" "$init" "$root_state" "$integrity" "$enabled" "$failure" "$service" "$startup" "$running" "$transaction" "$installed" "$manifest"
    """#

    private static func isHash(_ value: String) -> Bool {
        value.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func parse(_ text: String) throws -> [String: String] {
        let lines = text.split(whereSeparator: \.isNewline)
        try require(text.utf8.count <= 2048 && lines.count == 1, "Получен неполный статус дисплея")
        let fields = lines[0].split(whereSeparator: \.isWhitespace)
        try require(fields.first == "MODEM_DISPLAY", "Неизвестный формат статуса дисплея")
        var values = [String: String]()
        for field in fields.dropFirst() {
            let pair = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            try require(pair.count == 2 && values[pair[0]] == nil, "Повтор или повреждение поля дисплея")
            values[pair[0]] = pair[1]
        }
        try require(Set(values.keys) == Set(["uid", "arch", "ui", "init", "root", "integrity", "enabled", "failure", "service", "startup", "running", "transaction", "installed", "manifest"]), "Неполный статус дисплея")
        for key in ["root", "transaction", "service"] { try require(["0", "1", "2"].contains(values[key]!), "Некорректное состояние дисплея") }
        for key in ["integrity", "enabled", "failure", "startup", "running"] { try require(["0", "1"].contains(values[key]!), "Некорректное состояние дисплея") }
        for key in ["ui", "init", "installed", "manifest"] { try require(values[key] == "missing" || isHash(values[key]!), "Некорректная контрольная сумма дисплея") }
        return values
    }
}
