import AppKit
import SwiftUI

/// Renders the production desktop views with synthetic data and no real
/// transport. The wrapper script redirects all model storage into a temporary tree.
@main struct ManagerUIPreview {
    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 2 else { fatalError("Expected output directory") }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)
        app.finishLaunching()
        let size = NSSize(width: 1280, height: 900)
        var paths: [String] = []

        for language in ["ru", "en"] {
            // Isolate retained SwiftUI views such as Terminal from the next language's session.
            let model = AppModel()
            // Only selected read-only previews get an in-memory session. Terminal stays disconnected.
            model.host = "192.0.2.1"
            model.keyPath = "/preview/SSH/id_ed25519"
            model.knownHostsPath = "/preview/SSH/known_hosts"
            model.connectionsChecked = true // Suppress the preparation screen's passive discovery.
            model.channelStatuses = ConnectionMode.discoveryOrder.map {
                ConnectionChannelStatus(mode: $0, state: .notChecked, message: "")
            }
            precondition(!model.connected && !model.canManage)
            precondition(PreparationSection.allCases.map(\.rawValue) == ["Настройка подключения", "Диагностика", "Установка агента", "Русификация"])
            precondition(ModemSection.allCases.map(\.rawValue) == ["Об устройстве", "Память", "Возможности"])
            precondition(AdministrationSection.allCases.last == .activity)
            model.loadEsimPreview(force: true)
            // The eSIM fixture sets Russian by default. Apply the requested language after loading it.
            UserDefaults.standard.setVolatileDomain([L10n.preferenceKey: language], forName: UserDefaults.argumentDomain)
            precondition(L10n.language == language)
            var previewSnapshot = model.esimSnapshot
            if language == "en" {
                precondition(previewSnapshot?.profiles.count == 2)
                previewSnapshot?.profiles[0].nickname = "Primary"
                previewSnapshot?.profiles[0].name = "Work"
                previewSnapshot?.profiles[1].nickname = "Travel"
                previewSnapshot?.profiles[1].name = "Europe"
            }
            func targetFixture(_ target: EsimTarget, selected: Bool, operations: [String]) throws -> EsimDiscoveredTarget {
                var snapshot = previewSnapshot!
                snapshot.target = target
                snapshot.eid = String(repeating: target == .removable ? "1" : "2", count: 32)
                let fields: [String: Any] = ["target": target.rawValue,
                    "card": ["kind": "euicc_confirmed", "management": "available", "reason": "eid_and_profiles_read", "cleanup_confirmed": true],
                    "snapshot": try JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)),
                    "network_selected": selected, "operations": operations]
                let value = try JSONDecoder().decode(EsimDiscoveredTarget.self, from: JSONSerialization.data(withJSONObject: fields))
                try value.validate()
                return value
            }
            let physicalReadOnly = try targetFixture(.removable, selected: false, operations: ["list"])
            let internalSelected = try targetFixture(.internalCard, selected: true, operations: ["list", "download", "delete", "rename", "enable"])
            let physicalSIM = try JSONDecoder().decode(EsimDiscoveredTarget.self, from: Data(#"{"target":"removable-euicc-slot1","card":{"kind":"ordinary_sim","management":"unavailable","reason":"isdr_not_found","cleanup_confirmed":true},"network_selected":true,"operations":[]}"#.utf8))
            try physicalSIM.validate()
            let internalInactive = try targetFixture(.internalCard, selected: false, operations: ["list", "download", "delete", "rename"])
            let mixed = [physicalSIM, internalInactive]
            precondition(EsimValidation.automaticTarget(mixed, complete: true)?.target == .internalCard)
            let twoCards = [physicalReadOnly, internalSelected]
            precondition(EsimValidation.automaticTarget(twoCards, complete: true) == nil)
            model.agentInstallationStatus = AgentInstallationStatus(hash: BundledAgent.sha256, running: true, startupReady: true)
            model.adbControlStatus = ADBControlStatus(enabled: true, supportsChange: true, descriptorsReady: true)
            let previousAgentHash = "076824a90eec46702744ae0f383872841d3c4704216ae32de4725f906f86a550"
            precondition(BundledAgent.supportedUpgradeHashes.contains(previousAgentHash) && previousAgentHash != BundledAgent.sha256)
            model.applicationInventory = .init(storage: [], memoryTotalKiB: 1048576,
                memoryAvailableKiB: 512000, installedPackages: [], opkgWritable: false,
                ssclashInstalled: false, ssclashRunning: false, architecture: "aarch64", release: "23.05.4",
                applicationStorage: .init(totalKiB: 2097152, availableKiB: 1700000, managedUsedKiB: 68400), managedAppsChecked: true)
            model.diagnosticToolsStatus = .init(active: nil, previous: nil, canRollback: false,
                running: false, freeKiB: 1700000, selected: [])
            model.experimentalOpkgStatus = .init(installed: false, packages: [], freeKiB: 1700000,
                canRollback: false, generation: nil, previous: nil, running: false)
            let catalog = VerifiedCatalogStore(cacheURL: model.storage.appendingPathComponent("catalog-preview.json"))
            precondition(catalog.entries.map(\.id) == ["htop", "opkg"])
            var vpn = VPNStatus()
            vpn.version = "1.8.1"; vpn.installed = true; vpn.coreAvailable = true; vpn.configured = true
            vpn.enabled = true; vpn.coreRunning = true; vpn.networkOk = true
            vpn.ssid = "ZTE-VPN"; vpn.desiredSsid = "ZTE-VPN"; vpn.settingsSupported = true
            let subscriptionID = "33333333-3333-3333-3333-333333333333"
            vpn.profiles = [
                .init(id: "11111111-1111-1111-1111-111111111111", name: "Amnezia · Helsinki", transport: "", warnings: [], active: true, protocolName: "amneziawg", subscriptionId: subscriptionID, updateAvailable: true),
                .init(id: "22222222-2222-2222-2222-222222222222", name: "Home · WireGuard", transport: "", warnings: [], active: false, protocolName: "wireguard"),
                .init(id: "44444444-4444-4444-4444-444444444444", name: "Europe · VLESS", transport: "tcp", warnings: [], active: false, protocolName: "vless", subscriptionId: subscriptionID),
                .init(id: "55555555-5555-5555-5555-555555555555", name: "Travel · Hysteria2", transport: "", warnings: ["VPN_INSECURE_TLS"], active: false, protocolName: "hysteria2", removedFromSubscription: true)
            ]
            vpn.activeProfile = vpn.profiles[0].id
            vpn.subscriptions = [.init(id: subscriptionID, name: "Demo subscription", host: "example.test", updatedAt: 1791900000, profileCount: 3)]
            vpn.lastImport = .init(added: 3, updated: 1, removed: 0, duplicates: 2, retainedActive: 1, skipped: [.init(index: 5, code: "VPN_SUBSCRIPTION_FILE_REFERENCE")])
            model.vpnInspection = .init(status: vpn, missingCapabilities: [], ssclashInstalled: false, helperReady: true, cable: .main, usesCableController: true)
            let screens: [(String, AnyView)] = [
                ("preparation", AnyView(ContentView(model: model, verifiedCatalog: catalog))),
                ("setup-start", AnyView(ContentView(model: model, verifiedCatalog: catalog))),
                ("setup-options", AnyView(ContentView(model: model, verifiedCatalog: catalog))),
                ("setup-custom", AnyView(ContentView(model: model, verifiedCatalog: catalog))),
                ("setup-reset", AnyView(ContentView(model: model, verifiedCatalog: catalog))),
                ("setup-review", AnyView(ContentView(model: model, verifiedCatalog: catalog))),
                ("setup-result", AnyView(ContentView(model: model, verifiedCatalog: catalog))),
                ("setup-connected", AnyView(ContentView(model: model, verifiedCatalog: catalog))),
                ("connection-methods", AnyView(ContentView(model: model, verifiedCatalog: catalog, connectionMethodsExpanded: true, advancedSetup: true))),
                ("connection-methods-detail", AnyView(ZStack { StudioStyle.canvas; VStack(alignment: .leading, spacing: 18) { Text(L10n.text("Доступные способы подключения")).font(.title2); StudioCard { ContentView(model: model, verifiedCatalog: catalog).connectionMethodsContents }; Spacer() }.padding(36) })),
                ("diagnostics", AnyView(ContentView(model: model, verifiedCatalog: catalog, preparationSection: .diagnostics))),
                ("preparation-credentials", AnyView(ContentView(model: model, verifiedCatalog: catalog, preparationCredentialsExpanded: true, advancedSetup: true))),
                ("journal", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .administration, administrationSection: .activity))),
                ("administration", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .administration))),
                ("capabilities-results", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .modem, modemSection: .capabilities))),
                ("capabilities", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .modem, modemSection: .capabilities))),
                ("modem", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .modem))),
                ("agent-esim", AnyView(ContentView(model: model, verifiedCatalog: catalog, preparationSection: .agent))),
                ("agent-update", AnyView(ContentView(model: model, verifiedCatalog: catalog, preparationSection: .agent))),
                ("esim", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .esim))),
                ("esim-ordinary", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .esim))),
                ("esim-mixed", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .esim))),
                ("ttl", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .ttl))),
                ("esim-two-cards", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .esim))),
                ("esim-internal-selected", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .esim))),
                ("launcher-esim", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .display, launcherSection: .esim))),
                ("esim-progress", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .esim))),
                ("vpn", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .vpn))),
                ("vpn-detail", AnyView(ZStack { StudioStyle.canvas; ContentView(model: model, verifiedCatalog: catalog).vpnPage.padding(36).frame(maxHeight: .infinity, alignment: .top) })),
                ("catalog", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .applications, applicationSection: .available))),
                ("terminal", AnyView(ContentView(model: model, verifiedCatalog: catalog, page: .applications, applicationSection: .opkg))),
                ("about", AnyView(ZStack {
                    StudioStyle.canvas
                    ContentView(model: model, verifiedCatalog: catalog).aboutSheet
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioStyle.line))
                }))
            ]
            let filter = ProcessInfo.processInfo.environment["ZTE_UI_PREVIEW_FILTER"]
            for (screen, rootView) in screens where filter == nil || screen.hasPrefix(filter!) {
                model.busy = screen == "esim-progress"
                model.esimOperationActive = model.busy
                let previewSSH = ["capabilities-results", "esim-mixed", "vpn", "ttl", "setup-connected", "setup-result"].contains(screen)
                if previewSSH {
                    let plan = try ResearchSpecification.load(model.resources).forCapabilities()
                    let rows = plan.features.enumerated().map { index, feature in
                        ResearchFeatureResult(id: feature.id, title: feature.title,
                            state: ["prerequisites_met", "unknown", "blocked"][index % 3],
                            evidence: [], limitations: feature.limitations)
                    }
                    let proof = SSHReadProof(uid: "0", system: "Linux", architecture: "aarch64")
                    let shell = DiagnosticSession(reason: "preview", proof: proof, readIdentity: { fatalError("Unexpected identity request") },
                                                  execute: { _, _ in fatalError("Unexpected preview operation") })
                    model.channelSession = ReadOnlyChannelSession(mode: .ssh, summary: ConnectionDeviceSummary(),
                        diagnosticSession: shell, sshEndpoint: ConnectionRouter.sshEndpoint(model.connection),
                        readSummary: { fatalError("Unexpected summary request") })
                    model.capabilities = ModemCapabilities(checkedAt: Date(), profile: nil,
                        bindingComplete: true, partial: false, features: rows)
                    model.connected = true
                    model.activeChannel = .ssh
                    model.accessReady = true
                    precondition(model.canCheckCapabilities)
                }
                let twoCardScreen = screen == "esim-two-cards" || screen == "esim-internal-selected"
                model.esimTargets = twoCardScreen ? twoCards : []
                model.esimDiscoveryComplete = twoCardScreen
                model.esimSelectedTarget = screen == "esim-two-cards" ? nil : screen == "esim-internal-selected" ? .internalCard : .removable
                model.esimAllowedOperations = screen == "esim-internal-selected" ? internalSelected.operations : []
                model.esimNetworkSelected = screen == "esim-internal-selected" ? true : nil
                model.esimSnapshot = screen == "esim-ordinary" || screen == "esim-two-cards" ? nil : screen == "esim-internal-selected" ? internalSelected.snapshot : previewSnapshot
                model.esimCard = screen == "esim-ordinary" ? try JSONDecoder().decode(EsimCardCheck.self, from: Data(#"{"kind":"ordinary_sim","management":"unavailable","reason":"isdr_not_found","cleanup_confirmed":true}"#.utf8)) : screen == "esim-internal-selected" ? internalSelected.card : nil
                model.esimAuthorization = screen == "esim-ordinary" || screen == "esim-internal-selected" ? model.esimTargetKey : nil
                model.esimPreview = screen != "esim-mixed"
                if screen == "esim-mixed" {
                    model.esimTargets = mixed
                    model.esimDiscoveryComplete = true
                    model.esimSelectedTarget = internalInactive.target
                    model.esimAllowedOperations = internalInactive.operations
                    model.esimNetworkSelected = internalInactive.networkSelected
                    model.esimSnapshot = internalInactive.snapshot
                    model.esimCard = internalInactive.card
                    model.esimAuthorization = model.esimTargetKey
                    precondition(!model.canPerformEsim("enable"))
                }
                if screen == "ttl" {
                    model.ttlStatus = TTLStatus(state: .configured, configuration: TTLConfiguration(outbound: 64, inboundIncrement: 1), capability: .supported, persistence: .boot)
                    model.ttlOutboundEnabled = true
                    model.ttlInboundIncrementEnabled = true
                }
                model.displayPages = ModemLauncherPages(pages: [.esim, .info])
                model.displaySavedPages = .defaultPages
                model.displayPagesDraftEdited = true
                model.progress = 0
                model.status = model.busy ? "eSIM · download · +15.0 s · host_http_waiting id=1 duration_ms=5000" : ""
                if model.connected { model.status = L10n.text("Подключено по SSH", "Connected via SSH") }
                if screen == "capabilities-results" { model.status = L10n.text("Возможности модема проверены.", "Modem capability check complete.") }
                model.esimMessage = model.busy ? L10n.text("Ожидаю HTTPS-ответ оператора…", "Waiting for an HTTPS response from the operator…") : L10n.text("Демонстрационные данные. Подключение и операции с картой отключены.", "Demo data. Connection and card operations are disabled.")
                model.agentInstallationStatus = AgentInstallationStatus(hash: screen == "agent-update" ? previousAgentHash : BundledAgent.sha256, running: true, startupReady: true)
                if screen.hasPrefix("agent-") {
                    model.agentInstallationStatus?.web = AgentWebStatus(url: "http://192.0.2.1:8080/",
                        loopback: .init(code: "200", isHTML: true), lan: .init(code: "200", isHTML: true),
                        computer: .init(code: screen == "agent-esim" ? "refused" : "200", isHTML: screen != "agent-esim"))
                }
                let size = screen == "vpn-detail" ? NSSize(width: 1280, height: 2000) : size
                model.setup = SetupPlan()
                if screen.hasPrefix("setup-") {
                    model.host = "192.168.0.1"
                    if ["setup-options", "setup-custom", "setup-review", "setup-reset", "setup-result"].contains(screen) {
                        model.setupHost = model.connection.host
                        if !previewSSH { model.status = L10n.text("Модем найден.", "Modem found.") }
                        model.setup.begin(.newModem)
                    }
                    if screen == "setup-custom" { model.setup.select([.vpn]) }
                    if screen == "setup-reset" {
                        model.channelStatuses = [.init(mode: .adb, state: .available, message: "USB")]
                        model.setupUSBDevice = ConnectionDeviceSummary(identity: Identity(cid: String(repeating: "a", count: 32), firmwareHash: "absent"),
                            bootID: "12345678-1234-1234-1234-123456789abc")
                        model.setup.review()
                        model.setup.confirmCleanup(true)
                        model.agentPassword = "synthetic"
                    }
                    if screen == "setup-review" {
                        model.setup.review()
                        model.webPassword = "synthetic"
                        model.agentPassword = "synthetic"
                    }
                    if screen == "setup-result" {
                        model.setup.review()
                        model.setup.start()
                        model.setupSession = model.channelSession
                        for task in model.setup.tasks { model.setup.confirm(task) }
                    }
                }
                let currentView = rootView
                let host = NSHostingView(rootView: currentView.frame(width: size.width, height: size.height))
                host.frame = NSRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                window.setFrameOrigin(NSPoint(x: 40, y: 40))
                window.orderFront(nil)
                let until = Date().addingTimeInterval(screen == "terminal" ? 2.0 : 0.6)
                while Date() < until {
                    RunLoop.current.run(mode: .default, before: min(until, Date().addingTimeInterval(0.04)))
                }
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fatalError("Cannot allocate preview bitmap") }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Cannot encode PNG") }
                let name = "macos-\(screen)-\(language).png"
                precondition(L10n.language == language)
                if language == "en" {
                    let russian = output.appendingPathComponent("macos-\(screen)-ru.png")
                    let other = try Data(contentsOf: russian)
                    precondition(png != other, "Identical language previews for \(screen)")
                }
                try png.write(to: output.appendingPathComponent(name))
                paths.append(name)
                window.orderOut(nil)
                window.close()
                if screen.hasPrefix("setup-") {
                    model.host = "192.0.2.1"
                    model.clearPreparationCredentials()
                    model.setup = SetupPlan()
                }
                if previewSSH {
                    model.connected = false
                    model.accessReady = false
                    model.activeChannel = nil
                    model.channelSession = nil
                    model.capabilities = nil
                }
                precondition(!model.connected && model.operationTask == nil && !model.terminalActive)
                print("Rendered \(name): \(bitmap.pixelsWide)x\(bitmap.pixelsHigh)")
            }
        }
        let metadata: [String: Any] = ["source": "production SwiftUI views", "data": "synthetic fixture", "network": "none, synthetic SSH session for capability, VPN, SIM and TTL views", "pixelSize": [1280, 900], "fullVPNPanelPixelSize": [1280, 2000], "screens": paths]
        try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("macos-preview-manifest.json"))
        print("PASS: \(paths.count) production SwiftUI screens rendered without modem operations")
    }
}
