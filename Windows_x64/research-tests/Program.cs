using System.IO.Compression;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using ZteImeiStudio.Transport;
using ZteImeiStudio.Windows.Research;

var passed=0;
void Check(bool condition,string name) { if(!condition)throw new Exception(name);Console.WriteLine("PASS "+name);passed++; }
var bundled=Path.GetFullPath(Path.Combine(AppContext.BaseDirectory,"../../../../Resources/FirmwareResearch/probes.json"));
if (args.Contains("--measure-observations")) { ObservationBenchmark.Run(ResearchSpec.Load(bundled)); return; }
var productionSpec=ResearchSpec.Load(bundled);Check(productionSpec.Probes.Length==58 && productionSpec.Observations?.Length==76 && productionSpec.Features.Length==19 && productionSpec.Revision==17 && productionSpec.Sha256==ResearchSpec.ExpectedSpecificationSha256,"production probe contract matches pinned digest");
var plan = ModemCapabilities.Plan(productionSpec);
Check(plan.Features.Length == 16 && plan.Probes.Length == 27 && !plan.Probes.Any(p => p.Id == "service-health") &&
      !plan.Features.Any(f => f.Id == "full-restore"), "Scope is platform-specific and excludes diagnostic-only reads");
Check(productionSpec.Features.Where(f => f.Id is "preparation" or "generic-access" or "ssh")
    .Select(f => JsonSerializer.Serialize(f.Requirements)).Distinct().Count() == 1, "Hidden SSH aliases have the same prerequisites");
var sharedPath = Path.Combine(Path.GetDirectoryName(bundled)!, "../../../tools/modem-capability-cases.json");
var shared = JsonSerializer.Deserialize<CapabilityCases>(File.ReadAllText(sharedPath), ResearchSpec.Json)!;
Check(shared.Cases.Length>0, "Shared capability cases present");
foreach (var sample in shared.Cases)
{
    var measured = plan.Probes.Select(p => {
        var facts = new Dictionary<string, string>(shared.Facts.GetValueOrDefault(p.Id) ?? new());
        if (sample.Probe == p.Id && sample.Fact is { } fact) facts[fact] = sample.Value!;
        var failed = p.Id == sample.FailedProbe;
        return new ResearchProbeResult(p.Id,p.Title,p.Category,"",failed?"timeout":"success",failed?null:0,
            "","",0,DateTimeOffset.UnixEpoch,false,facts);
    }).ToArray();
    var input = new ResearchReport(1,"fixture",DateTimeOffset.UnixEpoch,DateTimeOffset.UnixEpoch,
        "partial","SSH",null,"test",plan.Revision,measured,[],[],BindingStrength:sample.PartialBinding?"partial":"full");
    var rows = ModemCapabilities.FromSurvey(input,plan).Features;
    if (sample.PartialBinding)
        Check(rows.All(row => row.Reasons.Length > 0 && row.State != "prerequisites_met"), "Incomplete binding is explained on each row");
    Check(sample.Expected.All(pair=>rows.Single(r=>r.Id==pair.Key).State==pair.Value),"Shared case: "+sample.Name);
}
var genericAccess=productionSpec.Features.Single(f=>f.Id=="generic-access");
Check(genericAccess.Profiles.Length==0 && genericAccess.Requirements.All(r=>r.Fact!="tool_ubus" && r.Probe!="ubus-inventory" && r.Probe!="firmware-hashes"),"generic access observation has no firmware or vendor API dependency");
Check(genericAccess.Requirements.Any(r=>r.Probe=="identity" && r.Fact=="root" && r.Expected=="1") && genericAccess.Requirements.Any(r=>r.Fact=="architecture" && r.Expected=="aarch64"),"generic access retains root and ARM64 prerequisites");
Check(productionSpec.Features.Single(f=>f.Id=="agent").Profiles.Length==0,"agent updater relies on platform and component prerequisites");
ResearchProbeResult[] ProfileResults(string id)
{
 var profile=productionSpec.Profiles.Single(p=>p.Id==id);
 var facts=new Dictionary<string,Dictionary<string,string>> { ["identity"]=new() { ["architecture"]="aarch64" },["firmware-hashes"]=new() { ["firmware_sha256"]=profile.FirmwareSHA256??"not-assessed",["router_sha256"]=profile.RouterSHA256 } };
 foreach(var item in profile.IdentityRequirements??[]) { if(!facts.ContainsKey(item.Probe))facts[item.Probe]=new();facts[item.Probe][item.Fact]=item.Expected; }
 return facts.Select(pair=>new ResearchProbeResult(pair.Key,new("Тест","Test"),"identity","","success",0,"","",0,DateTimeOffset.UtcNow,false,pair.Value)).ToArray();
}
foreach(var id in new[]{"b31","b28","b04","b27"})Check(FirmwareResearchEngine.MatchProfile(productionSpec,ProfileResults(id))==id,"measured identity selects "+id);
Check(productionSpec.Features.Where(f=>f.Profiles.Contains("b27")).Select(f=>f.Id).ToHashSet().SetEquals(["ttl","vpn","physical-euicc"]),"B27 only selects implemented firmware-dependent adapters");
ResearchProbeResult[] MeasuredResults(string id)
{
    var facts = new Dictionary<string,Dictionary<string,string>>();
    foreach (var item in productionSpec.Features.SelectMany(f=>f.Requirements)
        .Where(r=>r.Profiles is null || r.Profiles.Contains(id)))
    {
        if (!facts.TryGetValue(item.Probe, out var group)) facts[item.Probe] = group = new();
        group[item.Fact] = item.Expected;
    }
    foreach (var probe in ProfileResults(id))
        foreach (var pair in probe.Facts) facts[probe.Id][pair.Key] = pair.Value;
    facts["esim-components"]["native_isdr_access"] = "not-assessed";
    facts["boot-protection"]["restore_readiness"] = "not-assessed";
    return productionSpec.Probes.Select(p=>new ResearchProbeResult(p.Id,p.Title,p.Category,"","success",0,
        "","",0,DateTimeOffset.UnixEpoch,false,facts.GetValueOrDefault(p.Id)??[])).ToArray();
}
var deferred = MeasuredResults("b31").Select(p => p.Id == "esim-components" ? p with {
    Facts = new Dictionary<string, string>(p.Facts) { ["physical_euicc_management"] = "not-assessed" }
} : p).ToArray();
var explicitChecks = CapabilityPolicy.Evaluate(plan, deferred, "b31", "complete", true, interactive:true);
Check(explicitChecks.Where(x => x.State=="needs_check").Select(x => x.Id).ToHashSet().SetEquals(["native-esim","physical-euicc"]),
      "Only the two SIM slots need separate measurements on Windows");
