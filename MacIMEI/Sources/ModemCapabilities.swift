import Foundation

extension SSHReadProof {
    func matchesResearchBinding(_ binding: [String: String]) -> Bool {
        for (key, value) in [("uid", uid), ("architecture", architecture)] {
            if let value, binding[key] != value { return false }
        }
        for (key, value) in [("cid", cid), ("boot", bootID)] {
            if let value, binding[key] != digest(Data((value + "\n").utf8)) { return false }
        }
        return true
    }
}

extension ResearchSpecification {
    /// Project the pinned manifest, preserving its order and per-probe limits.
    /// The archive keeps all three historical IDs for the same SSH installer.
    func forCapabilities() throws -> Self {
        let visible = features.filter { HardwareCatalog.destinations[$0.id] != nil }
        let selected = probes.filter { HardwareCatalog.probes.contains($0.id) }
        try require(revision == HardwareCatalog.revision && selected.map(\.id) == HardwareCatalog.probes &&
                    Set(visible.map(\.id)) == Set(HardwareCatalog.destinations.keys), "Incomplete capability specification")
        let plan = Self(schemaVersion: schemaVersion, revision: revision, profiles: profiles,
                        probes: selected, features: visible, observations: [])
        try plan.validate()
        return plan
    }
}

/// A point-in-time, presentation-only value. No device IDs, output, commands,
/// installer flags or paths to saved reports cross this boundary.
struct ModemCapabilities: Sendable {
    let checkedAt: Date
    let profile: String?
    let bindingComplete: Bool
    let partial: Bool
    let features: [ResearchFeatureResult]

    static func assess(_ report: FirmwareResearchReport, plan: ResearchSpecification,
                       proof: SSHReadProof) throws -> Self {
        try require(report.transport == "ssh" && report.authorization == "none" &&
                    report.continuityVerified == true && proof.matchesResearchBinding(report.binding) &&
                    ["complete", "partial"].contains(report.outcome) &&
                    report.specificationRevision == plan.revision &&
                    report.probes.map(\.id) == plan.probes.map(\.id) &&
                    report.probes.contains(where: { $0.id != "fingerprint" && $0.trusted }),
                    L10n.text("Проверка прервана. Проверьте подключение и повторите.", "Check interrupted. Verify the connection and try again."))
        let bound = FirmwareResearchCollector.bindingStrength(report.binding) == "full"
        let profile = FirmwareIdentityAdapter.match(plan, results: report.probes)
        let features = CapabilityPolicy.assess(plan, results: report.probes, profile: profile,
                                                         bindingComplete: bound, issuesOnly: true, interactive: true)
        return Self(checkedAt: Date(), profile: profile, bindingComplete: bound,
                    partial: report.outcome != "complete", features: features)
    }

    static func collect(root: URL, resources: URL, connection: Connection, session: ReadOnlyChannelSession,
                        cancellation: ResearchCancellation,
                        progress: @escaping @Sendable (Double) -> Void) throws -> Self {
        let plan = try ResearchSpecification.load(resources).forCapabilities()
        let engine = try ModemEngine(root: root, resources: resources, connection: connection)
        return try engine.locked {
            try require(session.sshEndpoint == ConnectionRouter.sshEndpoint(connection), "SSH endpoint changed")
            let shell = try session.requireSSH()
            let proof = shell.readProof
            let collector = FirmwareResearchCollector(specification: plan, connection: connection, mode: .ssh,
                resources: resources, cancellation: cancellation, expectedCID: proof.cid, secrets: [])
            collector.selectedSSHProof = proof
            let report = collector.collect(context: [:]) { _, fraction in progress(fraction) }
            if cancellation.cancelled { throw CancellationError() }
            try shell.verify()
            let snapshot = try assess(report, plan: plan, proof: proof)
            guard snapshot.features.contains(where: { $0.id == "full-restore" && $0.state == "needs_check" }) else { return snapshot }
            if cancellation.cancelled { throw CancellationError() }
            let check = try RestoreReadiness.inspect(session: shell, root: root)
            if cancellation.cancelled { throw CancellationError() }
            try shell.verify()
            return snapshot.resolvingRestore(check)
        }
    }
}
