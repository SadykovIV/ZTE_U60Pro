import Foundation
import AppKit

@MainActor extension AppModel {
    var sshSelectionContext: SSHSelectionContext {
        SSHSelectionContext(identity: connectedIdentity ?? modemInformation?.identity,
                            imei: connectedIMEI ?? channelSummary?.primaryIMEI, session: channelSession)
    }
    var permitsSSHOperations: Bool {
        (connectionMode == .automatic || connectionMode == .ssh) && (activeChannel == nil || activeChannel == .ssh)
    }
    var nonRootSession: Bool {
        guard let uid = channelSession?.diagnosticSession?.readProof.uid else { return false }
        return uid != "0"
    }
    var connectionLabel: String {
        guard connected else { return "Нет подключения" }
        if activeChannel == .ssh { return nonRootSession ? L10n.text("SSH · без root", "SSH · non-root") : "Подключено · SSH" }
        return "Нет подключения"
    }
    var connectionCapabilityText: String {
        if nonRootSession {
            return L10n.text("SSH без прав root. Можно читать доступные сведения и проверить возможности модема.",
                             "SSH without root privileges. Read available information and check modem capabilities.")
        }
        return connected ? "SSH: сведения, диагностика и управление. Совместимость каждой операции проверяется отдельно."
            : "Все операции с модемом выполняются через SSH. ADB используется для первоначальной подготовки SSH."
    }
    var isStockWebAvailable: Bool {
        channelStatuses.contains { $0.mode == .web && ($0.state == .available || $0.state == .authenticationRequired) }
    }
    var hasSSHForPreparation: Bool {
        (connected && activeChannel == .ssh && accessReady) || channelStatuses.contains { $0.mode == .ssh && $0.state == .available }
    }
    var webBootstrapRequested: Bool {
        !host.isEmpty && !webPassword.isEmpty && !channelStatuses.contains { $0.mode == .web && [.invalidPassword, .rateLimited, .identityMismatch, .trustRejected].contains($0.state) }
    }
    var canPrepareModem: Bool {
        !busy && !terminalActive && !pendingOperation && !systemRestorePending && !diagnosticADBPending && !adbTogglePending && (webBootstrapRequested || isStockWebAvailable || setupPending || hasSSHForPreparation || channelStatuses.contains { $0.mode == .adb && $0.state == .available })
    }
    var canCancelComponentCleanup: Bool {
        componentCleanupPending && componentCleanupCanCancel && !busy && !terminalActive && !pendingOperation && !systemRestorePending && !diagnosticADBPending && !adbTogglePending
    }
    var canEnableDiagnosticADB: Bool {
        !busy && !terminalActive && !pendingOperation && !systemRestorePending && !setupPending && !adbTogglePending && !hasSSHForPreparation && (isStockWebAvailable || diagnosticADBPending || (!host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !webPassword.isEmpty))
    }
    var preparationUnavailableReason: String? {
        if canPrepareModem { return nil }
        if terminalActive { return L10n.text("Закройте терминал, чтобы начать подготовку.", "Close the terminal before preparing the modem.") }
        if busy { return L10n.text("Дождитесь завершения операции.", "Wait for the current operation to finish.") }
        if pendingOperation || systemRestorePending || adbTogglePending || diagnosticADBPending {
            return L10n.text("Сначала завершите прерванную операцию.", "Finish the interrupted operation first.")
        }
        if channelStatuses.first(where: { $0.mode == .web })?.state == .invalidPassword { return "Неверный пароль штатного Web. Исправьте параметры первоначальной подготовки." }
        if channelStatuses.first(where: { $0.mode == .web })?.state == .rateLimited { return "Штатный Web временно заблокировал вход. Дождитесь окончания блокировки." }
        return "Для подготовки SSH нужен работающий root USB ADB или параметры поддерживаемого включения ADB через штатный Web."
    }
    var canChangeADB: Bool {
        guard !busy, !terminalActive, !pendingOperation, !systemRestorePending, !setupPending else { return false }
        if connected && activeChannel == .ssh { return !nonRootSession && adbControlStatus?.enabled != nil && adbControlStatus?.supportsChange == true && !diagnosticADBPending && !adbTogglePending }
        return canEnableDiagnosticADB
    }
    var canDisableADB: Bool {
        connected && !nonRootSession && activeChannel == .ssh && !busy && !terminalActive && !pendingOperation &&
            !systemRestorePending && !setupPending && !diagnosticADBPending && !adbTogglePending
    }
    func openModemBrowser(port: Int?) {
        do {
            let partsHost = host.split(separator: ".", omittingEmptySubsequences: false)
            try require(partsHost.count == 4 && partsHost.allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } && (Int($0) ?? 256) <= 255 }, "Введите IPv4-адрес модема")
            var parts = URLComponents(); parts.scheme = "http"; parts.host = host; parts.port = port; parts.path = "/"
            guard let url = parts.url else { throw IMEIError.message("Некорректный адрес модема") }
            NSWorkspace.shared.open(url)
        } catch { append(error.localizedDescription) }
    }
    func refreshADBState() {
        guard canReadModem else { return }
        let config = connection, root = storage, assets = resources, target = sshSelectionContext
        busy = true; diagnosticADBMessage = ""; adbControlStatus = nil
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                adbControlStatus = try await Task.detached(priority: .userInitiated) {
                    let engine = try ModemEngine(root: root, resources: assets, connection: config)
                    return try engine.locked { try target.verify(engine); return try ADBControlManager(engine: engine).status() }
                }.value
            } catch { adbControlStatus = nil; diagnosticADBMessage = ActivityJournal.redact(error.localizedDescription); append("Состояние ADB: " + diagnosticADBMessage) }
            busy = false; operationTask = nil; refreshBackups(); refreshActivity()
        }
    }
    func setADBEnabled(_ enabled: Bool) {
        guard enabled ? canChangeADB : canDisableADB else { return }
        guard connected && activeChannel == .ssh else { if enabled { enableDiagnosticADB() }; return }
        let config = connection, root = storage, assets = resources, target = sshSelectionContext
        busy = true; diagnosticADBMessage = ""
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                adbControlStatus = try await Task.detached(priority: .userInitiated) { [weak self] in
                    let engine = try ModemEngine(root: root, resources: assets, connection: config) { [weak self] text, progress in
                        Task { @MainActor [weak self] in self?.append(text, progress: progress) }
                    }
                    return try engine.locked { try target.verify(engine); return try ADBControlManager(engine: engine).setEnabled(enabled) }
                }.value
                append(enabled ? "USB ADB включён и проверен через SSH." : "USB ADB выключен и проверен через SSH.", progress: 1)
            } catch {
                adbControlStatus = nil; diagnosticADBMessage = ActivityJournal.redact(error.localizedDescription)
                append("Переключение ADB: " + diagnosticADBMessage)
            }
            busy = false; operationTask = nil; refreshBackups(); refreshActivity()
        }
    }

    func connectionPasswordChanged(_ mode: ConnectionMode) {
        // Password fields are disabled during operations. Editing a credential
        // invalidates only its own previous check, never the active SSH session.
        guard !busy, mode == .web || mode == .agent,
              let index = channelStatuses.firstIndex(where: { $0.mode == mode }) else { return }
        channelStatuses[index] = ConnectionChannelStatus(mode: mode, state: .notChecked,
            message: "Пароль изменён. Нажмите «Проверить подключения», чтобы проверить доступ.")
    }

    func clearPreparationCredentials() {
        webPassword = ""; agentPassword = ""; backupSuffix = ""
    }
    func editConnectionHost(_ value: String) {
        guard !busy, value != host else { return }
        host = value; clearPreparationCredentials(); invalidateChannelConnection()
    }
    func editConnectionPort(_ value: String) {
        guard !busy, value != port else { return }
        port = value; clearPreparationCredentials(); invalidateChannelConnection()
    }
    func editConnectionKeyPath(_ value: String) {
        guard !busy, value != keyPath else { return }
        keyPath = value; clearPreparationCredentials(); invalidateChannelConnection(clearIdentity: false)
    }
    func editConnectionKnownHostsPath(_ value: String) {
        guard !busy, value != knownHostsPath else { return }
        knownHostsPath = value; clearPreparationCredentials(); invalidateChannelConnection(clearIdentity: false)
    }
    var canRefreshModem: Bool {
        !busy && !terminalActive && permitsSSHOperations && !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !keyPath.isEmpty && !knownHostsPath.isEmpty
    }
    func setConnectionMode(_ mode: ConnectionMode) {
        guard !busy, mode != connectionMode, mode == .automatic || ConnectionMode.connectionPriority.contains(mode) else { return }
        connectionMode = mode
        // Discovery describes reachability, independently of the requested mode.
        let statuses = channelStatuses, checked = connectionsChecked
        invalidateChannelConnection(clearIdentity: false)
        channelStatuses = statuses; connectionsChecked = checked
        do { try secureDirectory(storage); try saveJSON(mode, storage.appendingPathComponent("connection-mode.json")) }
        catch { append("Не удалось сохранить способ подключения: " + error.localizedDescription) }
    }
    func clearConnectedData(preserveDisplayDraft: Bool = false) {
        closeTerminal(); terminalSession.clear(); terminalError = ""
        opkgFeeds = nil; opkgFeedsDraft = ""; opkgFeedsMessage = ""
        modemInformation = nil; applicationInventory = nil; accessState = nil; adbControlStatus = nil
        applicationsError = ""; experimentalOpkgStatus = nil; experimentalOpkgError = ""
        opkgTranscript = ""; opkgHistory = []; opkgCommand = ""
        diagnosticToolsStatus = nil; diagnosticToolsPlan = nil; diagnosticToolsError = ""
        agentInstallationStatus = nil; screenLocalizationStatus = nil; ttlStatus = nil
        ttlOutboundEnabled = false; ttlOutboundValue = "64"; ttlInboundIncrementEnabled = false; ttlInboundIncrementValue = "1"
        vpnInspection = nil; vpnError = ""; displayInspection = nil; displaySavedLayout = nil; displaySavedPages = nil; displayError = ""
        if !preserveDisplayDraft { clearDisplayLayout() }
        sshAccounts = []; sshListenerReady = false; sshRecoveryPending = false; sshRecoveryKind = .none; sshAccountsLoaded = false
        currentIMEI1 = ""; currentIMEI2 = ""; imeiRecordCount = nil; imeiReadNote = ""; firmware = ""
        clearEsim()
        packagePreview = ""; packagePreviewName = ""
        sectionRefreshErrors = [:]; sectionsUpdatedAt = nil
        systemRestorePlan = nil; systemRestoreConfirmation = ""
    }
    func markConnectionUnavailable(_ reason: String) {
        connectionMonitorTask?.cancel(); connectionMonitorTask = nil
        if let previous = activeChannel ?? channelStatuses.first(where: { $0.mode == .ssh })?.mode,
           channelStatuses.first(where: { $0.mode == previous })?.state.preventsDowngrade != true {
            mergeChannelStatuses([ConnectionChannelStatus(mode: previous, state: .unavailable, message: reason.isEmpty ? "Нет подключения" : reason)])
        }
        channelSession = nil; channelSummary = nil; activeChannel = nil
        connected = false; accessReady = false; connectionReason = reason
        clearConnectedData(preserveDisplayDraft: true)
    }
    func invalidateChannelConnection(clearIdentity: Bool = true) {
        guard !busy else { return }
        markConnectionUnavailable("")
        if setup.step == .review || setup.step == .components {
            setupHost = nil; setupUSBDevice = nil; setup.confirmCleanup(false)
        }
        channelStatuses = []; connectionsChecked = false; preparationError = ""; diagnosticADBMessage = ""
        clearDisplayLayout()
        customAgent = nil
        sshUsername = ""; sshPassword = ""; sshPasswordConfirmation = ""
        ssclashPassword = ""; ssclashPasswordConfirmation = ""
        imei1 = ""; imei2 = ""; imeiCheckResult = ""
        systemAllowLiveCapture = false
        if clearIdentity { connectedIdentity = nil; connectedReadCID = nil; connectedWebIdentity = nil; connectedIMEI = nil }
    }
    func mergeChannelStatuses(_ statuses: [ConnectionChannelStatus]) {
        var byMode = Dictionary(uniqueKeysWithValues: channelStatuses.map { ($0.mode, $0) })
        for status in statuses where status.state != .notChecked || byMode[status.mode] == nil { byMode[status.mode] = status }
        channelStatuses = ConnectionMode.discoveryOrder.compactMap { byMode[$0] }
    }
    func acceptDiscoveredStatuses(_ statuses: [ConnectionChannelStatus], authenticate: Bool) {
        let previous = Dictionary(uniqueKeysWithValues: channelStatuses.map { ($0.mode, $0) })
        channelStatuses = statuses.map { status in
            guard !authenticate, status.mode == .web || status.mode == .agent,
                  status.state == .authenticationRequired, let known = previous[status.mode] else { return status }
            let message: String
            switch known.state {
            case .available:
                message = "Сервис отвечает. Пароль был принят при последней ручной проверке; повторный вход не выполнялся."
            case .invalidPassword:
                message = "Сервис отвечает. При последней ручной проверке пароль был отклонён. Исправьте пароль и повторите проверку."
            case .rateLimited:
                message = "Сервис отвечает. При последней ручной проверке вход был временно заблокирован. Дождитесь окончания блокировки и повторите проверку."
            default: return status
            }
            // This proves reachability and retains the explicitly checked
            // credential result, without reusing an old device summary.
            return ConnectionChannelStatus(mode: status.mode, state: known.state, message: message)
        }
        connectionsChecked = true
    }
    func acceptChannelSelection(_ result: ChannelSelection) {
        mergeChannelStatuses(result.statuses)
        connectionReason = result.reason
        guard let session = result.session, let mode = result.actualMode,
              mode == .ssh, session.mode == mode, session.diagnosticSession != nil else {
            markConnectionUnavailable(result.reason)
            return
        }
        channelSession = session; activeChannel = mode; connected = true; accessReady = mode == .ssh
        acceptChannelSummary(session.summary)
    }
    func acceptChannelSummary(_ summary: ConnectionDeviceSummary) {
        channelSummary = summary
        if let identity = summary.identity { connectedIdentity = identity }
        if let cid = summary.observedCID { connectedReadCID = cid }
        if let web = summary.webIdentity { connectedWebIdentity = web }
        if let imei = summary.primaryIMEI {
            if currentIMEI1 != imei { currentIMEI2 = ""; imeiRecordCount = nil; imeiReadNote = "" }
            connectedIMEI = imei; currentIMEI1 = imei
        }
        if let version = summary.firmware { firmware = version }
        if connected, let activeChannel {
            mergeChannelStatuses([ConnectionChannelStatus(mode: activeChannel, state: .available,
                message: "Соединение и устройство проверены", summary: summary)])
        }
    }
    func acceptConnectionOverview(_ value: ConnectionOverviewSnapshot) {
        acceptChannelSummary(value.summary)
        if value.sections.contains(.information) {
            modemInformation = value.information
            if let info = value.information { firmware = info.firmware }
        }
        if value.sections.contains(.display) {
            if let display = value.display { receiveDisplayInspection(display) }
            else {
                displayInspection = nil; displaySavedLayout = nil; displaySavedPages = nil
                if !displayDraftEdited { displayLayout = .defaultLayout }
                if !displayPagesDraftEdited { displayPages = .defaultPages }
            }
            displayError = value.errors[.display] ?? ""
        }
        if value.sections.contains(.vpn) { vpnInspection = value.vpn?.preservingImportSummary(from: vpnInspection); vpnError = value.errors[.vpn] ?? "" }
        if value.sections.contains(.ttl) {
            ttlStatus = value.ttl
            if let ttl = value.ttl, ttl.state != .error && ttl.state != .unsupported {
                ttlOutboundEnabled = ttl.configuration.outbound != nil
                ttlOutboundValue = String(ttl.configuration.outbound ?? 64)
                ttlInboundIncrementEnabled = ttl.configuration.inboundIncrement != nil
                ttlInboundIncrementValue = String(ttl.configuration.inboundIncrement ?? 1)
            }
        }
        if value.sections.contains(.screen) { screenLocalizationStatus = value.screen }
        if value.sections.contains(.agent) { agentInstallationStatus = value.agent }
        if value.sections.contains(.applications) {
            if let inventory = value.applications { acceptApplicationInventory(inventory) }
            else {
                applicationInventory = nil; diagnosticToolsStatus = nil; diagnosticToolsPlan = nil; experimentalOpkgStatus = nil
                applicationsError = value.errors[.applications] ?? ""
                diagnosticToolsError = ""; experimentalOpkgError = ""
            }
        }
        if value.sections.contains(.access) {
            if let access = value.access { acceptAccess(access) }
            else {
                accessState = nil; sshAccounts = []; sshAccountsLoaded = false
                sshListenerReady = false; sshRecoveryPending = false; sshRecoveryKind = .none
            }
        }
        sectionsUpdatedAt = Date()
        for section in ConnectionOverviewSection.allCases where value.sections.contains(section) {
            sectionRefreshErrors[section] = value.errors[section]
            if let error = value.errors[section] { append(section.title + ": " + error) }
        }
    }

    func discoverConnections() {
        discoverConnections(authenticate: true)
    }
    func discoverConnectionsPassively() {
        discoverConnections(authenticate: false)
    }
    private func discoverConnections(authenticate: Bool) {
        guard !esimPreview else { return }
        guard !busy, !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        refreshBackups(); refreshSystemBackups()
        let config = connection, root = storage, assets = resources
        let expected = connectedIdentity, expectedWeb = connectedWebIdentity, expectedIMEI = connectedIMEI, expectedCID = connectedReadCID

        let selected = channelSession
        busy = true; progress = 0; preparationError = ""
        append("Проверяю доступность SSH и USB ADB…")
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let statuses = try await Task.detached(priority: .userInitiated) {
                    let engine = try ModemEngine(root: root, resources: assets, connection: config) { _, _ in }
                    return try engine.locked {
                        let statuses = try ConnectionRouter(engine: engine, expectedIdentity: expected, expectedWebIdentity: expectedWeb,
                            expectedIMEI: expectedIMEI, expectedCID: expectedCID).discover(modes: [.ssh, .adb])
                        return statuses
                    }
                }.value
                acceptDiscoveredStatuses(statuses, authenticate: authenticate)
                if let selected {
                    do { acceptChannelSummary(try await Task.detached { try selected.readSummary() }.value) }
                    catch { markConnectionUnavailable(error.localizedDescription); append("Подключение потеряно: " + error.localizedDescription) }
                } else if connected, let activeChannel,
                          let status = statuses.first(where: { $0.mode == activeChannel }), status.state != .available {
                    markConnectionUnavailable(status.message)
                }
                append(isStockWebAvailable ? "Проверка завершена. Штатный Web доступен; можно выполнить подготовку." : "Проверка подключений завершена.", progress: 1)
            } catch { preparationError = error.localizedDescription; append("Проверка подключений: " + error.localizedDescription) }
            busy = false; refreshActivity(); operationTask = nil
        }
    }

    func connectPreferredChannel(forSetup: Bool = false, onFinish: (@MainActor (Bool) -> Void)? = nil, resolve: (@Sendable () throws -> ChannelSelection)? = nil) {
        guard !busy, !terminalActive else { onFinish?(false); return }
        refreshBackups(); refreshSystemBackups()
        let config = connection, root = storage, assets = resources, mode = ConnectionMode.ssh
        let expected = connectedIdentity ?? modemInformation?.identity
        let expectedCID = connectedReadCID
        let expectedWeb = connectedWebIdentity ?? channelSummary?.webIdentity
        let expectedIMEI = connectedIMEI ?? channelSummary?.primaryIMEI
        do { try secureDirectory(storage); try saveJSON(config, storage.appendingPathComponent("connection.json")) }
        catch { append("Не удалось сохранить подключение: " + error.localizedDescription); onFinish?(false); return }
        markConnectionUnavailable(""); preparationError = ""
        busy = true; progress = 0
        append(forSetup ? L10n.text("Проверяю подключение к модему…", "Checking the modem connection…") : "Подключаюсь к модему по SSH…")
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    if let resolve { return try resolve() }
                    let engine = try ModemEngine(root: root, resources: assets, connection: config) { _, _ in }
                    return try engine.locked {
                        let router = try ConnectionRouter(engine: engine, expectedIdentity: expected, expectedWebIdentity: expectedWeb, expectedIMEI: expectedIMEI, expectedCID: expectedCID, forSetup: forSetup)
                        let selection = try forSetup
                            ? router.setupSelection(sshConfigured: (try? config.validate()) != nil, sshResponds: { ConnectionRouter.sshResponds(config) })
                            : router.connect(mode: mode)
                        if selection.actualMode == .ssh { try? engine.reconcileADBPendingIfNeeded() }
                        return selection
                    }
                }.value
                if forSetup {
                    busy = false
                    acceptSetupSelection(result)
                } else { acceptChannelSelection(result) }
                if connected { append(connectionLabel, progress: 1) }
                else if !result.reason.isEmpty { append(result.reason, progress: 0) }
                else { append(L10n.text("Модем найден.", "Modem found."), progress: 1) }
            } catch {
                markConnectionUnavailable(error.localizedDescription)
                append("Подключение: " + error.localizedDescription)
            }
            busy = false; refreshBackups(); refreshDeviceBackups(); refreshSystemBackups(); refreshActivity(); operationTask = nil
            startConnectionMonitor()
            onFinish?(connected)
        }
    }

    func refreshConnectedSections() {
        refreshConnectedSections([.information])
    }
    func refreshConnectedSections(_ sections: Set<ConnectionOverviewSection>) {
        let config = connection, root = storage, assets = resources
        let expected = connectedIdentity, expectedWeb = connectedWebIdentity, expectedIMEI = connectedIMEI, expectedCID = connectedReadCID
        refreshConnectedSections(sections, reconnect: {
            let engine = try ModemEngine(root: root, resources: assets, connection: config) { _, _ in }
            return try engine.locked { try ConnectionRouter(engine: engine, expectedIdentity: expected,
                expectedWebIdentity: expectedWeb, expectedIMEI: expectedIMEI, expectedCID: expectedCID).connect(mode: .ssh) }
        }, collect: { [weak self] session, sections in
            let engine = try ModemEngine(root: root, resources: assets, connection: config) { _, _ in }
            return try engine.locked {
                try ConnectionOverview.collect(engine: engine, session: session, sections: sections) { [weak self] section in
                    Task { @MainActor [weak self] in self?.append("Обновляю раздел: " + section.title + "…") }
                }
            }
        })
    }
    // The state transition is shared by live readers and isolated lifecycle tests.
    func refreshConnectedSections(_ sections: Set<ConnectionOverviewSection>,
                                  reconnect: @escaping @Sendable () throws -> ChannelSelection,
                                  collect: @escaping @Sendable (ReadOnlyChannelSession, Set<ConnectionOverviewSection>) throws -> ConnectionOverviewSnapshot) {
        guard canRefreshModem else { return }
        let previousBoot = channelSession?.summary.bootID ?? channelSummary?.bootID
        refreshBackups(); refreshSystemBackups()
        connectionMonitorTask?.cancel(); connectionMonitorTask = nil
        busy = true; progress = 0
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await Task.detached(priority: .userInitiated) { try reconnect() }.value
                if let previousBoot, result.session?.summary.bootID != previousBoot {
                    clearConnectedData(preserveDisplayDraft: true)
                }
                acceptChannelSelection(result)
                guard let session = channelSession else { throw IMEIError.message(connectionReason) }
                let scoped = sections
                append(scoped == [.information] ? "Обновляю сведения о модеме…" : connectionLabel + ". Обновляю сведения разделов…", progress: 0.25)
                let snapshot = try await Task.detached(priority: .userInitiated) { try collect(session, scoped) }.value
                acceptConnectionOverview(snapshot)
                if sections == [.information] {
                    append(sectionRefreshErrors[.information] == nil ? "Сведения о модеме обновлены." : "Не удалось обновить сведения о модеме; причина показана в разделе.", progress: 1)
                } else {
                    append(sectionRefreshErrors.isEmpty ? "Разделы обновлены." : "Разделы обновлены. Для недоступных сведений показаны причины.", progress: 1)
                }
            } catch { markConnectionUnavailable(error.localizedDescription); append("Подключение потеряно: " + error.localizedDescription) }
            busy = false; refreshBackups(); refreshSystemBackups(); refreshActivity(); operationTask = nil
            startConnectionMonitor()
        }
    }
    func refreshChannelInformation() {
        // A page's refresh reads only that page, on the verified transport.
        refreshConnectedSections([.information])
    }
    func canAcceptConnectionCheck(_ session: ReadOnlyChannelSession, generation: UInt64) -> Bool {
        !busy && connected && channelSession === session && connectionActivityGeneration == generation
    }
    /// Keep the sidebar honest after unplugging or rebooting. A check never
    /// changes transport, and a result arriving during an operation is ignored.
    func startConnectionMonitor() {
        connectionMonitorTask?.cancel(); connectionMonitorTask = nil
        guard connected, channelSession != nil else { return }
        connectionMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 30_000_000_000) }
                catch { return }
                guard let self else { return }
                guard !self.busy, self.connected, let selected = self.channelSession else { continue }
                let generation = self.connectionActivityGeneration
                do {
                    let summary = try await Task.detached(priority: .utility) { try selected.readSummary() }.value
                    guard !Task.isCancelled, self.canAcceptConnectionCheck(selected, generation: generation) else { continue }
                    self.acceptChannelSummary(summary)
                } catch {
                    guard !Task.isCancelled, self.canAcceptConnectionCheck(selected, generation: generation) else { continue }
                    self.markConnectionUnavailable(error.localizedDescription)
                    self.append("Подключение потеряно: " + error.localizedDescription)
                    return
                }
            }
        }
    }
    func enableDiagnosticADB() {
        guard canEnableDiagnosticADB else { return }
        let config = connection, root = storage, assets = resources
        let expected = connectedIdentity ?? modemInformation?.identity
        let expectedCID = connectedReadCID
        let expectedWeb = connectedWebIdentity ?? channelSummary?.webIdentity
        let expectedIMEI = connectedIMEI ?? channelSummary?.primaryIMEI
        let suffix = backupSuffix
        let webSecret = webPassword, reconnectSSH = connected && activeChannel == .ssh
        diagnosticADBMessage = ""
        markConnectionUnavailable("")
        busy = true; progress = 0
        append("Включаю USB ADB для диагностики. Подготовка агента и SSH не запускается…")
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await Task.detached(priority: .userInitiated) { [weak self] in
                    let engine = try OnboardingEngine(root: root, resources: assets, connection: config, backupSuffix: suffix, update: { [weak self] message, value in
                        Task { @MainActor [weak self] in self?.append(message, progress: value) }
                    })
                    return try engine.enableDiagnosticADB(webPassword: webSecret, expectedIdentity: expected, expectedIMEI: expectedIMEI)
                }.value
                connectedIdentity = result.identity; connectedWebIdentity = result.webIdentity; connectedIMEI = result.webIdentity.imei
                diagnosticADBMessage = "ADB готов для диагностики. Агент и параметры SSH не изменялись."
                mergeChannelStatuses([ConnectionChannelStatus(mode: .adb, state: .available, message: diagnosticADBMessage)])
                append(diagnosticADBMessage, progress: 1)
            } catch {
                diagnosticADBMessage = error.localizedDescription
                mergeChannelStatuses([ConnectionChannelStatus(mode: .adb, state: .unavailable, message: diagnosticADBMessage)])
                append("Диагностика ADB: " + diagnosticADBMessage)
            }
            // A restore may reboot the modem. Never reuse the pre-operation
            // green connection state; establish a new pinned SSH proof instead.
            if reconnectSSH {
                do {
                    let result = try await Task.detached(priority: .userInitiated) {
                        let engine = try ModemEngine(root: root, resources: assets, connection: config)
                        return try engine.locked {
                            try ConnectionRouter(engine: engine, expectedIdentity: expected, expectedWebIdentity: expectedWeb, expectedIMEI: expectedIMEI, expectedCID: expectedCID).connect(mode: .ssh)
                        }
                    }.value
                    acceptChannelSelection(result)
                } catch { markConnectionUnavailable(error.localizedDescription); append("Проверка SSH после ADB: " + error.localizedDescription) }
            }
            busy = false; refreshBackups(); refreshActivity(); operationTask = nil
            startConnectionMonitor()
        }
    }
    var canVerifyBackupKey: Bool {
        !busy && !terminalActive && !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !webPassword.isEmpty
    }
    func verifyBackupKey() {
        guard canVerifyBackupKey else { return }
        let config = connection, root = storage, assets = resources, password = webPassword, suffix = backupSuffix
        preparationError = ""; busy = true; progress = 0
        append("Проверяю ключ и формат свежего бэкапа без изменения настроек…")
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await Task.detached(priority: .userInitiated) { [weak self] in
                    let engine = try OnboardingEngine(root: root, resources: assets, connection: config, backupSuffix: suffix, update: { [weak self] message, value in
                        Task { @MainActor [weak self] in self?.append(message, progress: value) }
                    })
                    return try engine.verifyBackupKey(password: password)
                }.value
                // Only format metadata is reported. It never updates a connected
                // identity, access state or preparation/mutation permissions.
                append("Ключ и формат бэкапа подтверждены. Восстановление, ADB и установка не запускались.", progress: 1)
                append("Версия прошивки: " + ActivityJournal.redact(result.firmware) + " / " + ActivityJournal.redact(result.inner))
                append("Записей в архиве: " + String(result.entryCount) + ". SHA-256: " + result.encryptedSHA256)
            } catch {
                preparationError = ActivityJournal.redact(error.localizedDescription)
                append("Проверка ключа бэкапа: " + preparationError)
            }
            busy = false; operationTask = nil; refreshActivity()
        }
    }
    func cancelComponentCleanup() {
        guard canCancelComponentCleanup else { return }
        let config = connection, root = storage, assets = resources
        preparationError = ""; busy = true; progress = 0
        operationTask = Task { [weak self] in
            guard let self else { return }
            var completed = false
            do {
                let result = try await Task.detached(priority: .userInitiated) { [weak self] in
                    let installer = try OnboardingEngine(root: root, resources: assets, connection: config, update: { [weak self] message, value in
                        Task { @MainActor [weak self] in self?.append(message, progress: value) }
                    })
                    return try installer.cancelComponentCleanup()
                }.value
                keyPath = result.connection.keyPath; knownHostsPath = result.connection.knownHostsPath; port = result.connection.port
                try saveJSON(result.connection, storage.appendingPathComponent("connection.json"))
                connectionMode = .ssh; try saveJSON(connectionMode, storage.appendingPathComponent("connection-mode.json"))
                connectedIdentity = result.identity; connectedWebIdentity = nil
                completed = true
                append("Очистка отменена до удаления компонентов. Агент и SSH сохранены.", progress: 1)
            } catch {
                if let saved = try? readJSON(Connection.self, root.appendingPathComponent("connection.json")), saved.host == config.host {
                    keyPath = saved.keyPath; knownHostsPath = saved.knownHostsPath; port = saved.port
                }
                preparationError = error.localizedDescription; append("Подготовка: " + error.localizedDescription)
            }
            busy = false; refreshBackups(); refreshActivity(); operationTask = nil
            if completed { connectPreferredChannel() }
        }
    }

    func preparePreferredSSH() { prepareAccess(onFinish: nil) }

    func prepareAccess(fromWizard: Bool = false, onFinish: (@MainActor (Bool) -> Void)?) {
        guard canPrepareModem else { onFinish?(false); return }
        preparationError = ""
        let config = connection, root = storage, assets = resources
        let fresh = fromWizard && setup.route == .newModem
        let cleanup = fromWizard && setup.cleanupConfirmed
        let resumeCleanup = cleanup && setup.resumingCleanup
        let usb = fresh ? setupUSBDevice : nil
        let webSecret = fresh && setupUSBReady ? "" : webPassword
        let agentSecret = agentPassword, suffix = backupSuffix, expected = usb?.identity ?? connectedIdentity
        let expectedIMEI = connectedIMEI ?? channelSummary?.primaryIMEI
        markConnectionUnavailable("")
        busy = true; progress = 0
        append("Проверяю устройство и работающий root USB ADB перед подготовкой доступа…")
        operationTask = Task { [weak self] in
            guard let self else { return }
            var prepared = false
            do {
                let result = try await Task.detached(priority: .userInitiated) { [weak self] in
                    let installer = try OnboardingEngine(root: root, resources: assets, connection: config, backupSuffix: suffix, update: { [weak self] message, value in
                        Task { @MainActor [weak self] in self?.append(message, progress: value) }
                    })
                    if cleanup {
                        return try installer.cleanSetup(webPassword: webSecret, agentPassword: agentSecret,
                            resume: resumeCleanup, usbIdentity: usb?.identity, usbBoot: usb?.bootID, expectedIdentity: expected, expectedIMEI: expectedIMEI)
                    }
                    return try installer.replaceCore(webPassword: webSecret, agentPassword: agentSecret, expectedIdentity: expected, expectedIMEI: expectedIMEI)
                }.value
                keyPath = result.connection.keyPath; knownHostsPath = result.connection.knownHostsPath; port = result.connection.port
                try saveJSON(result.connection, storage.appendingPathComponent("connection.json"))
                connectionMode = .ssh; try saveJSON(connectionMode, storage.appendingPathComponent("connection-mode.json"))
                connectedIdentity = result.identity; connectedWebIdentity = nil
                if let state = result.state { connectedIMEI = state.imeis[0] }
                prepared = true
                append(L10n.text("Подготовка завершена. Подключаюсь по SSH…", "Preparation complete. Connecting over SSH…"), progress: 1)
                if let warning = result.adbWarning {
                    if fromWizard { setup.adbWarning = true }
                    preparationError = warning; append(warning)
                }
            } catch {
                if let saved = try? readJSON(Connection.self, storage.appendingPathComponent("connection.json")), saved.host == config.host {
                    keyPath = saved.keyPath; knownHostsPath = saved.knownHostsPath; port = saved.port
                }
                preparationError = error.localizedDescription; append("Подготовка: " + error.localizedDescription)
            }
            busy = false; refreshBackups(); refreshActivity(); operationTask = nil
            if prepared { connectPreferredChannel(onFinish: onFinish) } else { onFinish?(false) }
        }
    }
}