Check(CapabilityPolicy.Evaluate(plan, deferred, "b31", "complete", false, interactive:true)
    .All(x=>x.State is not ("needs_check" or "prerequisites_met")), "Missing binding cannot be bypassed");
Check(CapabilityPolicy.Evaluate(plan, deferred, "b31", "complete", true)
    .Where(x=>x.Id is "native-esim" or "physical-euicc").All(x=>x.State=="unknown"), "Offline reports remain passive");
var b27Results=MeasuredResults("b27");
var interrupted = b27Results.Select(p => p.Id == "identity" ? p with {Truncated=true} : p).ToArray();
Check(FirmwareResearchEngine.MatchProfile(productionSpec,interrupted) is null, "A truncated success cannot identify firmware");
Check(FirmwareResearchEngine.Evaluate(productionSpec,interrupted,"b27","complete").Single(f => f.Id=="generic-access").State=="unknown",
      "Truncated facts cannot satisfy a prerequisite");
Check(FirmwareResearchEngine.Evaluate(productionSpec,b27Results,"b27","device_changed").All(row=>row.State=="unknown"),
      "Drift invalidates negative and positive conclusions");
var b27Features=FirmwareResearchEngine.Evaluate(productionSpec,b27Results,FirmwareResearchEngine.MatchProfile(productionSpec,b27Results),"complete");
Check(b27Features.Where(f=>new[]{"ttl","vpn","physical-euicc"}.Contains(f.Id)).All(f=>f.State=="prerequisites_met"),"B27 measured prerequisites select TTL, VPN and separately verified physical eUICC");
Check(b27Features.Where(f=>new[]{"imei","modem-backup","full-backup","full-restore"}.Contains(f.Id)).All(f=>f.State=="blocked"),"B27 adapters do not grant DIAG or raw backup/restore compatibility");
Check(b27Features.Single(f=>f.Id=="native-esim").State=="unknown","B27 identity never certifies built-in eSIM");
var b29Results = MeasuredResults("b29");
Check(FirmwareResearchEngine.MatchProfile(productionSpec,b29Results)=="b29","measured B29 recognized");
foreach (var (probeId, fact, expectedVpn, expectedTtl) in new[] {
    ("ipa-runtime", "ipacm_sha256", "blocked", "blocked"),
    ("firmware-hashes", "mdm_sha256", "prerequisites_met", "blocked") })
{
    var changed = b29Results.Select(p => p.Id == probeId ? p with {
        Facts = p.Facts.ToDictionary(kv => kv.Key, kv => kv.Key == fact ? "wrong" : kv.Value) } : p).ToArray();
    var features = FirmwareResearchEngine.Evaluate(productionSpec, changed, "b29", "complete");
    Check(features.Single(f=>f.Id=="vpn").State==expectedVpn && features.Single(f=>f.Id=="ttl").State==expectedTtl,
        "B29 observations retain the per-component requirement for "+fact);
}
Check(FirmwareResearchEngine.Evaluate(productionSpec,b29Results,"b29","complete")
    .Where(f=>f.Id is "vpn" or "ttl").All(f=>f.State=="prerequisites_met"),"B29 measured VPN and TTL prerequisites");
