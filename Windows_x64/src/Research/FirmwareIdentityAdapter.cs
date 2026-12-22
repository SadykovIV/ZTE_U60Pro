namespace ZteImeiStudio.Windows.Research;

// A version label alone cannot identify a device profile.
internal static class FirmwareIdentityAdapter
{
    internal static string? Match(ResearchSpec spec, IReadOnlyList<ResearchProbeResult> results)
    {
        if (results.Select(r => r.Id).Distinct(StringComparer.Ordinal).Count() != results.Count) return null;
        var trusted = results.Where(p => p is { Status: "success", ExitCode: 0, Truncated: false, LocalExitCode: null or 0 })
            .ToDictionary(p => p.Id, p => p.Facts, StringComparer.Ordinal);
        string? Fact(string probe, string fact) => trusted.GetValueOrDefault(probe)?.GetValueOrDefault(fact);
        var matches = spec.Profiles.Where(p =>
            p.Architecture == Fact("identity", "architecture") &&
            p.RouterSHA256 == Fact("firmware-hashes", "router_sha256") &&
            (p.FirmwareSHA256 is { } firmware
                ? firmware == Fact("firmware-hashes", "firmware_sha256")
                : p.IdentityRequirements is { Length: > 0 }) &&
            (p.IdentityRequirements ?? []).All(r => Fact(r.Probe, r.Fact) == r.Expected)).ToArray();
        return matches.Length == 1 ? matches[0].Id : null;
    }
}
