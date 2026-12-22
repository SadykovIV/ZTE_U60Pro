import Foundation

private enum Failure: Error { case assertion(String) }
private func check(_ value: @autoclosure () throws -> Bool, _ message: String) throws { if try !value() { throw Failure.assertion(message) } }
private let cid = "0123456789abcdef0123456789abcdef"
private let cidHash = digest(Data((cid + "\n").utf8))
private let bootHash = digest(Data("boot\n".utf8))
private let title = ResearchText(ru: "Проверка", en: "Probe")
private func specification() -> ResearchSpecification {
    ResearchSpecification(schemaVersion: 1, revision: 1,
        profiles: [.init(id: "b31", firmwareSHA256: "known", routerSHA256: "known-router", architecture: "aarch64")],
        probes: [.init(id: "identity", title: title, category: "identity", command: "id -u", timeoutSeconds: 1, maxBytes: 1024),
                 .init(id: "firmware-hashes", title: title, category: "identity", command: "sha256sum /firmware/image/modem.b16", timeoutSeconds: 1, maxBytes: 1024)],
        features: [.init(id: "imei", title: title, profiles: ["b31"], platforms: nil, requirements: [.init(probe: "identity", fact: "root", equals: "1", label: title)], limitations: title)])
}
private final class FakeRunner: ResearchProcessRunning {
    var streamed = 0
    func run(_ executable: URL, arguments: [String], timeout: TimeInterval, maxBytes: Int, cancellation: ResearchCancellation, input: ADBStreamInput?) throws -> ResearchCommandResult {
        guard let input else { return try run(executable, arguments: arguments, timeout: timeout, maxBytes: maxBytes, cancellation: cancellation) }
        streamed += 1
        var args = arguments; args[3] = "(" + input.auditOriginal + "); zte_code=$?; printf '\n" + input.result + "%s\n' \"$zte_code\""
        var value = try run(executable, arguments: args, timeout: timeout, maxBytes: maxBytes, cancellation: cancellation)
        value.stdout = Data((input.begin + "\n").utf8) + value.stdout
        return value
    }
    var calls: [[String]] = []; var sshFailure = "Connection refused"; var sshOutcome = "failed"; var devices = ["USB-SECRET"]
    var nonroot = false; var mismatch = false; var missingIdentity = false; var changeAfter = false; var probeCalls = 0
    var physicalMismatch = false; var losePhysicalAfterProbe = false
    var physicalDelay: TimeInterval = 0; var probeTimeouts = [TimeInterval]()
    var probeOutcome = "success"; var token: ResearchCancellation?; var cancelAfterFirst = false
    var remoteCode = 0; var omitFooter = false; var lineEnding = "\n"; var additionalFacts = ""
    func run(_ executable: URL, arguments: [String], timeout: TimeInterval, maxBytes: Int, cancellation: ResearchCancellation) throws -> ResearchCommandResult {
        calls.append(arguments)
        if executable.lastPathComponent == "ssh" { return .init(status: 255, stdout: Data(), stderr: Data(sshFailure.utf8), outcome: sshOutcome, duration: 0.01) }
        if arguments == ["version"] { return .init(status: 0, stdout: Data("Android Debug Bridge test".utf8), stderr: Data(), outcome: "success", duration: 0) }
        if arguments == ["-d", "get-serialno"] {
            if physicalDelay > 0 { Thread.sleep(forTimeInterval: physicalDelay) }
            let ok = devices.count == 1 && !(losePhysicalAfterProbe && probeCalls > 0)
            return .init(status: ok ? 0 : 1, stdout: Data((physicalMismatch ? "OTHER-USB" : devices.first ?? "").utf8), stderr: Data(), outcome: ok ? "success" : "failed", duration: 0)
        }
        if arguments == ["devices", "-l"] { return .init(status: 0, stdout: Data(("List of devices attached\n" + devices.map { $0 + " device usb:1 transport_id:1\n" }.joined()).utf8), stderr: Data(), outcome: "success", duration: 0) }
        try check(arguments.count == 4 && arguments[0] == "-s" && arguments[2] == "shell", "Unexpected mutation/tool command")
        let command = arguments[3]; guard let marker = ADBClient.shellMarker(in: command) else { throw Failure.assertion("No footer") }
        let output: String
        if command.contains(FirmwareResearchCollector.bootstrap) {
            output = "uid=\(nonroot ? "2000" : "0")\narchitecture=aarch64\n" + (missingIdentity ? "" : "cid=\(mismatch ? String(repeating: "a", count: 64) : cidHash)\nboot=\(changeAfter && probeCalls > 0 ? String(repeating: "b", count: 64) : bootHash)\n")
        } else {
            probeCalls += 1; probeTimeouts.append(timeout)
            if cancelAfterFirst { cancellation.cancel() }
            if command.contains("sha256sum") { output = "FR_FACT firmware_sha256=unknown\nFR_FACT router_sha256=known-router\n" }
            else { output = "FR_FACT uid=\(nonroot ? "2000" : "0")\nFR_FACT architecture=aarch64\nFR_FACT root=\(nonroot ? "0" : "1")\nSUPER-SECRET-WEB\npassword=unlabelled-value\nIMEI=867123456789017\n" }
        }
        let outcome = command.contains(FirmwareResearchCollector.bootstrap) ? "success" : probeOutcome
        let footer = !command.contains(FirmwareResearchCollector.bootstrap) && omitFooter ? "" : "\n" + marker + String(command.contains(FirmwareResearchCollector.bootstrap) ? 0 : remoteCode) + "\n"
        return .init(status: 0, stdout: Data((output + (command.contains(FirmwareResearchCollector.bootstrap) ? "" : additionalFacts) + footer).replacingOccurrences(of: "\n", with: lineEnding).utf8), stderr: Data(), outcome: outcome, duration: 0.02)
    }
}

