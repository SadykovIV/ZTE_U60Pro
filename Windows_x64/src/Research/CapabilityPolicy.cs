namespace ZteImeiStudio.Windows.Research;

// Pure evaluation for both the interactive survey and offline report.
internal static class CapabilityPolicy
{
    internal static ResearchFeatureResult[] Evaluate(ResearchSpec spec, IReadOnlyList<ResearchProbeResult> results,
        string? profile, string outcome, bool bindingComplete, bool interactive = false)
    {
        var indexed = results.ToLookup(result => result.Id, StringComparer.Ordinal);
        var interrupted = outcome is not ("complete" or "partial");
        return spec.Features.Select(feature =>
        {
            var reasons = new List<ResearchText>();
            var blocked = false;
            var unknown = false;
            var deferred = false;
            if (feature.Platforms is { Length: > 0 } && !feature.Platforms.Contains("windows"))
            {
                blocked = true;
                reasons.Add(new("Функция не реализована в Windows.", "This operation is not implemented on Windows."));
            }
            if (feature.Profiles.Length > 0 && profile is null)
            {
                unknown = true;
                reasons.Add(new("Нет совпадения с проверенным профилем прошивки", "No matching verified firmware profile"));
            }
            else if (feature.Profiles.Length > 0 && !feature.Profiles.Contains(profile!))
            {
                blocked = true;
                reasons.Add(new("Известная прошивка не поддерживается установщиком этой операции.",
                    "This known firmware is not supported by the operation installer."));
            }
            foreach (var requirement in feature.Requirements)
            {
                if (requirement.Platforms is { Length: > 0 } && !requirement.Platforms.Contains("windows")) continue;
                if (requirement.Profiles is not null && !requirement.Profiles.Contains(profile ?? "")) continue;
                var samples = indexed[requirement.Probe];
                var probe = samples.FirstOrDefault();
                if (samples.Count() != 1 || probe is not { Status: "success", ExitCode: 0, Truncated: false, LocalExitCode: null or 0 } ||
                    !probe.Facts.TryGetValue(requirement.Fact, out var actual))
                {
                    unknown = true;
                    reasons.Add(new(requirement.Label.Ru + ": неизвестно", requirement.Label.En + ": unknown"));
                }
                else if (interactive && actual == "not-assessed" && requirement.Probe == "esim-components" &&
                    (feature.Id == "physical-euicc" && requirement.Fact == "physical_euicc_management" ||
                     feature.Id == "native-esim" && requirement.Fact == "native_isdr_access"))
                {
                    // These slots need an explicit, separate card read. Preserve
                    // missing evidence, interrupted surveys and any other blockers.
                    deferred = true;
                }
                else if (HardwareCatalog.UnknownValues.Contains(actual, StringComparer.OrdinalIgnoreCase))
                {
                    unknown = true;
                    reasons.Add(new(requirement.Label.Ru + ": неизвестно", requirement.Label.En + ": unknown"));
                }
                else if (actual != requirement.Expected)
                {
                    blocked = true;
                    reasons.Add(new(requirement.Label.Ru + ": не выполнено", requirement.Label.En + ": not met"));
                }
            }
            if (interrupted)
                reasons.Add(new("Сбор прерван. Повторите проверку.", "Collection was interrupted. Check again."));
            if (!bindingComplete)
                reasons.Add(new("Не удалось подтвердить устройство и сеанс загрузки. Перед операцией нужна повторная проверка.",
                    "Device or boot identity is incomplete. Check again before proceeding."));
            var state = HardwareCatalog.Verdict(interrupted, blocked, unknown || !bindingComplete);
            if (deferred && state == "prerequisites_met") state = "needs_check";
            return new ResearchFeatureResult(feature.Id, feature.Title, state, reasons.ToArray(), feature.Limitations);
        }).ToArray();
    }
}