var b28Profile=productionSpec.Profiles.Single(p=>p.Id=="b28");
foreach(var (key,foreign) in new[]{("firmware_sha256",b28Profile.FirmwareSHA256!),("router_sha256",b28Profile.RouterSHA256),("mdm_sha256",b28Profile.IdentityRequirements!.Single().Expected)})
 foreach(var value in new[]{foreign,"not-assessed"})
 {
  var mixed=b27Results.Select(p=>p.Id=="firmware-hashes"?p with {Facts=p.Facts.ToDictionary(x=>x.Key,x=>x.Key==key?value:x.Value)}:p).ToArray();
  var profile=FirmwareResearchEngine.MatchProfile(productionSpec,mixed);
  Check(profile is null,"B27 mixed or unmeasured identity tuple cannot match: "+key);
  Check(FirmwareResearchEngine.Evaluate(productionSpec,mixed,profile,"complete").Where(f=>new[]{"ttl","vpn","physical-euicc"}.Contains(f.Id)).All(f=>f.State=="unknown"),"mixed B27 identity cannot certify firmware-dependent adapters");
 }
var b27Passive=b27Results.Select(p=>p.Id=="esim-components"?p with {Facts=p.Facts.ToDictionary(x=>x.Key,x=>x.Key=="physical_euicc_management"?"not-assessed":x.Value)}:p).ToArray();
Check(FirmwareResearchEngine.Evaluate(productionSpec,b27Passive,"b27","complete").Single(f=>f.Id=="physical-euicc").State=="unknown","passive B27 collection cannot certify physical eUICC access");
var b27WrongIPA=b27Results.Select(p=>p.Id=="ipa-runtime"?p with {Facts=p.Facts.ToDictionary(x=>x.Key,x=>x.Key=="ipacm_sha256"?"95385816da7b2edb9a977cee328c091753463fcd4a70a67fa1676e8b335c11c0":x.Value)}:p).ToArray();
Check(FirmwareResearchEngine.Evaluate(productionSpec,b27WrongIPA,"b27","complete").Single(f=>f.Id=="ttl").State=="blocked","B27 TTL rejects a B31 IPA daemon");
foreach(var item in productionSpec.Profiles.Single(p=>p.Id=="b04").IdentityRequirements!)
 foreach(var value in new[]{"not-assessed","wrong"})
 {
  var results=ProfileResults("b04").Select(p=>p.Id==item.Probe?p with {Facts=p.Facts.ToDictionary(x=>x.Key,x=>x.Key==item.Fact?value:x.Value)}:p).ToArray();
  Check(FirmwareResearchEngine.MatchProfile(productionSpec,results) is null,"B04 missing or wrong identity evidence cannot match "+item.Fact);
 }
