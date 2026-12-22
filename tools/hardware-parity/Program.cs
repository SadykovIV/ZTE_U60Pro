using System.Text.Json;
using ZteImeiStudio.Windows.Research;

var plan = ModemCapabilities.Plan(ResearchSpec.Load(args[0]));
var cases = JsonSerializer.Deserialize<Sample[]>(File.ReadAllText(args[1]), ResearchSpec.Json)!;
foreach (var sample in cases)
{
    var measured = plan.Probes.Select(p => new ResearchProbeResult(p.Id, p.Title, p.Category, "",
        "success", 0, "", "", 0, DateTimeOffset.UnixEpoch, false, sample.Facts.GetValueOrDefault(p.Id) ?? new())).ToArray();
    var profile = FirmwareIdentityAdapter.Match(plan, measured);
    var rows = CapabilityPolicy.Evaluate(plan, measured, profile, sample.Lost ? "cancelled" : "complete", sample.Bound);
    var output = rows.ToDictionary(row => row.Id, row => row.State);
    output["_profile"] = profile ?? "";
    Console.WriteLine(JsonSerializer.Serialize(output));
}

record Sample(Dictionary<string, Dictionary<string, string>> Facts, bool Bound, bool Lost);
