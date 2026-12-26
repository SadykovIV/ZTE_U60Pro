import Foundation

private let identity = Identity(cid: String(repeating: "a", count: 32), firmwareHash: ModemEngine.firmwareHash)
private let boot = "2a2fb1c5-1bbf-4d3b-92a8-3daaf5510601"
private let imei = "490154203237518"
private let summary = ConnectionDeviceSummary(identity: identity, bootID: boot, imei: imei, fields: ["firmware": "CN_ZTE_MU5250V1.0.0B31"])
private func selection(_ mode: ConnectionMode, shell: Bool = true, requested: ConnectionMode = .automatic) -> ChannelSelection {
    let proof = DiagnosticDeviceProof(identity: identity, routerHash: ModemEngine.routerHash, bootID: boot, webIdentity: nil)
    let diagnostics = DiagnosticSession(transport: mode.rawValue, reason: "state fixture", proof: proof,
        readIdentity: { throw IMEIError.message("State test must not verify or contact a modem") },
        execute: { _, _ in throw IMEIError.message("State test must not execute a modem command") })
    let session = ReadOnlyChannelSession(mode: mode, summary: summary, diagnosticSession: shell ? diagnostics : nil,
                                        readSummary: { throw IMEIError.message("State test must not refresh a modem") })
    return ChannelSelection(requestedMode: requested, actualMode: mode,
                            statuses: [ConnectionChannelStatus(mode: mode, state: .available, message: "fixture", summary: summary)],
                            session: session, reason: "fixture selected " + mode.rawValue)
}
private func snapshot() -> ConnectionOverviewSnapshot {
    let account = SSHAccount(name: "modemadmin", uid: 50000, home: "/data/zte-imei-admin/homes/modemadmin", administrator: true)
    return ConnectionOverviewSnapshot(summary: summary, limitedToADB: false,
        information: ModemInformation(collectedAt: Date(), model: "ZTE MU5250", firmware: "B31", internalFirmware: "B31-internal",
            distribution: "OpenWrt", systemVersion: "23.05.4", revision: "fixture", kernel: "5.15", architecture: "aarch64", board: "sdx75",
            processor: "SDX75", cpuCount: 4, hostname: "modem", uptimeSeconds: 3600, loadAverage: "0 0 0", memoryTotalKiB: 1024,
            memoryAvailableKiB: 512, memoryFreeKiB: 256, memoryCachedKiB: 128, swapTotalKiB: 0, swapFreeKiB: 0, volumes: [],
            readOnlyMounts: ["/"], batteryPercent: 78, batteryState: "Charging", agentVersion: "fixture", identity: identity, bootID: boot),
        display: ModemDisplayInspection(state: .absent, detail: "fixture", identity: identity, bootID: boot,
                                        expectedHash: VPNSettingsManager.launcherHash, canInstall: true),
        vpn: VPNInspection(status: VPNStatus(), missingCapabilities: [], ssclashInstalled: false),
        ttl: TTLStatus(state: .configured, configuration: TTLConfiguration(outbound: 65, inboundIncrement: 2), capability: .supported),
        screen: ScreenLocalizationStatus(state: .enabled, language: "cn", mounted: 3, bootEnabled: true, pid: 42),
        access: AccessManagementState(services: [], sshAccounts: SSHAccountState(accounts: [account], listenerReady: true, recoveryPending: false)),
        agent: AgentInstallationStatus(hash: VPNSettingsManager.agentHash, running: true, startupReady: true),
        applications: ModemApplicationInventory(storage: [], memoryTotalKiB: 1024, memoryAvailableKiB: 512, installedPackages: [],
            opkgWritable: false, ssclashInstalled: true, ssclashRunning: true, architecture: "aarch64", release: "23.05.4"))
}

