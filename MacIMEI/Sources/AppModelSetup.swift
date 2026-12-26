import Foundation
import Network

extension ConnectionChannelStatus {
    var setupUSBBlock: String? {
        guard mode == .adb, state != .notChecked else { return nil }
        if state == .ambiguous { return L10n.text("Обнаружено несколько USB-устройств. Оставьте подключённым только нужный модем и повторите попытку.", "Multiple USB devices detected. Leave only the intended modem connected and try again.") }
        if let usbIssue {
            switch usbIssue {
            case .multiple: return L10n.text("Обнаружено несколько USB-устройств. Оставьте подключённым только нужный модем и повторите попытку.", "Multiple USB devices detected. Leave only the intended modem connected and try again.")
            case .authorization: return L10n.text("Компьютер не авторизован для ADB. Если модем показывает запрос, подтвердите его и нажмите «Подключиться».", "This computer is not authorized for ADB. If the modem displays a prompt, approve it and click Connect.")
            case .offline: return L10n.text("Модем виден по USB, но ADB не отвечает. Дождитесь загрузки модема, переподключите кабель и нажмите «Подключиться».", "The modem is visible over USB but ADB is offline. Wait for startup, reconnect the cable and click Connect.")
            case .permissions: return L10n.text("Нет доступа к USB. Проверьте разрешение на подключение устройства и повторите попытку.", "No USB access. Check device permissions and try again.")
            case .unverified: return L10n.text("USB-устройство найдено, но ADB не подтвердил модем и права доступа. Подключите только нужный модем и повторите проверку.", "A USB device was found, but ADB could not verify the modem and access rights. Connect only the intended modem and retry.")
            case .failed: return L10n.text("Не удалось проверить USB ADB. Проверьте кабель и комплектность приложения, затем нажмите «Подключиться».", "The USB ADB check failed. Check the cable and application files, then click Connect.")
            }
        }
        if state == .identityMismatch || state == .trustRejected { return message }
        if state != .available && state != .unavailable { return L10n.text("USB-устройство найдено, но ADB не подтвердил модем и права доступа. Подключите только нужный модем и повторите проверку.", "A USB device was found, but ADB could not verify the modem and access rights. Connect only the intended modem and retry.") }
        return nil
    }
}

@MainActor extension AppModel {
    var wizardRoute: SetupPlan.Route {
        setupPending ? .resume : connected ? .connected : .newModem
    }

    var setupFoundModem: Bool {
        setup.route == .newModem && (setup.step == .components || setup.step == .review) &&
        setupHost == connection.host && !connected
    }
    private var setupRecoveryRequired: Bool {
        pendingOperation || systemRestorePending || adbTogglePending || diagnosticADBPending
    }
    var wizardBlock: String? {
        if busy { return L10n.text("Дождитесь завершения операции.", "Wait for the current operation to finish.") }
        if terminalActive { return L10n.text("Сначала закройте терминал.", "Close the terminal first.") }
        if setupRecoveryRequired && (setup.step != .connection || wizardRoute != .newModem) {
            return L10n.text("Сначала завершите прерванную операцию.", "Finish the interrupted operation first.")
        }
        if !SetupPlan.validHost(connection.host) { return L10n.text("Введите IPv4-адрес модема.", "Enter the modem’s IPv4 address.") }
        if UInt16(connection.port).map({ $0 > 0 }) != true { return L10n.text("Проверьте порт SSH в разделе «Дополнительно».", "Check the SSH port under Advanced.") }
        if wizardRoute == .connected && (!canManage || channelSession == nil) {
            return L10n.text("Для установки подключитесь по SSH с правами root.", "Connect over SSH as root to install components.")
        }
        if setup.step != .connection && setup.step != .result && (setup.route != wizardRoute || setupHost != connection.host ||
            (setup.route == .connected && setupSession !== channelSession)) {
            return L10n.text("Подключение изменилось. Вернитесь к первому шагу.", "Connection changed. Return to the first step.")
        }
        return nil
    }
    var wizardInputError: String? {
        if let reason = wizardBlock { return reason }
        guard setup.requiresAccess else { return nil }
        if setup.resumingCleanup && !setup.cleanupConfirmed { return L10n.text("Для продолжения подтвердите очистку. Проверьте, что подключён тот же модем.", "Confirm cleanup to continue. Check that the same modem is connected.") }
        if setup.route == .newModem && setup.cleanupConfirmed && setupUSBReady &&
            (setupUSBDevice?.identity == nil || setupUSBDevice?.bootID == nil) { return L10n.text("Устройство или способ подключения изменились. Вернитесь к первому шагу и нажмите «Подключиться».", "The device or connection changed. Go back to the first step and click Connect.") }
        if setup.route == .newModem {
            if agentPassword.isEmpty { return L10n.text("Задайте пароль для новой веб-панели.", "Set a password for the new dashboard.") }
            if webPassword.isEmpty && !setupUSBReady {
                return L10n.text("Введите пароль штатной панели модема.", "Enter the original modem admin password.")
            }
        }
        return preparationUnavailableReason.map { L10n.text($0) }
    }
    var setupUSBReady: Bool {
        setup.route == .newModem && channelStatuses.contains { $0.mode == .adb && $0.state == .available }
    }