Check(FirmwareResearchEngine.MatchProfile(productionSpec,ProfileResults("b04").Where(p=>p.Id!="release").ToArray()) is null,"B04 binary without version observation is unidentified");
try { (productionSpec with {Profiles=[new("invalid",null,"router","aarch64")]}).Validate();throw new Exception("empty identity accepted"); }
catch(InvalidDataException) { Check(true,"hash-free profile requires explicit identity evidence"); }
foreach(var id in new[]{"b31","b28","b04"})
{
 var facts=new Dictionary<string,Dictionary<string,string>>();
 foreach(var feature in productionSpec.Features)
  foreach(var item in feature.Requirements.Where(r=>r.Profiles is null || r.Profiles.Contains(id)))
  {if(!facts.ContainsKey(item.Probe))facts[item.Probe]=new();facts[item.Probe][item.Fact]=item.Expected;}
 var results=productionSpec.Probes.Select(p=>new ResearchProbeResult(p.Id,p.Title,p.Category,"","success",0,"","",0,DateTimeOffset.UtcNow,false,facts.GetValueOrDefault(p.Id)??[])).ToArray();
 var supported=FirmwareResearchEngine.Evaluate(productionSpec,results,id,"complete");
 Check(supported.Where(f=>new[]{"ttl","vpn","agent","launcher","screen-localization","diagnostic-apps","opkg"}.Contains(f.Id)).All(f=>f.State=="prerequisites_met"),id+" independent components assessed individually");
 Check(supported.Where(f=>new[]{"imei","modem-backup","full-backup","physical-euicc"}.Contains(f.Id)).All(f=>f.State=="prerequisites_met"),id+" evaluates matching measured feature prerequisites without a B31-only gate");
 var noEuiccProof=results.Select(p=>p.Id=="esim-components"?p with {Facts=p.Facts.ToDictionary(x=>x.Key,x=>x.Key=="physical_euicc_management"?"not-assessed":x.Value)}:p).ToArray();
 Check(FirmwareResearchEngine.Evaluate(productionSpec,noEuiccProof,id,"complete").Single(f=>f.Id=="physical-euicc").State=="unknown",id+" firmware identity alone cannot confirm a physical eUICC");
 var noRadioImage=results.Select(p=>p.Id=="firmware-hashes"?p with {Facts=p.Facts.ToDictionary(x=>x.Key,x=>x.Key=="firmware_image_present"?"0":x.Value)}:p).ToArray();
 Check(FirmwareResearchEngine.Evaluate(productionSpec,noRadioImage,id,"complete").Where(f=>new[]{"modem-backup","full-backup","physical-euicc"}.Contains(f.Id)).All(f=>f.State=="blocked"),id+" missing measured image blocks raw backup and eUICC prerequisites");
 facts["ipa-runtime"]["ipacm_sha256"]=id=="b28"?"95385816da7b2edb9a977cee328c091753463fcd4a70a67fa1676e8b335c11c0":"a8a90ee631a3e8de3266d1d4231e455c34fd0b0d1ad570e7c4d0dcd09eea1c54";
 Check(FirmwareResearchEngine.Evaluate(productionSpec,results,id,"complete").Single(f=>f.Id=="ttl").State=="blocked",id+" rejects mismatched IPA daemon");
}
var tampered=Path.Combine(Path.GetTempPath(),"tampered-research-"+Guid.NewGuid().ToString("N")+".json");
try {File.WriteAllText(tampered,File.ReadAllText(bundled)+" ");try {ResearchSpec.Load(tampered);throw new Exception("tampered spec accepted");}catch(InvalidDataException) {Check(true,"modified probe commands rejected before execution");}}finally {File.Delete(tampered);}
var fingerprint=new string('a',64);var boot=new string('b',64);
ResearchCommandResult Ok(string value)=>new("success",0,value,"");
var text=new ResearchText("Проверка","Check");
var spec=new ResearchSpec(1,1,[new("b31","firmware","router","aarch64")],
 [new("fingerprint",text,"identity","fingerprint",10,16384),new("identity",text,"identity","identity",10,16384),new("firmware-hashes",text,"identity","hashes",10,16384),new("tools",text,"apps","tools",10,16384)],
 [new("imei",text,["b31"],[new("identity","root","1",text),new("tools","tool","1",text)],text),new("read",text,[],[new("identity","root","1",text)],text)]);