@main struct FirmwareResearchTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("firmware-tests-" + UUID().uuidString)
        try secureDirectory(root); defer { try? FileManager.default.removeItem(at: root) }
        let assets = root.appendingPathComponent("Resources"); try secureDirectory(assets.appendingPathComponent("Onboarding"))
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "Resources/Onboarding/adb-stream.sh"), to: assets.appendingPathComponent("Onboarding/adb-stream.sh"))
        let adb = assets.appendingPathComponent("Onboarding/adb"); try savePrivate(Data("FAKE-ADB".utf8), adb)
        try saveJSON(["adb": digest(Data("FAKE-ADB".utf8))], assets.appendingPathComponent("Onboarding/SHA256.json"))
        let key = root.appendingPathComponent("key"), hosts = root.appendingPathComponent("known_hosts")
        try savePrivate(Data("fake".utf8), key); try savePrivate(Data("fake".utf8), hosts)
        let config = Connection(host: "192.168.0.1", port: "2222", keyPath: key.path, knownHostsPath: hosts.path)
        func collect(_ fake: FakeRunner, mode: ConnectionMode = .automatic, expected: String? = nil, secrets: [String] = ["SUPER-SECRET-WEB"]) -> FirmwareResearchReport {
            FirmwareResearchCollector(specification: specification(), connection: config, mode: mode, resources: assets, cancellation: ResearchCancellation(), expectedCID: expected, secrets: secrets, runner: fake).collect(context: ["appVersion": "test"]) { _, _ in }
        }
        for eol in ["\n", "\r\n", "\r\r\n"] {
            let fake = FakeRunner(); fake.lineEnding = eol
            let value = collect(fake, mode: .adb, expected: cid)
            try check(value.outcome == "complete" && value.binding["architecture"] == "aarch64" && value.probes.allSatisfy { $0.outcome == "success" && $0.remoteExitCode == 0 && !$0.stdout.contains("\r") }, "Research line endings lost remote result or binding")
            try check(value.probes.first { $0.id == "identity" }?.facts["root"] == "1", "Research root fact lost")
            let failed = FakeRunner(); failed.lineEnding = eol; failed.remoteCode = 1
            try check(collect(failed, mode: .adb).probes.allSatisfy { $0.outcome == "failed" && $0.localExitCode == 0 && $0.remoteExitCode == 1 }, "Research line ending failure became success")
        }
        print("PASS research LF/CRLF/CRCRLF bootstrap, facts, remote failures and report text")
        let longSpec = ResearchSpecification(schemaVersion: 1, revision: 1, profiles: [],
            probes: [.init(id: "long", title: title, category: "identity", command: "#" + String(repeating: "x", count: 4096) + "\nid -u", timeoutSeconds: 1, maxBytes: 1024)], features: [])
        let longRunner = FakeRunner()
        let longReport = FirmwareResearchCollector(specification: longSpec, connection: config, mode: .adb, resources: assets, cancellation: ResearchCancellation(), expectedCID: nil, secrets: [], runner: longRunner).collect(context: [:]) { _, _ in }
        try check(longRunner.streamed == 1 && longReport.outcome == "complete" && longReport.probes.first?.remoteExitCode == 0, "Long research command bypassed stream/remote proof")
        let normal = FakeRunner(), report = collect(normal)
        try check(report.transport == "adb" && report.outcome == "complete", "Unprepared unknown firmware should collect")
        try check(report.features[0].state == "unknown", "Unknown firmware must never certify writes")
        try check(report.probes.count == 2 && report.probes.allSatisfy { $0.outcome == "success" }, "Successful probe accounting")
        let encoded = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        let permissionFacts = "FR_FACT startup_rc_local_uid=0\nFR_FACT startup_rc_local_gid=0\nFR_FACT startup_rc_local_mode=775\nFR_FACT startup_rc_local_links=1\n"
        try check(ResearchRedactor(secrets: []).clean(permissionFacts) == permissionFacts, "Startup permission facts were redacted as an address")
        let metadataRunner = FakeRunner()
        metadataRunner.additionalFacts = "FR_FACT main_2g_iface=1\nFR_FACT private_key=RAW_PRIVATE_CANARY\n"
        let metadataCollected = collect(metadataRunner, secrets:["main", "SUPER-SECRET-WEB", "RAW_PRIVATE_CANARY"])
        try check(metadataCollected.probes.allSatisfy { $0.facts["main_2g_iface"] == "1" && !$0.stdout.contains("main_2g_iface") && !$0.stdout.contains("RAW_PRIVATE_CANARY") && $0.facts["private_key"] != "RAW_PRIVATE_CANARY" }, "Collection preserves exact typed field names while raw credentials remain redacted")
        let publicMetadata = ["tool_chpasswd":"1", "tmp_private_stage_parent":"1", "private_opkg_present":"not-assessed", "secret_contents_collected":"0",
                              "component_private_bin_path":"present", "component_private_bin_uid":"0", "component_private_bin_mode":"700", "component_private_bin_links":"2",
                              "main_2g_iface":"1", "main_5g_iface":"0", "wifi_main_2g_disabled":"0", "wifi_main_5g_disabled":"1",
                              "wifi_main_2g_device":"wifi0", "wifi_main_5g_device":"wifi1", "wifi_main_2g_network":"lan", "wifi_main_5g_network":"other",
                              "wifi_guest_2g_guest_remaining":"0", "wifi_guest_5g_guest_remaining":"not-assessed"]
        var metadataReport = report
        metadataReport.probes = [.init(id:"metadata", title:title, category:"metadata", command:"", outcome:"success", exitCode:0, stdout:"password=RAW_PRIVATE_CANARY", stderr:"", durationSeconds:0,
                                      facts:publicMetadata.merging(["private_key":"1", "tmp_private_stage_parent_secret":"RAW_PRIVATE_CANARY", "arbitrary_fact":"RAW_PRIVATE_CANARY"]) { _, new in new })]
        metadataReport.observations = publicMetadata.sorted { $0.key < $1.key }.enumerated().map { index, fact in
            .init(id:"metadata-\(index)", title:title, probe:"metadata", fact:fact.key, state:"known", value:fact.value, sourceStatus:"success", sourceExitCode:0, reason:nil)
        }
        let metadataPayload = try FirmwareResearchArchive.textPayloads(metadataReport, secrets:["main", "RAW_PRIVATE_CANARY"]).first { $0.path == "report.json" }!.data
        let exportedMetadata = try JSONDecoder().decode(FirmwareResearchReport.self, from:metadataPayload)
        for (key, value) in publicMetadata {
            try check(exportedMetadata.probes[0].facts[key] == value && exportedMetadata.observations?.first { $0.fact == key }?.value == value, "Fixed typed metadata survives export and registered-secret name collisions: " + key)
        }
        let metadataText = String(decoding:metadataPayload, as:UTF8.self)
        try check(!metadataText.contains("RAW_PRIVATE_CANARY") && exportedMetadata.probes[0].facts["private_key"] != "1", "Metadata exception must not preserve credential fields or raw credentials")
        for (key, value) in [("component_private_bin_mode","888"), ("component_private_bin_uid","4294967296"), ("component_private_bin_links","1\n"), ("tmp_private_stage_parent","password"), ("wifi_main_2g_network","private-network"), ("wifi_guest_2g_guest_remaining","1234567890"), ("private_key","1"), ("unknown_private_metadata","0")] {
            try check(!ResearchExportMetadata.isPublic(key,value), "Public metadata projection rejects an unknown key or invalid type")
        }
        try check(!encoded.contains("SUPER-SECRET-WEB") && !encoded.contains("867123456789017") && !encoded.contains("USB-SECRET") && !encoded.contains(cid), "Secrets escaped report")
        let manual = FakeRunner(); let manualReport = collect(manual, mode: .ssh)
        try check(manualReport.transport == "none" && manual.calls.count == 1 && manualReport.probes.allSatisfy { $0.outcome == "skipped" }, "Manual SSH must never fallback or invent probe faults")
        let trust = FakeRunner(); trust.sshFailure = "Host key verification failed."; let trustReport = collect(trust)
        try check(trust.calls.count == 1 && trustReport.attempts.contains { $0.outcome == "host_trust_failed" }, "Host trust failure fallback")
        let auth = FakeRunner(); auth.sshFailure = "Permission denied (publickey)."; _ = collect(auth)
        try check(auth.calls.count == 1, "Authentication failure must not fallback")
        let stalled = FakeRunner(); stalled.sshFailure = ""; stalled.sshOutcome = "timeout"; _ = collect(stalled)
        try check(stalled.calls.count == 1, "Unclassified SSH shell timeout must not switch devices")
        let several = FakeRunner(); several.devices = ["ONE", "TWO"]; let ambiguous = collect(several, mode: .adb)
        try check(ambiguous.transport == "none" && several.probeCalls == 0, "Ambiguous USB selection")
        let mismatch = FakeRunner(); mismatch.mismatch = true; let mismatchReport = collect(mismatch, mode: .adb, expected: cid)
        try check(mismatchReport.transport == "none" && mismatch.probeCalls == 0, "Mismatched device")
        let physical = FakeRunner(); physical.physicalMismatch = true
        try check(collect(physical, mode: .adb).probes.allSatisfy { $0.outcome == "skipped" } && physical.probeCalls == 0, "ADB serial alone must not prove physical USB")
        let slowUSB = FakeRunner(); slowUSB.physicalDelay = 0.04
        try check(collect(slowUSB, mode: .adb).outcome == "complete" && slowUSB.probeTimeouts.count == 2 && slowUSB.probeTimeouts.allSatisfy { $0 > 0 && $0 < 0.98 }, "Physical USB proof must share the command deadline")
        let lostPhysical = FakeRunner(); lostPhysical.losePhysicalAfterProbe = true; lostPhysical.missingIdentity = true
        try check(collect(lostPhysical, mode: .adb).probes.allSatisfy { $0.outcome == "skipped" } && lostPhysical.probeCalls == 1, "Unbound USB loss must discard active probe and stop")
        let changed = FakeRunner(); changed.changeAfter = true; let changedReport = collect(changed)
        try check(changedReport.probes.allSatisfy { $0.outcome == "skipped" } && changed.probeCalls == 1, "Device change must discard current probe and stop")
        let nonroot = FakeRunner(); nonroot.nonroot = true; let nonrootReport = collect(nonroot)
        try check(nonrootReport.transport == "adb" && nonrootReport.features[0].state == "blocked", "Nonroot diagnosis must collect and report specific blocker")
        let missing = FakeRunner(); missing.missingIdentity = true; let missingReport = collect(missing)
        try check(missingReport.transport == "adb" && !missingReport.warnings.isEmpty && missing.probeCalls == 2 && missingReport.binding["uid"] == "0", "Missing fingerprints must still collect bounded read-only evidence without granting authorization")
        try check(missingReport.bindingStrength == "transport-only" && missingReport.authorization == "none", "Unbound evidence cannot authorize writes")
        try check(report.bindingStrength == "full" && report.authorization == "none", "Bound evidence cannot authorize writes either")
        try check(FirmwareResearchCollector.bindingStrength(["boot": bootHash]) == "partial", "Partial binding")
        let observationSpec = ResearchSpecification(schemaVersion: 1, revision: 1, profiles: [], probes: specification().probes, features: [], observations: [.init(id: "root", title: title, probe: "identity", fact: "root")])
        for (raw, expectedState) in [("0", "known"), ("1", "known"), ("absent", "absent"), ("missing", "absent"), ("not-assessed", "not-assessed"), ("conflicting", "not-assessed")] {
            let probe = ResearchProbeResult(id: "identity", title: title, category: "identity", command: "", outcome: "success", exitCode: 0, stdout: "", stderr: "", durationSeconds: 0, facts: ["root": raw])
            let result = FirmwareResearchCollector.observe(observationSpec, results: [probe])[0]
            try check(result.sourceStatus == "success" && result.sourceExitCode == 0, "Observation provenance missing")
            try check(result.state == expectedState && (expectedState == "known" ? result.value == raw : result.value == nil), "Observation state misrepresented unavailable or zero value")
            try check(FirmwareResearchCollector.observe(observationSpec, results: [probe], continuityLost: true)[0].state == "not-assessed", "Lost continuity cannot certify observations")
        }
        let timed = FakeRunner(); timed.probeOutcome = "timeout"; let timedReport = collect(timed)
        try check(timedReport.probes.allSatisfy { $0.outcome == "timeout" } && timedReport.features[0].state == "unknown", "Timeout evidence cannot satisfy prerequisites")
        let remoteFailure = FakeRunner(); remoteFailure.remoteCode = 1; let remoteFailureReport = collect(remoteFailure)
        try check(remoteFailureReport.probes.allSatisfy { $0.outcome == "failed" && $0.localExitCode == 0 && $0.remoteExitCode == 1 }, "Local ADB zero must not hide remote failure")
        let noFooter = FakeRunner(); noFooter.omitFooter = true; let noFooterReport = collect(noFooter)
        try check(noFooterReport.probes.allSatisfy { $0.outcome == "failed" && $0.localExitCode == 0 && $0.remoteExitCode == nil }, "Missing footer cannot invent remote success")
        let cancelled = FakeRunner(); cancelled.cancelAfterFirst = true; let cancelledReport = collect(cancelled)
        try check(cancelledReport.outcome == "cancelled" && cancelledReport.probes.count == 2, "Cancellation should retain partial report")
        _ = try FirmwareResearchArchive.save(cancelledReport, root: root)
        try check(try FirmwareResearchArchive.latest(root: root).id == cancelledReport.id, "Offline persisted report")
        let zip = root.appendingPathComponent("report.zip")
        try check(try FirmwareResearchArchive.export(report, to: zip).count == 64, "ZIP checksum")
        let redactor = ResearchRedactor(secrets: ["literal-secret", "USB-SECRET", cid])
        let unsafe = "literal-secret\nUSB-SECRET\n\(cid)\n867123456789017\npassword='abc'\nkey_2g=abc\npsk=abc\nCookie: abc\nAuthorization: Bearer abc\n-----BEGIN PRIVATE KEY-----\nHIDDEN-KEY\n-----END PRIVATE KEY-----\nAA:BB:CC:DD:EE:FF\n192.168.0.1"
        let sanitized = redactor.clean(unsafe)
        for value in ["literal-secret", "USB-SECRET", cid, "867123456789017", "abc", "HIDDEN-KEY", "AA:BB", "192.168"] { try check(!sanitized.contains(value), "Redaction missed " + value) }
        let processRunner = ResearchBoundedRunner()
        let clipped = try processRunner.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "while :; do printf 'abcdefghijabcdefghijabcdefghij'; done"], timeout: 3, maxBytes: 1024, cancellation: ResearchCancellation())
        try check(clipped.outcome == "truncated" && clipped.stdout.count + clipped.stderr.count <= 1024, "Host output bound")
        let timeout = try processRunner.run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["3"], timeout: 0.1, maxBytes: 1024, cancellation: ResearchCancellation())
        try check(timeout.outcome == "timeout" && timeout.duration < 2, "Host timeout bound")
        let token = ResearchCancellation(); token.cancel()
        let stopped = try processRunner.run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["3"], timeout: 3, maxBytes: 1024, cancellation: token)
        try check(stopped.outcome == "cancelled", "Host cancellation")
        let unclosed = try processRunner.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "sleep 2 & printf inherited"], timeout: 4, maxBytes: 1024, cancellation: ResearchCancellation())
        try check(unclosed.outcome == "timeout", "Inherited incomplete output must not count as success")
        try check(FirmwareResearchCollector.facts("FR_FACT root=1\nFR_FACT root=0")["root"] == "conflicting", "Ambiguous duplicate facts")
        let fullLength = String(repeating: "x", count: 512)
        try check(FirmwareResearchCollector.facts("FR_FACT test=" + fullLength)["test"] == fullLength, "512-byte facts omitted")
        try check(FirmwareResearchCollector.facts("FR_FACT test=" + fullLength + "x").isEmpty && FirmwareResearchCollector.facts("FR_FACT test=tab\tvalue").isEmpty && FirmwareResearchCollector.facts("FR_FACT test=bad\0value").isEmpty, "Oversize or control facts accepted")
        let dynamicProbe = ResearchProbeResult(id: "identity", title: title, category: "identity", command: "", outcome: "success", exitCode: 0, stdout: "", stderr: "", durationSeconds: 0, facts: ["new_component": "0"])
        let dynamic = FirmwareResearchCollector.observe(specification(), results: [dynamicProbe])
        try check(dynamic.count == 1 && dynamic[0].probe == "identity" && dynamic[0].fact == "new_component" && dynamic[0].value == "0", "Unmapped observed facts disappear from inventory")
        let identityProbe = ResearchProbeResult(id: "identity", title: title, category: "identity", command: "id", outcome: "success", exitCode: 0, stdout: "", stderr: "", durationSeconds: 0, facts: ["architecture": "aarch64", "root": "1", "firmware_sha256": "known", "router_sha256": "known-router"])
        try check(FirmwareResearchCollector.profile(specification(), results: [identityProbe]) == nil, "Unrelated probe may not supply firmware hashes")
        let afterChange = FirmwareResearchCollector.assess(specification(), results: [identityProbe], profile: "b31", continuityLost: true)
        try check(afterChange.allSatisfy { $0.state == "unknown" }, "Lost device continuity cannot leave green prerequisites")
        try check(FirmwareResearchCollector.assess(specification(), results: [identityProbe], profile: "b31", bindingComplete: false).allSatisfy { $0.state == "unknown" }, "Partial binding produced green operation prerequisites")
        let unsupported = FirmwareResearchCollector.assess(specification(), results: [identityProbe], profile: "b02-experimental")
        try check(unsupported.allSatisfy { $0.state == "blocked" }, "A known firmware profile excluded by current operation is a confirmed blocker")
        let bundledResources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
        let bundled = try ResearchSpecification.load(bundledResources)
        try check(bundled.probes.count == 58 && bundled.features.count == 19 && bundled.revision == 17 && bundled.observations?.count == 76, "Bundled reviewed specification")
        var values = [String: [String: String]]()
        for feature in bundled.features { for requirement in feature.requirements where requirement.profiles == nil || requirement.profiles!.contains("b31") { values[requirement.probe, default: [:]][requirement.fact] = requirement.equals } }
        values["boot-protection"]?["restore_readiness"] = "not-assessed"
        values["esim-components"]?["physical_euicc_management"] = "not-assessed"
        values["esim-components"]?["native_isdr_access"] = "not-assessed"
        let prerequisites = bundled.probes.map { probe in ResearchProbeResult(id: probe.id, title: probe.title, category: probe.category, command: probe.command, outcome: "success", exitCode: 0, stdout: "", stderr: "", durationSeconds: 0, facts: values[probe.id] ?? [:]) }
        let plan = try bundled.forCapabilities()
        try check(plan.probes.count == 28 && plan.features.count == 17 && !plan.probes.contains { $0.id == "service-health" }, "Capability plan covers only feature dependencies")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let aliases = try bundled.features.filter { ["generic-access", "ssh", "preparation"].contains($0.id) }.map { try encoder.encode($0.requirements) }
        try check(aliases.count == 3 && Set(aliases).count == 1, "Do not hide diverging SSH requirements")
        let selected = SSHReadProof(cid: cid)
        var capabilityReport = FirmwareResearchReport(startedAt: "", specificationRevision: plan.revision, transport: "ssh",
                                           outcome: "partial", authorization: "none", continuityVerified: true,
                                           binding: ["cid": cidHash, "boot": bootHash],
                                           probes: prerequisites.filter { row in plan.probes.contains { $0.id == row.id } }, application: [:])
        // Interactive presentation is allowed to refine only the named,
        // intentionally deferred rows. An offline report stays conservative.
        let interactive = CapabilityPolicy.assess(plan, results: prerequisites, profile: "b31",
                                                  issuesOnly: true, interactive: true)
        let deferred = Set(interactive.filter { $0.state == "needs_check" }.map(\.id))
        try check(deferred == ["full-restore", "physical-euicc", "native-esim"], "Three intentional deferrals")
        let unboundRows = CapabilityPolicy.assess(plan, results: prerequisites, profile: "b31",
                                              bindingComplete: false, interactive: true)
        try check(unboundRows.allSatisfy { !["needs_check", "prerequisites_met"].contains($0.state) }, "No deferral on an unbound session")
        let sample = ModemCapabilities(checkedAt: Date(), profile: "b31", bindingComplete: true, partial: false, features: interactive)
        for (root, matching, state) in [(RestoreReadiness.Environment.live, true, "blocked"), (.live, false, "blocked"),
                                        (.ram, true, "needs_check"), (.ram, false, "blocked"), (.unknown, true, "unknown")] {
            let result = sample.resolvingRestore(RestoreReadiness(environment: root, matchingImage: matching))
            try check(result.features.first { $0.id == "full-restore" }?.state == state, "A survey cannot approve a restore")
        }
        let ordinary = try JSONDecoder().decode(EsimDiscoveredTarget.self, from: Data(#"{"target":"removable-euicc-slot1","card":{"kind":"ordinary_sim","management":"unavailable","reason":"isdr_not_found","cleanup_confirmed":true},"operations":[],"network_selected":true}"#.utf8))
        let euicc = try JSONDecoder().decode(EsimDiscoveredTarget.self, from: Data(#"{"target":"internal-euicc-slot2","card":{"kind":"euicc_confirmed","management":"available","reason":"eid_and_profiles_read","cleanup_confirmed":true},"snapshot":{"target":"internal-euicc-slot2","ok":true,"eid":"11111111111111111111111111111111","profiles":[]},"operations":["list","download"],"network_selected":false}"#.utf8))
        let missingSlot = try JSONDecoder().decode(EsimDiscoveredTarget.self, from: Data(#"{"target":"removable-euicc-slot1","card":{"kind":"unknown","management":"unknown","reason":"not_present","cleanup_confirmed":true},"operations":[],"network_selected":null}"#.utf8))
        let busySlot = try JSONDecoder().decode(EsimDiscoveredTarget.self, from: Data(#"{"target":"removable-euicc-slot1","card":{"kind":"unknown","management":"unknown","reason":"busy","cleanup_confirmed":true},"operations":[],"network_selected":null}"#.utf8))
        var readOnly = euicc
        readOnly.operations = ["list"]
        for (cards, left, right) in [([euicc, ordinary], "blocked", "prerequisites_met"),
                                    ([ordinary, readOnly], "blocked", "blocked"),
                                    ([missingSlot, euicc], "blocked", "prerequisites_met"),
                                    ([busySlot, euicc], "unknown", "prerequisites_met"),
                                    ([ordinary, ordinary], "unknown", "unknown")] {
            let result = sample.showingCards(CardReadiness(cards))
            try check(result.features.first { $0.id == "physical-euicc" }?.state == left &&
                      result.features.first { $0.id == "native-esim" }?.state == right, "Independent card evidence")
            let encoded = try JSONEncoder().encode(result.features)
            try check(!String(decoding: encoded, as: UTF8.self).contains("111111111111"), "Card identifiers reached capability rows")
        }
        let rejected = ModemCapabilities(checkedAt: Date(), profile: nil, bindingComplete: false, partial: true,
                                         features: unboundRows).showingCards(CardReadiness([ordinary, euicc]))
        try check(rejected.features.allSatisfy { $0.state != "prerequisites_met" }, "Card evidence cannot promote an untrusted survey")
        struct Scenario: Decodable {
            let name: String
            let probe, fact, value, failedProbe: String?
            let partialBinding: Bool?
            let expected: [String: String]
        }
        struct Fixture: Decodable { let facts: [String: [String: String]]; let cases: [Scenario] }
        let sharedFile = bundledResources.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tools/modem-capability-cases.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: sharedFile))
        try check(!fixture.cases.isEmpty, "Missing shared capability cases")
        for sample in fixture.cases {
            var facts = fixture.facts
            if let probe = sample.probe, let fact = sample.fact { facts[probe]?[fact] = sample.value }
            var input = capabilityReport
            if sample.partialBinding == true { input.binding.removeValue(forKey: "boot") }
            input.probes = plan.probes.map { probe in
                let failed = probe.id == sample.failedProbe
                return ResearchProbeResult(id: probe.id, title: probe.title, category: probe.category, command: "",
                    outcome: failed ? "timeout" : "success", exitCode: failed ? nil : 0,
                    stdout: "", stderr: "", durationSeconds: 0, facts: facts[probe.id] ?? [:])
            }
            let rows = try ModemCapabilities.assess(input, plan: plan, proof: selected).features
            if sample.partialBinding == true {
                try check(rows.allSatisfy { !$0.evidence.isEmpty && $0.state != "prerequisites_met" }, "Incomplete binding is explained on each row")
            }
            for (id, state) in sample.expected {
                try check(rows.first { $0.id == id }?.state == state, "Shared case: " + sample.name + " / " + id)
            }
        }
        let unknown = try ModemCapabilities.assess(capabilityReport, plan: plan, proof: selected)
        try check(unknown.profile == nil && unknown.partial && unknown.features.contains { $0.state == "prerequisites_met" && $0.evidence.isEmpty }, "Unknown firmware still has independent capabilities")
        try check(unknown.features.first { $0.id == "vpn" }?.state == "unknown", "Unmatched VPN adapter never appears ready")
        capabilityReport.binding.removeValue(forKey: "boot")
        let limitedReport = try ModemCapabilities.assess(capabilityReport, plan: plan, proof: selected)
        try check(!limitedReport.bindingComplete && !limitedReport.features.contains { $0.state == "prerequisites_met" }, "Partial binding never shows readiness")
        for reason in ["cid", "boot", "cancelled", "lost", "adb", "archived"] {
            var bad = capabilityReport
            if reason == "cid" { bad.binding["cid"] = bootHash }
            if reason == "cancelled" { bad.outcome = "cancelled" }
            if reason == "lost" { bad.continuityVerified = false }
            if reason == "adb" { bad.transport = "adb" }
            if reason == "archived" { bad.specificationRevision -= 1 }
            let proof = reason == "boot" ? SSHReadProof(bootID:"unobserved") : selected
            try check((try? ModemCapabilities.assess(bad, plan: plan, proof: proof)) == nil, "Rejected mixed survey: " + reason)
        }
        var invalidExit = identityProbe
        invalidExit.remoteExitCode = 1
        try check(FirmwareResearchCollector.assess(specification(), results:[invalidExit], profile:"b31")[0].state == "unknown", "Rejected failed remote exit")
        let realB31 = bundled.profiles.first { $0.id == "b31" }!
        let hashProbe = ResearchProbeResult(id:"firmware-hashes", title:title, category:"identity", command:"", outcome:"success", exitCode:0, stdout:"", stderr:"", durationSeconds:0, facts:["firmware_sha256":realB31.firmwareSHA256!,"router_sha256":realB31.routerSHA256])
        try check(FirmwareResearchCollector.profile(bundled, results:[identityProbe,hashProbe]) == "b31", "Successful B31 identity and pinned hashes select the exact profile")
        func replacingFact(_ probe: ResearchProbeResult, _ key: String, _ value: String) -> ResearchProbeResult {
            var facts = probe.facts; facts[key] = value
            return ResearchProbeResult(id:probe.id,title:probe.title,category:probe.category,command:probe.command,outcome:probe.outcome,exitCode:probe.exitCode,stdout:probe.stdout,stderr:probe.stderr,durationSeconds:probe.durationSeconds,facts:facts)
        }
        func profileResults(_ id: String) -> [ResearchProbeResult] {
            let profile = bundled.profiles.first { $0.id == id }!
            var facts = ["identity": ["architecture": "aarch64"], "firmware-hashes": ["firmware_sha256": profile.firmwareSHA256 ?? "not-assessed", "router_sha256": profile.routerSHA256]]
            for requirement in profile.identityRequirements ?? [] { facts[requirement.probe, default: [:]][requirement.fact] = requirement.equals }
            return facts.map { key, value in ResearchProbeResult(id:key, title:title, category:"identity", command:"", outcome:"success", exitCode:0, stdout:"", stderr:"", durationSeconds:0, facts:value) }
        }
        for id in ["b31", "b28", "b04", "b27"] {
            try check(FirmwareResearchCollector.profile(bundled, results:profileResults(id)) == id, "Measured identity selects " + id)
        }
        try check(Set(bundled.features.filter { $0.profiles.contains("b27") }.map(\.id)) == Set(["ttl", "vpn", "physical-euicc"]), "B27 identity only selects implemented firmware-dependent adapters")
        try check(FirmwareResearchCollector.profile(bundled, results: profileResults("b29")) == "b29",
                  "Measured B29 image, router and architecture match the survey")
        try check(Set(bundled.features.filter { $0.profiles.contains("b29") }.map(\.id)) == Set(["ttl","vpn"]),
                  "B29 classification only selects the measured adapters")
        var b27Facts = [String: [String: String]]()
        for feature in bundled.features { for requirement in feature.requirements where requirement.profiles == nil || requirement.profiles!.contains("b27") { b27Facts[requirement.probe, default: [:]][requirement.fact] = requirement.equals } }
        for probe in profileResults("b27") { b27Facts[probe.id, default: [:]].merge(probe.facts) { _, measured in measured } }
        b27Facts["esim-components"]?["native_isdr_access"] = "not-assessed"
        b27Facts["boot-protection"]?["restore_readiness"] = "not-assessed"
        let b27Results = bundled.probes.map { probe in ResearchProbeResult(id:probe.id, title:probe.title, category:probe.category, command:"", outcome:"success", exitCode:0, stdout:"", stderr:"", durationSeconds:0, facts:b27Facts[probe.id] ?? [:]) }
        let b27Features = FirmwareResearchCollector.assess(bundled, results:b27Results, profile:FirmwareResearchCollector.profile(bundled, results:b27Results))
        try check(b27Features.filter { ["ttl", "vpn", "physical-euicc"].contains($0.id) }.allSatisfy { $0.state == "prerequisites_met" }, "B27 measured prerequisites select TTL, VPN and separately verified physical eUICC")
        try check(b27Features.filter { ["imei", "modem-backup", "full-backup", "full-restore"].contains($0.id) }.allSatisfy { $0.state == "blocked" }, "B27 adapters do not grant DIAG or raw backup/restore compatibility")
        try check(b27Features.first { $0.id == "native-esim" }?.state == "unknown", "B27 identity never certifies built-in eSIM")
        let b27Hashes = b27Results.firstIndex { $0.id == "firmware-hashes" }!
        let b28 = bundled.profiles.first { $0.id == "b28" }!
        for (key, foreign) in [("firmware_sha256", b28.firmwareSHA256!), ("router_sha256", b28.routerSHA256), ("mdm_sha256", b28.identityRequirements!.first!.equals)] {
            for value in [foreign, "not-assessed"] {
                var mixed = b27Results
                mixed[b27Hashes] = replacingFact(mixed[b27Hashes], key, value)
                let profile = FirmwareResearchCollector.profile(bundled, results:mixed)
                try check(profile == nil, "B27 mixed or unmeasured identity tuple cannot match: " + key)
                try check(FirmwareResearchCollector.assess(bundled, results:mixed, profile:profile).filter { ["ttl", "vpn", "physical-euicc"].contains($0.id) }.allSatisfy { $0.state == "unknown" }, "Mixed B27 identity cannot certify firmware-dependent adapters")
            }
        }
        var b27Passive = b27Results
        let b27Card = b27Passive.firstIndex { $0.id == "esim-components" }!
        b27Passive[b27Card] = replacingFact(b27Passive[b27Card], "physical_euicc_management", "not-assessed")
        try check(FirmwareResearchCollector.assess(bundled, results:b27Passive, profile:"b27").first { $0.id == "physical-euicc" }?.state == "unknown", "Passive B27 collection cannot certify physical eUICC access")
        var b27WrongIPA = b27Results
        let b27IPA = b27WrongIPA.firstIndex { $0.id == "ipa-runtime" }!
        b27WrongIPA[b27IPA] = replacingFact(b27WrongIPA[b27IPA], "ipacm_sha256", "95385816da7b2edb9a977cee328c091753463fcd4a70a67fa1676e8b335c11c0")
        try check(FirmwareResearchCollector.assess(bundled, results:b27WrongIPA, profile:"b27").first { $0.id == "ttl" }?.state == "blocked", "B27 TTL rejects a B31 IPA daemon")
        for requirement in bundled.profiles.first(where: { $0.id == "b04" })!.identityRequirements! {
            for value in ["not-assessed", "wrong"] {
                var results = profileResults("b04")
                let index = results.firstIndex { $0.id == requirement.probe }!
                results[index] = replacingFact(results[index], requirement.fact, value)
                try check(FirmwareResearchCollector.profile(bundled, results:results) == nil, "B04 missing or wrong identity evidence cannot match")
            }
        }
        let b04Incomplete = profileResults("b04").filter { $0.id != "release" }
        try check(FirmwareResearchCollector.profile(bundled, results:b04Incomplete) == nil, "B04 binary without version observation is unidentified")
        var unbound = specification()
        unbound = ResearchSpecification(schemaVersion:1, revision:1, profiles:[.init(id:"invalid",firmwareSHA256:nil,routerSHA256:"router",architecture:"aarch64")],probes:unbound.probes,features:[])
        try check((try? unbound.validate()) == nil, "Hash-free profile must have explicit identity prerequisites")
        for id in ["b31", "b28", "b04"] {
            var featureFacts = [String: [String:String]]()
            for feature in bundled.features { for requirement in feature.requirements where requirement.profiles == nil || requirement.profiles!.contains(id) { featureFacts[requirement.probe,default:[:]][requirement.fact] = requirement.equals } }
            var results = bundled.probes.map { probe in ResearchProbeResult(id:probe.id,title:probe.title,category:probe.category,command:"",outcome:"success",exitCode:0,stdout:"",stderr:"",durationSeconds:0,facts:featureFacts[probe.id] ?? [:]) }
            // Feed the actual passive observations; profile identity alone must
            // never certify card management or full restore readiness.
            for (probe, key) in [("esim-components", "physical_euicc_management"), ("esim-components", "native_isdr_access"), ("boot-protection", "restore_readiness")] {
                let index = results.firstIndex { $0.id == probe }!
                results[index] = replacingFact(results[index], key, "not-assessed")
            }
            let pending = results.firstIndex { $0.id == "pending-operations" }!
            results[pending] = replacingFact(results[pending], "no_pending_operations", "0")
            let supported = FirmwareResearchCollector.assess(bundled,results:results,profile:id)
            try check(supported.filter { ["ttl","vpn","agent","launcher","screen-localization","diagnostic-apps","opkg"].contains($0.id) }.allSatisfy { $0.state == "prerequisites_met" }, id + " independent supported components are assessed individually")
            try check(supported.filter { ["preparation","generic-access","ssh","ssh-accounts","imei","config-backup","user-data-backup","modem-backup","full-backup"].contains($0.id) }.allSatisfy { $0.state == "prerequisites_met" }, id + " actual operation prerequisites are independent of stale journals and B31-only labels")
            try check(supported.filter { ["physical-euicc","native-esim","full-restore"].contains($0.id) }.allSatisfy { $0.state == "unknown" }, id + " passive metadata never certifies card mutation or offline restore")
            let measured = results.firstIndex { $0.id == "firmware-hashes" }!
            for invalid in ["0", "not-assessed"] {
                var bad = results
                bad[measured] = replacingFact(bad[measured], "firmware_identity_valid", invalid)
                let state = invalid == "0" ? "blocked" : "unknown"
                try check(FirmwareResearchCollector.assess(bundled,results:bad,profile:id).filter { ["imei","ssh-accounts","config-backup","user-data-backup"].contains($0.id) }.allSatisfy { $0.state == state }, "Invalid measured identity cannot certify generic workflows")
            }
            var wrongRouter = results
            wrongRouter[measured] = replacingFact(wrongRouter[measured], "router_sha256", "foreign")
            try check(FirmwareResearchCollector.assess(bundled,results:wrongRouter,profile:id).first { $0.id == "imei" }?.state == "blocked", "IMEI retains exact DIAG router ABI")
            var absentImage = results
            absentImage[measured] = replacingFact(absentImage[measured], "firmware_image_present", "0")
            try check(FirmwareResearchCollector.assess(bundled,results:absentImage,profile:id).filter { ["modem-backup","full-backup","physical-euicc"].contains($0.id) }.allSatisfy { $0.state == "blocked" }, "Known firmware label cannot replace missing required radio image")
            try check(FirmwareResearchCollector.assess(bundled,results:results,profile:nil).filter { ["config-backup","user-data-backup","ssh-accounts","imei"].contains($0.id) }.allSatisfy { $0.state == "prerequisites_met" }, "Measured contracts do not require known firmware names")
            let ipa = results.firstIndex { $0.id == "ipa-runtime" }!
            results[ipa] = replacingFact(results[ipa], "ipacm_sha256", id == "b28" ? "95385816da7b2edb9a977cee328c091753463fcd4a70a67fa1676e8b335c11c0" : "a8a90ee631a3e8de3266d1d4231e455c34fd0b0d1ad570e7c4d0dcd09eea1c54")
            try check(FirmwareResearchCollector.assess(bundled,results:results,profile:id).first { $0.id == "ttl" }?.state == "blocked", id + " rejects mismatched IPA daemon")
        }
        let failedIdentity = ResearchProbeResult(id:"identity", title:title, category:"identity", command:"", outcome:"failed", exitCode:1, stdout:"", stderr:"", durationSeconds:0, facts:identityProbe.facts)
        try check(FirmwareResearchCollector.profile(bundled, results:[failedIdentity,hashProbe]) == nil, "Failed probes do not silently become trusted after the no-LF fix")
        try check(bundled.features.filter { ["config-backup","user-data-backup","modem-backup","full-backup","full-restore"].contains($0.id) }.allSatisfy { feature in feature.requirements.contains { $0.fact == "tmp_private_stage_parent" } && !feature.requirements.contains { $0.fact == "tmp_safe" } }, "Backup assessment accepts a sticky private-stage parent independently of installer parents")
        try check(bundled.features.filter { ["preparation","ssh"].contains($0.id) }.allSatisfy { feature in feature.requirements.contains {  $0.fact == "setup_anchor_safe" } }, "Installer uses the protected private anchor")
        try check(bundled.features.first { $0.id == "agent" }!.requirements.contains { $0.fact == "dashboard_runtime_safe" } && !bundled.features.first { $0.id == "agent" }!.requirements.contains {  $0.fact == "setup_anchor_safe" }, "Private dashboard update must not inherit old startup parent blocker")
        let assessment = FirmwareResearchCollector.assess(bundled, results: prerequisites, profile: "b31")
        try check(assessment.first(where: { $0.id == "full-restore" })?.state == "unknown", "Deliberately unassessed restoration readiness must stay unknown")
        try check(assessment.first(where: { $0.id == "physical-euicc" })?.state == "unknown" && assessment.first(where: { $0.id == "native-esim" })?.state == "unknown", "Metadata cannot prove physical or native card management")
        let esimProbe = bundled.probes.first(where: { $0.id == "esim-components" })!
        try check(esimProbe.command.contains("ubus -t 5 -v list zwrt_zte_mdm.api") && !esimProbe.command.contains("ubus call") && !esimProbe.command.contains("uci ") && !esimProbe.command.contains("lpac "), "Research must not invoke card or slot operations")
        try check(bundled.features.flatMap(\.requirements).contains { $0.platforms == ["macos"] }, "Platform-specific prerequisites decoded")
        let tampered = assets.appendingPathComponent("FirmwareResearch"); try secureDirectory(tampered)
        var bytes = try Data(contentsOf: bundledResources.appendingPathComponent("FirmwareResearch/probes.json")); bytes.append(32)
        try savePrivate(bytes, tampered.appendingPathComponent("probes.json"))
        try check((try? ResearchSpecification.load(assets)) == nil, "Modified command allowlist must fail its compiled SHA pin")
        print("FirmwareResearchTests PASS: unknown/nonroot firmware, transport policy, trust, device binding, cancellation, offline report, redaction, ZIP, bounded process capture")
    }
}
