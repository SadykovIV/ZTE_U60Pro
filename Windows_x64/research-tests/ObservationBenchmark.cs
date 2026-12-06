using System.Collections;
using System.Security.Cryptography;
using System.Text.Json;
using ZteImeiStudio.Windows.Research;

static class ObservationBenchmark
{
    // Count source item reads. The metric is deterministic and independent of machine load.
    private sealed class Counted<T>(T[] items) : IReadOnlyList<T>
    {
        public int Reads { get; private set; }
        public int Count => items.Length;
        public T this[int index] { get { Reads++; return items[index]; } }
        public IEnumerator<T> GetEnumerator()
        {
            for (int i = 0; i < Count; i++) yield return this[i];
        }
        IEnumerator IEnumerable.GetEnumerator() => GetEnumerator();
    }

    public static void Run(ResearchSpec spec)
    {
        var probes = spec.Probes.Select(p => {
            var facts = (spec.Observations ?? []).Where(o => o.Probe == p.Id)
                .ToDictionary(o => o.Fact, _ => "fixture", StringComparer.Ordinal);
            facts.Add("synthetic_extra", "present");
            return new ResearchProbeResult(p.Id, p.Title, p.Category, "", "success", 0,
                "", "", 0, DateTimeOffset.UnixEpoch, false, facts);
        }).ToArray();
        var counted = new Counted<ResearchProbeResult>(probes);
        var observations = FirmwareResearchEngine.Observe(spec, counted);
        var digest = Convert.ToHexStringLower(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(observations)));
        Console.WriteLine($"Probes={counted.Count} observations={observations.Length} items_read={counted.Reads} sha256={digest}");
    }
}