ResearchCommandResult Baseline(string command)=>command switch { "fingerprint"=>Ok($"FR_FACT cid_sha256={fingerprint}\nFR_FACT boot_sha256={boot}\n"),"identity"=>Ok("FR_FACT architecture=aarch64\nFR_FACT root=1\n"),"hashes"=>Ok("FR_FACT firmware_sha256=firmware\nFR_FACT router_sha256=router\n"),"tools"=>Ok("FR_FACT tool=1\n"),_=>Ok("0") };
async Task<ResearchReport> Run(FakeFactory factory,string mode="ADB",CancellationToken ct=default)=>await new FirmwareResearchEngine(spec,factory,new ResearchRedactor()).CollectAsync(mode,null,null,ct);
var factory=new FakeFactory(new FakeShell("ADB",Baseline));var report=await Run(factory);
Check(report.Profile=="b31" && report.Features.All(x=>x.State=="prerequisites_met"),"matched profile and conjunctive prerequisites");
Check(FirmwareResearchEngine.Evaluate(spec,report.Probes,"b02-experimental","complete")[0].State=="blocked","known unsupported firmware is blocked, not unknown");
var sentinelResults=report.Probes.Select(p=>p.Id=="tools"?p with {Facts=new Dictionary<string,string> { ["tool"]="not-assessed" }}:p).ToArray();
Check(FirmwareResearchEngine.Evaluate(spec,sentinelResults,"b31","complete")[0].State=="unknown","not-assessed sentinel is unknown");
var platformSpec=spec with {Features=[new("platform",text,[],[new("tools","absent","1",text,["macos"])],text)]};
Check(FirmwareResearchEngine.Evaluate(platformSpec,report.Probes,"b31","complete")[0].State=="prerequisites_met","macOS-only requirement does not block Windows");
Check(factory.Shell.Commands.Count==10,"fingerprints checked before and after each probe");
factory=new(new FakeShell("ADB",command=>command=="hashes"?Ok("FR_FACT firmware_sha256=unknown\nFR_FACT router_sha256=router\n"):Baseline(command)));
report=await Run(factory);Check(report.Profile is null && report.Features[0].State=="unknown" && report.Probes.Any(p=>p.Id=="tools"&&p.Status=="success"),"unknown firmware still collected; never marked compatible");
factory=new(new FakeShell("ADB",command=>command=="identity"?Ok("FR_FACT architecture=aarch64\nFR_FACT root=0\n"):Baseline(command)));
report=await Run(factory);Check(report.Features.All(x=>x.State=="blocked"),"non-root evidence blocks root prerequisites but permits read-only research");
factory=new(new FakeShell("ADB",command=>command=="tools"?new("failed",127,"","tool: not found"):Baseline(command)));
report=await Run(factory);Check(report.Features[0].State=="unknown" && report.Probes.Single(p=>p.Id=="tools").ExitCode==127,"missing command preserved as failure, not compatibility");
factory=new(new FakeShell("ADB",command=>command=="tools"?new("timeout",null,"partial","timeout"):Baseline(command)));
report=await Run(factory);Check(report.Probes.Single(p=>p.Id=="tools").Status=="timeout" && report.Features[0].State=="unknown","timeout and partial output kept");
factory=new(new FakeShell("ADB",Baseline)) {List="one device usb:1\ntwo device usb:2\n"};report=await Run(factory);
Check(factory.Opened==0 && report.Probes.Any(p=>p.Stderr.Contains("Multiple USB")),"multiple USB devices never select first");
factory=new(new FakeShell("ADB",Baseline)) {UsbSerial="different-usb"};report=await Run(factory);
Check(factory.Opened==0 && report.Probes.Any(p=>p.Stderr.Contains("not confirmed as the single USB")),"single serial requires adb USB selector proof");
var fingerprints=0;factory=new(new FakeShell("ADB",command=>command=="fingerprint" && ++fingerprints>2?Ok("FR_FACT cid_sha256="+new string('c',64)+"\n"):Baseline(command)));report=await Run(factory);
Check(report.Outcome=="device_changed" && report.Probes.Single(p=>p.Id=="tools").Status=="skipped" && report.Features.All(p=>p.State!="prerequisites_met"),"identity change stops collection and removes positive conclusions");
Check(report.Observations is { Length: >0 } && report.Observations.All(o=>o.Status=="not-assessed" && o.Value is null), "Interrupted observations never mix results from different devices");
factory=new(new FakeShell("ADB",command=>command=="fingerprint"?new("failed",127,"","sha256sum missing"):Baseline(command)));report=await Run(factory);
Check(report.Outcome=="partial" && report.Probes.Single(p=>p.Id=="tools").Status=="success" && report.BindingStrength=="transport-only" && report.Features.All(x=>x.State!="prerequisites_met"),"missing fingerprint tool permits observations without authorization");
factory=new(new FakeShell("ADB",Baseline)) {SshConfigured=true,SshError=new SshTrustException("host key mismatch",new SocketException())};report=await Run(factory,"Автоматически");
Check(factory.ListCalls==0 && report.Probes.Any(p=>p.Stderr.Contains("host key mismatch")),"host-key mismatch stops before ADB fallback");
factory=new(new FakeShell("ADB",Baseline)) {SshConfigured=true,SshError=new InvalidDataException("invalid pinned key")};report=await Run(factory,"Автоматически");
Check(factory.ListCalls==0,"invalid pin does not fall back");
factory=new(new FakeShell("ADB",Baseline)) {SshConfigured=true,SshError=new SocketException((int)SocketError.ConnectionRefused)};report=await Run(factory,"Автоматически");
Check(factory.ListCalls==1 && report.Channel=="ADB","automatic fallback only for unavailable SSH");
factory=new(new FakeShell("ADB",Baseline)) {SshConfigured=true,SshError=new SocketException((int)SocketError.ConnectionRefused)};report=await Run(factory,"SSH");
Check(factory.ListCalls==0,"manual SSH never falls back");
factory=new(new FakeShell("ADB",Baseline)) {SshConfigured=true,SshResponse=new("timeout",null,"id output","command timeout",ConnectionEstablished:true)};report=await Run(factory,"Автоматически");
Check(factory.ListCalls==0,"SSH command timeout after connection never falls back");
factory=new(new FakeShell("ADB",Baseline)) {SshConfigured=true,SshError=new Renci.SshNet.Common.SshAuthenticationException("permission denied")};report=await Run(factory,"Автоматически");
Check(factory.ListCalls==0 && report.Probes.Any(p=>p.Stderr.Contains("permission denied")),"SSH authentication error preserved without fallback");
var cid="0123456789abcdef0123456789abcdef";var expectedCid=Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(cid+"\n")));
Check(FirmwareResearchEngine.HashSavedCid("  "+cid+"\n")==expectedCid,"saved CID uses sysfs newline hash");
factory=new(new FakeShell("ADB",Baseline));report=await new FirmwareResearchEngine(spec,factory,new ResearchRedactor()).CollectAsync("ADB",expectedCid,null,CancellationToken.None);
Check(report.Outcome=="device_changed" && report.Probes.Single(p=>p.Id=="tools").Status=="skipped","single USB is checked against saved identity");
factory=new(new FakeShell("ADB",Baseline)) {List="one device usb:1\ntwo device usb:2\n",CandidateShells=new Dictionary<string,IResearchShell> { ["one"]=new FakeShell("ADB",command=>command=="fingerprint"?Ok($"FR_FACT cid_sha256={expectedCid}\nFR_FACT boot_sha256={boot}\n"):Baseline(command)), ["two"]=new FakeShell("ADB",Baseline) }};
report=await new FirmwareResearchEngine(spec,factory,new ResearchRedactor()).CollectAsync("ADB",expectedCid,null,CancellationToken.None);
Check(report.Features.All(x=>x.State=="prerequisites_met") && report.Probes.Count(p=>p.Id.StartsWith("adb-candidate-"))==2,"multiple USB selected only by saved CID and candidates recorded");
using(var cancel=new CancellationTokenSource()) { factory=new(new FakeShell("ADB",command=> { if(command=="identity")cancel.Cancel();return Baseline(command); }));report=await Run(factory,ct:cancel.Token);Check(report.Outcome=="cancelled"&&report.Probes.Any(p=>p.Status=="skipped"),"cancel produces exportable partial snapshot"); }
var secret="my-private-password";var raw="{\"password\":\"my-private-password\",\"psk\":\"wifi pass\",\"token\":\"access-token\"}\nimei=123456789012345 imsi=1234567890123456\nSSID=SecretNetwork\nkey='secret key' cookie=abc\n-----BEGIN PRIVATE KEY-----\nVerySecret\n-----END PRIVATE KEY-----\nfe80::1234 1.2.3.4 aa:bb:cc:dd:ee:ff\nvless://secret-uuid@host.example:443#private\none device usb:1\n0123456789abcdef0123456789abcdef\nFR_FACT cid_sha256="+fingerprint;
var cleaned=new ResearchRedactor([secret]).Clean(raw);
var permissionFacts="FR_FACT startup_rc_local_uid=0\nFR_FACT startup_rc_local_gid=0\nFR_FACT startup_rc_local_mode=775\nFR_FACT startup_rc_local_links=1\n";
Check(new ResearchRedactor().Clean(permissionFacts)==permissionFacts,"startup permission facts survive privacy redaction without looking like IPv6");
var metadataFactory=new FakeFactory(new FakeShell("ADB",command=>command=="identity"?Ok(Baseline(command).Stdout+"FR_FACT main_2g_iface=1\nFR_FACT private_key=RAW_PRIVATE_CANARY\n"):Baseline(command)));
var metadataCollected=await new FirmwareResearchEngine(spec,metadataFactory,new ResearchRedactor(["main","RAW_PRIVATE_CANARY"])).CollectAsync("ADB",null,null,CancellationToken.None);
var metadataProbe=metadataCollected.Probes.Single(p=>p.Id=="identity");
Check(metadataProbe.Facts["main_2g_iface"]=="1" && !metadataProbe.Stdout.Contains("main_2g_iface") && !metadataProbe.Stdout.Contains("RAW_PRIVATE_CANARY") && metadataProbe.Facts["private_key"]!="RAW_PRIVATE_CANARY","collection preserves typed field names while raw credentials remain redacted");
var publicMetadata=new Dictionary<string,string> {
 ["tool_chpasswd"]="1",["tmp_private_stage_parent"]="1",["private_opkg_present"]="not-assessed",["secret_contents_collected"]="0",
 ["component_private_bin_path"]="present",["component_private_bin_uid"]="0",["component_private_bin_mode"]="700",["component_private_bin_links"]="2",
 ["main_2g_iface"]="1",["main_5g_iface"]="0",["wifi_main_2g_disabled"]="0",["wifi_main_5g_disabled"]="1",
 ["wifi_main_2g_device"]="wifi0",["wifi_main_5g_device"]="wifi1",["wifi_main_2g_network"]="lan",["wifi_main_5g_network"]="other",
 ["wifi_guest_2g_guest_remaining"]="0",["wifi_guest_5g_guest_remaining"]="not-assessed" };