@main struct ConnectionAppModelTests {
    @MainActor static func main() async throws {
        var count = 0, failed = 0
        func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
            guard condition() else { throw IMEIError.message(message) }
        }
        func test(_ name: String, _ body: () throws -> Void) throws { do { try body(); count += 1; print("PASS " + name) } catch { failed += 1; print("FAIL " + name + ": " + String(describing: error)) } }
        func testAsync(_ name: String, _ body: () async throws -> Void) async throws { do { try await body(); count += 1; print("PASS " + name) } catch { failed += 1; print("FAIL " + name + ": " + String(describing: error)) } }
        let initial = AppModel(), isolatedStorage = initial.storage
        try check(isolatedStorage.path.contains("/MacIMEI/.build/connection-model-") && isolatedStorage.lastPathComponent == "state", "Test storage isolation not established")
        func model() throws -> AppModel {
            if FileManager.default.fileExists(atPath: isolatedStorage.path) { try FileManager.default.removeItem(at: isolatedStorage) }
            return AppModel()
        }
        try test("Setup wizard builds all eight component selections for each route") {
            for mode in [SetupPlan.Route.newModem, .resume, .connected] {
                for mask in 0..<8 {
                    var plan = SetupPlan()
                    plan.begin(mode)
                    try check(plan.full == (mode == .newModem), "Unsafe defaults")
                    let enabled = SetupPlan.Component.options.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
                    plan.select(Set(enabled + [.access]))
                    let expected: [SetupPlan.Component] = (mode == .connected ? [] : [.access]) + enabled
                    try check(plan.tasks == expected && plan.canReview == !expected.isEmpty, "Wrong dependency order")
                    plan.review()
                    plan.start()
                    plan.select([])
                    for item in expected {
                        try check(plan.current == item && plan.running, "Skipped or changed pending task")
                        plan.confirm(item)
                    }
                    try check(plan.succeeded == !expected.isEmpty && !plan.running, "Wrong final state")
                }
            }
        }
        try test("Setup stops on failure, never replays finished steps and preserves review choices") {
            var plan = SetupPlan()
            plan.begin(.newModem)
            plan.review(); plan.back()
            try check(plan.step == .components && plan.full, "Back lost selection")
            plan.review(); plan.start(); plan.confirm(.vpn)
            try check(plan.completed.isEmpty, "Out-of-order completion")
            plan.back(); plan.confirm(.access); plan.stop("network")
            plan.confirm(.vpn); plan.start()
            try check(plan.failure == "network" && plan.current == .vpn && plan.completed == [.access] && !plan.succeeded, "Failure was ignored")
            plan.back()
            try check(plan.step == .connection && plan.completed.isEmpty, "New plan reused a result")
        }
        func detected(_ ssh: ConnectionChannelState, usb: ConnectionChannelState = .unavailable,
                      web: ConnectionChannelState = .unavailable, configured: Bool = false, listening: Bool = false) throws -> ChannelSelection {
            func probe(_ mode: ConnectionMode, _ state: ConnectionChannelState) -> ConnectionRouter.Probe {
                { _ in
                    guard state == .available else { throw ConnectionProbeFailure(state: state, message: "fixture") }
                    return selection(mode).session!
                }
            }
            return try ConnectionRouter(probes: [.ssh: probe(.ssh, ssh), .adb: probe(.adb, usb), .web: probe(.web, web)])
                .setupSelection(sshConfigured: configured, sshResponds: { listening })
        }
        try test("A blocked USB interface never hands setup to the stock panel") {
            for (record, issue) in [("offline", ADBDiscovery.SetupIssue.offline), ("unauthorized", .authorization),
                                    ("no permissions", .permissions), ("recovery", .unverified), ("sideload", .unverified)] {
                let found = try ADBDiscovery.parse(Data("serial \(record) usb:1-1\n".utf8))
                try check(found.setupIssue == issue, "Wrong USB reason")
                var response = try detected(.unavailable, web: .authenticationRequired)
                let index = response.statuses.firstIndex { $0.mode == .adb }!
                response.statuses[index].usbIssue = issue
                let m = try model()
                m.acceptSetupSelection(response)
                try check(m.setup.step == .connection && !m.connectionReason.isEmpty && m.operationTask == nil, "Blocked device entered setup")
            }
            let mixed = try ADBDiscovery.parse(Data("one device usb:1-2\ntwo offline usb:1-3\n".utf8))
            try check(mixed.setupIssue == .multiple, "Offline second USB target was ignored")
            let remote = try ADBDiscovery.parse(Data("emulator-5554 device\n192.0.2.1:5555 device\n".utf8))
            try check(remote.setupIssue == nil && remote.readyUSBSerials.isEmpty, "Unrelated emulators interfered with USB")
        }
        try await testAsync("A second USB check keeps selected components but does not grant cleanup") {
            let m = try model()
            m.acceptSetupSelection(try detected(.unavailable, web: .authenticationRequired))
            m.setup.select([.vpn])
            let ready = try detected(.unavailable, usb: .available)
            m.recheckSetupUSB { ready }
            await m.operationTask?.value
            try check(m.setupUSBReady && m.setup.selected == [.vpn] && m.setup.step == .components &&
                      !m.setup.cleanupConfirmed && m.setupUSBDevice?.identity == identity, "USB retry lost the current plan")
            let skipped = ConnectionChannelStatus(mode: .adb, state: .notChecked, message: "skipped")
            try check(skipped.setupUSBBlock == nil, "An unchecked USB port masked the SSH error")
        }
        try test("Clean setup needs separate review and forgets consent on Back and connection changes") {
            let m = try model()
            m.acceptSetupSelection(try detected(.unavailable, usb: .available))
            m.setup.confirmCleanup(true)
            try check(!m.setup.cleanupConfirmed && m.setup.full, "Full selection implicitly authorized cleanup")
            m.setup.review(); m.agentPassword = "synthetic"; m.setup.confirmCleanup(true)
            try check(m.setup.cleanupConfirmed && m.wizardInputError == nil && m.setupUSBDevice?.identity == identity, "Missing USB proof")
            m.leaveSetup(); m.setup.review()
            try check(!m.setup.cleanupConfirmed, "Cleanup survived back navigation")
            m.setup.confirmCleanup(true); m.editConnectionHost("192.0.2.5"); m.startSetup()
            try check(m.wizardInputError != nil && !m.setup.cleanupConfirmed && m.operationTask == nil, "Changed target was accepted")
        }
        try test("A previous cleanup requires explicit confirmation, ordinary SSH add-ons never clean") {
            var plan = SetupPlan()
            plan.begin(.resume, resumingCleanup: true); plan.review(); plan.start()
            try check(!plan.running && plan.step == .review, "Silent cleanup resume")
            plan.confirmCleanup(true); plan.start(); plan.confirmCleanup(false)
            try check(plan.running && plan.cleanupConfirmed, "Running cleanup lost its intent")
            var additional = SetupPlan()
            additional.begin(.connected); additional.select([.vpn]); additional.review(); additional.confirmCleanup(true)
            try check(!additional.offersCleanup && !additional.cleanupConfirmed, "An add-on could request cleanup")
        }
        try test("Single Connect opens a verified SSH session and skips installation") {
            let m = try model()
            m.acceptSetupSelection(try detected(.available, usb: .ambiguous))
            try check(m.connected && m.setup.step == .connection && m.operationTask == nil, "Existing session entered the installer")
        }
        try test("No fallback after trust errors, missing keys at a live server, unknown web, or ambiguous USB") {
            for result in try [detected(.trustRejected, web: .authenticationRequired), detected(.identityMismatch, usb: .available),
                               detected(.authenticationRequired, web: .authenticationRequired, configured: true),
                               detected(.authenticationRequired, web: .authenticationRequired, listening: true),
                               detected(.unavailable, usb: .ambiguous, web: .authenticationRequired),
                               detected(.unavailable, web: .unsupported), detected(.unavailable)] {
                let m = try model()
                m.channelStatuses = [.init(mode: .web, state: .authenticationRequired, message: "stale")]
                m.acceptSetupSelection(result)
                try check(!m.connected && m.setup.step == .connection && m.operationTask == nil &&
                          !m.connectionReason.isEmpty && m.wizardBlock == nil, "Unsafe fallback or retry disabled")
                m.acceptSetupSelection(try detected(.unavailable, usb: .available))
                try check(m.setup.step == .components && m.setupUSBReady, "Verified USB did not open the wizard")
            }
        }
        try test("Recovery can reconnect via SSH but cannot enter a fresh setup") {
            let m = try model()
            m.adbTogglePending = true
            try check(m.wizardBlock == nil, "Reconnect was disabled")
            m.acceptSetupSelection(try detected(.unavailable, web: .authenticationRequired))
            try check(m.setup.step == .connection && !m.preparationError.isEmpty, "Recovery routed to setup")
        }
        try test("First setup validates the address, both password roles and cancellation without writes") {
            let m = try model()
            m.host = "192.168.0.300"; m.beginSetup()
            try check(m.setup.step == .connection && m.wizardBlock != nil, "Invalid address passed")
            m.host = "192.168.0.1"; m.acceptSetupSelection(try detected(.authenticationRequired, web: .authenticationRequired))
            try check(m.setupFoundModem && m.setup.step == .components && m.setup.full, "Recognized stock Web did not enter setup")
            m.setup.select([]); m.setup.review()
            try check(m.setup.tasks == [.access] && m.wizardInputError != nil, "No-password installation")
            m.agentPassword = "synthetic"
            try check(m.wizardInputError != nil, "Missing web password ignored")
            m.channelStatuses = [.init(mode: .adb, state: .available, message: "fixture")]
            try check(m.wizardInputError == nil, "Verified USB access still needed Web")
            m.webPassword = "synthetic"; m.leaveSetup(); m.leaveSetup()
            try check(m.agentPassword.isEmpty && m.webPassword.isEmpty && m.operationTask == nil, "Secret or operation leaked")
        }
        try test("Existing SSH never requests base replacement and a changed session invalidates review") {
            let m = try model()
            m.acceptChannelSelection(selection(.ssh))
            m.beginSetup()
            try check(!m.setup.requiresAccess && !m.setup.canReview, "Connected route reset the base")
            m.setup.select([.vpn]); m.setup.review()
            try check(m.wizardInputError == nil && m.setup.tasks == [.vpn], "Unrelated credentials needed")
            m.acceptChannelSelection(selection(.ssh))
            m.startSetup()
            try check(m.wizardInputError != nil && m.operationTask == nil && m.setup.step == .review, "Replayed on another session")
        }
        try test("Recovery routes are explicit and a known SSH endpoint cannot start new setup") {
            let m = try model()
            m.acceptSetupSelection(try detected(.available))
            try check(m.setup.step == .connection, "A prepared device entered the clean route")
            m.setupPending = true; m.beginSetup()
            try check(m.setup.route == .resume && m.setup.tasks == [.access] && m.operationTask == nil, "Implicit resume")
        }
        try test("Fresh application explicitly disconnected with management disabled") {
            let m = try model()
            try check(!m.connected && m.connectionLabel == "Нет подключения" && !m.canManage && !m.canCollectDiagnostics, "Fresh connection state is misleading")
        }
        try test("IMEI never bootstraps SSH or installs an agent from supplied preparation passwords") {
            let m = try model()
            m.imei1 = "490154203237518"; m.imei2 = "356938035643809"
            m.webPassword = "synthetic-web"; m.agentPassword = "synthetic-agent"
            try check(!m.canApply, "Preparation passwords authorized disconnected IMEI change")
            m.apply()
            try check(m.operationTask == nil && !m.busy && !m.connected, "IMEI started preparation while disconnected")
            m.acceptChannelSelection(selection(.ssh))
            m.webPassword = ""; m.agentPassword = ""
            try check(!m.canApply, "Unknown NV count authorized a write")
            m.imeiRecordCount = 2
            try check(m.canApply && m.agentInstallationStatus == nil, "IMEI requires optional agent or Web credentials after SSH connection")
        }
        try test("Firmware adaptation collection requires only the selected SSH session and stays passive") {
            let m = try model(); var reads = 0
            try check(!m.canCollectFirmwareSupport, "Disconnected collection enabled")
            let observed = SSHReadProof(uid: "1000", system: "Linux", architecture: "aarch64")
            let shell = DiagnosticSession(reason: "unknown firmware", proof: observed, readIdentity: { reads += 1; return observed }, execute: { _, _ in reads += 1; throw IMEIError.message("No implicit collection") })
            let current = ReadOnlyChannelSession(mode: .ssh, summary: ConnectionDeviceSummary(), diagnosticSession: shell, sshEndpoint: ConnectionRouter.sshEndpoint(m.connection), readSummary: { reads += 1; return ConnectionDeviceSummary() })
            m.acceptChannelSelection(ChannelSelection(requestedMode: .ssh, actualMode: .ssh, statuses: [], session: current, reason: "selected"))
            m.pendingOperation = true; m.setupPending = true
            try check(m.canCollectFirmwareSupport && m.agentInstallationStatus == nil && m.modemInformation == nil && reads == 0, "Collection depends on agent, NV, firmware or automatic probes")
            let expected = m.connection
            try check(m.firmwareSupportSelectionMatches(expected, session: current), "Selected context refused")
            m.host = "192.0.2.200"; try check(!m.firmwareSupportSelectionMatches(expected, session: current), "Changed target accepted"); m.host = expected.host
            m.port = "2200"; try check(!m.firmwareSupportSelectionMatches(expected, session: current), "Changed port accepted"); m.port = expected.port
            m.keyPath = "/tmp/changed-key"; try check(!m.firmwareSupportSelectionMatches(expected, session: current), "Changed key accepted"); m.keyPath = expected.keyPath
            m.knownHostsPath = "/tmp/changed-hosts"; try check(!m.firmwareSupportSelectionMatches(expected, session: current), "Changed trust file accepted"); m.knownHostsPath = expected.knownHostsPath
            m.busy = true; try check(!m.canCollectFirmwareSupport, "Busy collection enabled"); m.busy = false
            m.terminalActive = true; try check(!m.canCollectFirmwareSupport, "Terminal collection enabled"); m.terminalActive = false
            m.channelSession = nil; try check(!m.hasSelectedSSHSession && !m.canCheckCapabilities && !m.canCollectFirmwareSupport && reads == 0, "Unbound collection enabled")
        }
        try await testAsync("Capability checks are manual, cancelable and bound to the selected SSH session") {
            let m = try model()
            let proof = SSHReadProof(uid: "1000", system: "Linux", architecture: "armv7l")
            let shell = DiagnosticSession(reason: "generic", proof: proof, readIdentity: { proof },
                                          execute: { _, _ in throw IMEIError.message("Unexpected remote operation") })
            let device = ConnectionDeviceSummary()
            let session = ReadOnlyChannelSession(mode: .ssh, summary: device, diagnosticSession: shell,
                                                sshEndpoint: ConnectionRouter.sshEndpoint(m.connection), readSummary: { device })
            let mock = ModemCapabilities(checkedAt: Date(), profile: nil, bindingComplete: false, partial: true, features: [])
            try check(!m.canCheckCapabilities, "Disconnected check offered")
            m.acceptChannelSelection(.init(requestedMode: .ssh, actualMode: .ssh, statuses: [], session: session, reason: "fixture"))
            try check(m.canCheckCapabilities && m.canReadModem && !m.canManage && !m.canChangeADB && !m.canDisableADB && !m.canReadEsim && m.operationTask == nil, "Non-root session was treated as write-ready or triggered discovery")
            m.terminalActive = true
            try check(!m.canCheckCapabilities, "Terminal allowed concurrent survey")
            m.terminalActive = false
            m.runCapabilityCheck { _, _, progress in progress(0.5); return mock }
            try check(m.busy && !m.canCheckCapabilities, "Competing survey allowed")
            await m.operationTask?.value
            try check(m.capabilities != nil && !m.canManage && !m.busy, "Survey changed access")
            m.runCapabilityCheck { _, _, _ in mock }
            m.capabilityCheck?.cancel()
            await m.operationTask?.value
            try check(m.capabilities == nil && m.capabilityCheck == nil && m.canCheckCapabilities && m.connected, "Cancellation kept stale data or session busy")
            m.runCapabilityCheck { _, _, _ in mock }
            m.channelSession = nil
            await m.operationTask?.value
            try check(m.capabilities == nil && !m.busy, "Late results replaced selection")
            m.capabilities = mock
            m.imei1 = "old-target"; m.sshPassword = "old-password"; m.ssclashPassword = "old-password"
            m.channelSession = session
            m.editConnectionHost("192.0.2.210")
            try check(m.capabilities == nil && !m.canPrepareModem && m.imei1.isEmpty && m.sshPassword.isEmpty && m.ssclashPassword.isEmpty, "Selection state leaked between targets")
        }
        try await testAsync("Connect finishes without refreshing any component or probing other transports") {
            let m = try model(); let chosen = selection(.ssh)
            m.acceptConnectionOverview(snapshot())
            m.connectPreferredChannel(resolve: { chosen })
            await m.operationTask?.value
            try check(m.connected && m.canManage && m.canReadModem && !m.busy && m.channelSession === chosen.session, "Connection depended on optional status reads")
            try check(m.modemInformation == nil && m.agentInstallationStatus == nil && m.screenLocalizationStatus == nil && m.vpnInspection == nil && m.displayInspection == nil && m.adbControlStatus == nil && m.sectionRefreshErrors.isEmpty, "Connect populated unrelated state")
            try check(!m.log.contains("State test must not") && m.preparationError.isEmpty, "Connect refreshed the fixture session")
            m.connectionMonitorTask?.cancel()
        }
        try await testAsync("Pending journals do not hide independent language operations or component reads") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh))
            try secureDirectory(m.storage.appendingPathComponent("SSH"))
            try savePrivate(Data("fixture-key".utf8),URL(fileURLWithPath:m.keyPath))
            try savePrivate(Data("fixture-host".utf8),URL(fileURLWithPath:m.knownHostsPath))
            m.imei1 = "356938035643809"; m.imei2 = "353490068701222"; m.imeiRecordCount = 2
            try check(m.canApply, "Fixture did not allow IMEI mutation before journals")
            let pending = m.storage.appendingPathComponent("setup-pending.json")
            let imeiPending = m.storage.appendingPathComponent("pending.json")
            let pendingBytes = Data("{\"phase\":\"ready\"}".utf8)
            try savePrivate(pendingBytes, pending)
            try savePrivate(Data("{}".utf8), imeiPending)
            m.refreshBackups()
            try check(m.pendingOperation && m.setupPending && m.canManage && m.canReadModem && !m.canApply, "Unrelated journals blocked component access or permitted IMEI mutation")
            m.ttlStatus = TTLStatus(state: .configured, capability: .supported)
            try check(!m.canApplyTTL, "Pending IMEI permits an invalid TTL write")
            m.applyTTLSettings()
            try check(m.operationTask == nil, "Blocked TTL apply started work")
            m.refreshAgent(); let agentTask=m.operationTask
            try check(agentTask != nil && m.busy, "Agent read blocked by pending preparation")
            await agentTask?.value
            try check(m.connected && !m.busy && m.log.contains("State test must not verify"), "Agent read did not reach selected-session guard")
            m.refreshScreenLocalization(); let screenTask=m.operationTask
            try check(screenTask != nil && m.busy, "Language status blocked by pending preparation")
            await screenTask?.value
            for enable in [true, false] {
                if enable { m.enableScreenLocalization() } else { m.disableScreenLocalization() }
                let task = m.operationTask
                try check(task != nil && m.busy, "Independent language action blocked before its device proof")
                await task?.value
                try check(m.connected && !m.busy && m.log.contains("State test must not verify"), "Language action bypassed the selected-session guard")
            }
            let retainedBytes = try Data(contentsOf:pending)
            try check(retainedBytes == pendingBytes, "Independent action changed the preparation journal")
            try check(m.operationTask == nil && m.pendingOperation && m.setupPending && !m.canApply, "Independent action changed IMEI authorization")
        }
        try test("TTL requires known status and no pending ADB recovery") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh))
            m.ttlOutboundEnabled = false; m.ttlInboundIncrementEnabled = false
            m.ttlStatus = TTLStatus(state: .error, capability: .unknown)
            try check(!m.canApplyTTL, "Failed read offered to disable TTL")
            m.ttlStatus = TTLStatus(state: .configured, capability: .supported)
            try check(m.canApplyTTL, "Confirmed TTL cannot be changed")
            m.diagnosticADBPending = true
            try check(!m.canApplyTTL, "Active ADB recovery permits TTL change")
        }
        try await testAsync("Independent language actions still respect busy terminal and active recovery guards") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh))
            m.setupPending = true; m.pendingOperation = true
            for guardName in ["busy", "terminal", "adb", "restore"] {
                m.busy = guardName == "busy"; m.terminalActive = guardName == "terminal"
                m.adbTogglePending = guardName == "adb"; m.systemRestorePending = guardName == "restore"
                try check(!m.canManage, "Active operation guard was removed: " + guardName)
                m.enableScreenLocalization(); m.disableScreenLocalization()
                try check(m.operationTask == nil, "Blocked language action started a task: " + guardName)
            }
        }
        try test("Backup key test needs only host Web password and idle UI without granting write access") {
            let m = try model()
            try check(!m.canVerifyBackupKey, "Empty password permits key check")
            m.host="192.0.2.9";m.webPassword="synthetic-web-password";m.agentPassword=""
            try check(m.canVerifyBackupKey && !m.connected && !m.accessReady && !m.canApply && !m.canManage, "Key check requires unrelated access or authorizes writes")
            m.busy=true;try check(!m.canVerifyBackupKey,"Key check concurrent with operation")
            m.busy=false;m.terminalActive=true;try check(!m.canVerifyBackupKey,"Key check concurrent with terminal")
            m.terminalActive=false;m.host=" ";try check(!m.canVerifyBackupKey,"Empty host permits key check")
        }
        try await testAsync("Read-only failure retains form credentials and permits the next preparation action") {
            let m = try model()
            m.host = "not-an-ipv4-host"
            m.webPassword = "retained-web-canary"; m.agentPassword = "retained-agent-canary"; m.backupSuffix = "retained-backup-canary"
            m.verifyBackupKey()
            let task = m.operationTask
            try check(task != nil, "Read-only wrapper did not start")
            await task?.value
            try check(!m.busy && m.operationTask == nil && !m.preparationError.isEmpty, "Failed check left operation active")
            try check(m.webPassword == "retained-web-canary" && m.agentPassword == "retained-agent-canary" && m.backupSuffix == "retained-backup-canary", "Read-only check consumed form credentials")
            try check(m.canPrepareModem && m.canVerifyBackupKey, "Next user action requires app restart or credential re-entry")
            m.preparePreferredSSH(); await m.operationTask?.value
            try check(!m.busy && m.operationTask == nil && !m.preparationError.isEmpty && m.canPrepareModem && m.webPassword == "retained-web-canary" && m.agentPassword == "retained-agent-canary" && m.backupSuffix == "retained-backup-canary", "Failed preparation preflight consumed credentials, blocked retry or retained busy")
            if let enumerator = FileManager.default.enumerator(at: m.storage, includingPropertiesForKeys: [.isRegularFileKey]) {
                for case let file as URL in enumerator {
                    guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                    let bytes = try Data(contentsOf: file)
                    for secret in ["retained-web-canary", "retained-agent-canary", "retained-backup-canary"] {
                        try check(bytes.range(of: Data(secret.utf8)) == nil, "Form credential persisted to local file")
                    }
                }
            }
        }
        try test("Preparation credentials stay only in the active target context") {
            let m = try model()
            @MainActor func fill() { m.webPassword="context-web-canary"; m.agentPassword="context-agent-canary"; m.backupSuffix="context-suffix-canary" }
            @MainActor func cleared() -> Bool { m.webPassword.isEmpty && m.agentPassword.isEmpty && m.backupSuffix.isEmpty }
            fill(); m.editConnectionHost(m.host); m.editConnectionPort(m.port)
            m.editConnectionKeyPath(m.keyPath); m.editConnectionKnownHostsPath(m.knownHostsPath)
            try check(!cleared() && m.webPassword == "context-web-canary", "Unchanged context consumed credentials")
            m.busy=true; let originalHost=m.host; m.editConnectionHost("192.0.2.11")
            try check(m.host == originalHost && !cleared(), "Busy operation changed target or credentials")
            m.busy=false; m.editConnectionHost("192.0.2.11"); try check(cleared(), "Host change retained credentials")
            fill(); m.editConnectionPort("2202"); try check(cleared(), "Port change retained credentials")
            fill(); m.editConnectionKeyPath("/fixture/other-key"); try check(cleared(), "Key change retained credentials")
            fill(); m.editConnectionKnownHostsPath("/fixture/other-hosts"); try check(cleared(), "Trust-file change retained credentials")
            fill(); m.clearPreparationCredentials(); try check(cleared(), "Window-close cleanup retained credentials")
        }
        try await testAsync("Same-boot scoped refresh preserves unrelated state and pending recovery") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh)); m.acceptConnectionOverview(snapshot())
            let pending=Data("{\"fixture\":\"pending mutation must not replay\"}".utf8)
            try FileManager.default.createDirectory(at:m.storage,withIntermediateDirectories:true)
            let path=m.storage.appendingPathComponent("setup-pending.json"); try pending.write(to:path)
            let result=selection(.ssh)
            m.refreshConnectedSections([.information],reconnect:{result},collect:{_,sections in ConnectionOverviewSnapshot(summary:summary,limitedToADB:false,sections:sections)})
            await m.operationTask?.value
            try check(m.connected && m.vpnInspection != nil && m.displayInspection != nil,"Same-boot refresh discarded unrelated component state")
            let preserved=try Data(contentsOf:path)
            try check(preserved == pending && m.setupPending,"Read-only refresh changed pending recovery")
            m.refreshConnectedSections([.information],reconnect:{throw IMEIError.message("fixture unavailable")},collect:{_,_ in throw IMEIError.message("Unexpected read")})
            await m.operationTask?.value
            try check(m.connectionMonitorTask == nil && m.setupPending && !m.connected,"Failed refresh retained monitor or lost pending state")
            let afterFailure=try Data(contentsOf:path)
            try check(afterFailure == pending,"Failed refresh changed pending recovery")
        }
        try test("Lost SSH status cannot block preparation until an application restart") {
            let m = try model(); m.webPassword = "fixture-web"; m.acceptChannelSelection(selection(.ssh))
            m.markConnectionUnavailable("")
            m.markConnectionUnavailable("fixture connection refused")
            try check(!m.connected && !m.hasSSHForPreparation && m.canPrepareModem, "Disconnected SSH retained available status and blocked preparation")
        }
        try await testAsync("Explicit refresh replaces stale boot session and remains recoverable after a failed read") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh)); m.acceptConnectionOverview(snapshot())
            let changedBoot="3a2fb1c5-1bbf-4d3b-92a8-3daaf5510601"
            let freshSummary=ConnectionDeviceSummary(identity:identity,bootID:changedBoot,imei:imei,fields:["firmware":"fixture"])
            let proof=DiagnosticDeviceProof(identity:identity,routerHash:ModemEngine.routerHash,bootID:changedBoot,webIdentity:nil)
            let diagnostic=DiagnosticSession(transport:"ssh",reason:"fresh fixture",proof:proof,readIdentity:{proof},execute:{_,_ in throw IMEIError.message("Unexpected modem command")})
            let fresh=ReadOnlyChannelSession(mode:.ssh,summary:freshSummary,diagnosticSession:diagnostic,readSummary:{freshSummary})
            let result=ChannelSelection(requestedMode:.ssh,actualMode:.ssh,statuses:[ConnectionChannelStatus(mode:.ssh,state:.available,message:"fresh",summary:freshSummary)],session:fresh,reason:"fresh")
            m.refreshConnectedSections([.information],reconnect:{result},collect:{session,sections in
                guard session === fresh else { throw IMEIError.message("Stale boot session reused") }
                return ConnectionOverviewSnapshot(summary:freshSummary,limitedToADB:false,sections:sections)
            })
            await m.operationTask?.value
            try check(m.connected && m.channelSession === fresh && !m.busy && m.operationTask == nil,"Explicit refresh did not rebind the same device after reboot")
            try check(m.vpnInspection == nil && m.displayInspection == nil && m.esimSnapshot == nil,"Previous-boot component states remained authoritative")
            m.refreshConnectedSections([.information],reconnect:{throw IMEIError.message("fixture SSH refusal")},collect:{_,_ in throw IMEIError.message("Read after failed reconnect")})
            await m.operationTask?.value
            try check(!m.connected && !m.canManage && !m.busy && m.operationTask == nil && !m.connectionReason.isEmpty,"Failed refresh kept compatible/busy state")
            m.refreshConnectedSections([.information],reconnect:{result},collect:{_,sections in ConnectionOverviewSnapshot(summary:freshSummary,limitedToADB:false,sections:sections)})
            await m.operationTask?.value
            try check(m.connected && m.channelSession === fresh && !m.busy,"Retry required restarting the application")
            m.connectionMonitorTask?.cancel()
        }
        try test("SSH acceptance enables connected sidebar and management after busy ends") {
            let m = try model(); m.busy = true; m.acceptChannelSelection(selection(.ssh))
            try check(m.connected && m.accessReady && m.activeChannel == .ssh && m.connectionLabel.contains("Подключено") && m.connectionLabel.contains("SSH"), "SSH not reflected as connected")
            try check(!m.canManage && !m.canCollectDiagnostics, "Buttons enabled during hydration")
            m.busy = false
            try check(m.canManage && m.canReadModem && m.canCollectDiagnostics, "SSH controls remain disabled")
            try check(m.connectedIdentity == identity && m.connectedIMEI == imei && m.currentIMEI1 == imei, "Connected identity not retained")
        }
        try test("ADB availability is reserved for SSH preparation") {
            let m = try model(); m.connectionMode = .adb; m.acceptChannelSelection(selection(.adb, requested: .adb))
            try check(!m.connected && !m.accessReady && m.activeChannel == nil && !m.canCollectDiagnostics && !m.canCollectFirmwareSupport, "ADB connection not visible")
            try check(!m.canManage && !m.canReadModem && !m.canUseSystemBackupConnection && !m.canApplyTTL, "ADB gained SSH capabilities")
            m.installDisplay(); m.applyDisplayLayout(); m.installVPN(); m.installAgent(custom: false); m.restoreAgent()
            m.enableScreenLocalization(); m.applyTTLSettings(); m.createDeviceBackup(); m.createSystemBackup()
            try check(m.operationTask == nil && !m.busy, "ADB mutation scheduled background work")
            try check(m.connectionCapabilityText.contains("подготовки") && m.connectionCapabilityText.contains("SSH"), "ADB restriction not explained")
        }
        try test("Web and agent discovery do not masquerade as active modem connection") {
            for mode in [ConnectionMode.web, .agent] {
                let m = try model(); m.acceptChannelSelection(selection(mode))
                try check(!m.connected && m.channelSession == nil && m.activeChannel == nil && !m.canManage && !m.canCollectDiagnostics, "Weak API became active connection")
                try check(m.channelStatuses.first(where: { $0.mode == mode })?.state == .available, "Discovery information lost")
            }
        }
        try test("Missing or mismatched diagnostic session cannot enable SSH") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh, shell: false))
            try check(!m.connected && !m.canManage, "SSH without diagnostic proof accepted")
            var mismatch = selection(.adb); mismatch.actualMode = .ssh
            m.acceptChannelSelection(mismatch)
            try check(!m.connected && !m.canManage, "Mismatched selected channel accepted")
        }
        try test("Stock Web login challenge permits preparation without claiming connection") {
            let m = try model()
            m.channelStatuses = [ConnectionChannelStatus(mode: .web, state: .authenticationRequired, message: "Штатный Web ответил; нужен пароль")]
            m.connectionsChecked = true
            try check(m.isStockWebAvailable && m.canPrepareModem && !m.connected && !m.canManage, "Web discovery readiness wrong")
            try check(m.webPassword.isEmpty && m.agentPassword.isEmpty && m.canPrepareModem, "Preparation requires unrelated credentials before checking reusable SSH")
            for state in [ConnectionChannelState.unavailable, .invalidPassword, .rateLimited, .identityMismatch, .trustRejected, .unsupported, .notChecked] {
                m.channelStatuses[0].state = state
                try check(!m.isStockWebAvailable && !m.canPrepareModem, "Unverified/unavailable Web enabled preparation")
            }
        }
        try test("Rejected Web password and rate limit block new setup with a distinct explanation") {
            for state in [ConnectionChannelState.invalidPassword, .rateLimited] {
                let m = try model(); m.webPassword = "fixture-web-secret"; m.agentPassword = "fixture-agent-secret"
                m.connectionsChecked = true
                m.channelStatuses = [ConnectionChannelStatus(mode: .web, state: state, message: "fixture")]
                try check(!m.canPrepareModem && !m.isStockWebAvailable, "Rejected Web login enabled new setup")
                let reason = m.preparationUnavailableReason ?? ""
                try check(state == .invalidPassword ? reason.contains("Неверный пароль") : reason.contains("блокиров"), "Rejected Web login explanation is ambiguous")
                m.preparePreferredSSH()
                try check(m.operationTask == nil && !m.busy, "Rejected Web login started transport")
                m.setupPending = true
                try check(m.canPrepareModem && m.preparationUnavailableReason == nil, "Known HTTP failure hides interrupted setup recovery")
            }
        }
        try test("Existing cleanup and core replacement journals remain recoverable without granting IMEI writes") {
            let m=try model();m.acceptChannelSelection(selection(.ssh))
            try check(!m.componentCleanupPending && !m.coreReplacementPending && !m.setupPending && m.operationTask == nil, "Fresh connection started preparation or created recovery intent")
            let cleanup = ComponentCleanup.pendingURL(root:isolatedStorage)
            let replacement = isolatedStorage.appendingPathComponent("core-replacement-pending.json")
            let original = Data("{\"fixture\":\"existing recovery intent\"}".utf8)
            try savePrivate(original, cleanup)
            m.refreshBackups()
            try check(m.componentCleanupPending && m.setupPending && !m.componentCleanupCanCancel && m.canPrepareModem && m.canManage && !m.canApply,
                      "Cleanup recovery hides unrelated components or grants IMEI authorization")
            m.webPassword = "recovery-context-canary"; m.editConnectionHost("192.0.2.15")
            let unchanged = try Data(contentsOf:cleanup)
            try check(m.webPassword.isEmpty && !m.connected && !m.canManage && unchanged == original && m.operationTask == nil,
                      "Target change retained credentials or replayed/rewrote old recovery intent")
            try FileManager.default.removeItem(at:cleanup); try savePrivate(original,replacement); m.refreshBackups()
            try check(!m.componentCleanupPending && m.coreReplacementPending && m.setupPending && m.canPrepareModem && !m.canApply && m.operationTask == nil,
                      "Core replacement recovery is hidden or implicitly dispatched")
        }
        try test("Cleanup cancel is phase gated and observes busy terminal and operation guards") {
            let m=try model();m.componentCleanupPending=true;m.componentCleanupCanCancel=true
            try check(m.canCancelComponentCleanup,"Known undispatched cancellation requires credentials")
            m.busy=true;try check(!m.canCancelComponentCleanup,"Busy cancel allowed");m.busy=false
            m.terminalActive=true;try check(!m.canCancelComponentCleanup,"Terminal cancel allowed");m.terminalActive=false
            m.pendingOperation=true;try check(!m.canCancelComponentCleanup,"Other operation cancel allowed");m.pendingOperation=false
            m.componentCleanupCanCancel=false;try check(!m.canCancelComponentCleanup,"Unknown/dispatched cancel allowed")
        }
        try test("Explicit core preparation and recovery respect every concurrent operation guard") {
            let m=try model();m.acceptChannelSelection(selection(.ssh))
            try check(m.canPrepareModem && m.preparationUnavailableReason == nil && m.operationTask == nil,"Working SSH cannot offer explicit core preparation or prepared implicitly")
            for recovery in [false, true] {
                m.setupPending = recovery
                for guardName in ["busy", "terminal", "imei", "restore", "diagnostic", "adb"] {
                    m.busy = guardName == "busy"; m.terminalActive = guardName == "terminal"
                    m.pendingOperation = guardName == "imei"; m.systemRestorePending = guardName == "restore"
                    m.diagnosticADBPending = guardName == "diagnostic"; m.adbTogglePending = guardName == "adb"
                    try check(!m.canPrepareModem,"Preparation bypasses guard: " + guardName)
                    m.preparePreferredSSH(); try check(m.operationTask == nil,"Blocked preparation dispatched a task: " + guardName)
                }
                m.busy=false;m.terminalActive=false;m.pendingOperation=false;m.systemRestorePending=false;m.diagnosticADBPending=false;m.adbTogglePending=false
                try check(m.canPrepareModem,"Cleared operation guards still block explicit preparation/recovery")
            }
            m.setupPending=false;m.editConnectionHost("192.0.2.12")
            try check(!m.connected && !m.hasSSHForPreparation && !m.canPrepareModem && m.operationTask == nil,"Preparation authorization leaked to changed target")
        }
        try test("Firmware policy cannot change during an operation or active terminal") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh))
            let selected = m.channelSession
            m.busy = true; m.setFirmwareCheckSkipped(true)
            try check(!m.skipFirmwareCheck && m.channelSession === selected, "Busy operation changed firmware policy or session")
            m.busy = false; m.terminalActive = true; m.setFirmwareCheckSkipped(true)
            try check(!m.skipFirmwareCheck && m.channelSession === selected && m.terminalActive, "Firmware policy interrupted an active terminal")
        }
        try test("Explicit firmware override reaches preparation while preserving target and pending intent") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh))
            try check(!m.skipFirmwareCheck && !m.connection.skipFirmwareCheck, "Override is enabled by default")
            m.webPassword = "policy-web-canary"; m.agentPassword = "policy-agent-canary"; m.backupSuffix = "policy-suffix-canary"
            let pending = Data("{\"test\":\"pending intent must remain unchanged\"}".utf8)
            try FileManager.default.createDirectory(at: m.storage, withIntermediateDirectories: true)
            let path = m.storage.appendingPathComponent("setup-pending.json"); try pending.write(to: path)
            m.setFirmwareCheckSkipped(true)
            try check(m.connection.skipFirmwareCheck && !m.connected && m.channelSession == nil && !m.canManage, "Old policy session remained usable")
            try check(m.connectedIdentity == identity && m.connectedIMEI == imei, "Override discarded device binding")
            try check(m.webPassword == "policy-web-canary" && m.agentPassword == "policy-agent-canary" && m.backupSuffix == "policy-suffix-canary", "Override consumed preparation credentials")
            let manager = try OnboardingEngine(root: m.storage, resources: m.resources, connection: m.connection)
            try check(manager.currentConnection.skipFirmwareCheck, "Preparation did not receive the explicit override")
            let unchanged = try Data(contentsOf: path)
            try check(unchanged == pending && m.operationTask == nil, "Policy toggle dispatched an action or modified pending intent")
            m.setFirmwareCheckSkipped(false)
            try check(!m.connection.skipFirmwareCheck && m.operationTask == nil, "Firmware check cannot be re-enabled without an operation")
        }
        try test("Firmware override permits eSIM page installation after a fresh compatible SSH session") {
            let m = try model(); m.setFirmwareCheckSkipped(true)
            try check(!m.canInstallEsimDisplay, "Override alone authorizes page installation")
            m.acceptChannelSelection(selection(.ssh))
            try check(m.canInstallEsimDisplay, "Firmware override blocks a compatible connected device")
            m.esimPreview = true; try check(!m.canInstallEsimDisplay, "Preview can install pages"); m.esimPreview = false
            m.busy = true; try check(!m.canInstallEsimDisplay, "Busy state can install pages"); m.busy = false
            m.terminalActive = true; try check(!m.canInstallEsimDisplay, "Active terminal can install pages"); m.terminalActive = false
            m.setupPending = true; try check(m.canInstallEsimDisplay, "Unrelated pending setup hides page installation; backend checks still apply"); m.setupPending = false
            m.setFirmwareCheckSkipped(false)
            try check(!m.canInstallEsimDisplay, "Re-enabled firmware policy reuses the previous session")
        }
        try test("Existing SSH permits explicit core replacement without implicit dispatch or legacy Web ADB") {
            let m = try model()
            m.connectionsChecked = true
            m.channelStatuses = [ConnectionChannelStatus(mode: .ssh, state: .available, message: "verified SSH"),
                                 ConnectionChannelStatus(mode: .web, state: .available, message: "verified Web")]
            try check(m.canPrepareModem && m.preparationUnavailableReason == nil && m.operationTask == nil && !m.busy, "Existing SSH hid explicit preparation or started it automatically")
            m.setFirmwareCheckSkipped(true)
            try check(m.canPrepareModem && !m.canEnableDiagnosticADB && m.connectionsChecked && m.channelStatuses.count == 2 && m.operationTask == nil, "Override changed SSH preparation availability or enabled legacy Web ADB")
            m.busy = true; try check(!m.canPrepareModem, "Override bypassed busy guard"); m.busy = false
            m.pendingOperation = true; try check(!m.canPrepareModem, "Override bypassed IMEI recovery"); m.pendingOperation = false
            m.systemRestorePending = true; try check(!m.canPrepareModem, "Override bypassed restore recovery"); m.systemRestorePending = false
            m.channelStatuses[1].state = .invalidPassword
            try check(m.canPrepareModem, "Rejected Web credentials hid the independent verified SSH path")
            m.channelStatuses[0].state = .unavailable
            try check(!m.canPrepareModem, "Rejected Web credentials authorized preparation without another verified path")
            m.channelStatuses[0].state = .unavailable; m.channelStatuses[1].state = .available
            m.skipFirmwareCheck = false
            try check(m.canPrepareModem, "Absent SSH blocked normal preparation")
            m.connected = true; m.activeChannel = .ssh; m.accessReady = true
            try check(m.canPrepareModem, "Active SSH was ignored when discovery was stale")
            m.setupPending = true
            try check(m.canPrepareModem, "Verified SSH prevented completing interrupted preparation")
        }
        try test("Diagnostic ADB is independent of agent password and SSH readiness but respects operation guards") {
            let m = try model(); m.webPassword = "fixture-web"; m.agentPassword = ""
            m.acceptChannelSelection(selection(.ssh)); m.channelStatuses.append(ConnectionChannelStatus(mode: .web, state: .notChecked, message: "password changed"))
            try check(!m.canEnableDiagnosticADB && !m.canChangeADB && m.canPrepareModem && m.operationTask == nil, "Live SSH used legacy Web ADB, unknown control state, or hid explicit core preparation")
            m.terminalActive = true; try check(!m.canEnableDiagnosticADB, "Open terminal did not block automatic USB change"); m.terminalActive = false
            m.busy = true; try check(!m.canEnableDiagnosticADB, "Busy guard bypassed"); m.busy = false
            m.setupPending = true; try check(!m.canEnableDiagnosticADB, "Setup pending bypassed"); m.setupPending = false
            m.pendingOperation = true; try check(!m.canEnableDiagnosticADB, "IMEI pending bypassed"); m.pendingOperation = false
            m.systemRestorePending = true; try check(!m.canEnableDiagnosticADB, "System restore pending bypassed"); m.systemRestorePending = false
            m.markConnectionUnavailable(""); m.webPassword = ""; m.channelStatuses = []; m.diagnosticADBPending = true
            try check(m.canEnableDiagnosticADB && !m.canPrepareModem, "Diagnostic resume requires Web password or permits competing setup")
        }
        try test("ADB checkbox requires known state; explicit disable remains available") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh))
            m.setADBEnabled(true)
            try check(m.adbControlStatus == nil && !m.canChangeADB && m.canDisableADB && m.operationTask == nil && !m.busy, "Unknown state enabled ADB or hid explicit disable")
            m.adbControlStatus = .init(enabled: true, supportsChange: true, descriptorsReady: true)
            try check(m.canChangeADB, "Confirmed adapter remained disabled")
            m.adbTogglePending = true; m.setADBEnabled(false)
            try check(!m.canChangeADB && !m.canManage && !m.canPrepareModem && m.operationTask == nil, "Pending transaction allowed competing work")
            m.adbTogglePending = false; m.terminalActive = true; m.setADBEnabled(false)
            try check(!m.canChangeADB && m.operationTask == nil, "Terminal did not block USB change")
        }
        try test("Editing one password invalidates only its HTTP check and preserves connected sections") {
            let m = try model(); let chosen = selection(.ssh)
            m.acceptChannelSelection(chosen); m.acceptConnectionOverview(snapshot())
            m.moveDisplayMetric(.uptime, before: .cpu); let draft = m.displayLayout
            m.channelStatuses += [ConnectionChannelStatus(mode: .web, state: .invalidPassword, message: "fixture wrong Web password"),
                                  ConnectionChannelStatus(mode: .agent, state: .available, message: "fixture authenticated agent")]
            m.connectionsChecked = true
            m.webPassword = "corrected-web-secret"
            try check(m.channelStatuses.first(where: { $0.mode == .web })?.state == .notChecked, "Web password edit retained obsolete rejection")
            try check(m.channelStatuses.first(where: { $0.mode == .web })?.message.contains("Пароль изменён") == true, "Web password edit missing recheck hint")
            try check(m.channelStatuses.first(where: { $0.mode == .agent })?.state == .available, "Web password edit invalidated agent")
            try check(m.canPrepareModem && m.preparationUnavailableReason == nil && m.operationTask == nil, "Password edit hid the verified SSH preparation path or started preparation")
            m.agentPassword = "corrected-agent-secret"
            try check(m.channelStatuses.first(where: { $0.mode == .agent })?.state == .notChecked, "Agent password edit retained obsolete success")
            try check(m.connected && m.canManage && m.channelSession === chosen.session && m.activeChannel == .ssh, "Password edit disconnected verified SSH")
            try check(m.modemInformation != nil && m.displayLayout == draft && m.displayDraftEdited && m.sectionsUpdatedAt != nil, "Password edit cleared device data or launcher draft")
            try check(m.connectionsChecked && m.channelStatuses.first(where: { $0.mode == .ssh })?.state == .available, "Password edit triggered passive probing or invalidated SSH")
            try check(!m.log.contains("corrected-web-secret") && !m.log.contains("corrected-agent-secret") && m.operationTask == nil, "Password edit logged secrets or started transport")
        }
        try test("Unchanged secrets and setup cleanup do not invalidate verified checks") {
            let m = try model(); m.webPassword = "fixture-secret"; m.agentPassword = "fixture-agent-secret"
            m.channelStatuses = [ConnectionChannelStatus(mode: .web, state: .available, message: "fixture Web"),
                                 ConnectionChannelStatus(mode: .agent, state: .available, message: "fixture agent")]
            m.webPassword = "fixture-secret"
            try check(m.channelStatuses.allSatisfy { $0.state == .available }, "Assigning unchanged password invalidated check")
            m.busy = true; m.webPassword = ""; m.agentPassword = ""
            try check(m.channelStatuses.allSatisfy { $0.state == .available }, "Clearing secrets during setup invalidated completed checks")
        }
        try test("Passive checks preserve explicit HTTP password results without repeated login or stale summary") {
            for state in [ConnectionChannelState.available, .invalidPassword, .rateLimited] {
                let m = try model()
                m.channelStatuses = [ConnectionChannelStatus(mode: .web, state: state, message: "manual result", summary: summary),
                                     ConnectionChannelStatus(mode: .agent, state: state, message: "manual agent result", summary: summary)]
                let passive = [ConnectionChannelStatus(mode: .web, state: .authenticationRequired, message: "Web reachable"),
                               ConnectionChannelStatus(mode: .agent, state: .authenticationRequired, message: "Agent reachable")]
                m.acceptDiscoveredStatuses(passive, authenticate: false)
                try check(m.channelStatuses.allSatisfy { $0.state == state && $0.message.contains("последней ручной проверке") && $0.summary == nil }, "Passive check erased password result or presented stale identity as current")
                let messages = m.channelStatuses.map(\.message)
                m.acceptDiscoveredStatuses(passive, authenticate: false)
                try check(m.channelStatuses.map(\.message) == messages, "Repeated passive checks duplicated status text")
                try check(m.canPrepareModem == (state == .available), "Passive probe erased preparation guard")
                m.acceptDiscoveredStatuses([ConnectionChannelStatus(mode: .web, state: .available, message: "fresh authenticated result")], authenticate: true)
                try check(m.channelStatuses.first?.state == .available && m.channelStatuses.first?.message == "fresh authenticated result" && m.canPrepareModem, "Explicit successful retry did not replace old result")
                m.acceptDiscoveredStatuses([ConnectionChannelStatus(mode: .web, state: .invalidPassword, message: "fresh invalid result")], authenticate: true)
                try check(!m.canPrepareModem && m.channelStatuses.first?.state == .invalidPassword, "Explicit rejected retry retained previous success")
            }
        }
        try test("Passive failures and password edits supersede earlier HTTP authentication") {
            for state in [ConnectionChannelState.unavailable, .identityMismatch, .trustRejected] {
                let m = try model()
                m.channelStatuses = [ConnectionChannelStatus(mode: .web, state: .available, message: "old Web success")]
                m.acceptDiscoveredStatuses([ConnectionChannelStatus(mode: .web, state: state, message: "fresh failure")], authenticate: false)
                try check(m.channelStatuses.first?.state == state && m.channelStatuses.first?.message == "fresh failure" && !m.canPrepareModem, "Passive failure concealed by old authentication")
            }
            let m = try model()
            m.channelStatuses = [ConnectionChannelStatus(mode: .web, state: .available, message: "old Web success")]
            m.webPassword = "replacement-secret"
            m.acceptDiscoveredStatuses([ConnectionChannelStatus(mode: .web, state: .authenticationRequired, message: "Web reachable; enter password")], authenticate: false)
            try check(m.channelStatuses.first?.state == .authenticationRequired && !m.channelStatuses[0].message.contains("последней"), "Password edit allowed old authenticated result to return")
        }
        try test("Interrupted setup remains resumable without Web discovery") {
            let m = try model(); m.setupPending = true
            try check(m.canPrepareModem && !m.isStockWebAvailable, "Recovery preparation hidden")
            m.busy = true; try check(!m.canPrepareModem, "Busy preparation enabled"); m.busy = false
            m.pendingOperation = true; try check(!m.canPrepareModem, "IMEI transaction ignored"); m.pendingOperation = false
            m.systemRestorePending = true; try check(!m.canPrepareModem, "System restore ignored")
        }
        try test("RAM recovery SSH remains available without normal firmware connection; ADB blocked") {
            let m = try model(); m.keyPath = "/dev/null"; m.knownHostsPath = "/dev/null"
            for mode in [ConnectionMode.automatic, .ssh] {
                m.connectionMode = mode
                try check(!m.connected && m.canUseSystemBackupConnection, "Disconnected RAM recovery requires unavailable normal-firmware probe")
            }
            m.connectionMode = .adb
            try check(!m.canUseSystemBackupConnection, "Manual ADB enabled SSH recovery")
            m.connectionMode = .automatic; m.activeChannel = .adb
            try check(!m.canUseSystemBackupConnection, "Selected ADB silently allowed SSH recovery")
            m.activeChannel = nil; m.busy = true
            try check(!m.canUseSystemBackupConnection, "Busy recovery enabled")
            m.busy = false; m.keyPath = ""
            try check(!m.canUseSystemBackupConnection, "Recovery enabled without SSH key")
        }
        try test("Successful overview populates all sections and launcher install eligibility") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh)); m.acceptConnectionOverview(snapshot())
            try check(m.connected && m.canManage && m.modemInformation?.model == "ZTE MU5250", "Overview lost connection")
            try check(m.displayInspection?.canInstall == true && m.displaySavedLayout == .defaultLayout, "Installable launcher not hydrated")
            try check(m.vpnInspection != nil && m.ttlStatus != nil && m.screenLocalizationStatus != nil && m.agentInstallationStatus != nil && m.applicationInventory != nil, "Missing hydrated section")
            try check(m.sshAccountsLoaded && m.sshAccounts.count == 1 && m.sshListenerReady && m.accessState != nil, "SSH account section not hydrated")
            try check(m.ttlOutboundEnabled && m.ttlOutboundValue == "65" && m.ttlInboundIncrementEnabled && m.ttlInboundIncrementValue == "2", "TTL UI fields not hydrated")
            try check(m.sectionsUpdatedAt != nil && m.sectionRefreshErrors.isEmpty, "Completion not reflected")
        }
        try test("Information refresh preserves every unrelated section, its error and editor drafts") {
            let m = try model(); let chosen = selection(.ssh)
            m.acceptChannelSelection(chosen); m.acceptConnectionOverview(snapshot())
            m.moveDisplayMetric(.uptime, before: .cpu); let draft = m.displayLayout
            m.ttlOutboundValue = "117"; m.ttlInboundIncrementValue = "3"
            m.packagePreview = "preserved preview"; m.packagePreviewName = "fixture"
            m.sectionRefreshErrors = [.vpn: "earlier VPN error", .information: "earlier information error"]
            m.vpnError = "earlier VPN error"
            let value = ConnectionOverviewSnapshot(summary: summary, limitedToADB: false, sections: [.information], information: snapshot().information)
            m.acceptConnectionOverview(value)
            try check(m.modemInformation != nil && m.sectionRefreshErrors[.information] == nil, "Requested section not replaced")
            try check(m.displayInspection != nil && m.displaySavedLayout != nil && m.vpnInspection != nil && m.ttlStatus != nil && m.screenLocalizationStatus != nil && m.agentInstallationStatus != nil && m.applicationInventory != nil && m.accessState != nil, "Information refresh cleared a different section")
            try check(m.sshAccountsLoaded && m.sshAccounts.count == 1 && m.sshListenerReady, "Information refresh cleared SSH users")
            try check(m.displayLayout == draft && m.displayDraftEdited && m.ttlOutboundValue == "117" && m.ttlInboundIncrementValue == "3", "Information refresh replaced an unrelated editor draft")
            try check(m.packagePreview == "preserved preview" && m.packagePreviewName == "fixture" && m.vpnError == "earlier VPN error" && m.sectionRefreshErrors == [.vpn: "earlier VPN error"], "Information refresh cleared an unrelated result/error")
            try check(m.connected && m.channelSession === chosen.session && m.canManage, "Information refresh replaced verified connection")
        }
        try test("A failed scoped information refresh clears only its own stale result") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh)); m.acceptConnectionOverview(snapshot())
            m.sectionRefreshErrors[.agent] = "earlier agent error"
            m.acceptConnectionOverview(ConnectionOverviewSnapshot(summary: summary, limitedToADB: false, sections: [.information], errors: [.information: "fixture information failure"]))
            try check(m.modemInformation == nil && m.sectionRefreshErrors[.information] == "fixture information failure", "Scoped failure left stale information")
            try check(m.connected && m.canManage && m.agentInstallationStatus != nil && m.displayInspection != nil && m.accessState != nil && m.applicationInventory != nil && m.sectionRefreshErrors[.agent] == "earlier agent error", "Scoped failure erased unrelated data or disconnected")
        }
        try test("Quick SSH accepts operation-measured IMEI identity and retains CID through failures") {
            let m = try model()
            let quick=SSHReadProof(uid:"0",system:"Linux",architecture:"aarch64",cid:identity.cid,bootID:boot)
            let light=ConnectionDeviceSummary(bootID:boot,fields:["cid":identity.cid,"sshReadOnly":"1","accessProfile":"read-only-ssh"])
            let diagnostic=DiagnosticSession(reason:"quick",proof:quick,readIdentity:{quick},execute:{_,_ in throw IMEIError.message("No remote")})
            let selected=ReadOnlyChannelSession(mode:.ssh,summary:light,diagnosticSession:diagnostic,readSummary:{light})
            m.acceptChannelSelection(ChannelSelection(requestedMode:.ssh,actualMode:.ssh,statuses:[],session:selected,reason:"quick"))
            try check(m.connectedIdentity == nil && m.connectedReadCID == identity.cid && m.canManage, "Quick connection fabricated firmware or lost CID")
            for state in [DeviceState(identity:Identity(cid:String(repeating:"f",count:32),firmwareHash:identity.firmwareHash),boot:boot,records:[],imeis:[imei,imei]),
                          DeviceState(identity:identity,boot:UUID().uuidString,records:[],imeis:[imei,imei])] {
                var refused=false;do { try m.acceptIMEIRead(state) } catch { refused=true }
                try check(refused && m.connectedIdentity == nil,"Quick IMEI read accepted CID/boot drift")
            }
            try m.acceptIMEIRead(DeviceState(identity:identity,boot:boot,records:[],imeis:[imei,"490154203237526"]))
            try check(m.connectedIdentity == identity && m.channelSession === selected && m.currentIMEI1 == imei, "Measured identity rejected or replaced session")
            m.markConnectionUnavailable("fixture timeout")
            try check(m.connectedReadCID == identity.cid, "Transient failure lost bound CID")
            m.connectedIdentity = nil
            let missing=SSHReadProof(uid:"0",system:"Linux",architecture:"aarch64",bootID:boot)
            let missingSummary=ConnectionDeviceSummary(bootID:boot,fields:["sshReadOnly":"1"])
            let missingShell=DiagnosticSession(reason:"CID unavailable",proof:missing,readIdentity:{missing},execute:{_,_ in throw IMEIError.message("No remote")})
            let missingSession=ReadOnlyChannelSession(mode:.ssh,summary:missingSummary,diagnosticSession:missingShell,readSummary:{missingSummary})
            m.acceptChannelSelection(ChannelSelection(requestedMode:.ssh,actualMode:.ssh,statuses:[],session:missingSession,reason:"quick"))
            var retainedCIDRefusal=false
            do { try m.acceptIMEIRead(DeviceState(identity:Identity(cid:String(repeating:"f",count:32),firmwareHash:identity.firmwareHash),boot:boot,records:[],imeis:[imei,imei])) } catch { retainedCIDRefusal=true }
            try check(retainedCIDRefusal,"Operation ignored previously observed CID when quick metadata was unavailable")
            m.editConnectionHost("192.0.2.201")
            try check(m.connectedReadCID == nil && m.connectedIdentity == nil, "New endpoint retained old CID")
        }
        try test("Reading IMEI preserves verified session, sections and drafts; identity drift is refused") {
            let m = try model(); let chosen = selection(.ssh)
            m.acceptChannelSelection(chosen); m.acceptConnectionOverview(snapshot())
            m.ttlOutboundValue = "117"
            let state = DeviceState(identity: identity, boot: boot, records: [], imeis: [imei, "490154203237526"])
            try m.acceptIMEIRead(state)
            try check(m.currentIMEI1 == imei && m.currentIMEI2 == state.imeis[1] && m.connected && m.channelSession === chosen.session, "IMEI read discarded the selected session")
            try check(m.modemInformation != nil && m.displayInspection != nil && m.applicationInventory != nil && m.ttlOutboundValue == "117", "IMEI read refreshed unrelated sections")
            for changed in [DeviceState(identity: identity, boot: UUID().uuidString, records: [], imeis: state.imeis),
                            DeviceState(identity: identity, boot: boot, records: [], imeis: [state.imeis[1], imei])] {
                var rejected = false
                do { try m.acceptIMEIRead(changed) } catch { rejected = true }
                try check(rejected && m.channelSession === chosen.session && m.currentIMEI1 == imei, "IMEI refresh accepted changed device identity/boot")
            }
        }
        try await testAsync("IMEI read failure does not disconnect the verified SSH session") {
            let m = try model()
            try secureDirectory(m.storage)
            let key = m.storage.appendingPathComponent("synthetic-ssh-file")
            try Data("synthetic".utf8).write(to: key)
            m.keyPath = key.path; m.knownHostsPath = key.path
            let chosen = selection(.ssh); m.acceptChannelSelection(chosen); m.acceptConnectionOverview(snapshot())
            // Fail before transport, inside the same catch as helper/DIAG errors.
            try FileManager.default.createDirectory(at: m.storage.appendingPathComponent("operation.lock"), withIntermediateDirectories: false)
            m.readIMEI(); await m.operationTask?.value
            try check(m.log.contains("локальную блокировку") && !m.busy, "Fixture did not reach operation failure")
            try check(m.connected && m.canManage && m.channelSession === chosen.session && m.modemInformation != nil, "Independent IMEI error disconnected SSH")
        }
        try test("Partial IMEI read keeps session and clears a stale second IMEI") {
            let m = try model(); let chosen = selection(.ssh)
            m.acceptChannelSelection(chosen); m.acceptConnectionOverview(snapshot())
            m.currentIMEI2 = "490154203237526"; m.ttlOutboundValue = "117"
            try m.acceptIMEIRead(IMEIReadState(identity: identity, boot: boot, primary: imei, secondary: nil))
            try check(m.currentIMEI1 == imei && m.currentIMEI2.isEmpty && m.imeiRecordCount == 1 && m.imeiReadNote.contains("статус 5"), "Partial read reused or fabricated IMEI2")
            try check(m.connected && m.channelSession === chosen.session && m.ttlOutboundValue == "117", "Partial read disconnected or refreshed other sections")
            m.imei1 = "356938035643809"; m.imei2 = "invalid stale second value"
            try check(m.canApply, "Single IMEI still requires a second target")
            var rejected = false
            do { try m.acceptIMEIRead(IMEIReadState(identity: identity, boot: UUID().uuidString, primary: imei, secondary: nil)) } catch { rejected = true }
            try check(rejected && m.currentIMEI2.isEmpty, "Partial read ignored changed boot")
            try m.acceptIMEIRead(IMEIReadState(identity: identity, boot: boot, primary: imei, secondary: "490154203237526"))
            try check(m.imeiReadNote.isEmpty && m.imeiRecordCount == 2 && !m.canApply, "Recovered pair retained single-slot write permission")
        }
        try test("Information refresh refuses stale ADB state before any transport call") {
            let m = try model(); m.host = "invalid host for isolated test"
            m.channelSession = selection(.adb).session; m.activeChannel = .adb; m.connected = true
            m.acceptConnectionOverview(snapshot()); m.ttlOutboundValue = "117"
            m.refreshModemInformation(); m.collectFirmwareSupport()
            try check(m.operationTask == nil && !m.busy && !m.canReadModem && !m.canCollectFirmwareSupport && !m.canCollectDiagnostics, "Stale ADB enabled ordinary modem work")
            try check(m.modemInformation != nil && m.ttlOutboundValue == "117", "Refused request erased unrelated state")
        }
        try test("Partial overview errors retain connection, good sections and user's launcher draft") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh)); m.moveDisplayMetric(.uptime, before: .cpu)
            let draft = m.displayLayout
            var value = snapshot(); value.display = nil; value.vpn = nil; value.errors = [.display: "unsupported screen", .vpn: "unknown controller"]
            m.acceptConnectionOverview(value)
            try check(m.connected && m.canManage && m.agentInstallationStatus?.running == true && m.modemInformation != nil, "Optional error disconnected modem")
            try check(m.displayLayout == draft && m.displayDraftEdited && m.displaySavedLayout == nil, "Read refresh replaced local draft")
            try check(m.displayError == "unsupported screen" && m.vpnError == "unknown controller" && m.sectionRefreshErrors.count == 2, "Optional error not exposed")
        }
        try test("Failed access refresh removes stale account and service status") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh)); m.acceptConnectionOverview(snapshot())
            var value = snapshot(); value.access = nil; value.errors[.access] = "access temporarily unavailable"
            m.acceptConnectionOverview(value)
            try check(m.connected && m.canManage, "Access error disconnected modem")
            try check(m.accessState == nil && m.sshAccounts.isEmpty && !m.sshAccountsLoaded && !m.sshListenerReady, "Failed refresh left stale access/account status")
        }
        try test("Connection invalidation clears all modem-specific sections, controls and identity") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh)); m.acceptConnectionOverview(snapshot())
            m.moveDisplayMetric(.uptime, before: .cpu); m.packagePreview = "stale preview"; m.packagePreviewName = "package"
            m.currentIMEI2 = "123456789012347"; m.sshRecoveryPending = true; m.sshRecoveryKind = .delete
            m.systemRestoreConfirmation = "stale confirmation"; m.preparationError = "old error"; m.diagnosticADBMessage = "old modem ADB ready"; m.connectionsChecked = true
            m.invalidateChannelConnection()
            try check(!m.connected && !m.accessReady && m.channelSession == nil && m.channelSummary == nil && m.activeChannel == nil, "Transport retained after invalidation")
            try check(m.connectedIdentity == nil && m.connectedIMEI == nil && m.connectedWebIdentity == nil && m.currentIMEI1.isEmpty && m.currentIMEI2.isEmpty && m.firmware.isEmpty, "Old identity retained")
            try check(m.modemInformation == nil && m.applicationInventory == nil && m.accessState == nil && m.agentInstallationStatus == nil && m.screenLocalizationStatus == nil && m.ttlStatus == nil && m.vpnInspection == nil && m.displayInspection == nil, "Old section retained")
            try check(m.displaySavedLayout == nil && m.displayLayout == .defaultLayout && !m.displayDraftEdited && m.displayError.isEmpty && m.vpnError.isEmpty, "Old launcher editor retained")
            try check(m.sshAccounts.isEmpty && !m.sshAccountsLoaded && !m.sshListenerReady && !m.sshRecoveryPending && m.sshRecoveryKind == .none, "Old SSH controls retained")
            try check(!m.ttlOutboundEnabled && m.ttlOutboundValue == "64" && !m.ttlInboundIncrementEnabled && m.ttlInboundIncrementValue == "1", "Old TTL form retained")
            try check(m.packagePreview.isEmpty && m.packagePreviewName.isEmpty && m.systemRestoreConfirmation.isEmpty && m.preparationError.isEmpty && m.diagnosticADBMessage.isEmpty && !m.connectionsChecked && m.channelStatuses.isEmpty && m.sectionsUpdatedAt == nil && m.sectionRefreshErrors.isEmpty, "Stale metadata retained")
        }
        try test("Connection loss clears device data while preserving local launcher draft") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh)); m.acceptConnectionOverview(snapshot())
            m.moveDisplayMetric(.uptime, before: .cpu); let draft = m.displayLayout
            m.markConnectionUnavailable("connection lost")
            try check(!m.connected && !m.canManage && m.connectionLabel == "Нет подключения" && m.modemInformation == nil, "Lost connection still available")
            try check(m.displayLayout == draft && m.displayDraftEdited && m.displaySavedLayout == nil, "User draft lost on transient connection failure")
            try check(m.connectedIdentity == identity && m.connectedIMEI == imei, "Retry target binding lost")
        }
        try test("Unsupported legacy modes cannot replace a working SSH session") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh)); m.acceptConnectionOverview(snapshot())
            m.channelStatuses.append(ConnectionChannelStatus(mode: .web, state: .authenticationRequired, message: "fixture")); m.connectionsChecked = true
            m.setConnectionMode(.adb)
            try check(m.connectionMode == .automatic && m.connected && m.modemInformation != nil && m.connectedIdentity == identity && m.connectedIMEI == imei, "Mode change lost target or active state not cleared")
            try check(m.connectionsChecked && m.isStockWebAvailable, "Mode change discarded discovery")
            m.setConnectionMode(.web); try check(m.connectionMode == .automatic, "Web selectable as full connection")
            m.setConnectionMode(.agent); try check(m.connectionMode == .automatic, "Agent selectable as full connection")
        }
        try test("Persisted legacy Web agent and ADB modes migrate to SSH policy") {
            for mode in [ConnectionMode.web, .agent, .ssh, .adb] {
                let m = try model(); try secureDirectory(m.storage)
                try saveJSON(mode, m.storage.appendingPathComponent("connection-mode.json"))
                let reopened = AppModel()
                try check(reopened.connectionMode == (mode == .ssh ? .ssh : .automatic), "Legacy mode migration incorrect")
                try check(!reopened.connected && reopened.activeChannel == nil, "Relaunch fabricated connection")
            }
        }
        try test("Connection monitor rejects a result spanning an entire foreground operation") {
            let m = try model(); let chosen = selection(.ssh)
            m.acceptChannelSelection(chosen)
            let session = chosen.session!, generation = m.connectionActivityGeneration
            try check(m.canAcceptConnectionCheck(session, generation: generation), "Current idle check incorrectly rejected")
            m.busy = true
            try check(!m.canAcceptConnectionCheck(session, generation: generation), "Check accepted during foreground operation")
            m.busy = false
            try check(m.connected && m.channelSession === session && m.connectionActivityGeneration != generation, "Operation activity not tracked independently of session")
            try check(!m.canAcceptConnectionCheck(session, generation: generation), "Old result accepted after busy returned to false")
            try check(m.canAcceptConnectionCheck(session, generation: m.connectionActivityGeneration), "Fresh result rejected after operation")
        }
        try test("Connection monitor rejects replaced session and explicit disconnect") {
            let m = try model(); let first = selection(.ssh), replacement = selection(.ssh)
            m.acceptChannelSelection(first); let generation = m.connectionActivityGeneration
            m.acceptChannelSelection(replacement)
            try check(!m.canAcceptConnectionCheck(first.session!, generation: generation), "Same-device replacement accepted result from old session")
            try check(m.canAcceptConnectionCheck(replacement.session!, generation: m.connectionActivityGeneration), "Replacement session rejected")
            m.markConnectionUnavailable("unplugged")
            try check(!m.canAcceptConnectionCheck(replacement.session!, generation: m.connectionActivityGeneration), "Late check can resurrect lost connection")
        }
        try test("Verified active session repairs transient discovery status without switching channels") {
            let m = try model(); let chosen = selection(.ssh)
            m.acceptChannelSelection(chosen)
            m.mergeChannelStatuses([
                ConnectionChannelStatus(mode: .ssh, state: .unavailable, message: "transient discovery timeout"),
                ConnectionChannelStatus(mode: .web, state: .authenticationRequired, message: "Web password required")
            ])
            try check(m.channelStatuses.first(where: { $0.mode == .ssh })?.state == .unavailable, "Fixture not applied")
            var fresh = summary; fresh.fields["model"] = "ZTE MU5250"
            m.acceptChannelSummary(fresh)
            let status = m.channelStatuses.first(where: { $0.mode == .ssh })
            try check(status?.state == .available && status?.summary == fresh, "Verified connection did not replace stale discovery failure")
            try check(m.connected && m.channelSession === chosen.session && m.activeChannel == .ssh && m.canManage, "Status reconciliation switched or lost channel")
            try check(m.channelStatuses.first(where: { $0.mode == .web })?.state == .authenticationRequired, "Unrelated discovery overwritten")
            m.markConnectionUnavailable("unplugged"); m.acceptChannelSummary(fresh)
            try check(!m.connected && m.activeChannel == nil && !m.canManage, "Summary alone created connection after loss")
        }
        try test("Application tabs use individual modem state and do not invent absence on errors") {
            let m = try model()
            try check(ApplicationSection.allCases.map(\.rawValue) == ["Установлено", "Каталог", "Terminal"], "Applications tabs are not distinct")
            try check(!m.applicationsFullyChecked && m.installedApplicationCount == 0, "Unknown applications treated as fully checked")
            var inventory = snapshot().applications!
            inventory.ssclashInstalled = false; inventory.ssclashRunning = false
            inventory.managedAppsChecked = true
            let bundleID = String(repeating: "b", count: 64)
            inventory.diagnosticTools = .init(active: bundleID, previous: nil, canRollback: true, running: false, freeKiB: 100000, selected: ["htop"])
            inventory.experimentalOpkg = .init(installed: false, packages: [], freeKiB: 100000, canRollback: false, generation: nil, previous: nil, running: false)
            m.acceptApplicationInventory(inventory)
            try check(m.applicationsFullyChecked && m.installedApplicationCount == 1, "Individual htop installation appeared as whole set")
            try check(m.diagnosticToolsStatus?.isInstalled("htop") == true && m.diagnosticToolsStatus?.isInstalled("mtr") == false, "Wrong per-card installed state")
            inventory.ssclashUnmanaged = true; m.acceptApplicationInventory(inventory)
            try check(!m.applicationsFullyChecked && m.installedApplicationCount == 1, "Partial SSClash folder was counted as installed")
            inventory.ssclashUnmanaged = false
            inventory.diagnosticTools = nil; inventory.managedAppErrors["diagnostics"] = "fixture inspection failed"
            m.acceptApplicationInventory(inventory)
            try check(!m.applicationsFullyChecked && m.diagnosticToolsStatus == nil && m.diagnosticToolsError.contains("inspection failed"), "Failed inventory kept stale installation or claimed absence")
            m.acceptChannelSelection(selection(.adb, requested: .adb))
            m.installDiagnosticTool("htop"); m.installExperimentalOpkg(); m.refreshExperimentalOpkg()
            try check(m.operationTask == nil && !m.busy && !m.canUseOpkgConsole, "ADB enabled application mutation or opkg console")
        }
        try test("opkg console refuses shell input and forgets device state on disconnect") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh))
            m.experimentalOpkgStatus = .init(installed: true, packages: [.init(name: "nano", version: "7.2")], freeKiB: 100000, canRollback: true,
                                            generation: "g-11111111-2222-3333-4444-555555555555", previous: nil, running: false)
            try check(m.canUseOpkgConsole, "Verified SSH did not enable console")
            m.opkgCommand = "opkg install nano; reboot"; m.runOpkgCommand()
            try check(m.operationTask == nil && !m.busy && m.opkgTranscript.contains("Ошибка"), "Shell metacharacters reached transport")
            m.opkgHistory = ["opkg list-installed"]
            m.markConnectionUnavailable("fixture disconnected")
            try check(m.experimentalOpkgStatus == nil && m.opkgTranscript.isEmpty && m.opkgHistory.isEmpty && !m.canUseOpkgConsole, "Disconnected console retained wrong-device state")
        }
        try test("Diagnostic tools require prepared SSH state and clear after disconnect") {
            let m = try model(), bundleID = String(repeating: "c", count: 64)
            let state = DiagnosticToolsStatus(active: nil, previous: nil, canRollback: false, running: false, freeKiB: 100000)
            m.diagnosticToolsStatus = state
            m.diagnosticToolsPlan = DiagnosticToolsPlan(identity: identity, bootID: boot, before: state, bundleID: bundleID)
            try check(!m.canInstallDiagnosticTools, "Disconnected diagnostic install allowed")
            m.acceptChannelSelection(selection(.ssh))
            try check(m.canInstallDiagnosticTools, "Verified plan/SSH cannot install")
            m.busy = true; try check(!m.canInstallDiagnosticTools, "Busy install allowed"); m.busy = false
            m.markConnectionUnavailable("fixture unplugged")
            try check(m.diagnosticToolsStatus == nil && m.diagnosticToolsPlan == nil && !m.canInstallDiagnosticTools, "Stale diagnostic plan survived disconnect")
            m.connectionMode = .adb; m.acceptChannelSelection(selection(.adb))
            m.diagnosticToolsStatus = DiagnosticToolsStatus(active: bundleID, previous: nil, canRollback: true, running: false, freeKiB: 100000)
            m.prepareDiagnosticTools(); m.refreshDiagnosticTools(); m.removeDiagnosticTools(); m.rollbackDiagnosticTools()
            try check(m.operationTask == nil && !m.busy, "ADB diagnostic app management contacted a transport")
        }
        try test("Open manual terminal blocks managed writes and clears sensitive drafts on target change") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh)); m.acceptConnectionOverview(snapshot())
            m.terminalActive = true
            m.opkgCommand = "private command draft"
            m.opkgFeedsDraft = "src/gz local https://example.invalid/packages"
            m.terminalError = "fixture"
            try check(!m.canManage && !m.canPrepareModem && !m.canApply && !m.canReadModem && !m.canUseSystemBackupConnection && !m.canExecuteSystemRestore, "Terminal allowed conflicting managed mutations")
            m.installVPN(); m.installDisplay(); m.installExperimentalOpkg(); m.saveOpkgFeeds(); m.readIMEI()
            try check(m.operationTask == nil && !m.busy, "Managed operation escaped terminal guard")
            m.closeTerminal()
            try check(!m.terminalActive && m.canManage, "Closing terminal did not restore controls")
            m.markConnectionUnavailable("fixture disconnect")
            try check(!m.terminalSession.active && m.opkgCommand.isEmpty && m.opkgFeeds == nil && m.opkgFeedsDraft.isEmpty && m.terminalError.isEmpty, "Disconnect retained terminal/device drafts")
        }
        try test("SIM type remains unknown until a successful card result") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh))
            try check(m.canReadEsim && !m.canWriteEsim && !m.hasOrdinarySIM && m.esimCardStatus.contains("ещё не проверен"), "Unprobed SIM was classified or writable")
            m.esimError = "fixture transport error"
            try check(!m.hasOrdinarySIM && m.esimCardStatus.contains("не удалось"), "Transport error became an ordinary SIM")
        }
        try test("Ordinary SIM clears profile access and is tied to the selected SSH target") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh))
            m.esimCard = try JSONDecoder().decode(EsimCardCheck.self, from: Data(#"{"kind":"ordinary_sim","management":"unavailable","reason":"isdr_not_found","cleanup_confirmed":true}"#.utf8))
            m.esimAuthorization = m.esimTargetKey
            try check(m.hasOrdinarySIM && m.canReadEsim && !m.canWriteEsim && m.esimCardStatus.contains("не предоставляет eUICC"), "Ordinary SIM still allows profile writes")
            m.port = "2200"
            try check(!m.hasOrdinarySIM && !m.canWriteEsim && m.esimCardStatus.contains("ещё не проверен"), "Ordinary card result survived target change")
            m.clearEsim()
            try check(m.esimCard == nil && m.esimSnapshot == nil && m.esimAuthorization == nil, "Card state survived clear")
        }
        try test("SIM writes require SSH write access and exclude active recovery, without depending on agent or IMEI") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh))
            m.esimSelectedTarget = .removable
            m.esimSnapshot = EsimSnapshot(ok: true, target: .removable, eid: String(repeating: "1", count: 32), profiles: [])
            m.esimAuthorization = m.esimTargetKey
            m.pendingOperation = true; m.setupPending = true
            try check(m.canWriteEsim, "Independent IMEI/setup state blocked eSIM with valid SSH")
            for guardName in ["adb", "restore", "access"] {
                m.adbTogglePending = guardName == "adb"; m.systemRestorePending = guardName == "restore"; m.accessReady = guardName != "access"
                try check(m.canReadEsim && !m.canWriteEsim, "eSIM writes escaped " + guardName + " guard")
            }
        }
        try test("SIM read does not depend on firmware override or unrelated recovery flags") {
            let m = try model(); m.acceptChannelSelection(selection(.ssh))
            m.setFirmwareCheckSkipped(true); m.acceptChannelSelection(selection(.ssh))
            m.pendingOperation = true; m.setupPending = true; m.systemRestorePending = true
            try check(m.canReadEsim && !m.canWriteEsim, "Card read inherited unrelated write restrictions")
            m.busy = true; try check(!m.canReadEsim, "Card read escaped active operation serialization"); m.busy = false
            m.terminalActive = true; try check(!m.canReadEsim, "Card read escaped an active manual terminal")
        }
        print("ConnectionAppModelTests \(count) passed, \(failed) failed"); if failed > 0 { exit(1) }
    }
}
