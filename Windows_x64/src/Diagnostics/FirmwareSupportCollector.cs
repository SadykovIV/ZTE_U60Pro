using System.Globalization;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using ZteImeiStudio.Transport;
using ZteImeiStudio.Windows.Core;
using ZteImeiStudio.Windows.Research;

namespace ZteImeiStudio.Windows.Diagnostics;

internal sealed record FirmwareSupportFile(string Id, string State, long? Bytes, string? Sha256, string? Uid, string? Mode, string? Links);
internal sealed record FirmwareSupportInspection(IReadOnlyDictionary<string,string> Facts, FirmwareSupportFile[] Files);
internal sealed record FirmwareSupportResult(string Path, bool Complete, int CapturedFiles);

/// Fixed file paths and read-only research commands; raw environment and HTTP bodies are never exported.
internal static class FirmwareSupportCollector
{
    internal const string ExpectedHelperSha256 = "5fbde0d35024dad0ea4ca4c4b49ce5ad31fbab98f868e195eb77d4dbfa68c706";
    internal sealed record Input(string Id, string RemotePath, string ArchivePath, long Limit, bool Required);
    internal static readonly Input[] Inputs = [
        new("ui", "/usr/bin/zte_topsw_devui", "files/zte_topsw_devui", 256L*1024*1024, true),
        new("english", "/usr/ui/language/English.ini", "files/English.ini", 16L*1024*1024, true),
        new("chinese", "/usr/ui/language/Chinese.ini", "files/Chinese.ini", 16L*1024*1024, true),
        new("init", "/etc/init.d/zte_topsw_devui", "files/zte_topsw_devui.init", 4L*1024*1024, true),
        new("original_ui", "/data/zte-imei-screen-ru/backup/zte_topsw_devui", "originals/zte_topsw_devui", 256L*1024*1024, false),
        new("original_english", "/data/zte-imei-screen-ru/backup/English.ini", "originals/English.ini", 16L*1024*1024, false),
        new("original_chinese", "/data/zte-imei-screen-ru/backup/Chinese.ini", "originals/Chinese.ini", 16L*1024*1024, false),
        new("original_init", "/data/zte-imei-screen-ru/backup/zte_topsw_devui.init", "originals/zte_topsw_devui.init", 4L*1024*1024, false),
        new("font_zhengyuan", "/usr/ui/fonts/ZTEZhengYuan.ttf", "fonts/ZTEZhengYuan.ttf", 16L*1024*1024, false),
        new("font_roboto", "/usr/ui/fonts/Roboto.ttf", "fonts/Roboto.ttf", 16L*1024*1024, false),
        new("font_oswald", "/usr/ui/fonts/Zoswald-Medium-24.ttf", "fonts/Zoswald-Medium-24.ttf", 16L*1024*1024, false),
        new("busybox", "/bin/busybox", "components/busybox", 256L*1024*1024, false),
        new("dropbear", "/usr/sbin/dropbear", "components/dropbear", 256L*1024*1024, false),
        new("curl", "/usr/bin/curl", "components/curl", 256L*1024*1024, false),
        new("ipacm", "/usr/bin/ipacm", "components/ipacm", 256L*1024*1024, false),
        new("ipa_switch", "/sbin/ipacm_switch.sh", "components/ipa_switch", 256L*1024*1024, false),
        new("network_init", "/etc/init.d/network", "components/network_init", 256L*1024*1024, false),
        new("netifd", "/sbin/netifd", "components/netifd", 256L*1024*1024, false),
        new("procd", "/sbin/procd", "components/procd", 256L*1024*1024, false),
        new("ubusd", "/sbin/ubusd", "components/ubusd", 256L*1024*1024, false),
        new("ubus_cli", "/bin/ubus", "components/ubus_cli", 256L*1024*1024, false),
        new("uci_cli", "/sbin/uci", "components/uci_cli", 256L*1024*1024, false),
        new("lua_cli", "/usr/bin/lua", "components/lua_cli", 256L*1024*1024, false),
        new("mdm", "/usr/bin/zte_topsw_mdm", "components/mdm", 256L*1024*1024, false),
        new("qcril", "/usr/bin/qcrilNrd", "components/qcril", 256L*1024*1024, false),
        new("diag_router", "/usr/bin/diag-router", "components/diag_router", 256L*1024*1024, false),
        new("libdiag", "/usr/lib/libdiag.so.1 | /usr/lib/libdiag.so", "components/libdiag", 256L*1024*1024, false),
        new("libzte_sdk", "/usr/lib/libzte_SDKowrt.so", "components/libzte_sdk", 256L*1024*1024, false),
        new("libzte_gesture", "/usr/lib/libzte_gesture.so", "components/libzte_gesture", 256L*1024*1024, false),
        new("libzte_log", "/usr/lib/libztelog.so", "components/libzte_log", 256L*1024*1024, false),
        new("libfreetype", "/usr/lib/libfreetype.so.6", "components/libfreetype", 256L*1024*1024, false),
        new("libpng", "/usr/lib/libpng16.so.16", "components/libpng", 256L*1024*1024, false),
        new("libdrm", "/usr/lib/libdrm.so.2", "components/libdrm", 256L*1024*1024, false),
        new("libgcc", "/lib/libgcc_s.so.1 | /usr/lib/libgcc_s.so.1", "components/libgcc", 256L*1024*1024, false),
        new("libc", "/lib/libc.so | /lib/libc.so.6", "components/libc", 256L*1024*1024, false),
        new("libuci", "/lib/libuci.so | /usr/lib/libuci.so", "components/libuci", 256L*1024*1024, false),
        new("libubus", "/lib/libubus.so | /usr/lib/libubus.so", "components/libubus", 256L*1024*1024, false),
        new("libubox", "/lib/libubox.so | /usr/lib/libubox.so", "components/libubox", 256L*1024*1024, false),
        new("libblobmsg_json", "/lib/libblobmsg_json.so | /usr/lib/libblobmsg_json.so", "components/libblobmsg_json", 256L*1024*1024, false),
        new("libjson_c", "/usr/lib/libjson-c.so.5 | /usr/lib/libjson-c.so | /lib/libjson-c.so.5", "components/libjson_c", 256L*1024*1024, false),
        new("liblua", "/usr/lib/liblua.so.5.1 | /usr/lib/liblua.so | /usr/lib/liblua5.1.so", "components/liblua", 256L*1024*1024, false),
        new("lua_uci", "/usr/lib/lua/uci.so", "components/lua_uci", 256L*1024*1024, false),
        new("lua_jsonc", "/usr/lib/lua/luci/jsonc.so | /usr/lib/lua/jsonc.so", "components/lua_jsonc", 256L*1024*1024, false),
        new("firmware_mdt", "/firmware/image/modem.mdt", "components/firmware_mdt", 256L*1024*1024, false),
        new("firmware_b16", "/firmware/image/modem.b16", "components/firmware_b16", 256L*1024*1024, false),
        new("libqcril_nr", "/usr/lib/libqcrilNr.so | /lib/libqcrilNr.so", "components/libqcril_nr", 256L*1024*1024, false),
        new("libqcril_nrril", "/usr/lib/libqcrilNrril.so.1 | /usr/lib/libqcrilNrril.so | /lib/libqcrilNrril.so.1 | /lib/libqcrilNrril.so", "components/libqcril_nrril", 256L*1024*1024, false),
        new("libzte_qmi", "/usr/lib/libzteqmi.so | /lib/libzteqmi.so", "components/libzte_qmi", 256L*1024*1024, false),
        new("libqmiservices", "/usr/lib/libqmiservices.so | /lib/libqmiservices.so", "components/libqmiservices", 256L*1024*1024, false),
        new("libqmi_cci", "/usr/lib/libqmi_cci.so.1 | /usr/lib/libqmi_cci.so | /lib/libqmi_cci.so.1 | /lib/libqmi_cci.so", "components/libqmi_cci", 256L*1024*1024, false),
        new("libqmi_csi", "/usr/lib/libqmi_csi.so.1 | /usr/lib/libqmi_csi.so | /lib/libqmi_csi.so.1 | /lib/libqmi_csi.so", "components/libqmi_csi", 256L*1024*1024, false),
        new("libqmi_common", "/usr/lib/libqmi_common_so.so.1 | /usr/lib/libqmi_common_so.so | /lib/libqmi_common_so.so.1 | /lib/libqmi_common_so.so", "components/libqmi_common", 256L*1024*1024, false),
        new("libqmi_encdec", "/usr/lib/libqmi_encdec.so.1 | /usr/lib/libqmi_encdec.so | /lib/libqmi_encdec.so.1 | /lib/libqmi_encdec.so", "components/libqmi_encdec", 256L*1024*1024, false),
        new("libqmi_sap", "/usr/lib/libqmi_sap.so.1 | /usr/lib/libqmi_sap.so | /lib/libqmi_sap.so.1 | /lib/libqmi_sap.so", "components/libqmi_sap", 256L*1024*1024, false),
        new("libqrtr", "/usr/lib/libqrtr.so.1 | /usr/lib/libqrtr.so | /lib/libqrtr.so.1 | /lib/libqrtr.so", "components/libqrtr", 256L*1024*1024, false),
        new("libqsocket", "/usr/lib/libqsocket.so.1 | /usr/lib/libqsocket.so | /lib/libqsocket.so.1 | /lib/libqsocket.so", "components/libqsocket", 256L*1024*1024, false),
        new("libglib", "/usr/lib/libglib-2.0.so.0 | /usr/lib/libglib-2.0.so | /lib/libglib-2.0.so.0 | /lib/libglib-2.0.so", "components/libglib", 256L*1024*1024, false),
        new("libgthread", "/usr/lib/libgthread-2.0.so.0 | /usr/lib/libgthread-2.0.so | /lib/libgthread-2.0.so.0 | /lib/libgthread-2.0.so", "components/libgthread", 256L*1024*1024, false),
        new("liblog", "/usr/lib/liblog.so.0 | /usr/lib/liblog.so | /lib/liblog.so.0 | /lib/liblog.so", "components/liblog", 256L*1024*1024, false),
        new("libtime_genoff", "/usr/lib/libtime_genoff.so.1 | /usr/lib/libtime_genoff.so | /lib/libtime_genoff.so.1 | /lib/libtime_genoff.so", "components/libtime_genoff", 256L*1024*1024, false),
        new("libsqlite3", "/usr/lib/libsqlite3.so | /lib/libsqlite3.so", "components/libsqlite3", 256L*1024*1024, false),
    ];
    private static readonly HashSet<string> FactKeys = ["uid","os","architecture","firmware","inner","openwrt_version","target","agent_present","agent_sha256","agent_running_count","agent_mode","agent_mapped_matches_disk","http_health_status","http_capabilities_status","http_dashboard_status","ui_mounts"];
    private static readonly HashSet<string> FileStates = ["present","missing","not_assessed","symlink","not_regular","unreadable","empty","unsafe_target","not_elf","ambiguous"];
    private static readonly UTF8Encoding Utf8 = new(false,true);
    private static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase, WriteIndented = true };
    internal delegate Task<RemoteFileResult> StreamFile(string command, string path, long maximum, TimeSpan timeout, CancellationToken ct, byte[] input);
    // Observability hook: receives the failing phase and the original error text,
    // because callers only ever see the fixed Failed message.
    internal static Action<string>? FailureTrace;
    internal const string Failed = "Не удалось проверить данные для адаптации прошивки. Итоговый ZIP не создан; модем не изменён.";

    internal static string Sha(byte[] bytes) => Convert.ToHexStringLower(SHA256.HashData(bytes));
    private static bool Match(string text,string pattern) => Regex.IsMatch(text, "\\A(?:"+pattern+")\\z", RegexOptions.CultureInvariant, TimeSpan.FromSeconds(1));
    private static void Require(bool condition) { if (!condition) throw new InvalidDataException(Failed); }

    internal static FirmwareSupportInspection Parse(RemoteResult reply)
    {
        Require(reply.Success && reply.Stdout.Length<=65536 && reply.Stderr.Length==0 && !reply.Stdout.Contains((byte)0));
        var text=Utf8.GetString(reply.Stdout);
        Require(text.EndsWith('\n')&&!text.Contains('\r'));
        var lines=text[..^1].Split('\n');
        Require(lines.Length==2+Inputs.Length+FactKeys.Count && lines[0]=="FIRMWARE_SUPPORT_V1" && lines[^1]=="FIRMWARE_SUPPORT_END");
        var facts=new Dictionary<string,string>(StringComparer.Ordinal);
        var files=new Dictionary<string,FirmwareSupportFile>(StringComparer.Ordinal);
        foreach(var line in lines.Skip(1).SkipLast(1))
        {
            var fields=line.Split('\t');
            if(fields.Length==3 && fields[0]=="FACT")
            {
                Require(FactKeys.Contains(fields[1]) && fields[2].Length<=1024);
                var value=Utf8.GetString(Convert.FromBase64String(fields[2]));
                Require(value.Length<=256 && !value.Any(char.IsControl) && ValidFact(fields[1],value) && facts.TryAdd(fields[1],value));
            }
            else
            {
                Require(fields.Length==8 && fields[0]=="FILE" && Inputs.Any(x=>x.Id==fields[1]) && FileStates.Contains(fields[2]));
                long? size=null; string? hash=null,uid=null,mode=null,links=null;
                if(fields[2]=="present")
                {
                    Require(Match(fields[3],"[1-9][0-9]{0,9}") && long.TryParse(fields[3],NumberStyles.None,CultureInfo.InvariantCulture,out var parsed));
                    size=long.Parse(fields[3],CultureInfo.InvariantCulture);
                    Require(Match(fields[4],"[0-9a-f]{64}") && Match(fields[5],"[0-9]{1,10}") && Match(fields[6],"[0-7]{1,4}") && Match(fields[7],"[1-9][0-9]{0,9}"));
                    hash=fields[4];uid=fields[5];mode=fields[6];links=fields[7];
                }
                else Require(fields.Skip(3).All(x=>x=="-"));
                Require(files.TryAdd(fields[1],new(fields[1],fields[2],size,hash,uid,mode,links)));
            }
        }
        Require(FactKeys.SetEquals(facts.Keys)&&Inputs.Select(x=>x.Id).ToHashSet().SetEquals(files.Keys));
        return new(facts,Inputs.Select(x=>files[x.Id]).ToArray());
    }

    private static bool ValidFact(string key,string value)
    {
        if(value is "unknown" or "not_assessed" or "not-assessed" or "missing" or "absent") return true;
        return key switch {
            "uid" or "agent_running_count" or "ui_mounts" => Match(value,"[0-9]{1,10}"),
            "agent_present" or "agent_mapped_matches_disk" => value is "0" or "1" or "yes" or "no" or "true" or "false",
            "agent_sha256" => Match(value,"[0-9a-f]{64}"),
            "agent_mode" => value is "normal" or "discovery" or "default" or "ambiguous",
            "http_health_status" or "http_capabilities_status" or "http_dashboard_status" => Match(value,"[1-5][0-9]{2}|000") || value is "auth_needed" or "unreachable" or "unavailable",
            "firmware" or "inner" or "openwrt_version" or "target" => Match(value,"[ -~]{1,256}"),
            _ => Match(value,"[A-Za-z0-9._/+:-]{1,128}"),
        };
    }

    internal static byte[] LoadHelper(string resources)
    {
        var path=Path.Combine(resources,"FirmwareSupport","collect.sh");
        SafeLocal(path);
        Require(new FileInfo(path).Length is >0 and <=131072);
        var bytes=File.ReadAllBytes(path);
        Require(bytes.Length is >0 and <=131072 && Sha(bytes)==ExpectedHelperSha256 && !bytes.Contains((byte)0));
        var manifest=Path.Combine(resources,"FirmwareSupport","SHA256.json");SafeLocal(manifest);
        Require(new FileInfo(manifest).Length<=4096);
        using var parsed=JsonDocument.Parse(File.ReadAllBytes(manifest));
        string[] entries=["collect.sh","zte-support-nv","zte-support-config","zte-support-qmi","support-helpers.json","radio-inspect-build.json","support-sources.tar.gz","NOTICE-QMI.txt","README.txt"];
        Require(parsed.RootElement.ValueKind==JsonValueKind.Object && parsed.RootElement.EnumerateObject().Count()==entries.Length &&
            parsed.RootElement.EnumerateObject().Select(x=>x.Name).ToHashSet(StringComparer.Ordinal).SetEquals(entries) &&
            parsed.RootElement.EnumerateObject().All(x=>x.Value.ValueKind==JsonValueKind.String && Match(x.Value.GetString()!,"[0-9a-f]{64}")) &&
            parsed.RootElement.TryGetProperty("collect.sh",out var pin) && pin.ValueKind==JsonValueKind.String && pin.GetString()==ExpectedHelperSha256);
        return bytes;
    }

    internal static readonly string[] RadioLinePatterns = [
        @"^PATH (firmware_mdt|firmware_b16|mdm|diag_router|modem_segment_b[0-9]{2}) state=(missing|not_assessed|symlink|not_regular|unreadable)$",
        @"^PATH (firmware_mdt|firmware_b16|mdm|diag_router|modem_segment_b[0-9]{2}) state=present type=regular uid=[0-9]+ mode=[0-7]{3,4} bytes=[0-9]+ sha256=([0-9a-f]{64}|not_assessed)$",
        @"^NODE (diag|diag_tty|at_mdm0|at_mdm1|ffs_diag|ffs_diag_1|ffs_diag_2|diag_socket) type=(missing|not_assessed|symlink|character|block|socket|directory|other) uid=([0-9]+|not_assessed) mode=([0-7]{3,4}|not_assessed)$",
        @"^DIAG_SOCKET (abstract_diag|abstract_diag_socket|filesystem_diag) flags=[0-9A-Fa-f]+ type=[0-9A-Fa-f]+ state=[0-9A-Fa-f]+$",
        @"^DIAG_SOCKETS state=(observed|not_assessed) count=[0-9]+$",
        @"^SLOT (mdm_get_sim_info|mdm_get_current_slot_info|uci_active_card_id|uci_active_slot_temp) value=([0-3]|not_assessed)$",
        @"^QRTR service=[0-9]{1,10} version=[0-9]{1,10} instance=[0-9]{1,10} node=[0-9]{1,10} port=[0-9]{1,10}$",
        @"^QRTR_INVENTORY state=(observed|not_assessed) count=[0-9]+$",
        @"^PARTITION name=(modem|modem_a|modem_b|modemst1|modemst2|fsg|fsc|persist|userdata|rawdump|system|system_b|ztedata|ztedata_b|zterw|zteoverlay) block=mmcblk[0-9]p[0-9]+ sectors=([0-9]+|not_assessed) start=([0-9]+|not_assessed) ro=([01]|not_assessed)$",
        @"^MOUNT (data|firmware) mode=(ro|rw|unknown) type=(ext4|squashfs|ubifs|tmpfs|overlay|vfat|unknown)$",
        @"^POLICY nv_read=0 apdu_sent=0 radio_changed=0 profile_changed=0 private_identifiers_exported=0$"
    ];
    internal static byte[] PassiveRadioOutput(RemoteResult reply)
    {
        byte[] invalid=Utf8.GetBytes("status=not_assessed reason=invalid_passive_output\n");
        if(!reply.Success || reply.Stdout.Length>131072 || reply.Stderr.Length!=0 || reply.Stdout.Any(b=>b!=10&&(b<32||b>126)))return invalid;
        var text=Utf8.GetString(reply.Stdout);if(!text.EndsWith('\n'))return invalid;
        var lines=text[..^1].Split('\n');
        if(lines.Length<3 || lines[0]!="FIRMWARE_RADIO_V1" || lines[^1]!="FIRMWARE_RADIO_END")return invalid;
        var body=lines.Skip(1).SkipLast(1).ToArray();
        if(body.Count(x=>x.StartsWith("POLICY ",StringComparison.Ordinal))!=1 || body.Any(line=>!RadioLinePatterns.Any(pattern=>Match(line,pattern))))return invalid;
        return reply.Stdout;
    }
    private static async Task<byte[]> PassiveRadio(IRemoteShell shell,byte[] helper,CancellationToken ct)
    {
        try{return PassiveRadioOutput(await shell.RunAsync("sh -s -- radio",helper,TimeSpan.FromSeconds(90),ct));}
        catch(OperationCanceledException){throw;}
        catch{ct.ThrowIfCancellationRequested();return Utf8.GetBytes("status=not_assessed reason=passive_transport_failure\n");}
    }

    private static void SafeLocal(string path)
    {
        for(string? p=Path.GetFullPath(path);p is not null;p=Path.GetDirectoryName(p))
        {
            try { Require((File.GetAttributes(p)&FileAttributes.ReparsePoint)==0); }
            catch(FileNotFoundException) {} catch(DirectoryNotFoundException) {}
        }
    }
    private static void PrivateDirectory(string path)
    {
        SafeLocal(path);
        if(OperatingSystem.IsWindows())Directory.CreateDirectory(path);
        else Directory.CreateDirectory(path,UnixFileMode.UserRead|UnixFileMode.UserWrite|UnixFileMode.UserExecute);
    }
    private static void PrivateFile(string path)
    { if(!OperatingSystem.IsWindows())File.SetUnixFileMode(path,UnixFileMode.UserRead|UnixFileMode.UserWrite); }
    private static async Task<string> FileSha(string path,CancellationToken ct)
    { using var stream=File.OpenRead(path);return Convert.ToHexStringLower(await SHA256.HashDataAsync(stream,ct)); }

    private static void ValidateResearch(ResearchReport report,SshReadProof before)
    {
        // Specific messages reach FailureTrace only; callers still see Failed.
        if(report.Channel!="SSH" || report.Outcome is not ("complete" or "partial" or "time_limit"))
            throw new InvalidDataException("research validation: channel="+report.Channel+" outcome="+report.Outcome);
        var attempt=report.Probes.SingleOrDefault(p=>p.Id=="ssh-attempt");
        if(attempt is not {Status:"success",ExitCode:0,Truncated:false,LocalExitCode:null or 0})
            throw new InvalidDataException("research validation: ssh-attempt status="+(attempt?.Status??"missing")+" exit="+(attempt?.ExitCode?.ToString(CultureInfo.InvariantCulture)??"null")+" truncated="+(attempt?.Truncated.ToString()??"null"));
        var fingerprint=report.Probes.SingleOrDefault(p=>p.Id=="fingerprint");
        foreach(var (key,value) in new[]{("cid_sha256",before.Cid),("boot_sha256",before.BootId)})
            if(value is not null && (fingerprint is not {Status:"success",ExitCode:0,Truncated:false,LocalExitCode:null or 0} || fingerprint.Facts.GetValueOrDefault(key)!=FirmwareResearchEngine.HashSavedCid(value)))
                throw new InvalidDataException("research validation: fingerprint "+key+" status="+(fingerprint?.Status??"missing")+" expected="+FirmwareResearchEngine.HashSavedCid(value)+" observed="+(fingerprint?.Facts.GetValueOrDefault(key)??"missing"));
        var identity=report.Probes.SingleOrDefault(p=>p.Id=="identity");
        foreach(var (key,value) in new[]{("uid",before.Uid),("operating_system",before.System),("architecture",before.Architecture)})
            if(value is not null && identity is {Status:"success",ExitCode:0,Truncated:false,LocalExitCode:null or 0} && identity.Facts.TryGetValue(key,out var observed) && observed is not ("not-assessed" or "missing" or "unknown") && observed!=value)
                throw new InvalidDataException("research validation: identity "+key+" expected="+value+" observed="+observed);
    }

    internal static async Task<FirmwareSupportResult> CollectAsync(IRemoteShell shell,SshReadProof selected,StreamFile stream,
        byte[] helper,string host,string destination,string workingDirectory,IReadOnlyDictionary<string,byte[]> activity,string version,CancellationToken ct,Action? verifySelection = null,
        Func<SshReadProof,CancellationToken,Task<ResearchReport>>? collectResearch=null,DiagnosticPrivacy? privacy=null,
        string? resources=null,Func<bool,CancellationToken,Task<Dictionary<string,byte[]>>>? collectRadio=null)
    {
        Require(System.Net.IPAddress.TryParse(host,out var ip)&&ip.AddressFamily==System.Net.Sockets.AddressFamily.InterNetwork);
        Require(Path.IsPathFullyQualified(destination)&&!File.Exists(destination)&&!Directory.Exists(destination));
        SafeLocal(destination);SafeLocal(workingDirectory);
        var token=ct;
        var stage=Path.Combine(workingDirectory,"capture-"+Guid.NewGuid().ToString("N"));PrivateDirectory(stage);
        string? partial=null;
        var phase="session-proof";
        try
        {
            var before=await SshReadProof.ReadSessionAsync(shell,token);selected.Verify(before);
            var inspect="sh -s -- inspect "+VerifiedHash.ShellQuote(host);
            // The inspect pass hashes every firmware file; the Mac collector allows 90 s.
            var firstTime=DateTimeOffset.UtcNow;
            phase="inspect-before";
            var first=Parse(await shell.RunAsync(inspect,helper,TimeSpan.FromSeconds(90),token));
            phase="passive-radio-before";
            var radioPayloads=new Dictionary<string,byte[]> { ["passive-before.txt"]=await PassiveRadio(shell,helper,token) };
            var captures=new Dictionary<string,string>(StringComparer.Ordinal);
            foreach(var item in first.Files.Where(x=>x.State=="present" && x.Bytes<=Inputs.Single(i=>i.Id==x.Id).Limit))
            {
                token.ThrowIfCancellationRequested();
                phase="stream "+item.Id;
                var path=Path.Combine(stage,item.Id+".bin");
                var command="sh -s -- file "+item.Id+" "+item.Bytes!.Value.ToString(CultureInfo.InvariantCulture)+" "+item.Sha256;
                var result=await stream(command,path,item.Bytes.Value,TimeSpan.FromSeconds(180),token,helper);
                PrivateFile(path);
                Require(result.Success&&result.Bytes==item.Bytes&&result.Sha256==item.Sha256&&
                    Utf8.GetString(result.Stderr)=="BACKUP_RESULT sha256="+item.Sha256+" bytes="+item.Bytes.Value.ToString(CultureInfo.InvariantCulture)+"\n"&&
                    new FileInfo(path).Length==item.Bytes&&await FileSha(path,token)==item.Sha256);
                captures.Add(item.Id,path);
            }
            verifySelection?.Invoke();
            phase="research-survey";
            var research=collectResearch is null?null:await collectResearch(before,token);
            if(research is not null)ValidateResearch(research,before);
            token.ThrowIfCancellationRequested();verifySelection?.Invoke();
            phase="native-radio";
            Dictionary<string,byte[]> nativeRadio;
            if(before.Architecture!="aarch64")nativeRadio=new(){["native-status.txt"]=Utf8.GetBytes("status=not_assessed reason=architecture_unsupported\n")};
            else if(collectRadio is not null)nativeRadio=await collectRadio(before.Uid=="0",token);
            else {Require(resources is not null);nativeRadio=await FirmwareRadioSupport.CollectAsync(resources!,shell,before.Uid=="0",token);}
            foreach(var (name,data) in nativeRadio){Require((name=="native-status.txt" || FirmwareRadioSupport.Probes.Any(p=>p.Name+".txt"==name)) && data.Length<=131072);radioPayloads.Add(name,data);}
            phase="passive-radio-after";
            radioPayloads.Add("passive-after.txt",await PassiveRadio(shell,helper,token));
            token.ThrowIfCancellationRequested();verifySelection?.Invoke();
            phase="inspect-after";
            var last=Parse(await shell.RunAsync(inspect,helper,TimeSpan.FromSeconds(90),token));
            var lastTime=DateTimeOffset.UtcNow;
            Require(first.Files.SequenceEqual(last.Files));
            foreach(var key in new[]{"uid","os","architecture","firmware","inner","openwrt_version","target"})
                Require(first.Facts[key] == last.Facts[key]);
            // Runtime facts may change while collecting; both observations retain their timestamps.
            phase="session-proof-after";
            var after=await SshReadProof.ReadSessionAsync(shell,token);before.Verify(after);selected.Verify(after);
            var filesComplete=Inputs.Where(x=>x.Required).All(x=>captures.ContainsKey(x.Id));
            var complete=filesComplete && research?.Outcome=="complete";
            var entries=new SortedDictionary<string,(string? Path,byte[]? Data)>(StringComparer.Ordinal);
            foreach(var input in Inputs.Where(x=>captures.ContainsKey(x.Id)))entries.Add(input.ArchivePath,(captures[input.Id],null));
            foreach(var item in activity)
            {
                Require(item.Key is "application-journal.jsonl" or "current-session.jsonl" or "operation-traces.jsonl");
                Require(item.Value.Length<=8*1024*1024);entries.Add("activity/"+item.Key,(null,item.Value));
            }
            if(research is not null)
            {
                privacy??=new DiagnosticPrivacy();
                foreach(var item in ResearchReportFiles.BuildExportFiles(research,value=>ResearchReportFiles.CleanExportText(value,privacy.Clean,token),token,privacy.CleanApplicationVersion))
                    entries.Add("research/"+item.Key,(null,item.Value));
            }
            foreach(var (name,data) in radioPayloads)entries.Add("radio/"+name,(null,data));
            entries.Add("README.txt",(null,Utf8.GetBytes("Firmware adaptation evidence; read-only SSH collection.\nFiles under files/ and originals/ are unchanged bytes, not redacted text.\nRaw files include the screen program, language files, init script, fonts, verified localization originals, BusyBox, Dropbear, curl, networking executables and init script, ZTE modem/QCRIL code, DIAG, SDK, gesture and rendering/system library dependencies. Library source paths separated by | are ordered aliases; a versioned alias may resolve only within system library directories and must contain ELF bytes. Missing dependencies remain explicit. Complete collection does not mean complete adaptation or a functional test pass. Agent startup, passwords, keys, raw device identifiers, user configuration, raw NV/EFS values and SIM/eSIM profiles are excluded. Static modem.mdt/modem.b16 code and QMI/RIL/DIAG library dependencies may be included for offline ABI analysis.\nactivity/ contains sanitized application activity; it may include earlier actions and is not a same-device proof. research/ contains a fresh full read-only firmware survey from the same captured SSH selection, inside the before/after inspection window. No cached firmware survey is copied.\nHTTP 401 means authentication is required, not an agent failure. Runtime mode may restrict features despite a running process.\nobservedFactsStable refers only to available quick SSH identity observations. identityStable is true only with both CID and boot continuity; partial or transport-only binding cannot establish full device identity. Runtime facts retain separate before/after observations and may differ.\nThe survey covers access/agent, firmware APIs, IMEI prerequisites, TTL, VPN, screen/launcher, backups, packages and eSIM prerequisites; radio/ contains passive before/after snapshots and temporary native DIAG/QMI reads of NV550/EFS response status and structure and current card routing. The helpers export no IMEI, ICCID, EID, keys or raw NV/EFS bytes. They send no APDUs, perform no NV writes, slot switches, radio resets or profile changes and install no agent; temporary helper files are removed. Unsupported modules remain explicit statuses. It performs no functional write tests. Missing optional fonts do not make collection incomplete. Missing required files or a partial survey do. An incomplete report is evidence only, not compatibility or write authorization.\n")));
            var payloads=new List<object>();
            foreach(var (name,entry) in entries)payloads.Add(new { path=name,bytes=entry.Data?.LongLength??new FileInfo(entry.Path!).Length,sha256=entry.Data is {} data?Sha(data):await FileSha(entry.Path!,token) });
            var binding=before.Cid is not null&&before.BootId is not null?"full":before.Cid is not null||before.BootId is not null?"partial":"transport-only";
            entries.Add("manifest.json",(null,JsonSerializer.SerializeToUtf8Bytes(new {
                schemaVersion=2,outcome=complete?"complete":"incomplete",complete,filesComplete,applicationVersion=version,createdAt=DateTimeOffset.UtcNow,
                research=research is null?null:new { fresh=true,outcome=research.Outcome,complete=research.Outcome=="complete",specificationRevision=research.SpecificationRevision,specificationSha256=research.SpecificationSHA256,probeResultCount=research.Probes.Length,observationCount=research.Observations?.Length??0,startedAt=research.StartedAt,completedAt=research.CompletedAt,bindingStrength=research.BindingStrength,identityVerified=before.Cid is not null&&before.BootId is not null },
                radio=new{passiveBefore="radio/passive-before.txt",passiveAfter="radio/passive-after.txt",nativeReports=nativeRadio.Keys.Order().ToArray(),temporaryReadHelpers=true,deviceWrites=false},
                readOnly=true,writeAuthorization="none",channel="SSH",bindingStrength=binding,observedFactsStable=true,identityStable=binding=="full",helperSha256=Sha(helper),
                firstObservedAt=firstTime,lastObservedAt=lastTime,factsBefore=first.Facts,factsAfter=last.Facts,files=Inputs.Select(x=>new {id=x.Id,path=x.RemotePath,archivePath=x.ArchivePath,required=x.Required,observation=first.Files.Single(f=>f.Id==x.Id),captureStatus=captures.ContainsKey(x.Id)?"verified":first.Files.Single(f=>f.Id==x.Id).Bytes>x.Limit?"over_limit":"unavailable"}),payloads,
            },Json)));
            var directory=Path.GetDirectoryName(destination)!;PrivateDirectory(directory);
            phase="zip";
            partial=Path.Combine(directory,".zte-firmware-support-"+Guid.NewGuid().ToString("N")+".partial");
            using(var output=new FileStream(partial,FileMode.CreateNew,FileAccess.Write,FileShare.None))
            {
                PrivateFile(partial);
                using var zip=new ZipArchive(output,ZipArchiveMode.Create);
                foreach(var (name,entry) in entries)
                {
                    token.ThrowIfCancellationRequested();using var target=zip.CreateEntry(name,CompressionLevel.Optimal).Open();
                    if(entry.Data is {} data)await target.WriteAsync(data,token);
                    else {using var source=File.OpenRead(entry.Path!);await source.CopyToAsync(target,token);}
                }
            }
            using(var zip=ZipFile.OpenRead(partial))
            {
                Require(zip.Entries.Count==entries.Count);
                foreach(var entry in zip.Entries)
                {
                    Require(entries.TryGetValue(entry.FullName,out var source));using var input=entry.Open();
                    var hash=Convert.ToHexStringLower(await SHA256.HashDataAsync(input,token));
                    Require(hash==(source.Data is {} data?Sha(data):await FileSha(source.Path!,token)));
                }
            }
            token.ThrowIfCancellationRequested();verifySelection?.Invoke();File.Move(partial,destination,false);partial=null;
            return new(destination,complete,captures.Count);
        }
        catch(OperationCanceledException) {throw;}
        catch(Exception error)
        {
            var detail="phase="+phase+" "+error.GetType().Name+": "+error.Message;
            if(error.InnerException is {} inner)detail+=" | inner "+inner.GetType().Name+": "+inner.Message;
            FailureTrace?.Invoke(detail);
            throw new InvalidDataException(Failed);
        }
        finally {if(partial is not null&&File.Exists(partial))File.Delete(partial);if(Directory.Exists(stage))Directory.Delete(stage,true);}
    }
}