var metadataFacts=new Dictionary<string,string>(publicMetadata) { ["private_key"]="1",["tmp_private_stage_parent_secret"]="RAW_PRIVATE_CANARY",["arbitrary_fact"]="RAW_PRIVATE_CANARY" };
var metadataReport=report with {
 Probes=[new("metadata",text,"metadata","","success",0,"password=RAW_PRIVATE_CANARY","",0,DateTimeOffset.UtcNow,false,metadataFacts)],
 Observations=publicMetadata.Select((fact,index)=>new ResearchObservationResult("metadata-"+index,text,"metadata",fact.Key,"known",fact.Value,"success",0)).ToArray() };
var metadataCleaner=new ResearchRedactor(["main","RAW_PRIVATE_CANARY"]);
var metadataPayload=ResearchReportFiles.BuildExportFiles(metadataReport,metadataCleaner.Clean)["report.json"];
var exportedMetadata=JsonSerializer.Deserialize<ResearchReport>(metadataPayload,ResearchSpec.Json)!;
Check(publicMetadata.All(f=>exportedMetadata.Probes[0].Facts[f.Key]==f.Value && exportedMetadata.Observations!.Single(o=>o.Fact==f.Key).Value==f.Value),"fixed typed metadata survives export and registered-secret name collisions");
Check(!Encoding.UTF8.GetString(metadataPayload).Contains("RAW_PRIVATE_CANARY") && exportedMetadata.Probes[0].Facts["private_key"]!="1","metadata exception does not preserve credential fields or raw credentials");
Check(new[]{("component_private_bin_mode","888"),("component_private_bin_uid","4294967296"),("component_private_bin_links","1\n"),("tmp_private_stage_parent","password"),("wifi_main_2g_network","private-network"),("wifi_guest_2g_guest_remaining","1234567890"),("private_key","1"),("unknown_private_metadata","0")}.All(item=>!ResearchExportMetadata.IsPublic(item.Item1,item.Item2)),"metadata projection rejects unknown keys, out-of-range values and malformed types");
Check(!new ResearchRedactor().Clean("{\"password\":\"unterminated secret with spaces").Contains("secret with spaces"),"truncated quoted secrets remain redacted");
Check(!new[]{secret,"wifi pass","access-token","123456789012345","SecretNetwork","secret key","VerySecret","1.2.3.4","aa:bb:cc:dd:ee:ff","secret-uuid","one device","0123456789abcdef0123456789abcdef"}.Any(cleaned.Contains) && cleaned.Contains(fingerprint),"redaction removes JSON/shell secrets, identities, VPN URLs and addresses but retains SHA256");
factory=new(new FakeShell("ADB",Baseline));report=await Run(factory);
var folder=Path.Combine(Path.GetTempPath(),"firmware-research-tests-"+Guid.NewGuid().ToString("N"));Directory.CreateDirectory(folder);
try
{
 var json=Path.Combine(folder,"latest.json");ResearchReportFiles.Save(report,json);var loaded=ResearchReportFiles.Load(json)!;var zipPath=Path.Combine(folder,"report.zip");ResearchReportFiles.Export(loaded,zipPath);
 var oldPath = Path.Combine(folder, "revision-15.json");
 var oldJson = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllBytes(json))!.AsObject();
 oldJson["specificationRevision"] = 15;
 oldJson["specificationSHA256"] = "983086f40b7d4ea4065b2a1ac097e19d25bfdc9fde9771d9c133f3aa65596404";
 oldJson.Remove("observations");
 File.WriteAllText(oldPath, oldJson.ToJsonString());
 var oldBytes = File.ReadAllBytes(oldPath);
 var oldReport = ResearchReportFiles.Load(oldPath)!;
 var oldExport = JsonSerializer.Deserialize<ResearchReport>(ResearchReportFiles.BuildExportFiles(oldReport)["report.json"], ResearchSpec.Json)!;
 Check(oldExport.SpecificationRevision == 15 && oldExport.SpecificationSHA256 == oldReport.SpecificationSHA256 &&
       oldExport.Observations == null && oldExport.Probes.Length == loaded.Probes.Length && oldBytes.SequenceEqual(File.ReadAllBytes(oldPath)),
       "older stored survey exports with its original revision, without rewriting the source");
 using var zip=ZipFile.OpenRead(zipPath);Check(zip.Entries.Any(e=>e.FullName=="REPORT_RU.md") && zip.Entries.Any(e=>e.FullName=="REPORT_EN.md") && zip.Entries.All(e=>!e.FullName.Contains("..")),"snapshot reload and bilingual ZIP structure");
 using var stream=zip.GetEntry("manifest.json")!.Open();using var manifest=JsonDocument.Parse(stream);
 foreach(var entry in manifest.RootElement.GetProperty("files").EnumerateArray()) { var file=zip.GetEntry(entry.GetProperty("path").GetString()!)!;using var data=file.Open();Check(Convert.ToHexStringLower(SHA256.HashData(data))==entry.GetProperty("sha256").GetString(),"ZIP checksum "+file.FullName); }
 File.WriteAllText(Path.Combine(folder,"unrelated-passwords.txt"),"not-in-zip");Check(!zip.Entries.Any(e=>e.Name=="unrelated-passwords.txt"),"ZIP never enumerates local storage");
 var oversized=Path.Combine(folder,"oversized");using(var big=File.Create(oversized))big.SetLength(8193);try {ResearchReportFiles.ReadBoundedFile(oversized,8192);throw new Exception("oversize accepted");}catch(InvalidDataException){Check(true,"local input is capped before allocation");}
 if(!OperatingSystem.IsWindows())
 {
   var link=Path.Combine(folder,"linked-report.json");File.CreateSymbolicLink(link,json);
   try {ResearchReportFiles.Load(link);throw new Exception("link accepted");}catch(InvalidDataException){Check(true,"report symlink rejected");}
   var adb=Path.Combine(folder,"fake-adb");File.WriteAllText(adb,"#!/bin/sh\n[ \"$1\" = '-s' ] || exit 9\neval \"$4\"\n");File.SetUnixFileMode(adb,UnixFileMode.UserRead|UnixFileMode.UserWrite|UnixFileMode.UserExecute);
   var failedAdb=Path.Combine(folder,"failed-adb");File.WriteAllText(failedAdb,"#!/bin/sh\necho 'device offline' >&2\nexit 1\n");File.SetUnixFileMode(failedAdb,UnixFileMode.UserRead|UnixFileMode.UserWrite|UnixFileMode.UserExecute);
   var noTransport=await new ResearchAdbShell(failedAdb,"usb123").ExecuteAsync("id",3,1024,CancellationToken.None);
   Check(noTransport.LocalExitCode==1 && noTransport.ExitCode is null && noTransport.Status=="failed" && noTransport.Stderr.Contains("device offline"),"local ADB failure has no invented remote exit status");
   var localAdb=new ResearchAdbShell(adb,"usb123");
   var failed=await localAdb.ExecuteAsync("printf partial; printf diagnostic >&2; exit 7",3,1024,CancellationToken.None);
   Check(failed.LocalExitCode==0 && failed.ExitCode==7 && failed.Stdout=="partial" && failed.Stderr=="diagnostic","ADB preserves local exit zero versus remote exit seven and stderr");
   var timed=await localAdb.ExecuteAsync("printf early; sleep 10",1,1024,CancellationToken.None);Check(timed.Status=="timeout" && timed.Stdout=="early","ADB timeout preserves bounded partial output");
   var inherited=await localAdb.ExecuteAsync("sleep 20 & fr_test_child=$!; printf '%s\\n' \"$fr_test_child\"",1,1024,CancellationToken.None);
   var childText=inherited.Stdout.Split('\n')[0].Trim();
   if(int.TryParse(childText,out var childPid)) { try { using var child=System.Diagnostics.Process.GetProcessById(childPid);child.Kill();await child.WaitForExitAsync(); }catch(ArgumentException) { } }
   Check(inherited.Status=="timeout" && inherited.Stderr.Contains("Incomplete capture"),"inherited child pipe after parent exit is timeout, never success");
   var truncated=await localAdb.ExecuteAsync("awk 'BEGIN{for(i=0;i<10000;i++)printf \"x\"}'",3,1024,CancellationToken.None);Check(truncated.Status=="truncated" && truncated.Stdout.Length==1024 && truncated.ExitCode==0,"ADB truncation retains remote result marker from tail");
 }

}
finally { Directory.Delete(folder,true); }
var capture=new ResearchCapture(4096);var captured=await capture.ReadAsync(new MemoryStream(new byte[65536]),CancellationToken.None);Check(capture.Truncated && captured.Text.Length==4096 && captured.Tail.Length==512,"capture retains bounded prefix and tail while draining");
Check(FirmwareResearchEngine.ParseAdb("emulator-5554 device\n192.168.1.1:5555 device\nusb123 device transport_id:1\nadb-test._adb-tls-connect._tcp device\nauth unauthorized\n").SequenceEqual(["usb123"]),"Windows USB descriptors accepted, TCP/emulator/unauthorized excluded");
Console.WriteLine($"{passed} research checks passed; no physical modem used.");

