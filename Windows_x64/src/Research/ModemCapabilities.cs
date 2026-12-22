namespace ZteImeiStudio.Windows.Research;

// Contains only presentation data. Never pass a survey result into an installer.
public sealed record ModemCapabilities(DateTimeOffset CheckedAt, string? Profile, bool BindingComplete,
    bool Partial, IReadOnlyList<ResearchFeatureResult> Features)
{
    internal static ResearchSpec Plan(ResearchSpec manifest)
    {
        var features = manifest.Features.Where(f => HardwareCatalog.Destinations.ContainsKey(f.Id)).ToArray();
        var probes = manifest.Probes.Where(p => HardwareCatalog.Probes.Contains(p.Id, StringComparer.Ordinal)).ToArray();
        if (manifest.Revision != HardwareCatalog.Revision ||
            !HardwareCatalog.Probes.SequenceEqual(probes.Select(p => p.Id)) ||
            !features.Select(f => f.Id).ToHashSet(StringComparer.Ordinal).SetEquals(HardwareCatalog.Destinations.Keys))
            throw new InvalidDataException("Incomplete capability specification.");
        var plan = manifest with { Features = features, Probes = probes, Observations = [] };
        plan.Validate();
        return plan;
    }

    internal static ModemCapabilities FromSurvey(ResearchReport report, ResearchSpec plan)
    {
        var ids = plan.Probes.Select(p => p.Id).ToHashSet(StringComparer.Ordinal);
        var measured = report.Probes.Where(p => ids.Contains(p.Id)).ToArray();
        if (report.Channel != "SSH" || report.Outcome is not ("complete" or "partial") ||
            report.SpecificationRevision != plan.Revision || measured.Length != ids.Count ||
            !ids.SetEquals(measured.Select(p => p.Id)) ||
            report.Probes.Any(p => p.Id == "collection-error") ||
            !measured.Any(p => p.Id != "fingerprint" && p is { Status: "success", ExitCode: 0, Truncated: false, LocalExitCode: null or 0 }))
            throw new InvalidDataException("Проверка прервана. Проверьте подключение и повторите.");
        var profile = FirmwareIdentityAdapter.Match(plan, measured);
        var bound = report.BindingStrength == "full";
        var rows = CapabilityPolicy.Evaluate(plan, measured, profile, report.Outcome, bound, interactive: true);
        return new(report.CompletedAt, profile, bound, report.Outcome != "complete", rows);
    }
}
