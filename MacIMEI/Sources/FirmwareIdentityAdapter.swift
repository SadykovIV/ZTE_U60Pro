/// Require one unambiguous match using only observations from the current survey.
enum FirmwareIdentityAdapter {
    static func match(_ specification: ResearchSpecification, results: [ResearchProbeResult]) -> String? {
        guard Set(results.map(\.id)).count == results.count else { return nil }
        guard let identity = results.first(where: { $0.id == "identity" && $0.trusted }), let hashes = results.first(where: { $0.id == "firmware-hashes" && $0.trusted }) else { return nil }
        let matches = specification.profiles.filter { profile in
            guard hashes.facts["router_sha256"] == profile.routerSHA256 && identity.facts["architecture"] == profile.architecture else { return false }
            if let firmware = profile.firmwareSHA256 { guard hashes.facts["firmware_sha256"] == firmware else { return false } }
            else if (profile.identityRequirements ?? []).isEmpty { return false }
            return (profile.identityRequirements ?? []).allSatisfy { requirement in
                results.first { $0.id == requirement.probe && $0.trusted }?.facts[requirement.fact] == requirement.equals
            }
        }
        return matches.count == 1 ? matches[0].id : nil
    }
}