sealed class FakeShell(string channel,Func<string,ResearchCommandResult> execute):IResearchShell
{
 public string Channel=>channel;public List<string> Commands {get;}=[];
 public Task<ResearchCommandResult> ExecuteAsync(string command,int seconds,int maxBytes,CancellationToken ct) {ct.ThrowIfCancellationRequested();Commands.Add(command);return Task.FromResult(execute(command));}
}
sealed record CapabilityCases(Dictionary<string,Dictionary<string,string>> Facts, CapabilityCase[] Cases);
sealed record CapabilityCase(string Name, Dictionary<string,string> Expected, string? Probe=null, string? Fact=null,
    string? Value=null, string? FailedProbe=null, bool PartialBinding=false);

sealed class FakeFactory(FakeShell shell):IResearchTransportFactory
{
 public bool SshConfigured {get;set;} public Exception? SshError {get;set;} public ResearchCommandResult? SshResponse {get;set;} public Dictionary<string,IResearchShell>? CandidateShells {get;set;}public int ListCalls,Opened;public string List="usb123 device transport_id:1\n";public string UsbSerial="usb123";public FakeShell Shell=>shell;
 public IResearchShell OpenSsh()=>SshError is not null?throw SshError:SshResponse is null?shell:new FakeShell("SSH",_=>SshResponse);
 public Task<ResearchCommandResult> ListAdbAsync(CancellationToken ct) {ListCalls++;return Task.FromResult(new ResearchCommandResult("success",0,List,""));}
 public Task<ResearchCommandResult> SingleUsbSerialAsync(CancellationToken ct)=>Task.FromResult(new ResearchCommandResult("success",0,UsbSerial,""));
 public IResearchShell OpenAdb(string serial) {Opened++;return CandidateShells?.GetValueOrDefault(serial)??shell;}
}
