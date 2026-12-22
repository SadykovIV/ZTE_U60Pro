import Foundation

private struct Sample: Decodable {
    let facts: [String: [String: String]]
    let bound: Bool
    let lost: Bool
}

@main
struct Probe {
    static func main() throws {
        let resources = URL(fileURLWithPath: CommandLine.arguments[1])
        let plan = try ResearchSpecification.load(resources).forCapabilities()
        let input = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        let encoder = JSONEncoder()
        for sample in try JSONDecoder().decode([Sample].self, from: input) {
            let measured = plan.probes.map { probe in
                ResearchProbeResult(id: probe.id, title: probe.title, category: probe.category,
                                    command: "", outcome: "success", exitCode: 0, stdout: "", stderr: "",
                                    durationSeconds: 0, facts: sample.facts[probe.id] ?? [:])
            }
            let profile = FirmwareIdentityAdapter.match(plan, results: measured)
            let rows = CapabilityPolicy.assess(plan, results: measured, profile: profile,
                                               continuityLost: sample.lost, bindingComplete: sample.bound,
                                               issuesOnly: true)
            var output = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.state) })
            output["_profile"] = profile ?? ""
            print(String(decoding: try encoder.encode(output), as: UTF8.self))
        }
    }
}