    func beginSetup() {
        guard setup.step == .connection, wizardBlock == nil else { return }
        guard wizardRoute == .newModem else { selectSetupRoute(); return }
        guard !esimPreview else { return }
        clearPreparationCredentials()
        connectPreferredChannel(forSetup: true)
    }

    func recheckSetupUSB(resolve: (@Sendable () throws -> ChannelSelection)? = nil) {
        guard setupFoundModem, setup.step == .components, !setupUSBReady, wizardBlock == nil, !esimPreview else { return }
        let options = setup.selected, host = connection.host
        leaveSetup()
        connectPreferredChannel(forSetup: true, onFinish: { [weak self] _ in
            guard let self, self.setupFoundModem, self.setupHost == host else { return }
            self.setup.select(options)
        }, resolve: resolve)
    }

    func acceptSetupSelection(_ result: ChannelSelection) {
        guard setup.step == .connection else { return }
        if result.actualMode == .ssh {
            acceptChannelSelection(result)
            return
        }
        if setupRecoveryRequired {
            preparationError = L10n.text("Для восстановления нужен доступ по SSH. Проверьте подключение в разделе «Дополнительно».", "Recovery requires SSH. Check your connection under Advanced.")
            return
        }
        channelStatuses = result.statuses
        connectionsChecked = true
        connectionReason = result.reason
        if let reason = result.statuses.compactMap(\.setupUSBBlock).first {
            connectionReason = reason
            return
        }
        guard wizardRoute == .newModem,
              !result.statuses.contains(where: { $0.state.preventsDowngrade }),
              !hasSSHForPreparation, setupUSBReady || isStockWebAvailable else { return }
        connectionReason = ""
        selectSetupRoute()
    }

    private func selectSetupRoute() {
        guard setup.step == .connection, wizardBlock == nil else { return }
        setupHost = connection.host
        setupSession = channelSession
        setupUSBDevice = channelStatuses.first { $0.mode == .adb && $0.state == .available }?.summary
        setup.begin(wizardRoute, resumingCleanup: cleanSetupPending || componentCleanupPending)
        if !setup.requiresAccess { clearPreparationCredentials() }
    }
    func leaveSetup() {
        guard !busy, !setup.running else { return }
        setup.back()
        if setup.step == .connection { setupSession = nil; setupHost = nil; setupUSBDevice = nil; clearPreparationCredentials(); if !connected { status = "" } }
    }
    func startSetup() {
        guard setup.step == .review, wizardInputError == nil else { return }
        setup.start()
        guard setup.running else { return }
        if !setup.requiresAccess { installSetupOptions(); return }
        prepareAccess(fromWizard: true) { [weak self] success in
            guard let self else { return }
            self.clearPreparationCredentials()
            guard success, self.connected, self.channelSession != nil, !self.setupPending else {
                let reason = self.preparationError.isEmpty ? self.connectionReason : self.preparationError
                self.setup.stop(reason.isEmpty ? L10n.text("Подключение по SSH не подтверждено. Проверьте адрес и кабель.", "SSH connection unconfirmed. Check the address and cable.") : ActivityJournal.redact(reason))
                return
            }
            self.setup.confirm(.access)
            self.setupSession = self.channelSession
            self.installSetupOptions()
        }
    }

