using System.Text;
using ZteImeiStudio.Transport;
using ZteImeiStudio.Windows;
using ZteImeiStudio.Windows.Core;

var passed=0;
void Need(bool ok,string text){if(!ok)throw new Exception(text);}
void Keys(string storage)
{
    Directory.CreateDirectory(Path.Combine(storage,"SSH"));
    File.WriteAllText(Path.Combine(storage,"SSH","id_ed25519"),"synthetic-unusable-private-key");
    var blob=new byte[51]; blob[3]=11; "ssh-ed25519"u8.CopyTo(blob.AsSpan(4)); blob[18]=32;
    File.WriteAllText(Path.Combine(storage,"SSH","known_hosts"),"[192.0.2.1]:2222 ssh-ed25519 "+Convert.ToBase64String(blob)+"\n");
}
foreach(var (uid,knownB31) in new[]{("0",false),("1000",false),("0",true)})
{
    var storage=Path.Combine(Path.GetTempPath(),"zte-ssh-read-"+Guid.NewGuid());
    try
    {
        Keys(storage);
        var remote=new Remote(uid){KnownB31=knownB31};
        var service=new WindowsModemService(storage,Path.GetFullPath("Windows_x64/Resources")){SshFactory=()=>remote};
        var connected=await service.RunAsync(new(ModemOperation.Connect,new Dictionary<string,string>{{"host","192.0.2.1"}}));
        Need(connected.Success,connected.Message);
        var state=await service.GetDeviceSnapshotAsync();
        Need(state.IsConnected&&state.Serial==(knownB31?new string('a',32):null)&&state.Imei is null&&state.ConnectionMode=="SSH","Read fabricated device identity");
        Need(remote.Commands.Count==2&&remote.Commands.All(x=>!x.Contains("sha256sum")&&!x.Contains("/proc/[")),"Connect performs only two bounded session proofs, without component hashes or inventory");
        Need(state.Details is null&&state.Agent is null&&state.Launcher is null&&state.Vpn is null&&state.Imei is null,"Connect does not hydrate component sections");
        var refresh=await service.RunAsync(new(ModemOperation.RefreshDevice));Need(refresh.Success,refresh.Message);
        Need((await service.GetDeviceSnapshotAsync()).Details?.GetValueOrDefault("Ядро")=="fixture-kernel","Explicit refresh loads generic system facts without ubus");
        Need(remote.Writes==0&&remote.Commands.All(x=>x.Contains("ZTE_SSH_READ_V1")||x=="ubus call system board"||x=="uname -s; uname -r; uname -m"),"Ordinary SSH requested agent/ADB/NV/lock");
        Console.WriteLine("PASS service Connect/Info performs no automatic component checks uid="+uid+" knownB31="+knownB31);passed++;
        var reads = remote.Commands.Count;
        var prepare = await service.RunAsync(new(ModemOperation.PrepareSsh));
        Need(!prepare.Success && remote.Commands.Skip(reads).SequenceEqual([AccessIdentity.Command]) && remote.Writes==0,
            "Explicit preparation must prove root ARM64 device identity before replacing anything");
        var pendingPath=Path.Combine(storage,"system-restore-pending.json");
        File.WriteAllText(pendingPath,"prior restore");
        reads=remote.Commands.Count;
        var pending=await service.RunAsync(new(ModemOperation.PrepareSsh));
        Need(!pending.Success && remote.Commands.Count==reads && File.ReadAllText(pendingPath)=="prior restore",
            "Outstanding restore gate reached the modem or changed its journal");
        Console.WriteLine("PASS explicit preparation is distinct from connection, and respects pending restore uid="+uid);passed++;
    }
    finally{Directory.Delete(storage,true);}
}
{
    var storage=Path.Combine(Path.GetTempPath(),"zte-ssh-drift-"+Guid.NewGuid());
    try
    {
        Keys(storage);
        var service=new WindowsModemService(storage,Path.GetFullPath("Windows_x64/Resources")){SshFactory=()=>new Remote("0"){ChangeBoot=true}};
        var result=await service.RunAsync(new(ModemOperation.Connect,new Dictionary<string,string>{{"host","192.0.2.1"}}));
        Need(!result.Success&&!(await service.GetDeviceSnapshotAsync()).IsConnected,"Drift left connected permissions");
        Console.WriteLine("PASS changed boot refuses Connect without stale permission");passed++;
    }
    finally{Directory.Delete(storage,true);}
}
{
    var storage=Path.Combine(Path.GetTempPath(),"zte-ssh-retry-"+Guid.NewGuid());
    try
    {
        Keys(storage);
        var remote=new Remote("0"){FailNext=true};
        var service=new WindowsModemService(storage,Path.GetFullPath("Windows_x64/Resources")){SshFactory=()=>remote};
        var request=new OperationRequest(ModemOperation.Connect,new Dictionary<string,string>{{"host","192.0.2.1"}});
        Need(!(await service.RunAsync(request)).Success&&!(await service.GetDeviceSnapshotAsync()).IsConnected,"Failed connection left stale readiness");
        Need((await service.RunAsync(request)).Success&&(await service.GetDeviceSnapshotAsync()).IsConnected,"Same service could not retry SSH without restart");
        remote.FailNext=true;
        Need(!(await service.RunAsync(new(ModemOperation.RefreshDevice))).Success,"Synthetic read failure was hidden");
        Need((await service.RunAsync(new(ModemOperation.RefreshDevice))).Success,"Read failure retained service busy lock");
        File.WriteAllText(Path.Combine(storage,"setup-pending.json"),"{}");
        Need((await service.GetDeviceSnapshotAsync()).PreparationPending,"New pending setup did not appear without restart");
        File.Delete(Path.Combine(storage,"setup-pending.json"));
        Need(!(await service.GetDeviceSnapshotAsync()).PreparationPending&&remote.Writes==0,"Resolved pending setup remained latched or retry wrote to device");
        Console.WriteLine("PASS same service retries failed SSH and reads live pending state without writes");passed++;
    }
    finally{Directory.Delete(storage,true);}
}
await ComponentReadTests.Run(Path.GetFullPath("Windows_x64/Resources"));
Console.WriteLine($"RESULT {passed} service groups passed; no device");
sealed class Remote(string uid):IRemoteShell
{
    public List<string> Commands=[];public int Writes;public bool ChangeBoot,FailNext,KnownB31;private int reads;
    public Task<RemoteResult> RunAsync(string command,byte[]? stdin=null,TimeSpan? timeout=null,CancellationToken ct=default)
    {
        if(FailNext){FailNext=false;throw new IOException("Synthetic SSH unavailable");}
        Commands.Add(command);if(stdin is not null||timeout is null||timeout>TimeSpan.FromSeconds(30))throw new Exception("Unexpected input/unbounded call");
        if(command==AccessIdentity.Command)return Task.FromResult(new RemoteResult(1,[],[]));
        if(command.Contains("ZTE_SSH_READ_V1")){reads++;var boot=ChangeBoot&&reads>1?"22222222-2222-2222-2222-222222222222":"11111111-1111-1111-1111-111111111111";var hashes=KnownB31&&command==SshReadProof.Command?ImeiEngine.FirmwareHash+"\n"+ImeiEngine.RouterHash:"?\n?";return Task.FromResult(new RemoteResult(0,Encoding.UTF8.GetBytes("ZTE_SSH_READ_V1\n"+uid+"\nLinux\n"+(KnownB31?"aarch64\n"+new string('a',32):"armv7l\n?")+"\n"+boot+"\n"+hashes+"\n"),[]));}
        if(command=="ubus call system board")return Task.FromResult(new RemoteResult(127,[],[]));
        if(command=="uname -s; uname -r; uname -m")return Task.FromResult(new RemoteResult(0,"Linux\nfixture-kernel\narmv7l\n"u8.ToArray(),[]));
        throw new Exception("Unexpected operation");
    }
    public Task UploadAsync(string path,byte[] data,TimeSpan? timeout=null,CancellationToken ct=default){Writes++;throw new Exception("Unexpected upload");}
    public Task<byte[]> DownloadAsync(string path,TimeSpan? timeout=null,CancellationToken ct=default)=>throw new Exception("Unexpected download");
}