    private func installSetupOptions() {
        guard setup.running else { return }
        guard canManage, channelSession != nil, setupSession === channelSession, !setupPending, wizardBlock == nil else {
            setup.stop(L10n.text("Проверьте подключение по SSH и права root.", "Check SSH access and root permissions."))
            return
        }
        let target = sshSelectionContext, config = connection, root = storage, assets = resources
        busy = true
        operationTask = Task { [weak self] in
            guard let self else { return }
            defer { busy = false; operationTask = nil; refreshActivity(); refreshBackups() }
            while let item = setup.current, setup.running {
                do {
                    try Task.checkCancellation()
                    try require(channelSession === setupSession && connected, "Подключение изменилось")
                    progress = 0
                    append(item.title)
                    let result = try await Task.detached(priority: .userInitiated) { [weak self] () -> SetupReceipt in
                        let engine = try ModemEngine(root: root, resources: assets, connection: config) { [weak self] message, value in
                            Task { @MainActor [weak self] in
                                guard self?.setup.current == item && self?.setup.running == true else { return }
                                self?.append(message, progress: value)
                            }
                        }
                        return try engine.locked {
                            try target.verify(engine)
                            let receipt = try SetupReceipt.install(item, engine: engine)
                            try target.verify(engine)
                            return receipt
                        }
                    }.value
                    switch result {
                    case .vpn(let status): vpnInspection = status; vpnError = ""
                    case .launcher(let value): receiveDisplayInspection(value); displayError = ""
                    case .russian(let status): screenLocalizationStatus = status
                    }
                    setup.confirm(item)
                    append(item.title + L10n.text(" · готово", " · ready"), progress: 1)
                } catch {
                    setup.stop(ActivityJournal.redact(error.localizedDescription))
                    append(item.title + " · " + error.localizedDescription)
                }
            }
        }
    }
}

private enum SetupReceipt: Sendable {
    case vpn(VPNInspection), launcher(ModemDisplayInspection), russian(ScreenLocalizationStatus)
    static func install(_ item: SetupPlan.Component, engine: ModemEngine) throws -> Self {
        switch item {
        case .access: throw IMEIError.message("Повторная установка SSH не запрошена")
        case .vpn:
            // This path verifies the installed core even if no update is needed.
            return .vpn(try VPNSettingsManager(engine: engine).install())
        case .launcher:
            let manager = ModemDisplayManager(engine: engine)
            let before = try manager.inspect()
            if before.state == .ready && before.running { return .launcher(before) }
            let installed = try manager.install()
            try require(installed.state == .ready && installed.running, "Проверьте запуск плиток в разделе Launcher.")
            return .launcher(installed)
        case .russian:
            let manager = ScreenLocalization(engine: engine)
            let before = try manager.perform(.status)
            if before.state == .enabled { return .russian(before) }
            return .russian(try manager.perform(.enable))
        }
    }
}

// An SSH failure alone is never evidence that a device needs installation.
// Check only the chosen endpoint. Web discovery uses a password-free ZTE
// response, and USB is a preparation path, never a management session.
extension ConnectionRouter {
    func setupSelection(sshConfigured: Bool, sshResponds: () -> Bool) throws -> ChannelSelection {
        var selection = try connect(mode: .ssh)
        guard selection.session == nil, let ssh = selection.statuses.first(where: { $0.mode == .ssh }) else { return selection }
        guard ssh.state == .unavailable || (ssh.state == .authenticationRequired && !sshConfigured),
              !sshResponds() else {
            if !ssh.state.preventsDowngrade { selection.reason = L10n.text("Модем отвечает по SSH, но вход не подтверждён. Проверьте адрес и ключи в разделе «Дополнительно».", "SSH responded, but sign-in was not verified. Check the address and keys under Advanced.") }
            return selection
        }
        let checks = try discover(modes: [.adb, .web])
        let usb = checks.first { $0.mode == .adb }
        let web = checks.first { $0.mode == .web }
        selection.statuses = [ssh] + checks.filter { $0.mode != .ssh }
        if let problem = usb?.setupUSBBlock { selection.reason = problem }
        else if let blocked = checks.first(where: { $0.state.preventsDowngrade }) { selection.reason = blocked.message }
        else if usb?.state == .available || web?.state == .authenticationRequired { selection.reason = "" }
        else { selection.reason = L10n.text("Модем не отвечает. Проверьте адрес, подключение к основной сети Wi-Fi модема и USB-кабель. Затем нажмите «Подключиться» ещё раз.", "No response from the modem. Check the address, the modem’s main Wi-Fi and the USB cable, then click Connect again.") }
        return selection
    }

    static func sshResponds(_ config: Connection) -> Bool {
        guard let value = UInt16(config.port), let port = NWEndpoint.Port(rawValue: value) else { return true }
        let connection = NWConnection(host: NWEndpoint.Host(config.host), port: port, using: .tcp)
        let ready = DispatchSemaphore(value: 0)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready, .waiting, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        defer { connection.cancel() }
        _ = ready.wait(timeout: .now() + 3)
        if case .ready = connection.state { return true }
        return false
    }
}
